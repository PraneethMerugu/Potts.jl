# The site walk of an event round: the sites each proceeding event cell owns, visited in a
# load-balanced walk of the cells' exact bounding boxes, in two passes, with the exact
# tracker deltas folded per cell afterwards. It runs after the allocation scan
# (`allocation_scan.jl`) and reads the scan's results on the device.
#
#   boxes    (one launch) the box pass reads the ownership once and gives each listed
#            event cell its exact box (in a round without events every lane walks no
#            site); see "Boxes" below
#   regions  (one launch, one workgroup) the box of each listed event cell gives its
#            region of sites, and each event cell records its list position
#            (`event_of`); an exclusive scan of the region sizes gives each event's first
#            item `off[k]`. The events walked are the longest prefix of the list whose
#            regions add up to fewer than `items` items (by default the largest value of
#            the site index type, `site_index_type`); the rest wait for the next round, as
#            events whose daughters do not fit. A single region always fits (a lattice has
#            fewer sites). `S = off[m′ + 1]` for the `m′`
#            events walked. The sizes cannot join the box pass: a box is final only when
#            every workgroup of the box pass has added to it, and a launch ends the only
#            barrier across workgroups
#   pass 1   (one launch) a grid of `G` workgroups of `W` lanes, `G` the workgroups the
#            backend runs at once (`_concurrent_groups`); workgroup `w` takes
#            the items `(w - 1)·Q` to `w·Q - 1` (`Q = ⌈S / G⌉`), and each lane
#            `⌈Q / W⌉` consecutive items of them. A lane finds the event of its first
#            item by one binary search over `off`, then walks its items in order with an
#            odometer over the region's axes (no division per item). It reads only the
#            unmodified lattice and adds the exact deltas of the round's changes
#            (below).
#   pass 2   (one launch) the same walk writes the new owners
#   label    (four launches, only with `pieces`) the connected components of the event
#            cells and their targets over the same items, from the new owners
#   fold     (one launch) the lanes of a workgroup reduce the partials of its events by a
#            fixed pairwise tree, one level at a time; then one lane per event updates
#            the trackers of its cell and of its daughter and empties the cell's box
#   join     (one launch, only with record targets) one lane per add target sorts the
#            events that add to it into list order and adds their partials in that order.
#            A target's join is serial: for `m` events the sort takes about
#            `2·m·log2(m)` dependent loads, then `m` slot reads, so one target that
#            thousands of events join costs one lane that long
#
# The new owner. The caller gives two pure functions: `f(args, c, k, d)`, the event data of
# event cell `c` at list position `k` with daughter `d` (0 without one), and `g(e, i, x)`,
# the new owner and its kind `(n, κ)` of site `i` at coordinates `x` owned by `c`, from that
# event data `e`. Pass 1 calls them at each site of an event cell and at each neighbor owned
# by an event cell (found in O(1) from the scan's proceed bits and `event_of`); pass 2 calls
# them again at each site. So `f` and `g` must give the same result at every call of a
# round. Pass 2 finds an event's sites in the ownership as it writes it: when an add target
# is itself a walked event cell, its region may already hold a site that the round moved
# into it, in any order of the lanes, and `g` must keep such a site (return `c`). So `g`
# must tell the cell's own sites from those moved in (the conversion pass marks each site
# with the cell that decided it). During the passes the walk writes only the ownership
# (pass 2) and the integer contact counts of third cells (pass 1; a cell whose event waits
# is a third cell); `f` and `g` must not read these. The volume, the moments, the anchors,
# the site sums and minima, the Euler columns, the float contact counts, the cluster
# trackers and the listed cells' integer contact counts are written only by the fold (and
# the join), after both passes, so the rule may read them (the walk never writes the
# kinds). An event moves sites only to its target: by default its daughter, or the medium
# (0) for an event without one.
# A division, a removal, a transition (no site moves; the kind may change) and a conversion
# into a new cell all have this form.
# A target hook (`WalkHooks`) may give an event without a daughter another target: an empty
# slot whose trackers the fold sets, or a live cell whose trackers the join adds to. Any
# number of events may add to one target in a round (many into one); the join adds them in
# list order, so float sums do not depend on the schedule. An add target may itself be a
# walked event cell (chains and cycles of events, all from the state before the round): the
# fold takes its own deltas, then the join adds its events'. Each event's deltas stay in its
# own partials: pass 1 makes no write across events but the third cells' integer contact
# counts and weight units (below). A moved site that breaks the target rule sets the status.
# A new owner 0 (the medium) has kind 0, whatever kind `g` gives. The producer of the
# targets has two duties the walk cannot take over (see "Targets" in `WalkHooks`): an add
# target keeps its kind through the round, and a set target must not be a slot that a
# waiting event needs.
#
# Half edges. A tracker that counts pairs (contact counts, surfaces) counts ordered pairs
# `(s, s′)` for the owner of `s`. A site is touched when its owner's event is walked. Pass
# 1 at a touched site `s` adds the change of every pair `(s, s′)` (to the event cell and
# its daughter), and of every pair `(s′, s)` whose `s′` is untouched (to the owner of
# `s′`, a third cell, by an atomic add). A pair of two touched sites is then counted once,
# by its first site, and a pair of two untouched sites does not change. The relation must
# be symmetric, and no two of its offsets may wrap onto one site: a relation that wraps
# around a short periodic axis (reach 1 on length 1 or 2) is refused.
#
# Float contact counts (a weighted surface or any count in a float column) add integer
# weight units (`_units_for`, as the sweep's, or one unit per pair when unweighted) in pass
# 1, as the integer counts add pairs; the fold converts each cell's unit sum once
# (`_wvalue`), so the sums are exact up to that one rounding, in any order. Under the
# negative control `_FLOAT_ATOMICS` (tests only), `_units_for` gives no units and a weighted
# float count adds its float weights in the column's type instead. A third cell's units go
# to an `Int64` accumulator per cell (`w3`) with a list of the cells it holds, which the
# fold of a valid round converts and every fold clears; an add target's units stay for the
# join, which adds them to its events' units and converts the sum once.
#
# Euler characteristics (`euler`, the 2·N-face adjacency, and `euler_full`, the full
# adjacency) change only for the event cell and its target. Pass 1 adds local element
# deltas, each element credited once per cell at its first site (see "Euler: local
# element deltas" below); the sums are exact integers in any order.
#
# Pieces (`pieces`, `(; count, largest, adj)`). After pass 2 the walk labels the connected
# components of the sites of every walked event cell and of its target, by the adjacency
# `adj` (`Val(false)` face, `Val(true)` full), over the walk's items: every site of an
# event cell and of its set target lies in the cell's region (a set target holds no site
# before the round). Four launches: init (each such site its own label; the first item of
# each event zeroes the cell's and the target's columns), hook (each pair of adjacent sites
# of one owner joins their trees, the larger root under the smaller by an atomic min), count
# (each site adds 1 to its root's size) and roots (each root adds a piece to its owner and
# offers its size as the largest by an atomic max). A tree's root is its lowest site index,
# so the labels and the results do not depend on the schedule. An add target keeps sites
# outside the event's region. It is labeled only when it is itself walked and the hooks
# give an `origin`: each region then labels only the sites that were its event cell's
# before the round, so every site of the target is labeled once, in its own region or in
# the region of the event that moved it, and the hook joins the trees across regions.
# Any other add target sets the status in a walk with `pieces`.
#
# Site minima (`mins`, `(; min, stale, values)`). Passes 1 and 2 visit every site of an
# event cell, so they take the exact minimum of the cell's remaining sites and of the sites
# moved to its target (as order-preserving integer keys, by atomic min); the fold sets them
# and clears `stale`, and an add target takes the smaller of its own and the moved sites'
# and keeps its `stale` flag. A 32-bit key (`Int32`, `Float32`) takes one atomic min in
# pass 2. A 64-bit key (`Int64`, `Float64`) is held in paired 32-bit words (`_PairedArray`)
# and takes two passes: pass 1 the least high word of each slot, pass 2 the least low word
# among the keys with that high word. Both passes walk the same items into the same slots,
# so pass 2 needs no extra launch. Pass 2 can also meet sites that another event of the
# round has already moved into the cell (an add target); a key of such a site with a lower
# high word is left out, which changes no result, since the join adds every moved site.
#
# Accumulation. A lane adds the deltas of a run (its consecutive items of one event) in
# registers and adds them, once per run, to the partial slot of the event and its
# workgroup: slot `k + w - 1` for event `k` and workgroup `w` (each event's items are
# consecutive, so these slots are distinct and at most `m + G - 1`). Every `Int64` partial
# and accumulator (the moments, the weight units, integer site sums, the third cells' and
# the labels' units) is held in paired 32-bit words (`_PairedArray`): an add is two 32-bit
# atomic adds, the low word and then the high word with the carry, the same form on every
# backend (Metal has no 64-bit atomic adds). The fold reduces the
# `n` slots of event `k` by a fixed tree: at level `l` slot `a` takes slot `a + 2^(l-1)`
# for every `a` that is a multiple of `2^l` (offsets within the event's slots), so the
# order does not depend on the lanes. The volume, the moment sums and the contact deltas
# of the event cell and its daughter go through the slots; the contact deltas of third
# cells are atomic adds to their columns in pass 1. On the CPU a workgroup has 2 lanes
# (`_scan_lanes`), and a lane's items are consecutive, so it adds to an event's slot at
# most once: each slot has at most two writers, and two adds onto a zeroed slot give the
# same bits in either order. The tree then fixes every sum: float site sums repeat bitwise
# for a given `G` (the thread count on the CPU, so not across thread counts: the chunks,
# and so the partials, change with it). On a device more lanes of a workgroup add to a
# slot atomically: integer sums are exact, float sums may differ in the last bits between
# runs.
#
# Boxes. A box keeps no anchor. Per axis of length `E` it holds the least and the largest
# coordinate of the cell's sites in two frames: frame 0 is the 0-based coordinate `x`,
# frame 1 is `(x + h) mod E` with `h = E ÷ 2` (rows `1:N` and `N + 1:2N` of the box
# arrays). In either frame `[lo, hi]` maps back to one circular arc that holds every site
# of the cell, so either is a valid cover. On a periodic axis the region takes the frame
# with the smaller span (frame 0 on a tie; a span of `E` is the whole axis): it is the
# least arc whenever the cell's extent on that axis is below `E / 2`, and a cell that wraps
# the seam is narrow in frame 1. A closed axis uses frame 0. Every model takes the same
# boxes, with or without moments.
#
# Moments. The trackers hold the moment columns `anchor`, `m1` and `m2` together, or none
# of them (a model that reads no geometry). Without them the walk binds `nothing` for the
# columns and their partials, and the moment terms (the run sums, the partials, the fold's
# updates, the recentering and the join's adds) are empty tuples or no-op methods, so no
# moment code is compiled.
#
# Site indices and counts of sites (the items, the region sizes and their offsets, the box
# coordinates, the integer partials and the labels) hold the site index type
# (`site_index_type`), chosen once from the site count; cell ids and list positions hold
# `Int32`. An `Int64` count summed by atomic adds is held in paired 32-bit words.
#
# Index bounds of the `@inbounds` below: a list position `k` is ≤ `m` ≤ the capacity,
# the length of `list`, `first` and `free`; `off` holds capacity + 1 entries; cell ids (`c`,
# `d`, `q`) are ≤ the capacity, the columns of every tracker and of the boxes; a site `i`
# is ≤ the sites, the length of the ownership and of every site field; a slot is
# ≤ capacity + `G`, the columns of the slot arrays; `wtot` has 3 entries.

const _WALK_ITEMS = 1          # wtot: the items S of the round's walked events
const _WALK_STATUS = 2         # wtot: 0, or 1 when the round is invalid
const _WALK_EVENTS = 3         # wtot: the events walked, a prefix of the scan's list
const _WALK_TOTALS = 3

"""
    _concurrent_groups(backend, kernel, lanes, args...) -> Int

The workgroups of `lanes` work items that `backend` runs at once for the compiled
`kernel` with `args`: the walk's grid (its chunks). On the CPU it is the number of threads
that KernelAbstractions runs a launch's workgroups on (one workgroup per thread at a
time; `KernelInterface.multiprocessor_count`). A device backend answers in its package
extension from the compiled kernel (`_launch_context`): ROCm and CUDA from their
occupancy queries (compute units × resident workgroups per unit), Metal from the GPU core
count and the pipeline's thread limit (Metal has no residency query). A backend without
an extension (or a query that fails) has no answer, and `SiteWalk` then needs `groups`.
"""
_concurrent_groups(b::CPU, k, L, args...) = KernelInterface.multiprocessor_count(b)
function _concurrent_groups(b, k, L, args...)
    throw(ArgumentError("no workgroup occupancy query for $b; pass `groups`"))
end

"""
    SiteWalk(scan::AllocationScan, lattice, ownership, kind, trackers;
             rule = nothing, hooks = WalkHooks(), groups = nothing, items = nothing)

The site walk of an event round: preallocated buffers and kernels that visit the sites of
the events that `scan` lists, give them their new owners and update the trackers by
exact deltas. A round is [`site_walk!`](@ref) after the scan's round. The walk keeps no
boxes between rounds: each round first finds the exact box of every listed event cell, in
one pass over the lattice (a round without events walks no site). A box needs no anchor:
it keeps each axis's bounds in two frames (see "Boxes" in the file header).

# Arguments
- `scan`: the round's [`AllocationScan`](@ref) (its backend, list, daughters and proceed
  bits).
- `lattice::Lattice`: the lattice.
- `ownership`: the owner of every site (an integer type whose range covers the
  capacity, on the backend).
- `kind`: the kind of every cell slot (the medium has kind 0).
- `trackers`: `(; volume, anchor, m1, m2, contacts = (), sums = (), mins = (),
  pieces = (), euler, euler_full, clusters)` (the last three optional): the volume and
  the moment columns (`geometry.jl`; integer moment sums; `anchor`, `m1` and `m2` all
  present or all absent: without them the walk keeps no moments), contact counts
  `(; count, relation, mask)` (a resolved symmetric relation and a kind mask, as in
  [`ContactCount`](@ref), or `mask = nothing` to count every other owner, as a surface
  does, whatever its kind; an integer column needs an unweighted relation, a float column
  takes any), site sums
  `(; sum, values)` (`sum[c] = Σ values[s]` over the sites of `c`, any number type), site
  minima `(; min, stale, values)` (`min[c]` the least `values[s]` over the sites of `c`,
  `typemax` for none; `Int32`, `Int64`, `Float32` or `Float64`; `stale::Bool` flags as in
  [`recompute_site_min!`](@ref); no NaN in the values: checked when the walk is built,
  and the caller's to keep for values written later) and the Euler columns `euler` and
  `euler_full` (as [`recompute_euler`](@ref) with `Val(:face)` and `Val(:full)`; signed
  integers or floats). `pieces` holds `(; count, largest, adj)` per adjacency: `Int32`
  columns of the connected components of each cell's sites and the size of its largest,
  by the face (`adj = Val(false)`) or full (`Val(true)`) adjacency of
  [`recompute_pieces`](@ref); a walk with `pieces` takes only set targets (an add target
  sets the status). `clusters = (; label, volume, surface, relation)` keeps two
  trackers by label: `label[c]` (`Int32`) the label of cell `c` (a compartment cluster),
  `volume` the sites of each label (integers or floats; `nothing` for none; a `Float32`
  volume is exact up to 2^24 sites per label) and `surface` the weighted pairs of the
  resolved, symmetric `relation` from the sites of each label to sites of another label
  or the medium (`nothing` for none; an integer column needs an unweighted relation, a
  float column takes any). Pass 1 adds their changes by label into `Int64` accumulators
  (paired 32-bit words) by atomic adds (sites, pairs, or a float surface's integer weight
  units); the fold of a valid round adds them to the columns, a float surface's converted
  once (as the float contact counts). So the columns keep their values before the round
  until the fold, and a round that pass 1 makes invalid leaves them as they were. The
  labels must not change
  during the round, and those of the round's set targets must be written before pass 1
  (by the target hook). A round that pass 1 makes invalid may leave the third cells'
  integer contact counts changed.

# Keywords
- `rule = (f, g, args)`: the new-owner functions and arguments of the rounds, used to
  probe the backend's workgroup limit and occupancy for the compiled kernels (as the
  scan's `producer`). Rounds must use functions and arguments of these types.
- `hooks = WalkHooks()`: the hooks of the rounds (same use as `rule`).
- `groups = nothing`: the workgroups of the walk; by default the workgroups the backend
  runs at once for the compiled pass 1 (`_concurrent_groups`: the thread count on the
  CPU). Tests pass others.
- `items = nothing`: the items of a round are fewer than `items`. The events of the list
  whose regions add up to `items` or more wait: only the longest prefix of the list below
  the bound is walked. The default is the largest value of the site index type
  (`site_index_type`), which one region never reaches (the lattice has fewer sites).
  Tests pass smaller bounds.

The workgroup has the scan's lane rule (2 lanes on the CPU; on a device the fewest work
items the backend picks for the compiled kernels). The box pass, the passes and the fold
launch the same `groups` workgroups whatever the round's size, the regions one. Every
buffer is sized by the capacity and `groups`; a round allocates nothing but what the
backend's launches allocate.
"""
struct SiteWalk{B, H, P, K0, K1, K2, K3, K4, K5, K6, M}
    backend::B
    capacity::Int
    lanes::Int          # work items per workgroup (every launch)
    chunks::Int         # workgroups of the box pass, the walk and the fold
    bound::Val{M}       # rows of the workgroup memory, at least `lanes`
    buffers::H          # the walk's own buffers (host references)
    params::P           # everything the kernels read, in device form, converted once
    boxes!::K0
    regions!::K1
    pass1!::K2
    pass2!::K3
    fold!::K4
    join!::K5           # launched only by a walk with record targets
    label!::K6          # launched only by a walk with `pieces`
end

function Base.show(io::IO, w::SiteWalk)
    return print(
        io, "SiteWalk(", w.backend, ", capacity ", w.capacity, ", ", w.chunks,
        " workgroups × ", w.lanes, " lanes)"
    )
end

"""
    WalkHooks(; event, site, fold, target, join, origin)

Device functions the walk calls at fixed points of a round, all with the round's `args`
(no-ops by default):
- `event(args, c, k, d)`: once per listed event cell `c` (list position `k`, daughter `d`
  or 0), in the regions, before both passes: it may write per-event data that `f` reads
  in the passes (the trackers still hold the old round);
- `target(args, c, k, d)`: once per walked event, in the regions once the walked prefix
  is known (after every `event`): the event's record target `(t, add)`, the one cell its
  moved sites may go to (see "Targets" below). By default the daughter, set, or the
  medium;
- `site(args, i, x, c, n, κ)`: in pass 2 of a valid round, at each site `i` (coordinates
  `x`) of event cell `c`, after its new owner `n` of kind `κ` is written;
- `fold(args, c, k, d)`: in the fold of a valid round, once per event, before the event's
  trackers are folded (the daughter's trackers are then set, so a copy of `c`'s columns
  into `d` must leave the trackers to the fold);
- `join(args, c, k, t)`: in the join of a valid round, once per event that adds to a
  target `t`, after the trackers of `t` have taken every event that adds to it; the
  events of one target in list order (increasing cell id);
- `origin(args, i, c, q) -> Bool`: in the labeling of a walk with `pieces`, at each site
  `i` of event cell `c`'s region whose owner after pass 2 is `q`, `c` or `c`'s target:
  whether `i` was `c`'s before the round. Only an `origin` lets an add target be labeled
  (see "Pieces" in the file's header); the default, `true`, holds for set targets only.

# Targets

An event's moved sites go to one cell, its target: the daughter (set), the medium, or a
cell given by `target`. A set target's trackers are set from the event's deltas, as a
daughter's (with the event cell's anchor). An add target's trackers are added to: it is a
live cell (volume above 0) that keeps its kind and its anchor through the round, and any
number of events may add to it in one round. It may itself be a walked event cell that
moves sites to its own target (a chain `a → b → c` or a cycle, every event from the state
before the round): the fold takes its own deltas first, about its anchor, then the join
adds its events'. The walk folds the events into it in list order, then recenters it once
and converts its weight units once, so a float or generic site sum repeats bitwise on the
CPU. `target` returns `(t, add::Bool)`: an event with a daughter `d` must return
`(d, false)` or decline it with `(0, false)` (it then moves no site to it, and the walk
leaves the slot as it was); one without may return `(0, false)` (the medium; `(0, true)`
breaks the rules, as the medium has no trackers to add to) or `(t, add)` for a cell `t`
in `1:capacity`. A target that breaks these rules, two events that set one target, an event
that sets a target another adds to, and a moved site whose kind differs from its add
target's kind set the status. A walk whose hooks have no `target` keeps the default (no
target buffers, no join launch). The fold and the join run only in a round whose walked
events hold sites (`S > 0`); in a round of empty regions neither hook runs.

The producer of the targets must keep two rules that the walk checks only in part:
- An add target keeps its kind through the round: the walk checks the moved sites against
  the kind before the round, so a walked event of the same round must not change the
  target's kind (a transition), and a fold hook must not read the target's trackers as
  final (the join adds to them after the fold).
- `target` runs once the walked prefix is known, and a set target is checked only
  against the walked events. An event that fills a free slot given to another event (for
  example a cluster member that takes one of its root's daughters) must check that the
  other event is walked: the hook may read the walked prefix (`wtot[3]`) and the list
  positions (`event_of`), both final when it runs.

A target's join is serial in one lane: about `2·m·log2(m)` dependent loads to sort its
`m` events into list order, then `m` slot reads.
"""
struct WalkHooks{E, S, F, T, J, O}
    event::E
    site::S
    fold::F
    target::T
    join::J
    origin::O
end
function WalkHooks(;
        event = _walk_no_event, site = _walk_no_site, fold = _walk_no_event,
        target = _walk_no_target, join = _walk_no_join, origin = _walk_no_origin
    )
    return WalkHooks(event, site, fold, target, join, origin)
end
@inline _walk_no_event(args, c, k, d) = nothing
@inline _walk_no_site(args, i, x, c, n, κ) = nothing
@inline _walk_no_target(args, c, k, d) = (d, false)
@inline _walk_no_join(args, c, k, t) = nothing
@inline _walk_no_origin(args, i, c, q) = true

"""Whether the hooks give record targets (the walk then keeps target buffers and
launches the join)."""
_walk_targets(h::WalkHooks) = !(h.target isa typeof(_walk_no_target))
_walk_targets(::Nothing) = false
"""Whether the hooks give each labeled site's origin (an add target may then be
labeled)."""
_walk_origins(h::WalkHooks) = !(h.origin isa typeof(_walk_no_origin))

function SiteWalk(
        scan::AllocationScan, lat::Lattice, σ, kind, trackers; rule = nothing,
        hooks = WalkHooks(), groups = nothing, items = nothing
    )
    b = scan.backend
    _walk_check(scan, lat, σ, kind, trackers)
    M = _scan_lanes(b, _probe_groupsize(b, nsites(lat)))
    f, g, args = something(rule, (_walk_keep_event, _walk_keep_site, nothing))
    p = _walk_params(scan, lat, σ, kind, trackers, 1, 1; targets = _walk_targets(hooks))
    L = _lanes_at_least(b, min(M, _walk_groupsize(b, Val(M), p, f, g, args, hooks)))
    return SiteWalk(scan, lat, σ, kind, trackers, L, M; rule, hooks, groups, items)
end

"""
    SiteWalk(scan, lattice, ownership, kind, trackers, lanes; rule, hooks, groups, items)

The site walk with `lanes` work items per workgroup (tests run several on every backend;
`lanes` must not exceed the kernels' limit).
"""
function SiteWalk(
        scan::AllocationScan, lat::Lattice, σ, kind, trackers, L::Integer;
        rule = nothing, hooks = WalkHooks(), groups = nothing, items = nothing
    )
    return SiteWalk(
        scan, lat, σ, kind, trackers, Int(L), Int(L); rule, hooks, groups, items
    )
end

function SiteWalk(
        scan::AllocationScan, lat::Lattice, σ, kind, trackers, L::Int, M::Int;
        rule = nothing, hooks = WalkHooks(), groups = nothing, items = nothing
    )
    _walk_check(scan, lat, σ, kind, trackers)
    1 <= L <= M || throw(ArgumentError("lanes must be in 1:$M, got $L"))
    _check_min_lanes(scan.backend, L)
    I = site_index_type(nsites(lat))
    items = something(items, typemax(I))
    1 <= items <= typemax(I) ||
        throw(ArgumentError("items must be in 1:$(typemax(I)), got $items"))
    hooks.join isa typeof(_walk_no_join) || _walk_targets(hooks) ||
        throw(ArgumentError("a join hook needs a target hook"))
    b = scan.backend
    targets = _walk_targets(hooks)
    # On KernelAbstractions' CPU backend, a dynamic workgroup size makes `@private`
    # (`ScratchArray`) lose its size type parameter and fall back to runtime dispatch in
    # `_walk_tuple_set!`; pin the static CPU workgroup size `L` while leaving device probes
    # dynamic (`_walk_groupsize`).
    k0 = b isa KernelAbstractions.CPU ? _walk_boxes!(b, L) : _walk_boxes!(b)
    k1 = _walk_regions!(b)
    k2, k3, k4 = _walk_pass1!(b), _walk_pass2!(b), _walk_fold!(b)
    G = if isnothing(groups)
        _walk_concurrent(b, k2, L, scan, lat, σ, kind, trackers, rule, targets)
    else
        Int(groups)
    end
    G >= 1 || throw(ArgumentError("groups must be at least 1, got $G"))
    p = _walk_params(scan, lat, σ, kind, trackers, L, G, items; targets)
    return SiteWalk(
        b, scan.capacity, L, Int(p.G), Val(M), p, _launch_args(k1, p), k0, k1, k2, k3, k4,
        _walk_join!(b), _walk_label!(b)
    )
end

"""The concurrent workgroups for pass 1 compiled with the walk's argument types and the
rule (the keep rule without one)."""
function _walk_concurrent(b, k, L, scan, lat, σ, kind, trackers, rule, targets)
    f, g, args = something(rule, (_walk_keep_event, _walk_keep_site, nothing))
    p = _walk_params(scan, lat, σ, kind, trackers, L, 1; targets)
    return _concurrent_groups(b, k, L, _WalkCall(_launch_args(k, p), f, g, args, nothing))
end

function _walk_check(scan, lat::Lattice{N}, σ, kind, trackers) where {N}
    cap = scan.capacity
    length(σ) == nsites(lat) ||
        throw(DimensionMismatch("the ownership must hold the lattice's sites"))
    length(kind) == cap || throw(DimensionMismatch("kind must hold the capacity"))
    O = eltype(σ)
    O <: Integer && O !== Bool && typemax(O) >= cap || throw(
        ArgumentError(
            "the ownership must hold an integer type whose range covers the capacity " *
                "($cap), got $O"
        )
    )
    t = trackers
    length(t.volume) == cap ||
        throw(DimensionMismatch("the volume must hold the capacity"))
    n = count(k -> haskey(t, k), (:anchor, :m1, :m2))
    n in (0, 3) || throw(
        ArgumentError(
            "the moment trackers `anchor`, `m1` and `m2` come together or not at all"
        )
    )
    n == 0 || size(t.anchor) == (N, cap) && size(t.m1) == (N, cap) &&
        size(t.m2) == (npairs(N), cap) ||
        throw(DimensionMismatch("the moments must hold the capacity"))
    foreach(_walk_contacts(t)) do x
        length(x.count) == cap ||
            throw(DimensionMismatch("a contact count must hold the capacity"))
        T = eltype(x.count)
        T <: Integer || T <: AbstractFloat ||
            throw(ArgumentError("a contact count must hold integers or floats, got $T"))
        x.relation isa Relation{N} ||
            throw(ArgumentError("a contact count needs a resolved relation"))
        is_symmetric(x.relation) ||
            throw(ArgumentError("a contact count needs a symmetric relation"))
        # a periodic axis of length 1 or 2 wraps two offsets onto one site (or one onto
        # the site itself), which the pair deltas would count twice: refused
        _check_aliasing(x.relation.offsets, lat)
        T <: Integer && x.relation.weights !== nothing && throw(
            ArgumentError(
                "a weighted relation needs a float contact count (or surface) column, " *
                    "got $T"
            )
        )
    end
    foreach(_walk_sums(t)) do x
        length(x.sum) == cap && length(x.values) == nsites(lat) ||
            throw(DimensionMismatch("a site sum must hold the capacity and the sites"))
    end
    foreach(_walk_mins(t)) do x
        length(x.min) == cap && length(x.stale) == cap &&
            length(x.values) == nsites(lat) || throw(
            DimensionMismatch("a site minimum must hold the capacity and the sites")
        )
        T = eltype(x.min)
        T in (Int32, Int64, Float32, Float64) && eltype(x.values) === T || throw(
            ArgumentError(
                "a site minimum and its values must both hold Int32, Int64, Float32 " *
                    "or Float64, got $T and $(eltype(x.values))"
            )
        )
        eltype(x.stale) === Bool ||
            throw(ArgumentError("the stale flags of a site minimum must hold Bool"))
        # NaN has no place in the order of the keys (the kernels do not check it)
        T <: AbstractFloat && any(isnan, x.values) &&
            throw(ArgumentError("the values of a site minimum must not hold NaN"))
    end
    _walk_check_clusters(_walk_clusters(t), lat, cap)
    eu = _walk_euler_cols(t)
    foreach(eu) do x
        length(x.col) == cap ||
            throw(DimensionMismatch("an Euler column must hold the capacity"))
        _walk_signed_type(eltype(x.col)) || throw(
            ArgumentError(
                "an Euler column must hold signed integers or floats, got $(eltype(x.col))"
            )
        )
    end
    isempty(eu) || check_shell_lattice(lat, "euler")
    foreach(_walk_pieces(t)) do x
        length(x.count) == cap && length(x.largest) == cap ||
            throw(DimensionMismatch("a pieces column must hold the capacity"))
        eltype(x.count) === Int32 && eltype(x.largest) === Int32 ||
            throw(ArgumentError("the pieces columns must hold Int32"))
        x.adj isa Val{false} || x.adj isa Val{true} ||
            throw(ArgumentError("the adjacency of pieces must be Val(false) or Val(true)"))
        N in (2, 3) || throw(ArgumentError("pieces need a 2D or 3D lattice"))
    end
    return nothing
end

_walk_contacts(t) = haskey(t, :contacts) ? t.contacts : ()
# the moment columns `(; anchor, m1, m2)`, each `nothing` without moments
function _walk_moment_cols(t)
    haskey(t, :m1) || return (; anchor = nothing, m1 = nothing, m2 = nothing)
    return (; t.anchor, t.m1, t.m2)
end
_walk_clusters(t) = haskey(t, :clusters) ? t.clusters : nothing

_walk_check_clusters(::Nothing, lat, cap) = nothing
function _walk_check_clusters(x, lat, cap)
    length(x.label) == cap ||
        throw(DimensionMismatch("the cluster labels must hold the capacity"))
    eltype(x.label) === Int32 || throw(ArgumentError("the cluster labels must hold Int32"))
    V = x.volume
    if V !== nothing
        length(V) == cap ||
            throw(DimensionMismatch("the cluster volume must hold the capacity"))
        _walk_number_type(eltype(V)) || throw(
            ArgumentError(
                "the cluster volume must hold integers or floats, got $(eltype(V))"
            )
        )
    end
    x.surface === nothing && return nothing
    length(x.surface) == cap ||
        throw(DimensionMismatch("the cluster surface must hold the capacity"))
    x.relation isa Relation{ndims(lat)} && is_symmetric(x.relation) ||
        throw(ArgumentError("the cluster surface needs a resolved, symmetric relation"))
    T = eltype(x.surface)
    T <: Integer || T <: AbstractFloat || throw(
        ArgumentError("the cluster surface must hold integers or floats, got $T")
    )
    T <: Integer && x.relation.weights !== nothing && throw(
        ArgumentError("a weighted relation needs a float cluster surface column, got $T")
    )
    _check_aliasing(x.relation.offsets, lat)
    return nothing
end
_walk_sums(t) = haskey(t, :sums) ? t.sums : ()

# the column types of a count the walk adds as an exact integer delta (`_walk_number`): a
# count that stays non-negative may be unsigned (its deltas wrap and sum exactly)
_walk_number_type(::Type{T}) where {T} = (T <: Integer && T !== Bool) || T <: AbstractFloat
# the column types of a count that may be negative (the Euler characteristics)
_walk_signed_type(::Type{T}) where {T} = T <: Signed || T <: AbstractFloat
# an exact integer delta `v` in a column of type `T`
@inline _walk_number(::Type{T}, v) where {T <: Integer} = v % T
# a float sum of integer counts (the cluster volume's changes under the negative control of
# `_units_for`: exact integers in the float)
@inline _walk_number(::Type{T}, v::AbstractFloat) where {T <: Integer} = unsafe_trunc(T, v)
@inline _walk_number(::Type{T}, v) where {T} = T(v)

# whether the cluster trackers hold a float surface (kept in weight units)
_walk_float_csurf(::Nothing) = false
_walk_float_csurf(cl) = cl.surface !== nothing && eltype(cl.surface) <: AbstractFloat

# whether the cluster trackers keep a column (the volume or the surface)
_walk_cluster_rows(::Nothing) = false
_walk_cluster_rows(cl) = cl.volume !== nothing || cl.surface !== nothing

"""The cluster trackers as the kernels read them, with `w`, the changes by label
(`_walk_w3`, `nothing` without a column), and `units` (`_walk_csurf_units`). Without
clusters, `nothing`."""
_walk_bind_clusters(::Nothing, cw, units) = nothing
function _walk_bind_clusters(cl::NamedTuple, cw, units)
    return merge(cl, (; w = cw, units))
end
"""The units of a float cluster surface (sums over at most `n` sites, `_walk_units`):
`(; q, e)`, the relation's weights in the column's type with `e = nothing` where the sums
take float atomics; `nothing` without a float surface."""
_walk_csurf_units(::Nothing, n, backend) = nothing
function _walk_csurf_units(cl, n, backend)
    _walk_float_csurf(cl) || return nothing
    T = eltype(cl.surface)
    u = _walk_units(T, cl.relation, n, backend)
    return u === nothing ? (; q = _walk_fweights(T, cl.relation), e = nothing) : u
end
# the type the units add in: `Int64` (integer units, or pairs), or the float weights' type
_walk_unit_type(::Nothing) = Int64
_walk_unit_type(u::NamedTuple) = eltype(u.q)
_walk_unit_type(us::Tuple) = isempty(us) ? Int64 : _walk_unit_type(first(us))

"""
    _walk_units(T, rel, n, backend) -> (; q, e) or nothing

The integer weight units of a sum over at most `n` sites into a float column of type `T`
over relation `rel`: those of the sweep (`_units_for`), and one unit per pair for an
unweighted relation (whose float sums the sweep adds as exact integers). `nothing` for a
weighted relation where `_units_for` gives float atomics (its negative control): the sums
then add the weights in floats (`_walk_fweights`, `e = nothing`).
"""
function _walk_units(::Type{T}, rel, n, backend) where {T}
    u = _units_for(T, rel, n, backend)
    u === nothing || return (; u.q, u.e)
    rel.weights === nothing || return nothing
    v = _unit_weights(rel, n)
    return (; v.q, v.e)
end
# the weights of `rel` in type `T`, one per offset
_walk_fweights(::Type{T}, rel) where {T} = ntuple(k -> T(weight(rel, k)), Val(length(rel)))
_walk_mins(t) = haskey(t, :mins) ? t.mins : ()
_walk_pieces(t) = haskey(t, :pieces) ? t.pieces : ()

# the contact counts in integer columns (atomic adds) and in float columns (weight units)
_walk_int_contacts(t) = filter(x -> eltype(x.count) <: Integer, _walk_contacts(t))
_walk_float_contacts(t) = filter(x -> eltype(x.count) <: AbstractFloat, _walk_contacts(t))

"""The Euler columns of the trackers: `(; col, adj)` for `euler` (`adj = Val(:face)`)
and `euler_full` (`Val(:full)`), those present."""
function _walk_euler_cols(t)
    face = haskey(t, :euler) ? ((; col = t.euler, adj = Val(:face)),) : ()
    full = haskey(t, :euler_full) ? ((; col = t.euler_full, adj = Val(:full)),) : ()
    return (face..., full...)
end

"""
The contact counts grouped by relation: `(; relation, counts, masks, row)` per relation,
with the counts that use it, their kind masks and the partial row before the group's
first (the counts of a group share one visit of each neighbor). With `units` (the counts
in float columns, `_walk_wunits`), each group also holds its relation's units `q` and
their scale `e`.
"""
function _walk_groups(contacts, units = nothing)
    rels, members = _walk_relations(contacts)
    rows = cumsum([0; length.(members)])
    return Tuple(
        _walk_group(rels[i], members[i], rows[i], _walk_nth(units, i))
            for i in eachindex(rels)
    )
end
function _walk_relations(contacts)
    rels, members = [], Vector{Any}[]
    for x in contacts
        i = findfirst(==(x.relation), rels)
        i === nothing ? (push!(rels, x.relation); push!(members, Any[x])) :
            push!(members[i], x)
    end
    return rels, members
end
_walk_nth(::Nothing, i) = nothing
_walk_nth(units::Tuple, i) = units[i]
function _walk_group(rel, xs, row, ::Nothing)
    return (;
        relation = rel, counts = Tuple(x.count for x in xs),
        masks = Tuple(_walk_mask(x.mask) for x in xs), row = Int32(row),
    )
end
function _walk_group(rel, xs, row, u::NamedTuple)
    return (; _walk_group(rel, xs, row, nothing)..., u.q, u.e)
end
"""The units of the counts in float columns (sums over at most `n` sites), one `(; q, e)`
per relation group (`_walk_units`). One partial array holds every group's units, so when
one group adds float weights (the negative control of `_units_for`) every group does, in
the promoted type of the columns."""
function _walk_wunits(contacts, n, backend)
    isempty(contacts) && return ()
    rels, _ = _walk_relations(contacts)
    F = mapreduce(x -> eltype(x.count), promote_type, contacts)
    us = map(r -> _walk_units(F, r, n, backend), Tuple(rels))
    any(isnothing, us) || return us
    return map(r -> (; q = _walk_fweights(F, r), e = nothing), Tuple(rels))
end

# a kind mask, or `nothing`: every owner counts (`_kind_bit`)
_walk_mask(m) = UInt64(m)
_walk_mask(::Nothing) = nothing

"""The kernels' arguments with `L` lanes per workgroup, `G` workgroups and the bound
`items` on a round's items (`nothing`: the largest value of the site index type): the
scan's results, the state, the trackers and the walk's buffers, each built once; with
`targets`, the buffers of record targets (`_walk_tbufs`)."""
function _walk_params(
        scan, lat::Lattice{N}, σ, kind, trackers, L, G, items = nothing;
        targets::Bool = false
    ) where {N}
    b = scan.backend
    z(T, dims...) = KernelAbstractions.zeros(b, T, dims...)
    I = site_index_type(nsites(lat))
    cap = scan.capacity
    slots = cap + G
    nc = length(_walk_int_contacts(trackers))
    nw = length(_walk_float_contacts(trackers))
    ne = length(_walk_euler_cols(trackers))
    wunits = _walk_wunits(_walk_float_contacts(trackers), nsites(lat), b)
    U = _walk_unit_type(wunits)
    cl = _walk_clusters(trackers)
    cunits = _walk_csurf_units(cl, nsites(lat), b)
    own = (;
        # the exact boxes of the round's event cells, per axis in two frames (rows 1:N
        # and N + 1:2N), empty between rounds (the box pass sets them, the fold empties
        # them)
        boxes = _walk_empty_boxes(b, N, cap, I),
        # the new owner by site that pass 1 found at each site of an event cell, which
        # pass 2 reads back for a rule that replays (`_walk_replays`)
        newowner = z(eltype(σ), nsites(lat)),
        event_of = z(Int32, cap), off = z(I, cap + 1),
        wtot = z(I, _WALK_TOTALS),
        pint = _sum_zeros(b, I, 1 + 2 * nc, slots),
        pmom = _walk_pmom(b, _walk_moment_cols(trackers).m1, N, slots),
        psum = map(x -> _sum_zeros(b, eltype(x.sum), slots), _walk_sums(trackers)),
        gsz = z(Int32, 1),
        tg = targets ? _walk_tbufs(b, _walk_moment_cols(trackers).m1, N, cap, slots) :
            nothing,
        # the counts in float columns: their units (`_walk_wunits`), their partials in
        # those units (rows: event cell, then target), and the third cells' units by cell
        # (`_walk_w3`)
        wunits,
        pw = nw > 0 ? _sum_zeros(b, U, 2 * nw, slots) : nothing,
        w3 = nw > 0 ? _walk_w3(b, U, nw, cap) : nothing,
        # the cluster surface's units (`_walk_csurf_units`) and the cluster trackers'
        # changes by label (`_walk_w3`; rows: surface, volume)
        cunits,
        cw = _walk_cluster_rows(cl) ?
            _walk_w3(b, _walk_unit_type(cunits), 2, cap) : nothing,
        # the Euler partials (rows: event cell, then target)
        peu = ne > 0 ? _sum_zeros(b, I, 2 * ne, slots) : nothing,
        ectl = Val(_WALK_EULER_CONTROL[]),
        # the site minima's partial keys (rows: the event cell, the target)
        pmin = map(_walk_mins(trackers)) do x
            _key_fill(b, _min_slot_empty(_walk_min_empty(x)), 2, slots)
        end,
        # the labels and the component sizes by site, per adjacency of `pieces`
        plab = map(
            _ -> (; lab = z(I, nsites(lat)), cnt = _sum_zeros(b, I, nsites(lat))),
            _walk_pieces(trackers)
        ),
        L = Int(L), steps = _scan_steps(L), G = Int(G), W = Int(L),
        items = I(something(items, typemax(I))),
    )
    return _walk_bind(scan, lat, σ, kind, trackers, own)
end

"""
The third cells' weight units of the counts in float columns (`nw` counts, `cap` cells):
`acc[r, q]`, the units pass 1 adds to count `r` of third cell `q` (atomic); `mark[q]`, 1
once `q` is listed; `list[1:n[1]]`, the cells listed this round, each once. The fold adds
each listed cell's units to its columns, converted once, and clears them; the regions of
the next round empty the list.
"""
function _walk_w3(b, ::Type{U}, nw, cap) where {U}
    z(T, dims...) = KernelAbstractions.zeros(b, T, dims...)
    return (;
        acc = _sum_zeros(b, U, nw, cap), mark = z(Int32, cap), list = z(Int32, cap),
        n = z(Int32, 1),
    )
end

# Negative controls of the Euler deltas (tests only): 0 the exact rule, 1 a wrong element
# rule (the elements of extent 2 on every axis are left out), 2 no first-site rule (every
# touched site of an element counts it). Read when a walk is built.
const _WALK_EULER_CONTROL = Ref(0)

"""
The buffers of record targets, for `cap` cell slots and `slots` partial slots:
- `code`, by list position: the event's target, `t > 0` set, `-t` added to, 0 the
  medium, `typemin(Int32)` a target that breaks the rules (`_walk_target`);
- `top`, by cell: the last event pushed onto the cell's list this round (0 between
  rounds); `next`, by list position: the event pushed before it (0 for the first);
  `lead`, by list position: whether the event was pushed first, so its lane runs the
  target's join;
- `pmom`: the moment partials of add targets, about the target's anchor (the event's own
  moment partials are about the event cell's anchor); `nothing` without moments (`m1`).
"""
function _walk_tbufs(b, m1, N, cap, slots)
    z(T, dims...) = KernelAbstractions.zeros(b, T, dims...)
    return (;
        code = z(Int32, cap), top = z(Int32, cap), next = z(Int32, cap),
        lead = z(Bool, cap), pmom = _walk_pmom(b, m1, N, slots),
    )
end

"""The moment partials, `N + npairs(N)` rows of `m1`'s type by `slots` (`_sum_zeros`: the
paired 32-bit form for `Int64`); `nothing` without moments."""
_walk_pmom(b, ::Nothing, N, slots) = nothing
_walk_pmom(b, m1, N, slots) = _sum_zeros(b, eltype(m1), N + npairs(N), slots)

"""Empty boxes of `cap` cells on an `N`-axis lattice, coordinates of type `I` (the site
index type): `lo` and `hi`, `2N` rows (the two frames of each axis) by `cap`."""
function _walk_empty_boxes(b, N, cap, I)
    return (;
        lo = _walk_fill(b, typemax(I), 2N, cap), hi = _walk_fill(b, typemin(I), 2N, cap),
    )
end

"""The kernels' arguments from the scan's results, the state, the trackers and the walk's
own buffers and sizes `own` (`_walk_params`, or the arguments of a walk)."""
function _walk_bind(scan, lat::Lattice, σ, kind, trackers, own)
    sums = map(x -> (; x.sum, x.values), _walk_sums(trackers))
    mins = map(
        (x, pm) -> (; x.min, x.stale, x.values, pmin = pm), _walk_mins(trackers), own.pmin
    )
    euler = map(x -> (; x..., ctl = own.ectl), _walk_euler_cols(trackers))
    pieces = map(
        (x, s) -> (; x.count, x.largest, x.adj, s.lab, s.cnt), _walk_pieces(trackers),
        own.plab
    )
    ints = _walk_int_contacts(trackers)
    return (;
        # the scan's results
        list = scan.list, first = scan.first, free = scan.free,
        proceed = scan.proceed_words, stotals = scan.totals,
        # the state
        lat, σ, kind, boxes = (; own.boxes.lo, own.boxes.hi),
        volume = trackers.volume, _walk_moment_cols(trackers)...,
        contacts = _walk_groups(ints), sums,
        wcontacts = _walk_groups(_walk_float_contacts(trackers), own.wunits), euler,
        mins, pieces,
        clusters = _walk_bind_clusters(_walk_clusters(trackers), own.cw, own.cunits),
        # the walk's buffers
        own.newowner, own.event_of, own.off, own.wtot, own.pint, nc = length(ints),
        own.pmom, own.psum, own.gsz, own.tg, own.pw, own.w3, own.cw, own.peu,
        # sizes
        own.L, own.steps, own.G, own.W, own.items,
    )
end

"""The walk `w` with its kernels' arguments bound again to the scan `scan`, the lattice
`lat`, the ownership `σ`, `kind` and `trackers`, and converted in the current task (see
`_launch_holds`); `w`'s own buffers are kept."""
function _reconvert(w::SiteWalk, scan::AllocationScan, lat::Lattice, σ, kind, trackers)
    p = _walk_bind(scan, lat, σ, kind, trackers, _walk_own(w.buffers))
    return SiteWalk(
        w.backend, w.capacity, w.lanes, w.chunks, w.bound, p, _launch_args(w.regions!, p),
        w.boxes!, w.regions!, w.pass1!, w.pass2!, w.fold!, w.join!, w.label!
    )
end

# The walk's own buffers from its bound arguments `p` (`_walk_params`' form): the minima's
# partial keys and the Euler control are bound into the trackers.
function _walk_own(p)
    ectl = isempty(p.euler) ? Val(_WALK_EULER_CONTROL[]) : first(p.euler).ctl
    plab = map(x -> (; x.lab, x.cnt), p.pieces)
    wunits = map(g -> (; g.q, g.e), p.wcontacts)
    cunits = p.clusters === nothing ? nothing : p.clusters.units
    return merge(p, (; pmin = map(x -> x.pmin, p.mins), ectl, plab, wunits, cunits))
end

function _walk_fill(b, v, dims...)
    a = KernelAbstractions.allocate(b, typeof(v), dims...)
    fill!(a, v)
    return a
end

"""Single packed argument for `SiteWalk` kernels so KernelAbstractions' varargs CPU
launcher specializes `Kernel{CPU}(c)` without heap-allocating `arg_tuple`.

The hooks' `args` are stored without the keys of `_WALK_SHARED` (`_walk_unshared`), and
`c.args` reads them from the walk's own arguments `p` (`_WalkArgs`), so a launch passes
each of them once."""
struct _WalkCall{M, P, F, G, A, H}
    p::P
    f::F
    g::G
    args::A
    h::H
end
function _WalkCall(::Val{M}, p, f::F, g::G, args, h::H) where {M, F, G, H}
    a = _walk_unshared(args)
    return _WalkCall{M, typeof(p), F, G, typeof(a), H}(p, f, g, a, h)
end
function _WalkCall(p, f::F, g::G, args, h::H) where {F, G, H}
    return _WalkCall(Val(0), p, f, g, args, h)
end
function Adapt.adapt_structure(to, c::_WalkCall{M}) where {M}
    return _WalkCall(
        Val(M),
        Adapt.adapt(to, getfield(c, :p)),
        Adapt.adapt(to, getfield(c, :f)),
        Adapt.adapt(to, getfield(c, :g)),
        Adapt.adapt(to, getfield(c, :args)),
        Adapt.adapt(to, getfield(c, :h)),
    )
end
@inline function Base.getproperty(c::_WalkCall, k::Symbol)
    k === :args && return _walk_args(getfield(c, :args), getfield(c, :p))
    return getfield(c, k)
end

# The keys of the hooks' arguments that the walk's arguments hold too, the same values:
# the scan's results, the walk's totals, event map and boxes, and the lattice. The
# pipelines take them from the scan and the walk they launch (`_lc_scan_args`,
# `_cv_walk_args`, `lat = ctx.lattice`), so a launch passes them in `p` alone (about
# 300 bytes of kernel arguments on ROCm).
const _WALK_SHARED = (
    :list, :first, :free, :proceed, :stotals, :wtot, :event_of, :boxes, :lat,
)
_walk_unshared(args) = args
_walk_unshared(a::NamedTuple) = Base.structdiff(a, NamedTuple{_WALK_SHARED})
function _walk_unshared(a::_LaunchArgs)
    return _LaunchArgs(_walk_unshared(getfield(a, :once)), getfield(a, :round))
end

"""The hooks' arguments `a` of a walk kernel (`c.args`): a key that `a` lacks, one of
`_WALK_SHARED`, is read from the walk's arguments `p`."""
struct _WalkArgs{A, P}
    a::A
    p::P
end
@inline _walk_args(::Nothing, p) = nothing
@inline _walk_args(a, p) = _WalkArgs(a, p)
@inline function Base.getproperty(w::_WalkArgs, k::Symbol)
    a = getfield(w, :a)
    return _walk_has(a, k) ? getproperty(a, k) : getproperty(getfield(w, :p), k)
end
# whether the stored arguments hold key `k` (a constant after inlining); arguments of
# another type keep every key (`_walk_unshared`)
@inline _walk_has(a::NamedTuple, k::Symbol) = isdefined(a, k)
@inline function _walk_has(a::_LaunchArgs, k::Symbol)
    return isdefined(getfield(a, :round), k) || _walk_has(getfield(a, :once), k)
end
@inline _walk_has(a, k::Symbol) = true

"""
    _walk_groupsize(backend, Val(M), params, f, g, args, hooks) -> Int

The fewest work items per workgroup that the backend picks for the kernels of the walk
(the box pass, the regions, the passes, the fold and, with record targets, the join),
launched over `M` items with the workgroup left open, the passes with the rule's `f`, `g`
and `args` and the hooks inlined (`_kernel_groupsize` of the scan, for the walk). The
launches see no event and no tile, so they read and store nothing but the workgroup size.
The rounds launch the same kernels with their workgroup size given, so a kernel that a
probe compiled for the rounds' argument types is the one the rounds run. With `M == 1` (a
device only, see `_min_lanes`) the answer is 1 and nothing is launched.
"""
_walk_groupsize(b, ::Val{1}, p, f::F, g::G, args, h::H) where {F, G, H} = 1
function _walk_groupsize(b, V::Val{M}, p, f::F, g::G, args, h::H) where {M, F, G, H}
    q, a = _walk_probe_args(b, p)
    return min(
        _walk_probe(
            q,
            () -> _walk_boxes!(b)(
                _WalkCall(V, a, Val(ndims(q.lat)), nothing, nothing, nothing);
                ndrange = M,
            ),
        ),
        _walk_probe(
            q, () -> _walk_pass1!(b)(_WalkCall(a, f, g, args, nothing); ndrange = M)
        ),
        _walk_groupsize(b, V, p, f, g, args, h, Val(true)),
        _walk_probe(
            q, () -> _walk_fold!(b)(_WalkCall(V, a, nothing, nothing, args, h); ndrange = M)
        ),
        q.tg === nothing ? M : _walk_probe(
                q,
                () -> _walk_join!(b)(
                    _WalkCall(a, nothing, nothing, args, h); ndrange = M
                ),
            ),
        isempty(q.pieces) ? M : _walk_probe(
                q,
                () -> _walk_label!(b)(
                    _WalkCall(a, _LabelHook(), nothing, args, h); ndrange = M
                ),
            ),
    )
end

"""
    _walk_groupsize(backend, Val(M), params, f, g, args, hooks, Val(regions)) -> Int

The same for the launches of a round that runs pass 2 alone with these hooks, and with
`regions` also the regions: the kernels that such a round launches, and no other.
"""
_walk_groupsize(b, ::Val{1}, p, f::F, g::G, args, h::H, ::Val) where {F, G, H} = 1
function _walk_groupsize(
        b, V::Val{M}, p, f::F, g::G, args, h::H, ::Val{R}
    ) where {M, F, G, H, R}
    q, a = _walk_probe_args(b, p)
    w = _walk_probe(q, () -> _walk_pass2!(b)(_WalkCall(a, f, g, args, h); ndrange = M))
    R || return w
    return min(
        w,
        _walk_probe(
            q,
            () -> _walk_regions!(b)(
                _WalkCall(V, a, nothing, nothing, args, h); ndrange = M
            ),
        ),
    )
end

# the probes' parameters: `p` with empty totals of its own (no event, no tile), and their
# device form, of the walk's argument type
function _walk_probe_args(b, p)
    q = merge(
        p, (;
            stotals = KernelAbstractions.zeros(b, Int32, _ALLOC_TOTALS),
            wtot = KernelAbstractions.zeros(b, eltype(p.wtot), _WALK_TOTALS),
        )
    )
    return q, _launch_args(_groupsize_probe!(b), q)
end

# the workgroup size that the launch `r` stores in the probe's parameters `q`
function _walk_probe(q, r::R) where {R}
    fill!(q.gsz, Int32(0))
    r()
    return Int(only(_host_copy(q.gsz)))
end

# the probe's rule: no event moves a site
@inline _walk_keep_event(args, c, k, d) = c
@inline _walk_keep_site(e, i, x) = (e, Int32(0))

"""
    walk_args(w::SiteWalk, args)

`args` in the device form that the walk's kernels take, converted once (see
[`allocation_args`](@ref)). Keep `args` alive while the result is used.
"""
walk_args(w::SiteWalk, args) = _launch_args(w.pass1!, args)

"""
    site_walk!(w::SiteWalk, f, g, args, hooks = WalkHooks())

Enqueue the site walk of the round that `w`'s scan has just allocated (no wait): the
exact boxes, the regions, pass 1, pass 2, in a walk with `pieces` the labeling, the fold
and, in a walk with record targets, the join. `f(args, c, k, d)` gives the event
data `e` of event cell `c` at list position `k` with daughter `d` (the free slot it takes,
0 without daughters); `g(e, i, x)` gives the new owner and kind `(n, κ)` of site `i`
(coordinates `x`) owned by `c` (the medium, `n = 0`, takes kind 0 whatever `κ`). Both are
device code, pure within the round: they must not read the ownership or the contact counts
of third cells (including cells whose event waits), which the passes write. The volume,
moments, anchors, site sums and the listed cells' contact counts change only in the fold,
after both passes, so `f` may read them (for example the centroid of a division plane).
An event moves sites only to its target: its daughter, the medium for one without, or the
target that `hooks.target` gives. `hooks` ([`WalkHooks`](@ref)) run at fixed points of the
round; they must be the hooks the walk was built with, as far as targets go.

After a valid round (`w.buffers.wtot[2] == 0`):
- every site of a walked event cell holds `g`'s new owner;
- the volume, moments (when kept: `m1`, `m2` about the anchor, recentered as in
  `geometry.jl`) and site sums of every walked event cell and daughter, and every contact
  count, equal a
  recount from the new ownership with the new kinds (`g`'s kinds; the walk does not write
  the kind column). A daughter takes its parent's anchor before recentering; its trackers
  are set, not added, so a free slot's stale values do not matter. A daughter that
  receives no site ends with volume 0 and zero moments, contact counts and site sums: the
  next round's producer, which recomputes the free slots from the volume, sees its slot
  free. A set target other than the daughter is treated as a daughter. An add target
  keeps its anchor; its trackers take the deltas of every event that adds to it, in list
  order, and it is recentered once;
- with `pieces`, the piece count and the largest piece of every walked event cell and of
  its target equal [`recompute_pieces`](@ref) of the new ownership;
- the integer results do not depend on the backend's scheduling. On the CPU the float site
  sums repeat bitwise for the same settings (a fixed reduction order for a given `groups`,
  by default the thread count); they may differ in the last bits between thread counts.

The events walked are the longest prefix of the scan's list whose regions add up to fewer
items than the walk's bound (`items`, by default the largest value of the site index type,
which a single region never reaches); `w.buffers.wtot[3]` holds their number. The rest of
the list is not walked: those cells, their daughters and their trackers stay as they were,
and the cells are third cells of the round. A caller treats them as events that wait.

The round is invalid (status 1) when the scan's status is set, or when a walked event's
record target breaks the rules of [`WalkHooks`](@ref): the walk then visits nothing and
writes nothing. It is also invalid when pass 1 finds a moved site that breaks the target
rule (or the kind of an add target). Such a round is not recoverable: the integer
contact counts of third cells are undefined (pass 1 may have added some of their deltas),
pass 2 writes nothing, and the fold and the join only clear the walk's partial slots,
target lists and label accumulators (so the next round on `w` starts clean; the cluster
trackers stay as they were). The lifecycle pipeline counts the round and the host
throws at its next read point. All of these arise only from a caller's error: a producer
that is not pure within the round, a target hook that breaks the rules, or a rule `g` that
moves a site to an undeclared cell.
"""
function site_walk!(w::SiteWalk, f::F, g::G, args, h::H = WalkHooks()) where {F, G, H}
    _walk_targets(h) == (w.buffers.tg !== nothing) || throw(
        ArgumentError("the hooks' targets must match the walk's (`SiteWalk(...; hooks)`)")
    )
    _walk_regions_launch!(w, h, args)
    _walk_pass1_launch!(w, f, g, args)
    _walk_pass2_launch!(w, f, g, args, h)
    _walk_label_launch!(w, h, args)
    _walk_fold_launch!(w, h, args)
    _walk_join_launch!(w, h, args)
    return nothing
end

"""The two launches before the passes: the exact boxes, then the regions (the event hook,
the region sizes and their offsets, in one workgroup); also timed alone by the benchmark."""
function _walk_regions_launch!(w::SiteWalk, h::H = WalkHooks(), args = nothing) where {H}
    p = w.params
    n, L = w.chunks * w.lanes, w.lanes
    # `_walk_boxes!` takes `Val(N)` in the `f` slot of `_WalkCall`
    w.boxes!(
        _WalkCall(w.bound, p, Val(ndims(p.lat)), nothing, nothing, nothing);
        ndrange = n, workgroupsize = L,
    )
    _walk_relist_launch!(w, h, args)
    return nothing
end

"""
The regions alone, on the boxes as they stand: a second list of the same round whose
cells proceeded in the list the boxes were made for (a sub-list of its walked prefix).
Its regions then fit as that prefix did. A cell of the first list that the second does not
list keeps its box: its owner empties it (`_walk_box_clear!`) before the next round.
"""
function _walk_relist_launch!(w::SiteWalk, h::H = WalkHooks(), args = nothing) where {H}
    c = _WalkCall(w.bound, w.params, nothing, nothing, args, h)
    w.regions!(c; ndrange = w.lanes, workgroupsize = w.lanes)
    return nothing
end

"""Pass 1 of the walk alone (the benchmark times it)."""
function _walk_pass1_launch!(w::SiteWalk, f::F, g::G, args) where {F, G}
    n, L = w.chunks * w.lanes, w.lanes
    w.pass1!(_WalkCall(w.params, f, g, args, nothing); ndrange = n, workgroupsize = L)
    return nothing
end

"""Pass 2 of the walk alone (the benchmark times it)."""
function _walk_pass2_launch!(
        w::SiteWalk, f::F, g::G, args, h::H = WalkHooks()
    ) where {F, G, H}
    n, L = w.chunks * w.lanes, w.lanes
    w.pass2!(_WalkCall(w.params, f, g, args, h); ndrange = n, workgroupsize = L)
    return nothing
end

"""The four launches of the labeling, only in a walk with `pieces`
(`_walk_label_launches` counts them), with the hooks' `origin` and the round's `args`."""
function _walk_label_launch!(w::SiteWalk, h::H = WalkHooks(), args = nothing) where {H}
    p = w.params
    isempty(p.pieces) && return nothing
    n, L = w.chunks * w.lanes, w.lanes
    w.label!(_WalkCall(p, _LabelInit(), nothing, args, h); ndrange = n, workgroupsize = L)
    w.label!(_WalkCall(p, _LabelHook(), nothing, args, h); ndrange = n, workgroupsize = L)
    w.label!(_WalkCall(p, _LabelCount(), nothing, args, h); ndrange = n, workgroupsize = L)
    w.label!(_WalkCall(p, _LabelRoots(), nothing, args, h); ndrange = n, workgroupsize = L)
    return nothing
end

"""The launches of the labeling in a round of `w`: 4 with `pieces`, else 0."""
_walk_label_launches(w::SiteWalk) = isempty(w.params.pieces) ? 0 : 4

"""The fold alone (the benchmark times it)."""
function _walk_fold_launch!(w::SiteWalk, h::H = WalkHooks(), args = nothing) where {H}
    n, L = w.chunks * w.lanes, w.lanes
    c = _WalkCall(w.bound, w.params, nothing, nothing, args, h)
    w.fold!(c; ndrange = n, workgroupsize = L)
    return nothing
end

"""The join of the add targets, only in a walk with record targets."""
function _walk_join_launch!(w::SiteWalk, h::H = WalkHooks(), args = nothing) where {H}
    w.buffers.tg === nothing && return nothing
    n, L = w.chunks * w.lanes, w.lanes
    w.join!(_WalkCall(w.params, nothing, nothing, args, h); ndrange = n, workgroupsize = L)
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

"""The events walked, a prefix of the list (after the regions)."""
@inline _walk_walked(p) = Int(@inbounds p.wtot[_WALK_EVENTS])     # bounds: wtot has 3

"""The daughter of list entry `k` (the free slot it takes), 0 for an event without
daughters: in the list's first run, only a fallback event whose daughter fits has one
(`first[k] = -(D + 1)`, the scan's encoding)."""
@inline function _walk_daughter(p, k)
    # bounds: totals has 7 entries, k ≤ m ≤ the length of first; a listed event with a
    # daughter has its free rank ≤ the daughters allocated ≤ the free slots listed, ≤ the
    # capacity
    z = @inbounds p.stotals[_ALLOC_NO_DAUGHTERS]
    j = @inbounds p.first[k]
    r = ifelse(k > z, j + Int32(1), -j)
    return r > Int32(0) ? @inbounds(p.free[r]) : Int32(0)
end

"""The record target `(t, add)` of list entry `k` with daughter `d`: in a walk without
record targets, the daughter (set) or the medium; else the code the regions stored (a
target that breaks the rules reads as the medium; the regions set the status)."""
@inline _walk_target(p, k, d) = _walk_decode_target(p.tg, k, d)
@inline _walk_decode_target(::Nothing, k, d) = (d % Int32, false)
@inline function _walk_decode_target(tg, k, d)
    # bounds: k ≤ m ≤ the capacity, the length of code
    t = @inbounds tg.code[k]
    bad = t == typemin(Int32)
    return ifelse(bad, Int32(0), abs(t)), (t < Int32(0)) & !bad
end

"""The new owner and kind `(n, κ)` that `g` gives, as `Int32`: the medium (`n = 0`) has
kind 0 whatever `κ`, so a rule cannot change the medium's counts."""
@inline function _walk_new(nk)
    n = nk[1] % Int32
    return n, ifelse(n == Int32(0), Int32(0), nk[2] % Int32)
end

"""
Whether pass 2 replays pass 1's decisions for rule `g`: `Val(true)` or `Val(false)` (the
default). A rule that replays has a fixed decision at every site for the round, runs pass
2 only after pass 1 of the same round, and gives the kind of a new owner `n` of event `e`
by `_walk_replay_kind(g, e, n)`. Pass 2 then reads the new owner that pass 1 stored at the
site (`newowner`) instead of calling `g`. A site that pass 2 moved into event cell `c`
from another event holds `c` there, so it stays with `c`, as `g` must keep it.
"""
_walk_replays(g) = Val(false)

"""The new owner and kind of site `i` of event `e` in pass 2: from `g`, or the new owner
that pass 1 stored (`Val(true)`, `_walk_replays`)."""
@inline function _walk_new_at(::Val{false}, g::G, p, e, i, x) where {G}
    return _walk_new(@inline g(e, i, x))
end
@inline function _walk_new_at(::Val{true}, g::G, p, e, i, x) where {G}
    # bounds: i is a site of the lattice, ≤ the length of newowner
    n = @inbounds(p.newowner[i]) % Int32
    return _walk_new((n, _walk_replay_kind(g, e, n)))
end

"""Whether the round is valid so far (pass 2 and the fold write only then)."""
@inline _walk_valid(p) = @inbounds(p.wtot[_WALK_STATUS]) == 0

"""
    _walk_region(boxes, c, lattice) -> NTuple{N, (first, length, axis length)}

The region of cell `c`'s box, per axis: the first coordinate (1-based), the number of
coordinates and the axis length. On a periodic axis the region takes the box's frame with
the smaller span (frame 0 on a tie), its least coordinate mapped back to frame 0; the
coordinates then wrap past the axis length at most once, and a span of the axis length is
the whole axis. A closed axis takes frame 0. An empty box has length 0 on every axis.
"""
@inline function _walk_region(b, c, lat::Lattice{N}) where {N}
    # bounds: c ≤ the capacity columns; k, N + k ≤ 2N, the rows of the box arrays
    empty = @inbounds(b.lo[1, c]) > @inbounds(b.hi[1, c])
    return ntuple(Val(N)) do k
        E = lat.dims[k]
        lo0, hi0 = Int(@inbounds b.lo[k, c]), Int(@inbounds b.hi[k, c])
        lo1, hi1 = Int(@inbounds b.lo[N + k, c]), Int(@inbounds b.hi[N + k, c])
        s0, s1 = hi0 - lo0 + 1, hi1 - lo1 + 1
        if empty
            (1, 0, E)
        elseif lat.periodic[k] & (s1 < s0)
            x = lo1 - (E >> 1)          # frame 1 back to frame 0: x - h, mod E
            (ifelse(x < 0, x + E, x) + 1, s1, E)
        else
            (lo0 + 1, s0, E)
        end
    end
end

@inline _walk_region_size(reg::NTuple{N}) where {N} = prod(ntuple(k -> reg[k][2], Val(N)))

"""The offsets of point `r` (0-based) of a region, per axis (the first axis fastest)."""
@inline function _walk_decode(reg::NTuple{N}, r::Int) where {N}
    # unsigned: 0 ≤ r < the region's size, so every side is at least 1 (no throw)
    return ntuple(Val(N)) do k
        stride = prod(ntuple(m -> m < k ? reg[m][2] : 1, Val(N))) % UInt
        _urem(_udiv(r % UInt, stride), reg[k][2] % UInt) % Int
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

"""The axes `(d, e)`, `d ≤ e`, of moment pair `q` (the inverse of `_pair`). A closed form,
not a loop: for a constant `q` (an `ntuple` entry) it folds to constants, so the tuple
reads at `d` and `e` need no bounds check (a throw exit in device code). Row `j` of the
upper triangle ends at pair `jN - j(j - 1)/2`, so `d` is 1 plus the rows that end before
`q`."""
@inline function _pair_axes(::Val{N}, q) where {N}
    before = ntuple(j -> Int(q > j * N - ((j * (j - 1)) >> 1)), Val(N - 1))
    d = 1 + foldl(+, before; init = 0)
    return d, q - (d - 1) * N + (((d - 1) * (d - 2)) >> 1) + d - 1
end

# ---------------------------------------------------------------------------------------
# Regions: the region sizes, their exclusive scan and each event cell's list position, in
# one workgroup (the boxes are final only after the box pass's launch)

"""The list entries of lane `t`: `⌈m / L⌉` consecutive entries of the round's `m`."""
@inline function _walk_lane_events(p, t)
    m = _walk_events(p)
    return _lane_slots(1, t, max(1, cld(m, p.L)), m, p.L)
end

"""Lane `t`: each of its list entries `k` records its cell's list position, calls the
event hook and stores its region size in `off[k + 1]`; returns the lane's sum
(saturating)."""
@inline function _walk_lane_sizes!(p, h::H, args, t) where {H}
    I = eltype(p.off)
    s = zero(I)
    for k in _walk_lane_events(p, t)
        # bounds: k ≤ m ≤ the capacity, the length of list; c ≤ the capacity
        c = @inbounds p.list[k]
        @inbounds p.event_of[c] = k % Int32
        d = _walk_daughter(p, k)
        h.event(args, c, k, d)
        # a region holds at most the lattice's sites, below typemax of the site index type
        z = _walk_region_size(_walk_region(p.boxes, c, p.lat)) % I
        @inbounds p.off[k + 1] = z
        s = _sat_add(s, z)
    end
    return s
end

"""Lane `t`, after the walked prefix is known: each walked entry `k` of its entries calls
the target hook and stores its code (`_walk_code!`)."""
@inline _walk_lane_codes!(::Nothing, p, h::H, args, t) where {H} = nothing
@inline function _walk_lane_codes!(tg, p, h::H, args, t) where {H}
    m = _walk_walked(p)
    for k in _walk_lane_events(p, t)
        k > m && break
        # bounds: k ≤ m ≤ the capacity, the length of list
        c = @inbounds p.list[k]
        _walk_code!(tg, h, args, length(p.event_of), c, k, _walk_daughter(p, k))
    end
    return nothing
end

"""Entry `k` (cell `c`, daughter `d`) stores its record target's code (`_walk_tbufs`): an
event with a daughter must set it or decline it (the medium), and one without may target
the medium or a cell in `1:cap`, set or added to (the medium only set: it has no trackers
to add to); any other target stores `typemin(Int32)`."""
@inline _walk_code!(::Nothing, h::H, args, cap, c, k, d) where {H} = nothing
@inline function _walk_code!(tg, h::H, args, cap, c, k, d) where {H}
    t, add = h.target(args, c, k, d)
    u = Int(t)
    ok = ifelse(d > 0, ((u == d) | (u == 0)) & !add, (u >= ifelse(add, 1, 0)) & (u <= cap))
    # u ≤ cap < typemax(Int32) when ok
    code = ifelse(ok, ifelse(add, -(u % Int32), u % Int32), typemin(Int32))
    # bounds: k ≤ m ≤ the capacity, the length of code
    @inbounds tg.code[k] = code
    return nothing
end

"""
Lane `t`, after the walked prefix is known: each walked entry `k` of its entries with a
target pushes itself onto its target's list (an atomic exchange of the target's `top`;
the entry pushed first leads the target's join). It sets the status for a target that
breaks the rules, for two events on one target unless both add, for an add target that
is not live, for a set target other than the event's daughter that is not empty or that
a walked event changes, and with `pieces` for an add target that the labeling cannot
see whole (`org`: the hooks give an `origin`). An add target may itself be a walked
event cell: the fold takes its own deltas, the join then adds its events' (see
`_walk_fold_event!`).
"""
@inline _walk_lane_push!(::Nothing, p, org, t) = nothing
@inline function _walk_lane_push!(tg, p, org, t)
    m = _walk_walked(p)
    bad = false
    for k in _walk_lane_events(p, t)
        k > m && break
        # bounds: k ≤ m ≤ the capacity, the length of code, next and lead
        code = @inbounds tg.code[k]
        code == Int32(0) && continue
        if code == typemin(Int32)
            bad = true
            continue
        end
        u = abs(code)
        # u in 1:capacity (`_walk_code!`), the length of top
        prev = Atomix.@atomicswap tg.top[u] = k % Int32
        @inbounds tg.next[k] = prev
        @inbounds tg.lead[k] = prev == Int32(0)
        # a second event on the target: both must add. `prev == 0` (the first push) is
        # no entry, so code is read only behind the branch
        if prev != Int32(0)
            # bounds: prev ≠ 0 is an entry pushed before, a walked entry in 1:m
            bad |= (code > Int32(0)) | (@inbounds(tg.code[prev]) > Int32(0))
        end
        # bounds: u ≤ the capacity, the length of the volume
        V = @inbounds p.volume[u]
        bad |= (code < Int32(0)) && V <= 0
        # a set target other than the daughter is an empty slot that no walked event has
        set = (code > Int32(0)) && _walk_daughter(p, k) == Int32(0)
        bad |= set && (V != 0 || _walk_touched(p, u))
        # the labeling sees only the regions: an add target keeps sites outside its
        # event's region, which only its own region (walked) and an `origin` cover
        bad |= (code < Int32(0)) && !isempty(p.pieces) && !(org && _walk_touched(p, u))
    end
    # bounds: wtot has 3 entries
    bad && (@inbounds p.wtot[_WALK_STATUS] = one(eltype(p.wtot)))
    return nothing
end

"""The walked prefix of the regions: its items `S` and its events `m′` (both 0 when the
scan's status is set)."""
@inline function _walk_walked_set!(p, S, m)
    # bounds: the scan's totals have 7 entries, wtot 3
    ok = @inbounds(p.stotals[_ALLOC_STATUS]) == Int32(0)
    I = eltype(p.wtot)
    @inbounds p.wtot[_WALK_ITEMS] = ifelse(ok, S % I, zero(I))
    @inbounds p.wtot[_WALK_EVENTS] = ifelse(ok, m % I, zero(I))
    return nothing
end

"""Lane `t` replaces the sizes of its entries (its own stores) by their inclusive
prefixes: `off[k + 1]` becomes the first item after event `k` (saturating). The lane
whose entry `k` first reaches the bound `items` writes the walked prefix, `k - 1`
events; when the whole list stays below the bound, lane 1 writes it, all `m` events.
Exactly one lane writes it. Lane 1 also writes the status and `off[1] = 0`."""
@inline function _walk_lane_offsets!(p, lds, t)
    B = p.items
    run = _lane_prefix(lds, t, p.steps, Val(1))[1]
    for k in _walk_lane_events(p, t)
        # bounds: k ≤ m, and off holds capacity + 1 entries
        prev = run
        run = _sat_add(run, @inbounds p.off[k + 1])
        @inbounds p.off[k + 1] = run
        ((prev < B) & (run >= B)) && _walk_walked_set!(p, prev, k - 1)
    end
    if t == 1
        S = _lane_total(lds, p.steps, p.L, Val(1))[1]
        S < B && _walk_walked_set!(p, S, _walk_events(p))
        # bounds: wtot has 3 entries, off at least 1
        @inbounds p.wtot[_WALK_STATUS] =
            (@inbounds(p.stotals[_ALLOC_STATUS]) != Int32(0)) % eltype(p.wtot)
        @inbounds p.off[1] = zero(eltype(p.off))
        _walk_w3_reset!(p.w3)
        _walk_w3_reset!(p.cw)
    end
    return nothing
end

# the third cells' list emptied before pass 1 (the fold of the last round has read it)
@inline _walk_w3_reset!(::Nothing) = nothing
@inline _walk_w3_reset!(w3) = (@inbounds w3.n[1] = Int32(0); nothing)   # n has 1 entry

"""
The regions, one workgroup of `L` lanes, each with `⌈m / L⌉` consecutive list entries:
the event hook, the region sizes, their inclusive scan (the first item of every event,
`off[k]`, with `off[1] = 0`) and the totals: the walked prefix (its items `S` and its
events) and the status (the scan's status); then the walked events' record targets, and
after a barrier their pushes onto their targets' lists.
"""
@kernel function _walk_regions!(c::_WalkCall{M}) where {M}
    lds = @localmem eltype(c.p.off) (M, 1, 2)
    t = @index(Local, Linear)
    _groupsize_set!(c.p.gsz, @index(Group, Linear), t, prod(@groupsize()))
    _lds_set!(lds, t, 1, (_walk_lane_sizes!(c.p, c.h, c.args, t),))
    @synchronize
    for k in 1:c.p.steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k, Val(1))
        @synchronize
    end
    _walk_lane_offsets!(c.p, lds, @index(Local, Linear))
    @synchronize
    _walk_lane_codes!(c.p.tg, c.p, c.h, c.args, @index(Local, Linear))
    @synchronize
    _walk_lane_push!(c.p.tg, c.p, _walk_origins(c.h), @index(Local, Linear))
end

# ---------------------------------------------------------------------------------------
# The exact boxes: one pass over the lattice in a round with events

"""
Lane `t` of workgroup `wg` takes every `W`-th site of its workgroup's consecutive sites of
the lattice, from the `t`-th (`G` chunks of `W` lanes; none when the round lists no
event), so the workgroup's lanes read neighboring sites together. It adds the coordinates
(both frames, file header "Boxes") of every site whose owner's event proceeds to a run
box. Within a row only the first axis changes, so a row keeps the first-axis bounds of the
run's cell in both frames and adds them once, at the row's end or when the run ends. The
run continues across sites of other owners and is added to the owner's box (atomic, read
first) when a site of another event cell starts a new run. Returns the last run:
`(cell, box)`, cell 0 for none.
"""
@inline function _walk_lane_boxes(p, wg, t, ::Val{N}) where {N}
    lat = p.lat
    E = nsites(lat)
    n1 = lat.dims[1]
    h1 = n1 >> 1                              # the frame-1 shift of the first axis
    W = p.W
    Q = cld(E, p.G)
    i = (wg - 1) * Q + (t - 1)                # the lane's next site, 0-based
    hi = ifelse(_walk_events(p) > 0, min(wg * Q, E), 0)
    o = _walk_decode(ntuple(k -> (1, lat.dims[k], lat.dims[k]), Val(N)), min(i, E - 1))
    I = eltype(p.boxes.lo)
    cc, b = Int32(0), _walk_box_empty(Val(N), I)
    r = _walk_run_empty(I)          # the run's first-axis bounds in this row, both frames
    lastq, lastok = Int32(0), false
    while i < hi
        m = min(cld(n1 - o[1], W), cld(hi - i, W))     # the lane's sites in this row
        for j in 0:(m - 1)
            # bounds: 0 ≤ i + j W < hi ≤ the sites, the length of the ownership
            q = _walk_owner(p.σ, i + j * W + 1)
            if (q != cc) & (q != Int32(0))
                ok = q == lastq ? lastok : _alloc_proceeds(p.proceed, q)
                lastq, lastok = q, ok
                if ok
                    b = _walk_row_add(b, r, o, lat)
                    cc != Int32(0) && _walk_box_merge!(p.boxes, cc, b)
                    cc, b = q, _walk_box_empty(Val(N), I)
                    r = _walk_run_empty(I)
                end
            end
            if (q == cc) & (cc != Int32(0))
                x0 = o[1] + j * W                       # < n1: the row's sites
                x1 = _walk_shift(x0, h1, n1)
                r = (
                    min(r[1], x0 % I), max(r[2], x0 % I),
                    min(r[3], x1 % I), max(r[4], x1 % I),
                )
            end
        end
        b = _walk_row_add(b, r, o, lat)
        r = _walk_run_empty(I)
        i += m * W
        o = _walk_skip(o, m * W, lat.dims)
    end
    return cc, b
end

"""Coordinate `x` (0-based, below `E`) in frame 1: `(x + h) mod E` with `h ≤ E ÷ 2`, by
one subtraction."""
@inline function _walk_shift(x, h, E)
    y = x + h
    return ifelse(y >= E, y - E, y)
end

"""An empty run of a row: the first-axis `(lo0, hi0, lo1, hi1)` in frames 0 and 1, of the
coordinate type `I`."""
@inline _walk_run_empty(::Type{I}) where {I} =
    (typemax(I), typemin(I), typemax(I), typemin(I))

"""Offsets `o` (0-based, first axis fastest) moved on by `s` sites, carried by subtraction
(no division: a lane's step from row to row spans few rows)."""
@inline function _walk_skip(o::NTuple{N, Int}, s::Int, dims) where {N}
    c = s
    for k in 1:N
        x = o[k] + c
        c = 0
        while x >= dims[k]
            x -= dims[k]
            c += 1
        end
        o = _with_entry(o, x, k)
    end
    return o
end

"""The tuple `o` with entry `k` replaced by `x`."""
@inline _with_entry(o::NTuple{N, Int}, x::Int, k::Int) where {N} =
    ntuple(j -> j == k ? x : o[j], Val(N))

"""Run box `b` grown by the sites of a row (`o`, the 0-based coordinates of the row's
first-axis start) whose first-axis bounds in both frames are `r` (`_walk_run_empty`;
nothing when `r` is empty). The other axes hold `o[k]` and its frame-1 coordinate."""
@inline function _walk_row_add(b, r, o::NTuple{N, Int}, lat) where {N}
    r[1] > r[2] && return b
    d = lat.dims
    I = eltype(r)
    x1 = ntuple(k -> _walk_shift(o[k], d[k] >> 1, d[k]) % I, Val(N))
    lo = (
        ntuple(k -> k == 1 ? r[1] : o[k] % I, Val(N))...,
        ntuple(k -> k == 1 ? r[3] : x1[k], Val(N))...,
    )
    hi = (
        ntuple(k -> k == 1 ? r[2] : o[k] % I, Val(N))...,
        ntuple(k -> k == 1 ? r[4] : x1[k], Val(N))...,
    )
    return (map(min, b[1], lo), map(max, b[2], hi))
end

"""An empty run box: `(lo, hi)`, each `2N` bounds of type `I` (frame 0 of every axis, then
frame 1)."""
@inline _walk_box_empty(::Val{N}, ::Type{I}) where {N, I} =
    (ntuple(_ -> typemax(I), Val(2N)), ntuple(_ -> typemin(I), Val(2N)))

"""Run box `b` added to the box of cell `c` (atomic min and max, each only when it
widens the box: most runs of a cell repeat its bounds). The atomics are relaxed: a bound
is a min or max, the same in any order, and only later launches read the boxes."""
@inline function _walk_box_merge!(bx, c, b::Tuple{NTuple{R}, NTuple{R}}) where {R}
    _walk_box_bound!(bx.lo, c, b[1], min)
    _walk_box_bound!(bx.hi, c, b[2], max)
    return nothing
end

"""The `R` bounds `v` added to column `c` of one side of the boxes, `a` (`op`: `min` for
`lo`, `max` for `hi`), each by an atomic only when it widens the bound. Unrolled, as
`_walk_atomic_rows!`."""
@inline function _walk_box_bound!(a, c, v::NTuple{R}, op::O) where {R, O}
    ntuple(Val(R)) do k
        # bounds: c ≤ the capacity, the columns of the boxes; k ≤ 2N, their rows
        w = @inbounds a[k, c]
        op(v[k], w) != w && _walk_atomic_bound!(a, k, c, v[k], op)
        nothing
    end
    return nothing
end
# bounds (both): the caller's
@inline function _walk_atomic_bound!(a, k, c, v, ::typeof(min))
    Atomix.@atomic :monotonic a[k, c] min v
    return nothing
end
@inline function _walk_atomic_bound!(a, k, c, v, ::typeof(max))
    Atomix.@atomic :monotonic a[k, c] max v
    return nothing
end

"""
The box pass (the launch before the regions): each lane's last run goes through an
in-place tree merge across the workgroup, in two rounds: the `lo` bounds, then the `hi`
bounds. At level `k` lane `t`, a multiple of `2^k`, takes lane `t - 2^(k - 1)`'s bounds
when both hold the same cell, and that lane drops out. Every lane left adds its bounds to
its cell's box. A cell over many consecutive lanes costs at most `⌊log₂ L⌋ + 1` atomics
per bound per workgroup, not one per lane. A round needs one buffer of `2N` bounds per
lane; a buffer of both sides of an `Int64` box at 1024 lanes exceeds the 64 KB of
workgroup memory of an AMD GPU. Each lane keeps its cell and its `hi` bounds for the
second round. A level's decision reads only cells that no earlier level cleared (its
lanes are even multiples of every earlier level's step), so both rounds merge the same
lanes. In a round without events every lane walks no site and nothing is written.
"""
@kernel function _walk_boxes!(c::_WalkCall{M, P, Val{N}}) where {M, P, N}
    ids = @localmem Int32 (M,)
    lds = @localmem eltype(c.p.boxes.lo) (M, 2N, 1)
    cell = @private Int32 (1,)
    high = @private eltype(c.p.boxes.hi) (2N,)
    wg = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(c.p.gsz, wg, t, prod(@groupsize()))
    c0, b0 = _walk_lane_boxes(c.p, wg, t, Val(N))
    # bounds: one entry of cell, 2N of high
    @inbounds cell[1] = c0
    _walk_tuple_set!(high, b0[2])
    # bounds: t ≤ the lanes ≤ M, the rows of ids and lds; their columns are 2N and 1
    @inbounds ids[t] = c0
    _lds_set!(lds, t, 1, b0[1])
    @synchronize
    for k in 1:c.p.steps
        tk = @index(Local, Linear)
        _box_merge_step!(ids, lds, tk, k, Val(2N), min)
        @synchronize
    end
    tz = @index(Local, Linear)
    _walk_box_tail!(c.p.boxes.lo, ids, lds, tz, Val(2N), min)
    @synchronize
    th = @index(Local, Linear)
    # bounds: as above
    @inbounds ids[th] = cell[1]
    _lds_set!(lds, th, 1, ntuple(j -> @inbounds(high[j]), Val(2N)))
    @synchronize
    for k in 1:c.p.steps
        tk = @index(Local, Linear)
        _box_merge_step!(ids, lds, tk, k, Val(2N), max)
        @synchronize
    end
    te = @index(Local, Linear)
    _walk_box_tail!(c.p.boxes.hi, ids, lds, te, Val(2N), max)
end

"""The entries of tuple `v` stored into `a` (a lane's private bounds)."""
@inline function _walk_tuple_set!(a, v::NTuple{R}) where {R}
    ntuple(Val(R)) do j
        @inbounds a[j] = v[j]           # bounds: j ≤ R, the length of a
        nothing
    end
    return nothing
end

"""Level `k` of the tree merge of the lanes' `R` bounds of one side (`op`: `min` for `lo`,
`max` for `hi`): lane `t`, a multiple of `2d` (`d = 2^(k - 1)`), takes lane `t - d`'s
bounds when both hold the same cell and sets lane `t - d`'s cell to 0 (min and max are
idempotent, so the merge is exact). In a level the lanes read and write disjoint rows, so
the merge needs no second buffer."""
@inline function _box_merge_step!(ids, lds, t, k, ::Val{R}, op::O) where {R, O}
    d = 1 << (k - 1)
    t % (2d) == 0 || return nothing
    # bounds: t ≤ the lanes, and t - d ≥ d ≥ 1 since t is a positive multiple of 2d
    c = @inbounds ids[t]
    ((c != Int32(0)) & (@inbounds(ids[t - d]) == c)) || return nothing
    v = map(op, _lds_get(lds, t, 1, Val(R)), _lds_get(lds, t - d, 1, Val(R)))
    _lds_set!(lds, t, 1, v)
    @inbounds ids[t - d] = Int32(0)
    return nothing
end

"""Each lane whose bounds no other lane took in the tree merge adds them to its cell's
side `a` of the boxes."""
@inline function _walk_box_tail!(a, ids, lds, t, ::Val{R}, op::O) where {R, O}
    # bounds: t ≤ the lanes ≤ M, the rows of ids and lds
    c = @inbounds ids[t]
    c == Int32(0) && return nothing
    _walk_box_bound!(a, c, _lds_get(lds, t, 1, Val(R)), op)
    return nothing
end

# ---------------------------------------------------------------------------------------
# The walk: a lane's items, event by event

struct _Pass1 end
struct _Pass2 end

"""
Lane `t` of workgroup `wg`: its items of the round, from one binary search for the first;
calls `_walk_event!` on each event's run of them.
"""
@inline function _walk_chunk!(op::O, p, f::F, g::G, args, h::H, wg, t) where {O, F, G, H}
    S = Int(@inbounds p.wtot[_WALK_ITEMS])
    S > 0 || return nothing
    # a round the regions found invalid writes nothing; one that pass 1 makes invalid
    # (some lanes may still add their third cells' deltas) writes no owner
    _walk_valid(p) || return nothing
    # unsigned: S > 0, and G, W ≥ 1 (`SiteWalk`), so no zero check (no throw)
    Q = _udiv((S - 1) % UInt, p.G % UInt) % Int + 1      # cld(S, G)
    V = _udiv((Q - 1) % UInt, p.W % UInt) % Int + 1      # cld(Q, W)
    lo = (wg - 1) * Q + (t - 1) * V
    hi = min(lo + V, wg * Q, S)
    lo < hi || return nothing
    k = _walk_search(p.off, _walk_walked(p), lo)
    it = lo
    while it < hi
        # bounds: k ≤ m′ (the events walked), since it < hi ≤ S = off[m′ + 1]
        base = Int(@inbounds p.off[k])
        r0, r1 = it - base, min(hi - base, Int(@inbounds p.off[k + 1]) - base)
        r1 > r0 && _walk_event!(op, p, f, g, args, h, k, wg, r0, r1)
        it = base + max(r0, r1)
        k += 1
    end
    return nothing
end

"""Items `r0` to `r1 - 1` of event `k`'s region (pass 2: the writes, the site hook and
the site minima, added once to the event's slot of workgroup `wg`)."""
@inline function _walk_event!(
        ::_Pass2, p, f::F, g::G, args, h::H, k, wg, r0, r1
    ) where {F, G, H}
    # bounds: k ≤ m ≤ the capacity, the length of list
    c = @inbounds p.list[k]
    e = f(args, c, k, _walk_daughter(p, k))
    reg = _walk_region(p.boxes, c, p.lat)
    o = _walk_decode(reg, r0)
    j = k + wg - 1
    mn = map(_MinEmpty(), p.mins)
    hb = map(_MinBound(j), p.mins)
    for _ in r0:(r1 - 1)
        x = _walk_coords(o, reg)
        i = linear_index(p.lat, x)
        # bounds: i is a site of the lattice, ≤ the length of the ownership
        if _walk_owner(p.σ, i) == c
            n, kn = _walk_new_at(_walk_replays(g), g, p, e, i, x)
            n != c && _walk_own!(p.σ, i, n)
            h.site(args, i, x, c, n, kn)
            # pass 2 runs only in a valid round: a moved site goes to the target
            mn = map(_MinSite(i, n == c, (n != c) & (n != Int32(0))), p.mins, mn, hb)
        end
        o = _walk_next(o, reg)
    end
    map(_MinFlush(j), p.mins, mn)
    return nothing
end

# ---------------------------------------------------------------------------------------
# Site minima: order-preserving integer keys, so the minima are exact atomic mins in any
# order. An integer is its own key; a float's bits, with the magnitude bits of a negative
# value flipped, order as the floats do (-0.0 before 0.0; the values must not be NaN).
# Flipping twice gives the bits back.

@inline _walk_min_key(v::Union{Int32, Int64}) = v
@inline _walk_min_key(v::Float32) = _walk_min_flip(reinterpret(Int32, v))
@inline _walk_min_key(v::Float64) = _walk_min_flip(reinterpret(Int64, v))
@inline _walk_min_flip(b::Signed) = b ⊻ ((b >> (8 * sizeof(b) - 1)) & typemax(b))
@inline _walk_min_value(::Type{T}, k::T) where {T <: Union{Int32, Int64}} = k
@inline _walk_min_value(::Type{Float32}, k::Int32) = reinterpret(Float32, _walk_min_flip(k))
@inline _walk_min_value(::Type{Float64}, k::Int64) = reinterpret(Float64, _walk_min_flip(k))
# the key of an empty minimum: the key of `typemax` (`recompute_site_min!`'s empty cell)
@inline _walk_min_empty(x) = _walk_min_key(typemax(eltype(x.min)))
# The empty value of a slot of partial minimum keys (`pmin`) for the empty key `z`: `z`
# for a 32-bit key. For a 64-bit key, the high word of `z` and the low word 0xFFFFFFFF
# (#252): pass 2 lowers the low word by an atomic minimum, so it starts above every key's
# low word. The value is `z` or above it, so the fold's minimum with `z` reads an empty
# slot as `z`.
@inline _min_slot_empty(z::Int32) = z
@inline _min_slot_empty(z::Int64) = _paired_join(typemax(UInt32), _paired_hi(z))

struct _MinEmpty end
@inline (::_MinEmpty)(x) = (_walk_min_empty(x), _walk_min_empty(x))

"""A run's minimum keys `(staying, moved)` of one tracker with site `i`: `stay`, it stays
with the event cell; `move`, it moves to the target. `h`: the least high words of the
slot's two rows (64-bit keys in pass 2: only a key with that high word counts), or
`nothing` (every key counts)."""
struct _MinSite
    i::Int
    stay::Bool
    move::Bool
end
@inline function (s::_MinSite)(x, m, h)
    # bounds: i ≤ the sites, the length of the values
    v = _walk_min_key(@inbounds x.values[s.i])
    a = ifelse(s.stay & _min_admits(h, 1, v), min(m[1], v), m[1])
    b = ifelse(s.move & _min_admits(h, 2, v), min(m[2], v), m[2])
    return a, b
end
@inline _min_admits(::Nothing, r, v) = true
@inline _min_admits(h::NTuple{2, Int32}, r, v) = _key_admits(h[r], v)

"""The least high words of slot `j`'s two rows of 64-bit keys, which pass 1 took (pass 2
reads them at the start of a run); `nothing` for 32-bit keys."""
struct _MinBound
    j::Int
end
@inline (b::_MinBound)(x) = _min_bound(x.pmin, b.j)
_min_bound(::AbstractArray, j) = nothing
# bounds: 2 rows; j ≤ capacity + G, the columns of pmin
_min_bound(a::_PairedArray, j) = (@inbounds(a.hi[1, j]), @inbounds(a.hi[2, j]))

"""Pass 1 at site `i`: the run's minimum keys of a tracker with 64-bit keys, for the high
words (`_MinFlushHigh`); a tracker with 32-bit keys takes its minima in pass 2 only."""
struct _MinHigh
    i::Int
    stay::Bool
    move::Bool
end
@inline (s::_MinHigh)(x, m) = _min_high(x.pmin, _MinSite(s.i, s.stay, s.move), x, m)
_min_high(::AbstractArray, s, x, m) = m
_min_high(::_PairedArray, s, x, m) = s(x, m, nothing)

"""Pass 1: a run's minimum keys into the high words of slot `j` (64-bit keys; an empty
key is not written)."""
struct _MinFlushHigh
    j::Int
end
@inline (f::_MinFlushHigh)(x, m) = _min_flush_high!(x.pmin, _walk_min_empty(x), f.j, m)
_min_flush_high!(::AbstractArray, z, j, m) = nothing
function _min_flush_high!(a::_PairedArray, z, j, m)
    # bounds: 2 rows; j ≤ capacity + G, the columns of pmin
    m[1] != z && _key_min_high!(a, (1, j), m[1])
    m[2] != z && _key_min_high!(a, (2, j), m[2])
    return nothing
end

"""Pass 2: a run's minimum keys into slot `j`: one atomic minimum of a 32-bit key, the low
word of a 64-bit key (its second pass; an empty key is not written)."""
struct _MinFlush
    j::Int
end
@inline (f::_MinFlush)(x, m) = _min_flush!(x.pmin, _walk_min_empty(x), f.j, m)
function _min_flush!(a::AbstractArray, z, j, m)
    # bounds: 2 rows; j ≤ capacity + G, the columns of pmin
    m[1] != z && _key_min!(a, (1, j), m[1])
    m[2] != z && _key_min!(a, (2, j), m[2])
    return nothing
end
function _min_flush!(a::_PairedArray, z, j, m)
    # bounds: as above
    m[1] != z && _key_min_low!(a, (1, j), m[1])
    m[2] != z && _key_min_low!(a, (2, j), m[2])
    return nothing
end

"""The zero deltas of a run (`m1`, `m2`: the moments about the event cell's anchor, empty
without moments; `m1t`, `m2t`: the moments about an add target's anchor, empty in a walk
without record targets; `wc`, `wt`: the weight units of the counts in float columns;
`ec`, `et`: the Euler deltas; `mins`: the empty minimum keys, in which pass 1 takes the
64-bit keys' minima for their high words and which the fold reads). A tracker the walk
does not keep has an empty tuple."""
@inline function _walk_zero(p, ::Lattice{N}) where {N}
    dc = map(_ZeroCounts{eltype(p.pint)}(), p.contacts)
    m1, m2 = _walk_zero_moments(p.pmom, Val(N))
    m1t, m2t = p.tg === nothing ? ((), ()) : (m1, m2)
    sums = map(_ZeroOf(), p.psum)
    wc = map(_ZeroUnits(), p.wcontacts)
    ec = map(_ -> _walk_zero_of(p.peu), p.euler)
    mins = map(_MinEmpty(), p.mins)
    return (;
        moved = zero(eltype(p.pint)), m1, m2, m1t, m2t, dc, dt = dc, sums, wc, wt = wc, ec,
        et = ec,
        mins,
    )
end
struct _ZeroOf end
@inline (::_ZeroOf)(a) = zero(eltype(a))
# the zero of a partial array's entries (the Euler partials; never read without them)
@inline _walk_zero_of(::Nothing) = Int32(0)
@inline _walk_zero_of(a) = zero(eltype(a))

"""The zero moment sums `(m1, m2)` in the partials' type; empty without moments."""
@inline _walk_zero_moments(::Nothing, ::Val) = ((), ())
@inline function _walk_zero_moments(pmom, ::Val{N}) where {N}
    TM = eltype(pmom)
    return ntuple(_ -> zero(TM), Val(N)), ntuple(_ -> zero(TM), Val(npairs(N)))
end

"""The anchor of cell `c` (`anchor`), `nothing` without moments."""
@inline _walk_anchor(::Nothing, c, ::Val) = nothing
@inline _walk_anchor(a, c, V::Val) = anchor((; anchor = a), c, V)
# a run's zero contact deltas, in the integer partials' type
struct _ZeroCounts{T} end
@inline (::_ZeroCounts{T})(grp) where {T} = map(_ -> zero(T), grp.masks)
struct _ZeroUnits end
@inline (::_ZeroUnits)(grp) = map(_ -> zero(eltype(grp.q)), grp.masks)
"""The third-cell units of cell `u` per count of a relation group, taken (cleared)."""
struct _TakeUnits{A}
    w3::A
    u::Int32
end
@inline function (f::_TakeUnits)(grp)
    rows = ntuple(j -> Int(grp.row) + j, Val(length(grp.masks)))
    return map(rows) do r
        # bounds: r ≤ nw, the rows of acc; u ≤ the capacity, its columns
        a = @inbounds f.w3.acc[r, f.u]
        @inbounds f.w3.acc[r, f.u] = zero(eltype(f.w3.acc))
        a
    end
end
struct _AddUnitSums end
@inline (::_AddUnitSums)(a, b) = map(+, a, b)
struct _AddFirst end
@inline (::_AddFirst)(a, r) = map(+, a, r[1])
struct _AddSecond end
@inline (::_AddSecond)(a, r) = map(+, a, r[2])

"""Items `r0` to `r1 - 1` of event `k`'s region (pass 1: the deltas), added once to the
event's slot of workgroup `wg`."""
@inline function _walk_event!(
        ::_Pass1, p, f::F, g::G, args, h::H, k, wg, r0, r1
    ) where {F, G, H}
    N = ndims(p.lat)
    c = @inbounds p.list[k]
    d = _walk_daughter(p, k)
    e = f(args, c, k, d)
    t, add = _walk_target(p, k, d)
    a = _walk_anchor(p.anchor, c, Val(N))
    # an add target keeps its anchor; its kind is the moved sites' kind (t ≥ 1 when add)
    at = add ? _walk_anchor(p.anchor, t, Val(N)) : a
    # j: c is itself an add target (it gains sites); tt: the add target is a walked event
    # cell (it loses sites); both only change the Euler attribution
    j = _walk_joined(p.tg, c)
    tt = add && _walk_touched(p, t)
    kc, kt = _owner_kind(p.kind, c), _owner_kind(p.kind, t)
    ev = (; c, t, add, j, tt, kc, kt, a, at)
    reg = _walk_region(p.boxes, c, p.lat)
    o = _walk_decode(reg, r0)
    acc = _walk_zero(p, p.lat)
    for _ in 1:(r1 - r0)                                 # r1 > r0 (`_walk_chunk!`)
        x = _walk_coords(o, reg)
        i = linear_index(p.lat, x)
        if _walk_owner(p.σ, i) == c
            acc = _walk_site(p, f, g, args, e, ev, i, x, acc)
        end
        o = _walk_next(o, reg)
    end
    _walk_flush!(p, acc, k + wg - 1)
    _walk_cluster_volume!(p.clusters, c, t, acc.moved)
    return nothing
end

# ---------------------------------------------------------------------------------------
# Cluster trackers: the sites and the surface of each label (`clusters`). A moved site
# changes the volume of its old and new owner's labels; the pairs of a touched site change
# the surface of the labels at both ends, counted once per pair as the half edges: at the
# touched site for an untouched neighbor, at the first site for two touched sites. Each
# change is an atomic add to the label's column.

# the label of owner `q` (the medium has none)
@inline _walk_lab(lab, q) = q == Int32(0) ? Int32(0) : @inbounds(lab[q])

# The owner of site `i` as a cell id, and its write: the ownership holds any integer type
# whose range covers the capacity (checked when the walk is built), so both conversions
# keep the value. Bounds: each caller passes a site `i` ≤ the sites, the length of σ.
@inline _walk_owner(σ, i) = @inbounds(σ[i]) % Int32
@inline _walk_own!(σ, i, n) = (@inbounds(σ[i] = n % eltype(σ)); nothing)

"""The `moved` sites of a run of event cell `c` into its target `t`, between their
labels, added to the labels' volume changes (row 2 of `w`, applied by the fold; no
cluster volume: nothing)."""
@inline _walk_cluster_volume!(::Nothing, c, t, moved) = nothing
@inline function _walk_cluster_volume!(cl, c, t, moved)
    return _walk_label_volume!(cl.volume, cl.w, cl.label, c, t, moved)
end
@inline _walk_label_volume!(::Nothing, w, lab, c, t, moved) = nothing
@inline function _walk_label_volume!(vol, w, lab, c, t, moved)
    moved == Int32(0) && return nothing
    # bounds: c and t are cell ids ≤ the capacity, the length of label
    a, b = _walk_lab(lab, c), _walk_lab(lab, t)
    a == b && return nothing
    U = eltype(w.acc)
    _walk_label_units!(w, a, -U(moved), 2)
    _walk_label_units!(w, b, U(moved), 2)
    return nothing
end

"""The surface changes of the pairs of touched site `w.x` (no surface: nothing)."""
@inline _walk_cluster_site!(::Nothing, w) = nothing
@inline function _walk_cluster_site!(cl, w)
    _walk_cluster_surface!(cl.surface, cl, w)
    return nothing
end
@inline _walk_cluster_surface!(::Nothing, cl, w) = nothing
@inline function _walk_cluster_surface!(surf, cl, w)
    f = _WalkClusterPair(w, cl.label, cl.w, cl.units)
    fold_neighbors(f, Int32(0), w.p.lat, w.x, w.i, cl.relation)
    return nothing
end

"""The pair `(x, y)` of a touched site `x` and its neighbor `y` (linear index `s`): the
change of the pair, `-1` at both labels when they differed before and `+1` when they
differ after (the medium has no surface), in pairs for an integer surface and in the
offset's weight units (`units`) for a float one, added to the labels' surface changes
(row 1 of `cw`, applied by the fold)."""
struct _WalkClusterPair{W, L, C, U}
    w::W
    lab::L
    cw::C
    units::U
end
@inline function (v::_WalkClusterPair)(acc, k, y, s)
    w, lab = v.w, v.lab
    # bounds: fold_neighbors passes linear indices of sites, ≤ the length of σ
    q = _walk_owner(w.p.σ, s)
    qn, _, _, touched = _walk_label(w, q, s, y)
    # a pair of two touched sites is counted at its first site
    (touched & (s < w.i)) && return acc
    a, b = _walk_lab(lab, w.c), _walk_lab(lab, q)
    an, bn = _walk_lab(lab, w.n), _walk_lab(lab, qn)
    ((a == an) & (b == bn)) && return acc
    q = _walk_pair_units(v.units, k)
    old, new = _walk_umul(Int32(a != b), q), _walk_umul(Int32(an != bn), q)
    _walk_label_units!(v.cw, a, -old, 1)
    _walk_label_units!(v.cw, b, -old, 1)
    _walk_label_units!(v.cw, an, new, 1)
    _walk_label_units!(v.cw, bn, new, 1)
    return acc
end
# the units of offset k: one per pair for an integer surface, else the relation's
@inline _walk_pair_units(::Nothing, k) = Int64(1)
# an integer count `δ` of pairs times the units `u` of their offset, in the units' type
@inline _walk_umul(δ, u::U) where {U} = U(δ) * u
# bounds: k ≤ length(relation) = length(u.q) (fold_neighbors passes k)
@inline _walk_pair_units(u, k) = @inbounds u.q[k]
"""Add `x` to row `row` of label `L`'s changes and list the label (not the medium)."""
@inline function _walk_label_units!(w, L, x, row)
    ((L != Int32(0)) & !iszero(x)) || return nothing
    # bounds: a label is a cell id ≤ the capacity, the columns of acc; row ≤ 2, its rows
    _atomic_add!(w.acc, (row, L), x)
    _walk_w3_list!(w, L)
    return nothing
end

"""The deltas of site `i` (coordinates `x`) of event cell `ev.c`, added to `acc`."""
@inline function _walk_site(p, f::F, g::G, args, e, ev, i, x, acc) where {F, G}
    N = ndims(p.lat)
    n, kn = _walk_new(@inline g(e, i, x))
    # pass 2 reads it back when the rule replays (`_walk_new_at`)
    _walk_own!(p.newowner, i, n)
    mv = n != ev.c
    # a moved site goes to the event's target, into an add target with its kind
    bad = mv & ((n != ev.t) | (ev.add & (kn != ev.kt)))
    # bounds: wtot has 2 entries
    bad && (@inbounds p.wtot[_WALK_STATUS] = one(eltype(p.wtot)))
    m1, m2 = _walk_moments(acc.m1, acc.m2, p.lat, x, ev.a, mv)
    m1t, m2t = if ev.add
        _walk_moments(acc.m1t, acc.m2t, p.lat, x, ev.at, mv)
    else
        acc.m1t, acc.m2t
    end
    nb = _WalkNeighbors(p, f, g, args, e, ev.c, n, ev.kc, kn, x, i)
    cs = map(nb, p.contacts)
    ws = map(_WalkWeighted(nb), p.wcontacts)
    sums = map(_SiteValue(i, mv), p.sums, acc.sums)
    ec, et = _walk_euler_site(p.euler, nb, ev, acc.ec, acc.et)
    _walk_cluster_site!(p.clusters, nb)
    return (;
        moved = acc.moved + Int32(mv), m1, m2, m1t, m2t,
        dc = map(_AddFirst(), acc.dc, cs), dt = map(_AddSecond(), acc.dt, cs), sums,
        wc = map(_AddFirst(), acc.wc, ws), wt = map(_AddSecond(), acc.wt, ws), ec, et,
        mins = map(_MinHigh(i, !mv, mv & (n != Int32(0))), p.mins, acc.mins),
    )
end

"""The moment sums `(m1, m2)` plus, for a moved site (`mv`) at `x`, its offset `δ` from
anchor `a`, in the sums' type; empty sums stay empty (no moments, or no record target),
and then nothing reads `a`."""
@inline _walk_moments(m1::Tuple{}, m2::Tuple{}, lat, x, a, mv) = (m1, m2)
@inline function _walk_moments(m1::NTuple{N}, m2, lat, x, a, mv) where {N}
    TM = eltype(m1)
    δ = min_image(lat, x, a)
    a = ntuple(q -> m1[q] + ifelse(mv, δ[q] % TM, zero(TM)), Val(N))
    b = ntuple(Val(npairs(N))) do q
        u, v = _pair_axes(Val(N), q)
        m2[q] + ifelse(mv, (δ[u] * δ[v]) % TM, zero(TM))
    end
    return a, b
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
    q = _walk_owner(w.p.σ, s)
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
    # bounds: q ≠ 0 (the caller's test) is an owner from the ownership, ≤ the capacity =
    # length(count)
    δ != Int32(0) && @inbounds Atomix.@atomic count[h.q] += δ % eltype(count)
    return nothing
end

"""The old kind, new owner, new kind and whether the event of the owner `q` of neighbor
`s` (coordinates `y`) is walked: `(new owner, old kind, new kind, touched)`."""
@inline function _walk_label(w::_WalkNeighbors, q, s, y)
    p = w.p
    if q == w.c
        n, kn = _walk_new(@inline w.g(w.e, s, y))
        return n, w.kc, kn, true
    elseif q == Int32(0)
        return Int32(0), Int32(0), Int32(0), false
    elseif _walk_touched(p, q)
        # bounds: q's event is walked, so it is listed and event_of[q] ≤ m
        k = Int(@inbounds p.event_of[q])
        n, kn = _walk_new(w.g(w.f(w.args, q, k, _walk_daughter(p, k)), s, y))
        return n, _owner_kind(p.kind, q), kn, true
    else
        kq = _owner_kind(p.kind, q)
        return q, kq, kq, false
    end
end

"""Whether cell `q` (not the medium) is walked this round: its event proceeds, and its
list position is in the walked prefix."""
@inline function _walk_touched(p, q)
    _alloc_proceeds(p.proceed, q) || return false
    # bounds: q's event proceeds, so it is listed and event_of[q] was set this round
    return Int(@inbounds p.event_of[q]) <= _walk_walked(p)
end

"""
The neighbors of a touched site for the counts in float columns of one relation: as
`_WalkNeighbors`, with each pair's change in the relation's integer weight units (the
kind bit times the offset's units, in `Int64`, so the sums are exact in any order; in
floats under the negative control of `_units_for`). The change of a reverse pair `(y, x)`,
`y` untouched, goes to the units of `y`'s owner, a third cell, which the fold converts
once (`_walk_w3`).
"""
struct _WalkWeighted{W}
    w::W
end
@inline function (v::_WalkWeighted)(grp)
    w = v.w
    z = map(_ -> zero(eltype(grp.q)), grp.masks)
    return fold_neighbors(_WalkWPair(w, grp), (z, z), w.p.lat, w.x, w.i, grp.relation)
end

struct _WalkWPair{W, R}
    w::W
    grp::R
end
@inline function (v::_WalkWPair)(acc, k, y, s)
    w, grp = v.w, v.grp
    dc, dt = acc
    # bounds: fold_neighbors passes linear indices of sites, ≤ the length of σ
    q = _walk_owner(w.p.σ, s)
    qn, kqo, kqn, touched = _walk_label(w, q, s, y)
    h = _WalkEdge(q, qn, kqo, kqn, w.c, w.n, w.kc, w.kn)
    # bounds: k ≤ length(relation), the length of the units (fold_neighbors passes k)
    u = @inbounds grp.q[k]
    r = map(h, grp.masks)
    dc = map(_AddUnits(u, 1), dc, r)
    dt = map(_AddUnits(u, 2), dt, r)
    if !touched & (q != Int32(0))
        rows = ntuple(j -> Int(grp.row) + j, Val(length(grp.masks)))
        map(_WalkWReverse(h, u, w.p.w3), grp.masks, rows)
        _walk_w3_list!(w.p.w3, q)
    end
    return (dc, dt)
end

struct _AddUnits{U}
    u::U
    side::Int
end
@inline (a::_AddUnits)(v, r) = v + _walk_umul(ifelse(a.side == 1, r[1], r[2]), a.u)

"""The change of the reverse edge `(y, x)`, `y` untouched, in units `u`, added to the
third-cell units of its owner (count row `row`)."""
struct _WalkWReverse{A, U}
    h::_WalkEdge
    u::U
    w3::A
end
@inline function (r::_WalkWReverse)(mask, row)
    h = r.h
    δ = ifelse(h.q != h.n, _kind_bit(mask, h.kn), Int32(0)) - _kind_bit(mask, h.kc)
    # bounds: row ≤ nw, the rows of acc; q is an owner, ≤ the capacity, its columns
    δ != Int32(0) && _atomic_add!(r.w3.acc, (row, h.q), _walk_umul(δ, r.u))
    return nothing
end

"""List third cell `q` once per round (an atomic exchange of its mark; read first, as
most pairs meet a cell already listed)."""
@inline function _walk_w3_list!(w3, q)
    # bounds: q ≤ the capacity, the length of mark and list; n has 1 entry, and each
    # cell is listed once, so n ≤ the capacity
    @inbounds(w3.mark[q]) != Int32(0) && return nothing
    prev = @inbounds Atomix.@atomicswap w3.mark[q] = Int32(1)
    if prev == Int32(0)
        j = @inbounds Atomix.@atomic w3.n[1] += Int32(1)
        @inbounds w3.list[j] = q
    end
    return nothing
end

# ---------------------------------------------------------------------------------------
# Euler: local element deltas. χ of a cell is a signed count of the complex cells its
# sites span (`euler.jl`). Each complex cell is an element: a box of sites, of extent 1 or
# 2 on each axis, with a sign; under `:face` (and on the hexagonal lattice: sites, edges
# and triangles) it belongs to a cell that owns all its sites, under `:full` (the closed
# unit voxels) to every cell that owns one of them. A site lies in the 3^N elements of its
# 3^N box that hold it (13 on the hexagonal lattice). Positions of the box are bits
# `Σ_d (o_d + 1)·3^(d-1)` of a mask; a position off a closed face or outside the domain
# sets no bit.
#
# Attribution: only the event cells and their targets change χ (third cells keep their
# sites). A cell `u` may lose sites (its event is walked) and gain sites (it is an add
# target); an element `E` whose membership in `u` changes holds a site of `u` before or
# after the round, and it is counted once for `u`, at the first such site (linear index).
# Pass 1 at a site `x` of `c` adds, for each element `E` holding `x`, the change of `c`'s
# membership when no site of `E` before `x` is owned by `c` before or after, and the
# change of `t`'s membership when `x` moves to `t` and no site of `E` before `x` moves to
# `t` (nor, when `t`'s own event is walked, is owned by `t` before: `t`'s event counts
# those elements). The deltas go to the event's partials; their sums are exact integers
# in any order. On a periodic
# axis of length 2 the sites before and after `x` coincide but an element holds distinct
# sites; length 1 is refused (`check_shell_lattice`).

const _WALK_POW3 = (1, 3, 9, 27)

"""The elements of the 3^N box that hold its center, as `(mask, sign, top)`: per axis
the center alone, or with the site before or after it; `top`, extent 2 on every axis.
`full`: the signs of the closed-voxel complex, `(-1)^(N - k)` for `k` axes of extent 2
(else `(-1)^k`)."""
function _walk_box_elements(N, full::Bool)
    els = Tuple{UInt32, Int32, Bool}[]
    for a in Iterators.product(ntuple(_ -> 0:2, N)...)
        m = UInt32(0)
        span = map(v -> (v == 0 ? (0,) : v == 1 ? (-1, 0) : (0, 1)), a)
        for o in Iterators.product(span...)
            m |= UInt32(1) << sum((o[d] + 1) * _WALK_POW3[d] for d in 1:N)
        end
        k = count(!=(0), a)
        push!(els, (m, Int32(isodd(full ? N - k : k) ? -1 : 1), k == N))
    end
    return Tuple(els)
end
"""The hexagonal elements that hold a site: the site, its 6 edges and the 6 triangles of
neighboring edge pairs (`top`)."""
function _walk_hex_elements()
    bit(o) = UInt32(1) << ((o[1] + 1) + 3 * (o[2] + 1))
    v = bit((0, 0))
    edges = map(o -> (v | bit(o), Int32(-1), false), _HEX_SHELL)
    tris = ntuple(6) do j
        (v | bit(_HEX_SHELL[j]) | bit(_HEX_SHELL[mod1(j + 1, 6)]), Int32(1), true)
    end
    return ((v, Int32(1), false), edges..., tris...)
end
const _WALK_EULER_SQUARE = (_walk_box_elements(2, false), _walk_box_elements(2, true))
const _WALK_EULER_CUBE = (_walk_box_elements(3, false), _walk_box_elements(3, true))
const _WALK_EULER_HEX = _walk_hex_elements()

"""The elements of `adjacency` on the lattice and whether one site makes a member
(`Val(true)`, `:full`) or all of them (`Val(false)`)."""
@inline _walk_euler_elements(::Lattice{2, M, Hexagonal}, ::Val{:face}) where {M} =
    (_WALK_EULER_HEX, Val(false))
@inline _walk_euler_elements(::Lattice{2, M, Hexagonal}, ::Val{:full}) where {M} =
    (_WALK_EULER_HEX, Val(false))
@inline _walk_euler_elements(::Lattice{2}, ::Val{:face}) =
    (_WALK_EULER_SQUARE[1], Val(false))
@inline _walk_euler_elements(::Lattice{2}, ::Val{:full}) =
    (_WALK_EULER_SQUARE[2], Val(true))
@inline _walk_euler_elements(::Lattice{3}, ::Val{:face}) = (_WALK_EULER_CUBE[1], Val(false))
@inline _walk_euler_elements(::Lattice{3}, ::Val{:full}) = (_WALK_EULER_CUBE[2], Val(true))
# the box positions some element holds (the hexagonal box leaves out (1, 1), (-1, -1))
@inline _walk_euler_used(::Lattice{2, M, Hexagonal}) where {M} = UInt32(0x00fe)
@inline _walk_euler_used(::Lattice{2}) = UInt32(0x01ff)
@inline _walk_euler_used(::Lattice{3}) = UInt32(0x07ffffff)

@inline _walk_member(E, m, ::Val{true}) = Int32((E & m) != UInt32(0))
@inline _walk_member(E, m, ::Val{false}) = Int32((E & ~m) == UInt32(0))
@inline _walk_pick3(k, t) = ifelse(k == 0, t[1], ifelse(k == 1, t[2], t[3]))
@inline _walk_ctl(::Val{C}) where {C} = C
# the base-3 digits of box position `pos`, one per axis (a function of its own, so that the
# loop's counter is not captured by the closure)
@inline function _walk_digits(pos, ::Val{N}) where {N}
    return ntuple(d -> rem(div(pos, _WALK_POW3[d]), 3), Val(N))
end

"""The coordinates of axis `d` of the 3^N box around `x`: `x[d] - 1`, `x[d]`, `x[d] + 1`,
wrapped or clamped as `_box_axis`."""
@inline function _walk_axis_coords(lat::Lattice, x, d)
    n = lat.dims[d]
    p = lat.periodic[d]
    v = x[d]
    return ifelse(v > 1, v - 1, ifelse(p, n, 1)), v, ifelse(v < n, v + 1, ifelse(p, 1, n))
end

"""The Euler deltas of site `w.x` of event cell `w.c` (new owner `w.n`), added to the
event cell's `ec` and the target's `et`, one per Euler column."""
@inline _walk_euler_site(::Tuple{}, w, ev, ec, et) = (ec, et)
@inline function _walk_euler_site(eu::Tuple, w, ev, ec, et)
    m = _walk_euler_masks(w, ev)
    lat = w.p.lat
    ec = map(_EulerDelta(lat, m.oc, m.nc, (m.oc | m.nc) & m.lt), eu, ec)
    # a site that moves to the target: the target's deltas, at the first moving site, or at
    # the first site of the target's own when its event is walked (it counts those)
    if (ev.t != Int32(0)) & (w.n == ev.t)
        tl = ifelse(ev.tt, m.ot | m.nt, m.nt & ~m.ot) & m.lt
        et = map(_EulerDelta(lat, m.ot, m.nt, tl), eu, et)
    end
    return ec, et
end

"""
The masks of the 3^N box around site `w.x` (linear index `w.i`): `oc`, `nc`, the
positions the event cell owns before and after the round; `ot`, `nt`, the same for the
target `ev.t` (none for the medium); `lt`, the positions before `w.i`. The new owners
come from the rule: `g` at the event cell's sites and, when the target is added to or the
event cell is itself an add target, `f` and `g` at the sites of the other walked events
(which may move sites to either). One loop
over the positions (not unrolled: each iteration may call the rule).
"""
@inline function _walk_euler_masks(w::_WalkNeighbors, ev)
    p = w.p
    lat = p.lat
    N = ndims(lat)
    P = _WALK_POW3[N + 1]
    C = (P - 1) >> 1
    x, i, c, t, n = w.x, w.i, w.c, ev.t, w.n
    ax = ntuple(d -> _box_axis(lat, x, d), Val(N))
    cx = ntuple(d -> _walk_axis_coords(lat, x, d), Val(N))
    used = _walk_euler_used(lat)
    live = t != Int32(0)
    z = UInt32(0)
    b0 = UInt32(1) << C
    oc, nc = b0, ifelse(n == c, b0, z)
    ot, nt, lt = z, ifelse(live & (n == t), b0, z), z
    pos = 0
    while pos < P
        b = UInt32(1) << pos
        if ((used & b) != z) & (pos != C)
            dg = _walk_digits(pos, Val(N))
            # s is in 1:nsites (each axis term is clamped onto the lattice), so the load
            # is safe even off a closed face, where `inside` discards it
            s = 1 + sum(ntuple(d -> _walk_pick3(dg[d], ax[d][1]), Val(N)))
            inside = all(ntuple(d -> _walk_pick3(dg[d], ax[d][2]), Val(N)))
            if inside && _mask_at(lat.mask, s)
                y = ntuple(d -> _walk_pick3(dg[d], cx[d]), Val(N))
                # bounds: s ≤ the sites, the length of σ
                q = _walk_owner(p.σ, s)
                nq = _walk_euler_new(w, ev, q, s, y)
                oc |= ifelse(q == c, b, z)
                nc |= ifelse(nq == c, b, z)
                ot |= ifelse(live & (q == t), b, z)
                nt |= ifelse(live & (nq == t), b, z)
                lt |= ifelse(s < i, b, z)
            end
        end
        pos += 1
    end
    return (; oc, nc, ot, nt, lt)
end

"""The new owner of site `s` (coordinates `y`, owner `q`) as the Euler masks need it:
from `g` at the event cell's sites; from the other walked events only when the target
is added to or the event cell is itself an add target (a set target takes sites from
its own event alone); else the owner."""
@inline function _walk_euler_new(w::_WalkNeighbors, ev, q, s, y)
    p = w.p
    if q == w.c
        return _walk_new(@inline w.g(w.e, s, y))[1]
    elseif (ev.add | ev.j) & (q != Int32(0)) && _walk_touched(p, q)
        # bounds: q's event is walked, so it is listed and event_of[q] ≤ m
        k = Int(@inbounds p.event_of[q])
        return _walk_new(w.g(w.f(w.args, q, k, _walk_daughter(p, k)), s, y))[1]
    end
    return q
end

"""One Euler column's delta at a site, added to `a`: the signed membership changes
(`mo` before, `mn` after) of the elements that hold no position of `earlier`. The
element loop is unrolled (constant masks)."""
struct _EulerDelta{L}
    lat::L
    mo::UInt32
    mn::UInt32
    earlier::UInt32
end
@inline function (d::_EulerDelta)(x, a)
    els, any = _walk_euler_elements(d.lat, x.adj)
    ctl = _walk_ctl(x.ctl)
    # `reduce(+)`, not `sum`: `sum` widens `Int32` to `Int`, which would change the type
    # of the run's accumulator
    return a + reduce(+, map(_EulerElement(d.mo, d.mn, d.earlier, any, ctl), els))
end
struct _EulerElement{A}
    mo::UInt32
    mn::UInt32
    earlier::UInt32
    any::A
    ctl::Int
end
@inline function (e::_EulerElement)(el)
    E, sgn, top = el
    first = ((E & e.earlier) == UInt32(0)) | (e.ctl == 2)
    keep = !(top & (e.ctl == 1))
    δ = _walk_member(E, e.mn, e.any) - _walk_member(E, e.mo, e.any)
    return ifelse(first & keep, sgn * δ, Int32(0))
end

"""Add a run's deltas to slot `j` (atomic: several lanes of a device workgroup share it)."""
@inline function _walk_flush!(p, acc, j)
    N = ndims(p.lat)
    pint, pmom = p.pint, p.pmom
    # bounds: j ≤ capacity + G columns; rows 1 + 2nc of pint and N + npairs(N) of pmom
    acc.moved != 0 && _atomic_add!(pint, (1, j), acc.moved)
    map(_FlushCounts(pint, j, p.nc), p.contacts, acc.dc, acc.dt)
    _walk_atomic_rows!(pmom, acc.m1, 0, j)
    _walk_atomic_rows!(pmom, acc.m2, N, j)
    _walk_moments_flush!(p.tg, acc.m1t, acc.m2t, j)
    map(_FlushSum(j), p.psum, acc.sums)
    _walk_units_flush!(p.pw, p.wcontacts, acc.wc, acc.wt, j)
    # bounds: rows 2·length(euler) of peu (an empty tuple writes nothing)
    _walk_atomic_rows!(p.peu, acc.ec, 0, j)
    _walk_atomic_rows!(p.peu, acc.et, length(p.euler), j)
    map(_MinFlushHigh(j), p.mins, acc.mins)
    return nothing
end

"""Add the weight units of the counts in float columns to slot `j`: count `q` of a group
has rows `row + q` (its event cell) and `nw + row + q` (its target)."""
@inline _walk_units_flush!(::Nothing, grps, wc, wt, j) = nothing
@inline function _walk_units_flush!(pw, grps, wc, wt, j)
    nw = size(pw, 1) >> 1
    map(grps, wc, wt) do grp, a, b
        # rows row + q and nw + row + q ≤ 2nw, the rows of pw
        _walk_atomic_rows!(pw, a, Int(grp.row), j)
        _walk_atomic_rows!(pw, b, nw + Int(grp.row), j)
    end
    return nothing
end

"""Add a run's moments about its add target to slot `j` of the target partials."""
@inline _walk_moments_flush!(::Nothing, m1t, m2t, j) = nothing
@inline function _walk_moments_flush!(tg::NamedTuple, m1t::NTuple{N}, m2t, j) where {N}
    _walk_atomic_rows!(tg.pmom, m1t, 0, j)
    _walk_atomic_rows!(tg.pmom, m2t, N, j)
    return nothing
end

"""Atomically add each nonzero entry `v[q]` to `a[base + q, j]`. The loop is unrolled
(`ntuple`), as every loop of the walk over a tuple: a tuple read at a loop index goes
through device scratch memory, which gave wrong partials on ROCm in a large pass-1
kernel."""
@inline function _walk_atomic_rows!(a, v::NTuple{K}, base, j) where {K}
    ntuple(Val(K)) do q
        x = v[q]
        # bounds: base + q ≤ the rows of a (the caller's); j ≤ its columns
        x != 0 && _atomic_add!(a, (base + q, j), x)
        nothing
    end
    return nothing
end

"""Column `c` of `a` combined with `v` row by row, `a[q, c] = op(a[q, c], v[q])`
(unrolled, as `_walk_atomic_rows!`)."""
@inline function _walk_rows!(op::O, a, v::NTuple{K}, c) where {O, K}
    ntuple(Val(K)) do q
        # bounds: q ≤ K ≤ the rows of a (N or npairs(N)); c ≤ the capacity, its columns
        @inbounds a[q, c] = op(a[q, c], v[q])
        nothing
    end
    return nothing
end
@inline _walk_set(_, y) = y

"""Add the contact deltas of one relation's counts to slot `j`: count `q` of a group has
rows `1 + row + q` (its event cell) and `1 + nc + row + q` (its daughter)."""
struct _FlushCounts{A}
    pint::A
    j::Int
    nc::Int
end
@inline function (f::_FlushCounts)(grp, dc, dt)
    # rows 1 + row + q and 1 + nc + row + q ≤ 1 + 2nc, the rows of pint
    _walk_atomic_rows!(f.pint, dc, 1 + Int(grp.row), f.j)
    _walk_atomic_rows!(f.pint, dt, 1 + f.nc + Int(grp.row), f.j)
    return nothing
end

struct _FlushSum
    j::Int
end
@inline function (f::_FlushSum)(a, v)
    # bounds: j ≤ capacity + G = length(a)
    v != zero(v) && _atomic_add!(a, (f.j,), v)
    return nothing
end

"""
Pass 1, `G` workgroups of `W` lanes: each lane's items read the unmodified ownership and
add the round's exact deltas (see the file header).
"""
@kernel function _walk_pass1!(c::_WalkCall)
    wg = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(c.p.gsz, wg, t, prod(@groupsize()))
    _walk_chunk!(_Pass1(), c.p, c.f, c.g, c.args, nothing, wg, t)
end

"""Pass 2, the same items as pass 1: the new owners, written when the round is valid,
and the site hook at each of them."""
@kernel function _walk_pass2!(c::_WalkCall)
    wg = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(c.p.gsz, wg, t, prod(@groupsize()))
    _walk_chunk!(_Pass2(), c.p, c.f, c.g, c.args, c.h, wg, t)
end

# ---------------------------------------------------------------------------------------
# Fold: each event's partials by a fixed tree into its cell's and daughter's trackers

"""Column `i` of the slot arrays added into column `j`, then cleared."""
@inline function _walk_slot_merge!(p, j, i)
    # bounds: i, j ≤ m + G - 1 < the columns of the slot arrays (file header); pint has
    # 1 + 2nc rows
    for q in 1:(1 + 2 * p.nc)
        @inbounds p.pint[q, j] += p.pint[q, i]
    end
    _walk_rows_merge!(p.pmom, j, i)
    _walk_tslot_merge!(p.tg, j, i)
    map(_SlotMerge(j, i), p.psum)
    _walk_rows_merge!(p.pw, j, i)
    _walk_rows_merge!(p.peu, j, i)
    map(_MinMerge(j, i), p.mins)
    _walk_slot_clear!(p, i)
    return nothing
end

"""Column `j` of the slot arrays set to zero."""
@inline function _walk_slot_clear!(p, j)
    # bounds: as in `_walk_slot_merge!`
    for q in 1:(1 + 2 * p.nc)
        @inbounds p.pint[q, j] = zero(eltype(p.pint))
    end
    _walk_rows_clear!(p.pmom, j)
    _walk_tslot_clear!(p.tg, j)
    map(_SlotClear(j), p.psum)
    _walk_rows_clear!(p.pw, j)
    _walk_rows_clear!(p.peu, j)
    map(_MinClear(j), p.mins)
    return nothing
end

# the rows of slot `i` of a partial array (the moments, the weight units, the Euler deltas)
# added into slot `j`; the rows of slot `j` cleared. No array, no code.
@inline _walk_rows_merge!(::Nothing, j, i) = nothing
@inline function _walk_rows_merge!(a, j, i)
    for q in 1:size(a, 1)
        # bounds: q ≤ the rows; i, j ≤ m + G - 1 < the columns (as `_walk_slot_merge!`)
        @inbounds a[q, j] += a[q, i]
    end
    return nothing
end
@inline _walk_rows_clear!(::Nothing, j) = nothing
@inline function _walk_rows_clear!(a, j)
    for q in 1:size(a, 1)
        @inbounds a[q, j] = zero(eltype(a))     # bounds: as `_walk_rows_merge!`
    end
    return nothing
end

# the minimum keys of slot `i` into slot `j` (min); slot `j` set empty
struct _MinMerge
    j::Int
    i::Int
end
@inline function (s::_MinMerge)(x)
    for r in 1:2
        # bounds: 2 rows; i, j ≤ capacity + G, the columns of pmin
        @inbounds x.pmin[r, s.j] = min(x.pmin[r, s.j], x.pmin[r, s.i])
    end
    return nothing
end
struct _MinClear
    j::Int
end
@inline function (s::_MinClear)(x)
    z = _min_slot_empty(_walk_min_empty(x))
    # bounds: as `_MinMerge`
    @inbounds x.pmin[1, s.j] = z
    @inbounds x.pmin[2, s.j] = z
    return nothing
end

# the add targets' moment partials of slot `i` merged into slot `j`, and cleared
@inline _walk_tslot_merge!(::Nothing, j, i) = nothing
@inline _walk_tslot_merge!(tg, j, i) = _walk_rows_merge!(tg.pmom, j, i)
@inline _walk_tslot_clear!(::Nothing, j) = nothing
@inline _walk_tslot_clear!(tg, j) = _walk_rows_clear!(tg.pmom, j)

"""`acc` plus the partials of slot `j`."""
@inline function _walk_slot_add(p, acc, j)
    N = ndims(p.lat)
    # bounds: j ≤ m + G - 1 < the columns of the slot arrays (file header); rows as in
    # `_walk_flush!`
    return (;
        moved = acc.moved + @inbounds(p.pint[1, j]),
        m1 = _walk_col_add(p.pmom, acc.m1, j, 0),
        m2 = _walk_col_add(p.pmom, acc.m2, j, N),
        m1t = _walk_tslot(p.tg, acc.m1t, j, 0),
        m2t = _walk_tslot(p.tg, acc.m2t, j, N),
        dc = map(_SlotCounts(p.pint, j, 1), p.contacts, acc.dc),
        dt = map(_SlotCounts(p.pint, j, 1 + p.nc), p.contacts, acc.dt),
        sums = map(_SlotAdd(j), p.psum, acc.sums),
        wc = _walk_units_slot(p.pw, p.wcontacts, acc.wc, j, 0),
        wt = _walk_units_slot(p.pw, p.wcontacts, acc.wt, j, 1),
        ec = _walk_col_add(p.peu, acc.ec, j, 0),
        et = _walk_col_add(p.peu, acc.et, j, length(p.euler)),
        mins = map(_SlotMin(j), p.mins, acc.mins),
    )
end

"""The weight units `a` of the groups plus their partials in slot `j` (rows `row + q`;
`side` 1: the target's, after the event cell's `nw`)."""
@inline _walk_units_slot(::Nothing, grps, a, j, side) = a
@inline function _walk_units_slot(pw, grps, a, j, side)
    base = side * (size(pw, 1) >> 1)
    return map((grp, v) -> _walk_col_add(pw, v, j, base + Int(grp.row)), grps, a)
end

"""`v` plus rows `base + q` of column `j` of `a` (unrolled; an empty `v` reads nothing)."""
@inline function _walk_col_add(a, v::NTuple{K}, j, base) where {K}
    # bounds: base + q ≤ the rows of a (the caller's); j ≤ its columns
    return ntuple(q -> v[q] + @inbounds(a[base + q, j]), Val(K))
end

struct _SlotMin
    j::Int
end
# bounds: 2 rows; j ≤ capacity + G, the columns of pmin
@inline (s::_SlotMin)(x, m) =
    (min(m[1], @inbounds(x.pmin[1, s.j])), min(m[2], @inbounds(x.pmin[2, s.j])))

"""Moments `a` about an add target plus their partials in slot `j` (rows `base + q`)."""
@inline _walk_tslot(::Nothing, a, j, base) = a
@inline function _walk_tslot(tg::NamedTuple, a::NTuple{K}, j, base) where {K}
    # bounds: base + q ≤ N + npairs(N) rows of the target partials; j ≤ their columns
    return ntuple(q -> a[q] + @inbounds(tg.pmom[base + q, j]), Val(K))
end

"""A group's counts plus their partials in slot `j` (rows `base + row + q`)."""
struct _SlotCounts{A}
    pint::A
    j::Int
    base::Int
end
@inline function (s::_SlotCounts)(grp, a::NTuple{K}) where {K}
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

"""Event `k`'s deltas `acc` into the trackers of its cell `c` and of a set target `d` (its
daughter, or a target the record sets): `c`'s are added, `d`'s set (with `c`'s anchor),
then both are recentered. An add target's deltas wait for the join. When `c` is itself an
add target this round, the join takes it next: its moments stay about its anchor (the
join's moments are about it) and its weight units wait in its third-cell units, so the
join recenters it and converts its units once."""
@inline function _walk_fold_event!(p, k, acc)
    c = @inbounds p.list[k]
    t, add = _walk_target(p, k, _walk_daughter(p, k))
    d = ifelse(add, Int32(0), t)
    V = eltype(p.volume)
    # bounds: c, d ≤ the capacity, the columns of every tracker
    Vc = @inbounds(p.volume[c]) - acc.moved % V
    @inbounds p.volume[c] = Vc
    _walk_rows!(-, p.m1, acc.m1, c)
    _walk_rows!(-, p.m2, acc.m2, c)
    j = _walk_joined(p.tg, c)
    map(_CountAdd(c), p.contacts, acc.dc)
    map(_SumSub(c), p.sums, acc.sums)
    j ? _walk_units_stash!(p.w3, p.wcontacts, acc.wc, c) :
        map(_UnitsAdd(c), p.wcontacts, acc.wc)
    map(_EulerAdd(c), p.euler, acc.ec)
    map(_MinFold(c, 1), p.mins, acc.mins)
    if d > 0
        @inbounds p.volume[d] = acc.moved % V
        _walk_rows!(_walk_set, p.m1, acc.m1, d)
        _walk_rows!(_walk_set, p.m2, acc.m2, d)
        map(_CountSet(d), p.contacts, acc.dt)
        map(_SumSet(d), p.sums, acc.sums)
        map(_UnitsSet(d), p.wcontacts, acc.wt)
        map(_EulerSet(d), p.euler, acc.et)
        map(_MinFold(d, 2), p.mins, acc.mins)
    end
    _walk_recenter_fold!(p.anchor, p, c, d, j, Vc, acc.moved % V)
    return nothing
end

"""The moments of event cell `c` and set target `d` after the fold (no moments: nothing):
`d` (when `d > 0`) takes `c`'s anchor, then each is recentered, `c` only when no join
follows (`j`: the join recenters it) and `d` with volume `Vd`."""
@inline _walk_recenter_fold!(::Nothing, p, c, d, j, Vc, Vd) = nothing
function _walk_recenter_fold!(anc, p, c, d, j, Vc, Vd)
    if d > 0
        for q in 1:ndims(p.lat)
            # bounds: q ≤ N, the rows of the anchors; c, d ≤ the capacity, their columns
            @inbounds anc[q, d] = anc[q, c]
        end
    end
    cell = (; anchor = anc, p.m1, p.m2)
    j || _recenter!(cell, p.lat, c, Vc)
    d > 0 && _recenter!(cell, p.lat, d, Vd)
    return nothing
end

"""An add target's own weight units `a` (per group) into its third-cell units, which the
join takes with its events' (a walked cell is never a third cell, so they hold 0)."""
@inline _walk_units_stash!(::Nothing, grps, a, c) = nothing
@inline function _walk_units_stash!(w3, grps, a, c)
    # rows row + q ≤ nw, the rows of acc; c ≤ the capacity, its columns
    map((grp, v) -> _walk_atomic_rows!(w3.acc, v, Int(grp.row), c), grps, a)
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
struct _SumAdd
    c::Int32
end
@inline (f::_SumAdd)(s, v) = (@inbounds s.sum[f.c] += v; nothing)
# a group's units `v` into the float columns of cell c: added, or set, each converted once
struct _UnitsAdd
    c::Int32
end
@inline (f::_UnitsAdd)(grp, v) = (map(_ColUnits(f.c, grp.e, false), grp.counts, v); nothing)
struct _UnitsSet
    c::Int32
end
@inline (f::_UnitsSet)(grp, v) = (map(_ColUnits(f.c, grp.e, true), grp.counts, v); nothing)
struct _ColUnits{E}
    c::Int32
    e::E
    set::Bool
end
@inline function (f::_ColUnits)(col, a)
    x = _wvalue(eltype(col), a, f.e)
    # bounds: c ≤ the capacity, the length of col
    if f.set
        @inbounds col[f.c] = x
    elseif a != 0
        @inbounds col[f.c] += x
    end
    return nothing
end
struct _EulerAdd
    c::Int32
end
# bounds of the two below: c ≤ the capacity, the length of the column
@inline function (f::_EulerAdd)(x, v)
    @inbounds x.col[f.c] += _walk_number(eltype(x.col), v)
    return nothing
end
struct _EulerSet
    c::Int32
end
@inline function (f::_EulerSet)(x, v)
    @inbounds x.col[f.c] = _walk_number(eltype(x.col), v)
    return nothing
end
# the exact minimum (row `r` of the keys) set, and its stale flag cleared
struct _MinFold
    c::Int32
    r::Int
end
@inline function (f::_MinFold)(x, m)
    # bounds: c ≤ the capacity, the length of min and stale
    @inbounds x.min[f.c] = _walk_min_value(eltype(x.min), m[f.r])
    @inbounds x.stale[f.c] = false
    return nothing
end
# an add target's minimum lowered by the moved sites' (its stale flag kept)
struct _MinJoin
    c::Int32
end
@inline function (f::_MinJoin)(x, m)
    # bounds: c ≤ the capacity, the length of min
    k = min(_walk_min_key(@inbounds x.min[f.c]), m[2])
    @inbounds x.min[f.c] = _walk_min_value(eltype(x.min), k)
    return nothing
end

"""
Event `k`'s partials, already reduced into its first slot `j0` (`n` slots; see
`_walk_fold_level!`), folded into the trackers.
"""
@inline function _walk_fold_event_finish!(p, hooks::H, args, k, j0, n) where {H}
    acc = _walk_zero(p, p.lat)
    d = _walk_daughter(p, k)
    if n > 0
        acc = _walk_slot_add(p, acc, j0)
        # an add target's join reads the slot again, then clears it
        _walk_target(p, k, d)[2] || _walk_slot_clear!(p, j0)
    end
    # bounds: k ≤ m ≤ the capacity, the length of list
    hooks.fold(args, @inbounds(p.list[k]), k, d)
    _walk_fold_event!(p, k, acc)
    return nothing
end

"""
One level `h` (1, 2, 4, …) of the fixed pairwise trees of the `nb` events of a batch: in
the tree of an event with `n` slots `j0, …, j0 + n - 1`, slot `j0 + a` takes slot
`j0 + a + h` for every `a` that is a multiple of `2h` (`a + h < n`). `slots` holds each
event's `(n, j0)` (rows 1 and 2). The events' slots are disjoint and their first slots
increase with the event, so lane `t` of the batch's `W` lanes takes the batch's slots
`J0 + t - 1, J0 + t - 1 + W, …` (`J0` the first event's first slot) and finds each slot's
event by bisection (`_walk_fold_event_of`). The pairs of a level are disjoint, and the
levels are separated by barriers, so every merge adds the same two slots as a serial tree.
"""
@inline function _walk_fold_level!(p, slots, h, t, W, nb)
    nb > 0 || return nothing
    # bounds: 1 ≤ nb ≤ W ≤ the rows of slots; 2 columns
    J0 = Int(@inbounds slots[1, 2])
    J1 = Int(@inbounds slots[nb, 2]) + Int(@inbounds slots[nb, 1]) - 1
    s = J0 + t - 1
    while s <= J1
        u = _walk_fold_event_of(slots, s, nb)
        # bounds: 1 ≤ u ≤ nb ≤ the rows of slots
        n, j0 = Int(@inbounds slots[u, 1]), Int(@inbounds slots[u, 2])
        a = s - j0
        # a mask for `a % 2h == 0`, with no division: h = 2^(lv - 1) ≥ 1 (the caller)
        iszero(a & (2h - 1)) & (a + h < n) && _walk_slot_merge!(p, s, s + h)
        s += W
    end
    return nothing
end

"""The row `u ≤ nb` of `slots` with the last first slot at or before slot `s`: the event
that holds `s`, if any (first slots increase with the row, row 1's at or before `s`)."""
@inline function _walk_fold_event_of(slots, s, nb)
    lo, hi = 1, nb
    while lo < hi
        mid = (lo + hi + 1) >> 1
        # bounds: 1 ≤ mid ≤ nb ≤ the rows of slots
        if Int(@inbounds slots[mid, 2]) <= s
            lo = mid
        else
            hi = mid - 1
        end
    end
    return lo
end

"""The levels of the deepest tree of a batch whose largest event has `n` slots:
`⌈log₂ n⌉`."""
@inline _walk_fold_levels(n) = 8 * sizeof(Int) - leading_zeros(max(Int(n), 1) - 1)

"""The events of batch `b` of workgroup `wg` (`W` lanes, `G` workgroups) among the `m`
walked, in a valid round (`ok`; none in any other)."""
@inline function _walk_fold_batch(ok, m, wg, b, G, W)
    return ifelse(ok, clamp(m - (wg - 1 + b * G) * W, 0, W), 0)
end

"""The partial slots of event `k` (`Q` items per chunk): the first, `j0`, and their number
`n` (0 for an empty region), `j0, …, j0 + n - 1`."""
@inline function _walk_event_slots(p, k, Q)
    # bounds: k ≤ m, and off holds m + 1 entries
    b0, b1 = Int(@inbounds p.off[k]), Int(@inbounds p.off[k + 1])
    # unsigned: Q ≥ 1 (`_walk_fold!`), and off holds item counts from 0 up, so b0 ≥ 0
    # and b1 - 1 ≥ 0 when b1 > b0 (no zero check, no throw; the other branch's value is
    # not used)
    q, U = _udiv(b0 % UInt, Q % UInt) % Int, Q % UInt
    n = ifelse(b1 > b0, _udiv((b1 - 1) % UInt, U) % Int - q + 1, 0)
    return k + q, n
end

"""The partial slots of event `k` cleared, unread (a round that pass 1 made invalid)."""
@inline function _walk_event_clear!(p, k, Q)
    j0, n = _walk_event_slots(p, k, Q)
    for j in j0:(j0 + n - 1)
        _walk_slot_clear!(p, j)
    end
    return nothing
end

"""Lane `t` of workgroup `wg`, after the events' folds (`_walk_fold!`): it empties the box
of every listed event cell `t, t + G·W, …` of its workgroup, valid round or not, and folds
the third cells' and the cluster labels' changes."""
@inline function _walk_fold_tail!(p, wg, t)
    ok = _walk_valid(p)
    n = p.G * p.W
    k = (wg - 1) * p.W + t
    while k <= _walk_events(p)
        # bounds: k ≤ m ≤ the capacity, the length of list
        _walk_box_clear!(p.boxes, @inbounds p.list[k])
        k += n
    end
    _walk_third_fold!(p.w3, p, ok, (wg - 1) * p.W + t, n)
    _walk_label_fold!(p.clusters, ok, (wg - 1) * p.W + t, n)
    return nothing
end

"""Event `k` of a batch (lane `t`, base `kb`) and its slots: `(k, j0, n)`; `n = 0` past
the walked events or in a round that pass 1 made invalid."""
@inline function _walk_fold_event_slots(p, kb, t, m, Q, ok)
    k = kb + t
    (ok & (k <= m)) || return k, 0, 0
    j0, n = _walk_event_slots(p, k, Q)
    return k, j0, n
end

"""The listed labels `k, k + n, …` of the cluster trackers: in a valid round each adds its
surface change (pairs, or weight units converted once) and its volume change to its
columns; in any other round they are cleared. Every listed label's mark is cleared. Each
label is listed once, so one lane writes its entries."""
@inline _walk_label_fold!(::Nothing, ok, k, n) = nothing
@inline _walk_label_fold!(cl, ok, k, n) = _walk_label_fold!(cl.w, cl, ok, k, n)
@inline _walk_label_fold!(::Nothing, cl, ok, k, n) = nothing
@inline function _walk_label_fold!(w, cl, ok, k, n)
    # bounds: n[1] ≤ the capacity, the length of list (`_walk_w3_list!`)
    while k <= Int(@inbounds w.n[1])
        L = @inbounds w.list[k]
        # bounds: a label is a cell id ≤ the capacity, the columns of acc (2 rows), the
        # length of mark
        s, v = @inbounds(w.acc[1, L]), @inbounds(w.acc[2, L])
        if ok
            _walk_label_surface!(cl.surface, cl.units, L, s)
            _walk_label_volume_add!(cl.volume, L, v)
        end
        @inbounds w.acc[1, L] = zero(eltype(w.acc))
        @inbounds w.acc[2, L] = zero(eltype(w.acc))
        @inbounds w.mark[L] = Int32(0)
        k += n
    end
    return nothing
end
# a label's surface change into its column: pairs, or weight units converted once; bounds
# of the three below: L is a cell id ≤ the capacity, the length of the column
@inline _walk_label_surface!(::Nothing, ::Nothing, L, a) = nothing
@inline function _walk_label_surface!(surf, ::Nothing, L, a)
    iszero(a) || (@inbounds surf[L] += _walk_number(eltype(surf), a))
    return nothing
end
@inline function _walk_label_surface!(surf, u, L, a)
    iszero(a) || (@inbounds surf[L] += _wvalue(eltype(surf), a, u.e))
    return nothing
end
@inline _walk_label_volume_add!(::Nothing, L, a) = nothing
@inline function _walk_label_volume_add!(vol, L, a)
    iszero(a) || (@inbounds vol[L] += _walk_number(eltype(vol), a))
    return nothing
end

"""The listed third cells `k, k + n, …`: in a valid round each adds its weight units to
its float columns, converted once, except an add target, whose units the join adds to
its events' before it converts them; in any other round its units are cleared. Every
listed cell's mark is cleared."""
@inline _walk_third_fold!(::Nothing, p, ok, k, n) = nothing
@inline function _walk_third_fold!(w3, p, ok, k, n)
    # bounds: n[1] ≤ the capacity, the length of list (`_walk_w3_list!`)
    while k <= Int(@inbounds w3.n[1])
        q = @inbounds w3.list[k]
        (ok && _walk_joined(p.tg, q)) || map(_ThirdUnits(w3, q, ok), p.wcontacts)
        # bounds: q ≤ the capacity, the length of mark
        @inbounds w3.mark[q] = Int32(0)
        k += n
    end
    return nothing
end
# whether cell `q` is an add target this round (the join then takes its units): its list
# holds walked entries (`_walk_lane_push!`), and their codes are negative
@inline _walk_joined(::Nothing, q) = false
@inline function _walk_joined(tg, q)
    # bounds: q ≤ the capacity, the length of top; a pushed entry is ≤ m, within code
    k = @inbounds tg.top[q]
    return (k != Int32(0)) && @inbounds(tg.code[k]) < Int32(0)
end
struct _ThirdUnits{A}
    w3::A
    q::Int32
    ok::Bool
end
@inline function (f::_ThirdUnits)(grp)
    rows = ntuple(j -> Int(grp.row) + j, Val(length(grp.counts)))
    map(grp.counts, rows) do col, r
        # bounds: r ≤ nw, the rows of acc; q ≤ the capacity, its columns and the length
        # of col
        a = @inbounds f.w3.acc[r, f.q]
        (f.ok & (a != 0)) && (@inbounds col[f.q] += _wvalue(eltype(col), a, grp.e))
        @inbounds f.w3.acc[r, f.q] = zero(eltype(f.w3.acc))
    end
    return nothing
end

"""The box of cell `c` set empty (after the round)."""
@inline function _walk_box_clear!(bx, c)
    for k in 1:size(bx.lo, 1)
        # bounds: c ≤ the capacity, the columns of the boxes; k ≤ 2N, their rows
        @inbounds bx.lo[k, c] = typemax(eltype(bx.lo))
        @inbounds bx.hi[k, c] = typemin(eltype(bx.hi))
    end
    return nothing
end

@inline function _walk_fold_deep_max!(deep, idx, v, ::Val{1})
    # bounds: idx ∈ 1:2, deep has 2 words (the caller passes `b % 2 + 1`, `b ≥ 0`)
    @inbounds deep[idx] = max(deep[idx], v)
    return nothing
end
@inline function _walk_fold_deep_max!(deep, idx, v, ::Val)
    # bounds: idx ∈ 1:2, deep has 2 words (the caller passes `b % 2 + 1`, `b ≥ 0`)
    @inbounds Atomix.@atomic deep[idx] max v
    return nothing
end

"""
The fold, `G` workgroups of `W` lanes over the listed events, in batches of `W` events
per workgroup (events `kb + 1, …, kb + W`, `kb = (wg - 1)·W, (wg - 1 + G)·W, …`): the
workgroup's lanes reduce the partials of the batch's events together, one tree level at a
time (`_walk_fold_level!`) for the levels of the batch's largest event (an atomic max in
workgroup memory, `deep`), then lane `t` folds event `kb + t` into its cell's and its
daughter's trackers. In a round that pass 1 made invalid (it walked items: `S > 0`), the
lanes clear the events' partial slots instead, so the next round does not read them.
"""
@kernel function _walk_fold!(c::_WalkCall{M}) where {M}
    slots = @localmem Int32 (M, 2)
    # the largest slot count of a batch, word `b % 2 + 1` for batch `b`: lane 1 clears the
    # next batch's word before the batch's first barrier, after its last read (the barrier
    # that ends the batch before)
    deep = @localmem Int32 (2,)
    wg = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(c.p.gsz, wg, t, prod(@groupsize()))
    # bounds: 2 words
    t == 1 && (@inbounds deep[1] = Int32(0))
    @synchronize
    # bounds: wtot has 3 entries
    S = @uniform Int(@inbounds c.p.wtot[_WALK_ITEMS])
    m = @uniform ifelse(S > 0, _walk_walked(c.p), 0)
    # cld(S, G) as `_walk_chunk!` (the same Q), unsigned: G, W ≥ 1 (`SiteWalk`), so no
    # zero check (no throw); for S ≤ 0 the value is not used
    Q = @uniform ifelse(S > 0, _udiv((S - 1) % UInt, c.p.G % UInt) % Int + 1, 1)
    # the same count of batches in every workgroup (uniform), so a workgroup may run a
    # last batch without events: cld(m, G·W), m ≥ 0 and G·W ≥ 1
    GW = @uniform c.p.G * c.p.W
    batches = @uniform _udiv((m + GW - 1) % UInt, GW % UInt) % Int
    for b in 0:(batches - 1)
        wb = @index(Group, Linear)
        tb = @index(Local, Linear)
        kb = (wb - 1 + b * c.p.G) * c.p.W
        k, j0, n = _walk_fold_event_slots(c.p, kb, tb, m, Q, _walk_valid(c.p))
        # bounds: tb ≤ W ≤ M, the rows of slots; 2 columns
        @inbounds slots[tb, 1] = n % Int32
        @inbounds slots[tb, 2] = j0 % Int32
        # bounds: 2 words
        n > 1 && _walk_fold_deep_max!(deep, b % 2 + 1, n % Int32, Val(M))
        tb == 1 && (@inbounds deep[(b + 1) % 2 + 1] = Int32(0))
        @synchronize
        # bounds: 2 words
        levels = @uniform _walk_fold_levels(@inbounds deep[b % 2 + 1])
        for lv in 1:levels
            wl = @index(Group, Linear)
            tl = @index(Local, Linear)
            nb = _walk_fold_batch(_walk_valid(c.p), m, wl, b, c.p.G, c.p.W)
            _walk_fold_level!(c.p, slots, 1 << (lv - 1), tl, c.p.W, nb)
            @synchronize
        end
        we = @index(Group, Linear)
        te = @index(Local, Linear)
        ke = (we - 1 + b * c.p.G) * c.p.W + te
        if ke <= m
            # bounds: te ≤ W ≤ M, the rows of slots
            ne, je = Int(@inbounds slots[te, 1]), Int(@inbounds slots[te, 2])
            if _walk_valid(c.p)
                _walk_fold_event_finish!(c.p, c.h, c.args, ke, je, ne)
            else
                _walk_event_clear!(c.p, ke, Q)
            end
        end
        @synchronize
    end
    wt = @index(Group, Linear)
    tt = @index(Local, Linear)
    _walk_fold_tail!(c.p, wt, tt)
end

# ---------------------------------------------------------------------------------------
# Join: the add targets, each by one lane, its events in list order

"""
The list from `head` (linked by `next`, 0 ends it) sorted by entry in increasing order,
in place, by a bottom-up merge sort of the links (O(b log b) steps for `b` entries and
no extra memory); returns the new head.
"""
@inline function _walk_sort_list!(next, head)
    z = zero(head)
    run, merges = 1, 2
    while merges > 1
        a, head, tail, merges = head, z, z, 0
        while a != z
            merges += 1
            # bounds of the `next` reads below: every entry is a walked list position,
            # ≤ the capacity, the length of `next`
            b, na = a, 0
            while na < run
                na += 1
                b = @inbounds next[b]
                b == z && break
            end
            nb = run
            while (na > 0) | ((nb > 0) & (b != z))
                if (na > 0) & ((nb == 0) | (b == z) || a <= b)
                    e, a, na = a, @inbounds(next[a]), na - 1
                else
                    e, b, nb = b, @inbounds(next[b]), nb - 1
                end
                tail == z ? (head = e) : (@inbounds next[tail] = e)
                tail = e
            end
            a = b
        end
        tail == z || (@inbounds next[tail] = z)
        run *= 2
    end
    return head
end

"""Event `q`'s add-target deltas `acc` (its moved sites, their moments about the target's
anchor, the target's contact deltas and the site sums) added into the trackers of `u`."""
@inline function _walk_add_target!(p, u, acc)
    V = eltype(p.volume)
    # bounds: u ≤ the capacity, the columns of every tracker
    @inbounds p.volume[u] += acc.moved % V
    _walk_rows!(+, p.m1, acc.m1t, u)
    _walk_rows!(+, p.m2, acc.m2t, u)
    map(_CountAdd(u), p.contacts, acc.dt)
    map(_SumAdd(u), p.sums, acc.sums)
    map(_EulerAdd(u), p.euler, acc.et)
    map(_MinJoin(u), p.mins, acc.mins)
    return nothing
end

"""Cell `u` recentered with volume `V` (no moments: nothing)."""
@inline _walk_recenter!(::Nothing, p, u, V) = nothing
function _walk_recenter!(anc, p, u, V)
    return _recenter!((; anchor = anc, p.m1, p.m2), p.lat, u, V)
end

"""
The add target `u` of a valid round: its events, sorted into list order, each add their
partials (`Q` items per chunk) to its trackers in that order; the target is recentered
once; then the join hook runs for each event in the same order.
"""
@inline function _walk_join_target!(p, tg, h::H, args, u, Q) where {H}
    # bounds: u ≤ the capacity, the length of top
    q0 = _walk_sort_list!(tg.next, @inbounds tg.top[u])
    q = q0
    # the weight units of all its events and its own as a third cell, converted once
    wt = map(_TakeUnits(p.w3, u), p.wcontacts)
    while q != 0
        j0, n = _walk_event_slots(p, q, Q)
        if n > 0
            acc = _walk_slot_add(p, _walk_zero(p, p.lat), j0)
            _walk_add_target!(p, u, acc)
            wt = map(_AddUnitSums(), wt, acc.wt)
            _walk_slot_clear!(p, j0)
        end
        # bounds: q is a walked list position, ≤ the capacity, the length of next
        q = @inbounds tg.next[q]
    end
    map(_UnitsAdd(u), p.wcontacts, wt)
    # bounds: u ≤ the capacity, the length of the volume
    _walk_recenter!(p.anchor, p, u, @inbounds p.volume[u])
    q = q0
    while q != 0
        # bounds: as above; list holds the capacity
        h.join(args, @inbounds(p.list[q]), q, u)
        q = @inbounds tg.next[q]
    end
    return nothing
end

"""Lane `t` of workgroup `wg` takes the walked events `lane, lane + G·W, …`: the event
that leads a target's list joins it when the round is valid and the target is added to,
and empties the target's list in any round."""
@inline _walk_join_lane!(p, ::Nothing, h::H, args, wg, t) where {H} = nothing
@inline function _walk_join_lane!(p, tg, h::H, args, wg, t) where {H}
    S = Int(@inbounds p.wtot[_WALK_ITEMS])    # bounds: wtot has 3 entries
    Q = ifelse(S > 0, cld(S, max(p.G, 1)), 1)
    ok = _walk_valid(p)
    m = _walk_walked(p)
    n = p.G * p.W
    k = (wg - 1) * p.W + t
    while k <= m
        # bounds: k ≤ m ≤ the capacity, the length of code and lead
        code = @inbounds tg.code[k]
        if (code != Int32(0)) & (code != typemin(Int32)) && @inbounds(tg.lead[k])
            u = abs(code)
            # as the fold, the join runs only for a round with items (S > 0)
            (ok & (S > 0) & (code < Int32(0))) && _walk_join_target!(p, tg, h, args, u, Q)
            # bounds: u ≤ the capacity (`_walk_code!`), the length of top
            @inbounds tg.top[u] = Int32(0)
        end
        k += n
    end
    return nothing
end

"""
The join, `G` workgroups of `W` lanes over the walked events, launched only in a walk
with record targets: each add target's events, in list order, into its trackers, then
the join hook (see [`WalkHooks`](@ref)).
"""
@kernel function _walk_join!(c::_WalkCall)
    wg = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(c.p.gsz, wg, t, prod(@groupsize()))
    _walk_join_lane!(c.p, c.p.tg, c.h, c.args, wg, t)
end

# ---------------------------------------------------------------------------------------
# Pieces: connected-component labeling of the event cells and their targets (`pieces`)
#
# A site is labeled when its owner after pass 2 is its event cell or the event's set
# target; every such site lies in the cell's region, once. `lab[i]` points to a site of
# the same tree with a lower or equal index (a root points to itself); only the hook
# lowers it, by an atomic min, and never below a site of the same component, so a tree's
# root is its component's lowest site whatever the order of the joins. `cnt[r]` counts
# the sites of root `r`.

struct _LabelInit end
struct _LabelHook end
struct _LabelCount end
struct _LabelRoots end

"""
Labeling launch `op` over the walk's items (`_walk_chunk!`, a valid round only): init,
hook, count or roots (see the section's comment), with hooks `h` (their `origin`) and the
round's `args`.
"""
@kernel function _walk_label!(c::_WalkCall)
    wg = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(c.p.gsz, wg, t, prod(@groupsize()))
    _walk_chunk!(c.f, c.p, nothing, nothing, c.args, c.h, wg, t)
end

"""Items `r0` to `r1 - 1` of event `k`'s region in labeling launch `op`: every site whose
owner is the event cell or its target and that was the event cell's before the round
(`origin`), for every adjacency of `pieces`."""
@inline function _walk_event!(
        op::Union{_LabelInit, _LabelHook, _LabelCount, _LabelRoots}, p, f::F, g::G,
        args, h::H, k, wg, r0, r1
    ) where {F, G, H}
    # bounds: k ≤ m ≤ the capacity, the length of list
    c = @inbounds p.list[k]
    t, _ = _walk_target(p, k, _walk_daughter(p, k))
    r0 == 0 && _walk_label_zero!(op, p.pieces, c, t)
    reg = _walk_region(p.boxes, c, p.lat)
    o = _walk_decode(reg, r0)
    for _ in r0:(r1 - 1)
        x = _walk_coords(o, reg)
        i = linear_index(p.lat, x)
        # i is a site of the lattice, ≤ the length of the ownership (`_walk_owner`)
        q = _walk_owner(p.σ, i)
        if q != Int32(0) && (q == c || q == t) && h.origin(args, i, c, q)
            map(_LabelSite(op, p.σ, p.lat, i % eltype(p.off), x, q), p.pieces)
        end
        o = _walk_next(o, reg)
    end
    return nothing
end

"""The init's first item of an event: the pieces columns of cell `c` and target `t` (if
any) set to 0, for the roots to add to."""
@inline _walk_label_zero!(op, pieces, c, t) = nothing
@inline function _walk_label_zero!(::_LabelInit, pieces, c, t)
    map(_LabelZero(c), pieces)
    t > Int32(0) && map(_LabelZero(t), pieces)
    return nothing
end
struct _LabelZero
    c::Int32
end
@inline function (z::_LabelZero)(x)
    # bounds: a cell id ≤ the capacity, the length of the columns
    @inbounds x.count[z.c] = Int32(0)
    @inbounds x.largest[z.c] = Int32(0)
    return nothing
end

"""Site `i` (coordinates `x`, owner `q`) in labeling launch `op`, for one adjacency."""
struct _LabelSite{O, S, L, X, I}
    op::O
    σ::S
    lat::L
    i::I                # the site, of the site index type
    x::X
    q::Int32
end
@inline (s::_LabelSite)(a) = _walk_label_site!(s.op, s, a)

# bounds (this function and the three below): i and every root are sites, ≤ the length
# of lab and cnt; q is a cell id ≤ the capacity, the length of the columns
@inline function _walk_label_site!(::_LabelInit, s, a)
    @inbounds a.lab[s.i] = s.i
    @inbounds a.cnt[s.i] = zero(eltype(a.cnt))
    return nothing
end
@inline function _walk_label_site!(::_LabelHook, s, a)
    for o in _walk_half_offsets(s.lat, a.adj)
        inside, y = shift(s.lat, s.x, o)
        inside || continue
        j = linear_index(s.lat, y) % typeof(s.i)
        # j is a site of the lattice, ≤ the length of the ownership (`_walk_owner`)
        _walk_owner(s.σ, j) == s.q && _walk_label_join!(a.lab, s.i, j)
    end
    return nothing
end
@inline function _walk_label_site!(::_LabelCount, s, a)
    r = _walk_label_root(a.lab, s.i)
    @inbounds a.lab[s.i] = r
    _atomic_add!(a.cnt, (r,), one(eltype(a.cnt)))
    return nothing
end
@inline function _walk_label_site!(::_LabelRoots, s, a)
    @inbounds(a.lab[s.i]) == s.i || return nothing
    Atomix.@atomic a.count[s.q] += Int32(1)
    # the largest column holds Int32: a larger piece reads as typemax(Int32)
    Atomix.@atomic a.largest[s.q] max _sat(Int32(0), @inbounds(a.cnt[s.i]))
    return nothing
end

"""The root of site `i`'s tree (each step goes to a lower index)."""
@inline function _walk_label_root(lab, i::Integer)
    r = i
    while true
        # bounds: r is a site, ≤ the length of lab (lab holds sites)
        u = @inbounds lab[r]
        u == r && return r
        r = u
    end
    return
end

"""
Joins the trees of sites `i` and `j`: the larger root takes the smaller as its parent by
an atomic min. When the larger is no root any more (another join got there first), the
min keeps the lower of the two parents and the loop joins the smaller root with the
other parent, so no join is lost. Each turn lowers the larger root, so the loop ends.
"""
@inline function _walk_label_join!(lab, i::I, j::I) where {I <: Integer}
    a = _walk_label_root(lab, i)
    b = _walk_label_root(lab, j)
    while a != b
        lo, hi = min(a, b), max(a, b)
        # bounds: hi is a site, ≤ the length of lab
        old = (Atomix.@atomic lab[hi] min lo).first
        old == hi && return nothing
        a = _walk_label_root(lab, lo)
        b = _walk_label_root(lab, old)
    end
    return nothing
end

# The adjacency offsets (`_adjacency_offsets`) whose first nonzero coordinate is positive:
# one of each pair `±o` (every adjacency holds both), so the hook visits each pair of
# sites once
function _walk_half(offs)
    return Tuple(o for o in offs if o[something(findfirst(!iszero, o), 1)] > 0)
end
const _WALK_HALF_FACE2 = _walk_half(_FACE2)
const _WALK_HALF_SQUARE = _walk_half(_SQUARE_SHELL)
const _WALK_HALF_HEX = _walk_half(_HEX_SHELL)
const _WALK_HALF_FACE3 = _walk_half(_FACE3)
const _WALK_HALF_CUBE = _walk_half(_CUBE_SHELL)
@inline _walk_half_offsets(::Lattice{2, M, Hexagonal}, ::Val) where {M} = _WALK_HALF_HEX
@inline _walk_half_offsets(::Lattice{2, M, Square}, ::Val{false}) where {M} =
    _WALK_HALF_FACE2
@inline _walk_half_offsets(::Lattice{2, M, Square}, ::Val{true}) where {M} =
    _WALK_HALF_SQUARE
@inline _walk_half_offsets(::Lattice{3}, ::Val{false}) = _WALK_HALF_FACE3
@inline _walk_half_offsets(::Lattice{3}, ::Val{true}) = _WALK_HALF_CUBE
