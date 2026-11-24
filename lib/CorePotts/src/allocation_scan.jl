# The allocation scan: a multi-workgroup reduce-then-scan over cell slots that allocates
# daughter ids deterministically (prior work: Merrill and Garland's reduce-then-scan).
#
# Every slot `i` carries three counters: an event (0 or 1), the daughters its event wants
# (0 without an event) and whether the slot is free (0 or 1). The slots fall into tiles of
# `L·K` consecutive slots, and every tile keeps three counts on the device (`counts`):
#
#   events, daughters wanted   added this round by the producer of the events (the
#                              trigger) through `_alloc_count_event!`, one atomic add per
#                              event; zeroed by the spine once read
#   free slots                 kept across rounds: `_alloc_slot_freed!` and
#                              `_alloc_slot_filled!` update it when a slot is freed or
#                              a daughter fills one; `allocation_rebuild!` recounts it
#                              from the free flags after host edits
#
# Atomic adds only sum counts, which does not depend on their order; no atomic decides an
# id. Two launches allocate:
#
#   spine    (one workgroup) the exclusive scan of the tile counts, the totals, and which
#            tiles compaction must visit: a tile with an event before the first that does
#            not fit, or holding one of the first `min(F, D)` free slots (`F` free slots,
#            `D` daughters wanted)
#   compact  (one workgroup per tile) a visited tile scans its slots from its prefix and
#            writes the event list in slot order, each listed event's first daughter rank
#            and its part of the free list; any other tile reads no slot
#
# A quiet round therefore reads every tile count once and no slot. Daughter `j` (1-based)
# of listed event `m` takes free slot `free[first[m] + j]`, so the k-th daughter in slot
# order gets the k-th free slot in ascending order. Event `i` proceeds when its daughters
# fit, `D_i + d_i ≤ F` (`D_i` the daughters wanted before `i`). `D_i` never decreases, so
# the events that proceed are the longest prefix of the events that fits; the rest wait.
# No block waits for another inside a launch (the launch boundaries synchronize), so the
# scan needs no forward-progress guarantee, and integer sums make every output independent
# of scheduling.
#
# Tile shape: a workgroup of `lanes` work items, each walking `per_lane` consecutive slots
# serially, then a scan across the lanes in workgroup memory (Hillis-Steele, ping-pong
# buffers). The lanes: the fewest work items that the backend picks for the compiled spine
# and compact kernels in a launch whose workgroup it chooses (`_kernel_groupsize`), at most
# the capacity. KernelAbstractions' CPU backend runs the items of a workgroup one after
# another in one task, so there one lane walks the whole tile (`_scan_lanes`). The slots
# per lane: the fewest such that the tiles of the capacity fit one spine workgroup
# (`_scan_per_lane`), so the spine is a single pass.
#
# Index bounds of the `@inbounds` below: a slot `i` is ≤ `n` ≤ the capacity, the length of
# the input vectors; `list`, `first` and `free` hold `capacity + tiles` entries (entry
# `capacity + g` takes the writes of tile `g`'s slots that list nothing); a tile `g` is ≤
# the tiles of the capacity,
# the columns of `counts` and `sums`; a lane `t` is ≤ the workgroup size ≤ `M`, the first
# dimension of the workgroup memory, and `L` ≤ `M`; counter `j` ≤ 4 and buffer `b` ≤ 2;
# `totals` has 5 entries, `groupsize` 1.

# totals: what was wanted, and what proceeds
const _ALLOC_EVENTS = 1        # events wanted
const _ALLOC_DAUGHTERS = 2     # daughters wanted
const _ALLOC_FREE = 3          # free slots
const _ALLOC_LISTED = 4        # events that proceed (the length of the event list)
const _ALLOC_TAKEN = 5         # daughters allocated (free slots taken)

"""
    AllocationScan(backend, capacity)

Preallocated buffers and kernels of the allocation scan over `capacity` cell slots on a
KernelAbstractions `backend` (`1 ≤ capacity ≤ typemax(Int32)`: slot ids and counters are
`Int32`). A round is: the producer counts its events ([`allocation_count!`](@ref), or
`_alloc_count_event!` inside the producer's own kernel), then
[`allocation_allocate!`](@ref); [`allocation_scan!`](@ref) does both. The free counts per
tile persist across rounds: [`allocation_rebuild!`](@ref) sets them from the free flags
(after host edits), and the stages that free or fill a slot keep them current
(`_alloc_slot_freed!`, `_alloc_slot_filled!`). The results stay on the device:

- `list[1:m]`: the slots whose events proceed, in ascending order (`m` = `totals[4]`);
- `first[1:m]`: the daughters wanted before each listed event (its first daughter takes
  free slot `free[first[k] + 1]`);
- `free[1:min(f, d)]`: the first free slots in ascending order (`f` = `totals[3]`, `d` =
  `totals[2]`), at least the daughters allocated;
- `totals`: events wanted, daughters wanted, free slots, events that proceed, daughters
  allocated (`Int32`).

The workgroup is probed once here from the compiled kernels (`_kernel_groupsize`), and
every buffer is sized by `capacity`; a round allocates nothing but what the backend's
launches allocate.
"""
struct AllocationScan{
        B, V <: AbstractVector{Int32}, S <: AbstractMatrix{Int32}, K1, K2, K3, K4, M,
    }
    backend::B
    capacity::Int
    lanes::Int          # work items per workgroup
    per_lane::Int       # consecutive slots (or tile counts) per work item
    steps::Int          # steps of the scan across the lanes
    bound::Val{M}       # the rows of the workgroup memory, at least `lanes`
    counts::S           # (3, tiles): events, daughters wanted (this round), free slots
    sums::S             # (4, tiles): exclusive prefixes of the counts; visit flag
    totals::V
    list::V
    first::V
    free::V
    groupsize::V        # the work items per workgroup of the last launch
    count!::K1
    rebuild!::K2
    spine!::K3
    compact!::K4
end

function AllocationScan(backend, capacity::Integer)
    _check_capacity(capacity)
    M = _scan_lanes(backend, _probe_groupsize(backend, capacity))
    a = AllocationScan(backend, capacity, M, M)
    return AllocationScan(backend, capacity, min(M, _kernel_groupsize(a)), M)
end

"""
    AllocationScan(backend, capacity, lanes)

The allocation scan with `lanes` work items per workgroup (tests run several on every
backend; `lanes` must not exceed the kernels' limit on `backend`).
"""
AllocationScan(backend, capacity::Integer, L::Integer) =
    AllocationScan(backend, capacity, L, L)

# `L` lanes in workgroup memory of `M ≥ L` rows
function AllocationScan(backend, capacity::Integer, L::Integer, M::Integer)
    _check_capacity(capacity)
    1 <= L <= M || throw(ArgumentError("lanes must be in 1:$M, got $L"))
    z(dims...) = KernelAbstractions.zeros(backend, Int32, dims...)
    K = _scan_per_lane(capacity, L)
    tiles = cld(capacity, L * K)
    return AllocationScan(
        backend, Int(capacity), Int(L), K, _scan_steps(L), Val(Int(M)),
        z(3, tiles), z(4, tiles), z(5), z(capacity + tiles), z(capacity + tiles),
        z(capacity + tiles), z(1), _alloc_count!(backend), _alloc_rebuild!(backend),
        _alloc_spine!(backend), _alloc_compact!(backend)
    )
end

function _check_capacity(capacity)
    1 <= capacity <= typemax(Int32) || throw(
        ArgumentError("capacity must be in 1:$(typemax(Int32)) (Int32 ids), got $capacity")
    )
    return nothing
end

function Base.show(io::IO, a::AllocationScan)
    return print(
        io, "AllocationScan(", a.backend, ", capacity ", a.capacity, ", ", a.lanes,
        " lanes × ", a.per_lane, " slots per workgroup)"
    )
end

"""The slots per tile of `a`: the tile of slot `i` is `(i - 1) ÷ tile + 1`."""
_alloc_tile_slots(a::AllocationScan) = a.lanes * a.per_lane

function _check_inputs(a, n, vs...)
    0 <= n <= a.capacity ||
        throw(ArgumentError("n = $n is outside 0:$(a.capacity), the scan's capacity"))
    all(v -> length(v) >= n, vs) ||
        throw(DimensionMismatch("the input vectors must hold n = $n slots"))
    return nothing
end

function _check_flags(vs...)
    all(v -> eltype(v) === Bool, vs) ||
        throw(ArgumentError("events and free must hold Bool, daughters Int32"))
    return nothing
end
function _check_daughters(d)
    eltype(d) === Int32 ||
        throw(ArgumentError("events and free must hold Bool, daughters Int32"))
    return nothing
end

"""
    allocation_rebuild!(a::AllocationScan, free; n = a.capacity)

Set the free count of every tile from the free flags `free[1:n]` (`Bool`) and clear the
event counts: after `free` was edited on the host (a new state, a reinitialization).
"""
function allocation_rebuild!(
        a::AllocationScan, free::AbstractVector; n::Integer = a.capacity
    )
    _check_flags(free)
    _check_inputs(a, n, free)
    tiles = size(a.counts, 2)
    a.rebuild!(a.counts, free, Int(n), _alloc_tile_slots(a), tiles; ndrange = tiles)
    return nothing
end

"""
    allocation_count!(a::AllocationScan, events, daughters; n = a.capacity)

The producer's part of a round as a kernel of its own: count every event of slots `1:n`
(`events` `Bool`, `daughters` `Int32`) into its tile with `_alloc_count_event!`. A producer
kernel (the trigger) calls `_alloc_count_event!` itself instead.
"""
function allocation_count!(
        a::AllocationScan, events::AbstractVector, daughters::AbstractVector;
        n::Integer = a.capacity
    )
    _check_flags(events)
    _check_daughters(daughters)
    _check_inputs(a, n, events, daughters)
    T = _alloc_tile_slots(a)
    n > 0 && a.count!(a.counts, events, daughters, Int(n), T; ndrange = n)
    return nothing
end

"""
    allocation_allocate!(a::AllocationScan, events, daughters, free; n = a.capacity)

Enqueue the allocation of slots `1:n` on `a`'s backend (no wait), once the round's events
are counted: `events[i]` and `free[i]` (`Bool`) are true when slot `i` has an event or is
free; `daughters[i]` (`Int32`) is the number of daughters its event wants (ignored without
an event, read as 0 when negative). The daughters wanted must sum to at most
`typemax(Int32)`. The tile counts must match the inputs. The results are in `a.list`,
`a.first`, `a.free` and `a.totals` ([`AllocationScan`](@ref)); the event counts are
cleared for the next round. Other element types throw an `ArgumentError`.
"""
function allocation_allocate!(
        a::AllocationScan, events::AbstractVector, daughters::AbstractVector,
        free::AbstractVector; n::Integer = a.capacity
    )
    _check_flags(events, free)
    _check_daughters(daughters)
    _check_inputs(a, n, events, daughters, free)
    L, K, M, gsz, n = a.lanes, a.per_lane, a.bound, a.groupsize, Int(n)
    tiles = cld(n, L * K)
    a.spine!(
        a.sums, a.totals, a.counts, gsz, tiles, K, a.steps, L, M; ndrange = L,
        workgroupsize = L
    )
    a.compact!(
        a.list, a.first, a.free, a.totals, a.sums, gsz, events, daughters, free, n, tiles,
        K, a.steps, L, M; ndrange = tiles * L, workgroupsize = L
    )
    return nothing
end

"""
    allocation_scan!(a::AllocationScan, events, daughters, free; n = a.capacity)

One round: [`allocation_count!`](@ref), then [`allocation_allocate!`](@ref).
"""
function allocation_scan!(
        a::AllocationScan, events::AbstractVector, daughters::AbstractVector,
        free::AbstractVector; n::Integer = a.capacity
    )
    allocation_count!(a, events, daughters; n)
    allocation_allocate!(a, events, daughters, free; n)
    return nothing
end

# ---------------------------------------------------------------------------------------
# Device helpers for the stages of a round

@inline _alloc_tile(i, T) = (Int(i) - 1) ÷ Int(T) + 1

"""
    _alloc_count_event!(counts, i, d, tile)

Count an event at slot `i` wanting `d` daughters (read as 0 when negative) into its tile:
the producer of a round's events calls it once per event, in any order (`counts` =
`a.counts`, `tile` = the slots per tile).
"""
@inline function _alloc_count_event!(counts, i, d, T)
    g = _alloc_tile(i, T)
    # bounds: i ≤ the capacity, so g ≤ the tiles, the columns of counts
    @inbounds Atomix.@atomic counts[1, g] += Int32(1)
    @inbounds Atomix.@atomic counts[2, g] += max(d % Int32, Int32(0))
    return nothing
end

"""
    _alloc_slot_freed!(counts, i, tile)

Slot `i` became free (its cell was removed): one more free slot in its tile. Called after
the round's allocation, so the slot is usable from the next round on.
"""
@inline function _alloc_slot_freed!(counts, i, T)
    # bounds: as in `_alloc_count_event!`
    @inbounds Atomix.@atomic counts[3, _alloc_tile(i, T)] += Int32(1)
    return nothing
end

"""
    _alloc_slot_filled!(counts, i, tile)

A daughter filled free slot `i`: one free slot fewer in its tile.
"""
@inline function _alloc_slot_filled!(counts, i, T)
    # bounds: as in `_alloc_count_event!`
    @inbounds Atomix.@atomic counts[3, _alloc_tile(i, T)] -= Int32(1)
    return nothing
end

"""The standalone producer: every event of slots `1:n` counted into its tile."""
@kernel function _alloc_count!(counts, events, daughters, n, T)
    i = @index(Global, Linear)
    # bounds: i ≤ n ≤ the length of events and daughters
    if i <= n && @inbounds(events[i])
        _alloc_count_event!(counts, i, @inbounds(daughters[i]), T)
    end
end

"""The free count of tile `g` from the free flags of its slots (at most `n`)."""
@kernel function _alloc_rebuild!(counts, free, n, T, tiles)
    g = @index(Global, Linear)
    if g <= tiles
        s = Int32(0)
        for i in ((g - 1) * T + 1):min(g * T, n)
            # bounds: i ≤ n ≤ the length of free
            s += Int32(@inbounds(free[i]))
        end
        # bounds: g ≤ tiles, the columns of counts
        @inbounds counts[1, g] = Int32(0)
        @inbounds counts[2, g] = Int32(0)
        @inbounds counts[3, g] = s
    end
end

# ---------------------------------------------------------------------------------------
# Workgroup size

@kernel function _groupsize_probe!(out)
    i = @index(Global, Linear)
    # bounds: out has one entry
    i == 1 && (@inbounds out[1] = prod(@groupsize()) % Int32)
end

"""
    _probe_groupsize(backend, n) -> Int

The workgroup size that `backend` picks for a trivial kernel over `n` items when the kernel
leaves it open (one probe launch, then a read): KernelAbstractions' CPU grain, at most `n`;
on a GPU, the backend's largest workgroup, at most `n`. It bounds the scan's workgroup
memory.
"""
function _probe_groupsize(backend, n::Integer)
    out = KernelAbstractions.zeros(backend, Int32, 1)
    _groupsize_probe!(backend)(out; ndrange = Int(n))
    return Int(only(_host_copy(out)))
end

"""
    _kernel_groupsize(a::AllocationScan) -> Int

The fewest work items per workgroup that the backend picks for `a`'s compiled spine and
compact kernels, launched over `M` items (`a.bound`) with the workgroup left open: the
backend sizes it from the compiled kernel's own limit (on Metal each pipeline has its
own). The launches visit no tile (`n = 0`) and use the input element types that
[`allocation_allocate!`](@ref) accepts, so they compile the kernels a round launches.
"""
function _kernel_groupsize(a::AllocationScan)
    b, gsz, V = a.backend, a.groupsize, a.bound
    M = _bound(V)
    e, d = KernelAbstractions.zeros(b, Bool, 1), KernelAbstractions.zeros(b, Int32, 1)
    # n = 0 and no tile: no slot or count is read; one lane's scan
    probe(f::F) where {F} = (fill!(gsz, Int32(0)); f(); Int(only(_host_copy(gsz))))
    w1 = probe() do
        a.spine!(a.sums, a.totals, a.counts, gsz, 0, 1, 0, 1, V; ndrange = M)
    end
    w2 = probe() do
        a.compact!(
            a.list, a.first, a.free, a.totals, a.sums, gsz, e, d, e, 0, 0, 1, 0, 1, V;
            ndrange = M
        )
    end
    return min(w1, w2)
end

_bound(::Val{M}) where {M} = M

"""
    _scan_lanes(backend, tile) -> Int

The work items per workgroup of the allocation scan for a tile of `tile` slots: one per
slot on a device; one on KernelAbstractions' CPU backend, which runs a workgroup's items
one after another in one task (a single lane walks the tile with no barrier steps).
"""
_scan_lanes(backend, tile) = tile
_scan_lanes(::CPU, tile) = 1

"""
    _scan_per_lane(capacity, L) -> Int

The fewest slots per lane `K` such that the tiles of the capacity, `⌈capacity / (L·K)⌉`,
fit one spine workgroup of `L` lanes with `K` tile counts each: the smallest `K` with
`L·K ≥ ⌈√capacity⌉`.
"""
function _scan_per_lane(capacity, L)
    s = isqrt(capacity)
    s * s < capacity && (s += 1)
    return max(1, cld(s, L))
end

"""Steps of the Hillis-Steele scan across `L` lanes: ⌈log₂ L⌉."""
_scan_steps(L) = L <= 1 ? 0 : 8 * sizeof(Int) - leading_zeros(L - 1)

# ---------------------------------------------------------------------------------------
# Leaf primitives

"""The counters of slot `i`: (event, daughters wanted, free), as `Int32`."""
@inline function _alloc_item(events, daughters, free, i)
    # bounds: i ≤ n ≤ the length of each vector (`allocation_allocate!` checks it)
    e = @inbounds(events[i]) != 0
    d = e ? max(@inbounds(daughters[i]) % Int32, Int32(0)) : Int32(0)
    f = @inbounds(free[i]) != 0
    return (Int32(e), d, Int32(f))
end

@inline _add3(a, b) = (a[1] + b[1], a[2] + b[2], a[3] + b[3])

# The slots of lane `t` of tile `g`: `L` lanes of `K` slots per tile, at most `n`
@inline function _lane_slots(g, t, K, n, L)
    lo = (g - 1) * L * K + (t - 1) * K + 1
    return lo:min(lo + K - 1, n)
end

# bounds: t ≤ L, j ≤ 3, b ≤ 2 (the workgroup memory is (L, 3, 2))
@inline function _lds_get(lds, t, b)
    return (@inbounds(lds[t, 1, b]), @inbounds(lds[t, 2, b]), @inbounds(lds[t, 3, b]))
end
@inline function _lds_set!(lds, t, b, v)
    @inbounds lds[t, 1, b] = v[1]
    @inbounds lds[t, 2, b] = v[2]
    @inbounds lds[t, 3, b] = v[3]
    return nothing
end

# the buffer that holds the inclusive lane scan after `steps` steps
@inline _scan_buffer(steps) = 1 + steps % 2

"""Step `k` of the inclusive scan across the lanes (buffer 1 holds the lane sums)."""
@inline function _lane_scan_step!(lds, t, k)
    s = 2 - k % 2                       # read buffer: 1 on odd steps
    w = 3 - s
    d = 1 << (k - 1)
    v = _lds_get(lds, t, s)
    t > d && (v = _add3(v, _lds_get(lds, t - d, s)))
    _lds_set!(lds, t, w, v)
    return nothing
end

"""Lane `t`'s exclusive prefix within its workgroup, after the lane scan."""
@inline function _lane_prefix(lds, t, steps)
    return t > 1 ? _lds_get(lds, t - 1, _scan_buffer(steps)) :
        (Int32(0), Int32(0), Int32(0))
end

"""The sums of lane `t`'s slots of tile `g` into buffer 1 (none when `K = 0`)."""
@inline function _lane_reduce!(lds, events, daughters, free, g, t, K, n, L)
    s = (Int32(0), Int32(0), Int32(0))
    for i in _lane_slots(g, t, K, n, L)
        s = _add3(s, _alloc_item(events, daughters, free, i))
    end
    _lds_set!(lds, t, 1, s)
    return nothing
end

# bounds: m ≤ the tiles, the columns of `counts` and `sums`
@inline function _sum_get(sums, m)
    return (@inbounds(sums[1, m]), @inbounds(sums[2, m]), @inbounds(sums[3, m]))
end
@inline function _sum_set!(sums, m, v)
    @inbounds sums[1, m] = v[1]
    @inbounds sums[2, m] = v[2]
    @inbounds sums[3, m] = v[3]
    return nothing
end

# ---------------------------------------------------------------------------------------
# Spine: the exclusive scan of the tile counts in one pass (`tiles ≤ L·K`)
#
# Lane 1, not lane `L`, writes the totals a workgroup ends with (`lds[L, :, b]`): a
# comparison that only the last lane can satisfy is one a device compiler may fold away
# when it mis-states the index range (AMDGPU.jl 2.8 drops lane 1024).

@inline function _spine_reduce!(lds, counts, t, K, tiles, L)
    s = (Int32(0), Int32(0), Int32(0))
    for m in _lane_slots(1, t, K, tiles, L)
        s = _add3(s, _sum_get(counts, m))
    end
    _lds_set!(lds, t, 1, s)
    return nothing
end

"""
The exclusive prefix of each of lane `t`'s tiles into `sums[1:3, m]`, and whether
compaction visits the tile (`sums[4, m]`): it holds an event before the first that does
not fit (`D_m ≤ F`), or one of the first `min(F, D)` free slots. The event counts are
cleared for the next round.
"""
@inline function _spine_store!(sums, counts, lds, t, K, tiles, steps, L)
    total = _lds_get(lds, L, _scan_buffer(steps))
    F = total[3]
    need = min(F, total[2])
    run = _lane_prefix(lds, t, steps)
    for m in _lane_slots(1, t, K, tiles, L)
        c = _sum_get(counts, m)
        _sum_set!(sums, m, run)
        visit = (c[1] > 0) & (run[2] <= F) | (c[3] > 0) & (run[3] < need)
        # bounds: m ≤ the tiles, the columns of sums and counts
        @inbounds sums[4, m] = Int32(visit)
        @inbounds counts[1, m] = Int32(0)
        @inbounds counts[2, m] = Int32(0)
        run = _add3(run, c)
    end
    return nothing
end

# the totals; what proceeds is everything until `compact` finds an event that does not fit
@inline function _totals_set!(totals, v)
    # bounds: totals has 5 entries
    @inbounds totals[_ALLOC_EVENTS] = v[1]
    @inbounds totals[_ALLOC_DAUGHTERS] = v[2]
    @inbounds totals[_ALLOC_FREE] = v[3]
    @inbounds totals[_ALLOC_LISTED] = v[1]
    @inbounds totals[_ALLOC_TAKEN] = v[2]
    return nothing
end

# lane 1 of workgroup 1 records the workgroup size (probed by `_kernel_groupsize`)
@inline function _groupsize_set!(gsz, g, t, w)
    # bounds: gsz has one entry
    (g == 1 && t == 1) && (@inbounds gsz[1] = w % Int32)
    return nothing
end

"""
Pass 1 of the allocation, one workgroup of `L` lanes with `K` tile counts each: the
exclusive prefix of every tile's counts, the visit flags and the totals.
"""
@kernel function _alloc_spine!(
        sums, totals, counts, gsz, tiles, K, steps, L, ::Val{M}
    ) where {M}
    lds = @localmem Int32 (M, 3, 2)
    t = @index(Local, Linear)
    _groupsize_set!(gsz, 1, t, prod(@groupsize()))
    _spine_reduce!(lds, counts, t, K, tiles, L)
    @synchronize
    for k in 1:steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k)
        @synchronize
    end
    tz = @index(Local, Linear)
    _spine_store!(sums, counts, lds, tz, K, tiles, steps, L)
    tz == 1 && _totals_set!(totals, _lds_get(lds, L, _scan_buffer(steps)))
end

# ---------------------------------------------------------------------------------------
# Compact: the event list, first daughter ranks and the free list

"""The slots per lane that compaction walks in tile `g`: `K` if visited, else none."""
@inline function _visit_slots(sums, g, tiles, K)
    # bounds: g ≤ tiles, the columns of sums, when read
    return g <= tiles && @inbounds(sums[4, g]) != 0 ? K : 0
end

"""
The outputs of lane `t`'s slots of tile `g`, from the running prefix `run` (events,
daughters, free slots before the slot). Every slot writes its id to both lists: at the
next position if it lists, else at its tile's spare entry `dump`, which nothing reads (a
spare entry per tile keeps workgroups off each other's cache lines). An event
that does not fit while the daughters before it still do is the first one that waits
(there is exactly one such event): it writes what proceeds into the totals.
"""
@inline function _lane_compact!(
        list, first, freel, totals, run, events, daughters, free, g, t, K, n, L, dump
    )
    # bounds: totals has 5 entries
    F = @inbounds totals[_ALLOC_FREE]
    need = min(F, @inbounds totals[_ALLOC_DAUGHTERS])
    for i in _lane_slots(g, t, K, n, L)
        c = _alloc_item(events, daughters, free, i)
        fits = run[2] + c[2] <= F
        lists = (c[1] != 0) & fits
        k = ifelse(lists, run[1] + Int32(1), dump)
        # bounds: k ≤ the events ≤ n, or the spare entry ≤ capacity + tiles
        @inbounds list[k] = i % Int32
        @inbounds first[k] = run[2]
        if (c[1] != 0) & !fits & (run[2] <= F)
            @inbounds totals[_ALLOC_LISTED] = run[1]
            @inbounds totals[_ALLOC_TAKEN] = run[2]
        end
        # bounds: run[3] < need ≤ the free slots ≤ n, or the spare entry
        f = ifelse((c[3] != 0) & (run[3] < need), run[3] + Int32(1), dump)
        @inbounds freel[f] = i % Int32
        run = _add3(run, c)
    end
    return nothing
end

"""
Pass 2 of the allocation: workgroup `g` of `L` lanes scans tile `g` from its prefix
`sums[:, g]` and writes the event list, the first daughter ranks and its part of the free
list, if the spine marked the tile; any other workgroup reads no slot.
"""
@kernel function _alloc_compact!(
        list, first, freel, totals, sums, gsz, events, daughters, free, n, tiles, K, steps,
        L, ::Val{M}
    ) where {M}
    lds = @localmem Int32 (M, 3, 2)
    g = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(gsz, g, t, prod(@groupsize()))
    # one lane has no prefix within its workgroup (`_lane_prefix` never reads the sums)
    if L > 1
        Kg = _visit_slots(sums, g, tiles, K)
        _lane_reduce!(lds, events, daughters, free, g, t, Kg, n, L)
    end
    @synchronize
    for k in 1:steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k)
        @synchronize
    end
    gz = @index(Group, Linear)
    tz = @index(Local, Linear)
    Kz = _visit_slots(sums, gz, tiles, K)
    if Kz > 0
        _lane_compact!(
            list, first, freel, totals,
            _add3(_sum_get(sums, gz), _lane_prefix(lds, tz, steps)),
            events, daughters, free, gz, tz, Kz, n, L,
            (length(list) - size(sums, 2) + gz) % Int32
        )
    end
end
