# Batched device ensembles (`EnsembleBatched`, D-408): R replicas of a fused MCS
# (`fused_mcs_kernel!` with `_ArenaSlice`) in one launch of R workgroups, their state in one
# arena, and the batched site, cell, model, copy and history phases. A model whose copies
# read nothing another work item writes (no volume term) runs the same in any order of the
# work items, so its replicas are compared bitwise with solo runs. A volume-coupled model is
# not repeatable on a device (D-370): two solo runs of one problem agreed bitwise in 12 of
# 16 replicas (96², λ = 1, 40 MCS, measured 2026-12-22), the batch and solo runs in 10 of
# 16. It is compared by its invariants, its mean acceptance, and at least 2 replicas
# bitwise (a replica that read another's slice would match none). Uses CP_gpu
# (gpu_tests.jl).

@testitem "EnsembleBatched on the device: the batched MCS equals solo runs" setup = [
    CP_gpu,
] tags = [:corepotts, :gpu, :device, :gpu_only] begin
    @testset "EnsembleBatched on the device: the batched MCS equals solo runs" begin
        CP = CorePotts
        backend = PottsDevices.device_backend()
        lat = Lattice((96, 96))
        σ, kinds = blocks((96, 96), 6)
        n = length(kinds)
        pf(λ, T = 10.0f0) = (; J = SMatrix{3, 3, Float32}(gg_params().J), λ, V0 = 36.0f0, T)
        gg = CPMFunction(gg_delta_H; temperature = gg_temperature)
        alg = CheckerboardCPM(; proposal = Moore(1))
        nosave = (; save_start = false, save_everystep = false, save_end = false)
        rep(prob, r) = remake(prob; replica = prob.replica + UInt32(r))
        solo(prob) = init(prob, alg; backend, nosave...)
        batch(probs) = CP._batch_build(probs, alg; backend, nosave...)
        own(ig) = Array(ig.state.ownership)
        recount(u) = [count(==(c), u.ownership) for c in 1:length(u.cell.volume)]
        host(ig) = CP.Adapt.adapt(Array, current_state(ig))
        R, N = 16, 40
        # replica r of the batch against a solo run of the same problem: bitwise equal
        # ownership, the same copies, status 0 and exact volumes
        function compare(probs; exact = true, nmcs = N)
            B = batch(probs)
            @test length(B.integs) == length(probs)
            for _ in 1:nmcs
                CP._bstep!(B)
            end
            same = 0
            acc_b, acc_s = Float64[], Float64[]
            for (r, q) in enumerate(probs)
                s = solo(q)
                foreach(_ -> step!(s), 1:nmcs)
                b = B.integs[r]
                @test b.t == s.t == nmcs
                same += own(b) == own(s)
                exact && @test b.stats.committed == s.stats.committed
                push!(acc_b, b.stats.committed)
                push!(acc_s, s.stats.committed)
                for ig in (b, s)
                    CorePotts._finish!(ig)
                    @test ig.retcode == ReturnCode.Success
                    u = host(ig)
                    @test u.cell.volume == recount(u)
                end
            end
            if exact
                @test same == length(probs)
            else
                @test same >= 2
                sd = std(acc_s) + 1
                @test abs(mean(acc_b) - mean(acc_s)) <= 3 * sd / sqrt(length(probs))
            end
            return B
        end

        @testset "seed-only replicas share p in the kernel arguments" begin
            free = PottsProblem(
                gg, initial_state(σ, kinds), lat, (0, 100), pf(0.0f0); seed = 2
            )
            B = compare([rep(free, r) for r in 1:R])
            @test B.ps === nothing && B.G == B.integs[1].cache.group
            # every replica's state lies in the arena at (r - 1)·S
            base = UInt(pointer(B.arena))
            for (r, ig) in enumerate(B.integs)
                p = UInt(pointer(ig.state.ownership)) - base
                @test (r - 1) * B.m.S <= p < r * B.m.S
            end
            # a warm batched MCS allocates nothing
            stepped(B) = @allocated CP._bstep!(B)
            foreach(_ -> stepped(B), 1:3)
            @test stepped(B) == 0
        end

        @testset "volume-coupled replicas: invariants and most replicas bitwise" begin
            prob = PottsProblem(
                gg, initial_state(σ, kinds), lat, (0, 100), pf(1.0f0); seed = 4
            )
            compare([rep(prob, r) for r in 1:R]; exact = false)
        end

        @testset "per-replica parameters (a temperature sweep)" begin
            free = PottsProblem(
                gg, initial_state(σ, kinds), lat, (0, 100), pf(0.0f0); seed = 6
            )
            # Float32 throughout: `r / R` alone is a Float64, which the kernel must not see
            temp(r) = 10.0f0 * (0.5f0 + Float32(r) / Float32(R))
            probs = [remake(rep(free, r); p = pf(0.0f0, temp(r))) for r in 1:R]
            B = compare(probs)
            @test B.ps !== nothing
            acc = [ig.stats.committed for ig in B.integs]
            @test acc[end] > acc[1]
        end

        @testset "a frozen mask is sliced per replica" begin
            # the medium of the first ten rows never changes
            fz = falses(96, 96)
            fz[1:10, :] .= σ[1:10, :] .== 0
            free = PottsProblem(
                gg, initial_state(σ, kinds), lat, (0, 100), pf(0.0f0); seed = 8,
                frozen = fz
            )
            B = compare([rep(free, r) for r in 1:R])
            @test B.integs[1].ctx.mobility isa CP.MaskMobility
        end

        @testset "batched site, cell, model, copy and history phases, and a Repeat" begin
            # the cell phase reads the temperature, which differs per replica (`_rp`)
            stream = UInt32(7)
            function noise!(st, p, ctx, key, mcs, i)
                r, _, _, _ = draw(key, mcs, i, stream, 0)
                @inbounds st.site.u_next[i] = uniform(Float32, r) +
                    0.5f0 * @inbounds(st.site.u[i])
                return nothing
            end
            grow!(st, p, ctx, key, mcs, c) =
                (@inbounds st.cell.g[c] += p.T + mcs; nothing)
            total!(st, p, ctx, key, mcs) =
                (@inbounds st.model.m[1] += st.cell.g[1]; nothing)
            u = zeros(Float32, 96, 96)
            ph = (
                SitePhase(noise!), CopyPhase((:site, :u) => (:site, :u_next)),
                CellPhase(grow!), ModelPhase(total!),
            )
            end_ph = (HistoryPush(:u_hist => (:site, :u)),)
            st0 = initial_state(
                σ, kinds; site = (; u, u_next = copy(u)),
                cell = (; g = zeros(Float32, n)), model = (; m = zeros(Float32, 1)),
                history = (; u_hist = history_buffer(u, 3))
            )
            # The Repeat order holds the site and copy phases. On Julia 1.13.4, `init` of
            # some Repeat orders of these phases reaches an `unreachable` in
            # `phase_contexts` or `_field_phases` (fields.jl), on any backend, without a
            # batch and on `main` (2c6646b98): `(Repeat(2, (ph, SweepPhase())),
            # LifecyclePhase())` among them. Pre-existing, reported separately.
            site_copy, rest = (ph[1], ph[2]), (ph[3], ph[4])
            for phases in (
                    Phases(; after_mcs = ph, end_mcs = end_ph),
                    Phases(;
                        mcs = (
                            Repeat(2, (site_copy, SweepPhase())), LifecyclePhase(), rest,
                            end_ph,
                        )
                    ),
                )
                f = CPMFunction(gg_delta_H; temperature = gg_temperature, phases)
                prob = PottsProblem(f, st0, lat, (0, 100), pf(0.0f0); seed = 9)
                probs = [remake(rep(prob, r); p = pf(0.0f0, 9.0f0 + r)) for r in 1:4]
                B = compare(probs; nmcs = 10)
                @test B.phases && B.ps !== nothing
                @test host(B.integs[1]).cell.g != host(B.integs[2]).cell.g
                for (r, q) in enumerate(probs)
                    s = solo(q)
                    foreach(_ -> step!(s), 1:10)
                    b, h = host(B.integs[r]), host(s)
                    @test b.site.u == h.site.u && b.cell.g == h.cell.g
                    @test b.model.m == h.model.m && b.history.u_hist == h.history.u_hist
                end
                stepped(B) = @allocated CP._bstep!(B)
                foreach(_ -> stepped(B), 1:3)
                @test stepped(B) == 0
            end
        end

        @testset "a trajectory that ends early: the others finish to their end" begin
            free = PottsProblem(
                gg, initial_state(σ, kinds), lat, (0, 20), pf(0.0f0); seed = 11
            )
            probs = [rep(free, r) for r in 1:4]
            B = batch(probs)
            foreach(_ -> CP._bstep!(B), 1:5)
            # trajectory 2 ends at MCS 5 (as `maxiters` would end it): the batch stops, and
            # every trajectory finishes on its own task (`_batch_solve!`)
            B.integs[2].retcode = ReturnCode.MaxIters
            sols = CP._batch_solve!(B)
            @test length(sols) == 4
            @test B.integs[2].t == 5 && sols[2].retcode == ReturnCode.MaxIters
            for r in (1, 3, 4)
                s = solo(probs[r])
                foreach(_ -> step!(s), 1:20)
                b = B.integs[r]
                @test sols[r].retcode == ReturnCode.Success && b.t == 20
                @test own(b) == own(s) && b.stats.committed == s.stats.committed
                u = host(b)
                @test u.cell.volume == recount(u)
            end
        end

        @testset "refusals: past FUSED_GROUP_MAX, unequal capacities" begin
            mσ, mk = blocks((216, 216), 6)
            big = PottsProblem(
                gg, initial_state(mσ, mk), Lattice((216, 216)), (0, 2), pf(0.0f0)
            )
            @test_throws CP._BatchIneligible batch([rep(big, r) for r in 1:2])
            free = PottsProblem(
                gg, initial_state(σ, kinds), lat, (0, 2), pf(0.0f0); seed = 2
            )
            wide = remake(free; u0 = with_capacity(initial_state(σ, kinds), 2n))
            @test_throws CP._BatchIneligible batch([rep(free, 1), rep(wide, 2)])
        end
    end
end

@testitem "EnsembleBatched on the device: solve(EnsembleProblem) end to end" setup = [
    CP_gpu,
] tags = [:corepotts, :gpu, :device, :gpu_only] begin
    using Logging: Logging
    @testset "EnsembleBatched on the device: solve(EnsembleProblem) end to end" begin
        CP = CorePotts
        backend = PottsDevices.device_backend()
        lat = Lattice((96, 96))
        σ, kinds = blocks((96, 96), 6)
        pf(λ) = (; J = SMatrix{3, 3, Float32}(gg_params().J), λ, V0 = 36.0f0, T = 10.0f0)
        gg = CPMFunction(gg_delta_H; temperature = gg_temperature)
        alg = CheckerboardCPM(; proposal = Moore(1))
        free = PottsProblem(gg, initial_state(σ, kinds), lat, (0, 20), pf(0.0f0); seed = 2)
        ens = EnsembleProblem(free)
        out(sol, ctx) = ((sol.t, [Array(u.ownership) for u in sol.u], sol.retcode), false)
        kw = (; backend, trajectories = 16, saveat = [0, 10])
        ref = solve(EnsembleProblem(free; output_func = out), alg, EnsembleSerial(); kw...)
        @test all(x -> x[1] == [0, 10, 20], ref.u)
        same(a) = all(i -> a.u[i] == ref.u[i], 1:16)
        # the default ensemble on a device batches (a debug record says so)
        e = EnsembleProblem(free; output_func = out)
        rec = (:debug, r"EnsembleBatched: 16 replicas")
        dbg = Logging.Debug
        auto = @test_logs rec min_level = dbg match_mode = :any solve(e, alg; kw...)
        @test same(auto)
        @test same(solve(e, alg, EnsembleBatched(); kw...))
        @test same(solve(e, alg, EnsembleBatched(); kw..., batch_size = 8))
        # batches of at most 5 replicas (the private cap), in order: 5, 5, 5 and 1, and
        # within SciMLBase batches of 8: 5 and 3 twice
        capped = CP.EnsembleBatched(false, false, 5)
        rec5 = (:debug, r"EnsembleBatched: 5 replicas")
        c5 = @test_logs rec5 min_level = dbg match_mode = :any solve(e, alg, capped; kw...)
        @test same(c5)
        @test same(solve(e, alg, capped; kw..., batch_size = 8))
        # an ensemble seed seeds every trajectory as EnsembleSerial does
        s1 = solve(e, alg, EnsembleBatched(); kw..., seed = 5)
        s2 = solve(e, alg, EnsembleSerial(); kw..., seed = 5)
        @test all(i -> s1.u[i] == s2.u[i], 1:16) && s1.u[1] != ref.u[1]
        # a rerun that output_func requests runs that trajectory again, alone, as
        # EnsembleSerial reruns it (the same ensemble seed: the same run)
        reruns = Ref(0)
        function again(sol, ctx)
            ctx.sim_id == 3 && ctx.repeat == 1 && (reruns[] += 1; return (0, true))
            return ((ctx.sim_id, ctx.repeat, out(sol, ctx)[1]), false)
        end
        ea = EnsembleProblem(free; output_func = again)
        r = solve(ea, alg, EnsembleBatched(); kw..., seed = 5)
        @test reruns[] == 1 && r.u[3][1:2] == (3, 2) && r.u[4][1:2] == (4, 1)
        rs = solve(ea, alg, EnsembleSerial(); kw..., seed = 5)
        @test reruns[] == 2 && all(i -> r.u[i] == rs.u[i], 1:16)
        @test r.u[3][3] == rs.u[3][3] && r.u[3][3][2] != r.u[4][3][2]
        # past FUSED_GROUP_MAX: explicit is refused naming EnsembleThreads(); the default
        # runs EnsembleThreads
        mσ, mk = blocks((216, 216), 6)
        big = PottsProblem(
            gg, initial_state(mσ, mk), Lattice((216, 216)), (0, 3), pf(0.0f0); seed = 1
        )
        be = EnsembleProblem(big; output_func = out)
        err = try
            solve(be, alg, EnsembleBatched(); backend, trajectories = 2)
            nothing
        catch x
            x
        end
        @test err isa ArgumentError && occursin("EnsembleThreads()", sprint(showerror, err))
        a = solve(be, alg; backend, trajectories = 2)
        b = solve(be, alg, EnsembleSerial(); backend, trajectories = 2)
        @test a.u == b.u
        # a capacity that a prob_func changes for one trajectory: the default falls back
        n = length(kinds)
        widen(q, ctx) = ctx.sim_id == 2 ?
            remake(q; u0 = with_capacity(initial_state(σ, kinds), 2n)) : q
        w = EnsembleProblem(free; prob_func = widen, output_func = out)
        wa = solve(w, alg; kw...)
        wb = solve(w, alg, EnsembleSerial(); kw...)
        @test all(i -> wa.u[i] == wb.u[i], 1:16)
        @test_throws ArgumentError solve(w, alg, EnsembleBatched(); kw...)
    end
end
