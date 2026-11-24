# The allocation scan: a multi-workgroup reduce-then-scan over cell slots that allocates
# daughter ids deterministically (prior work: Merrill and Garland's reduce-then-scan).
#
# Every slot `i` of the capacity carries three counters: an event (0 or 1), the daughters
# its event wants (0 without an event) and whether the slot is free (0 or 1). The slots
# fall into tiles of `L·K` consecutive slots: a tile is one workgroup of `L` lanes, each
# walking `K` consecutive slots. Every tile keeps its counts on the device:
#
#   events, daughters wanted   stored each round by the producer of the events (the
#                              trigger), which runs in the tile shape: each lane sums its
#                              slots (`_alloc_lane_events`), the workgroup adds the lanes,
#                              and lane 1 stores the tile's sums (`_alloc_tile_counts!`)
#   free slots                 kept across rounds: `_alloc_slot_freed!` and
#                              `_alloc_slot_filled!` update it when a slot is freed or
#                              a daughter fills one; `allocation_rebuild!` recounts it
#                              from the free flags after host edits
#
# The free counts are summed by atomic adds, whose order does not matter; no atomic decides
# an id. Two launches allocate:
#
#   spine    (one workgroup) the exclusive scan of the tile counts, the totals, and which
#            tiles compaction must visit: a tile with an event before the first that does
#            not fit, or holding one of the first `min(F, D)` free slots (`F` free slots,
#            `D` daughters wanted). A tile count outside its range (a slot counted twice,
#            a slot freed twice) sets the status word, and then no tile is visited.
#   compact  (one workgroup per tile) a visited tile scans its slots from its prefix and
#            writes the event list in slot order, each listed event's first daughter rank
#            and its part of the free list; any other tile reads no slot and skips the
#            lane scan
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
# Tile shape: the lanes are the fewest work items that the backend picks for the compiled
# producer, spine and compact kernels in a launch whose workgroup it chooses
# (`_kernel_groupsize`), at most the capacity. KernelAbstractions' CPU backend runs the
# items of a workgroup one after another in one task, so there one lane walks the whole
# tile (`_scan_lanes`). The slots per lane: the fewest such that the tiles of the capacity
# fit one spine workgroup (`_scan_per_lane`), so the spine is a single pass. The lanes of
# a workgroup are added by a scan in workgroup memory (Hillis-Steele, ping-pong buffers).
#
# Index bounds of the `@inbounds` below: a slot `i` is ≤ the capacity, the length of the
# input vectors; a tile `g` is ≤ the tiles, the columns of `counts` and `sums` and the
# length of `free_counts`; `list`, `first` and `free` hold `capacity + tiles` entries
# (entry `capacity + g` takes the writes of tile `g`'s slots that list nothing); a lane `t`
# is ≤ the workgroup size ≤ `M`, the first dimension of the workgroup memory, and `L` ≤
# `M`; a counter `j` is ≤ the second dimension, and a buffer `b` ≤ 2; `totals` has 6
# entries, `groupsize` 1.

# totals: what was wanted, what proceeds, and whether the counts were valid
const _ALLOC_EVENTS = 1        # events wanted
const _ALLOC_DAUGHTERS = 2     # daughters wanted
const _ALLOC_FREE = 3          # free slots
const _ALLOC_LISTED = 4        # events that proceed (the length of the event list)
const _ALLOC_TAKEN = 5         # daughters allocated (free slots taken)
const _ALLOC_STATUS = 6        # 0; 1 when a tile count is out of range (nothing proceeds)

"""
    _TileMap(tile)

The tile of a slot without a division: `(i - 1) ÷ tile + 1 == ((i - 1)·mul) >> shift + 1`
for every `1 ≤ i ≤ typemax(Int32)` (Granlund and Montgomery 1994, theorem 4.2, with
`shift = 31 + ⌈log₂ tile⌉` and `mul = ⌊2^shift / tile⌋ + 1`).
"""
struct _TileMap
    mul::UInt64
    shift::UInt32
end

function _TileMap(tile::Integer)
    1 <= tile <= typemax(Int32) ||
        throw(ArgumentError("tile must be in 1:$(typemax(Int32)), got $tile"))
    l = tile == 1 ? 0 : 64 - leading_zeros(UInt64(tile - 1))
    s = 31 + l
    return _TileMap(div(UInt64(1) << s, UInt64(tile)) + UInt64(1), UInt32(s))
end

"""The tile of slot `i` (`1 ≤ i ≤ typemax(Int32)`), as `Int32`."""
@inline function _alloc_tile(i, m::_TileMap)
    x = ((i - 1) % UInt32) % UInt64
    return ((x * m.mul) >> m.shift) % Int32 + Int32(1)
end

"""
    AllocationScan(backend, capacity)

Preallocated buffers and kernels of the allocation scan over `capacity` cell slots on a
KernelAbstractions `backend` (`1 ≤ capacity ≤ typemax(Int32)`: slot ids and counters are
`Int32`). A round is: the producer counts its events ([`allocation_count!`](@ref), or the
same helpers inside the producer's own kernel), then [`allocation_allocate!`](@ref);
[`allocation_scan!`](@ref) does both. Every input covers the whole capacity: a slot that
holds no cell is a free slot without an event. The free counts per tile persist across
rounds: [`allocation_rebuild!`](@ref) sets them from the free flags (after host edits),
and the stages that free or fill a slot keep them current (`_alloc_slot_freed!`,
`_alloc_slot_filled!`). The results stay on the device:

- `list[1:m]`: the slots whose events proceed, in ascending order (`m` = `totals[4]`);
- `first[1:m]`: the daughters wanted before each listed event (its first daughter takes
  free slot `free[first[k] + 1]`);
- `free[1:min(f, d)]`: the first free slots in ascending order (`f` = `totals[3]`, `d` =
  `totals[2]`), at least the daughters allocated;
- `totals`: events wanted, daughters wanted, free slots, events that proceed, daughters
  allocated, status (`Int32`). The status is 1 when a tile count is out of range (the
  counts do not match any flags): then nothing proceeds and the lists are not written.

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
    tile_map::_TileMap  # the tile of a slot
    counts::S           # (2, tiles): events, daughters wanted (stored by the producer)
    free_counts::V      # (tiles): free slots, kept across rounds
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
        backend, Int(capacity), Int(L), K, _scan_steps(L), Val(Int(M)), _TileMap(L * K),
        z(2, tiles), z(tiles), z(4, tiles), z(6), z(capacity + tiles), z(capacity + tiles),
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

_alloc_tiles(a::AllocationScan) = length(a.free_counts)

function _check_inputs(a, vs...)
    all(v -> length(v) == a.capacity, vs) || throw(
        DimensionMismatch("the input vectors must hold the capacity, $(a.capacity) slots")
    )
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
    allocation_rebuild!(a::AllocationScan, free)

Set the free count of every tile from the free flags `free` (`Bool`, one per slot of the
capacity): after `free` was edited on the host (a new state, a reinitialization).
"""
function allocation_rebuild!(a::AllocationScan, free::AbstractVector)
    _check_flags(free)
    _check_inputs(a, free)
    tiles = _alloc_tiles(a)
    a.rebuild!(
        a.free_counts, free, a.capacity, _alloc_tile_slots(a), tiles; ndrange = tiles
    )
    return nothing
end

"""
    allocation_count!(a::AllocationScan, events, daughters)

The producer's part of a round as a kernel of its own (`events` `Bool`, `daughters`
`Int32`, one per slot of the capacity): each tile's events and daughters wanted. A
producer kernel (the trigger) runs the same helpers in the same tile shape instead
(`_alloc_lane_events`, then `_alloc_tile_counts!`).
"""
function allocation_count!(
        a::AllocationScan, events::AbstractVector, daughters::AbstractVector
    )
    _check_flags(events)
    _check_daughters(daughters)
    _check_inputs(a, events, daughters)
    L, tiles = a.lanes, _alloc_tiles(a)
    a.count!(
        a.counts, a.groupsize, events, daughters, a.capacity, tiles, a.per_lane, a.steps,
        L, a.bound; ndrange = tiles * L, workgroupsize = L
    )
    return nothing
end

"""
    allocation_allocate!(a::AllocationScan, events, daughters, free)

Enqueue the allocation over the capacity on `a`'s backend (no wait), once the round's
events are counted: `events[i]` and `free[i]` (`Bool`) are true when slot `i` has an event
or is free; `daughters[i]` (`Int32`) is the number of daughters its event wants (ignored
without an event, read as 0 when negative). The daughters wanted must sum to at most
`typemax(Int32)`. The tile counts must match the inputs; counts out of range set the
status. The results are in `a.list`, `a.first`, `a.free` and `a.totals`
([`AllocationScan`](@ref)). Other element types throw an `ArgumentError`.
"""
function allocation_allocate!(
        a::AllocationScan, events::AbstractVector, daughters::AbstractVector,
        free::AbstractVector
    )
    _check_flags(events, free)
    _check_daughters(daughters)
    _check_inputs(a, events, daughters, free)
    L, K, M, gsz, n, tiles = a.lanes, a.per_lane, a.bound, a.groupsize, a.capacity,
        _alloc_tiles(a)
    a.spine!(
        a.sums, a.totals, a.counts, a.free_counts, gsz, tiles, K, a.steps, L,
        _alloc_tile_slots(a), n, M; ndrange = L, workgroupsize = L
    )
    out = (; list = a.list, first = a.first, free = a.free, totals = a.totals)
    inp = (; events, daughters, free)
    a.compact!(
        out, inp, a.sums, gsz, n, tiles, K, a.steps, L, M; ndrange = tiles * L,
        workgroupsize = L
    )
    return nothing
end

"""
    allocation_scan!(a::AllocationScan, events, daughters, free)

One round: [`allocation_count!`](@ref), then [`allocation_allocate!`](@ref).
"""
function allocation_scan!(
        a::AllocationScan, events::AbstractVector, daughters::AbstractVector,
        free::AbstractVector
    )
    allocation_count!(a, events, daughters)
    allocation_allocate!(a, events, daughters, free)
    return nothing
end

# ---------------------------------------------------------------------------------------
# Leaf primitives

"""The counters of slot `i`: (event, daughters wanted, free), as `Int32`."""
@inline function _alloc_item(inp, i)
    # bounds: i ≤ the capacity, the length of each vector (`_check_inputs`)
    e = Int32(@inbounds(inp.events[i]))
    d = max(@inbounds(inp.daughters[i]) % Int32, Int32(0)) * e
    return (e, d, Int32(@inbounds(inp.free[i])))
end

@inline _add(a, b) = map(+, a, b)

# The slots of lane `t` of tile `g`: `L` lanes of `K` slots per tile, at most `n`
@inline function _lane_slots(g, t, K, n, L)
    lo = (g - 1) * L * K + (t - 1) * K + 1
    return lo:min(lo + K - 1, n)
end

# bounds: t ≤ L ≤ M, j ≤ N = the second dimension of lds, b ≤ 2
@inline _lds_get(lds, t, b, ::Val{N}) where {N} =
    ntuple(j -> @inbounds(lds[t, j, b]), Val(N))
@inline function _lds_set!(lds, t, b, v::NTuple{N}) where {N}
    for j in 1:N
        @inbounds lds[t, j, b] = v[j]
    end
    return nothing
end

# the buffer that holds the inclusive lane scan after `steps` steps
@inline _scan_buffer(steps) = 1 + steps % 2

"""Step `k` of the inclusive scan of `N` counters across the lanes (buffer 1 holds the
lane sums)."""
@inline function _lane_scan_step!(lds, t, k, ::Val{N}) where {N}
    s = 2 - k % 2                       # read buffer: 1 on odd steps
    w = 3 - s
    d = 1 << (k - 1)
    v = _lds_get(lds, t, s, Val(N))
    t > d && (v = _add(v, _lds_get(lds, t - d, s, Val(N))))
    _lds_set!(lds, t, w, v)
    return nothing
end

"""Lane `t`'s exclusive prefix within its workgroup, after the lane scan."""
@inline function _lane_prefix(lds, t, steps, ::Val{N}) where {N}
    return t > 1 ? _lds_get(lds, t - 1, _scan_buffer(steps), Val(N)) :
        ntuple(_ -> Int32(0), Val(N))
end

"""The workgroup's sums after the lane scan (lane `L`'s inclusive prefix)."""
@inline _lane_total(lds, steps, L, ::Val{N}) where {N} =
    _lds_get(lds, L, _scan_buffer(steps), Val(N))

# lane 1 of workgroup 1 records the workgroup size (probed by `_kernel_groupsize`)
@inline function _groupsize_set!(gsz, g, t, w)
    # bounds: gsz has one entry
    (g == 1 && t == 1) && (@inbounds gsz[1] = w % Int32)
    return nothing
end

# ---------------------------------------------------------------------------------------
# Producer: the tile counts of a round's events

"""
    _alloc_lane_events(events, daughters, g, t, K, n, L) -> (events, daughters)

The events and daughters wanted (negative read as 0) of lane `t`'s slots of tile `g`, in
the scan's tile shape (`L` lanes of `K` slots, `n` the capacity). The producer stores the
pair in workgroup memory, adds the lanes and calls `_alloc_tile_counts!`.
"""
@inline function _alloc_lane_events(events, daughters, g, t, K, n, L)
    s = (Int32(0), Int32(0))
    for i in _lane_slots(g, t, K, n, L)
        # bounds: i ≤ n, the length of events and daughters
        e = Int32(@inbounds(events[i]))
        s = _add(s, (e, max(@inbounds(daughters[i]) % Int32, Int32(0)) * e))
    end
    return s
end

"""
    _alloc_tile_counts!(counts, lds, g, t, steps, L, tiles)

After the producer's lane scan (`steps` steps over buffer 1 holding the lanes' pairs),
lane 1 stores tile `g`'s events and daughters wanted into `counts` (a plain store, no
atomic). Lane 1, not lane `L`, stores (see the spine).
"""
@inline function _alloc_tile_counts!(counts, lds, g, t, steps, L, tiles)
    if t == 1 && g <= tiles
        v = _lane_total(lds, steps, L, Val(2))
        # bounds: g ≤ tiles, the columns of counts
        @inbounds counts[1, g] = v[1]
        @inbounds counts[2, g] = v[2]
    end
    return nothing
end

"""
    _alloc_slot_freed!(free_counts, i, tile_map)

Slot `i` became free (its cell was removed): one more free slot in its tile
(`free_counts` = `a.free_counts`, `tile_map` = `a.tile_map`). Called after the round's
allocation, so the slot is usable from the next round on.
"""
@inline function _alloc_slot_freed!(free_counts, i, m::_TileMap)
    g = _alloc_tile(i, m)
    # bounds: i ≤ the capacity, so g ≤ the tiles, the length of free_counts
    @inbounds Atomix.@atomic :monotonic free_counts[g] += Int32(1)
    return nothing
end

"""
    _alloc_slot_filled!(free_counts, i, tile_map)

A daughter filled free slot `i`: one free slot fewer in its tile.
"""
@inline function _alloc_slot_filled!(free_counts, i, m::_TileMap)
    g = _alloc_tile(i, m)
    # bounds: as in `_alloc_slot_freed!`
    @inbounds Atomix.@atomic :monotonic free_counts[g] -= Int32(1)
    return nothing
end

"""
The standalone producer, one workgroup of `L` lanes per tile: every tile's events and
daughters wanted, from the same helpers a producer kernel calls.
"""
@kernel function _alloc_count!(
        counts, gsz, events, daughters, n, tiles, K, steps, L, ::Val{M}
    ) where {M}
    lds = @localmem Int32 (M, 2, 2)
    g = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(gsz, g, t, prod(@groupsize()))
    _lds_set!(lds, t, 1, _alloc_lane_events(events, daughters, g, t, K, n, L))
    @synchronize
    for k in 1:steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k, Val(2))
        @synchronize
    end
    _alloc_tile_counts!(
        counts, lds, @index(Group, Linear), @index(Local, Linear), steps, L, tiles
    )
end

"""The free count of tile `g` from the free flags of its slots (at most `n`)."""
@kernel function _alloc_rebuild!(free_counts, free, n, T, tiles)
    g = @index(Global, Linear)
    if g <= tiles
        s = Int32(0)
        for i in ((g - 1) * T + 1):min(g * T, n)
            # bounds: i ≤ n ≤ the length of free
            s += Int32(@inbounds(free[i]))
        end
        # bounds: g ≤ tiles, the length of free_counts
        @inbounds free_counts[g] = s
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

The fewest work items per workgroup that the backend picks for `a`'s compiled producer,
spine and compact kernels, launched over `M` items (`a.bound`) with the workgroup left
open: the backend sizes it from the compiled kernel's own limit (on Metal each pipeline
has its own). The launches visit no tile (no slot, no tile) and use the input element
types that [`allocation_allocate!`](@ref) accepts, so they compile the kernels a round
launches.
"""
function _kernel_groupsize(a::AllocationScan)
    b, gsz, V = a.backend, a.groupsize, a.bound
    M = _bound(V)
    e, d = KernelAbstractions.zeros(b, Bool, 1), KernelAbstractions.zeros(b, Int32, 1)
    # no slot and no tile: nothing is read or stored; one lane's scan
    probe(f::F) where {F} = (fill!(gsz, Int32(0)); f(); Int(only(_host_copy(gsz))))
    w0 = probe() do
        a.count!(a.counts, gsz, e, d, 0, 0, 1, 0, 1, V; ndrange = M)
    end
    w1 = probe() do
        a.spine!(
            a.sums, a.totals, a.counts, a.free_counts, gsz, 0, 1, 0, 1, 1, 0, V;
            ndrange = M
        )
    end
    out = (; list = a.list, first = a.first, free = a.free, totals = a.totals)
    w2 = probe() do
        a.compact!(
            out, (; events = e, daughters = d, free = e), a.sums, gsz, 0, 0, 1, 0, 1, V;
            ndrange = M
        )
    end
    return min(w0, w1, w2)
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
# Spine: the exclusive scan of the tile counts in one pass (`tiles ≤ L·K`)
#
# Lane 1, not lane `L`, writes the totals a workgroup ends with (`lds[L, :, b]`): a
# comparison that only the last lane can satisfy is one a device compiler may fold away
# when it mis-states the index range (AMDGPU.jl 2.8 drops lane 1024).

"""
The counts of tile `m` (`T` slots per tile, `n` the capacity): (events, daughters wanted,
free slots, 1 if a count is out of range else 0). Events and free slots are in range when
in `0:slots` (the tile's slots), daughters when `≥ 0`.
"""
@inline function _tile_get(counts, free_counts, m, T, n)
    # bounds: m ≤ the tiles, the columns of counts and the length of free_counts
    e, d, f = @inbounds(counts[1, m]), @inbounds(counts[2, m]), @inbounds(free_counts[m])
    slots = (min(m * T, n) - (m - 1) * T) % Int32
    ok = (Int32(0) <= e <= slots) & (Int32(0) <= f <= slots) & (d >= Int32(0))
    return (e, d, f, Int32(!ok))
end

@inline function _spine_reduce!(lds, counts, free_counts, t, K, tiles, L, T, n)
    s = ntuple(_ -> Int32(0), Val(4))
    for m in _lane_slots(1, t, K, tiles, L)
        s = _add(s, _tile_get(counts, free_counts, m, T, n))
    end
    _lds_set!(lds, t, 1, s)
    return nothing
end

"""
The exclusive prefix of each of lane `t`'s tiles into `sums[1:3, m]`, and whether
compaction visits the tile (`sums[4, m]`): no tile count is out of range, and the tile
holds an event before the first that does not fit (`D_m ≤ F`) or one of the first
`min(F, D)` free slots.
"""
@inline function _spine_store!(sums, counts, free_counts, lds, t, K, tiles, steps, L, T, n)
    total = _lane_total(lds, steps, L, Val(4))
    ok = total[4] == 0
    F = total[3]
    need = min(F, total[2])
    run = _lane_prefix(lds, t, steps, Val(4))
    for m in _lane_slots(1, t, K, tiles, L)
        c = _tile_get(counts, free_counts, m, T, n)
        visit = ok & ((c[1] > 0) & (run[2] <= F) | (c[3] > 0) & (run[3] < need))
        # bounds: m ≤ the tiles, the columns of sums
        @inbounds sums[1, m] = run[1]
        @inbounds sums[2, m] = run[2]
        @inbounds sums[3, m] = run[3]
        @inbounds sums[4, m] = Int32(visit)
        run = _add(run, c)
    end
    return nothing
end

# the totals; what proceeds is everything until `compact` finds an event that does not
# fit, and nothing when a tile count is out of range
@inline function _totals_set!(totals, v)
    ok = v[4] == 0
    # bounds: totals has 6 entries
    @inbounds totals[_ALLOC_EVENTS] = v[1]
    @inbounds totals[_ALLOC_DAUGHTERS] = v[2]
    @inbounds totals[_ALLOC_FREE] = v[3]
    @inbounds totals[_ALLOC_LISTED] = ifelse(ok, v[1], Int32(0))
    @inbounds totals[_ALLOC_TAKEN] = ifelse(ok, v[2], Int32(0))
    @inbounds totals[_ALLOC_STATUS] = Int32(!ok)
    return nothing
end

"""
Pass 1 of the allocation, one workgroup of `L` lanes with `K` tile counts each: the
exclusive prefix of every tile's counts, the visit flags, the totals and the status.
"""
@kernel function _alloc_spine!(
        sums, totals, counts, free_counts, gsz, tiles, K, steps, L, T, n, ::Val{M}
    ) where {M}
    lds = @localmem Int32 (M, 4, 2)
    t = @index(Local, Linear)
    _groupsize_set!(gsz, 1, t, prod(@groupsize()))
    _spine_reduce!(lds, counts, free_counts, t, K, tiles, L, T, n)
    @synchronize
    for k in 1:steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k, Val(4))
        @synchronize
    end
    tz = @index(Local, Linear)
    _spine_store!(sums, counts, free_counts, lds, tz, K, tiles, steps, L, T, n)
    tz == 1 && _totals_set!(totals, _lane_total(lds, steps, L, Val(4)))
end

# ---------------------------------------------------------------------------------------
# Compact: the event list, first daughter ranks and the free list

"""The slots per lane that compaction walks in tile `g`: `K` if visited, else none."""
@inline function _visit_slots(sums, g, tiles, K)
    # bounds: g ≤ tiles, the columns of sums, when read
    return g <= tiles && @inbounds(sums[4, g]) != 0 ? K : 0
end

"""The lane-scan steps of a workgroup: `steps` if its tile is visited, else none. Lane 1
stores the visit flag in `visit[1]` before a barrier, so every lane reads the same
count (a workgroup-uniform trip count)."""
@inline _visit_steps(visit, steps) = ifelse(@inbounds(visit[1]) != 0, steps, 0)

"""The sums of lane `t`'s slots of tile `g` into buffer 1 (none when `K = 0`)."""
@inline function _lane_reduce!(lds, inp, g, t, K, n, L)
    s = ntuple(_ -> Int32(0), Val(3))
    for i in _lane_slots(g, t, K, n, L)
        s = _add(s, _alloc_item(inp, i))
    end
    _lds_set!(lds, t, 1, s)
    return nothing
end

"""
The outputs of lane `t`'s slots of tile `g`, from the running prefix `run` (events,
daughters, free slots before the slot). Every slot writes its id to both lists: at the
next position if it lists, else at its tile's spare entry `spare`, which nothing reads (a
spare entry per tile keeps workgroups off each other's cache lines). An event that does
not fit while the daughters before it still do is the first one that waits (there is
exactly one such event): the lane keeps what proceeds before it and writes it into the
totals after the loop.
"""
@inline function _lane_compact!(out, inp, run, g, t, K, n, L, spare::Int)
    # bounds: totals has 6 entries
    F = @inbounds out.totals[_ALLOC_FREE]
    need = min(F, @inbounds out.totals[_ALLOC_DAUGHTERS])
    waits, listed, taken = false, Int32(0), Int32(0)
    for i in _lane_slots(g, t, K, n, L)
        c = _alloc_item(inp, i)
        event = c[1] != 0
        fits = run[2] + c[2] <= F
        k = ifelse(event & fits, Int(run[1]) + 1, spare)
        # bounds: the tile counts are in range (else no tile is visited), so the prefix
        # plus the tile's own slots is ≤ the capacity: k ≤ the capacity, or the spare
        # entry ≤ capacity + tiles
        @inbounds out.list[k] = i % Int32
        @inbounds out.first[k] = run[2]
        w = event & !fits & (run[2] <= F)
        waits |= w
        listed = ifelse(w, run[1], listed)
        taken = ifelse(w, run[2], taken)
        # bounds: as for k
        f = ifelse((c[3] != 0) & (run[3] < need), Int(run[3]) + 1, spare)
        @inbounds out.free[f] = i % Int32
        run = _add(run, c)
    end
    if waits
        @inbounds out.totals[_ALLOC_LISTED] = listed
        @inbounds out.totals[_ALLOC_TAKEN] = taken
    end
    return nothing
end

"""
Pass 2 of the allocation: workgroup `g` of `L` lanes scans tile `g` from its prefix
`sums[:, g]` and writes the event list, the first daughter ranks and its part of the free
list (`out`: `list`, `first`, `free`, `totals`), if the spine marked the tile; any other
workgroup reads no slot and runs no lane-scan step. `inp` holds the `events`, `daughters`
and `free` inputs.
"""
@kernel function _alloc_compact!(
        out, inp, sums, gsz, n, tiles, K, steps, L, ::Val{M}
    ) where {M}
    lds = @localmem Int32 (M, 3, 2)
    visit = @localmem Int32 (1,)
    g = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(gsz, g, t, prod(@groupsize()))
    Kg = _visit_slots(sums, g, tiles, K)
    # bounds: visit has one entry
    t == 1 && (@inbounds visit[1] = Kg % Int32)
    # one lane has no prefix within its workgroup (`_lane_prefix` never reads the sums)
    L > 1 && _lane_reduce!(lds, inp, g, t, Kg, n, L)
    @synchronize
    for k in 1:_visit_steps(visit, steps)
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k, Val(3))
        @synchronize
    end
    gz = @index(Group, Linear)
    tz = @index(Local, Linear)
    Kz = _visit_slots(sums, gz, tiles, K)
    if Kz > 0
        _lane_compact!(
            out, inp, _add(_sum_get(sums, gz), _lane_prefix(lds, tz, steps, Val(3))), gz,
            tz, Kz, n, L, length(out.list) - size(sums, 2) + gz
        )
    end
end

# bounds: m ≤ the tiles, the columns of sums
@inline _sum_get(sums, m) =
    (@inbounds(sums[1, m]), @inbounds(sums[2, m]), @inbounds(sums[3, m]))
