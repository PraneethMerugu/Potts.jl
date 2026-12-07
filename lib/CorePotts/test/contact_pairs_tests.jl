# The per-pair contact store (`src/contact_pairs.jl`, parallel-mechanisms §5.9, issue
# #111): ordinary tests (D-048) against an independent brute-force store from σ, after
# every MCS on both algorithms, with the anchors moving, after a host rebuild, on 3D and
# hexagonal lattices and on the device; the lockless insert under contention; the
# overflow status word; and zero bytes per warm step.

@testsetup module CP_contact_pairs
using Test, CorePotts, StaticArrays, Statistics, Random
using SciMLBase: SciMLBase, ReturnCode, remake
using CorePotts: RNGKey, draw, uniform, bounded, stream_id, cell_entity, coordinates,
    linear_index, shift, min_image
include("shared/gg_model.jl")
include("shared/contact_pairs.jl")
# PottsDevices: the device of the GPU group (test/shared/devices.jl)
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "devices.jl"))
include("shared/export_all.jl")
end

@testitem "contact pairs: the state, the queries and the refusals" setup = [
    CP_contact_pairs,
] tags = [:corepotts, :contact_pairs] begin
    @testset "the state equals the brute-force store" begin
        for sums in (true, false)
            st, lat = cp_state((30, 24), 5, Moore(1); degree = 16, sums)
            @test cp_matches(st, lat, relation(Moore(1), lat))
            @test cp_rows_ok(st.cell)
            @test haskey(st.cell, :pair_sum) == sums
            @test st.model[CorePotts.PAIR_STATUS] == UInt32[0]
        end
        # the rows are sorted by partner; the medium is never a partner
        st, lat = cp_state((30, 24), 5, Moore(1); degree = 16)
        for c in axes(st.cell.pair_cell, 2)
            ids = filter(!=(0), st.cell.pair_cell[:, c])
            @test issorted(ids) && !(0 in ids)
        end
        @test pair_slot(st.cell, 1, 0) == 0 && pair_contacts(st.cell, 1, 0) == 0
        # a cell removed (cell 3) has an empty row and is in no row
        @test all(==(0), st.cell.pair_cell[:, 3]) && !any(==(3), st.cell.pair_cell)
    end
    @testset "pair_point is the mean contact point about the centroid" begin
        st, lat = cp_state((30, 24), 5, Moore(1); degree = 16)
        rel = relation(Moore(1), lat)
        σ = st.ownership
        npt = 0
        for c in axes(st.cell.pair_cell, 2), j in axes(st.cell.pair_cell, 1)
            q = st.cell.pair_cell[j, c]
            q == 0 && continue
            a = Tuple(Int.(st.cell.anchor[:, c]))
            # brute force in Float64: the link midpoints and the sites, unwrapped about a
            mids = Vector{Float64}[]
            for i in 1:nsites(lat)
                σ[i] == c || continue
                x = coordinates(lat, i)
                for o in rel.offsets
                    inside, y = shift(lat, x, o)
                    (inside && σ[linear_index(lat, y)] == q) || continue
                    push!(mids, (collect(min_image(lat, x, a)) .+ min_image(lat, y, a)) / 2)
                end
            end
            own = findall(==(c), vec(σ))
            sites = [collect(min_image(lat, coordinates(lat, i), a)) for i in own]
            want = mean(mids) .- mean(sites)
            @test collect(pair_point(Float64, st.cell, lat, c, j)) ≈ want atol = 1.0e-12
            @test collect(pair_point(Float32, st.cell, lat, c, j)) ≈ want atol = 1.0e-5
            npt += 1
        end
        @test npt > 40
        # control: the contact point is not the centroid
        @test any(
            j -> any(!iszero, pair_point(Float64, st.cell, lat, 1, j)),
            1:count(!=(0), st.cell.pair_cell[:, 1])
        )
    end
    @testset "a worked example" begin
        σ = Int32[1 1 2 2; 1 1 2 2; 0 0 3 3; 0 0 3 3]
        lat = Lattice((4, 4); boundary = Closed())
        s = contact_pair_state(σ, lat, VonNeumann(1), 3; degree = 2)
        @test s.cell.pair_cell == Int32[2 1 2; 0 3 0]
        @test s.cell.pair_count == Int32[2 2 2; 0 2 0]
        @test pair_contacts(s.cell, 2, 3) == 2 && pair_contacts(s.cell, 1, 3) == 0
        @test pair_slot(s.cell, 2, 3) == 2 && pair_slot(s.cell, 3, 1) == 0
    end
    @testset "refusals" begin
        σ = Int32[1 1 2 2; 1 1 2 2; 0 0 3 3; 0 0 3 3]
        lat = Lattice((4, 4); boundary = Closed())
        @test_throws "degree = 0" contact_pair_state(σ, lat, VonNeumann(1), 3; degree = 0)
        @test_throws "more than `degree = 1`" contact_pair_state(
            σ, lat, VonNeumann(1), 3; degree = 1
        )
        @test_throws "origin" contact_pair_state(σ, lat, Moore(1, true), 3; degree = 2)
        @test_throws "symmetric" contact_pair_state(
            σ, lat, CorePotts.Relation{2, 2}((Int32.((1, 0)), Int32.((0, 1)))), 3;
            degree = 2
        )
        st, lat = cp_state((30, 24), 5, Moore(1); degree = 16)
        prob = cp_problem(st, lat, Moore(1))
        # the columns, the status word, the moments with the sums
        bare = initial_state(
            st.ownership, st.cell.kind; cell = (; st.cell.anchor, st.cell.m1, st.cell.m2)
        )
        @test_throws "contact_pair_state" init(remake(prob; u0 = bare), SequentialCPM())
        nosums = initial_state(
            st.ownership, st.cell.kind;
            cell = (; st.cell.pair_cell, st.cell.pair_count, st.cell.pair_sum),
            model = st.model
        )
        @test_throws "init_moments" init(remake(prob; u0 = nosums), SequentialCPM())
        # a lifecycle and a conversion pass do not rebuild the store yet
        lc = Lifecycle((st, p, ctx, key, mcs, c) -> EVENT_NONE)
        f = CPMFunction(
            gg_delta_H; commit! = cp_commit!, temperature = gg_temperature, lifecycle = lc
        )
        @test_throws "lifecycle" init(remake(prob; f), SequentialCPM())
        pass = CorePotts.ConvertPass(
            (st, p, ctx, key, mcs, i) -> Int32(0), (args...) -> false;
            init! = (args...) -> nothing
        )
        f = CPMFunction(
            gg_delta_H; commit! = cp_commit!, temperature = gg_temperature,
            phases = Phases(; after_mcs = (pass,))
        )
        @test_throws "conversion pass" init(remake(prob; f), CheckerboardCPM())
        # control: the problem itself is accepted
        @test init(prob, SequentialCPM()) isa SciMLBase.DEIntegrator
    end
end

@testitem "contact pairs: exact after every MCS" setup = [CP_contact_pairs] tags = [
    :corepotts, :contact_pairs,
] begin
    @testset "$(nameof(typeof(alg))), sums $sums" for alg in (
                SequentialCPM(), CheckerboardCPM(),
            ), sums in (true, false)
        st, lat = cp_state((30, 24), 5, Moore(1); degree = 16, sums)
        rel = relation(Moore(1), lat)
        sol = solve(cp_problem(st, lat, Moore(1)), alg; saveat = 1)
        @test sol.retcode == ReturnCode.Success
        @test length(sol.u) == 21
        @test sol.u[end].ownership != st.ownership
        @test all(u -> cp_matches(u, lat, rel), sol.u)
        @test all(u -> cp_rows_ok(u.cell), sol.u)
        # the anchors started 3 sites off: they moved, and the sums followed
        sums && @test sol.u[end].cell.anchor != st.cell.anchor
        # control: without the store's commit the store goes stale
        stale = solve(
            cp_problem(st, lat, Moore(1); commit! = cp_commit_stale!), alg; saveat = 1
        )
        @test !cp_matches(stale.u[end], lat, rel)
    end
    @testset "the anchors move inside a sweep on SequentialCPM" begin
        st, lat = cp_state((30, 24), 5, Moore(1); degree = 16, off = 4)
        integ = init(cp_problem(st, lat, Moore(1); tmax = 1), SequentialCPM())
        step!(integ)
        @test integ.state.cell.anchor != st.cell.anchor
        @test cp_matches(integ.state, lat, relation(Moore(1), lat))
    end
end

@testitem "contact pairs: rebuild_trackers! and the 3D and hexagonal lattices" setup = [
    CP_contact_pairs,
] tags = [:corepotts, :contact_pairs] begin
    @testset "rebuild_trackers! after a host edit" begin
        st, lat = cp_state((30, 24), 5, Moore(1); degree = 16)
        prob = cp_problem(st, lat, Moore(1))
        st = deepcopy(st)
        # cell 5 removed and cell 4 grown by hand
        st.ownership[st.ownership .== 5] .= 4
        ctx = (; lattice = lat, contact = prob.contact, prob.relations...)
        @test !cp_matches(st, lat, relation(Moore(1), lat))
        rebuild_trackers!(st, ctx, CPU())
        @test cp_matches(st, lat, relation(Moore(1), lat))
        @test cp_rows_ok(st.cell)
        fresh = contact_pair_state(
            st.ownership, lat, Moore(1), length(st.cell.kind); degree = 16,
            anchor = st.cell.anchor
        )
        @test st.cell.pair_cell == fresh.cell.pair_cell
        @test st.cell.pair_count == fresh.cell.pair_count
        @test st.cell.pair_sum == fresh.cell.pair_sum
    end
    @testset "3D, Moore(1), $(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(),
        )
        st, lat = cp_state((15, 12, 12), 4, Moore(1); degree = 32, off = 2)
        sol = solve(cp_problem(st, lat, Moore(1); tmax = 4, V0 = 50), alg; saveat = 1)
        @test sol.retcode == ReturnCode.Success
        @test sol.u[end].ownership != st.ownership
        @test all(u -> cp_matches(u, lat, relation(Moore(1), lat)), sol.u)
        @test all(u -> cp_rows_ok(u.cell), sol.u)
    end
    @testset "hexagonal, Hex(1), $(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(),
        )
        st, lat = cp_state(
            (30, 24), 5, Hex(1); degree = 16, geometry = Hexagonal()
        )
        sol = solve(
            cp_problem(st, lat, Hex(1); proposal = Hex(1), tmax = 10), alg; saveat = 1
        )
        @test sol.retcode == ReturnCode.Success
        @test sol.u[end].ownership != st.ownership
        @test all(u -> cp_matches(u, lat, relation(Hex(1), lat)), sol.u)
        @test all(u -> cp_rows_ok(u.cell), sol.u)
    end
end

@testitem "contact pairs: the lockless insert and the overflow word" setup = [
    CP_contact_pairs,
] tags = [:corepotts, :contact_pairs] begin
    @testset "one row, one slot" begin
        ids = zeros(Int32, 1, 2)
        status = zeros(UInt32, 1)
        @test CorePotts._pair_slot!(ids, status, 2, 5) == 1
        @test CorePotts._pair_slot!(ids, status, 2, 5) == 1 && status == UInt32[0]
        @test CorePotts._pair_slot!(ids, status, 2, 6) == 0 && status == UInt32[2]
        @test ids == Int32[0 5]
    end
    @testset "contention on the CPU backend: $n items, $m partners" for (n, m) in (
            (4096, 7), (1024, 16),
        )
        ids = zeros(Int32, 16, 1)
        cnt = zeros(Int32, 16, 1)
        status = zeros(UInt32, 1)
        cp_insert_kernel!(CPU(), 64)(ids, cnt, status, m; ndrange = n)
        CorePotts.KernelAbstractions.synchronize(CPU())
        @test status == UInt32[0]
        @test sort(ids[1:m, 1]) == 1:m && all(==(0), ids[(m + 1):end, 1])
        @test all(j -> cnt[j, 1] == count(i -> rem(i, m) + 1 == ids[j, 1], 1:n), 1:m)
    end
    @testset "a full row fails the run: $(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(),
        )
        # cells one site apart touch no cell; the medium costs more than a cell contact,
        # so the gaps fill and a cell soon touches two cells within one MCS
        lat = Lattice((30, 30))
        σ, kinds = blocks((30, 30), 5; gap = 1)
        n = length(kinds)
        m = init_moments(σ, lat, n)
        s = contact_pair_state(σ, lat, Moore(1), n; degree = 1, anchor = m.anchor)
        @test all(==(0), s.cell.pair_cell)
        st = initial_state(σ, kinds; cell = merge(m, s.cell), model = s.model)
        prob = cp_problem(st, lat, Moore(1); tmax = 30)
        sol = @test_logs (:warn, r"degree") match_mode = :any solve(prob, alg)
        @test sol.retcode == ReturnCode.Failure
        @test sol.u[end].model[CorePotts.PAIR_STATUS][1] in 1:n
        # control: a row as long as the relation never fills
        s = contact_pair_state(σ, lat, Moore(1), n; degree = 16, anchor = m.anchor)
        st = initial_state(σ, kinds; cell = merge(m, s.cell), model = s.model)
        @test solve(cp_problem(st, lat, Moore(1); tmax = 30), alg).retcode ==
            ReturnCode.Success
    end
end

@testitem "contact pairs: a warm step allocates nothing" setup = [CP_contact_pairs] tags = [
    :corepotts, :contact_pairs, :alloc,
] begin
    @testset "$(nameof(typeof(alg))), sums $sums" for alg in (
                SequentialCPM(), CheckerboardCPM(),
            ), sums in (true, false)
        st, lat = cp_state((30, 24), 5, Moore(1); degree = 16, sums)
        prob = cp_problem(st, lat, Moore(1); tmax = 100)
        integ = init(prob, alg; save_start = false, save_everystep = false)
        step!(integ)
        step!(integ)
        @test minimum(_ -> (step!(integ); @allocated step!(integ)), 1:3) == 0
    end
end

@testitem "contact pairs: exact on the device" setup = [CP_contact_pairs] tags = [
    :corepotts, :contact_pairs, :gpu, :device, :gpu_only,
] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        dev = PottsDevices.device_array
        @testset "contention: $n items, $m partners" for (n, m) in (
                (1 << 16, 7), (4096, 16),
            )
            ids = dev(zeros(Int32, 16, 1))
            cnt = dev(zeros(Int32, 16, 1))
            status = dev(zeros(UInt32, 1))
            cp_insert_kernel!(backend, 256)(ids, cnt, status, Int32(m); ndrange = n)
            CorePotts.KernelAbstractions.synchronize(backend)
            h, k = Array(ids), Array(cnt)
            @test Array(status) == UInt32[0]
            @test sort(h[1:m, 1]) == 1:m && all(==(0), h[(m + 1):end, 1])
            @test all(j -> k[j, 1] == count(i -> rem(i, m) + 1 == h[j, 1], 1:n), 1:m)
        end
        @testset "CheckerboardCPM, sums $sums" for sums in (true, false)
            st, lat = cp_state((64, 48), 6, Moore(1); degree = 16, sums)
            prob = cp_problem(st, lat, Moore(1); tmax = 20, T = Float32, V0 = 36)
            sol = solve(prob, CheckerboardCPM(); backend, saveat = 5)
            @test sol.retcode == ReturnCode.Success
            us = map(cp_host, sol.u)
            @test us[end].ownership != Array(st.ownership)
            @test all(u -> cp_matches(u, lat, relation(Moore(1), lat)), us)
            @test all(u -> cp_rows_ok(u.cell), us)
        end
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end
