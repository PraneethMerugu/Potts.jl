# Static gates: type stability (JET) and allocation freedom (AllocCheck) of the hot paths.

@testsetup module CP_qa
using Test, CorePotts, StaticArrays, Statistics, Random
using SciMLBase: SciMLBase, ReturnCode, remake
using CorePotts: RNGKey, draw, uniform, bounded, stream_id, cell_entity, coordinates,
    linear_index, shift
# imports an earlier file made in the old single Main
using CorePotts: Proposal
include("shared/gg_model.jl")
include("shared/phases.jl")
using JET, AllocCheck, Aqua

# ExplicitImports guardrails (CLAUDE.md code rules). Every name CorePotts uses is
# imported explicitly and by its owner. The allowlist names each non-public access the
# package genuinely needs; add to it only by review, with the reason.
using ExplicitImports: ExplicitImports, check_no_implicit_imports,
    check_all_explicit_imports_are_public,
    check_no_stale_explicit_imports,
    check_all_qualified_accesses_via_owners,
    check_all_qualified_accesses_are_public

# Names imported with `using M: x` that are not public in `M`: ForwardDiff's documented
# `Dual` type, its partials and their accessors (the float parts of a Dual,
# `CorePottsForwardDiffExt`); ForwardDiff declares no public API
const COREPOTTS_NONPUBLIC_EXPLICIT = (:Dual, :Partials, :partials, :value)

const COREPOTTS_NONPUBLIC_QUALIFIED = (
    # Core.Intrinsics' unsigned division and remainder (`_udiv`, `_urem`): a division in a
    # kernel with no zero-divisor check (no throw); `div` by a divisor proven nonzero runs
    # as fast on ROCm but slows a CPU sweep
    :Intrinsics, :udiv_int, :urem_int,
    # and the signed ones (`_fld`, `_mod1`: the moments' re-centering, by a divisor ≥ 1)
    :sdiv_int, :srem_int,
    # Base.structdiff: a `NamedTuple` without some keys, inferred from the types (the
    # sweep's context without `contact_counts`, and the walk hooks' arguments without the
    # walk's own, `_walk_unshared`), so a launch builds it with no allocation
    :structdiff,
    # Base.aligned_sizeof: an array element's stride, the size of an arena array of a
    # batched ensemble (`_esize`)
    :aligned_sizeof,
    # Adapt's documented struct-adaptor macro; Adapt declares no public API
    Symbol("@adapt_structure"),
    # Atomix's documented atomics (GPU-portable); not declared public
    Symbol("@atomic"),
    Symbol("@atomicreplace"),
    Symbol("@atomicswap"),
    # Base.RefValue: concrete `Ref` type for type-stable fields
    :RefValue,
    # Base.typename(A).wrapper: the unparameterised device array type for Adapt
    :typename,
    # Base.afoldl: unrolled fold over the MCS-order tuple; public `foldl` and `sum` allocate
    # there on SequentialCPM
    :afoldl,
    # Base.@nospecializeinfer (documented, not declared public): the host setup of `init`,
    # `remake` and `PottsProblem` inferred once for every model
    Symbol("@nospecializeinfer"),
    # KernelAbstractions.argconvert: the launch-time argument conversion that backends
    # extend; the checkerboard sweep and the lifecycle stages convert their run-constant
    # arguments once instead of at every launch. KA declares no public API
    :argconvert,
    # KernelAbstractions' launch configuration, launch mode, sub-groups and context: the
    # context type of a launch, for the device extensions' occupancy queries
    # (`_launch_context`); KA declares no `public`
    :launch_config, :select_launch, :kernel_subgroups, :mkcontext,
    # and the argument types and compiler options of a launch, to compile the kernel it
    # runs and read its workgroup limit (`_max_group`, the fused checkerboard MCS)
    :prepare_arguments, :compiler_options,
    # Base.deepcopy_internal: the extension point `deepcopy`'s docstring names; a deep
    # copy of an owner of converted launch arguments converts them again
    :deepcopy_internal,
    # CorePotts' own float-parts interface of the exact sums (spatial.jl), which
    # `CorePottsForwardDiffExt` extends for a Dual of a float; internal, not modeling API
    :_PartFloat, :_nparts, :_part_type, :_get_part, :_set_part,
    # `?PottsProblem` lists a symbolic layer's method first (#265 F20): the docsystem's
    # dynamic docstring hook and the binding it reads (in the manual, not declared public)
    :getdoc, :Binding,
    # KernelAbstractions' re-exports from KernelInterface not declared `public` in KA 0.10:
    # array zero allocation, async copies/events, and pinned host memory (AMDGPU ext)
    :zeros, :copyto!, :record_event, :wait_event, :pagelock!,
    # SciMLBase.solve_batch: the method an ensemble algorithm adds to run a batch of
    # trajectories (`EnsembleBatched`, ensembles.jl), as SciMLBase's own algorithms do;
    # SciMLBase does not declare it public
    :solve_batch,
)
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "qa_common.jl"))
include("shared/export_all.jl")
end

@testitem "QA" setup = [CP_qa] tags = [:corepotts, :qa] begin
    include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "call_allocs.jl"))
    @testset "QA" begin
        σ0, kinds0 = blocks((36, 36), 5)
        prob = PottsProblem(
            GG, initial_state(σ0, kinds0), Lattice((36, 36)), (0, 20), gg_params()
        )
        integ = init(prob, SequentialCPM(); save_start = false)
        args = (integ.state, integ.kf, integ.p, integ.ctx, integ.law, integ.key, 0)
        @test_opt target_modules = (CorePotts,) CorePotts.sequential_mcs!(args...)
        @test_opt target_modules = (CorePotts,) step!(integ)
        @test isempty(check_allocs(CorePotts.sequential_mcs!, typeof.(args)))

        # SequentialCPM(; skip_interior = true) (D-177, D-198): the sweep, with the boundary
        # set's upkeep
        binteg = init(prob, SequentialCPM(; skip_interior = true); save_start = false)
        bargs = (
            binteg.state, binteg.kf, binteg.p, binteg.ctx,
            binteg.law, binteg.key, 0, binteg.cache,
        )
        @test_opt target_modules = (CorePotts,) CorePotts.boundary_site_mcs!(bargs...)
        @test_opt target_modules = (CorePotts,) step!(binteg)
        @test isempty(check_allocs(CorePotts.boundary_site_mcs!, typeof.(bargs)))

        cinteg = init(prob, CheckerboardCPM(); save_start = false)
        cargs = (cinteg.cache, cinteg.p, 0)
        # the per-MCS identity check of the converted launch arguments: no allocation
        sync_bytes(c, o) = @allocated CorePotts.sync_launch!(c, o)
        sync = (cinteg.cache, CorePotts._sweep_objects(cinteg))
        sync_bytes(sync...)
        @test sync_bytes(sync...) == 0
        @test_opt target_modules = (CorePotts,) CorePotts.checkerboard_mcs!(cargs...)
        @test_opt target_modules = (CorePotts,) step!(cinteg)
        # `checkerboard_mcs!` launches each coloring phase, so `AllocCheck` analyzes the
        # `cache.kernel(...)` KernelAbstractions CPU launch too. Past KA's launch, a dynamic
        # dispatch (`backend_launch.jl`), it reports KA's whole CPU runtime (PoCL calls, the
        # thread pool, the compile cache) at `multiple call sites @ unknown`, with no frame
        # naming a caller: those allocations are KA's. So the static check covers the
        # CorePotts per-phase and kernel helpers, and every reported allocation with a
        # `CorePotts` frame; the run-time check below covers the whole sweep.
        # a work item's stay with the arguments unpacked from the launch arguments
        largs = CorePotts._with_round(
            cinteg.cache.args, (; cinteg.p, mcs = 0, off = (0, 0), q = 1)
        )
        bs_args = ((0, 0), CorePotts._stay_args(largs)...)
        @test isempty(check_allocs(CorePotts.block_stay!, typeof.(bs_args)))
        cb_allocs = check_allocs(CorePotts.checkerboard_mcs!, typeof.(cargs))
        ka_sched_files = (
            "backend_launch.jl", "threadingconstructs.jl", "task.jl", "channels.jl",
            "condition.jl", "lock.jl", "locks-mt.jl", "linked_list.jl", "partr.jl",
            "gcutils.jl", "Base_compiler.jl", "libuv.jl", "boot.jl", "array.jl",
            "baseext.jl",
        )
        @test isempty(
            filter(cb_allocs) do a
                top_file = basename(string(a.backtrace[1].file))
                any(sf -> occursin("CorePotts", string(sf.file)), a.backtrace) &&
                    !(top_file in ka_sched_files)
            end
        )
        # a sweep allocates nothing once compiled (a KA launch per phase). The plain sweep
        # compiles the kernel outside the profiler (see `call_allocated`).
        mcs_bytes(c, p, t) = call_allocated(CorePotts.checkerboard_mcs!, c, p, t)
        CorePotts.checkerboard_mcs!(cinteg.cache, cinteg.p, 0)
        mcs_bytes(cinteg.cache, cinteg.p, 0)
        mcs_bytes(cinteg.cache, cinteg.p, 1)
        @test mcs_bytes(cinteg.cache, cinteg.p, 2) == 0
        # the fused MCS, a device's path (`fused_mcs_kernel!`), forced on the CPU: one
        # launch. No byte check here: the one launch runs every phase, so on a loaded
        # machine it outlasts the 50 µs spin of KA's wait, whose slow path allocates in the
        # waiting task. The device item checks that a warm fused step allocates nothing.
        CorePotts._fuse_mcs!(cinteg.cache, CorePotts.nblocks(cinteg.cache.layout))
        @test CorePotts.checkerboard_mcs!(cinteg.cache, cinteg.p, 3) == 1
        CorePotts._fuse_mcs!(cinteg.cache, 0)
        # `init` is not gated: resolving a relation fixes its length K at run time, which is
        # a deliberate one-time function barrier before the (gated) hot loop.

        # with phases
        u0 = zeros(36, 36)
        ph = Phases(
            after_mcs = (
                SitePhase(jacobi!), CopyPhase((:site, :u) => (:site, :u_next)),
            )
        )
        pprob = PottsProblem(
            CPMFunction(gg_delta_H; temperature = gg_temperature, phases = ph),
            initial_state(σ0, kinds0; site = (; u = u0, u_next = copy(u0))), Lattice(
                (
                    36, 36,
                )
            ),
            (0, 5), merge(gg_params(), (; D = 0.1))
        )
        pinteg = init(pprob, CheckerboardCPM(); save_start = false)
        @test_opt target_modules = (CorePotts,) step!(pinteg)

        # the energy primitives are allocation free on their own
        prop = Proposal(1, 2, (1, 1), 1, Int32(1), Int32(0))
        @test isempty(
            check_allocs(
                gg_delta_H, typeof.(
                    (
                        integ.state, integ.p, prop, integ.ctx,
                    )
                )
            )
        )
    end
end

@testitem "QA: Aqua (CorePotts)" setup = [CP_qa] tags = [:corepotts, :qa] begin
    @testset "QA: Aqua (CorePotts)" begin
        qa_aqua(CorePotts)
        # inside the GPU extensions, when loaded
        qa_extension_piracies(CorePotts)
    end
end

# The run context's tangent switch `tangent_on` is a plain method whose `Val` is still
# inferred, so a primal run compiles no tangent path.
@testitem "QA: tangent_on is inferred" setup = [CP_qa] tags = [:corepotts, :qa] begin
    @testset "QA: tangent_on is inferred" begin
        primal = (; a = 1, b = 2.0f0)
        @test @inferred(CorePotts.tangent_on(primal)) === Val(false)
        @test @inferred(CorePotts.tangent_on(merge(primal, (; __tangent = nothing)))) ===
            Val(true)
        # past tuple unrolling
        wide = NamedTuple{ntuple(i -> Symbol(:k, i), 40)}(ntuple(identity, 40))
        @test @inferred(CorePotts.tangent_on(wide)) === Val(false)
    end
end

@testitem "QA: ExplicitImports (CorePotts)" setup = [CP_qa] tags = [:corepotts, :qa] begin
    @testset "QA: ExplicitImports (CorePotts)" begin
        qa_explicit_imports(
            CorePotts; nonpublic_explicit = COREPOTTS_NONPUBLIC_EXPLICIT,
            nonpublic_qualified = COREPOTTS_NONPUBLIC_QUALIFIED,
            owner_skip = (
                CorePotts.KernelAbstractions => CorePotts.KernelInterface,
            )
        )
    end
end

@testitem "QA: Docs and extensions (CorePotts)" setup = [CP_qa] tags = [
    :corepotts,
    :qa,
] begin
    @testset "QA: Docs and extensions (CorePotts)" begin
        qa_api_docs(CorePotts; docs_dir = joinpath(@__DIR__, "..", "..", "..", "docs"))
        for (ext_sym, trigger) in (
                (:CorePottsAMDGPUExt, "AMDGPU"), (:CorePottsCUDAExt, "CUDA"),
                (:CorePottsMetalExt, "Metal"), (:CorePottsForwardDiffExt, "ForwardDiff"),
            )
            if any(k -> k.name == trigger, keys(Base.loaded_modules))
                @test Base.get_extension(CorePotts, ext_sym) !== nothing
            end
        end
    end
end

# JET's error analysis of the whole package: undefined names and fields (D-298)
@testitem "QA: JET package analysis (CorePotts)" setup = [CP_qa] tags = [
    :corepotts,
    :qa,
] begin
    @testset "QA: JET package analysis (CorePotts)" begin
        qa_jet_package(
            CorePotts;
            locals = [
                # assigned when the state has clusters, read only then (or when a cluster
                # root was found, which needs clusters)
                r"`(members|cl)` may be undefined \(lifecycle\.jl\)" =>
                    "assigned under the condition of its use",
            ]
        )
    end
end

# the check-bounds lane: an out-of-bounds read under `@inbounds` is caught (D-298)
@testitem "QA: check-bounds lane control (CorePotts)" setup = [CP_qa] tags = [
    :corepotts,
    :qa,
] begin
    @testset "QA: check-bounds lane control (CorePotts)" begin
        qa_check_bounds_control()
    end
end
