# The site walk (`src/site_walk.jl`): after an allocation scan, the walk gives the sites of
# every proceeding event cell their new owners and updates the trackers by exact deltas.
# Every case checks the new ownership against a serial application of the same rule, and
# every tracker against a recount from the new ownership (the moments against a recount
# about the expected anchors); the float site sums also bit for bit against a serial sum
# in the walk's fixed order. Negative controls: a corrupted delta fails the recount, a
# one-pass walk that reads the live lattice fails next to a neighboring division, and a
# rule that moves a site to a third cell sets the status. Several rounds on one walk check
# that an invalid round leaves nothing behind, an event that waits for a slot, a scan with
# its status set, and a daughter that receives no site. A bound on a round's items walks
# only the longest prefix of the list below it.

@testsetup module CP_site_walk
using Test, CorePotts, Random
using CorePotts: AllocationScan, allocation_scan!, SiteWalk, site_walk!, coordinates,
    linear_index, min_image, relation, shift, _recenter!, _accumulate!, _walk_region,
    _alloc_proceeds, _kind_bit
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "devices.jl"))

const DIVIDE, REMOVE, TRANSITION, CONVERT, STRAY, NO_SITES = Int32.(1:6)

# three contact counts: kinds 1-3 by Moore(1), the medium and kind 2 by VonNeumann(1), and
# the medium and kind 3 by Moore(1) (two counts share a relation, so the walk groups them)
const SPECS = (Moore(1), VonNeumann(1), Moore(1))
const MASKS = (UInt64(0b1110), UInt64(0b0101), UInt64(0b1001))

"""The event data of cell `c` (list position `k`, daughter `d`): the operation, the kinds,
the division plane (an integer normal through the centroid) and the lattice. It reads the
volume, `m1` and anchor of the walk's own trackers: only the fold writes them."""
function event_data(args, c, k, d)
    N = ndims(args.lat)
    return (;
        c = Int32(c), d = Int32(d), op = args.op[c], kc = args.kind[c],
        kn = args.knew[c], n = ntuple(q -> Int64(args.normal[q, c]), Val(N)),
        V = Int64(args.volume[c]), m1 = ntuple(q -> args.m1[q, c], Val(N)),
        a = ntuple(q -> Int(args.anchor[q, c]), Val(N)), lat = args.lat,
    )
end

"""The new owner and kind of site `i` (coordinates `x`) of the event cell: a division
gives the daughter the sites on the positive side of the plane, `Σ (V δ - m1)·n > 0`
(exact in integers); a removal gives every site to the medium, with a nonzero kind that the
walk must ignore (the medium's kind is 0); a transition changes the kind; a conversion gives
every site to the daughter; a stray event moves every site to cell 1 or 2 (it breaks the
daughter rule); a division with no sites keeps every site (its daughter stays empty)."""
function new_owner(e, i, x)
    N = ndims(e.lat)
    if e.op == DIVIDE
        δ = min_image(e.lat, x, e.a)
        s = sum(ntuple(q -> (e.V * δ[q] - e.m1[q]) * e.n[q], Val(N)))
        return s > 0 ? (e.d, e.kn) : (e.c, e.kc)
    elseif e.op == REMOVE
        return (Int32(0), e.kn)
    elseif e.op == TRANSITION
        return (e.c, e.kn)
    elseif e.op == CONVERT
        return (e.d, e.kn)
    elseif e.op == STRAY
        return (ifelse(e.c == Int32(1), Int32(2), Int32(1)), e.kc)
    end
    return (e.c, e.kc)
end

"""A case: the lattice, the ownership and kinds of `ncell` cells in `capacity` slots (the
rest free, kind 7, in no mask), the trackers, the site values and the events."""
function make_case(rng, lat, σ, ncell, capacity; kinds = nothing, ops = nothing)
    N = ndims(lat)
    kind = fill(Int32(7), capacity)
    kind[1:ncell] .= something(kinds, rand(rng, Int32(1):Int32(3), ncell))
    values = rand(rng, Float32, nsites(lat)) .+ 0.5f0
    mom = init_moments(σ, lat, capacity)
    volume = zeros(Int32, capacity)
    foreach(c -> c > 0 && (volume[c] += 1), σ)
    contacts = map(SPECS, MASKS) do s, m
        count = recompute_contact_count(σ, kind, lat, s, m, capacity)
        (; count, relation = relation(s, lat), mask = m)
    end
    sums = ((; sum = recompute_site_sum(σ, values, capacity), values),)
    trk = (; volume, mom.anchor, mom.m1, mom.m2, contacts, sums)
    op = something(ops, random_ops(rng, ncell, capacity))
    normal = zeros(Int32, N, capacity)
    for c in 1:capacity
        while all(iszero, view(normal, :, c))
            normal[:, c] .= rand(rng, Int32(-3):Int32(3), N)
        end
    end
    knew = rand(rng, Int32(1):Int32(3), capacity)
    return (; lat, σ, kind, ncell, trk, values, ev = (; op, normal, knew))
end

"""Each cell divides, is removed, changes kind, converts into a new cell or does nothing."""
function random_ops(rng, ncell, capacity)
    op = zeros(Int32, capacity)
    op[1:ncell] .= rand(
        rng, [DIVIDE, DIVIDE, DIVIDE, REMOVE, TRANSITION, CONVERT, 0, 0, 0],
        ncell
    )
    return op
end

"""Random Voronoi cells: each site belongs to the nearest of `ncell` seeds, or with
probability `medium` to the medium."""
function voronoi(rng, lat, ncell; medium = 0.05)
    N = ndims(lat)
    seeds = [ntuple(d -> rand(rng, 1:lat.dims[d]), N) for _ in 1:ncell]
    σ = zeros(Int32, nsites(lat))
    for i in 1:nsites(lat)
        rand(rng) < medium && continue
        x = coordinates(lat, i)
        σ[i] = argmin(c -> sum(abs2, min_image(lat, x, seeds[c])), 1:ncell)
    end
    return σ
end

"""The exact box of each cell about its anchor (the walk's boxes of a round); a cell
without sites gets an empty box."""
function exact_boxes(lat, σ, anchor, capacity)
    N = ndims(lat)
    lo = fill(typemax(Int32), N, capacity)
    hi = fill(typemin(Int32), N, capacity)
    for i in 1:nsites(lat)
        c = σ[i]
        c == 0 && continue
        δ = min_image(lat, coordinates(lat, i), ntuple(d -> Int(anchor[d, c]), N))
        lo[:, c] .= min.(lo[:, c], δ)
        hi[:, c] .= max.(hi[:, c], δ)
    end
    return (; ref = anchor, lo, hi)
end

"""The trackers on the device (`todev` copies; on the CPU, `copy`)."""
function dev_trackers(todev, t)
    return (;
        volume = todev(t.volume), anchor = todev(t.anchor), m1 = todev(t.m1),
        m2 = todev(t.m2),
        contacts = map(x -> (; count = todev(x.count), x.relation, x.mask), t.contacts),
        sums = map(x -> (; sum = todev(x.sum), values = todev(x.values)), t.sums),
    )
end

"""The free slots of a case: its `free`, or the slots after its cells."""
function free_of(case)
    return haskey(case, :free) ? case.free : [c > case.ncell for c in eachindex(case.kind)]
end

"""The allocation scan of a case's events."""
function scan!(scan, todev, case)
    op = case.ev.op
    daughters = Int32.((op .== DIVIDE) .| (op .== CONVERT) .| (op .== NO_SITES))
    return allocation_scan!(scan, todev(op .!= 0), todev(daughters), todev(free_of(case)))
end

"""The scan and walk of a case on `backend`, ready to run: the state is copied. `items`
bounds the items of a round (the walk's keyword)."""
function setup_round(
        backend, todev, case; lanes = nothing, groups = nothing, items = typemax(Int32)
    )
    (; lat, σ, kind, trk, ev) = case
    scan = AllocationScan(backend, length(kind))
    scan!(scan, todev, case)
    dσ, dkind = todev(σ), todev(kind)
    dtrk = dev_trackers(todev, trk)
    args = (;
        op = todev(ev.op), normal = todev(ev.normal), knew = todev(ev.knew), kind = dkind,
        dtrk.volume, dtrk.m1, dtrk.anchor, lat,
    )
    w = if lanes === nothing
        rule = (event_data, new_owner, args)
        SiteWalk(scan, lat, dσ, dkind, dtrk; rule, groups, items)
    else
        SiteWalk(scan, lat, dσ, dkind, dtrk, lanes; groups, items)
    end
    return (; scan, w, σ = dσ, trk = dtrk, args)
end

"""Another round on the scan and walk of `s`: loads `case` (a case of the same lattice and
capacity: its state and events), runs its scan and walk, and returns the results."""
function rerun!(s, todev, case)
    (; σ, kind, trk, ev) = case
    copyto!(s.σ, σ)
    copyto!(s.args.kind, kind)
    for k in (:volume, :anchor, :m1, :m2)
        copyto!(s.trk[k], trk[k])
    end
    foreach((a, b) -> copyto!(a.count, b.count), s.trk.contacts, trk.contacts)
    foreach((a, b) -> copyto!(a.sum, b.sum), s.trk.sums, trk.sums)
    foreach(copyto!, (s.args.op, s.args.normal, s.args.knew), Tuple(ev))
    scan!(s.scan, todev, case)
    site_walk!(s.w, event_data, new_owner, s.args)
    return results(s)
end

"""`case` with the operations `ops` for its first slots and none for the rest."""
function with_ops(case, ops)
    op = zeros(Int32, length(case.kind))
    op[1:length(ops)] .= ops
    return (; case..., ev = (; case.ev..., op))
end

"""The case after round `r` (valid): the new ownership, kinds and trackers, and free slots
recomputed from the volume (as a producer does)."""
function advance(case, r)
    x = expected(case, r)
    trk = (;
        r.volume, r.anchor, r.m1, r.m2,
        contacts = map((c, n) -> (; c..., count = n), case.trk.contacts, r.counts),
        sums = map((t, v) -> (; t..., sum = v), case.trk.sums, r.sums),
    )
    return (; case..., σ = x.σ, kind = x.kind, trk, free = r.volume .== 0)
end

"""The round's results on the host."""
function results(s)
    t = Array(s.scan.totals)
    return (;
        totals = t, list = Array(s.scan.list)[1:t[4]], first = Array(s.scan.first)[1:t[4]],
        free = Array(s.scan.free), proceed = Array(s.scan.proceed_words),
        wtot = Array(s.w.buffers.wtot), σ = Array(s.σ), volume = Array(s.trk.volume),
        anchor = Array(s.trk.anchor), m1 = Array(s.trk.m1), m2 = Array(s.trk.m2),
        counts = map(x -> Array(x.count), s.trk.contacts),
        sums = map(x -> Array(x.sum), s.trk.sums), groups = s.w.chunks,
    )
end

"""One round of a case on `backend`; `corrupt!(walk)` runs between pass 1 and pass 2."""
function run_round(
        backend, todev, case; lanes = nothing, groups = nothing, corrupt! = nothing,
        items = typemax(Int32)
    )
    s = setup_round(backend, todev, case; lanes, groups, items)
    if corrupt! === nothing
        site_walk!(s.w, event_data, new_owner, s.args)
    else
        CorePotts._walk_regions_launch!(s.w)
        CorePotts._walk_pass1_launch!(s.w, event_data, new_owner, s.args)
        corrupt!(s.w)
        CorePotts._walk_pass2_launch!(s.w, event_data, new_owner, s.args)
        CorePotts._walk_fold_launch!(s.w)
    end
    return results(s)
end

"""The host form of the rule's arguments."""
host_args(case) = (;
    case.ev.op, case.ev.normal, case.ev.knew, case.kind, case.trk.volume, case.trk.m1,
    case.trk.anchor, case.lat,
)

"""Daughter of list entry `k` of the scan's results."""
daughter(r, k) = k > r.totals[7] ? r.free[r.first[k] + 1] : Int32(0)

"""The serial expectation of a round: the new ownership and kinds by the rule applied to
the old ownership, and every tracker recounted from them."""
function expected(case, r)
    (; lat, σ, kind, trk) = case
    N, cap, a = ndims(lat), length(kind), host_args(case)
    evk = zeros(Int, cap)
    foreach(k -> evk[r.list[k]] = k, eachindex(r.list))
    σn, kn = copy(σ), copy(kind)
    for i in 1:nsites(lat)
        c = σ[i]
        (c == 0 || evk[c] == 0) && continue
        k = evk[c]
        n, κ = new_owner(event_data(a, c, k, daughter(r, k)), i, coordinates(lat, i))
        σn[i] = n
        n != 0 && (kn[n] = κ)
    end
    volume = zeros(Int32, cap)
    foreach(c -> c > 0 && (volume[c] += 1), σn)
    counts = map((s, m) -> recompute_contact_count(σn, kn, lat, s, m, cap), SPECS, MASKS)
    sums = (recompute_site_sum(σn, case.values, cap),)
    # moments: each touched cell and daughter about its old (the parent's) anchor, then
    # recentered; every other cell keeps its moments
    anchor, m1, m2 = copy(trk.anchor), copy(trk.m1), copy(trk.m2)
    touched = falses(cap)
    for k in eachindex(r.list)
        c, d = r.list[k], daughter(r, k)
        touched[c] = true
        d > 0 && (touched[d] = true; anchor[:, d] .= trk.anchor[:, c])
    end
    m1[:, touched] .= 0
    m2[:, touched] .= 0
    for i in 1:nsites(lat)
        c = σn[i]
        (c == 0 || !touched[c]) && continue
        ac = ntuple(d -> Int(anchor[d, c]), N)
        _accumulate!(m1, m2, c, min_image(lat, coordinates(lat, i), ac), 1)
    end
    cell = (; anchor, m1, m2)
    foreach(c -> touched[c] && _recenter!(cell, lat, c, Int(volume[c])), 1:cap)
    return (; σ = σn, kind = kn, volume, anchor, m1, m2, counts, sums)
end

"""The sum of `v` by the fold's pairwise tree: at each level `v[a]` takes `v[a + h]` for
every `a - 1` that is a multiple of `2h`, `h = 1, 2, 4, …`."""
function tree_sum(v)
    v, h = copy(v), 1
    while h < length(v)
        foreach(a -> a + h <= length(v) && (v[a] += v[a + h]), 1:(2h):length(v))
        h *= 2
    end
    return isempty(v) ? 0.0f0 : v[1]
end

"""The site sums in the walk's order on the CPU (one lane per workgroup): per event, the
values of its moved sites added in item order within each workgroup's items, then the
workgroups' partials (`r.groups` workgroups) by the fold's tree."""
function ordered_sums(case, r, σn)
    (; lat, σ, values) = case
    N = ndims(lat)
    boxes = exact_boxes(lat, σ, case.trk.anchor, length(case.kind))
    regs = map(c -> _walk_region(boxes, c, lat), r.list)
    off = [0; cumsum([prod(t[2] for t in g) for g in regs])]
    Q = max(cld(off[end], r.groups), 1)
    s = copy(case.trk.sums[1].sum)
    for k in eachindex(r.list)
        c, d, g = r.list[k], daughter(r, k), regs[k]
        w0, w1 = off[k] ÷ Q, (off[k + 1] - 1) ÷ Q
        parts = zeros(Float32, max(w1 - w0 + 1, 0))
        for (j, I) in enumerate(CartesianIndices(ntuple(q -> g[q][2], N)))
            x = ntuple(N) do q
                v = g[q][1] + I[q] - 1
                v > g[q][3] ? v - g[q][3] : v
            end
            i = linear_index(lat, x)
            (σ[i] == c && σn[i] != c) || continue
            w = (off[k] + j - 1) ÷ Q - w0 + 1
            parts[w] += values[i]
        end
        total = 0.0f0 + tree_sum(parts)
        s[c] -= total
        d > 0 && (s[d] = total)
    end
    return s
end

"""Which parts of a round agree with the serial expectation (`ordered`: the float sums
bit for bit in the CPU walk's order)."""
function round_ok(case, r; ordered = false)
    x = expected(case, r)
    sums = all(map((a, b) -> isapprox(a, b; rtol = 1.0f-5), r.sums, x.sums))
    ordered && (sums &= r.sums[1] == ordered_sums(case, r, x.σ))
    return (;
        valid = r.wtot[2] == 0, σ = r.σ == x.σ, volume = r.volume == x.volume,
        moments = (r.anchor, r.m1, r.m2) == (x.anchor, x.m1, x.m2),
        contacts = r.counts == x.counts, sums,
    )
end

const ALL_OK = (;
    valid = true, σ = true, volume = true, moments = true, contacts = true,
    sums = true,
)

"""A one-pass walk that reads the live lattice: every event's sites take their new owners
right after its deltas (event by event, in list order), with a half-edge rule.
Returns whether contact count `tr` then equals a recount."""
function one_pass_live(case, r, tr)
    (; lat, trk) = case
    σ, kind, count = copy(case.σ), copy(case.kind), copy(trk.contacts[tr].count)
    rel, mask, a = relation(SPECS[tr], lat), MASKS[tr], host_args(case)
    evk = zeros(Int, length(kind))
    foreach(k -> evk[r.list[k]] = k, eachindex(r.list))
    bit(k) = Int(_kind_bit(mask, k))
    for k in eachindex(r.list)
        c, d = r.list[k], daughter(r, k)
        e = event_data(a, c, k, d)
        sites = filter(i -> σ[i] == c, 1:nsites(lat))
        new = Dict(i => new_owner(e, i, coordinates(lat, i)) for i in sites)
        dc = dt = 0
        for i in sites
            x = coordinates(lat, i)
            n, kn = new[i]
            for o in rel.offsets
                inside, y = shift(lat, x, o)
                inside || continue
                s = linear_index(lat, y)
                q = σ[s]
                qn, kqo, kqn, touched = if q == c
                    (new[s][1], e.kc, new[s][2], true)
                elseif q == 0
                    (0, 0, 0, false)
                elseif _alloc_proceeds(r.proceed, q)
                    k2 = evk[q]
                    nq = new_owner(event_data(a, q, k2, daughter(r, k2)), s, y)
                    (nq[1], kind[q], nq[2], true)
                else
                    (q, kind[q], kind[q], false)
                end
                old, nb = q != c ? bit(kqo) : 0, n != qn ? bit(kqn) : 0
                dc -= old
                n == c && (dc += nb)
                (n != c && n != 0) && (dt += nb)
                if !touched && q != 0
                    count[q] += (q != n ? bit(kn) : 0) - bit(e.kc)
                end
            end
        end
        for i in sites
            σ[i] = new[i][1]
            new[i][1] != 0 && (kind[new[i][1]] = new[i][2])
        end
        count[c] += dc
        d > 0 && (count[d] = dt)
    end
    return count == recompute_contact_count(σ, kind, lat, SPECS[tr], mask, length(kind))
end

"""Two touching cells (kind 1) above a strip of kind 3 on a closed 16 × 10 lattice: cell 1
fills x ≤ 8, cell 2 x ≥ 9, cell 3 the rows y ≥ 9. With `both`, both divide into daughters
of kind 2 that touch (cell 1 gives its right half, cell 2 its left half); else only cell
1 divides. `ops` replaces the operations of the first cells; `capacity` slots."""
function adjacent_case(;
        both = true, ops = (DIVIDE, both ? DIVIDE : Int32(0)), capacity = 8
    )
    lat = Lattice((16, 10); boundary = Closed())
    σ = Int32[y >= 9 ? 3 : (x <= 8 ? 1 : 2) for x in 1:16, y in 1:10][:]
    op = zeros(Int32, capacity)
    op[1:length(ops)] .= ops
    case = make_case(
        Xoshiro(1), lat, σ, 3, capacity; kinds = Int32[1, 1, 3], ops = op
    )
    case.ev.normal[:, 1] .= (1, 0)
    case.ev.normal[:, 2] .= (-1, 0)
    case.ev.knew .= 2
    return case
end

"""Random cases: Voronoi cells on closed, periodic and mixed lattices in 2D and 3D."""
function random_cases(rng)
    cases = []
    for (dims, b, ncell) in (
            ((24, 20), Closed(), 12), ((24, 20), Periodic(), 12), ((40, 8), Periodic(), 6),
            ((12, 10, 8), Periodic(), 10),
            ((12, 10, 8), (Closed(), Periodic(), Closed()), 9),
        )
        lat = Lattice(dims; boundary = b)
        σ = voronoi(rng, lat, ncell)
        push!(cases, make_case(rng, lat, σ, ncell, 3ncell))
    end
    return cases
end

"""Special shapes: one giant cell on a periodic lattice (its box the whole lattice), a
diagonal band (its box 8 times its volume), cells without sites (an empty box) and
removals next to divisions."""
function shape_cases(rng)
    cases = []
    # one giant cell around a small one, both dividing
    lat = Lattice((48, 40))
    σ = Int32[(x in 10:17 && y in 5:12) ? 2 : 1 for x in 1:48, y in 1:40][:]
    push!(cases, make_case(rng, lat, σ, 2, 6; ops = Int32[1, 1, 0, 0, 0, 0]))
    # a diagonal band between two cells, dividing along the band
    lat = Lattice((64, 64); boundary = Closed())
    σ = Int32[abs(x - y) <= 3 ? 1 : (x > y ? 2 : 3) for x in 1:64, y in 1:64][:]
    c = make_case(rng, lat, σ, 3, 8; ops = Int32[1, 2, 0, 0, 0, 0, 0, 0])
    c.ev.normal[:, 1] .= (1, 1)
    push!(cases, c)
    # cells 4 and 5 hold no sites (empty boxes)
    lat = Lattice((20, 12); boundary = Closed())
    σ = voronoi(rng, lat, 3)
    push!(cases, make_case(rng, lat, σ, 5, 10; ops = Int32[1, 2, 1, 3, 4, 0, 0, 0, 0, 0]))
    # removals next to divisions, and the touching daughters
    push!(cases, adjacent_case(; ops = (REMOVE, DIVIDE)), adjacent_case())
    return cases
end

"""Every case on `backend`, with each workgroup width in `lanes` and each count of
workgroups in `groups` (`nothing`: probed)."""
function walk_suite(
        backend, todev; lanes = (nothing,), groups = (nothing,), ordered = false
    )
    rng = Xoshiro(2024)
    for case in [random_cases(rng); shape_cases(rng)], L in lanes, G in groups
        r = run_round(backend, todev, case; lanes = L, groups = G)
        @test round_ok(case, r; ordered = ordered && L === nothing) == ALL_OK
    end
    return nothing
end

"""Negative controls: a corrupted delta fails the recount, a stray rule sets the status
and writes nothing, and a one-pass walk on the live lattice fails the touching daughters
(but not one division alone, so the failure is the live read)."""
function walk_controls(backend, todev)
    case = adjacent_case()
    function bump!(w)
        v = Array(w.buffers.pint)
        v[2] += Int32(1)
        return copyto!(w.buffers.pint, todev(v))
    end
    r = run_round(backend, todev, case; corrupt! = bump!)
    @test !round_ok(case, r).contacts
    r = run_round(backend, todev, case)
    @test round_ok(case, r) == ALL_OK
    @test !one_pass_live(case, r, 2)
    single = adjacent_case(; both = false)
    r = run_round(backend, todev, single)
    @test round_ok(single, r) == ALL_OK
    @test one_pass_live(single, r, 2)
    stray = adjacent_case(; ops = (STRAY, Int32(0)))
    r = run_round(backend, todev, stray)
    @test r.wtot[2] == 1
    @test r.σ == stray.σ && r.volume == stray.trk.volume && r.m1 == stray.trk.m1
    return nothing
end

"""
Five rounds on one walk over 4 slots (cells 1-3 and one free slot), each from a state
loaded into the same buffers:
1. a stray rule: the status is set and nothing is written; its partial slots must not
   reach the next round;
2. from the rebuilt state, cells 1 and 2 divide and cell 3 changes kind: one free slot for
   two daughters, so cell 2 waits next to the dividing cell 1;
3. cell 1 divides with no sites: the daughter's volume and trackers end at 0, even over
   stale values in its slot;
4. from round 3's state, an event on the free slot: the scan's status is set and the walk
   writes nothing;
5. from round 3's state, the empty daughter's slot is free again: cell 1 divides into it
   and cell 2 is removed next to it.
"""
function walk_rounds(backend, todev)
    base = adjacent_case(; capacity = 4, ops = ())
    stray = with_ops(base, (STRAY,))
    s = setup_round(backend, todev, stray)
    site_walk!(s.w, event_data, new_owner, s.args)
    r = results(s)
    @test r.wtot[2] == 1
    @test r.σ == stray.σ && r.volume == stray.trk.volume && r.m1 == stray.trk.m1
    # 2: the waiter keeps its sites; the recount covers its contacts with the daughter
    c2 = with_ops(base, (DIVIDE, DIVIDE, TRANSITION))
    r = rerun!(s, todev, c2)
    @test round_ok(c2, r) == ALL_OK
    @test (r.totals[1], r.totals[4]) == (3, 2) && sort(r.list) == [1, 3]
    @test !_alloc_proceeds(r.proceed, 2)
    # 3: stale values in the free slot 4
    c3 = with_ops(base, (NO_SITES,))
    c3.trk.m1[:, 4] .= 5
    c3.trk.m2[:, 4] .= 7
    foreach(x -> x.count[4] = 3, c3.trk.contacts)
    c3.trk.sums[1].sum[4] = 2.0f0
    r = rerun!(s, todev, c3)
    @test round_ok(c3, r) == ALL_OK
    @test daughter(r, 1) == 4
    @test r.volume[4] == 0 && iszero(r.m1[:, 4]) && iszero(r.m2[:, 4])
    @test all(c -> c[4] == 0, r.counts) && r.sums[1][4] == 0
    after = advance(c3, r)
    @test after.free == [false, false, false, true]
    # 4: an event on a free slot sets the scan's status
    c4 = with_ops(after, (DIVIDE, 0, 0, TRANSITION))
    r = rerun!(s, todev, c4)
    @test r.totals[6] == 1 && r.wtot[2] == 1
    t = c4.trk
    @test (r.σ, r.volume, r.m1, r.m2) == (c4.σ, t.volume, t.m1, t.m2)
    @test r.counts == map(x -> x.count, t.contacts) && r.sums == map(x -> x.sum, t.sums)
    # 5: the removal's rule gives the medium kind 2, which the walk ignores
    c5 = with_ops(after, (DIVIDE, REMOVE))
    r = rerun!(s, todev, c5)
    @test round_ok(c5, r) == ALL_OK
    @test r.list == [2, 1] && daughter(r, 2) == 4
    return nothing
end

"""The results `r` of a round cut to the events walked (`wtot[3]`)."""
walked(r) = (; r..., list = r.list[1:r.wtot[3]], first = r.first[1:r.wtot[3]])

"""
The bound on a round's items. A round of each random case runs with bounds that cut its
list before an event, at an event, and before the first event. The events walked must
be the longest prefix of the list whose regions (from the exact boxes) add up to fewer
items than the bound, and the walked prefix must equal the serial expectation; the cut
events are third cells and keep their sites, kinds and trackers. The default bound walks
every event.
"""
function walk_bound(backend, todev; lanes = nothing)
    for case in random_cases(Xoshiro(31))
        r = run_round(backend, todev, case; lanes)
        m = length(r.list)
        boxes = exact_boxes(case.lat, case.σ, case.trk.anchor, length(case.kind))
        sizes = [prod(t[2] for t in _walk_region(boxes, c, case.lat)) for c in r.list]
        off = cumsum(sizes)
        @test m >= 4 && r.wtot[3] == m && r.wtot[1] == off[end]
        j = m ÷ 2
        for B in (off[j], off[j] + 1, off[1])
            r = run_round(backend, todev, case; lanes, items = B)
            n = count(<(B), off)
            @test r.wtot[3] == n && r.wtot[1] == (n == 0 ? 0 : off[n])
            @test round_ok(case, walked(r)) == ALL_OK
        end
    end
    return nothing
end

include("shared/export_all.jl")
end

@testitem "site walk: serial references on the CPU" setup = [CP_site_walk] tags = [
    :corepotts, :site_walk,
] begin
    walk_suite(
        CorePotts.CPU(), copy; lanes = (nothing, 4, 32), groups = (nothing, 1, 3, 7, 64),
        ordered = true,
    )
    walk_controls(CorePotts.CPU(), copy)
    walk_rounds(CorePotts.CPU(), copy)
    walk_bound(CorePotts.CPU(), copy)
    walk_bound(CorePotts.CPU(), copy; lanes = 4)
    # the default grid is the thread count
    @test setup_round(CorePotts.CPU(), copy, adjacent_case()).w.chunks == Threads.nthreads()
end

@testitem "site walk: no allocation of ours on the launch paths" setup = [
    CP_site_walk,
] tags = [:corepotts, :site_walk] begin
    using AllocCheck: check_allocs
    # As in the allocation scan's check: an allocation counts as ours when the innermost
    # frame of its backtrace outside Base is in CorePotts' source.
    s = setup_round(CorePotts.CPU(), copy, adjacent_case())
    src = joinpath("CorePotts", "src")
    function ours(alloc)
        for sf in alloc.backtrace
            file = string(sf.file)
            (sf.file === :unknown || startswith(file, "./")) && continue
            return occursin(src, file)
        end
        return false
    end
    rule = typeof.((event_data, new_owner, s.args))
    for (fn, types) in (
            (site_walk!, (typeof(s.w), rule...)),
            (CorePotts._walk_regions_launch!, (typeof(s.w),)),
            (CorePotts._walk_pass1_launch!, (typeof(s.w), rule...)),
            (CorePotts._walk_pass2_launch!, (typeof(s.w), rule...)),
            (CorePotts._walk_fold_launch!, (typeof(s.w),)),
        )
        @test isempty(filter(ours, check_allocs(fn, types)))
    end
    # negative control: the constructor allocates the buffers, and the rule sees it
    types = typeof.((s.scan, s.w.params.lat, s.σ, s.args.kind, s.trk, 1))
    control = check_allocs(SiteWalk, types)
    @test !isempty(filter(ours, control))
end

@testitem "site walk: serial references on the device" setup = [CP_site_walk] tags = [
    :corepotts, :site_walk, :gpu, :device, :gpu_only,
] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        todev = PottsDevices.device_array
        walk_suite(backend, todev; lanes = (nothing, 1, 64), groups = (nothing, 1, 7))
        walk_controls(backend, todev)
        walk_rounds(backend, todev)
        walk_bound(backend, todev)
        walk_bound(backend, todev; lanes = 64)
        # the ownership and the integer trackers repeat exactly
        for case in shape_cases(Xoshiro(5))
            a, b = run_round(backend, todev, case), run_round(backend, todev, case)
            @test (a.σ, a.volume, a.anchor, a.m1, a.m2, a.counts) ==
                (b.σ, b.volume, b.anchor, b.m1, b.m2, b.counts)
        end
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end
