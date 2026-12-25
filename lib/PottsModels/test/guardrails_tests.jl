# Non-privilege guardrails (D-051 R0): the published models use only public primitives
# and build from `using PottsDynamics` alone.

@testsetup module GuardrailsSetup
include(joinpath(@__DIR__, "shared", "common.jl"))
using ExplicitImports
# The reproduction scripts are not modules, so ExplicitImports cannot see them: walk their
# syntax instead. For the family modules `PottsDynamics`, `CorePotts` and `PottsModels`:
# - every qualified access `M.x` must name a public binding, chains link by link
#   (`PottsDynamics.CorePotts.x` checks `PottsDynamics.CorePotts`, then `CorePotts.x`);
# - every `using/import` path must be public link by link, with or without a colon
#   (`using PottsDynamics.CorePotts: x`, `import PottsDynamics.x`), and so must each
#   imported name;
# - a family module may not be bound to another name (`import PottsDynamics as P`,
#   `using PottsDynamics: CorePotts as C`, `const P = PottsDynamics`): an alias would hide
#   later accesses.
# Not handled: reflection (`getproperty(PottsDynamics, :x)`, `getfield`, `@eval`).
const POTTS_FAMILY = Dict(
    :PottsDynamics => PottsDynamics, :CorePotts => PottsDynamics.CorePotts, :PottsModels =>
        PottsModels
)
_isfamily(v) = v isa Module && get(POTTS_FAMILY, nameof(v), nothing) === v
function nonpublic_accesses(ex, bad = String[])
    ex isa Expr || return bad
    if ex.head === :. && length(ex.args) == 2 && ex.args[2] isa QuoteNode
        m = _family_module(ex.args[1], bad)
        if m !== nothing
            x = ex.args[2].value
            Base.ispublic(m, x) || push!(bad, "$(nameof(m)).$x")
            return bad
        end
    elseif ex.head in (:using, :import)
        if length(ex.args) == 1 && ex.args[1] isa Expr && ex.args[1].head === :(:)
            path, items... = ex.args[1].args
            m = _resolve_path(path.args, bad)
            m isa Module || return bad
            for it in items
                x = it.head === :as ? it.args[1].args[end] : it.args[end]
                Base.ispublic(m, x) || push!(bad, "$(nameof(m)).$x (imported)")
                it.head === :as && _isfamily(isdefined(m, x) ? getfield(m, x) : nothing) &&
                    push!(bad, "alias $(it.args[2]) = $x")
            end
        else
            for it in ex.args
                path = it.head === :as ? it.args[1].args : it.args
                v = _resolve_path(path, bad)
                it.head === :as && _isfamily(v) &&
                    push!(bad, "alias $(it.args[2]) = $(join(path, '.'))")
            end
        end
        return bad
    elseif ex.head === :(=) && length(ex.args) == 2
        rhs = ex.args[2]
        v = rhs isa Symbol ? get(POTTS_FAMILY, rhs, nothing) : _family_module(rhs, bad)
        v === nothing || push!(bad, "alias $(ex.args[1]) = $(nameof(v))")
    end
    foreach(a -> nonpublic_accesses(a, bad), ex.args)
    return bad
end
# The family module a qualified-access prefix names (`nothing` if none); a non-public link
# of a chain (`PottsDynamics.CorePotts`) is pushed to `bad`.
function _family_module(p, bad)
    p isa Symbol && return get(POTTS_FAMILY, p, nothing)
    p isa Expr && p.head === :. && length(p.args) == 2 && p.args[2] isa QuoteNode ||
        return nothing
    m = _family_module(p.args[1], bad)
    m === nothing && return nothing
    x = p.args[2].value
    v = isdefined(m, x) ? getfield(m, x) : nothing
    _isfamily(v) || return nothing
    Base.ispublic(m, x) || push!(bad, "$(nameof(m)).$x")
    return v
end
# A `using/import` path (symbols) from a family module, checked link by link: every link
# after the first must be public in the module before it. Returns what the path names
# (`nothing` if it does not start at a family module).
function _resolve_path(path, bad)
    m = get(POTTS_FAMILY, first(path), nothing)
    m === nothing && return nothing
    v = m
    for x in path[2:end]
        v isa Module || return nothing
        Base.ispublic(v, x) || push!(bad, "$(nameof(v)).$x")
        v = isdefined(v, x) ? getfield(v, x) : nothing
    end
    return v
end
nonpublic_accesses(src::AbstractString) = nonpublic_accesses(Meta.parseall(src))
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "PottsModels uses only public names" setup = [GuardrailsSetup] tags = [
    :pottsmodels, :guardrails,
] begin
    @testset "PottsModels uses only public names" begin
        @test check_no_implicit_imports(PottsModels) === nothing
        # FFTW documents but does not export `r2r` and its kinds; `rfft` is ambiguous once
        # FFTA (a KernelDensity dependency) is loaded (`Analysis.power_spectrum`)
        @test check_all_explicit_imports_are_public(PottsModels; ignore = (:R2HC, :r2r)) ===
            nothing
        # no exception (the Akeeb clocks are the model's `clock` default since D-397)
        @test check_all_qualified_accesses_are_public(PottsModels) === nothing
        @test check_all_qualified_accesses_via_owners(PottsModels) === nothing
        @test check_no_stale_explicit_imports(PottsModels) === nothing
        @test check_no_self_qualified_accesses(PottsModels) === nothing
    end
end

@testitem "PottsModels docs and extensions" setup = [GuardrailsSetup] tags = [
    :pottsmodels, :guardrails,
] begin
    @testset "PottsModels docs and extensions" begin
        @test isempty(Docs.undocumented_names(PottsModels; private = false))
        @test isempty(Docs.undocumented_names(PottsModels.Analysis; private = false))
        if isdefined(@__MODULE__, :PottsDevices) && PottsDevices.device_name() == "rocm"
            @test Base.get_extension(PottsModels, :PottsModelsAMDGPUExt) !== nothing
        end
    end
end

@testitem "reproduction scripts use only public names" setup = [GuardrailsSetup] tags = [
    :pottsmodels, :guardrails,
] begin
    @testset "reproduction scripts use only public names" begin
        dir = joinpath(@__DIR__, "..", "reproductions")
        scripts = sort(filter(endswith(".jl"), readdir(dir)))
        @test !isempty(scripts)
        for f in scripts
            @test isempty(nonpublic_accesses(read(joinpath(dir, f), String)))
        end
        # negative controls: each form is caught, and public names pass
        @test nonpublic_accesses("PottsDynamics.lattice_spec((4, 4))") ==
            ["PottsDynamics.lattice_spec"]
        @test nonpublic_accesses(
            "f(x) = CorePotts.linear_index(l, x) + CorePotts._embed(g, x)"
        ) ==
            ["CorePotts._embed"]
        @test nonpublic_accesses("PottsDynamics.CorePotts.shift(l, x, o)") ==
            ["PottsDynamics.CorePotts"]
        @test nonpublic_accesses("PottsDynamics.CorePotts._embed(g, x)") ==
            ["PottsDynamics.CorePotts", "CorePotts._embed"]
        @test nonpublic_accesses("using PottsDynamics: layout, lattice_spec") ==
            ["PottsDynamics.lattice_spec (imported)"]
        @test nonpublic_accesses("import PottsDynamics: lattice_spec as ls") ==
            ["PottsDynamics.lattice_spec (imported)"]
        @test nonpublic_accesses("using PottsDynamics.CorePotts: shift") ==
            ["PottsDynamics.CorePotts"]
        @test nonpublic_accesses("using CorePotts: shift, _embed") ==
            ["CorePotts._embed (imported)"]
        @test nonpublic_accesses("import PottsDynamics.lattice_spec") ==
            ["PottsDynamics.lattice_spec"]
        @test nonpublic_accesses("using PottsDynamics, PottsDynamics.CorePotts") ==
            ["PottsDynamics.CorePotts"]
        @test nonpublic_accesses("import PottsDynamics as P") == ["alias P = PottsDynamics"]
        @test nonpublic_accesses("import CorePotts as C") == ["alias C = CorePotts"]
        @test nonpublic_accesses("import PottsDynamics.CorePotts as C") ==
            ["PottsDynamics.CorePotts", "alias C = PottsDynamics.CorePotts"]
        @test nonpublic_accesses("using PottsDynamics: CorePotts as C") ==
            ["PottsDynamics.CorePotts (imported)", "alias C = CorePotts"]
        @test nonpublic_accesses("using PottsModels: PottsModels as PM") ==
            ["alias PM = PottsModels"]
        @test nonpublic_accesses("const P = PottsDynamics") == ["alias P = PottsDynamics"]
        @test nonpublic_accesses("const CP = CorePotts") == ["alias CP = CorePotts"]
        @test nonpublic_accesses("PM = PottsModels") == ["alias PM = PottsModels"]
        @test isempty(
            nonpublic_accesses(
                """
                using PottsDynamics, PottsModels; using PottsDynamics: layout, paint!; \
                import CorePotts.shift
                PottsDynamics.paint!(op, l, lat); PottsDynamics.new_cell!(op, k); \
                CorePotts.shift(l, x, o); Makie.wong_colors()
                const alg = SequentialCPM(); f(x) = PottsDynamics.layout(x)"""
            )
        )
    end
end

@testitem "every model builds from `using PottsDynamics` and \
    `using PottsDynamics.Layouts` alone" setup = [GuardrailsSetup] tags = [
    :pottsmodels, :guardrails,
] begin
    @testset "every model builds from `using PottsDynamics` and \
        `using PottsDynamics.Layouts` alone" begin
        src = joinpath(@__DIR__, "..", "src")
        for f in sort(
                filter(f -> f != "PottsModels.jl" && endswith(f, ".jl"), readdir(src))
            )
            m = Module(Symbol(:Sandbox_, splitext(f)[1]))
            Core.eval(
                m,
                :(
                    using PottsDynamics;
                    using PottsDynamics.Layouts;
                    using DelimitedFiles: readdlm;
                    using Random: MersenneTwister
                )
            )
            Base.include(m, joinpath(src, f))
            ctors = filter(
                n -> isdefined(m, n) && isuppercase(first(string(n))) &&
                    getfield(m, n) isa Function,
                names(m; all = true)
            )
            @test !isempty(ctors)
            for c in ctors
                @test mtkcompile(getfield(m, c)(; name = :probe)) isa
                    PottsDynamics.CompiledPottsSystem
            end
        end
    end
end

@testitem "DSL connectivity refuses an unknown rule" setup = [GuardrailsSetup] tags = [
    :pottsmodels, :guardrails,
] begin
    @testset "DSL connectivity refuses an unknown rule" begin
        err = try
            PottsDynamics.DSL.connectivity(1; rule = :unknown)
            nothing
        catch e
            e
        end
        @test err isa ArgumentError
        msg = sprint(showerror, err)
        # the diagnosis (the bad value) and the remedy (the rules it accepts)
        @test occursin(":unknown", msg)
        @test all(r -> occursin(r, msg), ("Local()", "ArcOrPair()", "Simple()", "Global()"))
        # control: every accepted rule (DSL vocabulary) builds
        for r in (:Local, :ArcOrPair, :Simple, :Global)
            @test PottsDynamics.DSL.connectivity(
                1; rule = getproperty(PottsDynamics.DSL, r)()
            ) !== nothing
        end
    end
end
