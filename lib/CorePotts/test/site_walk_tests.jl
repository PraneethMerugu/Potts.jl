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
#
# Weighted and float contact counts, Euler characteristics and site minima: the same
# cases with these trackers added, against their recounts (`_recompute_surface`,
# `recompute_contact_count`, `recompute_euler`, a serial minimum), also on short periodic
# axes and the hexagonal lattice. Negative controls: a wrong element rule and a skipped
# first-site rule each fail the Euler recount. Relations that alias on a short periodic
# axis, integer columns of weighted relations and mistyped minima or Euler columns are
# refused. A frozen rule as a site hook (pass 2) against a serial pass.
#
# Record targets (target and join hooks): random cases where several events join or give
# sites to one live target (many into one), against the same serial expectation; the
# target's float sum bit for bit in list order, and a crafted case where list order gives
# 1, reverse order 0 and a recount 1.5; the join hook in list order. Add targets that are
# walked event cells themselves (chains and cycles, a target that divides), with every
# tracker against the recount. Controls: a corrupted target partial fails the recount, and
# each broken target rule sets the status.
#
# Pieces (connected-component labeling): the walked cells' and their daughters' columns,
# of face and full adjacency, against `recompute_pieces` of the new ownership, on the same
# cases and on cells in many pieces (square and hexagonal, short periodic axes), with
# every workgroup width and count; a set target is labeled, an add target is refused.

@testsetup module CP_site_walk
using Test, CorePotts, Random
using CorePotts: init_moments, recompute_contact_count, recompute_site_sum,
    recompute_site_min!, recompute_euler, recompute_pieces
using CorePotts: AllocationScan, allocation_scan!, SiteWalk, site_walk!, WalkHooks,
    coordinates, linear_index, min_image, relation, shift, _recenter!, _accumulate!,
    _walk_region, _alloc_proceeds, _kind_bit
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "devices.jl"))
include("shared/frame_boxes.jl")

const DIVIDE, REMOVE, TRANSITION, CONVERT, STRAY, NO_SITES = Int32.(1:6)
const JOIN, PART, WRONG_KIND = Int32.(7:9)
# the target of a division that declines its daughter
const DECLINE = Int32(-2)

# three contact counts: kinds 1-3 by Moore(1), the medium and kind 2 by VonNeumann(1), and
# the medium and kind 3 by Moore(1) (two counts share a relation, so the walk groups them)
const SPECS = (Moore(1), VonNeumann(1), Moore(1))
const MASKS = (UInt64(0b1110), UInt64(0b0101), UInt64(0b1001))

"""The event data of cell `c` (list position `k`, daughter `d`): the operation, the kinds,
the division plane (an integer normal through the centroid), the target `t` with the kind
of the sites that move to it (the target's kind when added to, else the new kind), the
lattice and the ownership before the round. It reads the volume, `m1` and anchor of the
walk's own trackers: only the fold and the join write them."""
function event_data(args, c, k, d)
    N = ndims(args.lat)
    t = args.target[c]
    kt = 1 <= t <= length(args.kind) ? args.kind[t] : Int32(0)
    # a division that declines its daughter keeps its sites
    op = t == DECLINE ? Int32(0) : args.op[c]
    return (;
        c = Int32(c), d = Int32(d), op, kc = args.kind[c],
        kn = args.knew[c], n = ntuple(q -> Int64(args.normal[q, c]), Val(N)),
        V = Int64(args.volume[c]), m1 = ntuple(q -> args.m1[q, c], Val(N)),
        a = ntuple(q -> Int(args.anchor[q, c]), Val(N)), lat = args.lat,
        t, kt = args.add[c] != 0 ? kt : args.knew[c], σ0 = args.σ0,
    )
end

"""The record target of cell `c`: its `target`, added to when `add`, or by default the
daughter (set) or the medium. `DECLINE` declines the daughter (the medium, set); any other
negative `target` asks to add to the medium, which breaks the target rules."""
function target_of(args, c, k, d)
    t = args.target[c]
    t == DECLINE && return (Int32(0), false)
    t < 0 && return (Int32(0), true)
    return t == 0 ? (d, false) : (t, args.add[c] != 0)
end

"""The join hook: an order-sensitive log of the cells that add to each target, and the
target's volume as each of them sees it."""
function join_log(args, c, k, t)
    args.jlog[t] = args.jlog[t] * 1000003 + c
    args.jvol[c] = args.volume[t]
    return nothing
end

"""The new owner and kind of site `i` (coordinates `x`) of the event cell: a division
gives the daughter the sites on the positive side of the plane, `Σ (V δ - m1)·n > 0`
(exact in integers); a removal gives every site to the medium, with a nonzero kind that the
walk must ignore (the medium's kind is 0); a transition changes the kind; a conversion gives
every site to the daughter; a stray event moves every site to cell 1 or 2 (it breaks the
daughter rule); a division with no sites keeps every site (its daughter stays empty). A
join gives every site to the target, a part its odd sites; a wrong-kind join gives them
a kind other than the target's. A site that the round moved into the cell (an add target
that is itself an event cell; pass 2 reads the ownership as it writes it) stays."""
function new_owner(e, i, x)
    e.σ0[i] == e.c || return (e.c, e.kc)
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
    elseif e.op == JOIN
        return (e.t, e.kt)
    elseif e.op == PART
        return isodd(i) ? (e.t, e.kt) : (e.c, e.kc)
    elseif e.op == WRONG_KIND
        return (e.t, e.kt % Int32(3) + Int32(1))
    end
    return (e.c, e.kc)
end

"""A case: the lattice, the ownership and kinds of `ncell` cells in `capacity` slots (the
rest free, kind 7, in no mask), the trackers (without `counts`, no contact counts), the
site values and the events (no targets)."""
function make_case(
        rng, lat, σ, ncell, capacity; kinds = nothing, ops = nothing, counts = true
    )
    N = ndims(lat)
    kind = fill(Int32(7), capacity)
    kind[1:ncell] .= something(kinds, rand(rng, Int32(1):Int32(3), ncell))
    values = rand(rng, Float32, nsites(lat)) .+ 0.5f0
    mom = init_moments(σ, lat, capacity)
    volume = zeros(Int32, capacity)
    foreach(c -> c > 0 && (volume[c] += 1), σ)
    function contact((s, m))
        count = recompute_contact_count(σ, kind, lat, s, m, capacity)
        return (; count, relation = relation(s, lat), mask = m)
    end
    contacts = counts ? map(contact, map(tuple, SPECS, MASKS)) : ()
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
    target, add = zeros(Int32, capacity), zeros(Int32, capacity)
    return (; lat, σ, kind, ncell, trk, values, ev = (; op, normal, knew, target, add))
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

# The extra trackers: a weighted surface (every other owner) and the medium and kind 2 by
# VonNeumann(1), both in Float32 columns (weight units), the two Euler columns, and
# Float32 and Int32 site minima
const WSPEC = Weighted(Moore(1), o -> 1 / sqrt(sum(abs2, o)))

"""`case` with the extra trackers (the float counts only when it has counts). The site
minima have random stale flags; a stale cell holds a value below its true minimum, which
only a recount from its sites fixes."""
function with_extra(case; rng = Xoshiro(11))
    (; lat, σ, kind, trk) = case
    cap = length(kind)
    function float_count((sp, m))
        x = (; count = Float32[], relation = relation(sp, lat), mask = m)
        return (; x..., count = recount(x, σ, kind, lat, cap))
    end
    contacts = isempty(trk.contacts) ? () : (
            trk.contacts...,
            map(float_count, ((WSPEC, nothing), (VonNeumann(1), MASKS[2])))...,
        )
    n = nsites(lat)
    mins = map((randn(rng, Float32, n), rand(rng, Int32(-1000):Int32(1000), n))) do v
        m = zeros(eltype(v), cap)
        recompute_site_min!(m, falses(cap), σ, v; all = true)
        stale = rand(rng, Bool, cap)
        m[stale] .= m[stale] .- one(eltype(v))
        (; min = m, stale, values = v)
    end
    euler = recompute_euler(σ, lat, Val(:face), cap)
    euler_full = recompute_euler(σ, lat, Val(:full), cap)
    return (; case..., trk = (; trk..., contacts, euler, euler_full, mins))
end

"""A recount of contact count `x` from the ownership `σ` and the kinds: a surface
(`mask = nothing`; the float weights summed in `Float64`, independent of the walk's weight
units) or a masked count."""
function recount(x, σ, kind, lat, cap)
    T, rel = eltype(x.count), x.relation
    if x.mask === nothing
        return T.(CorePotts._recompute_surface(Float64, σ, lat, rel, cap))
    end
    return CorePotts._recompute_contact_count(
        T, σ, kind, lat, x.relation, UInt64(x.mask), cap
    )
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

"""The exact two-frame box of each cell (the walk's boxes of a round); a cell without
sites gets an empty box."""
exact_boxes(lat, σ, capacity) = frame_boxes(σ, lat, 1:capacity)

"""The trackers on the device (`todev` copies; on the CPU, `Array`: a kernel argument must
be a bits type on PoCL, so a `BitVector` reaches the kernels as a `Vector{Bool}`)."""
function dev_trackers(todev, t)
    eu = (; (k => todev(t[k]) for k in (:euler, :euler_full) if haskey(t, k))...)
    dmin(x) = (; min = todev(x.min), stale = todev(x.stale), values = todev(x.values))
    mins = haskey(t, :mins) ? (; mins = map(dmin, t.mins)) : (;)
    dpieces(x) = (; count = todev(x.count), largest = todev(x.largest), x.adj)
    pieces = haskey(t, :pieces) ? (; pieces = map(dpieces, t.pieces)) : (;)
    return (;
        volume = todev(t.volume), anchor = todev(t.anchor), m1 = todev(t.m1),
        m2 = todev(t.m2),
        contacts = map(x -> (; count = todev(x.count), x.relation, x.mask), t.contacts),
        sums = map(x -> (; sum = todev(x.sum), values = todev(x.values)), t.sums),
        eu..., mins..., pieces...,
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
bounds the items of a round (the walk's keyword); with `targets`, the walk has the target
and join hooks; a `site` hook writes the `frozen` site flags of the arguments. With `live`
the rule reads the ownership as pass 2 writes it, not as it was before the round (a
negative control)."""
function setup_round(
        backend, todev, case; lanes = nothing, groups = nothing, items = typemax(Int32),
        targets = false, site = nothing, live = false
    )
    (; lat, σ, kind, trk, ev) = case
    cap = length(kind)
    scan = AllocationScan(backend, cap)
    scan!(scan, todev, case)
    dσ, dkind = todev(σ), todev(kind)
    dtrk = dev_trackers(todev, trk)
    args = (;
        op = todev(ev.op), normal = todev(ev.normal), knew = todev(ev.knew), kind = dkind,
        target = todev(ev.target), add = todev(ev.add), dtrk.volume, dtrk.m1, dtrk.anchor,
        lat, jlog = todev(zeros(Int64, cap)), jvol = todev(zeros(Int32, cap)),
        σ0 = live ? dσ : todev(copy(σ)),
    )
    site === nothing || (args = (; args..., frozen = todev(fill(false, nsites(lat)))))
    sh = something(site, CorePotts._walk_no_site)
    hooks = targets ? WalkHooks(; target = target_of, join = join_log, site = sh) :
        WalkHooks(; site = sh)
    w = if lanes === nothing
        rule = (event_data, new_owner, args)
        SiteWalk(scan, lat, dσ, dkind, dtrk; rule, hooks, groups, items)
    else
        SiteWalk(scan, lat, dσ, dkind, dtrk, lanes; hooks, groups, items)
    end
    return (; scan, w, σ = dσ, trk = dtrk, args, hooks)
end

"""Another round on the scan and walk of `s`: loads `case` (a case of the same lattice and
capacity: its state and events), runs its scan and walk, and returns the results."""
function rerun!(s, todev, case)
    (; σ, kind, trk, ev) = case
    copyto!(s.σ, σ)
    copyto!(s.args.σ0, σ)
    copyto!(s.args.kind, kind)
    for k in (:volume, :anchor, :m1, :m2)
        copyto!(s.trk[k], trk[k])
    end
    foreach((a, b) -> copyto!(a.count, b.count), s.trk.contacts, trk.contacts)
    foreach((a, b) -> copyto!(a.sum, b.sum), s.trk.sums, trk.sums)
    foreach(k -> haskey(trk, k) && copyto!(s.trk[k], trk[k]), (:euler, :euler_full))
    foreach(get(s.trk, :mins, ()), get(trk, :mins, ())) do a, b
        copyto!(a.min, b.min)
        copyto!(a.stale, b.stale)
    end
    a = s.args
    foreach(copyto!, (a.op, a.normal, a.knew, a.target, a.add), Tuple(ev))
    fill!(a.jlog, 0)
    fill!(a.jvol, 0)
    scan!(s.scan, todev, case)
    site_walk!(s.w, event_data, new_owner, s.args, s.hooks)
    return results(s)
end

"""`case` with the operations `ops` for its first slots and none for the rest, and no
targets."""
function with_ops(case, ops)
    op = zeros(Int32, length(case.kind))
    op[1:length(ops)] .= ops
    target, add = zero(op), zero(op)
    return (; case..., ev = (; case.ev..., op, target, add))
end

"""The case after round `r` (valid): the new ownership, kinds and trackers, and free slots
recomputed from the volume (as a producer does)."""
function advance(case, r)
    x = expected(case, r)
    trk = (;
        case.trk..., r.volume, r.anchor, r.m1, r.m2,
        contacts = map((c, n) -> (; c..., count = n), case.trk.contacts, r.counts),
        sums = map((t, v) -> (; t..., sum = v), case.trk.sums, r.sums),
    )
    if haskey(trk, :euler)
        mins = map((t, m) -> (; t..., min = m[1], stale = m[2]), trk.mins, r.mins)
        trk = (; trk..., r.euler, r.euler_full, mins)
    end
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
        sums = map(x -> Array(x.sum), s.trk.sums), groups = s.w.chunks, lanes = s.w.lanes,
        jlog = Array(s.args.jlog), jvol = Array(s.args.jvol),
        euler = haskey(s.trk, :euler) ? Array(s.trk.euler) : nothing,
        euler_full = haskey(s.trk, :euler_full) ? Array(s.trk.euler_full) : nothing,
        mins = map(x -> (Array(x.min), Array(x.stale)), get(s.trk, :mins, ())),
        frozen = haskey(s.args, :frozen) ? Array(s.args.frozen) : nothing,
        pieces = map(x -> (Array(x.count), Array(x.largest)), get(s.trk, :pieces, ())),
    )
end

"""One round of a case on `backend`; `corrupt!(walk)` runs between pass 1 and pass 2."""
function run_round(
        backend, todev, case; lanes = nothing, groups = nothing, corrupt! = nothing,
        items = typemax(Int32), targets = false, site = nothing, live = false
    )
    s = setup_round(backend, todev, case; lanes, groups, items, targets, site, live)
    (; w, args, hooks) = s
    if corrupt! === nothing
        site_walk!(w, event_data, new_owner, args, hooks)
    else
        CorePotts._walk_regions_launch!(w, hooks, args)
        CorePotts._walk_pass1_launch!(w, event_data, new_owner, args)
        corrupt!(w)
        CorePotts._walk_pass2_launch!(w, event_data, new_owner, args, hooks)
        CorePotts._walk_fold_launch!(w, hooks, args)
        CorePotts._walk_join_launch!(w, hooks, args)
    end
    return results(s)
end

"""The host form of the rule's arguments."""
host_args(case) = (;
    case.ev.op, case.ev.normal, case.ev.knew, case.kind, case.ev.target, case.ev.add,
    case.trk.volume, case.trk.m1, case.trk.anchor, case.lat, σ0 = case.σ,
)

"""Daughter of list entry `k` of the scan's results."""
daughter(r, k) = k > r.totals[7] ? r.free[r.first[k] + 1] : Int32(0)

"""The serial expectation of a round: the new ownership and kinds by the rule applied to
the old ownership, and every tracker recounted from them. A set target (a daughter) takes
its event cell's anchor; an add target keeps its own."""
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
    counts = map(x -> recount(x, σn, kn, lat, cap), trk.contacts)
    sums = (recompute_site_sum(σn, case.values, cap),)
    euler = haskey(trk, :euler) ? recompute_euler(σn, lat, Val(:face), cap) : nothing
    euler_full = haskey(trk, :euler) ? recompute_euler(σn, lat, Val(:full), cap) : nothing
    mins = map(x -> expected_min(case, r, σn, x), get(trk, :mins, ()))
    # moments: each touched cell and target about its old (a set target: the event
    # cell's) anchor, then recentered; every other cell keeps its moments
    anchor, m1, m2 = copy(trk.anchor), copy(trk.m1), copy(trk.m2)
    touched = falses(cap)
    for k in eachindex(r.list)
        c = r.list[k]
        t, add = target_of(a, c, k, daughter(r, k))
        touched[c] = true
        t > 0 && (touched[t] = true; add || (anchor[:, t] .= trk.anchor[:, c]))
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
    return (;
        σ = σn, kind = kn, volume, anchor, m1, m2, counts, sums, euler, euler_full, mins,
    )
end

"""The expected site minimum `x` and its stale flags after round `r` (new ownership
`σn`): the walked cells and set targets the minimum of their sites, not stale; an add
target the smaller of its own and its new sites', its flag kept; every other cell
unchanged."""
function expected_min(case, r, σn, x)
    a, cap = host_args(case), length(case.kind)
    m, stale = copy(x.min), copy(x.stale)
    exact, added = falses(cap), falses(cap)
    for k in eachindex(r.list)
        c = r.list[k]
        t, add = target_of(a, c, k, daughter(r, k))
        exact[c] = true
        t > 0 && (add ? (added[t] = true) : (exact[t] = true))
    end
    m[exact] .= typemax(eltype(m))
    stale[exact] .= false
    for i in eachindex(σn)
        n = σn[i]
        (n != 0 && (exact[n] || (added[n] && case.σ[i] != n))) || continue
        m[n] = min(m[n], x.values[i])
    end
    return (m, stale)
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

"""The site sums in the walk's order on the CPU (`r.lanes` lanes per workgroup; exact for
2 lanes, whose two adds to a slot commute): per event, the values of its moved sites added
in item order within each lane's items (a lane takes `⌈Q / lanes⌉` consecutive items of
its workgroup's `Q`), the lanes' run sums added to the workgroup's slot, then the
workgroups' partials (`r.groups` workgroups) by the fold's tree; a set target takes the
event's total, an add target adds the totals of its events in list order (`rev`: in
reverse order, a wrong join)."""
function ordered_sums(case, r, σn; rev = false)
    (; lat, σ, values) = case
    N, a = ndims(lat), host_args(case)
    boxes = exact_boxes(lat, σ, length(case.kind))
    regs = map(c -> _walk_region(boxes, c, lat), r.list)
    off = [0; cumsum([prod(t[2] for t in g) for g in regs])]
    Q = max(cld(off[end], r.groups), 1)
    V = cld(Q, r.lanes)                 # the items of a lane (`_walk_chunk!`)
    s = copy(case.trk.sums[1].sum)
    joins = Tuple{Int, Float32}[]
    for k in eachindex(r.list)
        c, d, g = r.list[k], daughter(r, k), regs[k]
        t, add = target_of(a, c, k, d)
        w0, w1 = off[k] ÷ Q, (off[k + 1] - 1) ÷ Q
        runs = zeros(Float32, r.lanes, max(w1 - w0 + 1, 0))
        for (j, I) in enumerate(CartesianIndices(ntuple(q -> g[q][2], N)))
            x = ntuple(N) do q
                v = g[q][1] + I[q] - 1
                v > g[q][3] ? v - g[q][3] : v
            end
            i = linear_index(lat, x)
            (σ[i] == c && σn[i] != c) || continue
            it = off[k] + j - 1                         # the item, from 0
            w = it ÷ Q - w0 + 1
            runs[(it % Q) ÷ V + 1, w] += values[i]
        end
        parts = [foldl(+, view(runs, :, w); init = 0.0f0) for w in axes(runs, 2)]
        total = 0.0f0 + tree_sum(parts)
        s[c] -= total
        add ? push!(joins, (t, total)) : t > 0 && (s[t] = total)
    end
    foreach(((t, v),) -> s[t] += v, rev ? reverse(joins) : joins)
    return s
end

"""The join hook's log and volumes by a serial pass over the round's add events in list
order (`rev`: in reverse order); none when the round's events hold no site (the join, as
the fold, runs only for a round with items)."""
function expected_join(case, r; rev = false)
    a, cap = host_args(case), length(case.kind)
    volume = expected(case, r).volume
    jlog, jvol = zeros(Int64, cap), zeros(Int32, cap)
    any(c -> case.trk.volume[c] > 0, r.list) || return jlog, jvol
    for k in (rev ? reverse(eachindex(r.list)) : eachindex(r.list))
        c = r.list[k]
        t, add = target_of(a, c, k, daughter(r, k))
        add || continue
        jlog[t] = jlog[t] * 1000003 + c
        jvol[c] = volume[t]
    end
    return jlog, jvol
end

"""Which parts of a round agree with the serial expectation (`ordered`: the float sums
bit for bit in the CPU walk's order)."""
function round_ok(case, r; ordered = false)
    x = expected(case, r)
    sums = all(map((a, b) -> isapprox(a, b; rtol = 1.0f-5), r.sums, x.sums))
    ordered && @assert r.lanes == 2 "the ordered reference is exact for 2 lanes only"
    ordered && (sums &= r.sums[1] == ordered_sums(case, r, x.σ))
    return (;
        valid = r.wtot[2] == 0, σ = r.σ == x.σ, volume = r.volume == x.volume,
        moments = (r.anchor, r.m1, r.m2) == (x.anchor, x.m1, x.m2),
        contacts = all(map(counts_ok, r.counts, x.counts)), sums,
        join = (r.jlog, r.jvol) == expected_join(case, r),
        euler = (r.euler, r.euler_full) == (x.euler, x.euler_full), mins = r.mins == x.mins,
    )
end

# integer counts exactly; float counts (one rounding of the exact unit sum per round,
# against a float recount) to a tolerance
counts_ok(a::Vector{<:Integer}, b) = a == b
function counts_ok(a::Vector{<:AbstractFloat}, b)
    return all(isapprox.(a, b; rtol = 1.0f-5, atol = 1.0f-4))
end

const ALL_OK = (;
    valid = true, σ = true, volume = true, moments = true, contacts = true,
    sums = true, join = true, euler = true, mins = true,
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

"""Every case on `backend` (by default the random and special shapes), with each workgroup
width in `lanes` and each count of workgroups in `groups` (`nothing`: probed); `targets`
as in `setup_round`."""
function walk_suite(
        backend, todev; lanes = (nothing,), groups = (nothing,), ordered = false,
        targets = false, cases = nothing
    )
    rng = Xoshiro(2024)
    for case in something(cases, [random_cases(rng); shape_cases(rng)]),
            L in lanes, G in groups
        r = run_round(backend, todev, case; lanes = L, groups = G, targets)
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
function walk_rounds(backend, todev; extra = false)
    base = adjacent_case(; capacity = 4, ops = ())
    extra && (base = with_extra(base))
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
    if extra
        c3.trk.euler[4] = c3.trk.euler_full[4] = 5
        foreach(x -> (x.min[4] = 0; x.stale[4] = false), c3.trk.mins)
    end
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
function walk_bound(
        backend, todev; lanes = nothing, targets = false,
        cases = random_cases(Xoshiro(31))
    )
    for case in cases
        r = run_round(backend, todev, case; lanes, targets)
        m = length(r.list)
        boxes = exact_boxes(case.lat, case.σ, length(case.kind))
        sizes = [prod(t[2] for t in _walk_region(boxes, c, case.lat)) for c in r.list]
        off = cumsum(sizes)
        @test m >= 4 && r.wtot[3] == m && r.wtot[1] == off[end]
        j = m ÷ 2
        for B in (off[j], off[j] + 1, off[1])
            r = run_round(backend, todev, case; lanes, items = B, targets)
            n = count(<(B), off)
            @test r.wtot[3] == n && r.wtot[1] == (n == 0 ? 0 : off[n])
            @test round_ok(case, walked(r)) == ALL_OK
        end
    end
    return nothing
end

# ---------------------------------------------------------------------------------------
# Record targets

"""`case` with cell `c` joining (or `op`) into target `t`, added to unless `add = false`."""
function with_target!(case, c, t; op = JOIN, add = true)
    case.ev.op[c] = op
    case.ev.target[c] = t
    case.ev.add[c] = add
    return case
end

"""
Random cases with record targets: Voronoi cells, each of which may divide, be removed,
change kind, convert, join a target or give it its odd sites. The targets are the first
three cells (no event of their own), and cells 4 and 5 both add to cell 1. The first
case has one more event cell with no sites (an empty region) that joins a target; with
`tight`, every case has two free slots, so most divisions wait.
"""
function target_cases(rng; tight = false)
    cases = []
    for (i, (dims, b, ncell)) in enumerate(
            (
                ((24, 20), Closed(), 14), ((24, 20), Periodic(), 14),
                ((12, 10, 8), Periodic(), 12),
                ((12, 10, 8), (Closed(), Periodic(), Closed()), 10),
            )
        )
        lat = Lattice(dims; boundary = b)
        σ = voronoi(rng, lat, ncell)
        n = ncell + (i == 1)
        cap = tight ? n + 2 : 3n
        op = zeros(Int32, cap)
        op[4:n] .= rand(
            rng, [DIVIDE, DIVIDE, REMOVE, TRANSITION, CONVERT, 0, JOIN, JOIN, PART],
            n - 3
        )
        op[4:5] .= (JOIN, PART)
        i == 1 && (op[n] = JOIN)
        case = make_case(rng, lat, σ, n, cap; ops = op)
        for c in 4:n
            t = c <= 5 ? 1 : rand(rng, 1:3)
            op[c] in (JOIN, PART) && with_target!(case, c, t; op = op[c])
        end
        push!(cases, case)
    end
    return cases
end

"""
Random cases whose add targets are themselves walked event cells: with the live cells
numbered in order, a chain `1 → 2 → 3` (cell 3 gives its odd sites on to cell 9), a
2-cycle `4 ↔ 5`, a 3-cycle `6 → 7 → 8 → 6` of joins and parts, and every other cell
dividing, removed, converting, joining or giving its odd sites to a random live cell (which
may act too). No target changes kind.
"""
function chain_cases(rng)
    cases = []
    for (dims, b, ncell) in (
            ((24, 20), Closed(), 16), ((24, 20), Periodic(), 16),
            ((12, 10, 8), Periodic(), 14),
            ((12, 10, 8), (Closed(), Periodic(), Closed()), 12),
        )
        lat = Lattice(dims; boundary = b)
        σ = voronoi(rng, lat, ncell; medium = 0.0)
        op = zeros(Int32, 3ncell)
        case = make_case(rng, lat, σ, ncell, 3ncell; ops = op)
        # the live cells, `L[j]` in the roles of cell `j` above
        L = filter(c -> case.trk.volume[c] > 0, 1:ncell)
        @assert length(L) >= 10
        for (c, t, o) in (
                (1, 2, JOIN), (2, 3, JOIN), (3, 9, PART), (4, 5, PART), (5, 4, JOIN),
                (6, 7, JOIN), (7, 8, PART), (8, 6, JOIN),
            )
            with_target!(case, L[c], L[t]; op = o)
        end
        for c in L[10:end]
            o = rand(rng, [DIVIDE, REMOVE, CONVERT, JOIN, PART, 0])
            if o in (JOIN, PART)
                with_target!(case, c, rand(rng, filter(!=(c), L)); op = o)
            else
                op[c] = o
            end
        end
        push!(cases, case)
    end
    return cases
end

"""Whether some add target of `case` is itself an event cell."""
walked_target(case) = any(t -> case.ev.op[t] != 0, case.ev.target[case.ev.add .!= 0])

"""Whether some target of `case` has two or more events that add to it."""
function many_into_one(case)
    t = case.ev.target[case.ev.add .!= 0]
    return any(u -> count(==(u), t) >= 2, unique(t))
end

"""
Three cells of one site each, with the values `1f8`, `-1f8` and `1f0`, join cell 4 (one
site, value `0.5f0`) on a closed 8 × 4 lattice. In list order the target's sum is
`((0.5 + 1f8) - 1f8) + 1 = 1` in `Float32`, in reverse order `((0.5 + 1) - 1f8) + 1f8 =
0`, and a recount in site order gives 1.5: only the join's order gives the sum.
"""
function order_case()
    lat = Lattice((8, 4); boundary = Closed())
    σ = zeros(Int32, nsites(lat))
    vals = fill(0.25f0, nsites(lat))
    for (c, x, v) in ((1, 1, 1.0f8), (2, 3, -1.0f8), (3, 5, 1.0f0), (4, 7, 0.5f0))
        i = linear_index(lat, (x, 1))
        σ[i], vals[i] = c, v
    end
    case = make_case(
        Xoshiro(3), lat, σ, 4, 6; kinds = Int32[1, 1, 1, 1], ops = zeros(Int32, 6)
    )
    sums = ((; sum = recompute_site_sum(σ, vals, 6), values = vals),)
    case = (; case..., values = vals, trk = (; case.trk..., sums))
    foreach(c -> with_target!(case, c, 4), 1:3)
    return case
end

"""
Many into one at scale: Voronoi cells on `dims` (boundary `b`) in which every cell but the
largest joins it or gives it its odd sites, so `ncell - 1` events (thousands) add to one
target.
"""
function stress_case(rng, dims, b, ncell)
    lat = Lattice(dims; boundary = b)
    σ = voronoi(rng, lat, ncell)
    case = make_case(rng, lat, σ, ncell, ncell + 2; ops = zeros(Int32, ncell + 2))
    t = argmax(case.trk.volume)
    for c in 1:ncell
        c == t || with_target!(case, c, t; op = rand(rng, (JOIN, JOIN, PART)))
    end
    return case, t
end

"""The stress cases on `backend` against the serial recount, with each workgroup width
in `lanes`."""
function target_stress(
        backend, todev; lanes = (nothing,), ordered = false, extra = false
    )
    rng = Xoshiro(404)
    for (dims, b, ncell) in (
            ((128, 128), Periodic(), 3000),
            ((32, 32, 24), (Closed(), Periodic(), Closed()), 2500),
        )
        case, t = stress_case(rng, dims, b, ncell)
        extra && (case = with_extra(case))
        @test count(==(t), case.ev.target) == ncell - 1
        for L in lanes
            r = run_round(backend, todev, case; lanes = L, targets = true)
            @test round_ok(case, r; ordered = ordered && L === nothing) == ALL_OK
        end
    end
    return nothing
end

"""
Record targets on `backend`: the random cases (also with most divisions waiting) against
the serial expectation with each workgroup width and count, the order of the join, a
target whose own division waits, one beyond the walked prefix, a join into an empty slot
that sets it, an empty round and a round of one event; and the same walk with targets on
the cases without them.
"""
function target_suite(
        backend, todev; lanes = (nothing,), groups = (nothing,), ordered = false
    )
    rng = Xoshiro(77)
    cases = [target_cases(rng); target_cases(rng; tight = true)]
    @test count(many_into_one, cases) == length(cases)
    walk_suite(backend, todev; lanes, groups, ordered, targets = true, cases)
    walk_suite(backend, todev; targets = true)
    # add targets that are walked event cells: chains and cycles from the state before the
    # round, and a target that divides while a cell joins it
    chains = chain_cases(rng)
    @test count(walked_target, chains) == length(chains)
    walk_suite(backend, todev; lanes, groups, ordered, targets = true, cases = chains)
    case = with_target!(with_ops(adjacent_case(; ops = ()), (DIVIDE,)), 3, 1)
    r = run_round(backend, todev, case; targets = true)
    @test round_ok(case, r) == ALL_OK && daughter(r, findfirst(==(1), r.list)) > 0
    # cell 1 declines its daughter: no site moves to it and the walk leaves its slot as
    # it was; cell 2 divides
    case = adjacent_case()
    case.ev.target[1] = DECLINE
    r = run_round(backend, todev, case; targets = true)
    d1, d2 = map(c -> daughter(r, findfirst(==(c), r.list)), (1, 2))
    @test round_ok(case, r) == ALL_OK && d1 > 0 && d2 > 0
    @test r.volume[d1] == 0 && r.volume[1] == case.trk.volume[1] && r.volume[d2] > 0
    # the join's order: the sums of the list order, bitwise, and the hook in list order
    case = order_case()
    r = run_round(backend, todev, case; targets = true)
    x = expected(case, r)
    @test (; round_ok(case, r)..., sums = true) == ALL_OK
    @test r.sums[1][4] == 1.0f0 == ordered_sums(case, r, x.σ)[4]
    @test ordered_sums(case, r, x.σ; rev = true)[4] == 0.0f0
    @test r.jlog[4] == ((0 * 1000003 + 1) * 1000003 + 2) * 1000003 + 3
    @test (r.jlog, r.jvol) != expected_join(case, r; rev = true)
    # cell 3 joins cell 2, whose division waits for the one free slot
    case = with_target!(adjacent_case(; capacity = 4, ops = (DIVIDE, DIVIDE)), 3, 2)
    r = run_round(backend, todev, case; targets = true)
    @test round_ok(case, r) == ALL_OK
    @test !_alloc_proceeds(r.proceed, 2) && sort(r.list) == [1, 3]
    # cell 3 joins cell 2, whose division is listed after the walked prefix
    # (walked in full, cell 2 both divides and gains cell 3's sites: a valid round)
    case = with_target!(adjacent_case(; capacity = 6, ops = (DIVIDE, DIVIDE)), 3, 2)
    r = run_round(backend, todev, case; targets = true)
    @test r.wtot[2] == 0 && round_ok(case, r) == ALL_OK
    boxes = exact_boxes(case.lat, case.σ, length(case.kind))
    off = cumsum([prod(t[2] for t in _walk_region(boxes, c, case.lat)) for c in r.list])
    k2 = findfirst(==(2), r.list)
    r = run_round(backend, todev, case; targets = true, items = off[k2 - 1] + 1)
    @test r.wtot[3] == k2 - 1 && round_ok(case, walked(r)) == ALL_OK
    # cell 3 joins slot 5, empty and not free, which the record sets (the new kind)
    case = (;
        with_target!(adjacent_case(; ops = ()), 3, 5; add = false)...,
        free = [false; false; false; false; false; true; true; true],
    )
    r = run_round(backend, todev, case; targets = true)
    @test round_ok(case, r) == ALL_OK && r.volume[5] == case.trk.volume[3]
    # no event; one event
    for case in (adjacent_case(; ops = ()), with_target!(adjacent_case(; ops = ()), 3, 1))
        r = run_round(backend, todev, case; targets = true)
        @test round_ok(case, r) == ALL_OK
    end
    # an empty cell (slot 5, not free) joins cell 1: the round has no items, so neither
    # the fold nor the join (nor its hook) runs
    case = (;
        with_target!(adjacent_case(; ops = ()), 5, 1)...,
        free = [false; false; false; false; false; true; true; true],
    )
    r = run_round(backend, todev, case; targets = true)
    @test r.wtot == [0, 0, 1] && iszero(r.jlog) && round_ok(case, r) == ALL_OK
    return nothing
end

"""
Negative controls of record targets: a corrupted target partial fails the recount, and
each of these sets the status: two events that set one target, an add target with no
sites, a set target other than the daughter
that holds sites, a target beyond the capacity, the medium as an add target and a
division whose target is not its daughter (the regions find these: the round writes
nothing); a walk without targets on
a join, and a join whose sites take another kind than the target's (pass 1 finds these:
no owner or fold tracker changes).
"""
function target_controls(backend, todev)
    base() = adjacent_case(; ops = ())
    free58 = [false; false; false; false; false; true; true; true]
    function bump!(w)
        v = Array(w.buffers.tg.pmom)
        v[1, :] .+= 1
        return copyto!(w.buffers.tg.pmom, v)
    end
    case = with_target!(base(), 3, 1)
    r = run_round(backend, todev, case; targets = true, corrupt! = bump!)
    @test r.wtot[2] == 0 && !round_ok(case, r).moments
    two_set = (;
        with_target!(with_target!(base(), 1, 5; add = false), 3, 5; add = false)...,
        free = free58,
    )
    divide3 = with_target!(with_ops(base(), (DIVIDE,)), 1, 3; op = DIVIDE, add = false)
    for (case, targets, regions) in (
            (two_set, true, true),
            (with_target!(base(), 3, 5), true, true),
            (with_target!(base(), 3, 2; add = false), true, true),
            (with_target!(base(), 3, 9), true, true), (divide3, true, true),
            (with_target!(base(), 3, -1; op = TRANSITION), true, true),
            (with_target!(base(), 3, 1), false, false),
            (with_target!(base(), 3, 1; op = WRONG_KIND), true, false),
        )
        r = run_round(backend, todev, case; targets)
        t = case.trk
        @test r.wtot[2] == 1
        @test (r.σ, r.volume, r.m1, r.m2) == (case.σ, t.volume, t.m1, t.m2)
        @test r.sums == map(x -> x.sum, t.sums) && iszero(r.jlog)
        regions && @test r.counts == map(x -> x.count, t.contacts)
    end
    return nothing
end

"""
Three rounds of record targets on one walk: two events that set one target (the status
is set; nothing of the round may reach the next), then from the same state cells 1 and 2
give their odd sites to cell 3, then from that round's state cell 1 joins cell 3 again
next to the division of cell 2 (the target's list is empty again after a valid round).
"""
function target_rounds(backend, todev; extra = false)
    base = adjacent_case(; capacity = 6, ops = ())
    extra && (base = with_extra(base))
    bad = with_target!(with_target!(deepcopy(base), 1, 3; add = false), 2, 3; add = false)
    s = setup_round(backend, todev, bad; targets = true)
    site_walk!(s.w, event_data, new_owner, s.args, s.hooks)
    @test results(s).wtot[2] == 1
    c2 = deepcopy(base)
    foreach(c -> with_target!(c2, c, 3; op = PART), 1:2)
    r = rerun!(s, todev, c2)
    @test round_ok(c2, r) == ALL_OK
    c3 = with_target!(with_ops(advance(c2, r), (0, DIVIDE)), 1, 3)
    r = rerun!(s, todev, c3)
    @test round_ok(c3, r) == ALL_OK
    return nothing
end

# ---------------------------------------------------------------------------------------
# Weighted and float counts, Euler characteristics, site minima

"""Cases without contact counts on short periodic axes (length 2: each wrapped site read
once) and on the hexagonal lattice, with the extra trackers."""
function short_cases(rng)
    cases = []
    for (dims, b, geometry, ncell) in (
            ((12, 2), Periodic(), Square(), 4),
            ((10, 2, 6), (Closed(), Periodic(), Periodic()), Square(), 5),
            ((2, 2, 8), Periodic(), Square(), 3),
            ((16, 14), Periodic(), Hexagonal(), 8),
            ((15, 13), Closed(), Hexagonal(), 7),
        )
        lat = Lattice(dims; boundary = b, geometry)
        σ = voronoi(rng, lat, ncell)
        push!(cases, with_extra(make_case(rng, lat, σ, ncell, 3ncell; counts = false)))
    end
    return cases
end

"""`case` with two cells joining or giving their odd sites to its largest cell, which
does not act (many into one)."""
function joined(case)
    case = deepcopy(case)
    t = argmax(case.trk.volume)
    a, b = filter(c -> c != t && case.trk.volume[c] > 0, 1:case.ncell)[1:2]
    with_target!(case, a, t)
    with_target!(case, b, t; op = PART)
    case.ev.op[t] = 0
    return case
end

"""
The extra trackers on `backend` against their recounts: the random and special cases,
the record target cases (many into one), the short and hexagonal cases with and without
targets, several rounds on one walk, and the stress cases (`stress`).
"""
function extra_suite(
        backend, todev; lanes = (nothing,), groups = (nothing,), stress = true
    )
    rng = Xoshiro(2025)
    cases = map(with_extra, [random_cases(rng); shape_cases(rng)])
    walk_suite(backend, todev; lanes, groups, cases)
    tcases = map(
        with_extra, [target_cases(rng); target_cases(rng; tight = true); chain_cases(rng)]
    )
    walk_suite(backend, todev; lanes, groups, targets = true, cases = tcases)
    short = short_cases(rng)
    walk_suite(backend, todev; lanes, groups, cases = short)
    walk_suite(backend, todev; lanes, groups, targets = true, cases = map(joined, short))
    walk_rounds(backend, todev; extra = true)
    target_rounds(backend, todev; extra = true)
    stress && target_stress(backend, todev; extra = true)
    # the minima are exact: a set target's, and an add target's from its own and the
    # moved sites
    case = with_extra(order_case())
    r = run_round(backend, todev, case; targets = true)
    @test (; round_ok(case, r)..., sums = true) == ALL_OK
    rebound(backend, todev)
    return nothing
end

"""A walk bound again to its state (`_reconvert`, as the lifecycle pipeline does when the
arguments change) keeps its argument types and its rounds' results."""
function rebound(backend, todev)
    for targets in (false, true)
        cases = targets ? target_cases(Xoshiro(3)) : random_cases(Xoshiro(3))
        case = with_extra(first(cases))
        s = setup_round(backend, todev, case; targets)
        w = CorePotts._reconvert(s.w, s.scan, case.lat, s.σ, s.args.kind, s.trk)
        @test typeof(w.buffers) == typeof(s.w.buffers)
        site_walk!(w, event_data, new_owner, s.args, s.hooks)
        @test round_ok(case, results((; s..., w))) == ALL_OK
    end
    return nothing
end

"""
Negative controls of the Euler deltas: a rule that drops the elements of extent 2 on
every axis (a wrong element rule, control 1) and one that credits an element at every site
of the cell (no first-site rule, control 2) each fail the recount of every random case that
`keep` accepts, while the other trackers still match. `ctls` selects the controls.
"""
function euler_controls(backend, todev; keep = Returns(true), ctls = (1, 2))
    cases = filter(keep, map(with_extra, random_cases(Xoshiro(2024))))
    for ctl in ctls
        CorePotts._WALK_EULER_CONTROL[] = ctl
        try
            for case in cases
                ok = round_ok(case, run_round(backend, todev, case))
                @test !ok.euler && (; ok..., euler = true) == ALL_OK
            end
        finally
            CorePotts._WALK_EULER_CONTROL[] = 0
        end
    end
    return nothing
end

"""
The walk `w` with the weight units of its float counts changed by `units(q, e)` (a
negative control: the kernels are the same, only the bound units differ).
"""
function with_units(w, units)
    p = w.buffers
    wc = map(g -> (; g..., units(g.q, g.e)...), p.wcontacts)
    b = merge(p, (; wcontacts = wc))
    return CorePotts.SiteWalk(
        w.backend, w.capacity, w.lanes, w.chunks, w.bound, b,
        CorePotts._launch_args(w.regions!, b), w.boxes!, w.regions!, w.pass1!, w.pass2!,
        w.fold!, w.join!, w.label!
    )
end

"""
Negative controls of the float counts: a scale off by a factor of 2 and weights off by
2^-10 of their value each fail the recount (the float weights summed apart from the
walk's units) of every random case, while the other trackers still match.
"""
function weighted_controls(backend, todev; keep = Returns(true))
    controls = (
        (q, e) -> (; q, e = e + 1),
        (q, e) -> (; q = map(v -> v + (v >> 10), q), e),
    )
    for units in controls, case in filter(keep, map(with_extra, random_cases(Xoshiro(7))))
        s = setup_round(backend, todev, case)
        w = with_units(s.w, units)
        site_walk!(w, event_data, new_owner, s.args, s.hooks)
        ok = round_ok(case, results((; s..., w)))
        @test !ok.contacts && (; ok..., contacts = true) == ALL_OK
    end
    return nothing
end

"""A frozen rule given as a site hook: a site is frozen when its new owner has kind 2 and
its first coordinate is even (a rule of the site, not of kinds alone)."""
function frozen_site(args, i, x, c, n, κ)
    @inbounds args.frozen[i] = (n != 0) & (κ == 2) & iseven(x[1])    # bounds: i ≤ sites
    return nothing
end

"""The frozen flags a serial pass gives the walked sites of round `r` (else `false`)."""
function expected_frozen(case, r)
    (; lat, σ) = case
    x = expected(case, r)
    walked = falses(length(case.kind))
    walked[r.list] .= true
    return map(1:nsites(lat)) do i
        n = x.σ[i]
        (σ[i] != 0 && walked[σ[i]]) && n != 0 && x.kind[n] == 2 &&
            iseven(coordinates(lat, i)[1])
    end
end

"""The frozen rule in pass 2 on the random and record target cases that `keep` accepts
(the first `n` of each), with the extra trackers."""
function frozen_suite(backend, todev; keep = Returns(true), n = typemax(Int))
    rng = Xoshiro(606)
    for case in first(filter(keep, map(with_extra, random_cases(rng))), n)
        r = run_round(backend, todev, case; site = frozen_site)
        @test round_ok(case, r) == ALL_OK && r.frozen == expected_frozen(case, r)
    end
    for case in first(filter(keep, map(with_extra, target_cases(rng))), n)
        r = run_round(backend, todev, case; targets = true, site = frozen_site)
        @test round_ok(case, r) == ALL_OK && r.frozen == expected_frozen(case, r)
    end
    return nothing
end

"""The walk's refusals (on the host, at construction)."""
function extra_refusals(backend, todev)
    rng = Xoshiro(8)
    base = with_extra(random_cases(rng)[1])
    t = base.trk
    bad(; kw...) = (; base..., trk = (; t..., kw...))
    # an integer column of a weighted relation
    w = (;
        count = zeros(Int32, length(base.kind)), relation = relation(WSPEC, base.lat),
        mask = nothing,
    )
    err = @test_throws ArgumentError setup_round(
        backend, todev, bad(; contacts = (t.contacts..., w))
    )
    @test occursin("weighted", err.value.msg)
    # minima whose values have another type, or of an unsupported type
    m = t.mins[1]
    err = @test_throws ArgumentError setup_round(
        backend, todev, bad(; mins = ((; m..., values = Float64.(m.values)),))
    )
    @test occursin("site minimum", err.value.msg)
    err = @test_throws ArgumentError setup_round(
        backend, todev,
        bad(; mins = ((; m..., min = Float16.(m.min), values = Float16.(m.values)),))
    )
    @test occursin("site minimum", err.value.msg)
    # float values that hold a NaN
    nan = copy(m.values)
    nan[3] = NaN32
    err = @test_throws ArgumentError setup_round(
        backend, todev, bad(; mins = ((; m..., values = nan),))
    )
    @test occursin("NaN", err.value.msg)
    # an Euler column of a type that holds no count, or of unsigned integers (a negative
    # change would wrap)
    for euler in (ComplexF32.(t.euler), UInt32.(abs.(t.euler)))
        err = @test_throws ArgumentError setup_round(backend, todev, bad(; euler))
        @test occursin("Euler", err.value.msg)
    end
    # a periodic axis of length 1: the Euler shell wraps onto the site itself
    lat = Lattice((12, 1); boundary = Periodic())
    σ = Int32[x <= 6 ? 1 : 2 for x in 1:12]
    case = make_case(rng, lat, σ, 2, 4; counts = false)
    eu = (; euler = zeros(Int32, 4))
    err = @test_throws ArgumentError setup_round(
        backend, todev, (; case..., trk = (; case.trk..., eu...))
    )
    @test occursin("periodic", err.value.msg)
    # a relation that wraps two offsets onto one site on a periodic axis of length 2:
    # refused by `relation`, and by the walk when built on another lattice
    lat = Lattice((12, 2); boundary = Periodic())
    @test_throws ArgumentError relation(Moore(1), lat)
    σ = Int32[x <= 6 ? 1 : 2 for x in 1:12, _ in 1:2][:]
    case = make_case(rng, lat, σ, 2, 4; counts = false)
    rel = relation(Moore(1), Lattice((12, 12); boundary = Periodic()))
    x = (; count = zeros(Int32, 4), relation = rel, mask = MASKS[1])
    err = @test_throws ArgumentError setup_round(
        backend, todev, (; case..., trk = (; case.trk..., contacts = (x,)))
    )
    @test occursin("alias", err.value.msg)
    return nothing
end

# ---------------------------------------------------------------------------------------
# Pieces

"""`case` with the pieces columns of both adjacencies, a recount of its ownership."""
function with_pieces(case)
    (; lat, σ, kind, trk) = case
    cap = length(kind)
    column(full) = NamedTuple{(:count, :largest)}(recompute_pieces(σ, lat, full, cap))
    pieces = map(a -> (; column(a)..., adj = a), (Val(false), Val(true)))
    return (; case..., trk = (; trk..., pieces))
end

"""The pieces of a round's cells (both adjacencies) against a recount of its ownership."""
function pieces_ok(case, r)
    cap = length(case.kind)
    want = map(full -> recompute_pieces(r.σ, case.lat, full, cap), (Val(false), Val(true)))
    return r.pieces == want
end

"""Cells in many pieces: Voronoi cells whose sites each go to a random cell with
probability `scatter`, square and hexagonal, closed and periodic, in 2D and 3D, and short
periodic axes."""
function scattered_cases(rng; scatter = 0.08)
    cases = []
    for (dims, b, geometry, ncell) in (
            ((24, 20), Closed(), Square(), 12), ((24, 20), Periodic(), Square(), 12),
            ((16, 14), Periodic(), Hexagonal(), 8), ((15, 13), Closed(), Hexagonal(), 7),
            ((12, 10, 8), Periodic(), Square(), 10),
            ((12, 10, 8), (Closed(), Periodic(), Closed()), Square(), 9),
            ((12, 2), Periodic(), Square(), 4), ((2, 2, 8), Periodic(), Square(), 3),
        )
        lat = Lattice(dims; boundary = b, geometry)
        σ = voronoi(rng, lat, ncell)
        foreach(i -> rand(rng) < scatter && (σ[i] = rand(rng, 1:ncell)), eachindex(σ))
        counts = geometry isa Square && !any(==(2), dims)
        push!(cases, make_case(rng, lat, σ, ncell, 3ncell; counts))
    end
    return cases
end

"""
The pieces columns of every case (the random cases, the special shapes and cells in many
pieces), with each workgroup width in `lanes` and each count of workgroups in `groups`:
the walked cells' and their daughters' columns equal a recount of the new ownership, and
the round's other trackers are exact. A set target is labeled; an add target sets the
status and the round writes nothing. Control: some round changes the columns, so stale
columns would fail.
"""
function pieces_suite(backend, todev; lanes = (nothing,), groups = (nothing,))
    rng = Xoshiro(2028)
    cases = map(with_pieces, [random_cases(rng); shape_cases(rng); scattered_cases(rng)])
    changed = false
    for case in cases, L in lanes, G in groups
        r = run_round(backend, todev, case; lanes = L, groups = G)
        @test round_ok(case, r) == ALL_OK
        @test pieces_ok(case, r)
        changed |= r.pieces != map(x -> (x.count, x.largest), case.trk.pieces)
    end
    @test changed
    # a set target (cell 3 into the empty slot 5) is labeled
    base() = adjacent_case(; ops = ())
    free58 = [false; false; false; false; false; true; true; true]
    set = with_pieces((; with_target!(base(), 3, 5; add = false)..., free = free58))
    r = run_round(backend, todev, set; targets = true)
    @test r.wtot[2] == 0 && pieces_ok(set, r) && r.pieces[1][1][5] == 1
    # an add target: the labeling sees only the regions, so the round is refused
    add = with_pieces(with_target!(base(), 3, 1))
    r = run_round(backend, todev, add; targets = true)
    @test r.wtot[2] == 1
    @test (r.σ, r.pieces) == (add.σ, map(x -> (x.count, x.largest), add.trk.pieces))
    return nothing
end

"""Pieces columns of another type or length, and another adjacency, are refused."""
function pieces_refusals(backend, todev)
    case = with_pieces(random_cases(Xoshiro(8))[1])
    x = case.trk.pieces[1]
    bad(y) = (; case..., trk = (; case.trk..., pieces = (y,)))
    err = @test_throws ArgumentError setup_round(
        backend, todev, bad((; x..., count = Int64.(x.count)))
    )
    @test occursin("Int32", err.value.msg)
    @test_throws DimensionMismatch setup_round(
        backend, todev, bad((; x..., largest = x.largest[1:(end - 1)]))
    )
    err = @test_throws ArgumentError setup_round(
        backend, todev, bad((; x..., adj = Val(:face)))
    )
    @test occursin("adjacency", err.value.msg)
    return nothing
end

include("shared/export_all.jl")
end

@testitem "site walk: serial references on the CPU" setup = [CP_site_walk] tags = [
    :corepotts, :site_walk,
] begin
    walk_suite(
        CorePotts.CPU(), Array; lanes = (nothing, 4, 32), groups = (nothing, 1, 3, 7, 64),
        ordered = true,
    )
    walk_controls(CorePotts.CPU(), Array)
    walk_rounds(CorePotts.CPU(), Array)
    walk_bound(CorePotts.CPU(), Array)
    walk_bound(CorePotts.CPU(), Array; lanes = 4)
    # the default grid is the thread count
    @test setup_round(CorePotts.CPU(), Array, adjacent_case()).w.chunks == Threads.nthreads()
end

@testitem "site walk: no allocation of ours on the launch paths" setup = [
    CP_site_walk,
] tags = [:corepotts, :site_walk] begin
    using AllocCheck: check_allocs
    # As in the allocation scan's check: an allocation counts as ours when the innermost
    # frame of its backtrace outside Base is in CorePotts' source.
    s = setup_round(CorePotts.CPU(), Array, adjacent_case())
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
    # the same with record targets, and the join
    case = with_target!(adjacent_case(; ops = ()), 3, 1)
    s = setup_round(CorePotts.CPU(), Array, case; targets = true)
    W, H, A = typeof(s.w), typeof(s.hooks), typeof(s.args)
    rule = typeof.((event_data, new_owner, s.args))
    for (fn, types) in (
            (site_walk!, (W, rule..., H)), (CorePotts._walk_regions_launch!, (W, H, A)),
            (CorePotts._walk_pass1_launch!, (W, rule...)),
            (CorePotts._walk_pass2_launch!, (W, rule..., H)),
            (CorePotts._walk_fold_launch!, (W, H, A)),
            (CorePotts._walk_join_launch!, (W, H, A)),
        )
        @test isempty(filter(ours, check_allocs(fn, types)))
    end
    # the same with the extra trackers, and a site hook, with and without targets
    for targets in (false, true)
        case = adjacent_case(; ops = targets ? () : (DIVIDE, DIVIDE))
        targets && with_target!(case, 3, 1)
        case = with_extra(case)
        targets || (case = with_pieces(case))
        s = setup_round(CorePotts.CPU(), Array, case; targets, site = frozen_site)
        W, H, A = typeof(s.w), typeof(s.hooks), typeof(s.args)
        rule = typeof.((event_data, new_owner, s.args))
        for (fn, types) in (
                (site_walk!, (W, rule..., H)), (CorePotts._walk_regions_launch!, (W, H, A)),
                (CorePotts._walk_pass1_launch!, (W, rule...)),
                (CorePotts._walk_pass2_launch!, (W, rule..., H)),
                (CorePotts._walk_fold_launch!, (W, H, A)),
                (CorePotts._walk_join_launch!, (W, H, A)),
                (CorePotts._walk_label_launch!, (W, H, A)),
            )
            @test isempty(filter(ours, check_allocs(fn, types)))
        end
    end
    # negative control: the constructor allocates the buffers, and the rule sees it
    types = typeof.((s.scan, s.w.params.lat, s.σ, s.args.kind, s.trk, 1))
    control = check_allocs(SiteWalk, types)
    @test !isempty(filter(ours, control))
end

@testitem "site walk: pieces on the CPU" setup = [CP_site_walk] tags = [
    :corepotts, :site_walk, :pieces,
] begin
    cpu = CorePotts.CPU()
    pieces_suite(cpu, Array; lanes = (nothing, 4, 32), groups = (nothing, 1, 3, 7, 64))
    pieces_refusals(cpu, Array)
end

@testitem "site walk: record targets on the CPU" setup = [CP_site_walk] tags = [
    :corepotts, :site_walk,
] begin
    cpu = CorePotts.CPU()
    target_suite(
        cpu, Array; lanes = (nothing, 4, 32), groups = (nothing, 1, 3, 7, 64),
        ordered = true,
    )
    target_controls(cpu, Array)
    # control: a rule that reads the ownership as pass 2 writes it moves a site twice. On
    # the CPU one workgroup runs its lanes one after another, so a lane can read a site
    # that an earlier lane moved (a device may read before it writes, and miss it).
    chains = chain_cases(Xoshiro(77))
    live(c) = round_ok(c, run_round(cpu, Array, c; groups = 1, targets = true, live = true))
    @test any(c -> live(c) != ALL_OK, chains)
    target_rounds(cpu, Array)
    target_stress(cpu, Array; lanes = (nothing, 32), ordered = true)
    walk_bound(cpu, Array; targets = true, cases = target_cases(Xoshiro(31)))
    walk_bound(cpu, Array; lanes = 4, targets = true, cases = target_cases(Xoshiro(31)))
    # the join's sort of a target's list: any order of any length comes out in
    # increasing order, every entry once
    rng = Xoshiro(9)
    for n in [0:9; 31; 32; 33; 64], _ in 1:5
        ks = Int32.(sort(randperm(rng, 80)[1:n]))
        order = shuffle(rng, ks)
        next = zeros(Int32, 80)
        foreach(j -> next[order[j]] = order[j + 1], 1:(n - 1))
        h = CorePotts._walk_sort_list!(next, n == 0 ? Int32(0) : order[1])
        out = Int32[]
        while h != 0
            push!(out, h)
            h = next[h]
        end
        @test out == ks
    end
    # a join needs a target hook, and the hooks of a round must match the walk's
    case = with_target!(adjacent_case(; ops = ()), 3, 1)
    s = setup_round(cpu, Array, case)
    hooks = WalkHooks(; target = target_of)
    @test_throws ArgumentError site_walk!(s.w, event_data, new_owner, s.args, hooks)
    @test_throws ArgumentError SiteWalk(
        s.scan, case.lat, s.σ, s.args.kind, s.trk; hooks = WalkHooks(; join = join_log)
    )
end

@testitem "site walk: weighted counts, Euler and minima on the CPU" setup = [
    CP_site_walk,
] tags = [:corepotts, :site_walk] begin
    cpu = CorePotts.CPU()
    extra_suite(cpu, Array; lanes = (nothing, 4, 32), groups = (nothing, 1, 3, 7, 64))
    euler_controls(cpu, Array)
    weighted_controls(cpu, Array)
    frozen_suite(cpu, Array)
    extra_refusals(cpu, Array)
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

@testitem "site walk: record targets on the device" setup = [CP_site_walk] tags = [
    :corepotts, :site_walk, :gpu, :device, :gpu_only,
] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        todev = PottsDevices.device_array
        target_suite(backend, todev; lanes = (nothing, 1, 64), groups = (nothing, 1, 7))
        target_controls(backend, todev)
        target_rounds(backend, todev)
        target_stress(backend, todev; lanes = (nothing, 1, 64))
        walk_bound(backend, todev; targets = true, cases = target_cases(Xoshiro(31)))
        # the ownership and the integer trackers repeat exactly
        for case in target_cases(Xoshiro(5))
            a = run_round(backend, todev, case; targets = true)
            b = run_round(backend, todev, case; targets = true)
            @test (a.σ, a.volume, a.anchor, a.m1, a.m2, a.counts, a.jlog) ==
                (b.σ, b.volume, b.anchor, b.m1, b.m2, b.counts, b.jlog)
        end
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end

@testitem "site walk: pieces on the device" setup = [CP_site_walk] tags = [
    :corepotts, :site_walk, :pieces, :gpu, :device, :gpu_only,
] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        # at the probed width (multi-wave workgroups); the CPU item runs fixed widths
        pieces_suite(backend, PottsDevices.device_array; groups = (nothing, 7))
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end

@testitem "site walk: weighted counts, Euler and minima on the device" setup = [
    CP_site_walk,
] tags = [:corepotts, :site_walk, :gpu, :device, :gpu_only] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        todev = PottsDevices.device_array
        # Each kernel shape compiles once: the CPU item runs the full grid of widths and
        # cases, this one the 2D and 3D walks (periodic and mixed boundaries, with and
        # without record targets) at the probed width
        rng = Xoshiro(2025)
        groups = (nothing, 7)
        walk_suite(backend, todev; groups, cases = map(with_extra, random_cases(rng)))
        tcases = map(with_extra, target_cases(rng))
        walk_suite(backend, todev; groups, targets = true, cases = tcases)
        target_rounds(backend, todev; extra = true)
        # the hexagonal Euler elements, and a periodic axis of length 2
        short = short_cases(rng)
        walk_suite(backend, todev; groups, cases = short[[4, 1]])
        flat(case) = ndims(case.lat) == 2
        # one Euler control and the frozen hook on one case without and one with record
        # targets (the CPU item runs both controls and every case)
        euler_controls(backend, todev; keep = flat, ctls = (1,))
        weighted_controls(backend, todev)
        frozen_suite(backend, todev; keep = flat, n = 1)
        extra_refusals(backend, todev)
        # the counts (the float ones from exact unit sums), the Euler columns and the
        # minima repeat exactly
        for case in map(with_extra, target_cases(Xoshiro(5)))
            a = run_round(backend, todev, case; targets = true)
            b = run_round(backend, todev, case; targets = true)
            @test (a.σ, a.counts, a.euler, a.euler_full, a.mins) ==
                (b.σ, b.counts, b.euler, b.euler_full, b.mins)
        end
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end
