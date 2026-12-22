# Split from gpu_tests.jl; uses CP_gpu setup.
@testitem "device: compartments on the device" setup = [CP_gpu] tags = [
    :corepotts, :gpu, :device, :gpu_only,
] begin
    backend = PottsDevices.device_backend()
    @testset "compartments on the device" begin
        σ, kinds, cluster = compartment_cells((48, 48), 8, 4)
        lat = Lattice((48, 48))
        n = length(kinds)
        f, p64 = compartment_model(; λs = 0.05)
        p = (;
            J = SMatrix{3, 3, Float32}(p64.J), Jint = 2.0f0, λ = 1.0f0, V0 = (
                48.0f0, 16.0f0,
            ),
            λc = 1.0f0, Vc = 64.0f0, λs = 0.05f0, Sc = 32.0f0, T = 10.0f0,
        )
        st = initial_state(
            σ, kinds; cell = init_clusters(
                σ, cluster, lat; relation = Moore(1), T = Float32
            )
        )
        u = solve(
            PottsProblem(f, st, lat, (0, 60), p; relations = (; surface = Moore(1))),
            CheckerboardCPM(); backend
        ).u[end]
        @test u.ownership != σ
        @test u.cell.cluster_volume == recompute_cluster_volume(u.ownership, u.cell.cluster)
        @test u.cell.cluster_surface ≈
            recompute_cluster_surface(
            u.ownership, u.cell.cluster, lat,
            Moore(1)
        ) rtol = 1.0e-5

        # a cluster divides as a unit on the device
        σd = zeros(Int32, 40, 40)
        σd[11:30, 15:22] .= 1
        σd[18:23, 17:20] .= 2
        latd = Lattice((40, 40))
        cell = merge(init_moments(σd, latd, 2), init_clusters(σd, [1, 1], latd))
        std = with_capacity(initial_state(σd, Int32[1, 2]; cell), 6)
        tr(st, p, ctx, key, mcs, c) = mcs == 0 ? EVENT_DIVIDE_CLUSTER : EVENT_NONE
        fd = CPMFunction(
            gg_delta_H; temperature = gg_temperature, constraint = (
                st, p, prop, ctx
            ) -> false,
            lifecycle = Lifecycle(tr; cluster_normal = AlongMinorAxis{Float32}())
        )
        pd = (;
            J = SMatrix{3, 3, Float32}(gg_params().J), λ = 1.0f0, V0 = 40.0f0, T = 10.0f0,
        )
        ud = solve(
            PottsProblem(fd, std, latd, (0, 1), pd), CheckerboardCPM();
            backend
        ).u[end]
        @test ud.cell.volume[1:4] == Int32[68, 12, 68, 12]
        @test ud.cell.cluster[1:4] == Int32[1, 1, 3, 3]

        # cells and clusters divide in one pass on the device: root 1 divides its
        # cluster (member 2's own EVENT_DIVIDE yields to it); lone cell 3 divides alone
        σm = copy(σd)
        σm[3:8, 30:37] .= 3
        cm = merge(
            init_moments(σm, latd, 3), init_clusters(σm, [1, 1, 3], latd), (;
                tag = zeros(Float32, 3),
            )
        )
        stm = with_capacity(initial_state(σm, Int32[1, 2, 2]; cell = cm), 8)
        function trm(st, p, ctx, key, mcs, c)
            if mcs != 0
                return EVENT_NONE
            elseif c == 1
                return EVENT_DIVIDE_CLUSTER
            elseif c in (2, 3)
                return EVENT_DIVIDE
            else
                return EVENT_NONE
            end
        end
        function alone!(st, p, ctx, key, mcs, parent, daughter)
            st.cell.tag[parent] = st.cell.tag[daughter] = 1.0f0
            return nothing
        end
        function together!(st, p, ctx, key, mcs, parent, daughter)
            st.cell.tag[parent] = st.cell.tag[daughter] = 2.0f0
            return nothing
        end
        fm = CPMFunction(
            gg_delta_H; temperature = gg_temperature, constraint = (
                st, p, prop, ctx
            ) -> false,
            lifecycle = Lifecycle(
                trm; normal = (st, p, ctx, key, mcs, c) -> (0.0f0, 1.0f0), divide! = alone!,
                cluster_normal = AlongMinorAxis{Float32}(), cluster_divide! = together!
            )
        )
        um = solve(
            PottsProblem(fm, stm, latd, (0, 1), pd), CheckerboardCPM();
            backend
        ).u[end]
        @test Array(um.cell.volume)[1:6] == Int32[68, 12, 24, 68, 12, 24]
        @test Array(um.cell.cluster)[1:6] == Int32[1, 1, 3, 4, 4, 6]
        @test Array(um.cell.tag)[1:6] == Float32[2, 2, 1, 2, 2, 1]
        @test Array(um.cell.volume) == Int32[count(==(c), Array(um.ownership)) for c in 1:8]
        @test Array(um.cell.cluster_volume) ==
            recompute_cluster_volume(Array(um.ownership), Array(um.cell.cluster))
    end
end

@testitem "device: lattice domains on the device" setup = [CP_gpu] tags = [
    :corepotts, :gpu, :device, :gpu_only,
] begin
    backend = PottsDevices.device_backend()
    @testset "lattice domains on the device" begin
        disk(x) = (x[1] - 20.5)^2 + (x[2] - 20.5)^2 <= 18^2
        lat = Lattice((40, 40); boundary = Closed(), domain = disk)
        σ = zeros(Int32, 40, 40)
        σ[16:25, 16:25] .= 1
        σ[5:10, 18:23] .= 2
        # a division at MCS 5 rebuilds trackers on the host from the device context
        tr(st, p, ctx, key, mcs, c) = mcs == 5 && c == 1 ? EVENT_DIVIDE : EVENT_NONE
        f = CPMFunction(
            gg_delta_H; temperature = gg_temperature,
            lifecycle = Lifecycle(tr; normal = AlongMinorAxis{Float32}())
        )
        st = with_capacity(initial_state(σ, Int32[1, 2]; cell = init_moments(σ, lat, 2)), 4)
        p = (;
            J = SMatrix{3, 3, Float32}(gg_params().J), λ = 1.0f0, V0 = 60.0f0, T = 10.0f0,
        )
        u = solve(
            PottsProblem(f, st, lat, (0, 40), p), CheckerboardCPM(;
                proposal = Moore(1)
            ); backend
        ).u[end]
        @test all(u.ownership[.!lat.mask] .== 0)
        @test u.cell.volume == [count(==(c), u.ownership) for c in 1:4] &&
            u.cell.volume[3] > 0
    end
end

@testitem "device: a chain of two relationships on the device" setup = [CP_gpu] tags = [
    :corepotts, :gpu, :device, :gpu_only,
] begin
    backend = PottsDevices.device_backend()
    @testset "a chain of two relationships on the device" begin
        # A chain of two relationships: 1–2 a
        # bond (rest 12), 2–3 a tether (len 18); every centroid distance starts at 25
        latR = Lattice((64, 30))
        σR = zeros(Int32, 64, 30)
        σR[5:10, 12:17] .= 1
        σR[30:35, 12:17] .= 2
        σR[55:60, 12:17] .= 3
        cellR = merge(
            init_moments(σR, latR, 3), empty_links(1, 3, :bond; rest = Float32),
            empty_links(1, 3, :tether; len = Float32)
        )
        add_link!(
            (; links = cellR.links__bond, link_rest = cellR.link_rest), 1, 2;
            rest = 12.0f0
        )
        add_link!(
            (; links = cellR.links__tether, link_len = cellR.link_len), 2, 3;
            len = 18.0f0
        )
        function dHR(st, p, prop, ctx)
            J(a, b) = @inbounds p.J[kindidx(st, a), kindidx(st, b)]
            E(v, c) = p.λ * (v - p.V0)^2
            S1(a, b, k, d) = p.k * (d - st.cell.link_rest[k, a])^2
            S2(a, b, k, d) = p.k * (d - st.cell.link_len[k, a])^2
            return contact_delta(st.ownership, ctx, prop, J) +
                volume_delta(st.cell.volume, prop, E) +
                link_delta(
                Float32, st.cell, (; links = st.cell.links__bond), ctx, prop, S1
            ) +
                link_delta(
                Float32, st.cell, (; links = st.cell.links__tether), ctx, prop, S2
            )
        end
        function commitR!(st, p, prop, ctx)
            commit_volume!(st, p, prop, ctx)
            return commit_moments!(st.cell, ctx, prop)
        end
        f = CPMFunction(dHR; commit! = commitR!, temperature = gg_temperature)
        function pR(k)
            return (;
                J = SMatrix{3, 3, Float32}(gg_params().J),
                λ = 1.0f0, V0 = 36.0f0, T = 10.0f0, k = Float32(k),
            )
        end
        function prob(g, k, seed)
            return PottsProblem(
                g, initial_state(σR, [1, 1, 1]; cell = deepcopy(cellR)),
                latR, (0, 1500), pR(k); seed
            )
        end
        function dist(u)
            return (
                centroid_distance(Float64, u.cell, latR, 1, 2),
                centroid_distance(Float64, u.cell, latR, 2, 3),
            )
        end
        function runs(k, dev, seeds)
            return map(seeds) do seed
                integ = init(
                    prob(f, k, seed), CheckerboardCPM();
                    save_start = false, (dev ? (; backend) : (;))...
                )
                dev && @test integ.state.ownership isa PottsDevices.device_arraytype() &&
                    integ.state.cell.links__bond isa PottsDevices.device_arraytype()
                sol = solve!(integ)
                @test sol.retcode == ReturnCode.Success
                sol.u[end]
            end
        end
        us = runs(2, true, 1:4)
        for u in us
            σu = Array(u.ownership)
            @test u.cell.volume == [count(==(c), σu) for c in 1:3]
            ref = merge(init_moments(σu, latR, 3), (; volume = u.cell.volume))
            @test all(
                c -> all(
                    isapprox.(
                        centroid(u.cell, latR, c), centroid(ref, latR, c);
                        atol = 1.0e-3
                    )
                ),
                1:3
            )
            # the links are intact and each store keeps only its own pair
            B, Tt = (; links = Array(u.cell.links__bond)),
                (; links = Array(u.cell.links__tether))
            @test linked(B, 1, 2) && linked(B, 2, 1) && !linked(B, 2, 3)
            @test linked(Tt, 2, 3) && !linked(Tt, 1, 2)
            @test Array(u.cell.link_rest)[1, 1] == 12.0f0 &&
                Array(u.cell.link_len)[1, 2] == 18.0f0
        end
        gpu = dist.(us)
        cpu = dist.(runs(2, false, 101:104))            # independent seeds (D-029)
        m(x, i) = mean(getindex.(x, i))
        @info "reads on the device: bond, tether distance" device = (
            m(gpu, 1),
            m(gpu, 2),
        ) cpu = (
            m(cpu, 1), m(cpu, 2),
        )
        # relaxed toward rest
        @test abs(m(gpu, 1) - 12) < 2.5 && abs(m(gpu, 2) - 18) < 2.5
        # a consistency smoke check: the lockless checkerboard reads partners' centroids
        # live
        # comparable to CPU
        @test abs(m(gpu, 1) - m(cpu, 1)) < 2.5 && abs(m(gpu, 2) - m(cpu, 2)) < 2.5
        # negative control: without the spring the chain stays far from its rest lengths
        free = dist.(runs(0, true, 1:4))
        @info "reads on the device, k = 0" free = (m(free, 1), m(free, 2))
        @test m(free, 1) > 18 && m(free, 2) > 21
    end
end

@testitem "device: the frozen mask follows a lifecycle transition on the device" setup = [
    CP_gpu,
] tags = [
    :corepotts, :gpu, :device, :gpu_only,
] begin
    backend = PottsDevices.device_backend()
    @testset "the frozen mask follows a lifecycle transition on the device" begin
        # fixture in lifecycle.jl: cell 1 → frozen kind 2, cell 2 → free kind 1 at MCS 10
        S = 10
        sol = solve(
            fk_problem(fk_flip(S); kind = fk_swap, T = Float32),
            CheckerboardCPM(); backend, saveat = 1
        )
        @test sol.retcode == ReturnCode.Success && sol.stats.lifecycle.transitions == 2
        @test sol.stats.refreshes == 1
        @test fk_moved(sol, 1, 2:(S + 2)) >= (S + 1) ÷ 2
        @test fk_moved(sol, 2, 2:(S + 2)) == 0
        # frozen from the next sweep on
        @test fk_moved(sol, 1, (S + 3):31) == 0
        @test fk_moved(sol, 2, (S + 3):31) >= 9              # released
        @test frozen_sites(sol.prob, sol.u[end]) == fk_mask(sol.u[end], 2)
        # on the device the context holds the mask only; the count lives on the host
        integ = init(
            fk_problem(fk_flip(S); kind = fk_swap, T = Float32), CheckerboardCPM();
            backend
        )
        @test integ.ctx.mobility.sites === nothing && integ.nmobile == 900 - 36
        # D-089: the counts of a refresh after an event MCS stay on the device until a host
        # read point (here `current_state(integ)`), which corrects the MCS that ran with the
        # old count
        rm2(st, p, ctx, key, mcs, c) = mcs == S && c == 2 ? EVENT_REMOVE : EVENT_NONE
        integ = init(
            fk_problem(rm2; T = Float32), CheckerboardCPM();
            backend, save_start = false, save_everystep = false
        )
        for _ in 0:S
            step!(integ)
        end
        # mask current, count on the device
        @test integ.nmobile == 900 - 36
        @test count(!, Array(integ.ctx.mobility.frozen)) == 900
        # MCS S+1: no read-back …
        step!(integ)
        @test integ.nmobile == 900 - 36
        # … until a host read point: a read of `integ.stats` is one, as is
        # `current_state(integ)`
        @test integ.stats.lifecycle.removals == 1 && integ.nmobile == 900
        current_state(integ)
        @test integ.nmobile == 900 && integ.stats.lifecycle.removals == 1
        # D-253: the Int64 width (forced; it is the width above 2³¹ − 1 sites) on the
        # device. With 64-bit atomic adds the counted run equals its Int32 run; without them
        # (Metal) a mask that follows the state is refused at `init`, and a run without one
        # still runs
        function wide(f)
            CorePotts._FORCE_WIDE_SITES[] = true
            return try
                f()
            finally
                CorePotts._FORCE_WIDE_SITES[] = false
            end
        end
        fk32 = fk_problem(rm2; T = Float32)
        if CorePotts._atomic64(backend)
            # the device run is not reproducible (lockless): both widths run the event
            a = solve(fk32, CheckerboardCPM(); backend, saveat = 1)
            b = wide(() -> solve(fk32, CheckerboardCPM(); backend, saveat = 1))
            @test a.stats.attempts == b.stats.attempts &&
                a.stats.lifecycle.removals == b.stats.lifecycle.removals == 1
        else
            @test_throws ArgumentError wide(() -> init(fk32, CheckerboardCPM(); backend))
            static = fk_problem(rm2; T = Float32, sys = nothing)
            @test wide(() -> solve(static, CheckerboardCPM(); backend)).retcode ==
                ReturnCode.Success
        end
        @test integ.stats.attempts == (S + 1) * (900 - 36) + 900      # MCS S+1 corrected
        # removal of the frozen cell: the mobile-site count grows by the device count
        sol = solve(fk_problem(rm2; T = Float32), CheckerboardCPM(); backend)
        @test sol.stats.attempts == (S + 1) * (900 - 36) + (30 - S - 1) * 900
        @test sol.u[end].cell.volume[1:2] ==
            [count(==(c), sol.u[end].ownership) for c in 1:2]
        # negative control: a static mask does not follow the transition
        ctl = solve(
            fk_problem(fk_flip(S); kind = fk_swap, sys = nothing, T = Float32),
            CheckerboardCPM(); backend, saveat = 1
        )
        @test fk_moved(ctl, 1, (S + 3):31) >= 9 && ctl.stats.refreshes == 0
        # a domain without frozen kinds: a division, and no refresh
        dp = fk_domain_problem(; T = Float32)
        sol = solve(dp, CheckerboardCPM(); backend)
        @test sol.stats.lifecycle.divisions == 1 && sol.stats.refreshes == 0
        @test sol.stats.attempts == 8 * count(dp.lattice.mask)
        @test all(sol.u[end].ownership[.!dp.lattice.mask] .== 0)
    end
end

@testitem "device: 3D shell rule and the ΔH track on the device" setup = [CP_gpu] tags = [
    :corepotts, :gpu, :device, :gpu_only,
] begin
    backend = PottsDevices.device_backend()
    @testset "3D shell rule and the ΔH track on the device" begin
        # the arc-or-pair rule on the 26-site shell compiles for the device
        lat3 = Lattice((18, 18, 18))
        σ3, k3 = blocks((18, 18, 18), 4; gap = 1)
        function ok3(st, p, prop, ctx)
            return ring_arcs(st.ownership, ctx, prop) <= 1 ||
                (
                ring_cells(st.ownership, ctx, prop) == 2 &&
                    ring_medium(st.ownership, ctx, prop) == 0
            )
        end
        f3 = CPMFunction(gg_delta_H; temperature = gg_temperature, constraint = ok3)
        p3 = (;
            J = SMatrix{3, 3, Float32}(gg_params().J), λ = 1.0f0, V0 = 64.0f0, T = 12.0f0,
        )
        u3 = solve(
            PottsProblem(f3, initial_state(σ3, k3), lat3, (0, 10), p3; contact = Moore(1)),
            CheckerboardCPM(); backend
        ).u[end]
        @test u3.ownership != σ3
        @test u3.cell.volume == [count(==(c), u3.ownership) for c in eachindex(k3)]
        @test all(c -> components(u3.ownership, lat3, c) == 1, eachindex(k3))
        # the track: Float32 per-site sums reduced at the read points, 0 syncs per quiet MCS
        σt, kt = blocks((48, 48), 5)
        latt = Lattice((48, 48))
        pt = (;
            J = SMatrix{3, 3, Float32}(gg_params().J), λ = 1.0f0, V0 = 25.0f0, T = 10.0f0,
        )
        on = CPMFunction(
            gg_delta_H; temperature = gg_temperature,
            track = CorePotts.TrackEnergyChange{Float32}()
        )
        off = CPMFunction(gg_delta_H; temperature = gg_temperature)
        mk(f) = PottsProblem(f, initial_state(σt, kt), latt, (0, 20), pt)
        a, b = solve(mk(off), CheckerboardCPM(); backend),
            solve(mk(on), CheckerboardCPM(); backend)
        H(u) = total_H(u, latt, mk(on).contact, pt)
        @test a.stats.accepted_energy_change === nothing
        @test b.stats.accepted_energy_change isa Float64
        # concurrent copies of one cell each take ΔH against its totals before the other's
        # commit (lockless), so on a device the track is the energy change to within that
        @test isapprox(b.stats.accepted_energy_change, H(b.u[end]) - H(b.u[1]); rtol = 0.01)
        @test abs(H(b.u[end]) - H(b.u[1])) > 100
        for f in (off, on)
            integ = init(
                mk(f), CheckerboardCPM(); backend, save_start = false,
                save_everystep = false, save_end = false
            )
            step!(integ)
            s = CorePotts._stats(integ)
            c0 = (s.syncs, s.transfers)
            step!(integ)
            step!(integ)
            @test (s.syncs, s.transfers) == c0
        end
    end
end

# The device lifecycle with the optional trackers: the surface tracker, contact counts,
# cluster volume and surface, the frozen-mask refresh and the Euler columns, against
# oracles from σ (and the full no-`double` scan below then sees these kernels, D-157).
@testitem "the device lifecycle with the optional trackers (surface, contact counts, \
    clusters, frozen mask)" setup = [CP_gpu] tags = [
    :corepotts, :gpu, :device, :gpu_only,
] begin
    @testset "the device lifecycle with the optional trackers (surface, contact counts, \
        clusters, frozen mask)" begin
        backend = PottsDevices.device_backend()
        alg = CheckerboardCPM()
        begin
            # a cluster divides as a unit; cell surface and cluster surface tracked
            # (Moore(1))
            σd = zeros(Int32, 40, 40)
            σd[11:30, 15:22] .= 1
            σd[18:23, 17:20] .= 2
            latd = Lattice((40, 40))
            rel = relation(Moore(1), latd)
            cell = merge(
                init_moments(σd, latd, 2), init_clusters(
                    σd, [1, 1], latd; relation = Moore(1), T = Float32
                ),
                (; surface = recompute_surface(σd, latd, rel, 2; T = Float32))
            )
            std = with_capacity(initial_state(σd, Int32[1, 2]; cell), 6)
            tr(st, p, ctx, key, mcs, c) = mcs == 0 ? EVENT_DIVIDE_CLUSTER : EVENT_NONE
            fd = CPMFunction(
                gg_delta_H; temperature = gg_temperature, constraint = (
                    st, p, prop, ctx
                ) -> false,
                lifecycle = Lifecycle(tr; cluster_normal = AlongMinorAxis{Float32}())
            )
            pd = (;
                J = SMatrix{3, 3, Float32}(gg_params().J),
                λ = 1.0f0, V0 = 40.0f0, T = 10.0f0,
            )
            prob = PottsProblem(
                fd, std, latd, (0, 1), pd; relations = (; surface = Moore(1))
            )
            u = solve(prob, alg; backend).u[end]
            σu, cl = Array(u.ownership), Array(u.cell.cluster)
            @test Array(u.cell.volume)[1:4] == Int32[68, 12, 68, 12]
            @test cl[1:4] == Int32[1, 1, 3, 3]
            @test Array(u.cell.volume) == Int32[count(==(c), σu) for c in eachindex(cl)]
            @test Array(u.cell.cluster_volume) == recompute_cluster_volume(σu, cl)
            @test Array(u.cell.cluster_surface) ≈
                recompute_cluster_surface(σu, cl, latd, Moore(1); T = Float32)
            @test Array(u.cell.surface) ≈ brute_surface(σu, latd, rel, length(cl))
            # contact counts through divisions and a kind change (contact_counts.jl's
            # fixture)
            cp = remake(
                cc_problem(); p = merge(
                    gg_params(Float32), (;
                        V0 = 36.0f0, T = 8.0f0,
                    )
                )
            )
            sol = solve(cp, alg; backend, saveat = 1)
            @test sol.stats.lifecycle.divisions >= 3 && sol.stats.lifecycle.transitions >= 1
            @test cc_bad(sol, cp.lattice) == 0
            # the frozen mask follows a removal (lifecycle.jl's fixture)
            S = 10
            rm2(st, p, ctx, key, mcs, c) = mcs == S && c == 2 ? EVENT_REMOVE : EVENT_NONE
            fp = fk_problem(rm2; T = Float32)
            sol = solve(fp, alg; backend)
            @test sol.stats.attempts == (S + 1) * (900 - 36) + (30 - S - 1) * 900
            @test sol.u[end].cell.volume[1:2] ==
                [count(==(c), sol.u[end].ownership) for c in 1:2]
            # the Euler columns through divisions (euler.jl's fixture): zeroed and summed
            # from σ
            ep = remake(
                eu_problem(); p = merge(
                    gg_params(Float32), (;
                        V0 = 30.0f0, T = 8.0f0,
                    )
                )
            )
            sol = solve(ep, alg; backend, saveat = 1)
            @test sol.stats.lifecycle.divisions >= 2
            @test sum(
                u -> eu_bad(map(Array, u.cell), Array(u.ownership), ep.lattice),
                sol.u
            ) ==
                0
        end
    end
end

@testitem "whole-cell connectivity on the device" setup = [CP_gpu] tags = [
    :corepotts, :gpu, :device, :gpu_only,
] begin
    @testset "whole-cell connectivity on the device" begin
        backend = PottsDevices.device_backend()
        σ, kinds = blocks((32, 32), 5)
        lat = Lattice((32, 32))
        p = merge(gg_params(Float32), (; V0 = 25.0f0, T = 12.0f0))
        H = CorePotts.ConnectivityHooks
        for (f, splits) in (
                (
                    CPMFunction(
                        gg_delta_H; temperature = gg_temperature,
                        connectivity = H(; post = global_post_window, uses_global = true)
                    ),
                    false,
                ),
                (
                    CPMFunction(
                        gg_delta_H; temperature = gg_temperature,
                        connectivity = H(;
                            post = global_post_exact, uses_global = true,
                            exact_veto = true
                        )
                    ), false,
                ),
                (
                    CPMFunction(
                        global_penalty_dH; temperature = gg_temperature,
                        connectivity = H(; defer = global_defer_check, uses_global = true)
                    ),
                    true,
                ),
            )
            prob = PottsProblem(f, initial_state(σ, kinds), lat, (0, 8), p)
            integ = init(
                prob, CheckerboardCPM(; proposal = Moore(1));
                backend, save_start = false, save_end = false
            )
            prev = first(recompute_pieces(σ, lat, Val(false), length(kinds)))
            up = 0
            for _ in 1:8
                step!(integ)
                now = first(
                    recompute_pieces(
                        Array(integ.state.ownership), lat, Val(false),
                        length(kinds)
                    )
                )
                up += count(now .> prev)
                prev = now
            end
            @test integ.retcode == ReturnCode.Default
            # the veto: no cell's pieces increase
            splits || @test up == 0
            @test current_state(integ).cell.volume ==
                [count(==(c), Array(integ.state.ownership)) for c in eachindex(kinds)]
            @test integ.stats.connectivity_deferred isa Int
        end
    end
end

# The lockless checkerboard on the device: concurrent copies keep every tracker exact,
# the serial pass and the windowed search keep vetoed cells whole, and the device commits at
# the CPU's rate (statistically: D-029; runs are not reproducible on a device)
@testitem "lockless checkerboard on the device (PottsDevices.device_name())" setup = [
    CP_gpu,
] tags = [
    :corepotts, :gpu, :device, :gpu_only,
] begin
    @testset "lockless checkerboard on the device ($(PottsDevices.device_name()))" begin
        backend = PottsDevices.device_backend()
        lat = Lattice((96, 96))
        σ, kinds = blocks((96, 96), 6)
        n = length(kinds)
        pf = (;
            J = SMatrix{3, 3, Float32}(gg_params().J), λ = 1.0f0, V0 = 36.0f0, T = 10.0f0,
        )
        recount(u) = [count(==(c), u.ownership) for c in 1:n]
        prob = PottsProblem(
            CPMFunction(gg_delta_H; temperature = gg_temperature),
            initial_state(σ, kinds), lat, (0, 30), pf
        )
        for kw in (
                (;), (; region = 3), (; region = 4, switches = 4), (;
                    region = 1, parts = 4,
                ),
            )
            alg = CheckerboardCPM(; proposal = Moore(1), kw...)
            g = solve(remake(prob; seed = 3), alg; backend)
            @test g.u[end].cell.volume == recount(g.u[end])
            @test g.stats.committed == g.stats.accepted > 0
            n_cb = max(10, required_n(sqrt(2) * 250.0, 1000.0; alpha = 1.0e-3, power = 0.9))
            cg = Float64[
                solve(remake(prob; seed), alg; backend).stats.committed
                    for seed in 1:n_cb
            ]
            cc = Float64[
                solve(remake(prob; seed), alg).stats.committed
                    for seed in 11:(10 + n_cb)
            ]
            margin = 0.05 * mean(cc)
            @test stat_accept(cg, cc; margin, alpha = 1.0e-3).pass
            @test !stat_accept(0.5 .* cg, cc; margin, alpha = 1.0e-3).pass
        end
        # moments (atomic sums, re-centered once per MCS) and on-copy counters that read
        # their own value (atomic changes): gains minus losses equal each cell's volume
        # change, so no update was lost
        function commitM!(st, p, prop, ctx)
            commit_volume!(st, p, prop, ctx)
            commit_moments!(st.cell, ctx, prop)
            g = prop.new == 0 ? Int32(0) : st.cell.gain[prop.new]
            CorePotts.oncopy_cell!(st.cell.gain, prop.new, g + Int32(1), g, ctx)
            l = prop.old == 0 ? Int32(0) : st.cell.loss[prop.old]
            CorePotts.oncopy_cell!(st.cell.loss, prop.old, l + Int32(1), l, ctx)
            return nothing
        end
        cell = merge(
            init_moments(σ, lat, n), (;
                gain = zeros(Int32, n), loss = zeros(Int32, n),
            )
        )
        mprob = PottsProblem(
            CPMFunction(gg_delta_H; temperature = gg_temperature, commit! = commitM!),
            initial_state(σ, kinds; cell), lat, (0, 30), pf; seed = 5
        )
        u0 = initial_state(σ, kinds)
        u = solve(mprob, CheckerboardCPM(; proposal = Moore(1)); backend).u[end]
        @test u.cell.volume == recount(u)
        @test u.cell.gain .- u.cell.loss == u.cell.volume .- u0.cell.volume
        @test sum(u.cell.gain) > 1000
        ref = merge(init_moments(u.ownership, lat, n), (; volume = u.cell.volume))
        @test all(
            c -> all(
                isapprox.(centroid(u.cell, lat, c), centroid(ref, lat, c); atol = 1.0e-6)
            ),
            1:n
        )
        # a `Global` veto: exact (the serial pass) and in a window of 2 (searched in the
        # phase)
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
        pieces0 = first(CorePotts.recompute_pieces(σ, lat, Val(false), n))
        for hooks in (
                CorePotts.ConnectivityHooks(;
                    post = post_x, uses_global = true,
                    exact_veto = true
                ),
                CorePotts.ConnectivityHooks(;
                    post = post_w, uses_global = true,
                    window = 2
                ),
            )
            cprob = PottsProblem(
                CPMFunction(gg_delta_H; temperature = gg_temperature, connectivity = hooks),
                initial_state(σ, kinds), lat, (0, 20), pf; seed = 7
            )
            sol = solve(cprob, CheckerboardCPM(; proposal = Moore(1)); backend)
            uc = sol.u[end]
            @test uc.cell.volume == recount(uc)
            @test all(
                first(CorePotts.recompute_pieces(uc.ownership, lat, Val(false), n)) .<=
                    pieces0
            )   # no cell splits
            @test sol.stats.committed > 1000
            @test sol.stats.connectivity_deferred isa Int
        end
        # ensembles: concurrent trajectories (tasks, each with its own device queue; on one
        # thread they interleave at the waits) each stay consistent and draw their own
        # stream
        alg = CheckerboardCPM(; proposal = Moore(1))
        runs = fetch.(
            [
                Threads.@spawn(solve(remake(prob; seed = 20 + k), alg; backend))
                    for k in 1:4
            ]
        )
        @test all(
            s -> s.u[end].cell.volume == recount(s.u[end]) &&
                s.stats.committed == s.stats.accepted > 0,
            runs
        )
        @test allunique([s.u[end].ownership for s in runs])
        # EnsembleThreads by default; more trajectories than DEVICE_MAX_STREAMS (D-407)
        ens = solve(EnsembleProblem(prob), alg; backend, trajectories = 10)
        @test length(ens.u) == 10
        @test all(s -> s.u[end].cell.volume == recount(s.u[end]), ens.u) &&
            allunique([s.u[end].ownership for s in ens.u])
        # the capped map runs device trajectories on 2 tasks at any thread count
        capped = CorePotts._stream_map(
            i -> solve(remake(prob; replica = i), alg; backend), 11:14, 2
        )
        @test all(s -> s.u[end].cell.volume == recount(s.u[end]), capped) &&
            allunique([s.u[end].ownership for s in [ens.u; capped]])
    end
end

# The fused MCS (`fused_mcs_kernel!`): on a device an MCS whose blocks fit in one
# workgroup of the compiled kernel is one launch, its phases apart by workgroup barriers;
# a larger lattice launches per phase. Both paths run here (the per-phase one forced by
# `_fuse_mcs!(cache, 0)`), so the GPU group compiles every sweep kernel. A model whose
# copies read nothing another work item writes (no volume term) runs the same in any
# order of the work items, so the two paths are compared bitwise on the device; the
# others by their invariants. With region = 3 (work items 21 sites apart) the dynamics of
# small cells are order-independent too, and the tracked energy change is the energy's
# change (D-370); both controls run on 625 blocks, a workgroup of 640.
@testitem "lockless checkerboard on the device: one launch per MCS" setup = [
    CP_gpu,
] tags = [
    :corepotts, :gpu, :device, :gpu_only,
] begin
    @testset "lockless checkerboard on the device: one launch per MCS" begin
        backend = PottsDevices.device_backend()
        KI = CorePotts.KernelInterface
        lat = Lattice((96, 96))
        σ, kinds = blocks((96, 96), 6)
        n = length(kinds)
        pf(λ) = (; J = SMatrix{3, 3, Float32}(gg_params().J), λ, V0 = 36.0f0, T = 10.0f0)
        recount(u) = [count(==(c), u.ownership) for c in 1:n]
        pieces(o) = first(CorePotts.recompute_pieces(o, lat, Val(false), n))
        host(u) = CorePotts.Adapt.adapt(Array, u)
        alg = CheckerboardCPM(; proposal = Moore(1))
        dinit(prob, a = alg) = init(
            prob, a; backend, save_start = false, save_everystep = false, save_end = false
        )
        unfused(prob, a = alg) = (i = dinit(prob, a); CorePotts._fuse_mcs!(i.cache, 0); i)
        gg = CPMFunction(gg_delta_H; temperature = gg_temperature)
        free = PottsProblem(gg, initial_state(σ, kinds), lat, (0, 10), pf(0.0f0); seed = 2)

        @testset "the choice of the path" begin
            c = dinit(free).cache
            nb = CorePotts.nblocks(c.layout)
            w = KI.sub_group_size(backend)
            a = CorePotts._with_round(
                c.args, CorePotts._fused_round(c, free.p, 0, 1, length(c.order))
            )
            m = CorePotts._max_group(backend, c.fused, c.group, a)
            cap = min(m, KI.max_work_group_size(backend), CorePotts.FUSED_GROUP_MAX)
            @test nb <= c.group <= cap
            @test c.group % w == 0 || c.group == cap
            # past `FUSED_GROUP_MAX` (729 blocks), and past the device's workgroup limit:
            # one launch per phase
            mσ, mk = blocks((216, 216), 6)
            mlat = Lattice((216, 216))
            mprob = PottsProblem(gg, initial_state(mσ, mk), mlat, (0, 2), pf(1.0f0))
            mc = dinit(mprob).cache
            @test CorePotts.nblocks(mc.layout) == 729 && mc.group == 0
            big = Lattice((400, 400))
            bσ, bk = blocks((400, 400), 6)
            bprob = PottsProblem(gg, initial_state(bσ, bk), big, (0, 2), pf(1.0f0))
            bc = dinit(bprob).cache
            @test CorePotts.nblocks(bc.layout) > KI.max_work_group_size(backend)
            @test bc.group == 0
        end

        @testset "the same run as the per-phase launches" begin
            fz, ref = dinit(free), unfused(free)
            @test fz.cache.group > 0 && ref.cache.group == 0
            P = length(fz.cache.order)
            for _ in 1:10
                lf, lr = fz.stats.launches, ref.stats.launches
                step!(fz)
                step!(ref)
                @test fz.stats.launches - lf == 1
                @test ref.stats.launches - lr == P
                @test Array(fz.state.ownership) == Array(ref.state.ownership)
            end
            @test Array(fz.state.ownership) != σ
            u = host(current_state(fz))
            @test u.cell.volume == recount(u)
            @test fz.stats.committed == ref.stats.committed > 0
            # the passes of a sub-MCS Repeat: pass j of 4 runs its quarter of the phases
            fz, ref = dinit(free), unfused(free)
            for t in 0:1, j in 1:4
                @test CorePotts.checkerboard_mcs!(fz.cache, fz.p, t, (j, 4)) == 1
                @test CorePotts.checkerboard_mcs!(ref.cache, ref.p, t, (j, 4)) == P ÷ 4
                @test Array(fz.state.ownership) == Array(ref.state.ownership)
            end
        end

        @testset "twenty waves: the same run, repeated, and the exact energy change" begin
            # A workgroup of 640 (20 waves of 32) runs its phases on several SIMDs at once,
            # so a missing barrier or a late write would show here and not with a few
            # waves. Two order-independent runs of 625 blocks over 30 MCS: no volume term
            # (200²), and a volume term with region = 3 on 600², where the work items are
            # 21 sites apart and no cell (6 × 6) reaches two of them (D-370). Each is equal
            # bitwise on both paths and on a second fused run, and with region = 3 the
            # tracked energy change is the energy's change.
            function wide(d, λ, r; seed)
                wσ, wk = blocks((d, d), 6)
                f = CPMFunction(
                    gg_delta_H; temperature = gg_temperature,
                    track = CorePotts.TrackEnergyChange{Float32}()
                )
                prob = PottsProblem(
                    f, initial_state(wσ, wk), Lattice((d, d)), (0, 30), pf(λ); seed
                )
                return prob, CheckerboardCPM(; proposal = Moore(1), region = r), wσ
            end
            function vols(u)
                v = zeros(Int32, length(u.cell.volume))
                for c in u.ownership
                    c > 0 && (v[c] += 1)
                end
                return v
            end
            for (d, λ, r) in ((200, 0.0f0, 1), (600, 1.0f0, 3))
                prob, a, wσ = wide(d, λ, r; seed = 11)
                fz, ref, fz2 = dinit(prob, a), unfused(prob, a), dinit(prob, a)
                nb = CorePotts.nblocks(fz.cache.layout)
                @test nb == 625
                c0 = fz.cache
                if c0.group == 0        # a device whose compiled kernel holds fewer items
                    P0 = length(c0.order)
                    a0 = CorePotts._with_round(
                        c0.args, CorePotts._fused_round(c0, prob.p, 0, 1, P0)
                    )
                    @test CorePotts._max_group(backend, c0.fused, nb, a0) < nb
                    continue
                end
                @test fz.cache.group >= 640
                lat_d = Lattice((d, d))
                u0 = host(current_state(fz))
                for _ in 1:30
                    step!(fz)
                    step!(ref)
                    step!(fz2)
                    @test Array(fz.state.ownership) == Array(ref.state.ownership)
                end
                @test Array(fz2.state.ownership) == Array(fz.state.ownership) != wσ
                for integ in (fz, ref)
                    u = host(current_state(integ))
                    @test u.cell.volume == vols(u)
                    r == 3 || continue
                    dH = total_H(u, lat_d, prob.contact, prob.p) -
                        total_H(u0, lat_d, prob.contact, prob.p)
                    @test abs(dH) > 1000
                    @test integ.stats.accepted_energy_change ≈ dH rtol = 1.0e-4
                end
            end
        end

        @testset "a Global veto, the serial pass and the re-centering" begin
            # a veto in a window is decided in the phase, so the MCS fuses; an exact veto
            # goes through the serial pass, which keeps the per-phase launches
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
            veto(hooks) = PottsProblem(
                CPMFunction(gg_delta_H; temperature = gg_temperature, connectivity = hooks),
                initial_state(σ, kinds), lat, (0, 20), pf(1.0f0); seed = 7
            )
            wprob = veto(
                CorePotts.ConnectivityHooks(; post = post_w, uses_global = true, window = 2)
            )
            xprob = veto(
                CorePotts.ConnectivityHooks(;
                    post = post_x, uses_global = true, exact_veto = true
                )
            )
            function commit_m!(st, p, prop, ctx)
                commit_volume!(st, p, prop, ctx)
                return commit_moments!(st.cell, ctx, prop)
            end
            mprob = PottsProblem(
                CPMFunction(gg_delta_H; temperature = gg_temperature, commit! = commit_m!),
                initial_state(σ, kinds; cell = init_moments(σ, lat, n)), lat, (0, 20),
                pf(1.0f0); seed = 5
            )
            pieces0 = pieces(σ)
            @test !CorePotts._serial_pass(dinit(wprob).cache.serial, wprob.f)
            @test CorePotts._serial_pass(dinit(xprob).cache.serial, xprob.f)
            for (integ, fused) in (
                    (dinit(wprob), true), (unfused(wprob), false), (dinit(xprob), false),
                )
                @test (integ.cache.group > 0) == fused
                foreach(_ -> step!(integ), 1:20)
                u = host(current_state(integ))
                @test u.cell.volume == recount(u)
                @test all(pieces(u.ownership) .<= pieces0)      # no cell splits
                @test integ.stats.committed > 1000
                @test integ.retcode == ReturnCode.Default
            end
            for integ in (dinit(mprob), unfused(mprob))
                @test CorePotts._recenters(integ.cache.args.st.cell, integ.cache.args.ctx)
                foreach(_ -> step!(integ), 1:20)
                u = host(current_state(integ))
                @test u.cell.volume == recount(u)
                ref = merge(init_moments(u.ownership, lat, n), (; volume = u.cell.volume))
                @test all(
                    c -> all(
                        isapprox.(
                            centroid(u.cell, lat, c), centroid(ref, lat, c); atol = 1.0e-6
                        )
                    ),
                    1:n
                )
            end
        end

        @testset "a warm fused step allocates nothing" begin
            wprob = PottsProblem(gg, initial_state(σ, kinds), lat, (0, 100), pf(1.0f0))
            integ = dinit(wprob)
            @test integ.cache.group > 0
            stepped(integ) = @allocated step!(integ)
            foreach(_ -> stepped(integ), 1:3)
            @test stepped(integ) == 0
        end
    end
end

# A float cell sum on the device equals the host bitwise (exact fixed point), in the
# Int64 form and in the paired 32-bit form of backends without 64-bit atomics (Metal),
# forced here. Negative control: the float atomics of the code before integer cell sums
# differ from the host.
@testitem "float cell sums on the device equal the host bitwise" setup = [CP_gpu] tags = [
    :corepotts, :gpu, :device, :gpu_only,
] begin
    using ForwardDiff: ForwardDiff
    @testset "float cell sums on the device equal the host bitwise" begin
        backend = PottsDevices.device_backend()
        dims = (96, 80)
        σ = cs_owners(dims)
        n = Int(maximum(σ))
        v = Float32.(cs_values(dims))
        bits(x) = reinterpret(UInt32, Array(x))
        host = cs_run!(cs_state(σ, v, n; T = Float32))
        for paired in (false, true)
            CorePotts._FORCE_PAIRED[] = paired
            try
                st = CorePotts._to_backend(backend, cs_state(σ, v, n; T = Float32))
                @test bits(cs_run!(st; backend)) == bits(host)
            finally
                CorePotts._FORCE_PAIRED[] = false
            end
        end
        # non-finite values on the device
        w = copy(v)
        w[findfirst(==(1), σ)] = NaN32
        w[findfirst(==(2), σ)] = -Inf32
        d = Array(
            cs_run!(
                CorePotts._to_backend(backend, cs_state(σ, w, n; T = Float32));
                backend
            )
        )
        @test isnan(d[1]) && d[2] == -Inf32 && bits(d[3:n]) == bits(host[3:n])
        # a Dual column is summed by parts on the device: each part ≈ its float sum
        D2 = ForwardDiff.Dual{Nothing, Float32, 2}
        sr = CorePotts.reduce_scratch(n)
        vd = map(x -> D2(x, ForwardDiff.Partials((2x, -x))), v)
        st = initial_state(
            σ, ones(Int32, n); site = (; v = vd),
            cell = (; x = zeros(D2, n), sr.cell...), model = sr.model
        )
        dd = Array(cs_run!(CorePotts._to_backend(backend, st); backend))
        @test ForwardDiff.value.(dd) ≈ host
        @test [ForwardDiff.partials(x, 1) for x in dd] ≈ 2 .* host
        @test [ForwardDiff.partials(x, 2) for x in dd] ≈ -host
        CorePotts._FLOAT_ATOMICS[] = true
        try
            host0 = cs_run!(cs_state(σ, v, n; T = Float32))
            @test bits(
                cs_run!(
                    CorePotts._to_backend(backend, cs_state(σ, v, n; T = Float32));
                    backend
                )
            ) !=
                bits(host0)
        finally
            CorePotts._FLOAT_ATOMICS[] = false
        end
    end
end

# A weighted contact table on the device equals the host bitwise (integer
# weight units, Int64 and paired forms)
@testitem "weighted contact tables on the device equal the host bitwise" setup = [
    CP_gpu,
] tags = [
    :corepotts, :gpu, :device, :gpu_only,
] begin
    @testset "weighted contact tables on the device equal the host bitwise" begin
        backend = PottsDevices.device_backend()
        dims = (96, 80)
        σ = cs_owners(dims)
        n = Int(maximum(σ))
        lat = Lattice(dims)
        ctx = (;
            lattice = lat,
            touch = relation(Weighted(Moore(1), o -> 1 / sqrt(sum(abs2, o))), lat),
        )
        function run(b)
            st = initial_state(σ, ones(Int32, n); cell = empty_contacts(12, n; T = Float32))
            b isa CPU || (st = CorePotts._to_backend(b, st))
            ContactPhase(:touch)(st, nothing, ctx, RNGKey(0), 0, b)
            return (
                Array(st.cell.contact_nbr), Array(st.cell.contact_measure),
                Array(st.cell.contact_medium),
            )
        end
        hn, hm, hd = run(CPU())
        function meas(nbr, m, a, b)
            k = findfirst(==(b), view(nbr, :, a))
            return k === nothing ? 0.0f0 : m[k, a]
        end
        for paired in (false, true)
            CorePotts._FORCE_PAIRED[] = paired
            try
                dn, dm, dd = run(backend)
                @test reinterpret(UInt32, dd) == reinterpret(UInt32, hd)
                @test all(
                    a -> all(b -> meas(dn, dm, a, b) === meas(hn, hm, a, b), 1:n),
                    1:n
                )
            finally
                CorePotts._FORCE_PAIRED[] = false
            end
        end
    end
end

@testitem "device IR: no double in any kernel this suite compiled" setup = [CP_gpu] tags = [
    :corepotts, :gpu, :device, :gpu_only, :device_scan,
] begin
    if PottsDevices.device_name() == "rocm"
        isdefined(Main, :DeviceIRScan) || Base.include(Main, DEVICE_IR_SCAN)
        Base.invokelatest(Main.DeviceIRScan.check, "CorePotts")
    end
end

@testitem "device IR: the minimum image divides by no lattice length" setup = [
    CP_gpu,
] tags = [
    :corepotts, :gpu, :device, :gpu_only,
] begin
    # The device LLVM of `min_image` holds no 64-bit division or remainder by a runtime
    # value (a division by the constant 2 is a shift). Negative control: the floor-division
    # wrap it replaced is flagged. ROCm only: the module comes from GPUCompiler's job.
    if PottsDevices.device_name() == "rocm"
        AMDGPU = PottsDevices.device_package()
        GPUCompiler = AMDGPU.GPUCompiler
        function device_ir(f, TT)
            config = AMDGPU.Compiler.compiler_config(AMDGPU.device(); kernel = false)
            mi = GPUCompiler.methodinstance(typeof(f), Base.to_tuple_type(TT))
            job = GPUCompiler.CompilerJob(mi, config)
            return sprint(io -> GPUCompiler.code_llvm(io, job; dump_module = true))
        end
        runtime_div = r"\b[su](?:div|rem) i64 [^,]+, %"
        ndiv(ir) = count(l -> occursin(runtime_div, l), split(ir, '\n'))
        floor_wrap(l::Lattice{N}, x, a) where {N} = ntuple(Val(N)) do d
            δ = x[d] - a[d]
            n = l.dims[d]
            l.periodic[d] ? δ - n * fld(δ + cld(n, 2) - 1, n) : δ
        end
        @testset "$(N)-D" for N in (2, 3)
            TT = (typeof(Lattice(ntuple(_ -> 8, N))), NTuple{N, Int}, NTuple{N, Int})
            @test ndiv(device_ir(min_image, TT)) == 0
            @test ndiv(device_ir(floor_wrap, TT)) >= N
        end
    else
        @test_skip "the device LLVM scan runs on ROCm"
    end
end
