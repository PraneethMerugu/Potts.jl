# CheckerboardCPM, the lockless block scheme: the layout, the stays, the copy counts, the
# serial pass and the lockless trackers. Every phase is one launch on every backend; its
# work items read cell columns live, so the tracked energy change is exact only when the
# items run in a fixed order (one Julia thread, or a phase of one workgroup) and is checked
# within a tolerance otherwise. Counts and volumes equal a recount on every backend. The
# closeness to SequentialCPM is measured by `benchmark/kinetics.jl` and
# `benchmark/kinetics/`, not here.

@testsetup module CP_checkerboard_passes
using Test, CorePotts, StaticArrays, Statistics, Random
using CorePotts: commit_volume!, commit_moments!, init_moments
using SciMLBase: SciMLBase, ReturnCode, remake
using CorePotts: RNGKey, draw, uniform, bounded, stream_id, cell_entity, coordinates,
    linear_index, shift
# imports an earlier file made in the old single Main
using CorePotts: global_gains
using CorePotts: global_keeps
include("shared/gg_model.jl")
# PottsDevices: the device of the GPU group (test/shared/devices.jl)
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "devices.jl"))

include("shared/export_all.jl")
end

@testitem "checkerboard" setup = [CP_checkerboard_passes] tags = [
    :corepotts, :checkerboard_passes,
] begin
    @testset "checkerboard" begin
        lat = Lattice((30, 30))
        σ, kinds = blocks((30, 30), 5)
        tracked = CPMFunction(
            gg_delta_H; temperature = gg_temperature,
            track = CorePotts.TrackEnergyChange{Float64}()
        )
        prob = PottsProblem(tracked, initial_state(σ, kinds), lat, (0, 20), gg_params())
        H(u) = total_H(u, lat, prob.contact, gg_params())
        recount(u) = [count(==(c), u.ownership) for c in eachindex(kinds)]

        @testset "ΔH on the CPU" begin
            # on one Julia thread a phase's items run in order, so the sum is exact; more
            # threads read live columns (the tolerance of the threaded phases below)
            for kw in (
                        (;), (; region = 3), (; region = 4),
                        (; region = 5, switches = 5), (; region = 3, switches = 3),
                        (; region = 3, switches = 4), (; region = 1, parts = 3),
                        (; region = 2, parts = 3, switches = 2), (; parts = 2),
                    ),
                    seed in 1:2

                sol = solve(
                    remake(prob; seed),
                    CheckerboardCPM(; proposal = Moore(1), kw...)
                )
                u0, u = sol.u[1], sol.u[end]
                tol = Threads.nthreads() == 1 ? 1.0e-6 : 0.01 * abs(H(u) - H(u0))
                @test sol.stats.accepted_energy_change ≈ H(u) - H(u0) atol = tol
                @test abs(H(u) - H(u0)) > 100
                @test u.cell.volume == recount(u)
            end
        end

        @testset "defaults: about 64 phases per MCS" begin
            @test CorePotts.default_parts.((1, 2, 3)) == (64, 8, 4)
            l = init(prob, CheckerboardCPM()).cache.layout
            # Moore(1) contact: block 1 suffices
            @test l.k == 8 && l.base == (1, 1)
            l3 = init(
                PottsProblem(
                    GG, initial_state(blocks((12, 12, 12), 4)...),
                    Lattice((12, 12, 12)), (0, 1), gg_params()
                ),
                CheckerboardCPM()
            ).cache.layout
            @test l3.k == 4
        end

        @testset "layout covers every site once" begin
            # each site is (block, phase, u) for exactly one triple, and a draw picks u
            # uniformly
            for (dims, b, k) in (
                    ((30, 30), 3, 2), ((31, 17), 2, 2), ((12, 8, 6), 2, 2),
                    ((100, 100, 23), 3, 2), ((5, 9), 3, 2),
                    ((30, 30), 1, 4), ((31, 17), 1, 3), ((100, 100, 36), 1, 4),
                    ((13, 11, 7), 2, 3), ((500, 300), 1, 8), ((3, 2), 1, 8),
                )
                N = length(dims)
                l = CorePotts.BlockLayout(dims, b, k)
                hits = zeros(Int, dims)
                for blk in 1:CorePotts.nblocks(l), ph in 1:(k^N)
                    lo, side = CorePotts.block_region(l, blk, ph)
                    n = prod(side)
                    for u in 0:(n - 1)
                        hits[
                            CorePotts.block_site(
                                lo, side,
                                UInt32(u * cld(2^32, n))
                            )...,
                        ] += 1
                    end
                end
                @test all(==(1), hits)
            end
            l = CorePotts.BlockLayout((30, 30), 3)
            c = zeros(Int, 30, 30)
            for blk in 1:25, i in 1:900
                lo, side = CorePotts.block_region(l, blk, 1)
                c[
                    CorePotts.block_site(
                        lo, side, draw(
                            RNGKey(1), 1, blk, CorePotts.STREAM_BLOCK, i
                        )[3]
                    )...,
                ] += 1
            end
            f = filter(>(0), vec(c))
            # 100 per site of phase 1
            @test length(f) == 225 && maximum(abs.(f .- 100)) < 50
            # a stay makes n / s attempts: exactly n with one switch, n / s on average
            # otherwise
            rs = [draw(RNGKey(2), 1, i, CorePotts.STREAM_BLOCK, 0)[1] for i in 1:20_000]
            @test all(r -> CorePotts._stay_attempts(4, 1, r) == 4, rs)
            @test all(r -> CorePotts._stay_attempts(9, 4, r) in (2, 3), rs)
            @test abs(sum(r -> CorePotts._stay_attempts(9, 4, r), rs) / 20_000 - 9 / 4) <
                0.02
            # block numbers and coordinates are inverse (first axis fastest)
            for dims in ((30, 30), (31, 17, 9)), k in (2, 3)
                l = CorePotts.BlockLayout(dims, 1, k)
                @test all(
                    blk -> CorePotts.block_index(l, CorePotts.block_coords(l, blk)) == blk,
                    1:CorePotts.nblocks(l)
                )
            end
            # the kernels' 32-bit block math and unchecked divisions need a region and
            # parts of at least 1, every axis and the block count in 1:typemax(Int32)
            @test_throws ArgumentError CorePotts.BlockLayout((4, 4), 0, 2)
            @test_throws ArgumentError CorePotts.BlockLayout((4, 4), 1, 0)
            @test_throws ArgumentError CorePotts.BlockLayout((2^31, 4), 1, 2)
            @test_throws ArgumentError CorePotts.BlockLayout((2^31 - 1, 2^31 - 1), 1, 2)
            @test CorePotts.nblocks(CorePotts.BlockLayout((2^31 - 1, 1), 1, 2)) == 2^30 - 1
        end

        @testset "counts" begin
            s = solve(remake(prob; seed = 5), CheckerboardCPM()).stats
            @test s.committed == s.accepted > 0
            # one counter per block, folded into the stats and zeroed at the read points
            integ = init(remake(prob; seed = 5), CheckerboardCPM(); save_start = false)
            step!(integ)
            current_state(integ)                                     # a read point
            a1 = integ.stats.accepted
            @test a1 > 0 && all(iszero, integ.cache.cnt)
            step!(integ)
            current_state(integ)
            @test integ.stats.accepted > a1
        end

        @testset "keywords and printing" begin
            # SequentialCPM's option only
            @test_throws MethodError CheckerboardCPM(; skip_interior = true)
            @test repr(CheckerboardCPM()) == "CheckerboardCPM()"
            @test repr(CheckerboardCPM(; parts = 4, switches = 2)) ==
                "CheckerboardCPM(; parts = 4, switches = 2)"
        end

        @testset "invalid settings" begin
            # below the footprint
            @test_throws ArgumentError init(prob, CheckerboardCPM(; region = 0))
            @test_throws ArgumentError init(prob, CheckerboardCPM(; parts = 1))
            @test_throws ArgumentError init(
                prob,
                CheckerboardCPM(; region = 3, switches = 0)
            )
            # 2^16 phases per MCS
            @test_throws ArgumentError init(
                prob,
                CheckerboardCPM(; parts = 2, switches = 2^14)
            )
        end

        # a `Global` veto: the gaining side local, the losing side searched in a window of 2
        # or exactly
        function post_w(st, p, prop, ctx, stage)
            if CorePotts.global_gains(st.ownership, ctx, prop, Val(false))
                return CorePotts.global_keeps(
                    st.ownership, ctx, prop, Val(false), Val(2), Val(25), stage
                )
            else
                return Int32(2)
            end
        end
        function post_x(st, p, prop, ctx, stage)
            if CorePotts.global_gains(st.ownership, ctx, prop, Val(false))
                return CorePotts.global_keeps(
                    st.ownership, ctx, prop, Val(false), Val(nothing), Val(0), stage
                )
            else
                return Int32(2)
            end
        end
        vetoes = (
            (
                "window 2",
                CorePotts.ConnectivityHooks(;
                    post = post_w, uses_global = true,
                    window = 2
                ),
            ),
            (
                "exact",
                CorePotts.ConnectivityHooks(;
                    post = post_x, uses_global = true,
                    exact_veto = true
                ),
            ),
        )

        @testset "Global veto ($label)" for (label, hooks) in vetoes
            fc = CPMFunction(
                gg_delta_H; temperature = gg_temperature,
                track = CorePotts.TrackEnergyChange{Float64}(),
                connectivity = hooks
            )
            cprob = PottsProblem(
                fc, initial_state(σ, kinds), lat, (0, 15), gg_params(); seed = 4
            )
            integ = init(cprob, CheckerboardCPM(; proposal = Moore(1)); save_start = false)
            l = integ.cache.layout
            r, w = CorePotts.reach(fc.footprint, integ.ctx.proposal)
            # the window is inside the spacing
            @test (l.k - 1) * l.box[1] >= max(r, hooks.window) + w
            @test CorePotts._serial_pass(integ.cache.serial, fc) == hooks.exact_veto
            pieces0 = first(CorePotts.recompute_pieces(σ, lat, Val(false), length(kinds)))
            u0 = current_state(integ)
            for _ in 1:15
                step!(integ)
            end
            u = current_state(integ)
            @test integ.stats.accepted_energy_change ≈ H(u) - H(u0) atol = 1.0e-6
            @test abs(H(u) - H(u0)) > 100
            @test all(
                first(
                    CorePotts.recompute_pieces(
                        u.ownership, lat, Val(false),
                        length(kinds)
                    )
                ) .<=
                    pieces0
            )   # no cell splits
            @test u.cell.volume == recount(u)
            @test integ.stats.committed > 0
        end

        @testset "lockless moments re-center once per MCS" begin
            function commit!(st, p, prop, ctx)
                commit_volume!(st, p, prop, ctx)
                return commit_moments!(st.cell, ctx, prop)
            end
            fm = CPMFunction(gg_delta_H; temperature = gg_temperature, commit!)
            mprob = PottsProblem(
                fm, initial_state(σ, kinds; cell = init_moments(σ, lat, length(kinds))),
                lat, (0, 10),
                gg_params(); seed = 3
            )
            integ = init(mprob, CheckerboardCPM(); save_start = false)
            @test CorePotts._lockless(integ.ctx)
            for _ in 1:10
                step!(integ)
                u = current_state(integ)
                ref = init_moments(Array(u.ownership), lat, length(kinds))
                for c in eachindex(kinds)
                    @test all(
                        isapprox.(
                            centroid(u.cell, lat, c), centroid(
                                merge(
                                    ref, (;
                                        volume = u.cell.volume,
                                    )
                                ), lat, c
                            );
                            atol = 1.0e-9
                        )
                    )
                end
            end
            # the sequential form is unchanged: a context without `lockless` re-centers per
            # copy
            @test !CorePotts._lockless(init(mprob, SequentialCPM()).ctx)
        end

        @testset "threaded CPU phases" begin
            # each coloring phase is one KA launch at any size, in workgroups spread over
            # the threads (on the CPU KernelAbstractions sizes them and splits a phase of
            # more than a device workgroup, `BLOCK_GROUP`, into several). On such a
            # lattice: counts and volumes equal a recount, the
            # tracked energy change is close to the change of the energy, a Global veto
            # without window goes through the serial pass, a launched phase runs every
            # block, and a threaded ensemble nests each trajectory's workgroups in its task
            bl = Lattice((400, 400))
            bσ, bk = blocks((400, 400), 5)
            alg = CheckerboardCPM(; proposal = Moore(1), region = 2)
            bprob = PottsProblem(
                tracked, initial_state(bσ, bk), bl, (0, 3), gg_params(); seed = 3
            )
            integ = init(bprob, alg; save_start = false)
            # several workgroups per phase (more blocks than a device workgroup)
            @test CorePotts.nblocks(integ.cache.layout) > CorePotts.BLOCK_GROUP
            brecount(u) = [count(==(c), u.ownership) for c in eachindex(bk)]
            u0 = current_state(integ)
            for _ in 1:3
                step!(integ)
            end
            u = current_state(integ)
            @test u.cell.volume == brecount(u)
            @test integ.stats.committed == integ.stats.accepted > 0
            bH(u) = total_H(u, bl, bprob.contact, gg_params())
            # one thread runs the items in order: exact; more threads read live columns,
            # as a device does (the device tests use the same tolerance)
            ΔE = bH(u) - bH(u0)
            tol = Threads.nthreads() == 1 ? 1.0e-6 : 0.01 * abs(ΔE)
            @test abs(ΔE) > 100
            @test integ.stats.accepted_energy_change ≈ ΔE atol = tol
            fc = CPMFunction(
                gg_delta_H; temperature = gg_temperature,
                connectivity = vetoes[2][2]
            )
            ci = init(
                PottsProblem(fc, initial_state(bσ, bk), bl, (0, 3), gg_params(); seed = 4),
                alg; save_start = false
            )
            pieces(σ) = first(CorePotts.recompute_pieces(σ, bl, Val(false), length(bk)))
            pieces0 = pieces(bσ)
            for _ in 1:3
                step!(ci)
            end
            uc = current_state(ci)
            @test all(pieces(uc.ownership) .<= pieces0)
            @test uc.cell.volume == brecount(uc) && all(iszero, ci.cache.serial.count) &&
                all(iszero, ci.cache.serial.filled)
            # one launched phase runs every block: one-site cells on every other site,
            # each copy across a von Neumann neighbor changes owner and a hot run accepts
            # it, so a block's first attempt commits
            σ1 = zeros(Int32, 400, 400)
            n1 = 0
            for I in CartesianIndices(σ1)
                isodd(sum(Tuple(I))) && (σ1[I] = (n1 += 1))
            end
            hot = merge(gg_params(), (; T = 1.0e6))
            c1 = init(
                PottsProblem(GG, initial_state(σ1, ones(Int32, n1)), bl, (0, 1), hot),
                CheckerboardCPM(; region = 2); save_start = false
            ).cache
            @test CorePotts.nblocks(c1.layout) > CorePotts.BLOCK_GROUP
            CorePotts.checkerboard_mcs!(c1, hot, 0, (1, length(c1.order)))  # one phase
            @test all(>(0), c1.cnt)
            # a threaded ensemble runs every trajectory, each with its own seed, and keeps
            # each trajectory's columns equal to a recount
            eprob = EnsembleProblem(remake(bprob; tspan = (0, 2), seed = 5))
            esol = solve(
                eprob, alg, EnsembleThreads(); trajectories = 3, save_start = false
            )
            ends = [r.u[end] for r in esol.u]
            @test all(r -> r.retcode == ReturnCode.Success, esol.u)
            @test all(e -> e.cell.volume == brecount(e), ends)
            @test all(e -> e.ownership != bσ, ends)
            @test ends[1].ownership != ends[2].ownership
        end

        @testset "on-copy cell writes" begin
            # a counter that reads its own value adds the change on the checkerboard; a
            # plain value is stored
            a = Int32[5, 0]
            lock = (; lockless = true)
            CorePotts.oncopy_cell!(a, 1, a[1] + 1, a[1], lock)
            # computed from a stale 5: adds 2
            CorePotts.oncopy_cell!(a, 1, 7, 5, lock)
            @test a[1] == 8
            # elsewhere: stored
            CorePotts.oncopy_cell!(a, 1, 3, a[1], (;))
            @test a[1] == 3
            # the medium: nothing
            CorePotts.oncopy_cell!(a, 0, 9, 0, lock)
            @test a == Int32[3, 0]
            b = [false, false]
            # not numeric: stored
            CorePotts.oncopy_cell!(b, 2, true, false, lock)
            @test b == [false, true]
            # two copies computed from the same old value, as two concurrent copies: a
            # counter counts both, but two cell ids 2 and 3 written over 4 leave 1, which
            # neither wrote. So the generated commit stores a `CellRef`, and any write
            # that does not read the written cell, without `oncopy_cell!` (#208)
            c = Int32[4, 0]
            CorePotts.oncopy_cell!(c, 1, 5, 4, lock)
            CorePotts.oncopy_cell!(c, 1, 5, 4, lock)
            @test c[1] == 6
            c[1] = 4
            CorePotts.oncopy_cell!(c, 1, 2, 4, lock)
            CorePotts.oncopy_cell!(c, 1, 3, 4, lock)
            @test c[1] == 1
        end
    end
end

@testitem "checkerboard: printed as the keyword call that rebuilds it" setup = [
    CP_checkerboard_passes,
] tags = [:corepotts, :checkerboard_passes] begin
    @testset "checkerboard: printed as the keyword call that rebuilds it" begin
        # defaults left out
        @test repr(CheckerboardCPM()) == "CheckerboardCPM()"
        tuned = CheckerboardCPM(; switches = 2, parts = 4, region = 3)
        @test repr(tuned) == "CheckerboardCPM(; region = 3, parts = 4, switches = 2)"
        @test eval(Meta.parse(repr(tuned))) == tuned
    end
end

@testitem "checkerboard: launch arguments follow the integrator" setup = [
    CP_checkerboard_passes,
] tags = [:corepotts, :checkerboard_passes] begin
    @testset "checkerboard: launch arguments follow the integrator" begin
        lat = Lattice((30, 30))
        σ, kinds = blocks((30, 30), 5)
        u0 = initial_state(σ, kinds)
        # no volume term: the energy change reads no value another work item of the phase
        # writes, so a run is reproducible in any order of the items
        p0 = merge(gg_params(), (; λ = 0.0))
        prob = PottsProblem(GG, u0, lat, (0, 6), p0; seed = 2)
        alg = CheckerboardCPM()
        run(integ, n) = (foreach(_ -> step!(integ), 1:n); copy(integ.state.ownership))
        # the launch arguments are the integrator's own state and context, converted
        conv(x) = CorePotts.KernelInterface.argconvert(CorePotts.CPU(), x)
        integ = init(prob, alg)
        @test integ.cache.launch.st === integ.state && integ.cache.launch.ctx === integ.ctx
        @test integ.cache.args.st === conv(integ.state) &&
            integ.cache.args.ctx === conv(integ.ctx)
        # a copy steps its own arrays, as the original does, and leaves the original's (on
        # the CPU the copy starts with pointers to the original's arrays: its first sweep
        # converts again)
        before = copy(integ.state.ownership)
        c = deepcopy(integ)
        @test c.cache.launch.st === c.state && c.cache.launch.st !== integ.state
        @test run(c, 3) == run(init(prob, alg), 3)
        @test c.cache.args.st === conv(c.state)
        @test integ.state.ownership == before
        # negative control: a copy that keeps the original's task (Base's `deepcopy` alone)
        # passes the identity check and sweeps the original's arrays (an integrator of its
        # own, so that `integ` stays fresh for the checks below)
        o = init(prob, alg)
        c = deepcopy(o)
        c.cache.task = current_task()
        run(c, 3)
        @test o.state.ownership != before
        # a parameter write replaces `p`: the next sweep uses the new value
        cold = merge(p0, (; T = 0.5))
        ref = run(init(remake(prob; p = cold), alg), 3)
        integ.p = cold
        @test run(integ, 3) == ref
        @test ref != run(init(prob, alg), 3)
        # `reinit!` with another state continues as a fresh run from it
        integ = init(prob, alg)
        other = init(remake(prob; seed = 9), alg)
        run(other, 2)
        u2 = current_state(other)
        ref = run(init(remake(prob; u0 = u2), alg), 3)
        reinit!(integ, u2)
        @test run(integ, 3) == ref
        # a state write (`set_state!`) is seen by the next sweep
        flip = [k == 1 ? 2 : 1 for k in kinds]
        ref = run(init(remake(prob; u0 = initial_state(σ, flip)), alg), 3)
        integ = init(prob, alg)
        kind = integ.state.cell.kind
        CorePotts.SymbolicIndexingInterface.set_state!(
            integ, convert(Vector{eltype(kind)}, flip), StateIndex(:cell, :kind)
        )
        @test run(integ, 3) == ref
        @test ref != run(init(prob, alg), 3)                # the flip changes the run
        # a run restored from a checkpoint continues as the original does
        integ = init(prob, alg)
        run(integ, 2)
        rest = init(prob, alg; checkpoint = checkpoint(integ))
        @test run(rest, 3) == run(integ, 3)
    end
end

@testitem "checkerboard: a reconversion moves the sweep to other arrays" setup = [
    CP_checkerboard_passes,
] tags = [:corepotts, :checkerboard_passes] begin
    @testset "checkerboard: a reconversion moves the sweep to other arrays" begin
        lat = Lattice((30, 30))
        σ, kinds = blocks((30, 30), 5)
        prob = PottsProblem(GG, initial_state(σ, kinds), lat, (0, 6), gg_params(); seed = 2)
        alg = CheckerboardCPM()
        # a state with arrays of its own (on the CPU a conversion keeps the arrays, so only
        # the identity check makes the sweep write these)
        function other_state()
            o = init(remake(prob; seed = 9), alg)
            foreach(_ -> step!(o), 1:2)
            return deepcopy(o.state)
        end
        sweep!(integ) = CorePotts.checkerboard_mcs!(integ.cache, integ.p, integ.t)
        integ = init(prob, alg)
        st = other_state()
        old, new = copy(integ.state.ownership), copy(st.ownership)
        CorePotts.sync_launch!(
            integ.cache, merge(CorePotts._sweep_objects(integ), (; st))
        )
        conv(x) = CorePotts.KernelInterface.argconvert(CorePotts.CPU(), x)
        @test integ.cache.launch.st === st && integ.cache.args.st === conv(st)
        sweep!(integ)
        @test st.ownership != new                           # the sweep wrote the new arrays
        @test integ.state.ownership == old                  # and left the old ones
        # negative control: with no reconversion the sweep writes the stale arrays
        integ = init(prob, alg)
        st = other_state()
        old, new = copy(integ.state.ownership), copy(st.ownership)
        sweep!(integ)
        @test st.ownership == new && integ.state.ownership != old
    end
end

@testitem "checkerboard: a step from another task" setup = [
    CP_checkerboard_passes,
] tags = [:corepotts, :checkerboard_passes, :device] begin
    @testset "checkerboard: a step from another task" begin
        backend = PottsDevices.on_device() ? PottsDevices.device_backend() :
            CorePotts.KernelAbstractions.CPU()
        σ, kinds = blocks((48, 48), 6)
        # no volume term: the energy change reads no value another work item of the phase
        # writes, so the lockless device run is reproducible
        p = merge(gg_params(Float32), (; λ = 0.0f0))
        prob = PottsProblem(GG, initial_state(σ, kinds), Lattice((48, 48)), (0, 6), p)
        alg = CheckerboardCPM()
        run!(integ) = (foreach(_ -> step!(integ), 1:6); Array(integ.state.ownership))
        ref = run!(init(prob, alg; backend))
        # `init` in one task, the steps in another
        integ = fetch(Threads.@spawn init(prob, alg; backend))
        task = integ.cache.task
        group = integ.cache.group               # a device fuses these 36 blocks' MCS
        @test task !== current_task()
        @test run!(integ) == ref && ref != σ
        @test integ.cache.task === current_task()           # converted again in this task
        @test integ.cache.group == group
    end
end

@testitem "checkerboard: a fused MCS equals the per-phase launches" setup = [
    CP_checkerboard_passes,
] tags = [:corepotts, :checkerboard_passes] begin
    @testset "checkerboard: a fused MCS equals the per-phase launches" begin
        # A device runs an MCS of few blocks as one launch of one workgroup, its phases
        # apart by barriers (`fused_mcs_kernel!`); the CPU launches per phase. Forced on the
        # CPU, the fused MCS runs its work items in order, as a phase of one workgroup or of
        # one Julia thread does: on one thread the two paths are equal bitwise for every
        # model (a model with the serial pass has no fused MCS). With more threads a phase
        # can split into workgroups on several threads, so only the model whose copies read
        # nothing another work item writes (no volume term) is compared bitwise there, and
        # the others by their invariants.
        lat = Lattice((30, 30))
        σ, kinds = blocks((30, 30), 5)
        ordered = Threads.nthreads() == 1
        KI = CorePotts.KernelInterface
        H(u, prob) = total_H(u, lat, prob.contact, prob.p)
        recount(u) = [count(==(c), u.ownership) for c in eachindex(kinds)]
        pieces(o) = first(CorePotts.recompute_pieces(o, lat, Val(false), length(kinds)))
        same(a, b) = a.ownership == b.ownership &&
            all(k -> getfield(a.cell, k) == getfield(b.cell, k), keys(a.cell))
        # a `Global` veto with the losing side searched in a window of 2 (decided in the
        # phase), or exactly (the serial pass, which has no fused MCS)
        function post_w(st, p, prop, ctx, stage)
            if CorePotts.global_gains(st.ownership, ctx, prop, Val(false))
                return CorePotts.global_keeps(
                    st.ownership, ctx, prop, Val(false), Val(2), Val(25), stage
                )
            else
                return Int32(2)
            end
        end
        function post_x(st, p, prop, ctx, stage)
            if CorePotts.global_gains(st.ownership, ctx, prop, Val(false))
                return CorePotts.global_keeps(
                    st.ownership, ctx, prop, Val(false), Val(nothing), Val(0), stage
                )
            else
                return Int32(2)
            end
        end
        function commit_m!(st, p, prop, ctx)
            commit_volume!(st, p, prop, ctx)
            return commit_moments!(st.cell, ctx, prop)
        end
        tr = CorePotts.TrackEnergyChange{Float64}()
        gg = CPMFunction(gg_delta_H; temperature = gg_temperature, track = tr)
        veto = CorePotts.ConnectivityHooks(; post = post_w, uses_global = true, window = 2)
        exact = CorePotts.ConnectivityHooks(;
            post = post_x, uses_global = true, exact_veto = true
        )
        u0 = initial_state(σ, kinds)
        um = initial_state(σ, kinds; cell = init_moments(σ, lat, length(kinds)))
        free = merge(gg_params(), (; λ = 0.0))
        # (name, function, parameters, state, compared bitwise, tracks ΔH)
        models = (
            ("no volume term", gg, free, u0, true, true),
            ("Graner–Glazier", gg, gg_params(), u0, ordered, true),
            (
                "moments re-centered",
                CPMFunction(gg_delta_H; temperature = gg_temperature, commit! = commit_m!),
                gg_params(), um, ordered, false,
            ),
            (
                "Global veto in a window",
                CPMFunction(
                    gg_delta_H; temperature = gg_temperature, track = tr,
                    connectivity = veto
                ),
                gg_params(), u0, ordered, true,
            ),
        )
        @testset "$name" for (name, f, p, u, bitwise, tracked) in models
            prob = PottsProblem(f, u, lat, (0, 8), p; seed = 3)
            ref = init(prob, CheckerboardCPM(); save_start = false)
            fz = init(prob, CheckerboardCPM(); save_start = false)
            c = fz.cache
            nb = CorePotts.nblocks(c.layout)
            # the CPU launches per phase; the fused MCS is forced (idle items included)
            @test ref.cache.group == 0 && c.group == 0
            CorePotts._fuse_mcs!(c, nb + 7)
            @test !CorePotts._serial_pass(c.serial, f)
            rec = CorePotts._recenters(c.args.st.cell, c.args.ctx)
            @test rec == (name == "moments re-centered")
            P = length(c.order)
            uf0 = current_state(fz)
            for _ in 1:8
                lr, lf = ref.stats.launches, fz.stats.launches
                step!(ref)
                step!(fz)
                @test fz.stats.launches - lf == 1
                @test ref.stats.launches - lr == P + rec
                bitwise && @test same(current_state(ref), current_state(fz))
            end
            uf, ur = current_state(fz), current_state(ref)
            @test uf.cell.volume == recount(uf)
            @test fz.stats.committed == fz.stats.accepted > 0
            @test fz.retcode == ref.retcode
            if bitwise
                @test fz.stats.accepted == ref.stats.accepted
                @test fz.stats.accepted_energy_change == ref.stats.accepted_energy_change
            end
            # in order, the tracked change is the energy's change
            if tracked && (bitwise || ordered)
                ΔH = H(uf, prob) - H(uf0, prob)
                @test fz.stats.accepted_energy_change ≈ ΔH atol = 1.0e-6
            end
            f.connectivity === nothing || @test all(pieces(uf.ownership) .<= pieces(σ))
            if rec
                ref_m = init_moments(Array(uf.ownership), lat, length(kinds))
                for k in eachindex(kinds)
                    @test all(
                        isapprox.(
                            centroid(uf.cell, lat, k),
                            centroid(merge(ref_m, (; volume = uf.cell.volume)), lat, k);
                            atol = 1.0e-9
                        )
                    )
                end
            end
        end

        @testset "the passes of a sub-MCS Repeat" begin
            # pass j of 4 runs the phases (j - 1)·P/4 + 1 : j·P/4, fused in one launch
            prob = PottsProblem(
                CPMFunction(gg_delta_H; temperature = gg_temperature), u0, lat, (0, 4),
                free; seed = 5
            )
            ref = init(prob, CheckerboardCPM(); save_start = false)
            fz = init(prob, CheckerboardCPM(); save_start = false)
            CorePotts._fuse_mcs!(fz.cache, CorePotts.nblocks(fz.cache.layout))
            P = length(fz.cache.order)
            for t in 0:1, j in 1:4
                @test CorePotts.checkerboard_mcs!(ref.cache, ref.p, t, (j, 4)) == P ÷ 4
                @test CorePotts.checkerboard_mcs!(fz.cache, fz.p, t, (j, 4)) == 1
                @test ref.state.ownership == fz.state.ownership
            end
            @test ref.state.ownership != σ
            # a pass draws the offsets of its own phases: two halves equal one whole MCS
            whole = init(prob, CheckerboardCPM(); save_start = false)
            CorePotts._fuse_mcs!(whole.cache, CorePotts.nblocks(whole.cache.layout))
            foreach(t -> CorePotts.checkerboard_mcs!(whole.cache, whole.p, t), 0:1)
            @test whole.state.ownership == fz.state.ownership
        end

        @testset "the choice of the path" begin
            prob = PottsProblem(GG, u0, lat, (0, 4), gg_params())
            integ = init(prob, CheckerboardCPM(); save_start = false)
            c = integ.cache
            nb = CorePotts.nblocks(c.layout)
            a = CorePotts._with_round(
                c.args, CorePotts._fused_round(c, integ.p, 0, 1, length(c.order))
            )
            b = CorePotts.KernelAbstractions.CPU()
            # the CPU launches per phase
            @test CorePotts._fused_group(b, c.fused, nb, a) == 0 && c.group == 0
            # a device's choice (the generic method, here with PoCL's limits): the blocks
            # rounded up to whole sub-groups within the compiled kernel's limit and
            # `FUSED_GROUP_MAX`, or 0 past them
            device(n) = invoke(
                CorePotts._fused_group, Tuple{Any, Any, Any, Any}, b, c.fused, n, a
            )
            lim = KI.max_work_group_size(b)
            m = CorePotts._max_group(b, c.fused, nb, a)
            cap = min(m, CorePotts.FUSED_GROUP_MAX)
            w = KI.supports_subgroups(b) ? KI.sub_group_size(b) : 1
            @test 0 < m <= lim
            G = device(nb)
            @test nb <= G <= cap && (G % w == 0 || G == cap)
            @test device(cap) == cap
            @test device(CorePotts.FUSED_GROUP_MAX + 1) == device(lim + 1) == 0
            # the hook refuses a workgroup smaller than the blocks; 0 is the per-phase path
            @test_throws ArgumentError CorePotts._fuse_mcs!(c, nb - 1)
            @test CorePotts._fuse_mcs!(c, 0).group == 0
            # a model with the serial pass (an exact veto) has no fused MCS
            fx = CPMFunction(gg_delta_H; temperature = gg_temperature, connectivity = exact)
            xprob = PottsProblem(fx, u0, lat, (0, 4), gg_params())
            xc = init(xprob, CheckerboardCPM()).cache
            @test CorePotts._serial_pass(xc.serial, fx)
            @test_throws ArgumentError CorePotts._fuse_mcs!(xc, nb)
        end
    end
end
