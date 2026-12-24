# Shared 5-package QA helpers (PottsDynamics, CorePotts, LatticeFields, LatticePDE, PottsModels).
# Included by each package's QA test file/setup.

if !isdefined(@__MODULE__, :_POTTS_QA_COMMON_DEFINED)
    const _POTTS_QA_COMMON_DEFINED = true

    """
        qa_aqua(mod; ambiguities = true, persistent_tasks = true,
                deps_compat = (; check_extras = true), kwargs...)

    Run `Aqua.test_all` with `ambiguities = true` enabled by default across all five
    packages. Pass `persistent_tasks = false` or `deps_compat = (; check_extras = false)`
    only where justified and documented at the call site.
    """
    function qa_aqua(
            mod::Module;
            ambiguities = true,
            persistent_tasks = true,
            deps_compat = (; check_extras = true),
            kwargs...
        )
        Aqua = Base.require(
            Base.PkgId(Base.UUID("4c88cf16-eb10-579e-8560-4a9242c79595"), "Aqua")
        )
        Base.invokelatest(
            Aqua.test_all, mod; ambiguities, persistent_tasks, deps_compat, kwargs...
        )
        return nothing
    end

    const _QA_AQUA = Base.PkgId(Base.UUID("4c88cf16-eb10-579e-8560-4a9242c79595"), "Aqua")
    const _QA_TEST = Base.PkgId(Base.UUID("8dfed614-e22c-5e08-85e1-65c5234f0b40"), "Test")

    # The functions and types of `owners` and of their submodules.
    function _qa_owned(owners)
        own = Any[]
        seen = Set{Module}()
        function walk(o::Module)
            o in seen && return
            push!(seen, o)
            for n in names(o; all = true, imported = false)
                isdefined(o, n) || continue
                v = getfield(o, n)
                if v isa Module
                    v !== o && parentmodule(v) === o && walk(v)
                elseif v isa Function || v isa Type
                    push!(own, v)
                end
            end
            return
        end
        foreach(walk, owners)
        return own
    end

    """
        qa_pirates(ext; owners) -> Vector{Method}

    The methods of module `ext` that Aqua's piracy hunt flags, with the functions and types
    of `owners` (and their submodules) treated as `ext`'s own. Empty when `ext` pirates
    nothing.
    """
    function qa_pirates(ext::Module; owners)
        Aqua = Base.require(_QA_AQUA)
        return Base.invokelatest(Aqua.Piracy.hunt, ext; treat_as_own = _qa_owned(owners))
    end

    """
        qa_extension_piracies(mod; owners = (mod,)) -> Vector{Module}

    Aqua's piracy check on each loaded package extension of `mod` (`Aqua.test_all` does not
    look inside extensions), with the functions and types of `owners` (and their submodules)
    treated as the extension's own: an extension may extend its parent's functions and add
    methods on its parent's types, but not add a foreign function's method on foreign types.
    Returns the extensions checked; load the trigger packages first.
    """
    function qa_extension_piracies(mod::Module; owners = (mod,))
        Test = Base.require(_QA_TEST)
        TOML = Base.require(
            Base.PkgId(Base.UUID("fa267f1f-6049-4f14-aa54-33bafae1ed76"), "TOML")
        )
        project = Base.invokelatest(TOML.parsefile, joinpath(pkgdir(mod), "Project.toml"))
        exts = Module[]
        for name in sort!(collect(keys(get(project, "extensions", Dict{String, Any}()))))
            ext = Base.get_extension(mod, Symbol(name))
            ext === nothing && continue
            push!(exts, ext)
            pirates = qa_pirates(ext; owners)
            isempty(pirates) || @error "type piracy in the extension $name" pirates
            Test.@test isempty(pirates)
        end
        return exts
    end

    """
        qa_piracy_control()

    The negative control of [`qa_extension_piracies`](@ref): a scratch parent module and a
    scratch extension of it. The extension's method of a parent function and its method of a
    foreign function on a parent type are not flagged; its method of a foreign function on
    foreign types (`Base.nameof` on a `Pair{Char, Int8}`) is the one pirate found. (Two
    scratch modules count as one package, so the control cannot show what the owners add;
    the extension checks of the packages do, by passing.)
    """
    function qa_piracy_control()
        Test = Base.require(_QA_TEST)
        parent = Module(:ScratchParent)
        Core.eval(parent, :(struct Owned end; owned_function(x) = x))
        ext = Module(:ScratchParentExt)
        Core.eval(ext, :(const P = $parent))
        Core.eval(ext, :(P.owned_function(::Int) = 1))
        Core.eval(ext, :(Base.show(io::IO, ::P.Owned) = print(io, "owned")))
        Core.eval(ext, :(Base.nameof(::Pair{Char, Int8}) = :pirate))
        pirates = qa_pirates(ext; owners = (parent,))
        Test.@test length(pirates) == 1 && only(pirates).name === :nameof
        return nothing
    end

    const _QA_JET = Base.PkgId(Base.UUID("c3a54625-cd67-489e-a8e7-0a5a0ff4e31b"), "JET")

    # the reports of a JET result as message texts: `locals` (a local variable that "may be"
    # or "is not" defined, with the file it is in) and `errors` (the others)
    function _qa_jet_split(JET, result)
        reports = Base.invokelatest(JET.get_reports, result)
        is_local(r) = r isa JET.UndefVarErrorReport && r.var isa Symbol
        message(r) = sprint(JET.JETInterface.print_report_message, r)
        located(r) = string(message(r), " (", basename(string(r.vst[end].file)), ")")
        return (;
            errors = String[Base.invokelatest(message, r) for r in reports if !is_local(r)],
            locals = String[Base.invokelatest(located, r) for r in reports if is_local(r)],
        )
    end

    """
        qa_jet_reports(mod) -> (; errors, locals)

    JET's error analysis of the whole package `mod` (`JET.report_package` in `:typo` mode,
    with `target_modules = (mod,)`): references to undefined names and fields. `locals` are
    the reports of a local variable that "may be" or "is not" defined, each with its file
    name; `errors` are the other reports. Each is the report's message text.
    """
    function qa_jet_reports(mod::Module)
        JET = Base.require(_QA_JET)
        result = Base.invokelatest(
            JET.report_package, mod; target_modules = (mod,), mode = :typo,
            toplevel_logger = nothing
        )
        return _qa_jet_split(JET, result)
    end

    """
        qa_jet_package(mod; broken = Pair{Regex, String}[], locals = Pair{Regex, String}[])

    Fail on every report of [`qa_jet_reports`](@ref) that no pattern lists. `broken` lists
    known reports as `pattern => reason`: the reports a pattern matches are a `@test_broken`
    (which turns into an error, an unexpected pass, once the report is gone). `locals` lists
    the local-variable reports that were checked and are not defects, as
    `pattern => reason`: JET does not follow a variable that a closure captures through a
    `Core.Box`, nor a variable assigned under the same condition that guards its use.
    """
    function qa_jet_package(
            mod::Module; broken = Pair{Regex, String}[], locals = Pair{
                Regex, String,
            }[]
        )
        Test = Base.require(_QA_TEST)
        r = qa_jet_reports(mod)
        listed(m, pats) = any(((p, _),) -> occursin(p, m), pats)
        unexpected = [
            filter(m -> !listed(m, broken), r.errors);
            filter(m -> !listed(m, locals), r.locals)
        ]
        isempty(unexpected) || @error "JET reports in $mod" unexpected
        Test.@test isempty(unexpected)
        for (p, _) in broken
            Test.@test_broken !any(m -> occursin(p, m), r.errors)
        end
        return nothing
    end

    """
        qa_jet_control()

    The negative control of [`qa_jet_package`](@ref): JET's analysis of a scratch module in
    a temporary file (`JET.report_file`, so nothing is loaded or cached), whose functions
    read an undefined global and a field their argument's type does not have (through
    `getfield`: JET does not report `p.y` on Julia 1.13, where `getproperty` throws the
    `FieldError`). Both are reported.
    """
    function qa_jet_control()
        Test = Base.require(_QA_TEST)
        JET = Base.require(_QA_JET)
        mktempdir() do dir
            file = joinpath(dir, "ScratchJET.jl")
            write(
                file, """
                module ScratchJET
                struct Point
                    x::Float64
                end
                reads_undefined(p::Point) = p.x + undefined_global_name
                reads_missing_field(p::Point) = getfield(p, :y)
                end
                """
            )
            result = Base.invokelatest(
                JET.report_file, file; analyze_from_definitions = true,
                mode = :typo, toplevel_logger = nothing
            )
            (; errors) = _qa_jet_split(JET, result)
            Test.@test any(m -> occursin("undefined_global_name", m), errors)
            Test.@test any(m -> occursin("no field `y`", m), errors)
        end
        return nothing
    end

    # `@inbounds` hides an out-of-bounds read unless Julia runs with `--check-bounds=yes`
    _qa_read_past_end(v::Vector{Int}) = @inbounds v[length(v) + 1]

    """
        qa_check_bounds_control()

    The negative control of the check-bounds lanes. Under `--check-bounds=yes`, a read one
    past the end of a vector inside `@inbounds` throws a `BoundsError`. With the environment
    variable `POTTS_CHECK_BOUNDS_LANE=true` (set by the CI lanes), the flag itself must be
    on, so a lane that lost it fails. Without the flag the read is not made (it is undefined
    behavior).
    """
    function qa_check_bounds_control()
        Test = Base.require(_QA_TEST)
        on = Base.JLOptions().check_bounds == 1
        get(ENV, "POTTS_CHECK_BOUNDS_LANE", "false") == "true" && Test.@test on
        on && Test.@test_throws BoundsError _qa_read_past_end([1, 2, 3])
        return on
    end

    """
        qa_explicit_imports(mod; nonpublic_explicit = (), nonpublic_qualified = (),
                            skip_owners = false, owner_skip = ())

    Run the five `ExplicitImports` hygiene checks on `mod` (including any loaded
    extensions). `owner_skip` adds module-pair exemptions (`From => Owner`) to
    `check_all_qualified_accesses_via_owners`'s and
    `check_all_qualified_accesses_are_public`'s `skip` lists alongside their defaults.
    """
    function qa_explicit_imports(
            mod::Module;
            nonpublic_explicit = (),
            nonpublic_qualified = (),
            skip_owners = false,
            owner_skip = ()
        )
        EI = Base.require(
            Base.PkgId(
                Base.UUID("7d51a73a-1435-4ff3-83d9-f097790105c7"),
                "ExplicitImports"
            )
        )
        Test = Base.require(
            Base.PkgId(Base.UUID("8dfed614-e22c-5e08-85e1-65c5234f0b40"), "Test")
        )
        Test.@test Base.invokelatest(EI.check_no_implicit_imports, mod) === nothing
        Test.@test Base.invokelatest(
            EI.check_all_explicit_imports_are_public, mod; ignore = nonpublic_explicit
        ) ===
            nothing
        Test.@test Base.invokelatest(EI.check_no_stale_explicit_imports, mod) === nothing
        if !skip_owners
            if isempty(owner_skip)
                Test.@test Base.invokelatest(
                    EI.check_all_qualified_accesses_via_owners,
                    mod
                ) === nothing
            else
                skip = (Base.invokelatest(EI.get_default_skip_pairs)..., owner_skip...)
                Test.@test Base.invokelatest(
                    EI.check_all_qualified_accesses_via_owners,
                    mod; skip
                ) === nothing
            end
        end
        if isempty(owner_skip)
            Test.@test Base.invokelatest(
                EI.check_all_qualified_accesses_are_public,
                mod; ignore = nonpublic_qualified
            ) === nothing
        else
            Test.@test Base.invokelatest(
                EI.check_all_qualified_accesses_are_public,
                mod; ignore = nonpublic_qualified, skip = (Base => Core, owner_skip...)
            ) === nothing
        end
        return nothing
    end

    function _qa_collect_docs_coverage(docs_dir::AbstractString)
        autodoc_modules = Set{String}()
        doc_entries = Set{String}()
        scan_dirs = [joinpath(docs_dir, "src"), joinpath(docs_dir, "models")]
        for d in scan_dirs
            isdir(d) || continue
            for (root, _, files) in walkdir(d), f in files
                (endswith(f, ".md") || endswith(f, ".jl")) || continue
                text = read(joinpath(root, f), String)
                for m in eachmatch(r"```@autodocs\s+(.*?)```"s, text)
                    mm = match(r"Modules\s*=\s*\[([^\]]+)\]", m[1])
                    mm === nothing && continue
                    for item in split(mm[1], ',')
                        s = strip(item)
                        isempty(s) || push!(autodoc_modules, s)
                    end
                end
                for m in eachmatch(r"```@docs\s*\n(.*?)```"s, text)
                    for line in split(m[1], '\n')
                        s = strip(line)
                        isempty(s) || push!(doc_entries, s)
                    end
                end
            end
        end
        return autodoc_modules, doc_entries
    end

    """
        qa_api_docs(mod; submodules = (), docs_dir = nothing, check_docs_blocks = true,
                    doc_module_names = String[], extra_documented = Symbol[])

    Verify that every public name in `mod` (and `submodules`) has a docstring via
    `Docs.undocumented_names`, and when `check_docs_blocks` is true, verify that `mod`
    is covered by `@autodocs` or `@docs` blocks under `docs_dir`.
    """
    function qa_api_docs(
            mod::Module;
            submodules = (),
            docs_dir = nothing,
            check_docs_blocks::Bool = true,
            doc_module_names::AbstractVector{<:AbstractString} = String[],
            extra_documented::AbstractVector{Symbol} = Symbol[]
        )
        Test = Base.require(
            Base.PkgId(Base.UUID("8dfed614-e22c-5e08-85e1-65c5234f0b40"), "Test")
        )
        Test.@test isempty(Docs.undocumented_names(mod; private = false))
        for sub in submodules
            Test.@test isempty(Docs.undocumented_names(sub; private = false))
        end
        if check_docs_blocks && docs_dir !== nothing && isdir(docs_dir)
            autodoc_modules, doc_entries = _qa_collect_docs_coverage(docs_dir)
            candidates = if isempty(doc_module_names)
                [string(nameof(mod))]
            else
                collect(String, doc_module_names)
            end
            if !any(in(autodoc_modules), candidates)
                public_names = [
                    n
                        for n in names(mod; all = false, imported = false)
                        if n !== nameof(mod) && !(n in extra_documented)
                ]
                prefix = string(nameof(mod), ".")
                missing_docs = [
                    n
                        for n in public_names
                        if !(string(n) in doc_entries) &&
                        !((prefix * string(n)) in doc_entries)
                ]
                Test.@test isempty(missing_docs)
            end
        end
        return nothing
    end

    """
        qa_missing_compat(project_file; own) -> Vector{String}

    The external dependencies of the project at `project_file` that have no `[compat]`
    entry, sorted. External means neither a standard library nor a package named in `own`
    (the workspace's own packages). A test project's dependencies are bounded like a
    package's, so a breaking upstream release fails resolution instead of the tests.
    """
    function qa_missing_compat(project_file::AbstractString; own)
        toml = Base.parsed_toml(project_file)
        compat = get(toml, "compat", Dict{String, Any}())
        std = readdir(Sys.STDLIB)
        return sort!(
            [
                n
                    for n in keys(get(toml, "deps", Dict{String, Any}()))
                    if !(n in std) && !(n in own) && !haskey(compat, n)
            ]
        )
    end

    """
        qa_missing_compat_control()

    The negative control for [`qa_missing_compat`](@ref): a scratch project with a bounded
    dependency, an unbounded one and a standard library must report the unbounded one only.
    """
    function qa_missing_compat_control()
        Test = Base.require(_QA_TEST)
        mktempdir() do dir
            file = joinpath(dir, "Project.toml")
            write(
                file, """
                [deps]
                Bounded = "5a4b3c2d-1e0f-4a9b-8c7d-6e5f4a3b2c1d"
                Unbounded = "0f1e2d3c-4b5a-4968-8776-a5b4c3d2e1f0"
                Test = "8dfed614-e22c-5e08-85e1-65c5234f0b40"

                [compat]
                Bounded = "1"
                """
            )
            Test.@test qa_missing_compat(file; own = ()) == ["Unbounded"]
        end
        return nothing
    end

    function _qa_exports(m::Module)
        return Set(n for n in names(m) if Base.isexported(m, n) && isdefined(m, n))
    end

    """
        qa_export_clashes(ours, upstream = ()) -> Vector{String}

    The exported names that clash when a user loads these modules together: a name exported
    by two modules, at least one of them in `ours`, bound to different objects (so `using`
    both leaves the name undefined in the user's session). A name re-exported as the same
    object is not a clash. One `"name: A, B"` per clash, sorted; empty when clean.
    """
    function qa_export_clashes(ours, upstream = ())
        mods = Module[ours..., upstream...]
        ex = Dict(m => _qa_exports(m) for m in mods)
        bad = String[]
        for (i, a) in enumerate(mods), b in mods[(i + 1):end]
            (a in ours || b in ours) || continue
            for n in intersect(ex[a], ex[b])
                getglobal(a, n) === getglobal(b, n) ||
                    push!(bad, "$n: $(nameof(a)), $(nameof(b))")
            end
        end
        return sort!(bad)
    end

    """
        qa_export_clash_control()

    The negative control for [`qa_export_clashes`](@ref): two scratch modules that export
    `shared` as different functions clash; one that re-exports the other's `shared` does
    not.
    """
    function qa_export_clash_control()
        Test = Base.require(_QA_TEST)
        a = Module(:ScratchExportsA)
        Core.eval(a, :(export shared; shared() = 1))
        b = Module(:ScratchExportsB)
        Core.eval(b, :(export shared; shared() = 2))
        c = Module(:ScratchExportsC)
        Core.eval(c, :(export shared; const shared = $(getglobal(a, :shared))))
        Test.@test Base.invokelatest(qa_export_clashes, (a,), (b,)) ==
            ["shared: ScratchExportsA, ScratchExportsB"]
        Test.@test isempty(Base.invokelatest(qa_export_clashes, (a,), (c,)))
        return nothing
    end

    const _QA_TESTMOD = Base.require(_QA_TEST)

    # A test set that keeps its results to itself: the controls run a guard on a planted
    # defect inside one and require it to fail, without failing the enclosing test set. Test
    # sets nested in it take its type and report to it; the outermost reports to no one.
    struct _QACapture <: _QA_TESTMOD.AbstractTestSet
        description::String
        results::Vector{Any}
    end
    _QACapture(description; kw...) = _QACapture(string(description), Any[])
    _QA_TESTMOD.record(ts::_QACapture, r) = (push!(ts.results, r); r)
    function _QA_TESTMOD.finish(ts::_QACapture)
        parent = _QA_TESTMOD.get_testset()
        parent isa _QACapture && _QA_TESTMOD.record(parent, ts)
        return ts
    end
    function _qa_flatten(r)
        return if r isa _QACapture
            reduce(vcat, map(_qa_flatten, r.results); init = Any[])
        else
            Any[r]
        end
    end

    # (defined through `Core.eval`: `@testset` is expanded once Test is loaded)
    Core.eval(
        @__MODULE__, quote
            """
                qa_failures(f) -> Vector

            Run `f()` (a guard) in a test set of its own and return its failed and errored
            results (`Test.Fail`, `Test.Error`), including an exception `f` throws outside a
            test. The enclosing test set does not see them: a negative control requires them
            to be non-empty.
            """
            function qa_failures(f)
                ts = _QA_TESTMOD.@testset _QACapture "negative control" begin
                    f()
                end
                return filter(
                    r -> r isa Union{_QA_TESTMOD.Fail, _QA_TESTMOD.Error},
                    _qa_flatten(ts)
                )
            end
        end
    )

    # ModelingToolkit's public system interface, walked on one system. The calls are
    # ModelingToolkitBase's public `AbstractSystem` interface (version 1.77):
    #   - `nameof` and `get_systems`, the two methods every system type must answer (the
    #     `AbstractSystem` docstring);
    #   - the exported accessors `independent_variables`, `unknowns`, `parameters`,
    #     `observed`, `equations`, `full_equations`, `initial_conditions`, `bindings` and
    #     `guesses`, and the scalar extension point `independent_variable`;
    #   - the public `inputs`, `outputs`, `iscomplete` and `does_namespacing`;
    #   - the metadata functions `getmetadata`, `hasmetadata`, `setmetadata`;
    #   - the exported operations `@named` (with an index range), `extend`, `compose` (and
    #     `∘`), `complete`, `toggle_namespacing` and `rename`;
    #   - `mtkcompile` and its keywords.
    # Each call must give a value of MTK's kind, or refuse with an `ArgumentError`: never a
    # `FieldError`, a `MethodError` or a stack overflow, which are not answers a user can
    # act on. Defined only where the including module has `ModelingToolkitBase` (its
    # `@named` is expanded when the helper is defined).
    if isdefined(@__MODULE__, :ModelingToolkitBase) &&
            !isdefined(@__MODULE__, :qa_mtk_system_interface)
        Core.eval(
            @__MODULE__, quote
                """A metadata key that no system sets."""
                struct MTKInterfaceKey end

                """The value of `f()`, or the exception it throws."""
                function mtk_outcome(f)
                    try
                        return f()
                    catch err
                        return err
                    end
                end

                """
                Whether `x` is a value, or the `ArgumentError` of a refusal (not another
                exception).
                """
                mtk_answered(x) = !(x isa Exception) || x isa ArgumentError

                """
                    qa_mtk_system_interface(sys; rebuild, component)

                Walk MTK's public system interface on `sys` (see the list above).
                `rebuild(; name)` builds the same model under `name` (for
                `@named models[1:2]` and `extend`), and `component` is an MTK `System` that
                `compose(sys, [component])` adds. Every call must answer (`mtk_answered`),
                and the values must have MTK's types and agree with each other.
                """
                function qa_mtk_system_interface(sys; rebuild, component)
                    M = ModelingToolkitBase
                    Test.@testset "accessors" begin
                        Test.@test nameof(sys) isa Symbol
                        Test.@test mtk_outcome(() -> M.get_systems(sys)) isa AbstractVector
                        for f in (M.equations, M.full_equations, M.observed)
                            Test.@test mtk_outcome(() -> f(sys)) isa
                                AbstractVector{<:M.Equation}
                        end
                        for f in (
                                M.unknowns, M.parameters, M.inputs, M.outputs,
                                M.independent_variables,
                            )
                            Test.@test mtk_outcome(() -> f(sys)) isa AbstractVector
                        end
                        for f in (M.initial_conditions, M.bindings, M.guesses)
                            Test.@test mtk_outcome(() -> f(sys)) isa AbstractDict
                        end
                        iv = mtk_outcome(() -> M.independent_variable(sys))
                        Test.@test !(iv isa Exception) && iv !== nothing
                        Test.@test isequal(M.independent_variables(sys), [iv])
                    end
                    Test.@testset "completeness and namespacing" begin
                        complete = mtk_outcome(() -> M.iscomplete(sys))
                        namespacing = mtk_outcome(() -> M.does_namespacing(sys))
                        Test.@test complete isa Bool && namespacing isa Bool
                        # `does_namespacing` says what `sys.p` is: the parameter itself, or
                        # a namespaced copy
                        p = first(M.parameters(sys))
                        name = Symbol(M.getname(p))
                        Test.@test isequal(M.unwrap(getproperty(sys, name)), M.unwrap(p)) ==
                            !namespacing
                        done = mtk_outcome(() -> M.complete(sys))
                        Test.@test done isa M.AbstractSystem && M.iscomplete(done) &&
                            nameof(done) === nameof(sys)
                        Test.@test mtk_answered(
                            mtk_outcome(() -> M.complete(sys; split = false))
                        )
                        Test.@test mtk_answered(
                            mtk_outcome(() -> M.toggle_namespacing(sys, false))
                        )
                    end
                    Test.@testset "metadata" begin
                        Test.@test mtk_outcome(
                            () -> M.getmetadata(sys, MTKInterfaceKey, :none)
                        ) ===
                            :none
                        Test.@test mtk_outcome(
                            () -> M.hasmetadata(sys, MTKInterfaceKey)
                        ) ===
                            false
                        set = mtk_outcome(() -> M.setmetadata(sys, MTKInterfaceKey, 42))
                        Test.@test set isa typeof(sys) &&
                            M.getmetadata(set, MTKInterfaceKey, :none) == 42 &&
                            M.hasmetadata(set, MTKInterfaceKey) &&
                            nameof(set) === nameof(sys)
                    end
                    Test.@testset "rename, @named with an index range, compose, \
                        extend" begin
                        renamed = mtk_outcome(() -> M.rename(sys, :renamed))
                        Test.@test renamed isa typeof(sys) && nameof(renamed) === :renamed
                        several = mtk_outcome(
                            () -> (
                                ModelingToolkitBase.@named models[1:2] = rebuild(); models
                            )
                        )
                        Test.@test several isa AbstractVector &&
                            nameof.(several) == [:models_1, :models_2]
                        composed = mtk_outcome(() -> M.compose(sys, [component]))
                        Test.@test composed isa M.AbstractSystem &&
                            nameof(composed) === nameof(sys) &&
                            length(M.unknowns(composed)) ==
                            length(M.unknowns(sys)) + length(M.unknowns(component))
                        # a system with `sys` as its component, alone or among other
                        # systems: a composed system, or a refusal naming the route
                        Test.@test mtk_answered(
                            mtk_outcome(() -> M.compose(component, [sys]))
                        )
                        Test.@test mtk_answered(
                            mtk_outcome(
                                () -> M.compose(
                                    component, [rebuild(; name = :other), sys]
                                )
                            )
                        )
                        Test.@test mtk_answered(mtk_outcome(() -> component ∘ sys))
                        Test.@test mtk_answered(
                            mtk_outcome(
                                () -> M.System(
                                    M.Equation[], M.independent_variable(sys);
                                    name = :outer, systems = [sys]
                                )
                            )
                        )
                        extended = mtk_outcome(
                            () -> M.extend(
                                rebuild(; name = :extension), rebuild(; name = :base)
                            )
                        )
                        Test.@test extended isa typeof(sys) &&
                            nameof(extended) === :extension &&
                            Set(M.getname.(M.parameters(extended))) ==
                            Set(M.getname.(M.parameters(sys)))
                    end
                    Test.@testset "mtkcompile" begin
                        compiled = mtk_outcome(() -> M.mtkcompile(sys))
                        Test.@test compiled isa M.AbstractSystem &&
                            M.iscomplete(compiled) &&
                            nameof(compiled) === nameof(sys)
                        for f in (M.equations, M.observed)
                            Test.@test mtk_outcome(() -> f(compiled)) isa
                                AbstractVector{<:M.Equation}
                        end
                        for f in (
                                M.unknowns, M.parameters, M.inputs, M.outputs,
                                M.get_systems,
                            )
                            Test.@test mtk_outcome(() -> f(compiled)) isa AbstractVector
                        end
                        Test.@test isequal(
                            mtk_outcome(() -> M.independent_variable(compiled)),
                            M.independent_variable(sys)
                        )
                        Test.@test mtk_outcome(
                            () -> M.getmetadata(compiled, MTKInterfaceKey, :none)
                        ) ===
                            :none
                        # MTK's keywords: compiled, or refused by name
                        for kw in ((; simplify = false), (; inputs = [], outputs = []))
                            Test.@test mtk_answered(
                                mtk_outcome(() -> M.mtkcompile(sys; kw...))
                            )
                        end
                        # MTK's operations on the compiled system: a value, or a refusal
                        # naming the route
                        Test.@test mtk_answered(
                            mtk_outcome(() -> M.rename(compiled, :renamed))
                        )
                        Test.@test mtk_answered(
                            mtk_outcome(() -> M.compose(compiled, [component]))
                        )
                        Test.@test mtk_answered(
                            mtk_outcome(() -> M.compose(component, [compiled]))
                        )
                        Test.@test mtk_answered(mtk_outcome(() -> component ∘ compiled))
                        Test.@test mtk_answered(
                            mtk_outcome(
                                () -> M.extend(
                                    compiled, rebuild(;
                                        name = :base
                                    )
                                )
                            )
                        )
                        Test.@test mtk_answered(
                            mtk_outcome(
                                () -> M.setmetadata(
                                    compiled, MTKInterfaceKey, 42
                                )
                            )
                        )
                        Test.@test mtk_answered(
                            mtk_outcome(() -> M.toggle_namespacing(compiled, false))
                        )
                        Test.@test mtk_answered(mtk_outcome(() -> M.complete(compiled)))
                    end
                    return nothing
                end

                """
                A system type that answers `nameof` and nothing else (the control's defect).
                """
                struct _QAScratchSystem <: ModelingToolkitBase.AbstractSystem
                    name::Symbol
                end
                Base.nameof(s::_QAScratchSystem) = s.name

                """
                    qa_mtk_system_interface_control()

                The negative control for [`qa_mtk_system_interface`](@ref): a system type
                that answers `nameof` but has no other accessor fails the walk.
                """
                function qa_mtk_system_interface_control()
                    M = ModelingToolkitBase
                    sys = _QAScratchSystem(:scratch)
                    bad = qa_failures(
                        () -> qa_mtk_system_interface(
                            sys; rebuild = (; name = :r) -> _QAScratchSystem(name),
                            component = sys
                        )
                    )
                    Test.@test !isempty(bad)
                    return nothing
                end
            end
        )
    end

    const _QA_SCIMLBASE = Base.PkgId(
        Base.UUID("0bca4576-84f4-4d90-8ffe-ffa030f20462"),
        "SciMLBase"
    )

    """
        qa_sciml_interface(prob, alg; kw = (;), h, stop, nwin, tf, state_copy, live_write!,
                           callbacks = nothing)

    SciMLBase's problem, integrator and solution interface on one owned path: `init`,
    `step!(integ, h, true)` landing on `t + h`, `add_tstop!` (landed on at `stop`),
    `check_error`, the stats, iteration (one step per window, `nwin` windows to `tf`), the
    default saves (every step) and fewer with `save_everystep = false`, `sol(t)` at a save,
    the refusal of an unknown keyword, and a write into the live state
    (`live_write!(integ)`) followed by `derivative_discontinuity!` changing the next steps
    (`state_copy(integ)` compares two runs). `kw` are the solve keywords of `alg`. With
    `callbacks = (; preset, periodic, times, period, want)` (DiffEqCallbacks' constructors),
    `PresetTimeCallback` fires at `times` and `PeriodicCallback` every `period`, first at
    `want`.
    """
    function qa_sciml_interface(
            prob, alg; kw = (;), h, stop, nwin, tf, state_copy, live_write!,
            callbacks = nothing
        )
        S = Base.require(_QA_SCIMLBASE)
        Test.@test S.isinplace(prob) === true

        integ = S.init(prob, alg; kw..., save_everystep = false)
        S.step!(integ, h, true)
        Test.@test integ.t ≈ h
        S.add_tstop!(integ, stop)
        while integ.t < stop - 1.0e-9
            S.step!(integ)
        end
        Test.@test integ.t ≈ stop
        # a healthy run in progress
        Test.@test S.check_error(integ) == S.ReturnCode.Success
        Test.@test integ.sol.retcode == S.ReturnCode.Default
        Test.@test S.has_stats(integ) && integ.stats !== nothing

        # iteration runs one step per window to the end of the time span
        fresh = S.init(prob, alg; kw..., save_everystep = false)
        n = 0
        for _ in fresh
            n += 1
        end
        Test.@test n == nwin && fresh.t ≈ tf
        Test.@test S.successful_retcode(fresh.sol)

        if callbacks !== nothing
            hits = Float64[]
            S.solve(
                prob, alg; kw..., save_everystep = false,
                callback = callbacks.preset(callbacks.times, i -> push!(hits, i.t))
            )
            Test.@test hits ≈ callbacks.times
            per = Float64[]
            S.solve(
                prob, alg; kw..., save_everystep = false,
                callback = callbacks.periodic(i -> push!(per, i.t), callbacks.period)
            )
            Test.@test per[1:length(callbacks.want)] ≈ callbacks.want &&
                all(t -> t <= tf + 1.0e-9, per)
        end

        # the default saves every step (SciML); `save_everystep = false` saves the ends
        sol = S.solve(prob, alg; kw...)
        Test.@test length(sol.t) == nwin + 1
        Test.@test length(S.solve(prob, alg; kw..., save_everystep = false).t) == 2
        Test.@test sol(sol.t[2]) == sol.u[2]

        # an unknown keyword is refused
        Test.@test_throws ArgumentError S.solve(prob, alg; kw..., not_a_keyword = 1)

        # a write into the live state, then `derivative_discontinuity!`, changes the next
        # step
        a = S.init(prob, alg; kw..., save_everystep = false)
        b = S.init(prob, alg; kw..., save_everystep = false)
        S.step!(a)
        S.step!(b)
        live_write!(a)
        S.derivative_discontinuity!(a, true)
        for _ in 1:3
            S.step!(a)
            S.step!(b)
        end
        Test.@test state_copy(a) != state_copy(b)
        return nothing
    end

    # the control's defect: a problem whose integrator steps but has no `add_tstop!` and no
    # stats
    struct _QAScratchProblem end
    mutable struct _QAScratchIntegrator
        t::Float64
    end

    """
        qa_sciml_interface_control()

    The negative control for [`qa_sciml_interface`](@ref): a problem whose integrator
    answers `init` and `step!` but nothing else fails it.
    """
    function qa_sciml_interface_control()
        S = Base.require(_QA_SCIMLBASE)
        Core.eval(
            @__MODULE__, quote
                $S.isinplace(::_QAScratchProblem) = true
                $S.init(::_QAScratchProblem, alg; kw...) = _QAScratchIntegrator(0.0)
                $S.step!(i::_QAScratchIntegrator, h = 1.0, stop = false) = (
                    i.t += h; nothing
                )
            end
        )
        bad = qa_failures(
            () -> Base.invokelatest(
                qa_sciml_interface, _QAScratchProblem(), nothing; h = 1.0, stop = 3.0,
                nwin = 1, tf = 1.0,
                state_copy = i -> i.t, live_write! = i -> nothing
            )
        )
        Test.@test !isempty(bad)
        Test.@test any(r -> occursin("add_tstop!", sprint(show, r)), bad)
        return nothing
    end

end
