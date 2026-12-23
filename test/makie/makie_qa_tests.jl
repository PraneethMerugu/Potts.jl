# The quality checks of the Makie extensions (D-410), where Makie is loaded: the QA items of
# the packages do not load it, so their extension checks do not see these two. Type piracy,
# imports, ambiguities, methods on the stubs, and the load orders in fresh processes.

@testsetup module MakieQA
using Test, Potts, CairoMakie, SciMLBase
using Potts: CorePotts, LatticeFields, LatticePDE
using CairoMakie: Makie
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
    using Potts
    for (parent, name) in EXTENSIONS
        @test extension(parent, name) isa Module
    end
    for (parent, stubs) in STUBS, name in stubs
        f = getglobal(parent, name)
        # a recipe whose name does not match the stub gives the stub no method
        @test (name, length(methods(f)) > 0) == (name, true)
        # the packages above export the same function
        @test Base.isexported(Potts, name) && getglobal(Potts, name) === f
        # the documentation is the stub's: a recipe adds "No docstring defined." without one
        text = string(Base.Docs.doc(Base.Docs.Binding(parent, name)))
        @test occursin("# Arguments", text) && !occursin("No docstring defined", text)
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
        :convert_arguments,          # the conversion of a source for a plot type
        :used_attributes,            # the keywords that a conversion takes
        :plottype,                   # the default plot type of a source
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
        :data_limits, :boundingbox,  # the limits of the axis
        :ResolveException,           # the wrapper of an error in a recipe (D-302)
        :CURRENT_FIGURE,             # reset after the precompile workload
        :update_state_before_display!,          # the workload draws without a backend
    )
    # the extension depends on Makie alone, so it reaches the packages of Makie's own
    # interface through it
    through = (
        Makie => Makie.ColorTypes, Makie => Makie.GeometryBasics,
        Makie => Makie.ComputePipeline,
    )
    for (parent, name) in EXTENSIONS
        qa_explicit_imports(
            extension(parent, name); nonpublic_explicit = makie_hooks,
            nonpublic_qualified = makie_hooks, owner_skip = through
        )
    end
end

@testitem "Makie extensions: no method ambiguities" setup = [MakieQA] tags = [
    :makie,
] begin
    using .MakieQA: EXTENSIONS, extension, Makie, SciMLBase, CorePotts, LatticeFields
    using Aqua: Aqua
    exts = [extension(parent, name) for (parent, name) in EXTENSIONS]
    sciml = Base.get_extension(SciMLBase, :SciMLBaseMakieExt)
    @test sciml isa Module
    found = Test.detect_ambiguities(
        Makie, SciMLBase, sciml, CorePotts, LatticeFields, exts...; recursive = true
    )
    of_ours(m) = parentmodule(m) in exts
    # A conversion of a solution for every plot type is ambiguous with Makie's conversions
    # of any argument for one plot type (`qqnorm(sol)`). SciMLBase's recipe has the same
    # pairs for every solution, so they are not ours to resolve.
    recipe = Aqua.Piracy.all_methods(sciml)
    inherited(m) = any(s -> Base.isambiguous(s, m), recipe)
    ambiguous = filter(found) do (a, b)
        (of_ours(a) || of_ours(b)) || return false
        of_ours(a) && of_ours(b) && return true
        return !inherited(of_ours(a) ? b : a)
    end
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
        "CorePotts" => "using CorePotts", "Potts" => "using Potts",
        "LatticeFields" => "const LatticeFields = Base.require(Base.PkgId(Base.UUID(\
            \"27141c10-c94d-4a11-8a68-94c33ddb5bc4\"), \"LatticeFields\"))",
        "LatticePDE" => "const LatticePDE = Base.require(Base.PkgId(Base.UUID(\
            \"8c13e429-a5cc-4e77-8f91-d2d1c866aeb6\"), \"LatticePDE\"))",
    )
    # the stubs that a package exports, and the extensions that load with it and Makie
    lattice = ["pottsplot", "pottsboundaries", "contactmap"]
    cases = Dict(
        "CorePotts" => (lattice, [:CorePottsMakieExt, :LatticeFieldsMakieExt]),
        "Potts" => ([lattice; "fieldplot"], [:CorePottsMakieExt, :LatticeFieldsMakieExt]),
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
