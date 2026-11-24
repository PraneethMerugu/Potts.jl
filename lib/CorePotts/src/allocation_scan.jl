# The allocation scan: a multi-workgroup reduce-then-scan over cell slots that allocates
# daughter ids deterministically (prior work: Merrill and Garland's reduce-then-scan).
#
# Every slot `i` carries three counters: an event (0 or 1), the daughters its event wants
# (0 without an event) and whether the slot is free (0 or 1). Three launches:
#
#   reduce   (one workgroup per tile) the tile's counter sums
#   spine    (one workgroup) the exclusive scan of the tile sums, a chunk of tiles at a
#            time, and the totals
#   compact  (one workgroup per tile) the scan of the tile, seeded with its prefix; writes
#            the event list in slot order, each listed event's first daughter rank and the
#            free list in ascending slot order
#
# Daughter `j` (1-based) of listed event `m` takes free slot `free[first[m] + j]`, so the
# k-th daughter in slot order gets the k-th free slot in ascending order. Event `i`
# proceeds when its daughters fit, `D_i + d_i ≤ F` (`D_i` the daughters wanted before `i`,
# `F` the free slots). `D_i` never decreases, so the events that proceed are the longest
# prefix of the events that fits; the rest wait. No block waits for another inside a
# launch (the launch boundaries synchronize), so the scan needs no forward-progress
# guarantee, and integer sums make every output independent of scheduling.
#
# Tile shape: a workgroup of `lanes` work items, each walking `per_lane` consecutive slots
# serially, then a scan across the lanes in workgroup memory (Hillis-Steele, ping-pong
# buffers). The tile is the workgroup the backend picks for a dynamic launch over the
# capacity (`_probe_groupsize`). A device runs it as `lanes = tile`, one slot per lane;
# KernelAbstractions' CPU backend runs the items of a workgroup one after another in one
# task, so there `lanes = 1` and the lane walks the whole tile (`_scan_lanes`).
#
# Index bounds of the `@inbounds` below: a slot `i` is ≤ `n` ≤ the capacity, the length of
# the input vectors and of `list`, `first` and `free`; a tile `g` is ≤ the tiles of the
# capacity, the columns of `sums`; a lane `t` is ≤ `L`, the first dimension of the
# workgroup memory; counter `j` ≤ 3 and buffer `b` ≤ 2; `totals` has 5 entries.

# totals: what was wanted, and what proceeds
const _ALLOC_EVENTS = 1        # events wanted
const _ALLOC_DAUGHTERS = 2     # daughters wanted
const _ALLOC_FREE = 3          # free slots
const _ALLOC_LISTED = 4        # events that proceed (the length of the event list)
const _ALLOC_TAKEN = 5         # daughters allocated (free slots taken)

"""
    AllocationScan(backend, capacity)

Preallocated buffers and kernels of the allocation scan over `capacity` cell slots on a
KernelAbstractions `backend`. [`allocation_scan!`](@ref) runs it; its results stay on the
device:

- `list[1:m]`: the slots whose events proceed, in ascending order (`m` = `totals[4]`);
- `first[1:m]`: the daughters wanted before each listed event (its first daughter takes
  free slot `free[first[k] + 1]`);
- `free[1:f]`: the free slots in ascending order (`f` = `totals[3]`);
- `totals`: events wanted, daughters wanted, free slots, events that proceed, daughters
  allocated (`Int32`).

The workgroup is probed once here (`_probe_groupsize`), and every buffer is sized by
`capacity`; a scan allocates nothing but what the backend's launches allocate.
"""
struct AllocationScan{
        B, V <: AbstractVector{Int32}, S <: AbstractMatrix{Int32}, K1, K2, K3,
    }
    backend::B
    capacity::Int
    lanes::Int          # work items per workgroup
    per_lane::Int       # consecutive slots (or tile sums) per work item
    steps::Int          # steps of the scan across the lanes
    sums::S             # (3, tiles): tile sums, then their exclusive prefixes
    totals::V
    list::V
    first::V
    free::V
    reduce!::K1
    spine!::K2
    compact!::K3
end

function AllocationScan(backend, capacity::Integer)
    capacity >= 1 || throw(ArgumentError("capacity must be at least 1, got $capacity"))
    tile = _probe_groupsize(backend, capacity)
    L = _scan_lanes(backend, tile)
    return AllocationScan(backend, capacity, L, cld(tile, L))
end

# a given tile shape: `L` lanes of `K` slots (tests run every shape on every backend)
function AllocationScan(backend, capacity::Integer, L::Integer, K::Integer)
    (L >= 1 && K >= 1) || throw(ArgumentError("lanes and slots per lane must be positive"))
    z(dims...) = KernelAbstractions.zeros(backend, Int32, dims...)
    return AllocationScan(
        backend, Int(capacity), Int(L), Int(K), _scan_steps(L),
        z(3, cld(capacity, L * K)), z(5), z(capacity), z(capacity), z(capacity),
        _alloc_reduce!(backend, L),
        _alloc_spine!(backend, L), _alloc_compact!(backend, L)
    )
end

function Base.show(io::IO, a::AllocationScan)
    return print(
        io, "AllocationScan(", a.backend, ", capacity ", a.capacity, ", ", a.lanes,
        " lanes × ", a.per_lane, " slots per workgroup)"
    )
end

"""
    allocation_scan!(a::AllocationScan, events, daughters, free; n = a.capacity)

Enqueue the allocation scan of slots `1:n` on `a`'s backend (no wait). `events[i]` and
`free[i]` are nonzero when slot `i` has an event or is free; `daughters[i]` is the number
of daughters its event wants (ignored without an event, read as 0 when negative). The
daughters wanted must sum to at most `typemax(Int32)`. The results are in `a.list`,
`a.first`, `a.free` and `a.totals` ([`AllocationScan`](@ref)).
"""
function allocation_scan!(
        a::AllocationScan, events::AbstractVector, daughters::AbstractVector,
        free::AbstractVector; n::Integer = a.capacity
    )
    0 <= n <= a.capacity ||
        throw(ArgumentError("n = $n is outside 0:$(a.capacity), the scan's capacity"))
    (length(events) >= n && length(daughters) >= n && length(free) >= n) ||
        throw(DimensionMismatch("events, daughters and free must hold n = $n slots"))
    L, K = a.lanes, a.per_lane
    tiles = cld(Int(n), L * K)
    lanes = Val(L)
    a.reduce!(a.sums, events, daughters, free, n, K, a.steps, lanes; ndrange = tiles * L)
    a.spine!(
        a.sums, a.totals, tiles, K, cld(tiles, L * K), a.steps, lanes; ndrange = L
    )
    a.compact!(
        a.list, a.first, a.free, a.totals, a.sums, events, daughters, free, n, K, a.steps,
        lanes; ndrange = tiles * L
    )
    return nothing
end

# ---------------------------------------------------------------------------------------
# Backend probe

@kernel function _groupsize_probe!(out)
    i = @index(Global, Linear)
    # bounds: out has one entry
    i == 1 && (@inbounds out[1] = Int32(prod(@groupsize())))
end

"""
    _probe_groupsize(backend, n) -> Int

The workgroup size that `backend` picks for a launch over `n` items when the kernel leaves
it open (one probe launch, then a read): KernelAbstractions' CPU grain, at most `n`; on a
GPU, the backend's own launch configuration, at most `n`; never above
`_workitem_limit(backend)`.
"""
function _probe_groupsize(backend, n::Integer)
    out = KernelAbstractions.zeros(backend, Int32, 1)
    _groupsize_probe!(backend)(out; ndrange = Int(n))
    return min(Int(only(_host_copy(out))), _workitem_limit(backend))
end

"""
    _workitem_limit(backend) -> Int

The most work items per workgroup whose indices compile correctly on `backend`. A backend
extension lowers it where the device compiler mis-states the index range (ROCm).
"""
_workitem_limit(backend) = typemax(Int)

"""
    _scan_lanes(backend, tile) -> Int

The work items per workgroup of the allocation scan for a tile of `tile` slots: one per
slot on a device; one on KernelAbstractions' CPU backend, which runs a workgroup's items
one after another in one task (a single lane walks the tile with no barrier steps).
"""
_scan_lanes(backend, tile) = tile
_scan_lanes(::CPU, tile) = 1

"""Steps of the Hillis-Steele scan across `L` lanes: ⌈log₂ L⌉."""
_scan_steps(L) = L <= 1 ? 0 : 8 * sizeof(Int) - leading_zeros(L - 1)

# ---------------------------------------------------------------------------------------
# Leaf primitives

"""The counters of slot `i`: (event, daughters wanted, free), as `Int32`."""
@inline function _alloc_item(events, daughters, free, i)
    # bounds: i ≤ n ≤ the length of each vector (`allocation_scan!` checks it)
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

"""The sums of lane `t`'s slots of tile `g` into buffer 1."""
@inline function _lane_reduce!(lds, events, daughters, free, g, t, K, n, L)
    s = (Int32(0), Int32(0), Int32(0))
    for i in _lane_slots(g, t, K, n, L)
        s = _add3(s, _alloc_item(events, daughters, free, i))
    end
    _lds_set!(lds, t, 1, s)
    return nothing
end

# bounds: m ≤ the tiles, the columns of `sums`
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
# Reduce: the counter sums of each tile into `sums[:, g]`

"""
Pass 1 of the allocation scan: workgroup `g` sums the counters of tile `g` into
`sums[:, g]`.
"""
@kernel function _alloc_reduce!(
        sums, events, daughters, free, n, K, steps, ::Val{L}
    ) where {L}
    lds = @localmem Int32 (L, 3, 2)
    g = @index(Group, Linear)
    t = @index(Local, Linear)
    _lane_reduce!(lds, events, daughters, free, g, t, K, n, L)
    @synchronize
    for k in 1:steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k)
        @synchronize
    end
    gz = @index(Group, Linear)
    tz = @index(Local, Linear)
    tz == L && _sum_set!(sums, gz, _lds_get(lds, L, _scan_buffer(steps)))
end

# ---------------------------------------------------------------------------------------
# Spine: the exclusive scan of the tile sums, one chunk of L·K tiles per round

@inline function _spine_reduce!(lds, sums, c, t, K, tiles, L)
    s = (Int32(0), Int32(0), Int32(0))
    for m in _lane_slots(c, t, K, tiles, L)
        s = _add3(s, _sum_get(sums, m))
    end
    _lds_set!(lds, t, 1, s)
    return nothing
end

@inline function _spine_store!(sums, lds, carry, c, t, K, tiles, steps, L)
    # bounds: carry has 3 entries
    run = _add3(
        (@inbounds(carry[1]), @inbounds(carry[2]), @inbounds(carry[3])),
        _lane_prefix(lds, t, steps)
    )
    for m in _lane_slots(c, t, K, tiles, L)
        v = _sum_get(sums, m)
        _sum_set!(sums, m, run)
        run = _add3(run, v)
    end
    return nothing
end

@inline function _carry_advance!(carry, lds, steps, L)
    v = _lds_get(lds, L, _scan_buffer(steps))
    # bounds: carry has 3 entries
    @inbounds carry[1] += v[1]
    @inbounds carry[2] += v[2]
    @inbounds carry[3] += v[3]
    return nothing
end

# the totals; what proceeds is everything until `compact` finds an event that does not fit
@inline function _totals_set!(totals, carry)
    # bounds: totals has 5 entries, carry 3
    @inbounds totals[_ALLOC_EVENTS] = carry[1]
    @inbounds totals[_ALLOC_DAUGHTERS] = carry[2]
    @inbounds totals[_ALLOC_FREE] = carry[3]
    @inbounds totals[_ALLOC_LISTED] = carry[1]
    @inbounds totals[_ALLOC_TAKEN] = carry[2]
    return nothing
end

"""
Pass 2 of the allocation scan, one workgroup: the exclusive prefix of every tile sum (in
place) and the totals, over `chunks` chunks of `L·K` tiles.
"""
@kernel function _alloc_spine!(sums, totals, tiles, K, chunks, steps, ::Val{L}) where {L}
    lds = @localmem Int32 (L, 3, 2)
    carry = @localmem Int32 (3,)
    t0 = @index(Local, Linear)
    if t0 == 1
        # bounds: carry has 3 entries
        @inbounds carry[1] = Int32(0)
        @inbounds carry[2] = Int32(0)
        @inbounds carry[3] = Int32(0)
    end
    @synchronize
    for c in 1:chunks
        ta = @index(Local, Linear)
        _spine_reduce!(lds, sums, c, ta, K, tiles, L)
        @synchronize
        for k in 1:steps
            tk = @index(Local, Linear)
            _lane_scan_step!(lds, tk, k)
            @synchronize
        end
        tb = @index(Local, Linear)
        _spine_store!(sums, lds, carry, c, tb, K, tiles, steps, L)
        @synchronize
        tc = @index(Local, Linear)
        tc == 1 && _carry_advance!(carry, lds, steps, L)
        @synchronize
    end
    tz = @index(Local, Linear)
    tz == 1 && _totals_set!(totals, carry)
end

# ---------------------------------------------------------------------------------------
# Compact: the event list, first daughter ranks and the free list

"""
The outputs of lane `t`'s slots of tile `g`, from the running prefix `run` (events,
daughters, free slots before the slot). An event that does not fit while the daughters
before it still do is the first one that waits (there is exactly one such event): it
writes what proceeds into the totals.
"""
@inline function _lane_compact!(
        list, first, freel, totals, run, events, daughters, free, g, t, K, n, L
    )
    # bounds: totals has 5 entries
    F = @inbounds totals[_ALLOC_FREE]
    for i in _lane_slots(g, t, K, n, L)
        c = _alloc_item(events, daughters, free, i)
        if c[1] != 0
            if run[2] + c[2] <= F
                # bounds: run[1] < the events, ≤ n − 1 (list and first hold capacity)
                @inbounds list[run[1] + 1] = i % Int32
                @inbounds first[run[1] + 1] = run[2]
            elseif run[2] <= F
                @inbounds totals[_ALLOC_LISTED] = run[1]
                @inbounds totals[_ALLOC_TAKEN] = run[2]
            end
        end
        # bounds: run[3] < the free slots ≤ n
        c[3] != 0 && (@inbounds freel[run[3] + 1] = i % Int32)
        run = _add3(run, c)
    end
    return nothing
end

"""
Pass 3 of the allocation scan: workgroup `g` scans tile `g` from its prefix `sums[:, g]`
and writes the event list, the first daughter ranks and the free list.
"""
@kernel function _alloc_compact!(
        list, first, freel, totals, sums, events, daughters, free, n, K, steps, ::Val{L}
    ) where {L}
    lds = @localmem Int32 (L, 3, 2)
    g = @index(Group, Linear)
    t = @index(Local, Linear)
    # one lane has no prefix within its workgroup (`_lane_prefix` never reads the sums)
    L > 1 && _lane_reduce!(lds, events, daughters, free, g, t, K, n, L)
    @synchronize
    for k in 1:steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k)
        @synchronize
    end
    gz = @index(Group, Linear)
    tz = @index(Local, Linear)
    _lane_compact!(
        list, first, freel, totals,
        _add3(_sum_get(sums, gz), _lane_prefix(lds, tz, steps)),
        events, daughters, free, gz, tz, K, n, L
    )
end
