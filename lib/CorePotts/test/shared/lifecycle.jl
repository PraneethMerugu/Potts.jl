# Definitions of lifecycle_tests.jl that other test files use.
using CorePotts: with_capacity, init_moments, EVENT_DIVIDE, EVENT_NONE, EVENT_TRANSITION,
    recompute_pieces, EVENT_REMOVE
frozen_dynamics(st, p, prop, ctx) = false
function lc_state(σ, kinds, lat; capacity = length(kinds), cell = (;))
    return with_capacity(
        initial_state(σ, kinds; cell = merge(init_moments(σ, lat, length(kinds)), cell)),
        capacity
    )
end

function run_lifecycle(
        σ, kinds, lat, lifecycle; capacity = length(kinds) + 4, tspan = (0, 1),
        cell = (;), constraint = frozen_dynamics, p = gg_params(), alg = SequentialCPM(),
        phases = Phases(), backend = CPU()
    )
    st = lc_state(σ, kinds, lat; capacity, cell)
    f = CPMFunction(
        gg_delta_H; commit! = gg_commit!, temperature = gg_temperature, constraint,
        lifecycle, phases
    )
    return solve(PottsProblem(f, st, lat, tspan, p), alg; backend)
end

divide_at(t) = (st, p, ctx, key, mcs, c) -> mcs == t ? EVENT_DIVIDE : EVENT_NONE

"""`f()` with the site index type of a lattice of 2³¹ − 1 sites or more (`Int64`) on any
lattice: set before `f` builds its problem, reset after."""
function wide_sites(f)
    CorePotts._FORCE_WIDE_SITES[] = true
    try
        return f()
    finally
        CorePotts._FORCE_WIDE_SITES[] = false
    end
end
"""Whether the site walk `w` holds the `Int64` site index type: its offsets and boxes in
`Int64`, its integer partials in paired 32-bit words."""
function wide_walk(w)
    b = w.buffers
    return eltype(b.off) === Int64 && eltype(b.boxes.lo) === Int64 &&
        b.pint isa CorePotts._PairedArray
end

# D-081: a frozen mask that derives from the state (as PottsDynamics' `[frozen]` kinds) is
# recomputed after every MCS with a lifecycle event, by `refresh_frozen!` and by `reinit!`.
# `FrozenKind(k)`: the standard rule (built on the device), the sites of cells of kind `k`
# are frozen. `nothing`: a static mask. `fk_mask` is the oracle: the rule written out on a
# host state.
struct FrozenKind
    k::Int32
end
CorePotts.frozen_kinds(s::FrozenKind) = (s.k,)
function fk_mask(u, k)
    (kinds = Array(u.cell.kind); map(c -> c != 0 && kinds[c] == k, Array(u.ownership)))
end

# 30×30 periodic, cell 1 (kind 1) and cell 2 (kind 2), both 6×6 and growing toward V0 = 40
function fk_problem(
        trigger = nothing; kind = nothing, sys = FrozenKind(2), T = Float64,
        tspan = (0, 30), seed = 1
    )
    lat = Lattice((30, 30))
    σ = zeros(Int32, 30, 30)
    σ[5:10, 5:10] .= 1
    σ[18:23, 18:23] .= 2
    st = lc_state(σ, Int32[1, 2], lat)
    lc = if trigger === nothing
        nothing
    else
        Lifecycle(
            trigger; normal = AlongMinorAxis{T}(), (
                if kind === nothing
                    (;)
                else
                    (; kind)
                end
            )...
        )
    end
    f = CPMFunction(
        gg_delta_H; commit! = gg_commit!, temperature = gg_temperature, lifecycle = lc, sys
    )
    return PottsProblem(f, st, lat, tspan, gg_params(T); seed, frozen = fk_mask(st, 2))
end
fk_sites(u, c) = Array(u.ownership) .== c
# saved states i-1 → i in which cell c's site set changed
fk_moved(sol, c, is) = count(i -> fk_sites(sol.u[i], c) != fk_sites(sol.u[i - 1], c), is)
fk_flip(S) = (st, p, ctx, key, mcs, c) -> mcs == S ? EVENT_TRANSITION : EVENT_NONE
fk_swap(st, p, ctx, key, mcs, c) = Int32(3 - st.cell.kind[c])
# a disk domain with no frozen kind (a static mask) and a division at MCS 2
function fk_domain_problem(; T = Float64)
    lat = Lattice(
        (30, 30); boundary = Closed(), domain = x -> (x[1] - 15.5)^2 +
            (x[2] - 15.5)^2 <= 13^2
    )
    σ = zeros(Int32, 30, 30)
    σ[10:19, 12:19] .= 1
    st = lc_state(σ, Int32[1], lat; capacity = 3)
    lc = Lifecycle(
        (st, p, ctx, key, mcs, c) -> mcs == 2 && c == 1 ? EVENT_DIVIDE : EVENT_NONE;
        normal = AlongMinorAxis{T}()
    )
    f = CPMFunction(
        gg_delta_H; commit! = gg_commit!, temperature = gg_temperature, lifecycle = lc
    )
    return PottsProblem(f, st, lat, (0, 8), gg_params(T))
end

# Cell-scope `pieces` columns under the lifecycle (the pipeline labels them on the
# device). Frozen dynamics, so only
# the lifecycle changes σ: a U-shaped cell 1 and two blocks divide at MCS 1, 2 and 3, and
# cell 2 is removed at MCS 5. The columns start as a recount.
function pieces_lifecycle_problem(; T = Float64)
    lat = Lattice((30, 30))
    σ = zeros(Int32, 30, 30)
    σ[4:13, 4:5] .= 1
    σ[4:13, 12:13] .= 1
    σ[12:13, 4:13] .= 1
    σ[18:25, 4:9] .= 2
    σ[18:23, 18:27] .= 3
    cap = 8
    P, L = recompute_pieces(σ, lat, Val(false), cap)
    st = lc_state(σ, Int32[1, 1, 1], lat; capacity = cap)
    st = CPMState(
        st.ownership, merge(st.cell, (; pieces = P, largest_piece = L)), st.site,
        st.model, st.history
    )
    trigger(st, p, ctx, key, mcs, c) = if mcs == c && c <= 3
        EVENT_DIVIDE
    elseif mcs == 5 && c == 2
        EVENT_REMOVE
    else
        EVENT_NONE
    end
    lc = Lifecycle(trigger; normal = AlongMajorAxis{T}())
    f = CPMFunction(
        gg_delta_H; commit! = gg_commit!, temperature = gg_temperature,
        constraint = frozen_dynamics, lifecycle = lc
    )
    return PottsProblem(f, st, lat, (0, 7), gg_params(T))
end
# Frozen dynamics, so only the lifecycle changes σ and the events are the same on every
# backend: cells 1, 2 and 3 divide at MCS 1, 2 and 3, cell 2 is removed at MCS 5 and cell 3
# becomes kind 2 at MCS 6
function events_stats_problem(; T = Float64)
    lat = Lattice((30, 30))
    σ = zeros(Int32, 30, 30)
    σ[4:13, 4:9] .= 1
    σ[18:25, 4:9] .= 2
    σ[18:23, 18:27] .= 3
    st = lc_state(σ, Int32[1, 1, 1], lat; capacity = 8)
    trigger(st, p, ctx, key, mcs, c) = if mcs == c && c <= 3
        EVENT_DIVIDE
    elseif mcs == 5 && c == 2
        EVENT_REMOVE
    elseif mcs == 6 && c == 3
        EVENT_TRANSITION
    else
        EVENT_NONE
    end
    lc = Lifecycle(
        trigger; normal = AlongMajorAxis{T}(), kind = (st, p, ctx, key, mcs, c) -> Int32(2)
    )
    f = CPMFunction(
        gg_delta_H; commit! = gg_commit!, temperature = gg_temperature,
        constraint = frozen_dynamics, lifecycle = lc
    )
    return PottsProblem(f, st, lat, (0, 7), gg_params(T))
end
# every saved state's pieces columns equal a recount from its σ
function pieces_match_recount(sol, lat)
    return all(sol.u) do u
        P, L = recompute_pieces(Array(u.ownership), lat, Val(false), length(u.cell.kind))
        Array(u.cell.pieces) == P && Array(u.cell.largest_piece) == L
    end
end

"""The pieces columns of `which` (`:face`, `:full`) for the cells `1:m` of `σ`, as a
recount: `pieces` and `largest_piece` for `:face`, `pieces_full` and `largest_piece_full`
for `:full`."""
function pieces_columns(σ, lat, m, which)
    face = if :face in which
        P, L = recompute_pieces(σ, lat, Val(false), m)
        (; pieces = P, largest_piece = L)
    else
        (;)
    end
    full = if :full in which
        P, L = recompute_pieces(σ, lat, Val(true), m)
        (; pieces_full = P, largest_piece_full = L)
    else
        (;)
    end
    return merge(face, full)
end

"""The pieces columns of `cell` (those present) equal a recount from `σ`."""
function pieces_recount_ok(cell, σ, lat)
    cap = length(cell.kind)
    if haskey(cell, :pieces)
        P, L = recompute_pieces(σ, lat, Val(false), cap)
        (cell.pieces == P && cell.largest_piece == L) || return false
    end
    if haskey(cell, :pieces_full)
        P, L = recompute_pieces(σ, lat, Val(true), cap)
        (cell.pieces_full == P && cell.largest_piece_full == L) || return false
    end
    return true
end

"""Run the lifecycle of `prob` alone for `rounds` MCS through a pipeline with an event log
of `log_rows` rows (by default twice the capacity) and a walk bound of `items` (`nothing`:
none), and check the log against the state (D-350, D-373). The daughters of a round are
the slots whose serial is at least the counter before the round; each must be one record
of that MCS, with a parent serial that was live before the round. Returns `(; complete,
parents, contract, gaps, deferred, drains, lost, records, events)`: whether the records
are exactly the daughters, whether every parent was live, whether every round took at
most as many daughters as it had events (the contract `taken ≤ E`, `_lc_count`), the
serials taken but not born (`Σ taken - born`: daughters allocated to events that were not
walked, holes in the log; a negative round sets it to -1), the deferred events
(`_ACC_DEFERRED`), the drains during the run (`_lc_log_bound!`), the lost records
(`stats.lifecycle.log_lost`), the records and the events."""
function log_rounds(
        prob, rounds; log_rows = nothing, items = nothing, backend = CPU(),
        alg = SequentialCPM()
    )
    integ = init(prob, alg; save_start = false, save_everystep = false, backend)
    lc, ctx, p, key, st = integ.f.lifecycle, integ.ctx, integ.p, integ.key, integ.state
    D = CorePotts.LifecyclePipeline(backend, st, lc, p, ctx, key, nothing; log_rows, items)
    I = CorePotts
    want = Set{Tuple{Int64, Int64}}()
    live = Dict{Int64, Set{Int64}}()
    contract, gaps, drains, events = true, 0, 0, 0
    for mcs in 1:rounds
        b0, v0 = Array(st.cell.birth), Array(st.cell.volume)
        next0 = Array(st.model[I.NEXT_BIRTH])[1]
        live[mcs] = Set(b0[v0 .> 0])
        lb0 = D.logbound
        I._run_pipeline!(D, lc, st, p, ctx, key, mcs, backend, nothing)
        mcs % lc.every == 0 || continue
        tot = Array(D.scan.totals)
        E, taken = Int(tot[I._ALLOC_EVENTS]), Int(tot[I._ALLOC_TAKEN])
        contract &= taken <= E
        events += E
        E > 0 && D.logbound != lb0 + E && (drains += 1)
        b1 = Array(st.cell.birth)
        born = filter(>=(next0), b1)
        # a serial is never reused: the round's daughters are among its `taken` serials
        gaps = (gaps < 0 || length(born) > taken) ? -1 : gaps + taken - length(born)
        union!(want, ((mcs, b) for b in born))
    end
    I._drain_log!(D, nothing)
    recs = copy(D.records)
    got = [(r.mcs, r.daughter) for r in recs]
    complete = length(got) == length(want) && Set(got) == want
    parents = all(r -> r.kind == I._LOG_DIVISION && r.parent in live[r.mcs], recs)
    acc = Array(D.dv.acc)
    lost, deferred = Int(acc[I._ACC_LOG_LOST]), Int(acc[I._ACC_DEFERRED])
    return (;
        complete, parents, contract, gaps, deferred, drains, lost, records = recs, events,
    )
end
