# The per-pair contact store (`src/contact_pairs.jl`, parallel-mechanisms §5.9, issue
# #111): ordinary tests (D-048) against an independent brute-force store from σ, after
# every MCS on both algorithms, with the anchors moving, after a host rebuild, on 3D and
# hexagonal lattices and on the device; the lockless insert under contention; the
# overflow status word; and zero bytes per warm step.

@testsetup module CP_contact_pairs
using Test, CorePotts, StaticArrays, Statistics, Random
using CorePotts: pair_slot, pair_contacts, pair_point, contact_pair_state, EVENT_NONE,
    rebuild_trackers!, init_moments, ContactPairs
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
        # the medium has no row: old or new of a copy may be 0
        n = st.cell.pair_cell[1, 1]
        @test pair_slot(st.cell, 0, n) == 0 && pair_contacts(st.cell, 0, n) == 0
        @test pair_slot(st.cell, 0, 0) == 0 && pair_contacts(st.cell, 0, 0) == 0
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
        # no contact point: the zero offset, never a non-finite value
        zero2 = (0.0, 0.0)
        @test pair_point(Float64, st.cell, lat, 1, 0) === zero2       # a missing slot
        @test pair_point(Float64, st.cell, lat, 0, 1) === zero2       # the medium
        @test pair_slot(st.cell, 1, 3) == 0                            # cell 3 is removed
        @test pair_point(Float64, st.cell, lat, 1, pair_slot(st.cell, 1, 3)) === zero2
        # a count dropped to 0 in a sweep (by another work item, after the caller's check)
        cnt = copy(st.cell.pair_count)
        cnt[1, 1] = 0
        @test pair_point(Float32, merge(st.cell, (; pair_count = cnt)), lat, 1, 1) ===
            (0.0f0, 0.0f0)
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
        err = @test_throws ArgumentError contact_pair_state(
            σ, lat, VonNeumann(1), 3; degree = 0
        )
        @test occursin("degree", err.value.msg)
        err = @test_throws ArgumentError contact_pair_state(
            σ, lat, VonNeumann(1), 3; degree = 1
        )
        @test occursin("degree", err.value.msg)
        err = @test_throws ArgumentError contact_pair_state(
            σ, lat, Moore(1, true), 3; degree = 2
        )
        @test occursin("origin", err.value.msg)
        err = @test_throws ArgumentError contact_pair_state(
            σ, lat, CorePotts.Relation{2, 2}((Int32.((1, 0)), Int32.((0, 1)))), 3;
            degree = 2
        )
        @test occursin("symmetric", err.value.msg)
        st, lat = cp_state((30, 24), 5, Moore(1); degree = 16)
        prob = cp_problem(st, lat, Moore(1))
        # the columns, the status word, the moments with the sums
        bare = initial_state(
            st.ownership, st.cell.kind; cell = (; st.cell.anchor, st.cell.m1, st.cell.m2)
        )
        err = @test_throws ArgumentError init(remake(prob; u0 = bare), SequentialCPM())
        @test occursin("contact_pair_state", err.value.msg)
        nosums = initial_state(
            st.ownership, st.cell.kind;
            cell = (; st.cell.pair_cell, st.cell.pair_count, st.cell.pair_sum),
            model = st.model
        )
        err = @test_throws ArgumentError init(remake(prob; u0 = nosums), SequentialCPM())
        @test occursin("init_moments", err.value.msg)
        # columns of the wrong size or type
        short = initial_state(
            st.ownership, st.cell.kind;
            cell = merge(st.cell, (; pair_sum = st.cell.pair_sum[1:(end - 1), :])),
            model = st.model
        )
        err = @test_throws ArgumentError init(remake(prob; u0 = short), CheckerboardCPM())
        @test occursin("pair_sum", err.value.msg)
        wide = initial_state(
            st.ownership, st.cell.kind;
            cell = merge(st.cell, (; pair_cell = Int64.(st.cell.pair_cell))),
            model = st.model
        )
        err = @test_throws ArgumentError init(remake(prob; u0 = wide), SequentialCPM())
        @test occursin("Int32", err.value.msg)
        for col in (:pair_count, :pair_sum)
            u = initial_state(
                st.ownership, st.cell.kind;
                cell = merge(st.cell, NamedTuple{(col,)}((Int64.(st.cell[col]),))),
                model = st.model
            )
            err = @test_throws ArgumentError init(remake(prob; u0 = u), SequentialCPM())
            @test occursin("Int32", err.value.msg)
        end
        short = initial_state(
            st.ownership, st.cell.kind;
            cell = merge(st.cell, (; pair_count = st.cell.pair_count[1:(end - 1), :])),
            model = st.model
        )
        err = @test_throws ArgumentError init(remake(prob; u0 = short), SequentialCPM())
        @test occursin("pair_count", err.value.msg)
        # the columns without the status word
        noword = initial_state(st.ownership, st.cell.kind; cell = st.cell)
        err = @test_throws ArgumentError init(remake(prob; u0 = noword), SequentialCPM())
        @test occursin("status word", err.value.msg)
        # the columns without a store
        nostore = PottsProblem(
            CPMFunction(gg_delta_H; commit! = cp_commit!, temperature = gg_temperature),
            st, lat, (0, 1), prob.p; contact = Moore(1)
        )
        err = @test_throws ArgumentError init(nostore, SequentialCPM())
        @test occursin("ContactPairs", err.value.msg)
        # a lifecycle and a conversion pass do not rebuild the store yet
        lc = Lifecycle((st, p, ctx, key, mcs, c) -> EVENT_NONE)
        f = CPMFunction(
            gg_delta_H; commit! = cp_commit!, temperature = gg_temperature, lifecycle = lc
        )
        err = @test_throws ArgumentError init(remake(prob; f), SequentialCPM())
        @test occursin("Lifecycle", err.value.msg)
        pass = CorePotts.ConvertPass(
            (st, p, ctx, key, mcs, i) -> Int32(0), (args...) -> false;
            init! = (args...) -> nothing
        )
        f = CPMFunction(
            gg_delta_H; commit! = cp_commit!, temperature = gg_temperature,
            phases = Phases(; after_mcs = (pass,))
        )
        err = @test_throws ArgumentError init(remake(prob; f), CheckerboardCPM())
        @test occursin("ConvertPass", err.value.msg)
        # a store typed for a lattice without a periodic axis on one with a periodic axis
        # (the problem resolves its store again, so only a store built by hand gets here)
        @test any(lat.periodic)
        r = prob.relations.contact_pairs.relation
        closed = ContactPairs{typeof(r), true}(r)
        err = @test_throws ArgumentError CorePotts._check_contact_pairs(prob, closed)
        @test occursin("periodic", err.value.msg)
        @test CorePotts._check_contact_pairs(prob, prob.relations.contact_pairs) === nothing
        # the type parameter is a Bool
        err = @test_throws ArgumentError ContactPairs{typeof(r), 1}(r)
        @test occursin("Bool", err.value.msg)
        # control: the problem itself is accepted
        @test init(prob, SequentialCPM()) isa SciMLBase.DEIntegrator
    end
    @testset "init refuses a stale store (#200), sums $sums" for sums in (true, false)
        st, lat = cp_state((30, 24), 5, Moore(1); degree = 16, sums)
        prob = cp_problem(st, lat, Moore(1))
        ctx = (; lattice = lat, contact = prob.contact, prob.relations...)
        with_u0(u) = remake(prob; u0 = u)
        function refused(u, alg, what)
            err = @test_throws ArgumentError init(with_u0(u), alg)
            @test occursin("rebuild_trackers!", err.value.msg)
            @test occursin(what, err.value.msg)
            return nothing
        end
        # σ edited after the store was built, as before a `remake`: cell 5 given to cell 4
        u = deepcopy(st)
        u.ownership[u.ownership .== 5] .= 4
        @test !cp_matches(u, lat, relation(Moore(1), lat))
        for alg in (SequentialCPM(), CheckerboardCPM())
            refused(u, alg, "row of cell")
        end
        # control: the same state after `rebuild_trackers!` is accepted
        rebuild_trackers!(u, ctx, CPU())
        @test init(with_u0(u), CheckerboardCPM()) isa SciMLBase.DEIntegrator
        # one count off (the mirror kept)
        u = deepcopy(st)
        u.cell.pair_count[1, 2] += Int32(1)
        refused(u, SequentialCPM(), "row of cell 2 ")
        # a slot moved behind an empty one: the filled slots must come first
        u = deepcopy(st)
        k = count(!=(0), u.cell.pair_cell[:, 1])
        u.cell.pair_cell[k + 1, 1], u.cell.pair_cell[k, 1] = u.cell.pair_cell[k, 1], 0
        u.cell.pair_count[k + 1, 1], u.cell.pair_count[k, 1] = u.cell.pair_count[k, 1], 0
        refused(u, SequentialCPM(), "row of cell 1 ")
        # a free slot that is not empty (its id 0): the filled slots alone match
        u = deepcopy(st)
        u.cell.pair_count[k + 1, 1] = 1
        refused(u, SequentialCPM(), "row of cell 1 ")
        # a full row recorded in the status word
        u = deepcopy(st)
        u.model[CorePotts.PAIR_STATUS][1] = 6
        refused(u, SequentialCPM(), "status word")
        if sums
            # one contact-point sum off: the counts alone match
            u = deepcopy(st)
            u.cell.pair_sum[1, 2] += Int32(2)
            refused(u, CheckerboardCPM(), "row of cell 2 ")
            # a sum in a free slot
            u = deepcopy(st)
            u.cell.pair_sum[k * ndims(lat) + 1, 1] = 2
            refused(u, SequentialCPM(), "row of cell 1 ")
            # anchors rebuilt and the sums left about the old ones
            u = deepcopy(st)
            m = init_moments(u.ownership, lat, length(u.cell.kind))
            copyto!(u.cell.anchor, m.anchor)
            copyto!(u.cell.m1, m.m1)
            copyto!(u.cell.m2, m.m2)
            @test u.cell.anchor != st.cell.anchor
            refused(u, SequentialCPM(), "row of cell")
        end
        # control: a row's slots in another order (as a run keeps them) are accepted
        u = deepcopy(st)
        N = ndims(lat)
        rows = [2, 1, 3:count(!=(0), u.cell.pair_cell[:, 1])...]
        u.cell.pair_cell[rows, 1] = u.cell.pair_cell[1:length(rows), 1]
        u.cell.pair_count[rows, 1] = u.cell.pair_count[1:length(rows), 1]
        if sums
            sr = reduce(vcat, [((j - 1) * N + 1):(j * N) for j in rows])
            u.cell.pair_sum[sr, 1] = u.cell.pair_sum[1:length(sr), 1]
        end
        @test !issorted(u.cell.pair_cell[1:length(rows), 1])
        @test init(with_u0(u), SequentialCPM()) isa SciMLBase.DEIntegrator
        # control: the end state of a run, rows in insert order, is accepted
        for alg in (SequentialCPM(), CheckerboardCPM())
            u = solve(prob, alg; save_everystep = false).u[end]
            @test u.ownership != st.ownership
            @test init(with_u0(u), alg) isa SciMLBase.DEIntegrator
        end
    end
    @testset "reinit! refuses a stale store: $(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(),
        )
        st, lat = cp_state((30, 24), 5, Moore(1); degree = 16)
        prob = cp_problem(st, lat, Moore(1); tmax = 4)
        integ = init(prob, alg)
        step!(integ)
        before = copy(integ.state.ownership)
        u = deepcopy(prob.u0)
        u.ownership[u.ownership .== 5] .= 4
        err = @test_throws ArgumentError reinit!(integ, u)
        @test occursin("rebuild_trackers!", err.value.msg)
        # refused before the state changed
        @test integ.state.ownership == before
        # control: the end state of a run is accepted, and the run goes on exact
        v = solve(prob, alg; save_everystep = false).u[end]
        reinit!(integ, v)
        @test integ.state.ownership == v.ownership
        step!(integ)
        @test integ.retcode == ReturnCode.Default
        @test cp_matches(integ.state, lat, relation(Moore(1), lat))
    end
    @testset "init refuses a σ over the store's degree" begin
        lat = Lattice((4, 4); boundary = Closed())
        σ = Int32[1 1 2 2; 1 1 2 2; 4 4 3 3; 4 4 3 3]
        s = contact_pair_state(σ, lat, VonNeumann(1), 4; degree = 2)
        st = initial_state(σ, Int32[1, 2, 1, 2]; cell = s.cell, model = s.model)
        prob = cp_problem(st, lat, VonNeumann(1); proposal = VonNeumann(1))
        @test init(prob, SequentialCPM()) isa SciMLBase.DEIntegrator
        st.ownership[2, 2] = 3                   # cell 3 now touches cells 1, 2 and 4
        err = @test_throws ArgumentError init(remake(prob; u0 = st), SequentialCPM())
        @test occursin("degree", err.value.msg)
    end
    @testset "the relation name contact_pairs takes only a store" begin
        st, lat = cp_state((30, 24), 5, Moore(1); degree = 16)
        plain = initial_state(st.ownership, st.cell.kind)
        err = @test_throws ArgumentError PottsProblem(
            GG, plain, lat, (0, 1), gg_params(); relations = (; contact_pairs = Moore(1))
        )
        @test occursin("contact_pairs", err.value.msg)
        # a hand-built context with another relation under the name holds no store
        ctx = (; lattice = lat, contact = relation(Moore(1), lat), contact_pairs = Moore(1))
        @test CorePotts._contact_pairs(ctx) === nothing
        @test rebuild_trackers!(deepcopy(plain), ctx, CPU()) isa CPMState
        # control: a store under the name is accepted
        @test PottsProblem(
            GG, st, lat, (0, 1), gg_params();
            relations = (; contact_pairs = ContactPairs(Moore(1)))
        ) isa PottsProblem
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
    @testset "a store wider than the contact widens the checkerboard spacing" begin
        st, lat = cp_state((30, 24), 5, Moore(2); degree = 24)
        rel = relation(Moore(2), lat)
        # the model declares no relation read, so only the store's term covers Moore(2)
        prob = cp_problem(st, lat, VonNeumann(1); pairs = Moore(2), sys = CPDeclared())
        integ = init(prob, CheckerboardCPM())
        r, w = CorePotts.reach(prob.f.footprint, integ.ctx.proposal)
        @test CorePotts.radius(integ.ctx.contact) == 1
        @test integ.cache.reach == 2 + w
        # control: the contact and the footprint alone would allow a narrower spacing
        @test max(r, 1) + w < integ.cache.reach
        sol = solve(prob, CheckerboardCPM(); saveat = 1)
        @test sol.retcode == ReturnCode.Success
        @test sol.u[end].ownership != st.ownership
        @test all(u -> cp_matches(u, lat, rel), sol.u)
        @test all(u -> cp_rows_ok(u.cell), sol.u)
    end
    @testset "a ΔH that reads the store: $(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(),
        )
        st, lat = cp_state((30, 24), 5, Moore(1); degree = 16)
        prob = cp_problem(st, lat, Moore(1); delta_H = cp_reads_delta_H)
        sol = solve(prob, alg; saveat = 1)
        @test sol.retcode == ReturnCode.Success
        @test sol.u[end].ownership != st.ownership
        @test all(u -> cp_matches(u, lat, relation(Moore(1), lat)), sol.u)
        # effect control: the reads change the run. The plain Graner–Glazier run from the
        # same seed ends elsewhere, and it is reproducible, so the reads make the difference
        plain = cp_problem(st, lat, Moore(1))
        σ_plain = solve(plain, alg; save_everystep = false).u[end].ownership
        @test solve(plain, alg; save_everystep = false).u[end].ownership == σ_plain
        @test sol.u[end].ownership != σ_plain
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
        st.model[CorePotts.PAIR_STATUS][1] = 7
        rebuild_trackers!(st, ctx, CPU())
        @test st.model[CorePotts.PAIR_STATUS] == UInt32[0]
        @test cp_matches(st, lat, relation(Moore(1), lat))
        @test cp_rows_ok(st.cell)
        fresh = contact_pair_state(
            st.ownership, lat, Moore(1), length(st.cell.kind); degree = 16,
            anchor = st.cell.anchor
        )
        @test st.cell.pair_cell == fresh.cell.pair_cell
        @test st.cell.pair_count == fresh.cell.pair_count
        @test st.cell.pair_sum == fresh.cell.pair_sum
        # a hand-built context with the store's relation unresolved
        st2 = deepcopy(st)
        st2.ownership[st2.ownership .== 6] .= 7
        ctx2 = (;
            lattice = lat, contact = relation(Moore(1), lat),
            contact_pairs = ContactPairs(Moore(1)),
        )
        rebuild_trackers!(st2, ctx2, CPU())
        @test cp_matches(st2, lat, relation(Moore(1), lat))
        @test cp_rows_ok(st2.cell)
        # a host edit that gives a cell more partners than the row holds
        lat4 = Lattice((4, 4); boundary = Closed())
        σ = Int32[1 1 2 2; 1 1 2 2; 4 4 3 3; 4 4 3 3]
        s = contact_pair_state(σ, lat4, VonNeumann(1), 4; degree = 2)
        st4 = initial_state(σ, Int32[1, 2, 1, 2]; cell = s.cell, model = s.model)
        st4.ownership[2, 2] = 3                  # cell 3 now touches cells 1, 2 and 4
        ctx4 = (;
            lattice = lat4, contact = relation(VonNeumann(1), lat4),
            contact_pairs = relation(ContactPairs(VonNeumann(1)), lat4),
        )
        err = @test_throws ArgumentError rebuild_trackers!(st4, ctx4, CPU())
        @test occursin("rebuild_trackers!", err.value.msg)
    end
    @testset "3D, Moore(1), $(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(),
        )
        st, lat = cp_state((15, 12, 12), 4, Moore(1); degree = 32, off = 2)
        prob = cp_problem(st, lat, Moore(1); tmax = 4, V0 = 50)
        sol = solve(prob, alg; saveat = 1)
        @test sol.retcode == ReturnCode.Success
        @test sol.u[end].ownership != st.ownership
        @test all(u -> cp_matches(u, lat, relation(Moore(1), lat)), sol.u)
        @test all(u -> cp_rows_ok(u.cell), sol.u)
        # the end state passes `init`'s store check (free slots and sums zeroed)
        @test init(remake(prob; u0 = sol.u[end]), alg) isa SciMLBase.DEIntegrator
    end
    @testset "hexagonal, Hex(1), $(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(),
        )
        st, lat = cp_state(
            (30, 24), 5, Hex(1); degree = 16, geometry = Hexagonal()
        )
        prob = cp_problem(st, lat, Hex(1); proposal = Hex(1), tmax = 10)
        sol = solve(prob, alg; saveat = 1)
        @test sol.retcode == ReturnCode.Success
        @test sol.u[end].ownership != st.ownership
        @test all(u -> cp_matches(u, lat, relation(Hex(1), lat)), sol.u)
        @test all(u -> cp_rows_ok(u.cell), sol.u)
        # the end state passes `init`'s store check (free slots and sums zeroed)
        @test init(remake(prob; u0 = sol.u[end]), alg) isa SciMLBase.DEIntegrator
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
        # one thread runs the work items one after another: no contention to test
        if Threads.nthreads() == 1
            @test_skip "contention needs more than one thread"
        else
            ids = zeros(Int32, 16, 1)
            cnt = zeros(Int32, 16, 1)
            status = zeros(UInt32, 1)
            cp_insert_kernel!(CPU(), 64)(ids, cnt, status, m; ndrange = n)
            CorePotts.KernelAbstractions.synchronize(CPU())
            @test status == UInt32[0]
            @test sort(ids[1:m, 1]) == 1:m && all(==(0), ids[(m + 1):end, 1])
            @test all(j -> cnt[j, 1] == count(i -> rem(i, m) + 1 == ids[j, 1], 1:n), 1:m)
        end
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
    @testset "a full row fails only a run without a code" begin
        st, lat = cp_state((30, 24), 5, Moore(1); degree = 16)
        prob = cp_problem(st, lat, Moore(1); tmax = 2)
        # an earlier failure keeps its code, without the warning
        integ = init(prob, SequentialCPM())
        integ.state.model[CorePotts.PAIR_STATUS][1] = 4
        integ.retcode = ReturnCode.Unstable
        @test_logs CorePotts._check_pair_status!(integ)
        @test integ.retcode == ReturnCode.Unstable
        # control: from `Default`, the full row fails the run
        integ = init(prob, SequentialCPM())
        integ.state.model[CorePotts.PAIR_STATUS][1] = 4
        @test_logs (:warn, r"degree") CorePotts._check_pair_status!(integ)
        @test integ.retcode == ReturnCode.Failure
    end
end

# The notice of a device run at the default `region` (#242): its whole condition on the CPU,
# with a backend that is only a type; the runs on the device are in the root's
# gpu_interfaces_tests.jl.
@testitem "contact pairs: the notice of a device run at the default region" setup = [
    CP_contact_pairs,
] tags = [:corepotts, :contact_pairs] begin
    using CorePotts: _live_pairs_notice, Exec
    struct FakeDevice <: CorePotts.KernelAbstractions.Backend end
    dev, cpu = FakeDevice(), CorePotts.KernelAbstractions.CPU()
    pairs, none = (; contact_pairs = ContactPairs(Moore(1))), (;)
    msg = r"per-pair contact store.*7 sites apart.*ΔH .* approximate.*`region = 1`.*#242"
    @test @test_logs (:warn, msg) _live_pairs_notice(dev, nothing, pairs, 1, 8)
    # the region that keeps the default is the one the default chose
    @test @test_logs (:warn, r"6 sites apart.*pass `region = 2`") _live_pairs_notice(
        dev, nothing, pairs, 2, 4
    )
    # one warning for the trajectories of an ensemble (one logger)
    @test_logs (:warn, msg) foreach(
        _ -> _live_pairs_notice(dev, nothing, pairs, 1, 8), 1:64
    )
    # no warning: an explicit region, a model without the store, the CPU
    @test !(@test_logs _live_pairs_notice(dev, 1, pairs, 1, 8))
    @test !(@test_logs _live_pairs_notice(dev, 3, pairs, 3, 8))
    @test !(@test_logs _live_pairs_notice(dev, nothing, none, 1, 8))
    @test !(@test_logs _live_pairs_notice(cpu, nothing, pairs, 1, 8))
    # `verbose = false` of `init` is `Exec.VERBOSE[]` in its setup
    @test_logs Base.ScopedValues.with(
        () -> _live_pairs_notice(dev, nothing, pairs, 1, 8), Exec.VERBOSE => false
    )
    # a CPU run at the default region
    st, lat = cp_state((30, 24), 5, Moore(1); degree = 16)
    @test_logs init(cp_problem(st, lat, Moore(1)), CheckerboardCPM())
end

@testitem "contact pairs: a warm step allocates nothing" setup = [CP_contact_pairs] tags = [
    :corepotts, :contact_pairs, :alloc,
] begin
    include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "call_allocs.jl"))
    @testset "$(nameof(typeof(alg))), sums $sums, $dH" for alg in (
                SequentialCPM(), CheckerboardCPM(),
            ), sums in (true, false), dH in (gg_delta_H, cp_reads_delta_H)
        st, lat = cp_state((30, 24), 5, Moore(1); degree = 16, sums)
        prob = cp_problem(st, lat, Moore(1); tmax = 100, delta_H = dH)
        integ = init(prob, alg; save_start = false, save_everystep = false)
        step!(integ)
        step!(integ)
        @test minimum(_ -> (step!(integ); call_allocated(step!, integ)), 1:3) == 0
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
        @testset "CheckerboardCPM, a ΔH that reads the store" begin
            st, lat = cp_state((64, 48), 6, Moore(1); degree = 16)
            prob = cp_problem(
                st, lat, Moore(1); tmax = 20, T = Float32, V0 = 36,
                delta_H = cp_reads_delta_H
            )
            sol = solve(prob, CheckerboardCPM(); backend, saveat = 5)
            @test sol.retcode == ReturnCode.Success
            us = map(cp_host, sol.u)
            @test all(u -> cp_matches(u, lat, relation(Moore(1), lat)), us)
        end
        @testset "init checks a store on the device (#200)" begin
            st, lat = cp_state((64, 48), 6, Moore(1); degree = 16)
            prob = cp_problem(st, lat, Moore(1); tmax = 2, T = Float32, V0 = 36)
            dev_u(u) = remake(prob; u0 = CorePotts._to_backend(backend, u))
            # control: a fresh state on the device is accepted, and it runs
            p = dev_u(st)
            @test !(p.u0.ownership isa Array)
            @test solve(p, CheckerboardCPM(); backend).retcode == ReturnCode.Success
            # σ edited after the store was built
            u = deepcopy(st)
            u.ownership[u.ownership .== 5] .= 4
            err = @test_throws ArgumentError init(dev_u(u), CheckerboardCPM(); backend)
            @test occursin("rebuild_trackers!", err.value.msg)
            # a full row recorded in the status word
            u = deepcopy(st)
            u.model[CorePotts.PAIR_STATUS][1] = 6
            err = @test_throws ArgumentError init(dev_u(u), CheckerboardCPM(); backend)
            @test occursin("status word", err.value.msg)
            # control: the live device state of a run is accepted
            integ = init(dev_u(st), CheckerboardCPM(); backend)
            step!(integ)
            @test !(integ.u.ownership isa Array)
            @test init(remake(prob; u0 = integ.u), CheckerboardCPM(); backend) isa
                SciMLBase.DEIntegrator
            # `reinit!` of a device run: a stale state refused before the state changes,
            # the end state of a run accepted
            u = deepcopy(st)
            u.ownership[u.ownership .== 5] .= 4
            before = Array(integ.state.ownership)
            err = @test_throws ArgumentError reinit!(integ, u)
            @test occursin("rebuild_trackers!", err.value.msg)
            @test Array(integ.state.ownership) == before
            v = solve(prob, CheckerboardCPM(); backend).u[end]
            reinit!(integ, v)
            @test Array(integ.state.ownership) == Array(v.ownership)
        end
        @testset "CheckerboardCPM, 3D" begin
            st, lat = cp_state((24, 24, 16), 4, Moore(1); degree = 32, off = 2)
            prob = cp_problem(st, lat, Moore(1); tmax = 5, T = Float32, V0 = 50)
            sol = solve(prob, CheckerboardCPM(); backend, saveat = 1)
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
