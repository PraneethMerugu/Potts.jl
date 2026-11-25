# The allocation scan: a multi-workgroup reduce-then-scan over cell slots that allocates
# daughter ids deterministically (prior work: Merrill and Garland's reduce-then-scan).
#
# Two bitmasks of 32-bit words cover the slots: slot `i` is bit `(i - 1) % 32` of word
# `(i - 1) ÷ 32 + 1`.
#
#   event words   one bit per slot with an event, written each round by the producer of
#                 the events (`allocation_count!`), which also stores the daughters each
#                 event wants into the scan's own `daughters` vector
#   free words    one bit per free slot, kept across rounds: `_alloc_slot_freed!` and
#                 `_alloc_slot_filled!` set and clear a bit when a slot is freed or a
#                 daughter fills it; `allocation_rebuild!` packs them from free flags
#
# The slots fall into tiles of `L·K` consecutive slots: a tile is one workgroup of `L`
# lanes, each owning `K` consecutive slots, a whole number of words. Every tile keeps its
# counts on the device:
#
#   events, daughters wanted,   stored each round by the producer, which runs in the tile
#   events that want daughters  shape: each lane evaluates the producer's function at its
#                               slots, packs and stores its event words and sums its
#                               slots; the workgroup adds the lanes, and lane 1 stores the
#                               tile's sums
#   free slots                  kept across rounds with the free words, by the same helpers
#
# A lane owns its event words, so the producer stores them without atomics. Free bits
# change at scattered slots, so the helpers set and clear them with 32-bit atomic `or` and
# `and`, and add to the free counts with atomic adds; their order does not matter, and no
# atomic decides an id. Two launches allocate:
#
#   spine    (one workgroup) the exclusive scan of the tile counts, the totals, and which
#            tiles compaction must visit: a tile with an event that wants no daughter, with
#            an event that wants daughters while the daughters wanted before it are at most
#            `F`, or holding one of the first `min(F, D)` free slots (`F` free slots, `D`
#            daughters wanted). A tile count out of range (events, free slots outside
#            `0:slots`; events that want daughters outside `0:events` or above the
#            daughters; daughters without such an event) sets the status word, and then no
#            tile is visited.
#   compact  (one workgroup per tile) a visited tile reads its words: the population count
#            gives each lane's prefix within the tile, and each lane then walks the set bits
#            of its words (trailing-zero count), reads the daughters of the event bits only,
#            and writes each listed entry once. Any other tile reads no word. A visited tile
#            whose population counts differ from its event count or free count, or whose
#            event and free words share a bit (an event on a free slot), sets the status
#            word and writes nothing; so does a walk whose daughters differ from the counts.
#
# The status therefore catches counts out of range anywhere, and in a visited tile: words
# that disagree with their counts, as after a slot freed twice or filled while not free
# (the atomic `or` and `and` are idempotent, the count is not), and daughters that differ
# from those counted. Two errors in one tile that cancel go unseen, and so does a mismatch
# in a tile that is not visited. Freeing a slot that a live cell still owns cannot be
# detected here: its bit and count agree. The status cannot put a daughter on an occupied
# slot or write out of range: every listed entry comes from a visited tile whose words
# match its counts, and those tiles hold the first `min(F, D)` counted free slots. With the
# status set, the round's results are invalid and must not be applied.
#
# Which events proceed. An event that wants no daughter (a removal, a transition) always
# proceeds. An event `i` that wants `d_i > 0` daughters proceeds when they fit,
# `d_i ≤ F - D_i` (`D_i` the daughters wanted before `i`); `D_i` never decreases, so these
# are the longest prefix of the events that want daughters that fits, and the rest wait.
# The list holds the events without daughters first, then the events with daughters that
# proceed, each run in ascending slot order: a list position needs the events before it,
# and only the run without daughters has a prefix that the spine knows before compaction.
# Daughter `j` (1-based) of a listed event with `first[m]` takes free slot
# `free[first[m] + j]`, so the k-th daughter in slot order gets the k-th free slot in
# ascending order.
#
# A quiet round reads every tile count once and no word. In a visited tile the cost is its
# words plus its events and free slots: the event walk covers the tile's events when it
# holds one without daughters or one that may fit, and the free walk stops at the
# `min(F, D)`-th free slot. No block waits for another inside a launch (the launch
# boundaries synchronize), so the scan needs no forward-progress guarantee, and integer
# sums make every output independent of scheduling. Sums of daughters saturate at
# `typemax(Int32)` instead of wrapping (`_sat`); the other sums are at most the capacity.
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
# workgroup are added by a scan in workgroup memory (Hillis-Steele, ping-pong buffers). The
# spine and compaction scan four `Int32` counters in two buffers: 32 KB at 1024 lanes,
# exactly Metal's limit, so neither kernel holds any other workgroup memory.
#
# Launches: every kernel has a static workgroup of `L` items and takes the scan's buffers
# and sizes as one NamedTuple converted to its device form once, at construction
# (`params`); KernelAbstractions then converts nothing else per launch.
#
# Index bounds of the `@inbounds` below: a slot `i` is ≤ the capacity `n`, the length of
# `daughters` and of the producer's and rebuild's inputs; a word `w` is ≤ the words,
# `⌈n / 32⌉`, the length of both word vectors; a tile `g` is ≤ the tiles, the columns of
# `counts` and `sums` and the length of `free_counts`; `list`, `first` and `free` hold `n`
# entries; a lane `t` is ≤ the workgroup size ≤ `M`, the first dimension of the workgroup
# memory, and `L` ≤ `M`; a counter `j` is ≤ the second dimension, and a buffer `b` ≤ 2;
# `totals` has 7 entries, `gsz` 1.

# totals: what was wanted, what proceeds, and whether the counts were valid
const _ALLOC_EVENTS = 1        # events wanted
const _ALLOC_DAUGHTERS = 2     # daughters wanted (saturating at typemax(Int32))
const _ALLOC_FREE = 3          # free slots
const _ALLOC_LISTED = 4        # events that proceed (the length of the event list)
const _ALLOC_TAKEN = 5         # daughters allocated (free slots taken)
# 0; 1 when a tile's counts are out of range or disagree with its words (an invalid round)
const _ALLOC_STATUS = 6
const _ALLOC_NO_DAUGHTERS = 7  # events without daughters (the list's first run)
const _ALLOC_TOTALS = 7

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
KernelAbstractions `backend` (`1 ≤ capacity < typemax(Int32)`: slot ids and counters are
`Int32`). A round is: the producer marks its events ([`allocation_count!`](@ref)), then
[`allocation_allocate!`](@ref); [`allocation_scan!`](@ref) does both. A slot that holds no
cell is a free slot, and an event belongs to a slot that holds a cell. The free slots
persist across rounds as a bitmask with a count per tile: [`allocation_rebuild!`](@ref)
sets both from free flags (after host edits), and the stages that free or fill a slot keep
them current (`_alloc_slot_freed!`, `_alloc_slot_filled!`). The results stay on the device
(`z` = `totals[7]`, `m` = `totals[4]`):

- `list[1:z]`: the slots whose events want no daughter, in ascending order (they always
  proceed); `list[z+1:m]`: the slots whose events want daughters and proceed, in ascending
  order;
- `first[1:m]`: 0 for an event without daughters, else the daughters wanted before the
  event (its first daughter takes free slot `free[first[k] + 1]`);
- `free[1:t]`: the first free slots in ascending order, `t` = `totals[5]` of them (the
  daughters allocated); up to `min(f, d)` are written (`f` = `totals[3]`, `d` =
  `totals[2]`);
- `totals`: events wanted, daughters wanted, free slots, events that proceed, daughters
  allocated, status, events without daughters (`Int32`). The status is 1 when a tile count
  is out of range (then nothing proceeds and the lists are not written), or when a visited
  tile's words or daughters disagree with its counts, as after a slot freed twice or
  filled while not free, or an event on a free slot (that tile writes nothing). With
  status 1 the round is invalid and must not be applied.

The workgroup is probed once here from the compiled kernels (`_kernel_groupsize`), and
every buffer is sized by `capacity`; a round allocates nothing but what the backend's
launches allocate.
"""
struct AllocationScan{
        B, V <: AbstractVector{Int32}, W <: AbstractVector{UInt32},
        S <: AbstractMatrix{Int32}, P, K1, K2, K3, K4, M,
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
    daughters::V        # (capacity): daughters wanted, stored by the producer at events
    counts::S           # (3, tiles): events, daughters wanted, events that want daughters
    free_counts::V      # (tiles): free slots, kept across rounds
    sums::S             # (5, tiles): exclusive prefixes of the four counts; visit flag
    totals::V
    list::V
    first::V
    free::V
    groupsize::V        # the work items per workgroup of the last probe launch
    params::P           # all of the above and the sizes, in the kernels' device form
    count!::K1
    rebuild!::K2
    spine!::K3
    compact!::K4
end

function AllocationScan(backend, capacity::Integer)
    _check_capacity(capacity)
    M = _scan_lanes(backend, _probe_groupsize(backend, cld(capacity, _ALLOC_BITS)))
    return AllocationScan(backend, capacity, min(M, _kernel_groupsize(backend, Val(M))), M)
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
    p = _alloc_params(backend, capacity, L)
    count!, rebuild! = _alloc_count!(backend, Int(L)), _alloc_rebuild!(backend, Int(L))
    spine!, compact! = _alloc_spine!(backend, Int(L)), _alloc_compact!(backend, Int(L))
    return AllocationScan(
        backend, Int(capacity), Int(L), p.Kw * _ALLOC_BITS, p.Ks, p.steps, Val(Int(M)),
        p.tile_map, p.event_words, p.free_words, p.daughters, p.counts, p.free_counts,
        p.sums, p.totals, p.list, p.first, p.free, p.gsz,
        KernelAbstractions.argconvert(spine!, p), count!, rebuild!, spine!, compact!
    )
end

"""The buffers and sizes of a scan over `capacity` slots with `L` lanes, each built once."""
function _alloc_params(backend, capacity, L)
    z(T, dims...) = KernelAbstractions.zeros(backend, T, dims...)
    K = _scan_per_lane(capacity, L)
    tiles = cld(capacity, L * K)
    words = cld(capacity, _ALLOC_BITS)
    return (;
        n = Int(capacity), tiles, Kw = K ÷ _ALLOC_BITS, Ks = cld(tiles, L),
        steps = _scan_steps(L), L = Int(L), T = Int(L * K), tile_map = _TileMap(L * K),
        event_words = z(UInt32, words), free_words = z(UInt32, words),
        daughters = z(Int32, capacity), counts = z(Int32, 3, tiles),
        free_counts = z(Int32, tiles), sums = z(Int32, 5, tiles),
        totals = z(Int32, _ALLOC_TOTALS), list = z(Int32, capacity),
        first = z(Int32, capacity), free = z(Int32, capacity), gsz = z(Int32, 1),
    )
end

# A tile count out of range makes its spine lane report `typemax(Int32)` events, so the
# total exceeds the capacity: the capacity stays below `typemax(Int32)`.
function _check_capacity(capacity)
    1 <= capacity < typemax(Int32) || throw(
        ArgumentError(
            "capacity must be in 1:$(typemax(Int32) - 1) (Int32 ids), got $capacity"
        )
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
    a.rebuild!(a.params, free, a.bound; ndrange = _alloc_tiles(a) * a.lanes)
    return nothing
end

"""
    allocation_count!(a::AllocationScan, f, args)
    allocation_count!(a::AllocationScan, events, daughters)

The producer's part of a round: one launch in the scan's tile shape that evaluates
`f(args, i)` once at every slot `i` of the capacity, by the lane that owns the slot. `f`
returns `(event, daughters)`: an integer event code (any nonzero value, negative too, is
an event) and the daughters the event wants (`Int32`; negative read as 0). The launch
stores the event words, the daughters at event slots and each tile's counts. `f` runs in a
kernel, so it must be device code; it may also store per-slot results (the trigger's
event codes). `args` is converted for the device at every launch, and `f`'s kernel must
accept the scan's workgroup size.

The second form reads `events` (`Bool`) and `daughters` (`Int32`), one per slot of the
capacity.
"""
function allocation_count!(a::AllocationScan, f::F, args) where {F}
    a.count!(a.params, f, args, a.bound; ndrange = _alloc_tiles(a) * a.lanes)
    return nothing
end

function allocation_count!(
        a::AllocationScan, events::AbstractVector, daughters::AbstractVector
    )
    _check_flags(events)
    _check_daughters(daughters)
    _check_inputs(a, events, daughters)
    return allocation_count!(a, _flag_slot, (; events, daughters))
end

# bounds: i ≤ the capacity, the length of both vectors (checked by `allocation_count!`)
@inline _flag_slot(args, i) = (@inbounds(args.events[i]), @inbounds(args.daughters[i]))

"""
    allocation_allocate!(a::AllocationScan)

Enqueue the allocation over the capacity on `a`'s backend (no wait), once the round's
events are counted. The results are in `a.list`, `a.first`, `a.free` and `a.totals`
([`AllocationScan`](@ref)). Counts out of range, or words and daughters that disagree with
the counts of a visited tile, set the status.
"""
function allocation_allocate!(a::AllocationScan)
    _alloc_spine_launch!(a)
    _alloc_compact_launch!(a)
    return nothing
end

"""
    allocation_scan!(a::AllocationScan, f, args)
    allocation_scan!(a::AllocationScan, events, daughters)

One round: [`allocation_count!`](@ref), then [`allocation_allocate!`](@ref).
"""
function allocation_scan!(a::AllocationScan, f::F, args) where {F}
    allocation_count!(a, f, args)
    allocation_allocate!(a)
    return nothing
end

function allocation_scan!(
        a::AllocationScan, events::AbstractVector, daughters::AbstractVector
    )
    allocation_count!(a, events, daughters)
    allocation_allocate!(a)
    return nothing
end

"""The spine launch of `allocation_allocate!` (also timed alone by the benchmark)."""
function _alloc_spine_launch!(a::AllocationScan)
    a.spine!(a.params, a.bound; ndrange = a.lanes)
    return nothing
end

"""The compaction launch of `allocation_allocate!` (also timed alone by the benchmark)."""
function _alloc_compact_launch!(a::AllocationScan)
    a.compact!(a.params, a.bound; ndrange = _alloc_tiles(a) * a.lanes)
    return nothing
end

# ---------------------------------------------------------------------------------------
# Leaf primitives

"""`a + b` for `Int32` counters, clamped to the `Int32` range instead of wrapping."""
@inline _sat(a, b) =
    clamp(Int64(a) + Int64(b), Int64(typemin(Int32)), Int64(typemax(Int32))) % Int32
@inline _add(a, b) = map(_sat, a, b)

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

"""Bit `b` set when `x` is nonzero (any integer or `Bool`; no conversion that throws)."""
@inline _alloc_bit(x, b) = ((x != zero(x)) % UInt32) << (b % UInt32)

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

"""Lane `t`'s inclusive prefix within its workgroup, after the lane scan."""
@inline _lane_inclusive(lds, t, steps, ::Val{N}) where {N} =
    _lds_get(lds, t, _scan_buffer(steps), Val(N))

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
    _alloc_lane_events!(p, f, args, g, t) -> (events, daughters, events with daughters)

Lane `t` of tile `g` evaluates `f(args, i)` at its slots, stores its event words with
plain stores (the lane owns them) and the daughters at its event slots, and returns its
sums.
"""
@inline function _alloc_lane_events!(p, f::F, args, g, t) where {F}
    s = (Int32(0), Int32(0), Int32(0))
    for w in _lane_slots(g, t, p.Kw, _alloc_words(p.n), p.L)
        base = (w - 1) * _ALLOC_BITS
        # the slots of word w: 32, or fewer in the capacity's last word (at least one,
        # since w ≤ the words). A whole word takes the loop of constant length, which the
        # compiler unrolls.
        m = p.n - base
        x, c = m >= _ALLOC_BITS ?
            _alloc_pack_events(p.daughters, f, args, base, Val(_ALLOC_BITS)) :
            _alloc_pack_events(p.daughters, f, args, base, m)
        # bounds: w ≤ the words, the length of event_words
        @inbounds p.event_words[w] = x
        s = _add(s, c)
    end
    return s
end

"""The event of slot `i` and the daughters it wants: `(event, daughters)`, the daughters
0 without an event and negative ones read as 0."""
@inline function _alloc_slot_event(f::F, args, i) where {F}
    ev, dv = f(args, i)
    e = ev != zero(ev)
    return e, ifelse(e, max(dv % Int32, Int32(0)), Int32(0))
end

"""
    _alloc_pack_events(daughters, f, args, base, m) -> (word, (events, daughters,
                                                       events with daughters))

The event word of slots `base + 1` to `base + m` and its sums, with the daughters stored
at the event slots. A whole word (`m = Val(32)`) evaluates every slot, unrolled, before it
stores any daughters: a store between the producer's reads, which may alias `daughters`,
keeps a GPU compiler from merging and hoisting them (on ROCm 3-10 times slower). The
daughters wanted add up in 64 bits within a word and saturate once per word.
"""
@inline function _alloc_pack_events(daughters, f::F, args, base, ::Val{N}) where {F, N}
    r = ntuple(b -> _alloc_slot_event(f, args, base + b), Val(N))
    x = UInt32(0)
    d = Int64(0)
    k = Int32(0)
    @unroll for b in 1:N
        e, v = r[b]
        x |= _alloc_bit(e, b - 1)
        d += Int64(v)
        k += min(v, Int32(1))
    end
    @unroll for b in 1:N
        e, v = r[b]
        # bounds: base + b ≤ n, the length of daughters (a whole word: N ≤ n - base)
        e && (@inbounds daughters[base + b] = v)
    end
    return x, (count_ones(x) % Int32, _sat(Int32(0), d), k)
end
@inline function _alloc_pack_events(daughters, f::F, args, base, m) where {F}
    x = UInt32(0)
    d = Int64(0)
    k = Int32(0)
    for b in 1:m
        e, v = _alloc_slot_event(f, args, base + b)
        x |= _alloc_bit(e, b - 1)
        d += Int64(v)
        k += min(v, Int32(1))
        # bounds: base + b ≤ n, the length of daughters (m ≤ n - base)
        e && (@inbounds daughters[base + b] = v)
    end
    return x, (count_ones(x) % Int32, _sat(Int32(0), d), k)
end
@inline _alloc_length(m) = m
@inline _alloc_length(::Val{M}) where {M} = M

"""The free word of flags `base + 1` to `base + m` and its population count."""
@inline function _alloc_pack_flags(flags, base, m)
    x = UInt32(0)
    for b in 0:(_alloc_length(m) - 1)
        # bounds: base + b + 1 ≤ n, the length of flags (m ≤ n - base)
        x |= _alloc_bit(@inbounds(flags[base + b + 1]), b)
    end
    return x, (count_ones(x) % Int32,)
end

"""Lane `t` of tile `g` packs its free words from `flags` and returns its free slots."""
@inline function _alloc_lane_free!(p, flags, g, t)
    s = (Int32(0),)
    for w in _lane_slots(g, t, p.Kw, _alloc_words(p.n), p.L)
        base = (w - 1) * _ALLOC_BITS
        m = p.n - base
        x, c = m >= _ALLOC_BITS ? _alloc_pack_flags(flags, base, Val(_ALLOC_BITS)) :
            _alloc_pack_flags(flags, base, m)
        # bounds: w ≤ the words, the length of free_words
        @inbounds p.free_words[w] = x
        s = _add(s, c)
    end
    return s
end

"""After the producer's lane scan, lane 1 stores tile `g`'s three counts (plain stores).
Lane 1, not lane `L`, stores (see the spine)."""
@inline function _alloc_tile_counts!(p, lds, g, t)
    if t == 1 && g <= p.tiles
        v = _lane_total(lds, p.steps, p.L, Val(3))
        # bounds: g ≤ tiles, the columns of counts
        @inbounds p.counts[1, g] = v[1]
        @inbounds p.counts[2, g] = v[2]
        @inbounds p.counts[3, g] = v[3]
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
The producer, one workgroup of `L` lanes per tile: every tile's event words, daughters at
event slots, and counts, from `f(args, i)` at every slot.
"""
@kernel function _alloc_count!(p, f::F, args, ::Val{M}) where {F, M}
    lds = @localmem Int32 (M, 3, 2)
    g = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(p.gsz, g, t, prod(@groupsize()))
    _lds_set!(lds, t, 1, _alloc_lane_events!(p, f, args, g, t))
    @synchronize
    for k in 1:p.steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k, Val(3))
        @synchronize
    end
    _alloc_tile_counts!(p, lds, @index(Group, Linear), @index(Local, Linear))
end

"""The free words and free counts of every tile from the free flags, in the tile shape."""
@kernel function _alloc_rebuild!(p, free, ::Val{M}) where {M}
    lds = @localmem Int32 (M, 1, 2)
    g = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(p.gsz, g, t, prod(@groupsize()))
    _lds_set!(lds, t, 1, _alloc_lane_free!(p, free, g, t))
    @synchronize
    for k in 1:p.steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k, Val(1))
        @synchronize
    end
    gz = @index(Group, Linear)
    if @index(Local, Linear) == 1 && gz <= p.tiles
        # bounds: gz ≤ tiles, the length of free_counts
        @inbounds p.free_counts[gz] = _lane_total(lds, p.steps, p.L, Val(1))[1]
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
    _kernel_groupsize(backend, Val(M)) -> Int

The fewest work items per workgroup that the backend picks for the producer (with flag
inputs), rebuild, spine and compact kernels, launched over `M` items with the workgroup
left open: the backend sizes it from the compiled kernel's own limit (on Metal each
pipeline has its own). The probe's buffers have the scan's types and its sizes are zero,
so the launches read and store nothing but the workgroup size.
"""
function _kernel_groupsize(b, V::Val{M}) where {M}
    p = merge(
        _alloc_params(b, 1, 1),
        (; n = 0, tiles = 0, Kw = 1, Ks = 1, steps = 0, L = 1, T = 1)
    )
    e, d = KernelAbstractions.zeros(b, Bool, 1), KernelAbstractions.zeros(b, Int32, 1)
    probe(f::F) where {F} = (fill!(p.gsz, Int32(0)); f(); Int(only(_host_copy(p.gsz))))
    w0 = probe() do
        _alloc_count!(b)(p, _flag_slot, (; events = e, daughters = d), V; ndrange = M)
    end
    w1 = probe(() -> _alloc_spine!(b)(p, V; ndrange = M))
    w2 = probe(() -> _alloc_compact!(b)(p, V; ndrange = M))
    w3 = probe(() -> _alloc_rebuild!(b)(p, e, V; ndrange = M))
    return min(w0, w1, w2, w3)
end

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
# Lane 1, not lane `L`, writes the totals a workgroup ends with (`lds[L, :, b]`): a device
# compiler that mis-states the range of the lane index may fold away a comparison that
# only the last lane can satisfy, and then no lane writes.

"""
The counts of tile `m`, `(events, daughters wanted, free slots, events with daughters)`,
and whether they are in range: events and free slots in `0:slots` (the tile's slots),
events with daughters in `0:events` and at most the daughters, which are 0 when no event
wants any.
"""
@inline function _tile_get(p, m)
    # bounds: m ≤ the tiles, the columns of counts and the length of free_counts
    e, d = @inbounds(p.counts[1, m]), @inbounds(p.counts[2, m])
    w = @inbounds(p.counts[3, m])
    f = @inbounds(p.free_counts[m])
    slots = (min(m * p.T, p.n) - (m - 1) * p.T) % Int32
    ok = (Int32(0) <= e <= slots) & (Int32(0) <= f <= slots) & (Int32(0) <= w <= e) &
        (w <= d) & ((w > Int32(0)) | (d == Int32(0)))
    return (e, d, f, w), ok
end

"""Lane `t`'s sums of its tile counts into buffer 1; a lane holding a count out of range
reports `typemax(Int32)` events, so the total events exceed the capacity."""
@inline function _spine_reduce!(lds, p, t)
    s = ntuple(_ -> Int32(0), Val(4))
    ok = true
    for m in _lane_slots(1, t, p.Ks, p.tiles, p.L)
        c, okm = _tile_get(p, m)
        s = _add(s, c)
        ok &= okm
    end
    _lds_set!(lds, t, 1, (ifelse(ok, s[1], typemax(Int32)), s[2], s[3], s[4]))
    return nothing
end

"""
The exclusive prefix of each of lane `t`'s tiles into `sums[1:4, m]`, and whether
compaction visits the tile (`sums[5, m]`): no tile count is out of range, and the tile
holds an event without daughters, an event with daughters while the daughters wanted
before the tile are at most `F` (the first that waits may be there), or one of the first
`min(F, D)` free slots.
"""
@inline function _spine_store!(p, lds, t)
    total = _lane_total(lds, p.steps, p.L, Val(4))
    ok = total[1] <= p.n
    F = total[3]
    need = min(F, total[2])
    run = _lane_prefix(lds, t, p.steps, Val(4))
    for m in _lane_slots(1, t, p.Ks, p.tiles, p.L)
        c, _ = _tile_get(p, m)
        visit = ok & (
            (c[1] > c[4]) | (c[4] > Int32(0)) & (run[2] <= F) |
                (c[3] > Int32(0)) & (run[3] < need)
        )
        # bounds: m ≤ the tiles, the columns of sums
        for j in 1:4
            @inbounds p.sums[j, m] = run[j]
        end
        @inbounds p.sums[5, m] = Int32(visit)
        run = _add(run, c)
    end
    return nothing
end

# the totals; what proceeds is everything until `compact` finds an event that does not
# fit, and nothing when a tile count is out of range
@inline function _totals_set!(p, v)
    ok = v[1] <= p.n
    # bounds: totals has 7 entries
    @inbounds p.totals[_ALLOC_EVENTS] = v[1]
    @inbounds p.totals[_ALLOC_DAUGHTERS] = v[2]
    @inbounds p.totals[_ALLOC_FREE] = v[3]
    @inbounds p.totals[_ALLOC_LISTED] = ifelse(ok, v[1], Int32(0))
    @inbounds p.totals[_ALLOC_TAKEN] = ifelse(ok, v[2], Int32(0))
    @inbounds p.totals[_ALLOC_STATUS] = Int32(!ok)
    @inbounds p.totals[_ALLOC_NO_DAUGHTERS] = ifelse(ok, v[1] - v[4], Int32(0))
    return nothing
end

"""
Pass 1 of the allocation, one workgroup of `L` lanes with `Ks` tile counts each: the
exclusive prefix of every tile's counts, the visit flags, the totals and the status.
"""
@kernel function _alloc_spine!(p, ::Val{M}) where {M}
    lds = @localmem Int32 (M, 4, 2)
    t = @index(Local, Linear)
    _groupsize_set!(p.gsz, 1, t, prod(@groupsize()))
    _spine_reduce!(lds, p, t)
    @synchronize
    for k in 1:p.steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k, Val(4))
        @synchronize
    end
    tz = @index(Local, Linear)
    _spine_store!(p, lds, tz)
    tz == 1 && _totals_set!(p, _lane_total(lds, p.steps, p.L, Val(4)))
end

# ---------------------------------------------------------------------------------------
# Compact: the event list, first daughter ranks and the free list

"""The words per lane that compaction reads in tile `g`: `Kw` if visited, else none."""
@inline function _visit_words(p, g)
    # bounds: g ≤ tiles, the columns of sums, when read
    return g <= p.tiles && @inbounds(p.sums[5, g]) != 0 ? p.Kw : 0
end

"""Whether visited tile `g`'s events are walked: it holds an event without daughters, or
the daughters wanted before it are at most `F`."""
@inline function _tile_walks(p, g)
    # bounds: g ≤ the tiles (a visited tile); totals has 7 entries
    return (@inbounds(p.counts[1, g]) > @inbounds(p.counts[3, g])) |
        (@inbounds(p.sums[2, g]) <= @inbounds(p.totals[_ALLOC_FREE]))
end

"""
The counts of lane `t`'s words of tile `g` (none when `Kw = 0`) into buffer 1: events and
free slots by population count, and the daughters and events with daughters of a walked
tile. With one lane its prefix within the tile is zero, so it reads no daughters here and
reports the tile's counts; its walk checks them (`_lane_compact!`). A word whose event and
free bits overlap (an event on a free slot) reports `typemax(Int32)` free slots, more than
any tile holds.
"""
@inline function _lane_reduce!(lds, p, g, t, Kw)
    s = ntuple(_ -> Int32(0), Val(4))
    walk = Kw > 0 && _tile_walks(p, g)
    many = p.L > 1
    for w in _lane_slots(g, t, Kw, _alloc_words(p.n), p.L)
        ew = _alloc_word(p.event_words, w, p.n)
        fw = _alloc_word(p.free_words, w, p.n)
        base = (w - 1) * _ALLOC_BITS
        d, k = Int32(0), Int32(0)
        x = ew
        while walk & many & (x != UInt32(0))
            want = _alloc_wanted(p.daughters, _alloc_lowest(x, base))
            d = _sat(d, want)
            k += (want > Int32(0)) % Int32
            x &= x - UInt32(1)
        end
        f = ifelse(ew & fw == UInt32(0), count_ones(fw) % Int32, typemax(Int32))
        s = _add(s, (count_ones(ew) % Int32, d, f, k))
    end
    if !many & (Kw > 0)
        # bounds: Kw > 0, so g is a visited tile, ≤ the tiles
        s = (s[1], @inbounds(p.counts[2, g]), s[3], @inbounds(p.counts[3, g]))
    end
    _lds_set!(lds, t, 1, s)
    return nothing
end

"""
Whether visited tile `g`'s words match its counts: `c` holds the population counts of its
event and free words (`c[1]`, `c[3]`), compared with the events the producer stored and
the free slots the helpers kept, and in a walked tile the daughters and events with
daughters (`c[2]`, `c[4]`). A tile that does not match writes nothing, since its entries
could fall outside its range of the lists.
"""
@inline function _tile_matches(p, c, g)
    # bounds: g ≤ the tiles, the columns of counts and the length of free_counts
    ok = (c[1] == @inbounds(p.counts[1, g])) & (c[3] == @inbounds(p.free_counts[g]))
    same = (c[2] == @inbounds(p.counts[2, g])) & (c[4] == @inbounds(p.counts[3, g]))
    return ok & (same | !_tile_walks(p, g))
end

# bounds: m ≤ the tiles, the columns of sums
@inline _sum_get(sums, m) = ntuple(j -> @inbounds(sums[j, m]), Val(4))

"""List entry `k`: slot `i` with `first` daughters before it. A walk whose daughters
disagree with the counts may count past the capacity; it sets the status and the entry is
dropped."""
@inline function _alloc_list!(p, k, i, first)
    if k <= p.n
        # bounds: 1 ≤ k (the counters start at 0 and only grow) and k ≤ n, the length of
        # list and first
        @inbounds p.list[k] = i % Int32
        @inbounds p.first[k] = first
    end
    return nothing
end

"""
The outputs of lane `t`'s words of tile `g`, from its prefix (the tile's plus the lanes'
before it: events, daughters, free slots, events with daughters). In a walked tile the
lane walks the set bits of its event words: an event without daughters is listed in the
first run, an event whose daughters fit in the second run with the daughters wanted
before it, and the first event that does not fit (`D ≤ F < D + d`, exactly one) writes
the totals of what proceeds before it. A free slot is listed until `min(F, D)` are. The
walk ends with the lane's daughters and events with daughters, which must match its
counts.
"""
@inline function _lane_compact!(p, lds, g, t, Kw)
    # bounds: totals has 7 entries
    F = @inbounds p.totals[_ALLOC_FREE]
    need = min(F, @inbounds p.totals[_ALLOC_DAUGHTERS])
    Z = @inbounds p.totals[_ALLOC_NO_DAUGHTERS]
    E, D, f, W = _add(_sum_get(p.sums, g), _lane_prefix(lds, t, p.steps, Val(4)))
    walk = _tile_walks(p, g)
    z = E - W
    for w in _lane_slots(g, t, Kw, _alloc_words(p.n), p.L)
        base = (w - 1) * _ALLOC_BITS
        x = ifelse(walk, _alloc_word(p.event_words, w, p.n), UInt32(0))
        while x != UInt32(0)
            i = _alloc_lowest(x, base)
            d = _alloc_wanted(p.daughters, i)
            if d == Int32(0)
                z += Int32(1)
                _alloc_list!(p, z, i, Int32(0))
            else
                W += Int32(1)
                if d <= F - D
                    _alloc_list!(p, Z + W, i, D)
                elseif D <= F
                    @inbounds p.totals[_ALLOC_LISTED] = Z + W - Int32(1)
                    @inbounds p.totals[_ALLOC_TAKEN] = D
                end
                D = _sat(D, d)
            end
            x &= x - UInt32(1)
        end
        y = _alloc_word(p.free_words, w, p.n)
        while (f < need) & (y != UInt32(0))
            f += Int32(1)
            # bounds: f ≤ need ≤ F, the sum of in-range free counts, ≤ the capacity
            @inbounds p.free[f] = _alloc_lowest(y, base) % Int32
            y &= y - UInt32(1)
        end
    end
    if walk
        c = _add(_sum_get(p.sums, g), _lane_inclusive(lds, t, p.steps, Val(4)))
        ((D != c[2]) | (W != c[4])) && (@inbounds p.totals[_ALLOC_STATUS] = Int32(1))
    end
    return nothing
end

"""
Pass 2 of the allocation: workgroup `g` of `L` lanes reads tile `g`'s words from its
prefix `sums[:, g]` and writes the event list, the first daughter ranks and its part of the
free list, if the spine marked the tile and its words match its counts (else it sets the
status and writes nothing); any other workgroup reads no word. Every workgroup runs the
lane-scan steps, so the barrier count is uniform without workgroup memory beyond the scan.
"""
@kernel function _alloc_compact!(p, ::Val{M}) where {M}
    lds = @localmem Int32 (M, 4, 2)
    g = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(p.gsz, g, t, prod(@groupsize()))
    _lane_reduce!(lds, p, g, t, _visit_words(p, g))
    @synchronize
    for k in 1:p.steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k, Val(4))
        @synchronize
    end
    gz = @index(Group, Linear)
    tz = @index(Local, Linear)
    Kz = _visit_words(p, gz)
    if Kz > 0
        if _tile_matches(p, _lane_total(lds, p.steps, p.L, Val(4)), gz)
            _lane_compact!(p, lds, gz, tz, Kz)
        elseif tz == 1
            # bounds: totals has 7 entries
            @inbounds p.totals[_ALLOC_STATUS] = Int32(1)
        end
    end
end
