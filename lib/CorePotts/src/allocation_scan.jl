# The allocation scan: a multi-workgroup reduce-then-scan over cell slots that allocates
# daughter ids deterministically (prior work: Merrill and Garland's reduce-then-scan).
#
# Two bitmasks of 32-bit words cover the slots: slot `i` is bit `(i - 1) % 32` of word
# `(i - 1) ÷ 32 + 1`.
#
#   event words   one bit per slot with an event, written each round by the producer of
#                 the events (the trigger). The daughters an event wants stay in the
#                 producer's own `daughters` vector, which compaction reads at event bits.
#   free words    one bit per free slot, kept across rounds: `_alloc_slot_freed!` and
#                 `_alloc_slot_filled!` set and clear a bit when a slot is freed or a
#                 daughter fills it; `allocation_rebuild!` packs them from free flags
#
# The slots fall into tiles of `L·K` consecutive slots: a tile is one workgroup of `L`
# lanes, each owning `K` consecutive slots, a whole number of words. Every tile keeps its
# counts on the device:
#
#   events, daughters wanted   stored each round by the producer, which runs in the tile
#                              shape: each lane packs and stores its event words and sums
#                              its slots (`_alloc_lane_events!`), the workgroup adds the
#                              lanes, and lane 1 stores the tile's sums
#                              (`_alloc_tile_counts!`)
#   free slots                 kept across rounds with the free words, by the same helpers
#
# A lane owns its event words, so the producer stores them without atomics. Free bits
# change at scattered slots, so the helpers set and clear them with 32-bit atomic `or` and
# `and`, and add to the free counts with atomic adds; their order does not matter, and no
# atomic decides an id. Two launches allocate:
#
#   spine    (one workgroup) the exclusive scan of the tile counts, the totals, and which
#            tiles compaction must visit: a tile with an event before the first that does
#            not fit, or holding one of the first `min(F, D)` free slots (`F` free slots,
#            `D` daughters wanted). A tile count outside `0:slots` (free slots, events) or
#            below 0 (daughters) sets the status word, and then no tile is visited.
#   compact  (one workgroup per tile) a visited tile reads its words: the population count
#            gives each lane's prefix within the tile, and each lane then walks the set bits
#            of its words (trailing-zero count), reads the daughters of the event bits only,
#            and writes each listed entry once. Any other tile reads no word and skips the
#            lane scan. A visited tile whose population counts differ from its event count
#            or free count sets the status word and writes nothing.
#
# The status therefore catches counts out of range anywhere, and words that disagree with
# their counts in a visited tile: a slot freed twice or filled while not free (the atomic
# `or` and `and` are idempotent, the count is not). Two errors in one tile that cancel go
# unseen. A tile that is not visited is not read, so a mismatch there goes unseen too. It
# cannot put a daughter on an occupied slot or write out of range: every listed entry
# comes from a visited tile whose words match its counts, and those tiles hold the first
# `min(F, D)` counted free slots. With the status set, the round's results are invalid and
# must not be applied.
#
# A quiet round therefore reads every tile count once and no word. In a visited tile the
# cost is its words plus its listed events and free slots: an event walk stops at the
# first event that does not fit, a free walk at the `min(F, D)`-th free slot. Daughter `j`
# (1-based) of listed event `m` takes free slot `free[first[m] + j]`, so the k-th daughter
# in slot order gets the k-th free slot in ascending order. Event `i` proceeds when its
# daughters fit, `D_i + d_i ≤ F` (`D_i` the daughters wanted before `i`). `D_i` never
# decreases, so the events that proceed are the longest prefix of the events that fits; the
# rest wait. No block waits for another inside a launch (the launch boundaries
# synchronize), so the scan needs no forward-progress guarantee, and integer sums make every
# output independent of scheduling.
#
# Words are 32 bits because the free words take atomic `or` and `and`, and Metal offers
# those on 32-bit integers only. The event words use the same width, so a lane's event and
# free words cover the same slots.
#
# Tile shape: the lanes are the fewest work items that the backend picks for the compiled
# producer, rebuild, spine and compact kernels in a launch whose workgroup it chooses
# (`_kernel_groupsize`), at most the words of the capacity. KernelAbstractions' CPU backend
# runs the items of a workgroup one after another in one task, so there one lane walks the
# whole tile (`_scan_lanes`). The slots per lane: the fewest whole words such that the tile
# holds at least `⌈√capacity⌉` slots (`_scan_per_lane`), so the spine is one pass over at
# most `⌈√capacity⌉` tiles, each spine lane adding `⌈tiles / L⌉` of them. The lanes of a
# workgroup are added by a scan in workgroup memory (Hillis-Steele, ping-pong buffers).
#
# Index bounds of the `@inbounds` below: a slot `i` is ≤ the capacity, the length of the
# input vectors; a word `w` is ≤ the words, `⌈capacity / 32⌉`, the length of both word
# vectors; a tile `g` is ≤ the tiles, the columns of `counts` and `sums` and the length of
# `free_counts`; `list`, `first` and `free` hold `capacity` entries; a lane `t` is ≤ the
# workgroup size ≤ `M`, the first dimension of the workgroup memory, and `L` ≤ `M`; a
# counter `j` is ≤ the second dimension, and a buffer `b` ≤ 2; `totals` has 6 entries,
# `groupsize` 1.

# totals: what was wanted, what proceeds, and whether the counts were valid
const _ALLOC_EVENTS = 1        # events wanted
const _ALLOC_DAUGHTERS = 2     # daughters wanted
const _ALLOC_FREE = 3          # free slots
const _ALLOC_LISTED = 4        # events that proceed (the length of the event list)
const _ALLOC_TAKEN = 5         # daughters allocated (free slots taken)
# 0; 1 when a tile's counts are out of range or disagree with its words (an invalid round)
const _ALLOC_STATUS = 6

const _ALLOC_BITS = 32         # slots per word (the words are `UInt32`)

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
`Int32`). A round is: the producer marks its events ([`allocation_count!`](@ref), or the
same helpers inside the producer's own kernel), then [`allocation_allocate!`](@ref);
[`allocation_scan!`](@ref) does both. A slot that holds no cell is a free slot without an
event. The free slots persist across rounds as a bitmask with a count per tile:
[`allocation_rebuild!`](@ref) sets both from free flags (after host edits), and the stages
that free or fill a slot keep them current (`_alloc_slot_freed!`, `_alloc_slot_filled!`).
The results stay on the device:

- `list[1:m]`: the slots whose events proceed, in ascending order (`m` = `totals[4]`);
- `first[1:m]`: the daughters wanted before each listed event (its first daughter takes
  free slot `free[first[k] + 1]`);
- `free[1:t]`: the first free slots in ascending order, `t` = `totals[5]` of them (the
  daughters allocated); up to `min(f, d)` are written (`f` = `totals[3]`, `d` =
  `totals[2]`);
- `totals`: events wanted, daughters wanted, free slots, events that proceed, daughters
  allocated, status (`Int32`). The status is 1 when a tile count is out of range (then
  nothing proceeds and the lists are not written), or when a visited tile's words
  disagree with its counts, as after a slot freed twice or filled while not free (that
  tile writes nothing). With status 1 the round is invalid and must not be applied.

The workgroup is probed once here from the compiled kernels (`_kernel_groupsize`), and
every buffer is sized by `capacity`; a round allocates nothing but what the backend's
launches allocate.
"""
struct AllocationScan{
        B, V <: AbstractVector{Int32}, W <: AbstractVector{UInt32},
        S <: AbstractMatrix{Int32}, K1, K2, K3, K4, M,
    }
    backend::B
    capacity::Int
    lanes::Int          # work items per workgroup
    per_lane::Int       # consecutive slots per work item, a multiple of 32
    spine_per_lane::Int # tile counts per work item of the spine
    steps::Int          # steps of the scan across the lanes
    bound::Val{M}       # the rows of the workgroup memory, at least `lanes`
    tile_map::_TileMap  # the tile of a slot
    event_words::W      # (words): one bit per slot with an event (stored by the producer)
    free_words::W       # (words): one bit per free slot, kept across rounds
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
    M = _scan_lanes(backend, _probe_groupsize(backend, cld(capacity, _ALLOC_BITS)))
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
    z(T, dims...) = KernelAbstractions.zeros(backend, T, dims...)
    K = _scan_per_lane(capacity, L)
    tiles = cld(capacity, L * K)
    words = cld(capacity, _ALLOC_BITS)
    return AllocationScan(
        backend, Int(capacity), Int(L), K, cld(tiles, L), _scan_steps(L), Val(Int(M)),
        _TileMap(L * K), z(UInt32, words), z(UInt32, words), z(Int32, 2, tiles),
        z(Int32, tiles), z(Int32, 4, tiles), z(Int32, 6), z(Int32, capacity),
        z(Int32, capacity), z(Int32, capacity), z(Int32, 1), _alloc_count!(backend),
        _alloc_rebuild!(backend), _alloc_spine!(backend), _alloc_compact!(backend)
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

"""The words per lane of `a`."""
_alloc_lane_words(a::AllocationScan) = a.per_lane ÷ _ALLOC_BITS

_alloc_tiles(a::AllocationScan) = length(a.free_counts)

"""
    _alloc_free_slots(a::AllocationScan)

What `_alloc_slot_freed!` and `_alloc_slot_filled!` update, as one kernel argument: the
free words, the free counts per tile and the tile of a slot.
"""
_alloc_free_slots(a::AllocationScan) =
    (; words = a.free_words, counts = a.free_counts, tile_map = a.tile_map)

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

Set the free words and the free count of every tile from the free flags `free` (`Bool`,
one per slot of the capacity): after `free` was edited on the host (a new state, a
reinitialization).
"""
function allocation_rebuild!(a::AllocationScan, free::AbstractVector)
    _check_flags(free)
    _check_inputs(a, free)
    L, tiles = a.lanes, _alloc_tiles(a)
    a.rebuild!(
        a.free_counts, a.free_words, a.groupsize, free, a.capacity, tiles,
        _alloc_lane_words(a), a.steps, L, a.bound; ndrange = tiles * L, workgroupsize = L
    )
    return nothing
end

"""
    allocation_count!(a::AllocationScan, events, daughters)

The producer's part of a round as a kernel of its own (`events` `Bool`, `daughters`
`Int32`, one per slot of the capacity): the event words, and each tile's events and
daughters wanted. A producer kernel (the trigger) runs the same helpers in the same tile
shape instead (`_alloc_lane_events!`, then `_alloc_tile_counts!`).
"""
function allocation_count!(
        a::AllocationScan, events::AbstractVector, daughters::AbstractVector
    )
    _check_flags(events)
    _check_daughters(daughters)
    _check_inputs(a, events, daughters)
    L, tiles = a.lanes, _alloc_tiles(a)
    a.count!(
        a.counts, a.event_words, a.groupsize, events, daughters, a.capacity, tiles,
        _alloc_lane_words(a), a.steps, L, a.bound; ndrange = tiles * L, workgroupsize = L
    )
    return nothing
end

"""
    allocation_allocate!(a::AllocationScan, daughters)

Enqueue the allocation over the capacity on `a`'s backend (no wait), once the round's
events are marked: `daughters[i]` (`Int32`) is the number of daughters the event of slot
`i` wants (read only at event slots, as 0 when negative), the vector the producer counted.
The daughters wanted must sum to at most `typemax(Int32)`. The tile counts must match the
words; counts out of range, or words that disagree with the counts of a visited tile, set
the status. The results are in `a.list`, `a.first`,
`a.free` and `a.totals` ([`AllocationScan`](@ref)). Other element types throw an
`ArgumentError`.
"""
function allocation_allocate!(a::AllocationScan, daughters::AbstractVector)
    _check_daughters(daughters)
    _check_inputs(a, daughters)
    _alloc_spine_launch!(a)
    _alloc_compact_launch!(a, daughters)
    return nothing
end

"""
    allocation_scan!(a::AllocationScan, events, daughters)

One round: [`allocation_count!`](@ref), then [`allocation_allocate!`](@ref).
"""
function allocation_scan!(
        a::AllocationScan, events::AbstractVector, daughters::AbstractVector
    )
    allocation_count!(a, events, daughters)
    allocation_allocate!(a, daughters)
    return nothing
end

"""The spine launch of `allocation_allocate!` (also timed alone by the benchmark)."""
function _alloc_spine_launch!(a::AllocationScan)
    L = a.lanes
    a.spine!(
        a.sums, a.totals, a.counts, a.free_counts, a.groupsize, _alloc_tiles(a),
        a.spine_per_lane, a.steps, L, _alloc_tile_slots(a), a.capacity, a.bound;
        ndrange = L, workgroupsize = L
    )
    return nothing
end

"""The compaction launch of `allocation_allocate!` (also timed alone by the benchmark)."""
function _alloc_compact_launch!(a::AllocationScan, daughters)
    L, tiles = a.lanes, _alloc_tiles(a)
    out = (; list = a.list, first = a.first, free = a.free, totals = a.totals)
    inp = (;
        event_words = a.event_words, free_words = a.free_words, daughters,
        counts = a.counts, free_counts = a.free_counts,
    )
    a.compact!(
        out, inp, a.sums, a.groupsize, a.capacity, tiles, _alloc_lane_words(a), a.steps,
        L, a.bound; ndrange = tiles * L, workgroupsize = L
    )
    return nothing
end

# ---------------------------------------------------------------------------------------
# Leaf primitives

@inline _add(a, b) = map(+, a, b)

# The items of lane `t` of tile `g`: `L` lanes of `K` consecutive items per tile, at most
# `n` (slots, words or tile counts)
@inline function _lane_slots(g, t, K, n, L)
    lo = (g - 1) * L * K + (t - 1) * K + 1
    return lo:min(lo + K - 1, n)
end

"""The words of a capacity of `n` slots."""
@inline _alloc_words(n) = cld(n, _ALLOC_BITS)

"""The word of slot `i` and the slot's bit in it."""
@inline function _alloc_word_bit(i)
    j = (i - 1) % UInt32
    return Int(j >> 5) + 1, UInt32(1) << (j & UInt32(31))
end

"""Word `w` of `words`, with the bits of slots past the capacity `n` cleared."""
@inline function _alloc_word(words, w, n)
    valid = n - (w - 1) * _ALLOC_BITS
    mask = ifelse(
        valid >= _ALLOC_BITS, typemax(UInt32), (UInt32(1) << (valid % UInt32)) - UInt32(1)
    )
    # bounds: w ≤ the words, the length of `words`
    return @inbounds(words[w]) & mask
end

"""The slot of the lowest set bit of `x` in the word whose first slot is `base + 1`."""
@inline _alloc_lowest(x, base) = base + trailing_zeros(x) + 1

"""The daughters the event of slot `i` wants (negative read as 0)."""
@inline _alloc_wanted(daughters, i) = max(@inbounds(daughters[i]) % Int32, Int32(0))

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
# Producer: the event words and tile counts of a round's events

"""
    _alloc_lane_pack!(words, flags, daughters, g, t, Kw, n, L) -> (set, daughters)

Pack the flags of lane `t`'s slots of tile `g` (`Kw` whole words per lane, `L` lanes, `n`
the capacity) into its words, with plain stores: the lane owns them. Returns the flags set
and the daughters they want (`daughters === nothing`: 0).
"""
@inline function _alloc_lane_pack!(words, flags, daughters, g, t, Kw, n, L)
    s = (Int32(0), Int32(0))
    for w in _lane_slots(g, t, Kw, _alloc_words(n), L)
        base = (w - 1) * _ALLOC_BITS
        # the slots of word w: 32, or fewer in the capacity's last word (at least one,
        # since w ≤ the words). A whole word takes the loop of constant length, which the
        # compiler unrolls and vectorizes.
        m = n - base
        x, c = m >= _ALLOC_BITS ?
            _alloc_pack_word(flags, daughters, base, Val(_ALLOC_BITS)) :
            _alloc_pack_word(flags, daughters, base, m)
        # bounds: w ≤ the words, the length of words
        @inbounds words[w] = x
        s = _add(s, c)
    end
    return s
end

"""The word of flags of slots `base + 1` to `base + m` and (flags set, their daughters)."""
@inline function _alloc_pack_word(flags, daughters, base, m)
    x = UInt32(0)
    d = Int32(0)
    for b in 0:(_alloc_length(m) - 1)
        i = base + b + 1
        # bounds: i ≤ n, the length of flags and daughters (m ≤ n - base)
        e = @inbounds(flags[i])
        x |= UInt32(e) << (b % UInt32)
        d += _alloc_weight(daughters, i) * Int32(e)
    end
    return x, (count_ones(x) % Int32, d)
end
@inline _alloc_length(m) = m
@inline _alloc_length(::Val{M}) where {M} = M

@inline _alloc_weight(::Nothing, i) = Int32(0)
@inline _alloc_weight(daughters, i) = _alloc_wanted(daughters, i)

"""
    _alloc_lane_events!(event_words, events, daughters, g, t, Kw, n, L) -> (e, d)

Lane `t` of tile `g` in the scan's tile shape (`L` lanes of `Kw` words, `n` the capacity)
stores the event words of its slots from `events` and returns its events `e` and
daughters wanted `d` (negative read as 0). The producer stores the pair in workgroup
memory, adds the lanes and calls `_alloc_tile_counts!`.
"""
@inline _alloc_lane_events!(event_words, events, daughters, g, t, Kw, n, L) =
    _alloc_lane_pack!(event_words, events, daughters, g, t, Kw, n, L)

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
    _alloc_slot_freed!(slots, i)

Slot `i` (≤ the capacity) became free (its cell was removed): its free bit is set and its
tile counts one more free slot (`slots` = `_alloc_free_slots(a)`). Called after the round's
allocation, so the slot is usable from the next round on.
"""
@inline function _alloc_slot_freed!(slots, i)
    w, bit = _alloc_word_bit(i)
    g = _alloc_tile(i, slots.tile_map)
    # bounds: i ≤ the capacity, so w ≤ the words and g ≤ the tiles
    @inbounds Atomix.@atomic :monotonic slots.words[w] |= bit
    @inbounds Atomix.@atomic :monotonic slots.counts[g] += Int32(1)
    return nothing
end

"""
    _alloc_slot_filled!(slots, i)

A daughter filled free slot `i`: its free bit is cleared and its tile counts one free slot
fewer.
"""
@inline function _alloc_slot_filled!(slots, i)
    w, bit = _alloc_word_bit(i)
    g = _alloc_tile(i, slots.tile_map)
    # bounds: as in `_alloc_slot_freed!`
    @inbounds Atomix.@atomic :monotonic slots.words[w] &= ~bit
    @inbounds Atomix.@atomic :monotonic slots.counts[g] -= Int32(1)
    return nothing
end

"""
The standalone producer, one workgroup of `L` lanes per tile: every tile's event words,
events and daughters wanted, from the same helpers a producer kernel calls.
"""
@kernel function _alloc_count!(
        counts, words, gsz, events, daughters, n, tiles, Kw, steps, L, ::Val{M}
    ) where {M}
    lds = @localmem Int32 (M, 2, 2)
    g = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(gsz, g, t, prod(@groupsize()))
    s = _alloc_lane_events!(words, events, daughters, g, t, Kw, n, L)
    _lds_set!(lds, t, 1, s)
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

"""The free words and free counts of every tile from the free flags, in the tile shape."""
@kernel function _alloc_rebuild!(
        free_counts, words, gsz, free, n, tiles, Kw, steps, L, ::Val{M}
    ) where {M}
    lds = @localmem Int32 (M, 2, 2)
    g = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(gsz, g, t, prod(@groupsize()))
    _lds_set!(lds, t, 1, _alloc_lane_pack!(words, free, nothing, g, t, Kw, n, L))
    @synchronize
    for k in 1:steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k, Val(2))
        @synchronize
    end
    gz = @index(Group, Linear)
    if @index(Local, Linear) == 1 && gz <= tiles
        # bounds: gz ≤ tiles, the length of free_counts
        @inbounds free_counts[gz] = _lane_total(lds, steps, L, Val(2))[1]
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
rebuild, spine and compact kernels, launched over `M` items (`a.bound`) with the workgroup
left open: the backend sizes it from the compiled kernel's own limit (on Metal each
pipeline has its own). The launches visit no tile (no slot, no word, no tile) and use the
input element types that the scan accepts, so they compile the kernels a round launches.
"""
function _kernel_groupsize(a::AllocationScan)
    b, gsz, V = a.backend, a.groupsize, a.bound
    M = _bound(V)
    e, d = KernelAbstractions.zeros(b, Bool, 1), KernelAbstractions.zeros(b, Int32, 1)
    # no slot and no tile: nothing is read or stored; one lane's scan
    probe(f::F) where {F} = (fill!(gsz, Int32(0)); f(); Int(only(_host_copy(gsz))))
    w0 = probe() do
        a.count!(a.counts, a.event_words, gsz, e, d, 0, 0, 1, 0, 1, V; ndrange = M)
    end
    w1 = probe() do
        a.spine!(
            a.sums, a.totals, a.counts, a.free_counts, gsz, 0, 1, 0, 1, 1, 0, V;
            ndrange = M
        )
    end
    out = (; list = a.list, first = a.first, free = a.free, totals = a.totals)
    inp = (;
        event_words = a.event_words, free_words = a.free_words, daughters = d,
        counts = a.counts, free_counts = a.free_counts,
    )
    w2 = probe() do
        a.compact!(out, inp, a.sums, gsz, 0, 0, 1, 0, 1, V; ndrange = M)
    end
    w3 = probe() do
        a.rebuild!(a.free_counts, a.free_words, gsz, e, 0, 0, 1, 0, 1, V; ndrange = M)
    end
    return min(w0, w1, w2, w3)
end

_bound(::Val{M}) where {M} = M

"""
    _scan_lanes(backend, tile) -> Int

The work items per workgroup of the allocation scan for a tile of `tile` words: one per
word on a device; one on KernelAbstractions' CPU backend, which runs a workgroup's items
one after another in one task (a single lane walks the tile with no barrier steps).
"""
_scan_lanes(backend, tile) = tile
_scan_lanes(::CPU, tile) = 1

"""
    _scan_per_lane(capacity, L) -> Int

The slots per lane `K`: the fewest whole words (a multiple of 32) such that a tile of `L`
lanes holds at least `⌈√capacity⌉` slots, so the capacity has at most `⌈√capacity⌉`
tiles and the spine is one pass.
"""
function _scan_per_lane(capacity, L)
    s = isqrt(capacity)
    s * s < capacity && (s += 1)
    return _ALLOC_BITS * max(1, cld(s, _ALLOC_BITS * L))
end

"""Steps of the Hillis-Steele scan across `L` lanes: ⌈log₂ L⌉."""
_scan_steps(L) = L <= 1 ? 0 : 8 * sizeof(Int) - leading_zeros(L - 1)

# ---------------------------------------------------------------------------------------
# Spine: the exclusive scan of the tile counts in one pass (`tiles ≤ L·Ks`)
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

@inline function _spine_reduce!(lds, counts, free_counts, t, Ks, tiles, L, T, n)
    s = ntuple(_ -> Int32(0), Val(4))
    for m in _lane_slots(1, t, Ks, tiles, L)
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
@inline function _spine_store!(
        sums, counts, free_counts, lds, t, Ks, tiles, steps, L, T, n
    )
    total = _lane_total(lds, steps, L, Val(4))
    ok = total[4] == 0
    F = total[3]
    need = min(F, total[2])
    run = _lane_prefix(lds, t, steps, Val(4))
    for m in _lane_slots(1, t, Ks, tiles, L)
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
Pass 1 of the allocation, one workgroup of `L` lanes with `Ks` tile counts each: the
exclusive prefix of every tile's counts, the visit flags, the totals and the status.
"""
@kernel function _alloc_spine!(
        sums, totals, counts, free_counts, gsz, tiles, Ks, steps, L, T, n, ::Val{M}
    ) where {M}
    lds = @localmem Int32 (M, 4, 2)
    t = @index(Local, Linear)
    _groupsize_set!(gsz, 1, t, prod(@groupsize()))
    _spine_reduce!(lds, counts, free_counts, t, Ks, tiles, L, T, n)
    @synchronize
    for k in 1:steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k, Val(4))
        @synchronize
    end
    tz = @index(Local, Linear)
    _spine_store!(sums, counts, free_counts, lds, tz, Ks, tiles, steps, L, T, n)
    tz == 1 && _totals_set!(totals, _lane_total(lds, steps, L, Val(4)))
end

# ---------------------------------------------------------------------------------------
# Compact: the event list, first daughter ranks and the free list

"""The words per lane that compaction reads in tile `g`: `Kw` if visited, else none."""
@inline function _visit_words(sums, g, tiles, Kw)
    # bounds: g ≤ tiles, the columns of sums, when read
    return g <= tiles && @inbounds(sums[4, g]) != 0 ? Kw : 0
end

"""The lane-scan steps of a workgroup: `steps` if its tile is visited, else none. Lane 1
stores the visit flag in `visit[1]` before a barrier, so every lane reads the same
count (a workgroup-uniform trip count)."""
@inline _visit_steps(visit, steps) = ifelse(@inbounds(visit[1]) != 0, steps, 0)

"""
The counts of lane `t`'s words of tile `g` (none when `Kw = 0`) into buffer 1: events and
free slots by population count, and the daughters its events want. The daughters are read
only with more than one lane, while the tile's prefix of daughters wanted is at most `F`
(else no event of the tile proceeds, and every lane's prefix stays above `F`).
"""
@inline function _lane_reduce!(lds, inp, sums, totals, g, t, Kw, n, L)
    s = ntuple(_ -> Int32(0), Val(3))
    for w in _lane_slots(g, t, Kw, _alloc_words(n), L)
        ew = _alloc_word(inp.event_words, w, n)
        fw = _alloc_word(inp.free_words, w, n)
        # bounds: w is one of tile g's words, so g ≤ the tiles; totals has 6 entries
        # one lane's prefix within its tile is zero, so it needs no daughters
        lists = (L > 1) & (@inbounds(sums[2, g]) <= @inbounds(totals[_ALLOC_FREE]))
        d = Int32(0)
        base = (w - 1) * _ALLOC_BITS
        x = ew
        while lists & (x != UInt32(0))
            d += _alloc_wanted(inp.daughters, _alloc_lowest(x, base))
            x &= x - UInt32(1)
        end
        s = _add(s, (count_ones(ew) % Int32, d, count_ones(fw) % Int32))
    end
    _lds_set!(lds, t, 1, s)
    return nothing
end

"""
The outputs of lane `t`'s words of tile `g`, from the running prefix `run` (events,
daughters, free slots before the lane). The lane walks the set bits of each word: an event
that fits is listed at the next position with the daughters before it, until the first
event that does not fit; a free slot is listed until `min(F, D)` are. The first event that
does not fit while the daughters before it still do is the first that waits (there is
exactly one such event): the lane writes what proceeds before it into the totals.
"""
@inline function _lane_compact!(out, inp, run, g, t, Kw, n, L)
    # bounds: totals has 6 entries
    F = @inbounds out.totals[_ALLOC_FREE]
    need = min(F, @inbounds out.totals[_ALLOC_DAUGHTERS])
    e, D, f = run
    for w in _lane_slots(g, t, Kw, _alloc_words(n), L)
        base = (w - 1) * _ALLOC_BITS
        x = _alloc_word(inp.event_words, w, n)
        while (D <= F) & (x != UInt32(0))
            i = _alloc_lowest(x, base)
            d = _alloc_wanted(inp.daughters, i)
            if D + d <= F
                e += Int32(1)
                # bounds: the tile counts are in range (else no tile is visited), so the
                # prefix plus the tile's own slots is ≤ the capacity: e ≤ the capacity
                @inbounds out.list[e] = i % Int32
                @inbounds out.first[e] = D
            else
                @inbounds out.totals[_ALLOC_LISTED] = e
                @inbounds out.totals[_ALLOC_TAKEN] = D
            end
            D += d
            x &= x - UInt32(1)
        end
        y = _alloc_word(inp.free_words, w, n)
        while (f < need) & (y != UInt32(0))
            f += Int32(1)
            # bounds: f ≤ need ≤ F, the sum of in-range free counts, ≤ the capacity
            @inbounds out.free[f] = _alloc_lowest(y, base) % Int32
            y &= y - UInt32(1)
        end
    end
    return nothing
end

"""
Pass 2 of the allocation: workgroup `g` of `L` lanes reads tile `g`'s words from its
prefix `sums[:, g]` and writes the event list, the first daughter ranks and its part of the
free list (`out`: `list`, `first`, `free`, `totals`), if the spine marked the tile and its
words match its counts (else it sets the status and writes nothing); any other workgroup
reads no word and runs no lane-scan step. `inp` holds the `event_words`, the `free_words`,
the producer's `daughters` and the tile counts (`counts`, `free_counts`).
"""
@kernel function _alloc_compact!(
        out, inp, sums, gsz, n, tiles, Kw, steps, L, ::Val{M}
    ) where {M}
    lds = @localmem Int32 (M, 3, 2)
    visit = @localmem Int32 (1,)
    g = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(gsz, g, t, prod(@groupsize()))
    Kg = _visit_words(sums, g, tiles, Kw)
    # bounds: visit has one entry
    t == 1 && (@inbounds visit[1] = Kg % Int32)
    _lane_reduce!(lds, inp, sums, out.totals, g, t, Kg, n, L)
    @synchronize
    for k in 1:_visit_steps(visit, steps)
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k, Val(3))
        @synchronize
    end
    gz = @index(Group, Linear)
    tz = @index(Local, Linear)
    Kz = _visit_words(sums, gz, tiles, Kw)
    if Kz > 0
        if _tile_matches(inp, _lane_total(lds, steps, L, Val(3)), gz)
            _lane_compact!(
                out, inp, _add(_sum_get(sums, gz), _lane_prefix(lds, tz, steps, Val(3))),
                gz, tz, Kz, n, L
            )
        elseif tz == 1
            # bounds: totals has 6 entries
            @inbounds out.totals[_ALLOC_STATUS] = Int32(1)
        end
    end
end

"""
Whether visited tile `g`'s words match its counts: `c` holds the population counts of its
event and free words (`c[1]`, `c[3]`), compared with the events the producer stored and
the free slots the helpers kept. A tile that does not match writes nothing, since its
entries would fall outside its range of the lists.
"""
@inline function _tile_matches(inp, c, g)
    # bounds: g ≤ the tiles, the columns of counts and the length of free_counts
    return (c[1] == @inbounds(inp.counts[1, g])) & (c[3] == @inbounds(inp.free_counts[g]))
end

# bounds: m ≤ the tiles, the columns of sums
@inline _sum_get(sums, m) =
    (@inbounds(sums[1, m]), @inbounds(sums[2, m]), @inbounds(sums[3, m]))
