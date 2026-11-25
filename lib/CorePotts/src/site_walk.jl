# The site walk of an event round: the sites each proceeding event cell owns, visited in a
# load-balanced walk of the cells' bounding boxes, in two passes, with the exact tracker
# deltas folded per cell afterwards. It runs after the allocation scan
# (`allocation_scan.jl`) and reads the scan's results on the device.
#
#   regions  (three launches) the box of each listed event cell gives its region of sites;
#            an exclusive scan of the region sizes gives each event's first item `off[k]`
#            and the total `S` (`off[m + 1]`), and each event cell records its list
#            position (`event_of`)
#   pass 1   (one launch) a grid of `G` workgroups of `W` lanes, `G` the workgroups the
#            backend runs at once (`_concurrent_groups`); workgroup `w` takes
#            the items `(w - 1)·Q` to `w·Q - 1` (`Q = ⌈S / G⌉`), and each lane
#            `⌈Q / W⌉` consecutive items of them. A lane finds the event of its first
#            item by one binary search over `off`, then walks its items in order with an
#            odometer over the region's axes (no division per item). It reads only the
#            unmodified lattice and adds the exact deltas of the round's changes
#            (below).
#   pass 2   (one launch) the same walk writes the new owners
#   fold     (one launch) one lane per event reduces its partials by a fixed pairwise
#            tree and updates the trackers of its cell and of its daughter
#
# The new owner. The caller gives two pure functions: `f(args, c, k, d)`, the event data of
# event cell `c` at list position `k` with daughter `d` (0 without one), and
# `g(e, i, x)`, the new owner and its kind `(n, κ)` of site `i` at coordinates `x` owned
# by `c`, from that event data `e`. Pass 1 calls them at each site of an event cell and at
# each neighbor owned by an event cell (found in O(1) from the scan's proceed bits and
# `event_of`); pass 2 calls them again at each site. So `f` and `g` must give the same
# result at every call of a round. During the passes the walk writes only the ownership
# (pass 2) and the contact counts of third cells (pass 1; a cell whose event waits is a
# third cell); `f` and `g` must not read these. The volume, the moments, the anchors, the
# site sums and the listed cells' contact counts are written only by the fold, after both
# passes, so the rule may read them (the walk never writes the kinds). An event that has a
# daughter may move sites only to it, and an event without one only to the medium (0): a
# division, a removal, a transition (no site moves; the kind may change) and a conversion
# into a new cell all have this form. A moved site that breaks it sets the status. A new
# owner 0 (the medium) has kind 0, whatever kind `g` gives.
#
# Half edges. A tracker that counts pairs (contact counts, surfaces) counts ordered pairs
# `(s, s′)` for the owner of `s`. A site is touched when its owner's event proceeds.
# Pass 1 at a touched site `s` adds the change of every pair `(s, s′)` (to the event cell
# and its daughter), and of every pair `(s′, s)` whose `s′` is untouched (to the owner
# of `s′`, a third cell, by an atomic add). A pair of two touched sites is then counted
# once, by its first site, and a pair of two untouched sites does not change. The
# relation must be symmetric.
#
# Accumulation. A lane adds the deltas of a run (its consecutive items of one event) in
# registers and adds them, once per run, to the partial slot of the event and its
# workgroup: slot `k + w - 1` for event `k` and workgroup `w` (each event's items are
# consecutive, so these slots are distinct and at most `m + G - 1`). The fold reduces the
# `n` slots of event `k` by a fixed tree: at level `l` slot `a` takes slot `a + 2^(l-1)`
# for every `a` that is a multiple of `2^l` (offsets within the event's slots), so the
# order does not depend on the lanes. The volume, the moment sums and the contact deltas
# of the event cell and its daughter go through the slots; the contact deltas of third
# cells are atomic adds to their columns in pass 1. On the CPU a workgroup is one lane, so
# each slot has one writer and the tree fixes every sum: float site sums repeat bitwise
# for a given `G` (the thread count, so not across thread counts: the chunks, and so the
# partials, change with it). On a device several lanes of a workgroup add to a slot
# atomically: integer sums are exact, float sums may differ in the last bits between
# runs.
#
# Index bounds of the `@inbounds` below: a list position `k` is ≤ `m` ≤ the capacity,
# the length of `list`, `first` and `free`; `off` holds capacity + 1 entries; cell ids (`c`,
# `d`, `q`) are ≤ the capacity, the columns of every tracker and of the boxes; a site `i`
# is ≤ the sites, the length of the ownership and of every site field; a slot is
# ≤ capacity + `G`, the columns of the slot arrays; a tile `j` is ≤ the tiles, the
# length of `tsum` and `texc`; `wtot` has 2 entries.

const _WALK_ITEMS = 1          # wtot: the items S of the round (0: invalid regions)
const _WALK_STATUS = 2         # wtot: 0, or 1 when the round is invalid
const _WALK_TOTALS = 2

"""
    _concurrent_groups(backend, kernel, lanes, args...) -> Int

The workgroups of `lanes` work items that `backend` runs at once for the compiled
`kernel` with `args`: the walk's grid (its chunks). On the CPU it is the thread count (a
workgroup is one lane there). A device backend answers in its package extension from the
compiled kernel: ROCm and CUDA from their occupancy queries (compute units ×
resident workgroups per unit), Metal from the GPU core count and the pipeline's thread
limit (Metal has no residency query). A backend without an extension (or a query that
fails) has no answer, and `SiteWalk` then needs `groups`.
"""
_concurrent_groups(::CPU, k, L, args...) = Threads.nthreads()
function _concurrent_groups(b, k, L, args...)
    throw(ArgumentError("no workgroup occupancy query for $b; pass `groups`"))
end

"""
    SiteWalk(scan::AllocationScan, lattice, ownership, kind, boxes, trackers;
             rule = nothing)

The site walk of an event round: preallocated buffers and kernels that visit the sites of
the events that `scan` lists, give them their new owners and update the trackers by
exact deltas. A round is [`site_walk!`](@ref) after the scan's round.

# Arguments
- `scan`: the round's [`AllocationScan`](@ref) (its backend, list, daughters and proceed
  bits).
- `lattice::Lattice`: the lattice (fewer than `typemax(Int32)` sites).
- `ownership`: the owner of every site (`Int32`, on the backend).
- `kind`: the kind of every cell slot (the medium has kind 0).
- `boxes`: `(; ref, lo, hi)`, `Int32` matrices of `N × capacity`: cell `c`'s box holds the
  sites whose coordinate on axis `k` is `ref[k, c] + o` for an offset `o` in
  `lo[k, c]:hi[k, c]` (modulo the axis length on a periodic axis; an offset range of at
  least the axis length is the whole axis). An empty box has `lo[1, c] > hi[1, c]`. Every
  site of an event cell must lie in its box.
- `trackers`: `(; volume, anchor, m1, m2, contacts = (), sums = ())`: the volume and the
  moment columns (`geometry.jl`; integer moment sums), contact counts
  `(; count, relation, mask)` (a resolved symmetric relation and a kind mask, as in
  [`ContactCount`](@ref)) and site sums `(; sum, values)` (`sum[c] = Σ values[s]` over
  the sites of `c`, any number type).

# Keywords
- `rule = (f, g, args)`: the new-owner functions and arguments of the rounds, used to
  probe the backend's workgroup limit and occupancy for the compiled kernels (as the
  scan's `producer`). Rounds must use functions and arguments of these types.
- `groups = nothing`: the workgroups of the walk; by default the workgroups the backend
  runs at once for the compiled pass 1 (`_concurrent_groups`: the thread count on the
  CPU). Tests pass others.

The workgroup has the scan's lane rule (one lane on the CPU; on a device the fewest work
items the backend picks for the compiled kernels). The walk launches the same `groups`
workgroups whatever the round's size. Every buffer is sized by the capacity and
`groups`; a round allocates nothing but what the backend's launches allocate.
"""
struct SiteWalk{B, H, P, K1, K2, K3, K4, K5, K6, M}
    backend::B
    capacity::Int
    lanes::Int          # work items per workgroup (all six launches)
    chunks::Int         # workgroups of the walk and fold launches
    tiles::Int          # workgroups of the region scan
    bound::Val{M}       # rows of the region scan's workgroup memory, at least `lanes`
    buffers::H          # the walk's own buffers (host references)
    params::P           # everything the kernels read, in device form, converted once
    sizes!::K1
    spine!::K2
    offsets!::K3
    pass1!::K4
    pass2!::K5
    fold!::K6
end

function Base.show(io::IO, w::SiteWalk)
    return print(
        io, "SiteWalk(", w.backend, ", capacity ", w.capacity, ", ", w.chunks,
        " workgroups × ", w.lanes, " lanes)"
    )
end

function SiteWalk(
        scan::AllocationScan, lat::Lattice, σ, kind, boxes, trackers; rule = nothing,
        groups = nothing
    )
    b = scan.backend
    _walk_check(scan, lat, σ, kind, boxes, trackers)
    M = _scan_lanes(b, _probe_groupsize(b, nsites(lat)))
    f, g, args = something(rule, (_walk_keep_event, _walk_keep_site, nothing))
    p = _walk_params(scan, lat, σ, kind, boxes, trackers, 1, 1)
    L = min(M, _walk_groupsize(b, Val(M), p, f, g, args))
    return SiteWalk(scan, lat, σ, kind, boxes, trackers, L, M; rule, groups)
end

"""
    SiteWalk(scan, lattice, ownership, kind, boxes, trackers, lanes; rule, groups)

The site walk with `lanes` work items per workgroup (tests run several on every backend;
`lanes` must not exceed the kernels' limit).
"""
function SiteWalk(
        scan::AllocationScan, lat::Lattice, σ, kind, boxes, trackers, L::Integer;
        rule = nothing, groups = nothing
    )
    return SiteWalk(scan, lat, σ, kind, boxes, trackers, Int(L), Int(L); rule, groups)
end

function SiteWalk(
        scan::AllocationScan, lat::Lattice, σ, kind, boxes, trackers, L::Int, M::Int;
        rule = nothing, groups = nothing
    )
    _walk_check(scan, lat, σ, kind, boxes, trackers)
    1 <= L <= M || throw(ArgumentError("lanes must be in 1:$M, got $L"))
    b = scan.backend
    k1, k2, k3 = _walk_sizes!(b, L), _walk_spine!(b, L), _walk_offsets!(b, L)
    k4, k5, k6 = _walk_pass1!(b, L), _walk_pass2!(b, L), _walk_fold!(b, L)
    G = if isnothing(groups)
        _walk_concurrent(b, k4, L, scan, lat, σ, kind, boxes, trackers, rule)
    else
        Int(groups)
    end
    G >= 1 || throw(ArgumentError("groups must be at least 1, got $G"))
    p = _walk_params(scan, lat, σ, kind, boxes, trackers, L, G)
    return SiteWalk(
        b, scan.capacity, L, Int(p.G), Int(p.tiles), Val(M), p,
        KernelAbstractions.argconvert(k1, p), k1, k2, k3, k4, k5, k6
    )
end

"""The concurrent workgroups for pass 1 compiled with the walk's argument types and the
rule (the keep rule without one)."""
function _walk_concurrent(b, k, L, scan, lat, σ, kind, boxes, trackers, rule)
    f, g, args = something(rule, (_walk_keep_event, _walk_keep_site, nothing))
    p = _walk_params(scan, lat, σ, kind, boxes, trackers, L, 1)
    return _concurrent_groups(b, k, L, p, f, g, args)
end

function _walk_check(scan, lat::Lattice{N}, σ, kind, boxes, trackers) where {N}
    cap = scan.capacity
    nsites(lat) < typemax(Int32) || throw(
        ArgumentError("the site walk needs fewer than $(typemax(Int32)) sites")
    )
    length(σ) == nsites(lat) ||
        throw(DimensionMismatch("the ownership must hold the lattice's sites"))
    length(kind) == cap || throw(DimensionMismatch("kind must hold the capacity"))
    all(a -> size(a) == (N, cap), (boxes.ref, boxes.lo, boxes.hi)) ||
        throw(DimensionMismatch("the boxes must be $N × capacity"))
    eltype(σ) === Int32 || throw(ArgumentError("the ownership must hold Int32"))
    t = trackers
    length(t.volume) == cap && size(t.anchor) == (N, cap) && size(t.m1) == (N, cap) &&
        size(t.m2) == (npairs(N), cap) ||
        throw(DimensionMismatch("volume and moments must hold the capacity"))
    foreach(_walk_contacts(t)) do x
        length(x.count) == cap ||
            throw(DimensionMismatch("a contact count must hold the capacity"))
        x.relation isa Relation{N} ||
            throw(ArgumentError("a contact count needs a resolved relation"))
        is_symmetric(x.relation) ||
            throw(ArgumentError("a contact count needs a symmetric relation"))
        x.relation.weights === nothing ||
            throw(ArgumentError("a contact count needs an unweighted relation"))
    end
    foreach(_walk_sums(t)) do x
        length(x.sum) == cap && length(x.values) == nsites(lat) ||
            throw(DimensionMismatch("a site sum must hold the capacity and the sites"))
    end
    return nothing
end

_walk_contacts(t) = haskey(t, :contacts) ? t.contacts : ()
_walk_sums(t) = haskey(t, :sums) ? t.sums : ()

"""
The contact counts grouped by relation: `(; relation, counts, masks, row)` per relation,
with the counts that use it, their kind masks and the partial row before the group's
first (the counts of a group share one visit of each neighbor).
"""
function _walk_groups(contacts)
    rels, members = [], Vector{Any}[]
    for x in contacts
        i = findfirst(==(x.relation), rels)
        i === nothing ? (push!(rels, x.relation); push!(members, Any[x])) :
            push!(members[i], x)
    end
    rows = cumsum([0; length.(members)])
    return Tuple(
        (;
            relation = rels[i], counts = Tuple(x.count for x in members[i]),
            masks = Tuple(UInt64(x.mask) for x in members[i]), row = Int32(rows[i]),
        ) for i in eachindex(rels)
    )
end

"""The kernels' arguments with `L` lanes per workgroup and `G` workgroups: the scan's
results, the state, the trackers and the walk's buffers, each built once."""
function _walk_params(scan, lat::Lattice{N}, σ, kind, boxes, trackers, L, G) where {N}
    b = scan.backend
    z(T, dims...) = KernelAbstractions.zeros(b, T, dims...)
    cap = scan.capacity
    K = _scan_per_lane(cap, L)
    tiles = cld(cap, L * K)
    slots = cap + G
    contacts = _walk_groups(_walk_contacts(trackers))
    nc = length(_walk_contacts(trackers))
    sums = map(x -> (; x.sum, x.values), _walk_sums(trackers))
    TM = eltype(trackers.m1)
    return (;
        # the scan's results
        list = scan.list, first = scan.first, free = scan.free,
        proceed = scan.proceed_words, stotals = scan.totals,
        # the state
        lat, σ, kind, boxes = (; boxes.ref, boxes.lo, boxes.hi),
        volume = trackers.volume, anchor = trackers.anchor, m1 = trackers.m1,
        m2 = trackers.m2, contacts, sums,
        # the walk's buffers
        event_of = z(Int32, cap), off = z(Int32, cap + 1), tsum = z(Int32, tiles),
        texc = z(Int32, tiles), wtot = z(Int32, _WALK_TOTALS),
        pint = z(Int32, 1 + 2 * nc, slots), nc,
        pmom = z(TM, N + npairs(N), slots),
        psum = map(x -> z(eltype(x.sum), slots), sums), gsz = z(Int32, 1),
        # sizes
        L = Int(L), K = Int(K), tiles = Int(tiles), Ks = cld(tiles, L),
        steps = _scan_steps(L), G = Int(G), W = Int(L),
    )
end

"""
    _walk_groupsize(backend, Val(M), params, f, g, args) -> Int

The fewest work items per workgroup that the backend picks for the six kernels of the
walk, launched over `M` items with the workgroup left open, the passes with the rule's `f`,
`g` and `args` inlined (`_kernel_groupsize` of the scan, for the walk). The launches see
no event and no tile, so they read and store nothing but the workgroup size.
"""
function _walk_groupsize(b, V::Val{M}, p, f::F, g::G, args) where {M, F, G}
    q = merge(
        p, (;
            stotals = KernelAbstractions.zeros(b, Int32, _ALLOC_TOTALS),
            wtot = KernelAbstractions.zeros(b, Int32, _WALK_TOTALS), tiles = 0,
        )
    )
    probe(h::H) where {H} = (fill!(q.gsz, Int32(0)); h(); Int(only(_host_copy(q.gsz))))
    return min(
        probe(() -> _walk_sizes!(b)(q, V; ndrange = M)),
        probe(() -> _walk_spine!(b)(q, V; ndrange = M)),
        probe(() -> _walk_offsets!(b)(q, V; ndrange = M)),
        probe(() -> _walk_pass1!(b)(q, f, g, args; ndrange = M)),
        probe(() -> _walk_pass2!(b)(q, f, g, args; ndrange = M)),
        probe(() -> _walk_fold!(b)(q; ndrange = M)),
    )
end

# the probe's rule: no event moves a site
@inline _walk_keep_event(args, c, k, d) = c
@inline _walk_keep_site(e, i, x) = (e, Int32(0))

"""
    walk_args(w::SiteWalk, args)

`args` in the device form that the walk's kernels take, converted once (see
[`allocation_args`](@ref)). Keep `args` alive while the result is used.
"""
walk_args(w::SiteWalk, args) = KernelAbstractions.argconvert(w.pass1!, args)

"""
    site_walk!(w::SiteWalk, f, g, args)

Enqueue the site walk of the round that `w`'s scan has just allocated (no wait): the
regions, pass 1, pass 2 and the fold. `f(args, c, k, d)` gives the event data `e` of
event cell `c` at list position `k` with daughter `d` (the free slot it takes, 0 without
daughters); `g(e, i, x)` gives the new owner and kind `(n, κ)` of site `i` (coordinates
`x`) owned by `c` (the medium, `n = 0`, takes kind 0 whatever `κ`). Both are device code,
pure within the round: they must not read the ownership or the contact counts of third
cells (including cells whose event waits), which the passes write. The volume, moments,
anchors, site sums and the listed cells' contact counts change only in the fold, after
both passes, so `f` may read them (for example the centroid of a division plane). An event
with a daughter may move sites only to it, one without only to the medium.

After a valid round (`w.buffers.wtot[2] == 0`):
- every site of a listed event cell in its box holds `g`'s new owner;
- the volume, moments (`m1`, `m2` about the anchor, recentered as in `geometry.jl`) and
  site sums of every event cell and daughter, and every contact count, equal a recount
  from the new ownership with the new kinds (`g`'s kinds; the walk does not write the
  kind column). A daughter takes its parent's anchor before recentering; its trackers are
  set, not added, so a free slot's stale values do not matter. A daughter that receives
  no site ends with volume 0 and zero moments, contact counts and site sums: the next
  round's producer, which recomputes the free slots from the volume, sees its slot free;
- the integer results do not depend on the backend's scheduling. On the CPU the float site
  sums repeat bitwise for the same settings (a fixed reduction order for a given `groups`,
  by default the thread count); they may differ in the last bits between thread counts.

The round is invalid (status 1) when the scan's status is set, when the region sizes add
up to `typemax(Int32)` or more (the walk then visits nothing and writes nothing), or when
a moved site breaks the daughter rule. In the last case pass 1 has already added the
contact deltas of third cells; pass 2 writes nothing, the fold only clears the walk's
partial slots (so the next round on `w` starts clean), and the state must be rebuilt.
"""
function site_walk!(w::SiteWalk, f::F, g::G, args) where {F, G}
    _walk_regions_launch!(w)
    _walk_pass1_launch!(w, f, g, args)
    _walk_pass2_launch!(w, f, g, args)
    _walk_fold_launch!(w)
    return nothing
end

"""The three launches of the regions (also timed alone by the benchmark)."""
function _walk_regions_launch!(w::SiteWalk)
    n = w.tiles * w.lanes
    w.sizes!(w.params, w.bound; ndrange = n)
    w.spine!(w.params, w.bound; ndrange = w.lanes)
    w.offsets!(w.params, w.bound; ndrange = n)
    return nothing
end

"""Pass 1 of the walk alone (the benchmark times it)."""
function _walk_pass1_launch!(w::SiteWalk, f::F, g::G, args) where {F, G}
    w.pass1!(w.params, f, g, args; ndrange = w.chunks * w.lanes)
    return nothing
end

"""Pass 2 of the walk alone (the benchmark times it)."""
function _walk_pass2_launch!(w::SiteWalk, f::F, g::G, args) where {F, G}
    w.pass2!(w.params, f, g, args; ndrange = w.chunks * w.lanes)
    return nothing
end

"""The fold alone (the benchmark times it)."""
function _walk_fold_launch!(w::SiteWalk)
    w.fold!(w.params; ndrange = w.chunks * w.lanes)
    return nothing
end

# ---------------------------------------------------------------------------------------
# Leaf primitives

"""The events of the round: the scan's listed events, 0 when its status is set."""
@inline function _walk_events(p)
    # bounds: the scan's totals have 7 entries
    ok = @inbounds(p.stotals[_ALLOC_STATUS]) == Int32(0)
    return ifelse(ok, Int(@inbounds p.stotals[_ALLOC_LISTED]), 0)
end

"""The daughter of list entry `k` (the free slot it takes), 0 for an event without
daughters (the list's first run)."""
@inline function _walk_daughter(p, k)
    # bounds: totals has 7 entries; a listed event with daughters has first[k] + 1 ≤ the
    # daughters allocated ≤ the free slots listed, ≤ the capacity
    z = @inbounds p.stotals[_ALLOC_NO_DAUGHTERS]
    return k > z ? @inbounds(p.free[@inbounds(p.first[k]) + 1]) : Int32(0)
end

"""The new owner and kind `(n, κ)` that `g` gives, as `Int32`: the medium (`n = 0`) has
kind 0 whatever `κ`, so a rule cannot change the medium's counts."""
@inline function _walk_new(nk)
    n = nk[1] % Int32
    return n, ifelse(n == Int32(0), Int32(0), nk[2] % Int32)
end

"""Whether the round is valid so far (pass 2 and the fold write only then)."""
@inline _walk_valid(p) = @inbounds(p.wtot[_WALK_STATUS]) == Int32(0)

"""
    _walk_region(boxes, c, lattice) -> NTuple{N, (first, length, axis length)}

The region of cell `c`'s box, per axis: the first coordinate, the number of coordinates
and the axis length. On a periodic axis the coordinates wrap past the axis length once
(an offset range of at least the axis length is the whole axis); on a closed axis the box
is cut to the lattice. An empty box has length 0 on every axis.
"""
@inline function _walk_region(b, c, lat::Lattice{N}) where {N}
    # bounds: c ≤ the capacity columns, k ≤ N rows of the box arrays
    empty = @inbounds(b.lo[1, c]) > @inbounds(b.hi[1, c])
    return ntuple(Val(N)) do k
        E = lat.dims[k]
        lo = Int(@inbounds b.lo[k, c])
        hi = Int(@inbounds b.hi[k, c])
        r = Int(@inbounds b.ref[k, c])
        if empty
            (1, 0, E)
        elseif lat.periodic[k]
            span = hi - lo + 1
            span >= E ? (1, E, E) : (mod1(r + lo, E), span, E)
        else
            a = max(1, r + lo)
            (a, max(0, min(E, r + hi) - a + 1), E)
        end
    end
end

@inline _walk_region_size(reg::NTuple{N}) where {N} = prod(ntuple(k -> reg[k][2], Val(N)))

"""The offsets of point `r` (0-based) of a region, per axis (the first axis fastest)."""
@inline function _walk_decode(reg::NTuple{N}, r::Int) where {N}
    return ntuple(Val(N)) do k
        stride = prod(ntuple(m -> m < k ? reg[m][2] : 1, Val(N)))
        rem(div(r, stride), reg[k][2])
    end
end

"""The offsets of the next point (an odometer: axis `k` steps when every axis before it
is at its last offset)."""
@inline function _walk_next(o::NTuple{N, Int}, reg::NTuple{N}) where {N}
    return ntuple(Val(N)) do k
        carry = all(ntuple(m -> m >= k || o[m] == reg[m][2] - 1, Val(N)))
        v = o[k] + carry
        ifelse(v == reg[k][2], 0, v)
    end
end

"""The coordinates of the region point with offsets `o`."""
@inline function _walk_coords(o::NTuple{N, Int}, reg::NTuple{N}) where {N}
    return ntuple(Val(N)) do k
        x = reg[k][1] + o[k]
        ifelse(x > reg[k][3], x - reg[k][3], x)
    end
end

"""The last position `k ≤ m` with `off[k] ≤ it`, by binary search (`off[1] = 0`)."""
@inline function _walk_search(off, m, it)
    lo, hi = 1, m
    while lo < hi
        mid = (lo + hi + 1) >> 1
        # bounds: 1 ≤ mid ≤ m ≤ the capacity < the length of off
        if Int(@inbounds off[mid]) <= it
            lo = mid
        else
            hi = mid - 1
        end
    end
    return lo
end

"""The axes `(d, e)`, `d ≤ e`, of moment pair `q` (the inverse of `_pair`)."""
@inline function _pair_axes(::Val{N}, q) where {N}
    d, r = 1, q
    while r > N - d + 1
        r -= N - d + 1
        d += 1
    end
    return d, d + r - 1
end

# ---------------------------------------------------------------------------------------
# Regions: the region sizes, their exclusive scan and each event cell's list position

"""Lane `t` of tile `g`: each of its list entries `k ≤ m` records its cell's list position
and stores its region size in `off[k + 1]`; returns the lane's sum (saturating)."""
@inline function _walk_lane_sizes!(p, g, t)
    s = Int32(0)
    for k in _lane_slots(g, t, p.K, _walk_events(p), p.L)
        c = @inbounds p.list[k]
        @inbounds p.event_of[c] = k % Int32
        # a region holds at most the lattice's sites, fewer than typemax(Int32)
        z = _walk_region_size(_walk_region(p.boxes, c, p.lat)) % Int32
        @inbounds p.off[k + 1] = z
        s = _sat(s, z)
    end
    return s
end

"""
Region pass 1, one workgroup of `L` lanes per tile of `L·K` list entries: the region sizes
and each tile's sum (`tsum`).
"""
@kernel function _walk_sizes!(p, ::Val{M}) where {M}
    lds = @localmem Int32 (M, 1, 2)
    g = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(p.gsz, g, t, prod(@groupsize()))
    _lds_set!(lds, t, 1, (_walk_lane_sizes!(p, g, t),))
    @synchronize
    for k in 1:p.steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k, Val(1))
        @synchronize
    end
    gz = @index(Group, Linear)
    if @index(Local, Linear) == 1 && gz <= p.tiles
        @inbounds p.tsum[gz] = _lane_total(lds, p.steps, p.L, Val(1))[1]
    end
end

"""The totals of the regions: the items `S` (0 when the round is invalid), the status,
and `off[1] = 0`."""
@inline function _walk_totals_set!(p, S)
    # bounds: the scan's totals have 7 entries, wtot 2, off at least 1
    bad = (S == typemax(Int32)) | (@inbounds(p.stotals[_ALLOC_STATUS]) != Int32(0))
    @inbounds p.wtot[_WALK_ITEMS] = ifelse(bad, Int32(0), S)
    @inbounds p.wtot[_WALK_STATUS] = Int32(bad)
    @inbounds p.off[1] = Int32(0)
    return nothing
end

"""
Region pass 2, one workgroup: the exclusive scan of the tile sums (`texc`), the total `S`
and the status (the scan's status, or `S` saturated at `typemax(Int32)`).
"""
@kernel function _walk_spine!(p, ::Val{M}) where {M}
    lds = @localmem Int32 (M, 1, 2)
    t = @index(Local, Linear)
    _groupsize_set!(p.gsz, 1, t, prod(@groupsize()))
    s = Int32(0)
    for j in _lane_slots(1, t, p.Ks, p.tiles, p.L)
        s = _sat(s, @inbounds p.tsum[j])
    end
    _lds_set!(lds, t, 1, (s,))
    @synchronize
    for k in 1:p.steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k, Val(1))
        @synchronize
    end
    tz = @index(Local, Linear)
    run = _lane_prefix(lds, tz, p.steps, Val(1))[1]
    for j in _lane_slots(1, tz, p.Ks, p.tiles, p.L)
        @inbounds p.texc[j] = run
        run = _sat(run, @inbounds p.tsum[j])
    end
    tz == 1 && _walk_totals_set!(p, _lane_total(lds, p.steps, p.L, Val(1))[1])
end

"""Lane `t`'s sum of the region sizes of its entries of tile `g` (stored in `off`)."""
@inline function _walk_lane_sum(p, g, t)
    s = Int32(0)
    for k in _lane_slots(g, t, p.K, _walk_events(p), p.L)
        s = _sat(s, @inbounds p.off[k + 1])
    end
    return s
end

"""Lane `t` of tile `g` replaces the sizes of its entries by their inclusive prefixes:
`off[k + 1]` becomes the first item after event `k`."""
@inline function _walk_lane_offsets!(p, lds, g, t)
    g <= p.tiles || return nothing
    run = _sat(@inbounds(p.texc[g]), _lane_prefix(lds, t, p.steps, Val(1))[1])
    for k in _lane_slots(g, t, p.K, _walk_events(p), p.L)
        run = _sat(run, @inbounds p.off[k + 1])
        @inbounds p.off[k + 1] = run
    end
    return nothing
end

"""
Region pass 3, one workgroup per tile: the first item of every event, `off[k]`, and
`off[m + 1] = S`.
"""
@kernel function _walk_offsets!(p, ::Val{M}) where {M}
    lds = @localmem Int32 (M, 1, 2)
    g = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(p.gsz, g, t, prod(@groupsize()))
    _lds_set!(lds, t, 1, (_walk_lane_sum(p, g, t),))
    @synchronize
    for k in 1:p.steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k, Val(1))
        @synchronize
    end
    _walk_lane_offsets!(p, lds, @index(Group, Linear), @index(Local, Linear))
end

# ---------------------------------------------------------------------------------------
# The walk: a lane's items, event by event

struct _Pass1 end
struct _Pass2 end

"""
Lane `t` of workgroup `wg`: its items of the round, from one binary search for the first;
calls `_walk_event!` on each event's run of them.
"""
@inline function _walk_chunk!(op::O, p, f::F, g::G, args, wg, t) where {O, F, G}
    S = Int(@inbounds p.wtot[_WALK_ITEMS])
    S > 0 || return nothing
    (O === _Pass2) && !_walk_valid(p) && return nothing
    Q = cld(S, p.G)
    V = cld(Q, p.W)
    lo = (wg - 1) * Q + (t - 1) * V
    hi = min(lo + V, wg * Q, S)
    lo < hi || return nothing
    k = _walk_search(p.off, _walk_events(p), lo)
    it = lo
    while it < hi
        # bounds: k ≤ m, since it < hi ≤ S = off[m + 1]
        base = Int(@inbounds p.off[k])
        r0, r1 = it - base, min(hi - base, Int(@inbounds p.off[k + 1]) - base)
        r1 > r0 && _walk_event!(op, p, f, g, args, k, wg, r0, r1)
        it = base + max(r0, r1)
        k += 1
    end
    return nothing
end

"""Items `r0` to `r1 - 1` of event `k`'s region (pass 2: the writes)."""
@inline function _walk_event!(::_Pass2, p, f::F, g::G, args, k, wg, r0, r1) where {F, G}
    c = @inbounds p.list[k]
    e = f(args, c, k, _walk_daughter(p, k))
    reg = _walk_region(p.boxes, c, p.lat)
    o = _walk_decode(reg, r0)
    for _ in r0:(r1 - 1)
        x = _walk_coords(o, reg)
        i = linear_index(p.lat, x)
        if @inbounds(p.σ[i]) == c
            n = first(@inline g(e, i, x)) % Int32
            n != c && (@inbounds p.σ[i] = n)
        end
        o = _walk_next(o, reg)
    end
    return nothing
end

"""The zero deltas of a run."""
@inline function _walk_zero(p, ::Lattice{N}) where {N}
    TM = eltype(p.pmom)
    dc = map(_ZeroCounts(), p.contacts)
    return (;
        moved = Int32(0), m1 = ntuple(_ -> zero(TM), Val(N)),
        m2 = ntuple(_ -> zero(TM), Val(npairs(N))), dc, dt = dc,
        sums = map(_ZeroOf(), p.psum),
    )
end
struct _ZeroOf end
@inline (::_ZeroOf)(a) = zero(eltype(a))
struct _ZeroCounts end
@inline (::_ZeroCounts)(grp) = map(_ -> Int32(0), grp.masks)
struct _AddFirst end
@inline (::_AddFirst)(a, r) = map(+, a, r[1])
struct _AddSecond end
@inline (::_AddSecond)(a, r) = map(+, a, r[2])

"""Items `r0` to `r1 - 1` of event `k`'s region (pass 1: the deltas), added once to the
event's slot of workgroup `wg`."""
@inline function _walk_event!(::_Pass1, p, f::F, g::G, args, k, wg, r0, r1) where {F, G}
    N = ndims(p.lat)
    c = @inbounds p.list[k]
    d = _walk_daughter(p, k)
    e = f(args, c, k, d)
    a = anchor((; p.anchor), c, Val(N))
    ev = (; c, d, kc = _owner_kind(p.kind, c), a)
    reg = _walk_region(p.boxes, c, p.lat)
    o = _walk_decode(reg, r0)
    acc = _walk_zero(p, p.lat)
    for _ in r0:(r1 - 1)
        x = _walk_coords(o, reg)
        i = linear_index(p.lat, x)
        if @inbounds(p.σ[i]) == c
            acc = _walk_site(p, f, g, args, e, ev, i, x, acc)
        end
        o = _walk_next(o, reg)
    end
    _walk_flush!(p, acc, k + wg - 1)
    return nothing
end

"""The deltas of site `i` (coordinates `x`) of event cell `ev.c`, added to `acc`."""
@inline function _walk_site(p, f::F, g::G, args, e, ev, i, x, acc) where {F, G}
    N = ndims(p.lat)
    n, kn = _walk_new(@inline g(e, i, x))
    mv = n != ev.c
    # bounds: wtot has 2 entries
    (mv & (n != ev.d)) && (@inbounds p.wtot[_WALK_STATUS] = Int32(1))
    δ = min_image(p.lat, x, ev.a)
    TM = eltype(p.pmom)
    m1 = ntuple(q -> acc.m1[q] + ifelse(mv, δ[q] % TM, zero(TM)), Val(N))
    m2 = ntuple(Val(npairs(N))) do q
        u, v = _pair_axes(Val(N), q)
        acc.m2[q] + ifelse(mv, (δ[u] * δ[v]) % TM, zero(TM))
    end
    nb = _WalkNeighbors(p, f, g, args, e, ev.c, n, ev.kc, kn, x, i)
    cs = map(nb, p.contacts)
    sums = map(_SiteValue(i, mv), p.sums, acc.sums)
    return (;
        moved = acc.moved + Int32(mv), m1, m2,
        dc = map(_AddFirst(), acc.dc, cs), dt = map(_AddSecond(), acc.dt, cs), sums,
    )
end

struct _SiteValue
    i::Int
    moved::Bool
end
@inline function (v::_SiteValue)(s, acc)
    # bounds: i ≤ the sites, the length of the values
    return acc + ifelse(v.moved, convert(typeof(acc), @inbounds s.values[v.i]), zero(acc))
end

"""
The neighbors of a touched site `x` (old owner `c` of kind `kc`, new owner `n` of kind
`kn`), for the contact counts of one relation: the change of the pairs `(x, y)`, as the
deltas of `c` and of the daughter per count, and the change of each pair `(y, x)` with `y`
untouched, added to `y`'s owner at once (atomic). Each neighbor's label is found once for
all the counts of the relation.
"""
struct _WalkNeighbors{P, F, G, A, E, X}
    p::P
    f::F
    g::G
    args::A
    e::E
    c::Int32
    n::Int32
    kc::Int32
    kn::Int32
    x::X
    i::Int
end

@inline function (w::_WalkNeighbors)(grp)
    z = map(_ -> Int32(0), grp.masks)
    # one geometric branch per site: interior sites take their neighbors as `x + offset`
    return fold_neighbors(_WalkPair(w, grp), (z, z), w.p.lat, w.x, w.i, grp.relation)
end

"""The pair `(x, y)` of a touched site `x` and its neighbor `y` (linear index `s`) for one
relation's counts: adds the pair's deltas to `acc = (dc, dt)`."""
struct _WalkPair{W, R}
    w::W
    grp::R
end
@inline function (v::_WalkPair)(acc, k, y, s)
    w, grp = v.w, v.grp
    dc, dt = acc
    # bounds: fold_neighbors passes linear indices of sites, ≤ the length of σ
    q = @inbounds w.p.σ[s]
    qn, kqo, kqn, touched = _walk_label(w, q, s, y)
    h = _WalkEdge(q, qn, kqo, kqn, w.c, w.n, w.kc, w.kn)
    r = map(h, grp.masks)
    dc = map(_AddFirst(), dc, r)
    dt = map(_AddSecond(), dt, r)
    (!touched & (q != Int32(0))) && map(_WalkReverse(h), grp.counts, grp.masks)
    return (dc, dt)
end

"""One edge `(x, y)` of a touched site `x`: the owners and kinds of both ends, before and
after the round."""
struct _WalkEdge
    q::Int32
    qn::Int32
    kqo::Int32
    kqn::Int32
    c::Int32
    n::Int32
    kc::Int32
    kn::Int32
end

"""The edge's change for one kind mask: `(δ of c, δ of the daughter)`."""
@inline function (h::_WalkEdge)(mask)
    old = ifelse(h.q != h.c, _kind_bit(mask, h.kqo), Int32(0))
    new = ifelse(h.n != h.qn, _kind_bit(mask, h.kqn), Int32(0))
    dc = ifelse(h.n == h.c, new, Int32(0)) - old
    dt = ifelse((h.n != h.c) & (h.n != Int32(0)), new, Int32(0))
    return (dc, dt)
end

"""The change of the reverse edge `(y, x)`, `y` untouched, added to its owner's count."""
struct _WalkReverse
    h::_WalkEdge
end
@inline function (r::_WalkReverse)(count, mask)
    h = r.h
    δ = ifelse(h.q != h.n, _kind_bit(mask, h.kn), Int32(0)) - _kind_bit(mask, h.kc)
    # bounds: q is an owner from the ownership, ≤ the capacity = length(count)
    δ != Int32(0) && Atomix.@atomic count[h.q] += δ % eltype(count)
    return nothing
end

"""The old kind, new owner, new kind and whether the event of the owner `q` of neighbor
`s` (coordinates `y`) proceeds: `(new owner, old kind, new kind, touched)`."""
@inline function _walk_label(w::_WalkNeighbors, q, s, y)
    p = w.p
    if q == w.c
        n, kn = _walk_new(@inline w.g(w.e, s, y))
        return n, w.kc, kn, true
    elseif q == Int32(0)
        return Int32(0), Int32(0), Int32(0), false
    elseif _alloc_proceeds(p.proceed, q)
        # bounds: q's event proceeds, so it is listed and event_of[q] ≤ m
        k = Int(@inbounds p.event_of[q])
        n, kn = _walk_new(w.g(w.f(w.args, q, k, _walk_daughter(p, k)), s, y))
        return n, _owner_kind(p.kind, q), kn, true
    else
        kq = _owner_kind(p.kind, q)
        return q, kq, kq, false
    end
end

"""Add a run's deltas to slot `j` (atomic: several lanes of a device workgroup share it)."""
@inline function _walk_flush!(p, acc, j)
    N = ndims(p.lat)
    pint, pmom = p.pint, p.pmom
    # bounds: j ≤ capacity + G columns; rows 1 + 2nc of pint and N + npairs(N) of pmom
    acc.moved != 0 && Atomix.@atomic pint[1, j] += acc.moved
    map(_FlushCounts(pint, j, p.nc), p.contacts, acc.dc, acc.dt)
    for q in 1:N
        v = acc.m1[q]
        v != 0 && Atomix.@atomic pmom[q, j] += v
    end
    for q in 1:npairs(N)
        v = acc.m2[q]
        v != 0 && Atomix.@atomic pmom[N + q, j] += v
    end
    map(_FlushSum(j), p.psum, acc.sums)
    return nothing
end

"""Add the contact deltas of one relation's counts to slot `j`: count `q` of a group has
rows `1 + row + q` (its event cell) and `1 + nc + row + q` (its daughter)."""
struct _FlushCounts{A}
    pint::A
    j::Int
    nc::Int
end
@inline function (f::_FlushCounts)(grp, dc, dt)
    pint, j = f.pint, f.j
    for q in 1:length(dc)
        a, b = 1 + Int(grp.row) + q, 1 + f.nc + Int(grp.row) + q
        # bounds: a, b ≤ 1 + 2nc rows of pint; j ≤ its columns
        dc[q] != 0 && Atomix.@atomic pint[a, j] += dc[q]
        dt[q] != 0 && Atomix.@atomic pint[b, j] += dt[q]
    end
    return nothing
end

struct _FlushSum
    j::Int
end
@inline function (f::_FlushSum)(a, v)
    # bounds: j ≤ capacity + G = length(a)
    v != zero(v) && Atomix.@atomic a[f.j] += v
    return nothing
end

"""
Pass 1, `G` workgroups of `W` lanes: each lane's items read the unmodified ownership and
add the round's exact deltas (see the file header).
"""
@kernel function _walk_pass1!(p, f::F, g::G, args) where {F, G}
    wg = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(p.gsz, wg, t, prod(@groupsize()))
    _walk_chunk!(_Pass1(), p, f, g, args, wg, t)
end

"""Pass 2, the same items as pass 1: the new owners, written when the round is valid."""
@kernel function _walk_pass2!(p, f::F, g::G, args) where {F, G}
    wg = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(p.gsz, wg, t, prod(@groupsize()))
    _walk_chunk!(_Pass2(), p, f, g, args, wg, t)
end

# ---------------------------------------------------------------------------------------
# Fold: each event's partials by a fixed tree into its cell's and daughter's trackers

"""Column `i` of the slot arrays added into column `j`, then cleared."""
@inline function _walk_slot_merge!(p, j, i)
    N = ndims(p.lat)
    # bounds: i, j ≤ m + G - 1 < the columns of the slot arrays (file header); pint has
    # 1 + 2nc rows, pmom N + npairs(N)
    for q in 1:(1 + 2 * p.nc)
        @inbounds p.pint[q, j] += p.pint[q, i]
    end
    for q in 1:(N + npairs(N))
        @inbounds p.pmom[q, j] += p.pmom[q, i]
    end
    map(_SlotMerge(j, i), p.psum)
    _walk_slot_clear!(p, i)
    return nothing
end

"""Column `j` of the slot arrays set to zero."""
@inline function _walk_slot_clear!(p, j)
    N = ndims(p.lat)
    # bounds: as in `_walk_slot_merge!`
    for q in 1:(1 + 2 * p.nc)
        @inbounds p.pint[q, j] = Int32(0)
    end
    for q in 1:(N + npairs(N))
        @inbounds p.pmom[q, j] = zero(eltype(p.pmom))
    end
    map(_SlotClear(j), p.psum)
    return nothing
end

"""`acc` plus the partials of slot `j`."""
@inline function _walk_slot_add(p, acc, j)
    N = ndims(p.lat)
    # bounds: j ≤ m + G - 1 < the columns of the slot arrays (file header); rows as in
    # `_walk_flush!`
    return (;
        moved = acc.moved + @inbounds(p.pint[1, j]),
        m1 = ntuple(q -> acc.m1[q] + @inbounds(p.pmom[q, j]), Val(N)),
        m2 = ntuple(q -> acc.m2[q] + @inbounds(p.pmom[N + q, j]), Val(npairs(N))),
        dc = map(_SlotCounts(p.pint, j, 1), p.contacts, acc.dc),
        dt = map(_SlotCounts(p.pint, j, 1 + p.nc), p.contacts, acc.dt),
        sums = map(_SlotAdd(j), p.psum, acc.sums),
    )
end

"""A group's counts plus their partials in slot `j` (rows `base + row + q`)."""
struct _SlotCounts{A}
    pint::A
    j::Int
    base::Int
end
@inline function (s::_SlotCounts)(grp, a::NTuple{K, Int32}) where {K}
    # bounds: base + row + q ≤ 1 + 2nc rows of pint; j ≤ its columns
    return ntuple(q -> a[q] + @inbounds(s.pint[s.base + Int(grp.row) + q, s.j]), Val(K))
end

struct _SlotAdd
    j::Int
end
# bounds: j ≤ capacity + G = length(a)
@inline (s::_SlotAdd)(a, v) = v + @inbounds(a[s.j])
struct _SlotClear
    j::Int
end
struct _SlotMerge
    j::Int
    i::Int
end
@inline function (s::_SlotMerge)(a)
    # bounds: i, j ≤ capacity + G = length(a)
    @inbounds a[s.j] += a[s.i]
    return nothing
end
@inline function (s::_SlotClear)(a)
    # bounds: j ≤ capacity + G = length(a)
    @inbounds a[s.j] = zero(eltype(a))
    return nothing
end

"""Event `k`'s deltas `acc` into the trackers of its cell `c` and its daughter `d`: `c`'s
are added, `d`'s set (with `c`'s anchor), then both are recentered."""
@inline function _walk_fold_event!(p, k, acc)
    N = ndims(p.lat)
    c = @inbounds p.list[k]
    d = _walk_daughter(p, k)
    V = eltype(p.volume)
    # bounds: c, d ≤ the capacity, the columns of every tracker; rows ≤ N, npairs(N)
    Vc = @inbounds(p.volume[c]) - acc.moved % V
    @inbounds p.volume[c] = Vc
    for q in 1:N
        @inbounds p.m1[q, c] -= acc.m1[q]
    end
    for q in 1:npairs(N)
        @inbounds p.m2[q, c] -= acc.m2[q]
    end
    map(_CountAdd(c), p.contacts, acc.dc)
    map(_SumSub(c), p.sums, acc.sums)
    if d > 0
        @inbounds p.volume[d] = acc.moved % V
        for q in 1:N
            @inbounds p.anchor[q, d] = p.anchor[q, c]
            @inbounds p.m1[q, d] = acc.m1[q]
        end
        for q in 1:npairs(N)
            @inbounds p.m2[q, d] = acc.m2[q]
        end
        map(_CountSet(d), p.contacts, acc.dt)
        map(_SumSet(d), p.sums, acc.sums)
    end
    cell = (; p.anchor, p.m1, p.m2)
    _recenter!(cell, p.lat, c, Vc)
    d > 0 && _recenter!(cell, p.lat, d, acc.moved % V)
    return nothing
end

# bounds of the four below: the cell c ≤ the capacity, the length of each column
struct _CountAdd
    c::Int32
end
@inline (f::_CountAdd)(grp, v) = (map(f, grp.counts, v); nothing)
@inline (f::_CountAdd)(t::AbstractVector, v) = (@inbounds t[f.c] += v % eltype(t); nothing)
struct _CountSet
    c::Int32
end
@inline (f::_CountSet)(grp, v) = (map(f, grp.counts, v); nothing)
@inline (f::_CountSet)(t::AbstractVector, v) = (@inbounds t[f.c] = v % eltype(t); nothing)
struct _SumSub
    c::Int32
end
@inline (f::_SumSub)(s, v) = (@inbounds s.sum[f.c] -= v; nothing)
struct _SumSet
    c::Int32
end
@inline (f::_SumSet)(s, v) = (@inbounds s.sum[f.c] = v; nothing)

"""
Event `k`'s partials reduced into its first slot by a fixed pairwise tree, then folded
into the trackers. Its partials are the `n` slots `j0, …, j0 + n - 1` of the chunks that
hold its items (`Q` items per chunk); at each level `h = 1, 2, 4, …` slot `j0 + a` takes
slot `j0 + a + h` for every `a` that is a multiple of `2h`.
"""
@inline function _walk_fold_event_tree!(p, k, Q)
    j0, n = _walk_event_slots(p, k, Q)
    h = 1
    while h < n
        a = 0
        while a + h < n
            _walk_slot_merge!(p, j0 + a, j0 + a + h)
            a += 2h
        end
        h *= 2
    end
    acc = _walk_zero(p, p.lat)
    if n > 0
        acc = _walk_slot_add(p, acc, j0)
        _walk_slot_clear!(p, j0)
    end
    _walk_fold_event!(p, k, acc)
    return nothing
end

"""The partial slots of event `k` (`Q` items per chunk): the first, `j0`, and their number
`n` (0 for an empty region), `j0, …, j0 + n - 1`."""
@inline function _walk_event_slots(p, k, Q)
    # bounds: k ≤ m, and off holds m + 1 entries
    b0, b1 = Int(@inbounds p.off[k]), Int(@inbounds p.off[k + 1])
    n = ifelse(b1 > b0, (b1 - 1) ÷ Q - b0 ÷ Q + 1, 0)
    return k + b0 ÷ Q, n
end

"""The partial slots of event `k` cleared, unread (a round that pass 1 made invalid)."""
@inline function _walk_event_clear!(p, k, Q)
    j0, n = _walk_event_slots(p, k, Q)
    for j in j0:(j0 + n - 1)
        _walk_slot_clear!(p, j)
    end
    return nothing
end

"""Lane `t` of workgroup `wg` folds the events `lane, lane + G·W, …` of the round when it
is valid. When pass 1 has made it invalid (it walked items: `S > 0`), the lane clears the
events' partial slots instead, so the next round does not read them."""
@inline function _walk_fold_lane!(p, wg, t)
    S = Int(@inbounds p.wtot[_WALK_ITEMS])
    m = ifelse(S > 0, _walk_events(p), 0)
    Q = ifelse(S > 0, cld(S, max(p.G, 1)), 1)
    ok = _walk_valid(p)
    n = p.G * p.W
    k = (wg - 1) * p.W + t
    while k <= m
        ok ? _walk_fold_event_tree!(p, k, Q) : _walk_event_clear!(p, k, Q)
        k += n
    end
    return nothing
end

"""
The fold, `G` workgroups of `W` lanes over the listed events, one lane per event: each
event's partials by a fixed tree into its cell's and its daughter's trackers.
"""
@kernel function _walk_fold!(p)
    wg = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(p.gsz, wg, t, prod(@groupsize()))
    _walk_fold_lane!(p, wg, t)
end
