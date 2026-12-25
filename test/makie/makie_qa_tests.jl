# The quality checks of the Makie extensions (D-410), where Makie is loaded: the QA items of
# the packages do not load it, so their extension checks do not see these two. Type piracy,
# imports, ambiguities, methods on the stubs, and the load orders in fresh processes.

@testsetup module MakieQA
using Test, PottsDynamics, CairoMakie, SciMLBase
using PottsDynamics: CorePotts, LatticeFields, LatticePDE
using CairoMakie: Makie
# loaded here: `qa_explicit_imports` calls it from the world age of its caller
using ExplicitImports: ExplicitImports
include(joinpath(@__DIR__, "..", "shared", "qa_common.jl"))

extension(parent, name) = Base.get_extension(parent, name)
const EXTENSIONS = (
    (CorePotts, :CorePottsMakieExt), (LatticeFields, :LatticeFieldsMakieExt),
)
# each plot function with the package that owns it
const STUBS = (
    CorePotts => (
        :pottsplot, :pottsplot!, :pottsboundaries, :pottsboundaries!, :contactmap,
        :contactmap!,
    ),
    LatticeFields => (:fieldplot, :fieldplot!),
)
include(joinpath(@__DIR__, "..", "shared", "export_visible.jl"))
end

@testitem "Makie extensions: loaded, with methods on every stub" setup = [
    MakieQA,
] tags = [:makie] begin
    using .MakieQA: EXTENSIONS, STUBS, extension, Makie
    using PottsDynamics
    for (parent, name) in EXTENSIONS
        @test extension(parent, name) isa Module
    end
    for (parent, stubs) in STUBS, name in stubs
        f = getglobal(parent, name)
        # a recipe whose name does not match the stub gives the stub no method
        @test (name, length(methods(f)) > 0) == (name, true)
        # the packages above export the same function
        @test Base.isexported(PottsDynamics, name) && getglobal(PottsDynamics, name) === f
        # the documentation is the stub's: a recipe adds "No docstring defined." without one
        # (a comment between the docstring and `@recipe` detaches the docstring)
        text = string(Base.Docs.doc(Base.Docs.Binding(parent, name)))
        @test (name, occursin("# Arguments", text)) == (name, true)
        @test (name, occursin("No docstring defined", text)) == (name, false)
    end
    @test Makie.Plot{pottsplot} <: Makie.Plot && Makie.Plot{fieldplot} <: Makie.Plot
end

@testitem "Makie extensions: no type piracy" setup = [MakieQA] tags = [:makie] begin
    using .MakieQA: EXTENSIONS, extension, qa_pirates, qa_extension_piracies,
        qa_piracy_control
    for (parent, name) in EXTENSIONS
        ext = extension(parent, name)
        pirates = qa_pirates(ext; owners = (parent,))
        isempty(pirates) || @error "type piracy in $name" pirates
        @test isempty(pirates)
        # the packages' own check finds the extension too
        @test ext in qa_extension_piracies(parent)
    end
    qa_piracy_control()
end

@testitem "Makie extensions: ExplicitImports" setup = [MakieQA] tags = [:makie] begin
    using .MakieQA: EXTENSIONS, Makie, extension, qa_explicit_imports
    # Names of Makie's recipe interface that Makie does not declare public. Add to the list
    # only with the reason.
    makie_hooks = (
        :automatic, :Automatic,      # the sentinel of an attribute with no value
        :preferred_axis_type,        # `Axis` or `Axis3`
        :preferred_axis_attributes,  # the aspect of a new axis
        :mixin_colormap_attributes, :mixin_generic_plot_attributes, # Makie's attributes
        :shared_attributes,          # the attributes that a child takes from its parent
        :extract_colormap, :ColorMapping,       # what `Colorbar(fig[1, 2], plt)` reads
        :defined_interval,           # the domain of a color scale such as `log10`
        :get_plots,                  # what `axislegend(ax)` reads
        :legendelements,             # the patch of a legend entry
        :show_data, :parent_scene, :position_on_plot, :update_tooltip_alignment!,
        # (the tooltip of `DataInspector`)
        # the argument types of Makie's conversions of a vector with a distribution or an
        # ECDF, which `heatmap(sol, c)` must not be ambiguous with
        :Distributions, :StatsBase,
        :CURRENT_FIGURE,             # reset after the precompile workload
        :update_state_before_display!,          # the workload draws without a backend
    )
    # the extension depends on Makie alone, so it reaches `Colorant` through it
    through = (Makie => Makie.ColorTypes,)
    for (parent, name) in EXTENSIONS
        qa_explicit_imports(
            extension(parent, name); nonpublic_qualified = makie_hooks,
            owner_skip = through
        )
    end
end

@testitem "Makie extensions: no method ambiguities" setup = [MakieQA] tags = [
    :makie,
] begin
    using .MakieQA: EXTENSIONS, extension, Makie, SciMLBase, CorePotts, LatticeFields
    exts = [extension(parent, name) for (parent, name) in EXTENSIONS]
    sciml = Base.get_extension(SciMLBase, :SciMLBaseMakieExt)
    @test sciml isa Module
    found = Test.detect_ambiguities(
        Makie, SciMLBase, sciml, CorePotts, LatticeFields, exts...; recursive = true
    )
    of_ours(m) = parentmodule(m) in exts
    ambiguous = filter(((a, b),) -> of_ours(a) || of_ours(b), found)
    isempty(ambiguous) || @error "ambiguous methods" ambiguous
    @test isempty(ambiguous)
    # control: the search finds a planted pair
    planted = Module(:PlantedAmbiguity)
    Core.eval(planted, :(f(::Int, ::Any) = 1))
    Core.eval(planted, :(f(::Any, ::Int) = 2))
    @test length(Test.detect_ambiguities(planted)) == 1
end

@testitem "Makie extensions: every name that a method reads is defined" setup = [
    MakieQA,
] tags = [:makie] begin
    using .MakieQA: EXTENSIONS, extension
    using Aqua: Aqua
    # JET's package analysis does not see a package extension, so this item scans the
    # lowered code of its methods for globals with no definition
    scan!(out, x) = out
    function scan!(out, x::GlobalRef)
        isdefined(x.mod, x.name) || push!(out, x.name)
        return out
    end
    scan!(out, x::Expr) = foldl(scan!, x.args; init = out)
    scan!(out, x::Core.ReturnNode) = isdefined(x, :val) ? scan!(out, x.val) : out
    scan!(out, x::Core.GotoIfNot) = scan!(out, x.cond)
    function undefined_names(mod)
        out = Set{Symbol}()
        methods_of = Aqua.Piracy.all_methods(mod)
        for m in methods_of
            isdefined(m, :source) && foldl(scan!, Base.uncompressed_ast(m).code; init = out)
        end
        return length(methods_of), out
    end
    for (parent, name) in EXTENSIONS
        n, undefined = undefined_names(extension(parent, name))
        @test n > 0
        @test (name, undefined) == (name, Set{Symbol}())
    end
    # control: a scratch module with one undefined name
    scratch = Module(:ScratchUndefined)
    Core.eval(scratch, :(reads(x) = x + no_such_name))
    @test undefined_names(scratch) == (1, Set([:no_such_name]))
end

@testitem "Makie extensions: every load order in a fresh process" setup = [
    MakieQA,
] tags = [:makie, :subprocess] begin
    using .MakieQA: EXTENSIONS, STUBS
    # LatticeFields and LatticePDE are not direct dependencies of this environment
    load = Dict(
        "CorePotts" => "using CorePotts", "PottsDynamics" => "using PottsDynamics",
        "LatticeFields" => "const LatticeFields = Base.require(Base.PkgId(Base.UUID(\
            \"27141c10-c94d-4a11-8a68-94c33ddb5bc4\"), \"LatticeFields\"))",
        "LatticePDE" => "const LatticePDE = Base.require(Base.PkgId(Base.UUID(\
            \"8c13e429-a5cc-4e77-8f91-d2d1c866aeb6\"), \"LatticePDE\"))",
    )
    # the stubs that a package exports, and the extensions that load with it and Makie
    lattice = ["pottsplot", "pottsboundaries", "contactmap"]
    cases = Dict(
        "CorePotts" => (lattice, [:CorePottsMakieExt, :LatticeFieldsMakieExt]),
        "PottsDynamics" =>
            ([lattice; "fieldplot"], [:CorePottsMakieExt, :LatticeFieldsMakieExt]),
        "LatticeFields" => (["fieldplot"], [:LatticeFieldsMakieExt]),
        "LatticePDE" => (["fieldplot"], [:LatticeFieldsMakieExt]),
    )
    # before Makie: no methods, and an error that names the backend
    before(pkg, stubs) = join(
        (
            """
            @assert isempty(methods($pkg.$f))
            text = try
                $pkg.$f(1; index = 1)
            catch e
                sprint(showerror, e)
            end
            @assert occursin("using CairoMakie", text) text
            """ for f in stubs
        )
    )
    # after: the extensions are loaded from a cache file (an extension that overwrites a
    # method cannot precompile, and loads without one), and the stubs have methods
    after(pkg, stubs, exts) = """
    for name in $exts
        id = only(k for k in keys(Base.loaded_modules) if k.name == string(name))
        path = Base.pkgorigins[id].cachepath
        @assert path !== nothing string(name, " has no cache file")
    end
    for f in ($(join(("$pkg.$s, $pkg.$(s)!" for s in stubs), ", ")),)
        @assert length(methods(f)) > 0 string(f)
    end
    """
    plot_once = """
    u = CorePotts.initial_state(Int32[0 1 1; 0 2 2], [1, 2])
    fig, ax, plt = CorePotts.pottsplot(u)
    @assert size(Makie.colorbuffer(fig), 1) > 0
    """
    function run_script(script)
        out, err = IOBuffer(), IOBuffer()
        project = dirname(Base.active_project())
        cmd = `$(Base.julia_cmd()) --startup-file=no --project=$project -e $script`
        ok = success(pipeline(cmd; stdout = out, stderr = err))
        return ok, String(take!(out)), String(take!(err))
    end
    makie = "using CairoMakie\nusing CairoMakie: Makie\n"
    for (pkg, (stubs, exts)) in cases, package_first in (true, false)
        draw = pkg == "CorePotts" ? plot_once : ""
        script = if package_first
            string(
                load[pkg], "\n", before(pkg, stubs), makie, after(pkg, stubs, exts), draw
            )
        else
            string(makie, load[pkg], "\n", after(pkg, stubs, exts), draw)
        end
        ok, out, err = run_script(script * "print(\"loaded\")")
        ok || @error "load order failed" pkg package_first err
        @test (pkg, package_first, ok, out) == (pkg, package_first, true, "loaded")
        @test !occursin(r"overwritten|Error during loading of extension", err)
    end
    # control: a failing assertion fails the process
    @test !first(run_script("@assert false"))
end
