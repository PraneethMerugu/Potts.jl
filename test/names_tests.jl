# The public names of the packages: exported and public names and the keywords of the
# algorithm constructors are ASCII (`Δ`, the notation alias of `laplacian`, is the one
# exception), the old names of the conformance renames stay removed, and no export clashes
# with a package that a user loads beside ours. The checks are in shared/names_checks.jl;
# add a package here with its own allowlists. The plot functions are here too: they are
# names of CorePotts and LatticeFields, whether or not Makie is loaded.

@testsetup module NamesSetup
using PottsDynamics, CorePotts, PottsModels
include(joinpath(@__DIR__, "shared", "names_checks.jl"))
const LF = PottsDynamics.LatticeFields
const LP = PottsDynamics.LatticePDE
const LF_MODULES = (LF, LF.IR, LF.Compile, LF.Schedule, LF.Exec, LF.Solvers, LF.Problems)
end

@testitem "field libraries: exported and public names are ASCII" setup = [
    NamesSetup,
] tags = [
    :potts, :names,
] begin
    using .NamesSetup: LF_MODULES, LP, non_ascii_names
    @testset "field libraries: exported and public names are ASCII" begin
        for mod in LF_MODULES
            @test isempty(non_ascii_names(mod)) ||
                (println(mod, ": ", non_ascii_names(mod)); false)
        end
        @test non_ascii_names(LP) == [:Δ]
        @test non_ascii_names(LP; allow = (:Δ,)) == Symbol[]
        @test LP.Δ === LP.laplacian && !Base.isexported(LP, :Δ)
    end
end

@testitem "field libraries: the keywords of the algorithm constructors are ASCII" setup = [
    NamesSetup,
] tags = [
    :potts, :names,
] begin
    using .NamesSetup: LF, LP
    @testset "field libraries: the keywords of the algorithm constructors are ASCII" begin
        P, S = LF.Problems, LF.Solvers
        ctors = (
            P.ExplicitEuler, P.ExplicitMap, P.LatticeNewton, P.BackwardEuler,
            P.CrankNicolson, P.BDF2, P.QuasiSteady, P.FieldGroups,
            S.LatticePCG, S.LatticeGMRES, S.LatticeMultigrid, LP.LatticeDiscretization,
        )
        function kwargs(f)
            return unique!(
                reduce(vcat, (Base.kwarg_decl(m) for m in methods(f)); init = Symbol[])
            )
        end
        for f in ctors
            kws = kwargs(f)
            @test !isempty(kws) || f === P.ExplicitMap
            @test all(
                k -> isascii(String(k)) || (f === P.LatticeNewton && k === :κ),
                kws
            ) ||
                (println(f, ": ", kws); false)
        end
        # the solver keywords have their SciML names; the window `dt` is a keyword of
        # `solve`
        @test :linsolve in kwargs(P.BackwardEuler)
        @test :κ in kwargs(P.LatticeNewton) && :max_iter in kwargs(P.LatticeNewton) &&
            :check_div in kwargs(P.LatticeNewton)
        @test :maxiters in kwargs(S.LatticePCG) && :reltol in kwargs(S.LatticePCG)
        @test :gmres_restart in kwargs(S.LatticeGMRES)
        @test :dt ∉ kwargs(P.ExplicitEuler)
    end
end

@testitem "field libraries: the renamed names are gone" setup = [NamesSetup] tags = [
    :potts, :names,
] begin
    using .NamesSetup: LF, LP, PottsDynamics
    @testset "field libraries: the renamed names are gone" begin
        removed = (
            LF.Problems => (:FieldAlgorithm, :ImplicitAlgorithm, :PolicyTexts, :LatticeMG),
            LF.IR => (:BRule,),
            LF.Solvers => (:V, :Multigrid),
            LP => (
                :at, :at2, :AdvectionScheme, :jacobian_sparsity,
                :LatticeMG, :PottsEntity, :get_potts_entity, :Multigrid,
            ),
            PottsDynamics => (:at, :at2, :Multigrid),
        )
        for (mod, ns) in removed, n in ns
            @test !isdefined(mod, n) || (println(mod, ".", n, " is still defined"); false)
        end
        # their replacements
        @test LF.Problems.AbstractImplicitFieldAlgorithm <:
        LF.Problems.AbstractFieldAlgorithm
        @test isabstracttype(LF.Problems.AbstractPolicyTexts) &&
            isabstracttype(LF.IR.AbstractBoundaryRule)
        @test isabstracttype(LP.AbstractAdvectionScheme) &&
            LP.Upwind1 <: LP.AbstractAdvectionScheme
        @test LF.Solvers.VCycle(2, 2) isa LF.Solvers.VCycle &&
            LP.LatticeMultigrid === LF.Problems.LatticeMultigrid
        @test LP.field_jacobian_sparsity === LF.Problems.field_jacobian_sparsity
        @test Base.ispublic(PottsDynamics, :PottsEntity) &&
            !Base.isexported(PottsDynamics, :PottsEntity)
        @test Base.ispublic(PottsDynamics, :get_potts_entity) &&
            !Base.isexported(PottsDynamics, :get_potts_entity)
    end
end

@testitem "field libraries: no export clashes with the packages a user loads beside \
    them" setup = [NamesSetup] tags = [
    :potts, :names,
] begin
    using .NamesSetup: LF, LP, CLASH_PACKAGES, manifest_package, export_clashes
    @testset "field libraries: no export clashes with the packages a user loads beside \
        them" begin
        others = [manifest_package(p) for p in CLASH_PACKAGES]
        @test export_clashes(LF, others) == Pair{Symbol, Symbol}[]
        # `Grid` (the lattice of a discretization) is kept by ruling: Graphs exports a graph
        # generator of that name, and a user who loads both qualifies one
        @test export_clashes(LP, others) == [:Grid => :Graphs]
        @test export_clashes(LP, others; allow = (:Grid => :Graphs,)) ==
            Pair{Symbol, Symbol}[]
    end
end

@testitem "packages: exported and public names are ASCII" setup = [NamesSetup] tags = [
    :potts, :names,
] begin
    using .NamesSetup: PottsDynamics, CorePotts, PottsModels, non_ascii_names
    @testset "packages: exported and public names are ASCII" begin
        for mod in (
                CorePotts, PottsDynamics, PottsDynamics.Layouts, PottsModels,
                PottsModels.Analysis,
            )
            @test isempty(non_ascii_names(mod)) ||
                (println(mod, ": ", non_ascii_names(mod)); false)
        end
    end
end

@testitem "packages: the renamed names are gone" setup = [NamesSetup] tags = [
    :potts,
    :names,
] begin
    using .NamesSetup: PottsDynamics, CorePotts, PottsModels
    @testset "packages: the renamed names are gone" begin
        removed = (
            CorePotts => (
                :shape, :neighbors, :contact, :Ball, :MeanFold,
                :CPMAlgorithm, :AcceptanceLaw, :RelationSpec,
                :TrackDeltaH, :BLOCK_GRAIN, :FUSE_SITES, :FUSE_CELLS,
            ),
            PottsDynamics => (:wrap,),
            PottsModels => (
                :fortuna_layout, :fortuna_lattice, :merks2008_sprout, :merks2008_denovo,
            ),
            PottsModels.Analysis => (:msd, :furth_msd, :trapz, :components),
        )
        for (mod, ns) in removed, n in ns
            @test !isdefined(mod, n) || (println(mod, ".", n, " is still defined"); false)
        end
        # their replacements
        @test :ownership in fieldnames(CorePotts.CPMState) &&
            :σ ∉ fieldnames(CorePotts.CPMState)
        @test isabstracttype(CorePotts.AbstractCPMAlgorithm) &&
            CorePotts.SequentialCPM <: CorePotts.AbstractCPMAlgorithm
        @test isabstracttype(CorePotts.AbstractAcceptanceLaw) &&
            isabstracttype(CorePotts.AbstractRelationSpec)
        @test isabstracttype(CorePotts.AbstractNeighborhoodMean)
        for n in (:cell_shape, :contact_neighbors, :EuclideanBall)
            @test Base.isexported(CorePotts, n)
        end
        @test Base.ispublic(CorePotts, :TrackEnergyChange)
        @test :accepted_energy_change in fieldnames(CorePotts.PottsStats) &&
            :accepted_ΔH ∉ fieldnames(CorePotts.PottsStats)
        # names that clash with a package loaded beside PottsDynamics are public, not
        # exported
        for n in (
                :declared_parameters, :declared_variables, :RK4, :wrap_system, :anneal,
                :Layouts,
            )
            @test Base.ispublic(PottsDynamics, n) && !Base.isexported(PottsDynamics, n)
        end
        @test !isdefined(PottsDynamics, :parameters) ||
            !Base.isexported(PottsDynamics, :parameters)
        @test !isdefined(PottsDynamics, :variables) ||
            !Base.isexported(PottsDynamics, :variables)
        for n in (
                :mean_squared_displacement, :furth_mean_squared_displacement,
                :trapezoid_integral,
            )
            @test Base.isexported(PottsModels.Analysis, n)
        end
        # D-395 N15, N16: `*_layout` returns a layout, `*_state` an operating point
        for n in (
                :fortuna_state, :fortuna_dims, :merks2008_sprout_layout,
                :merks2008_denovo_layout,
            )
            @test Base.isexported(PottsModels, n)
        end
        @test Base.isexported(PottsModels.Analysis, :contact_components)
        # D-395 N10: names the docs teach are public, not exported
        for n in (:lookup, :t, :D, :Fields)
            @test Base.ispublic(PottsDynamics, n) && !Base.isexported(PottsDynamics, n)
        end
        @test Base.ispublic(CorePotts, :link_store) &&
            !Base.isexported(CorePotts, :link_store)
    end
end

@testitem "packages: the plot functions and their re-exports" setup = [NamesSetup] tags = [
    :potts,
    :names,
] begin
    using .NamesSetup: PottsDynamics, CorePotts, LF, LP
    @testset "packages: the plot functions and their re-exports" begin
        # D-410: one package owns each plot function, and the packages above it export the
        # same function, so `using` two of them does not clash
        lattice = (
            :pottsplot, :pottsplot!, :pottsboundaries, :pottsboundaries!, :contactmap,
            :contactmap!,
        )
        fields = (:fieldplot, :fieldplot!)
        for (owner, ns, others) in (
                (CorePotts, lattice, (PottsDynamics,)), (LF, fields, (LP, PottsDynamics)),
            )
            for n in ns
                f = getglobal(owner, n)
                @test (n, f isa Function && parentmodule(f) === owner) == (n, true)
                for mod in (owner, others...)
                    @test (mod, n, Base.isexported(mod, n)) == (mod, n, true)
                    @test getglobal(mod, n) === f
                end
            end
        end
        # a package that does not own the lattice does not export its plots
        for n in lattice, mod in (LF, LP)
            @test !isdefined(mod, n)
        end
        # the recipes add no other names to the packages: `Makie.Plot{pottsplot}` is the
        # public spelling of the plot type
        for mod in (
                    PottsDynamics, CorePotts, LF, LP,
                ), n in (:PottsPlot, :FieldPlot, :ContactMap)
            @test !Base.isexported(mod, n)
        end
        # the names of MakiePotts that Makie's own functions replace are gone
        removed = (
            :renderframe, :renderframes, :RenderChannel, :RenderRequest, :record_potts,
            :record_field, :explore_potts, :potts_legend, :potts_theme, :pottsvolume,
            :pottsvolume!,
        )
        for mod in (PottsDynamics, CorePotts, LF, LP), n in removed
            @test !isdefined(mod, n) || (println(mod, ".", n, " is still defined"); false)
        end
    end
end

@testitem "packages: the layout words are opt-in" setup = [NamesSetup] tags = [
    :potts,
    :names,
] begin
    using .NamesSetup: PottsDynamics
    @testset "packages: the layout words are opt-in" begin
        words = (
            :AbstractLayout, :Tiling, :Scattered, :Border, :InsertUntil,
            :overlay, :layout, :HyperSphere, :Circle,
            :Sphere, :Point, :Center, :RandomPoints, :Voronoi, :Eden,
            :Splits, :Interior, :Fill, :Objects, :Group,
        )
        for n in words
            @test Base.isexported(PottsDynamics.Layouts, n) &&
                !Base.isexported(PottsDynamics, n)
            # the layout words are PottsDynamics's own (public there too); the shapes are
            # GeometryBasics'
            isdefined(PottsDynamics, n) &&
                @test getglobal(PottsDynamics.Layouts, n) === getglobal(PottsDynamics, n)
        end
        for n in (:HyperSphere, :Circle, :Sphere, :Point)
            @test parentmodule(getglobal(PottsDynamics.Layouts, n)) !== PottsDynamics
        end
    end
end

@testitem "packages: the Experimental API page and the experimental notes agree" setup = [
    NamesSetup,
] tags = [:potts, :names] begin
    using .NamesSetup: PottsDynamics, CorePotts, PottsModels, LF, LP
    include(joinpath(@__DIR__, "shared", "experimental_checks.jl"))
    @testset "packages: the Experimental API page and the experimental notes agree" begin
        roots = Dict(
            :PottsDynamics => PottsDynamics, :CorePotts => CorePotts, :LatticePDE => LP,
            :LatticeFields => LF, :PottsModels => PottsModels,
        )
        mods = unique!(
            reduce(vcat, own_modules.((PottsDynamics, CorePotts, LP, LF, PottsModels)))
        )
        rows = experimental_rows()
        listed = Set{Base.Docs.Binding}()
        # the model language: every word is a section macro, a DSL entry or a built-in; a
        # word with a binding of our own is that binding (`neighbors` can be another
        # package's function)
        for w in rows["The model language"]
            s = Symbol(w)
            known = s in PottsDynamics.SECTIONS || hasproperty(PottsDynamics.DSL, s) ||
                s in PottsDynamics.BUILTIN_NAMES
            @test (w, known) == (w, true)
            (startswith(w, "@") || !isdefined(PottsDynamics, s)) && continue
            b = Base.Docs.Binding(PottsDynamics, s)
            b.mod in mods && has_docstring(b) && push!(listed, b)
        end
        for (section, ns) in rows, q in ns
            section == "The model language" && continue
            b = experimental_binding(roots, q)
            # a root that is not one of ours is a typo, or a removed package
            @test (q, b !== nothing) == (q, true)
            b === nothing && continue
            @test (q, isdefined(b.mod, b.var) && has_docstring(b)) == (q, true)
            push!(listed, b)
        end
        @test length(listed) >= 150
        for b in listed
            @test (b, has_experimental_note(b)) == (b, true)
        end
        for b in noted_bindings(mods)
            @test (b, b in listed) == (b, true)
        end
    end
end

@testitem "packages: the DSL names are ASCII, primes are aliases" setup = [
    NamesSetup,
] tags = [
    :potts, :names,
] begin
    using PottsDynamics
    @testset "packages: the DSL names are ASCII, primes are aliases" begin
        @test all(n -> isascii(String(n)), PottsDynamics.BUILTIN_NAMES)
        @test all(n -> isascii(String(n)), keys(PottsDynamics.DSL))
        @test :neighbor_kind in PottsDynamics.BUILTIN_NAMES &&
            :neighbor_owner in PottsDynamics.BUILTIN_NAMES
        @potts_model NamesAscii begin
            @kinds medium dark light
            @parameters J[kind, kind] = [0.0 2.0 2.0; 2.0 1.0 3.0; 2.0 3.0 1.0]
            @variables c(site) = 0.0
            @lattice Lattice((24, 24))
            @sweep Metropolis(; temperature = 1.0)
            @energy contacts =>
                J[kind, neighbor_kind] + (owner == neighbor_owner) + c * neighbor(c)
        end
        @potts_model NamesPrimed begin
            @kinds medium dark light
            @parameters J[kind, kind] = [0.0 2.0 2.0; 2.0 1.0 3.0; 2.0 3.0 1.0]
            @variables c(site) = 0.0
            @lattice Lattice((24, 24))
            @sweep Metropolis(; temperature = 1.0)
            @energy contacts => J[kind, kind′] + (owner == owner′) + c * c′
        end
        @named ascii = NamesAscii()
        @named primed = NamesPrimed()
        @test string.(last.(PottsDynamics.hamiltonian(ascii))) ==
            string.(last.(PottsDynamics.hamiltonian(primed)))
        @test occursin(
            "neighbor_kind", string(last(only(PottsDynamics.hamiltonian(ascii))))
        )
        # a model needs a name, as an MTK system does
        @test_throws UndefKeywordError NamesAscii()
    end
end

@testitem "packages: no export clashes with the packages a user loads beside them" setup = [
    NamesSetup,
] tags = [
    :potts, :names,
] begin
    using .NamesSetup: PottsDynamics, CorePotts, PottsModels, CLASH_PACKAGES,
        manifest_package, export_clashes
    @testset "packages: no export clashes with the packages a user loads beside them" begin
        others = [manifest_package(p) for p in CLASH_PACKAGES]
        for mod in (CorePotts, PottsDynamics, PottsModels)
            @test export_clashes(mod, others) == Pair{Symbol, Symbol}[]
        end
        # the opt-in submodules keep their words: `using PottsDynamics.Layouts` brings
        # GeometryBasics' `Point` and `Sphere` (DomainSets has its own); `Fill` (a layout
        # filling a region) is kept too: FillArrays exports an array of that name
        layouts_allow = (
            :Fill => :FillArrays, :Point => :DomainSets, :Sphere => :DomainSets,
        )
        # and `t`, MTK's unitless `t_nounits` (ModelingToolkitBase's own `t` carries units
        # and is public, not exported) `using PottsDynamics.Fields` brings `Δ` (Graphs
        # exports a maximum-degree function of that name) and `t`, MTK's unitless
        # `t_nounits` (ModelingToolkitBase's own `t` carries units)
        fields_allow = (:t => :ModelingToolkitBase, :Δ => :Graphs)
        @test export_clashes(PottsDynamics.Fields, others; allow = fields_allow) ==
            Pair{Symbol, Symbol}[]
        # `contact_components` (D-395 N16) clashes with no package
        @test export_clashes(PottsModels.Analysis, others) == Pair{Symbol, Symbol}[]
    end
end

@testitem "packages: the v0.5 export split of CorePotts and LatticePDE" setup = [
    NamesSetup,
] tags = [:potts, :names] begin
    using .NamesSetup: PottsDynamics, CorePotts, LP
    @testset "packages: the v0.5 export split of CorePotts and LatticePDE" begin
        # D-397 (D-393 phase 2): the internal hooks of CorePotts (audit row N28) and the
        # Tier 3 names N19-N21 leave `export` and stay public, so `using PottsDynamics` no
        # longer brings them into scope and they stay reachable qualified
        internal = (
            :embed_covariance, :centroid_position, :AllMobile, :MaskMobility, :is_mobile,
            :in_domain, :host_lattice, :commit_volume!, :contact_delta, :volume_delta,
            :surface_change, :surface_delta, :commit_surface!, :recompute_surface,
            :site_delta, :euler_change, :commit_euler!, :recompute_euler,
            :recompute_pieces, :ContactCount, :ContactCounts, :commit_contact_count!,
            :recompute_contact_count, :ContactPairs, :contact_pair_state,
            :commit_contact_pairs!, :pair_slot, :pair_contacts, :pair_point,
            :init_moments, :commit_moments!, :centroid_shift, :commit_site_sum!,
            :recompute_site_sum, :commit_site_min!, :recompute_site_min!,
            :history_buffer, :history_slot, :clear_on_copy!, :is_extension,
            :is_retraction, :chemotaxis_delta, :forbid_extinction, :ContactGraph,
            :empty_contacts, :contact_slot, :contact_measure, :EVENT_NONE,
            :EVENT_DIVIDE, :EVENT_DIVIDE_CLUSTER, :EVENT_REMOVE, :EVENT_TRANSITION,
            :rebuild_trackers!, :with_capacity, :empty_links, :link_slot, :add_link!,
            :remove_link!, :remove_incident!, :link_delta, :add_chain_link!,
            :chain_prev, :chain_next, :chain_rank, :init_clusters,
            :recompute_cluster_volume, :recompute_cluster_surface,
            :commit_cluster_volume!, :cluster_volume_delta, :cluster_surface_change,
            :cluster_surface_delta, :commit_cluster_surface!, :owner_kind, :min_image,
        )
        @test length(internal) == 74
        user = Module()
        Core.eval(user, :(using PottsDynamics))
        for n in internal
            @test (
                Base.ispublic(CorePotts, n) && !Base.isexported(CorePotts, n) &&
                    !Base.isexported(PottsDynamics, n) && !isdefined(user, n)
            ) || (println("CorePotts.", n, " is still exported or not public"); false)
        end
        # user-level analysis functions stay exported (D-397)
        for n in (:contact_graph, :contact_neighbors)
            @test Base.isexported(CorePotts, n) && Base.isexported(PottsDynamics, n) &&
                isdefined(user, n)
        end
        # N19: `HEX` is public, not exported (`Grid` takes `geometry = LatticePDE.HEX`)
        @test Base.ispublic(LP, :HEX) && !Base.isexported(LP, :HEX)
        # N23: the standard normal draws of the RNG are `gaussian` and `bounded_gaussian`,
        # so `normal` means a plane normal only
        for (new, old) in ((:gaussian, :normal), (:bounded_gaussian, :bounded_normal))
            @test Base.ispublic(CorePotts, new) && !Base.isexported(CorePotts, new)
            @test !isdefined(CorePotts, old)
        end
    end
end
