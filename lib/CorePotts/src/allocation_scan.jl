# The allocation scan: a multi-workgroup reduce-then-scan over cell slots that allocates
# daughter ids deterministically (prior work: Merrill and Garland's reduce-then-scan).
#
# Three bitmasks of 32-bit words cover the slots: slot `i` is bit `(i - 1) % 32` of word
# `(i - 1) ÷ 32 + 1`.
#
#   event words     one bit per slot with an event
#   free words      one bit per free slot
#   proceed words   one bit per slot whose event proceeds this round: cleared by the
#                   count, set by compaction (so a later stage asks it in O(1))
#
# The first two are written each round by the producer's count (`allocation_count!`); the
# free slots are recomputed every round, and nothing about them persists between rounds.
# The count stores nothing else: compaction evaluates the producer's function again at the
# event slots for the daughters each event wants. The function must therefore give the
# same daughters at both calls of a round (pure within the round; any store it makes must
# be idempotent). A store between the producer's reads, which might alias them, would keep
# a GPU compiler from merging and hoisting the reads.
#
# The slots fall into tiles of `L·K` consecutive slots: a tile is one workgroup of `L`
# lanes, each owning `K` consecutive slots, a whole number of words. Every tile keeps its
# counts on the device:
#
#   events, daughters wanted, events that want daughters, free slots
#
# The producer runs one workgroup per tile with lanes of its own, as many as the tile has
# slots up to the kernels' limit (`_count_per_lane`): each lane evaluates the producer's
# function at its slots, packs its event and free bits and sums its slots; the workgroup
# adds the lanes, and lane 1 stores the tile's sums. A lane stores the words its slots
# fill; a word shared by several lanes is merged in workgroup memory and stored by its
# first lane, so every store is a plain store. The last workgroup to finish (one atomic
# add per workgroup, `_alloc_tile_done!`) then runs the spine in the same launch, and one
# more launch allocates:
#
#   spine    (one workgroup) the exclusive scan of the tile counts, the totals, and which
#            tiles compaction must visit: a tile with an event that wants no daughter (or a
#            fallback event), with
#            an event that wants daughters while the daughters wanted before it are at most
#            `F`, or holding one of the first `min(F, D)` free slots (`F` free slots, `D`
#            daughters wanted). A tile count out of range (events, free slots outside
#            `0:slots`; events that want daughters outside `0:events` or above the
#            daughters; daughters without any event) sets the status word, and then no
#            tile is visited.
#   compact  (one workgroup per tile) a visited tile reads its words: the population count
#            gives each lane's prefix within the tile, and each lane then walks the set bits
#            of its words (trailing-zero count), evaluates the producer's function at the
#            event bits only, for their daughters, and writes each listed entry once. Any
#            other tile reads no word and skips the lane scan (`_visit_steps`). A visited
#            tile whose population counts differ from its event count or free count, or
#            whose event and free words share a bit (an event on a free slot), sets the
#            status word and writes nothing. A walk whose daughters differ from the counts
#            sets the status after its entries are written (all within the lists). The walk
#            also stores one bit per slot whose event proceeds (`proceed_words`).
#
# The status therefore catches counts out of range anywhere, and in a visited tile: words
# that disagree with their counts, an event on a free slot, and daughters that differ from
# those counted (a producer function that is not pure within the round). Two errors in
# one tile that cancel go unseen, and so does a mismatch in a tile that is not visited. A
# slot that the producer calls free while a live cell owns it cannot be detected here. The
# status cannot write out of range: every listed entry comes from a visited tile whose
# words match its counts. With the status set, the round's results are invalid and must
# not be applied.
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
# Fallback events. A producer may return a fourth value, true for an event that wants
# daughters but proceeds without them when they do not fit (a division that also changes
# the cell's kind: the kind changes even when the division waits). Such an event takes
# part in the prefix like any event with daughters, but it is always listed, in the first
# run: the tile counts of events with daughters leave it out, so the spine knows the first
# run's length as before. Its `first` entry is `-(D + 1)` when its daughters fit (they
# take `free[D + 1]` onward, one per daughter it wants) and 0 when they do not.
#
# A quiet round reads every tile count once and no word. In a visited tile the cost is its
# words plus its events and free slots: the event walk covers the tile's events when it
# holds one without daughters or one that may fit, and the free walk stops at the
# `min(F, D)`-th free slot. No block waits for another inside a launch (the launch
# boundaries synchronize), so the scan needs no forward-progress guarantee, and integer
# sums make every output independent of scheduling. Sums of daughters saturate at
# `typemax(Int32)` instead of wrapping (`_sat`); the other sums are at most the capacity.
#
# Words are 32 bits; a lane's event and free words cover the same slots.
#
# Tile shape: the lanes are the fewest work items that the backend picks for the compiled
# producer, spine and compact kernels in a launch whose workgroup it chooses
# (`_kernel_groupsize`), at most the words of the capacity; the producer's lanes, at most
# the same pick and the slots of the capacity. KernelAbstractions' CPU backend (PoCL) takes
# exactly `_min_lanes` = 2 lanes, whatever the capacity and the thread count: a workgroup
# of one work item there runs the code after a barrier twice (KernelAbstractions.jl#996,
# pocl/pocl#2418), and with 2 lanes a slot of the site walk's partials has at most two
# writers, whose adds commute (`_scan_lanes`; site_walk.jl, "Accumulation"). A tile there
# may have more lanes than words. The slots per lane: the
# fewest whole words such that the tile holds at least `⌈√capacity⌉` slots
# (`_scan_per_lane`), so the spine is one pass over at most `⌈√capacity⌉` tiles, each
# spine lane adding `⌈tiles / L⌉` of them. The lanes of a
# workgroup are added by a scan in workgroup memory (Hillis-Steele, ping-pong buffers). The
# producer, spine and compaction scan four `Int32` counters in two buffers: 32 KB at 1024
# lanes, exactly Metal's limit, so no kernel holds any other workgroup memory.
#
# Launches: every kernel is launched with a workgroup of `L` items, given at the launch.
# No kernel type holds the size, on any backend, so the kernel that the probe compiled is
# the one the rounds run. (KernelAbstractions' CPU backend allocates in its launch path
# for such a kernel, about 400 B per launch.) A kernel takes the scan's buffers and sizes
# as one NamedTuple converted to its device form once, at construction (`params`);
# KernelAbstractions then converts nothing else per launch.
#
# Index bounds of the `@inbounds` below: a slot `i` is ≤ the capacity `n`, the length of
# the producer's inputs; a word `w` is ≤ the words, `⌈n / 32⌉`, the length of both word
# vectors; a tile `g` is ≤ the tiles, the columns of `counts` and `sums` and the length of
# `free_counts`; `list`, `first` and `free` hold `n` entries; a lane `t` is ≤ the
# workgroup size ≤ `M`, the first dimension of the workgroup memory, and `L` ≤ `M`; a
# counter `j` is ≤ the second dimension, and a buffer `b` ≤ 2; `totals` has 7 entries,
# `gsz` 1.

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

# The daughters taken are at most the daughters wanted (`taken ≤ min(F, D)`). The scan does
# not bound them by the events: a producer whose events want at most as many daughters as
# there are events (`D ≤ E`, so `taken ≤ E`) states it as its contract. The lifecycle's
# producer does (`_lc_count`), and its event log relies on it (`_lc_log_bound!`).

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
    AllocationScan(backend, capacity; producer = nothing)

Preallocated buffers and kernels of the allocation scan over `capacity` cell slots on a
KernelAbstractions `backend` (`1 ≤ capacity < typemax(Int32)`: slot ids and counters are
`Int32`). A round is: the producer marks its events ([`allocation_count!`](@ref)), then
[`allocation_allocate!`](@ref); [`allocation_scan!`](@ref) does both. A slot that holds no
cell is a free slot, and an event belongs to a slot that holds a cell. The producer marks
the free slots of the round too: nothing persists between rounds. The results stay on the
device (`z` = `totals[7]`, `m` = `totals[4]`):

- `list[1:z]`: the slots whose events want no daughter, in ascending order (they always
  proceed); `list[z+1:m]`: the slots whose events want daughters and proceed, in ascending
  order;
- `first[1:m]`: 0 for an event without daughters, else the daughters wanted before the
  event (its first daughter takes free slot `free[first[k] + 1]`);
- `free[1:t]`: the first free slots in ascending order, `t` = `totals[5]` of them (the
  daughters allocated); up to `min(f, d)` are written (`f` = `totals[3]`, `d` =
  `totals[2]`);
- `proceed_words`: one bit per slot (the layout of the event words), set when the slot's
  event proceeds (is in `list[1:m]`); read with `_alloc_proceeds`;
- `totals`: events wanted, daughters wanted, free slots, events that proceed, daughters
  allocated, status, events without daughters (`Int32`). The status is 1 when a tile count
  is out of range (then nothing proceeds and the lists are not written), when a visited
  tile's words disagree with its counts or an event is on a free slot (that tile writes
  nothing), or when the daughters a walk reads from the producer disagree with the counts
  (an impure producer; the walk may already have written entries, all within the lists).
  With status 1 the round is invalid and must not be applied.

The workgroup is probed once here from the compiled kernels (`_kernel_groupsize`), and
every buffer is sized by `capacity`; a round allocates nothing but what the backend's
launches allocate. `producer = (f, args)` gives the producer's function and arguments of
the rounds (device arrays, or [`allocation_args`](@ref)): the count and compact kernels
inline `f`, and a heavy `f` may allow fewer work items per workgroup (a backend may size
each compiled kernel's limit, as Metal does), so the probe launches them with these types.
`compact = c` gives the function of the rounds' compaction when it is not `f`. Without a
producer the probe uses flag inputs (`events`, `daughters`, `free`). Rounds must use
functions and `args` of the probed types; another producer may need a scan of its own.
"""
struct AllocationScan{
        B, V <: AbstractVector{Int32}, W <: AbstractVector{UInt32},
        S <: AbstractMatrix{Int32}, P, K1, K3, K4, M,
    }
    backend::B
    capacity::Int
    lanes::Int          # work items per workgroup (spine and compaction)
    per_lane::Int       # consecutive slots per work item, a multiple of 32
    spine_per_lane::Int # tile counts per work item of the spine
    steps::Int          # steps of the scan across the lanes
    count_lanes::Int    # work items per workgroup of the producer, at least `lanes`
    count_per_lane::Int # consecutive slots per producer work item (`_count_per_lane`)
    bound::Val{M}       # the rows of the workgroup memory, at least `count_lanes`
    tile_map::_TileMap  # the tile of a slot
    event_words::W      # (words): one bit per slot with an event (stored by the producer)
    free_words::W       # (words): one bit per free slot (stored by the producer)
    proceed_words::W    # (words): one bit per slot whose event proceeds (compaction)
    counts::S           # (3, tiles): events, daughters wanted, events that want daughters
    free_counts::V      # (tiles): free slots (stored by the producer)
    sums::S             # (5, tiles): exclusive prefixes of the four counts; visit flag
    totals::V
    list::V
    first::V
    free::V
    groupsize::V        # the work items per workgroup of the last probe launch
    done::V             # (1): the producer's workgroups done this round (0 between rounds)
    params::P           # all of the above and the sizes, in the kernels' device form
    count!::K1
    spine!::K3
    compact!::K4
end

function AllocationScan(
        backend, capacity::Integer; producer = nothing, compact = nothing
    )
    _check_capacity(capacity)
    M = _scan_lanes(backend, _probe_groupsize(backend, capacity))
    f, args = something(producer, (_flag_slot, _flag_args(backend)))
    C = _lanes_at_least(
        backend, min(M, _kernel_groupsize(backend, Val(M), f, args, something(compact, f)))
    )
    L = _lanes_at_least(backend, min(C, _alloc_words(capacity)))
    return AllocationScan(backend, capacity, L, M, C)
end

"""Flag inputs of one slot on `backend`, the types of `allocation_count!`'s vector form."""
function _flag_args(b)
    e, d = KernelAbstractions.zeros(b, Bool, 1), KernelAbstractions.zeros(b, Int32, 1)
    return (; events = e, daughters = d, free = e)
end

"""
    AllocationScan(backend, capacity, lanes)

The allocation scan with `lanes` work items per workgroup, the producer's too (tests run
several on every backend; `lanes` must not exceed the kernels' limit on `backend`).
"""
AllocationScan(backend, capacity::Integer, L::Integer) =
    AllocationScan(backend, capacity, L, L, L)

# `L` lanes, at most `C ≥ L` producer lanes, in workgroup memory of `M ≥ C` rows
function AllocationScan(backend, capacity::Integer, L::Integer, M::Integer, C::Integer)
    _check_capacity(capacity)
    1 <= L <= C <= M || throw(ArgumentError("lanes must be in 1:$C ≤ $M, got $L"))
    _check_min_lanes(backend, L)
    p = _alloc_params(backend, capacity, L, C)
    count! = _alloc_count!(backend)
    spine!, compact! = _alloc_spine!(backend), _alloc_compact!(backend)
    return AllocationScan(
        backend, Int(capacity), Int(L), p.Kw * _ALLOC_BITS, p.Ks, p.steps, p.Lc, p.Kc,
        Val(Int(M)),
        p.tile_map, p.event_words, p.free_words, p.proceed_words, p.counts, p.free_counts,
        p.sums, p.totals, p.list, p.first, p.free, p.gsz, p.done,
        _launch_args(spine!, p), count!, spine!, compact!
    )
end

"""`a` with its kernels' arguments converted again from its own buffers (`_alloc_host`), in
the current task (see `_launch_holds`)."""
function _reconvert(a::AllocationScan)
    return AllocationScan(
        a.backend, a.capacity, a.lanes, a.per_lane, a.spine_per_lane, a.steps,
        a.count_lanes, a.count_per_lane, a.bound,
        a.tile_map, a.event_words, a.free_words, a.proceed_words, a.counts, a.free_counts,
        a.sums, a.totals, a.list, a.first, a.free, a.groupsize, a.done,
        _launch_args(a.spine!, _alloc_host(a)), a.count!, a.spine!, a.compact!
    )
end

# A deep copy of a scan has its own buffers, and its kernels' arguments are converted from
# them (`_reconvert`), not the original's pointers. (A site walk is bound to its scan, the
# lattice, the ownership and the trackers, which it does not keep in host form: its owner
# binds a copy again, `_reconvert`, at the copy's first round.)
function Base.deepcopy_internal(a::AllocationScan, d::IdDict)
    haskey(d, a) && return d[a]
    y = _reconvert(invoke(Base.deepcopy_internal, Tuple{Any, IdDict}, a, d))
    d[a] = y
    return y
end

"""The buffers and sizes of `a` in the form of `_alloc_params`, read from its fields."""
function _alloc_host(a::AllocationScan)
    return (;
        n = a.capacity, tiles = _alloc_tiles(a), Kw = _alloc_lane_words(a),
        Ks = a.spine_per_lane, a.steps, L = a.lanes, T = _alloc_tile_slots(a),
        Lc = a.count_lanes, Kc = a.count_per_lane, csteps = _scan_steps(a.count_lanes),
        a.tile_map,
        a.event_words, a.free_words, a.proceed_words, a.counts, a.free_counts, a.sums,
        a.totals, a.list, a.first, a.free, gsz = a.groupsize, a.done,
    )
end

"""The buffers and sizes of a scan over `capacity` slots with `L` lanes and at most `C`
producer lanes, each built once."""
function _alloc_params(backend, capacity, L, C)
    z(T, dims...) = KernelAbstractions.zeros(backend, T, dims...)
    K = _scan_per_lane(capacity, L)
    tiles = cld(capacity, L * K)
    words = cld(capacity, _ALLOC_BITS)
    Kc = _count_per_lane(L * K, C)
    return (;
        n = Int(capacity), tiles, Kw = K ÷ _ALLOC_BITS, Ks = cld(tiles, L),
        steps = _scan_steps(L), L = Int(L), T = Int(L * K),
        Lc = cld(L * K, Kc), Kc, csteps = _scan_steps(cld(L * K, Kc)),
        tile_map = _TileMap(L * K),
        event_words = z(UInt32, words), free_words = z(UInt32, words),
        proceed_words = z(UInt32, words),
        counts = z(Int32, 3, tiles),
        free_counts = z(Int32, tiles), sums = z(Int32, 5, tiles),
        totals = z(Int32, _ALLOC_TOTALS), list = z(Int32, capacity),
        first = z(Int32, capacity), free = z(Int32, capacity), gsz = z(Int32, 1),
        done = z(Int32, 1),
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
        " lanes × ", a.per_lane, " slots per workgroup, producer ", a.count_lanes,
        " lanes × ", a.count_per_lane, ")"
    )
end

"""The slots per tile of `a`: the tile of slot `i` is `(i - 1) ÷ tile + 1`."""
_alloc_tile_slots(a::AllocationScan) = a.lanes * a.per_lane

"""The words per lane of `a`."""
_alloc_lane_words(a::AllocationScan) = a.per_lane ÷ _ALLOC_BITS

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

"""Single packed argument for `_alloc_count!` and `_alloc_compact!` so KernelAbstractions'
varargs CPU launcher specializes `Kernel{CPU}(c)` without heap-allocating `arg_tuple`."""
struct _ScanCall{M, P, F, A}
    p::P
    f::F
    args::A
end
function _ScanCall(p, f::F, args, ::Val{M}) where {F, M}
    return _ScanCall{M, typeof(p), F, typeof(args)}(p, f, args)
end
function Adapt.adapt_structure(to, c::_ScanCall{M}) where {M}
    return _ScanCall(
        Adapt.adapt(to, c.p), Adapt.adapt(to, c.f), Adapt.adapt(to, c.args), Val(M)
    )
end

"""
    allocation_count!(a::AllocationScan, f, args)
    allocation_count!(a::AllocationScan, events, daughters, free)

The producer's part of a round: one launch in the scan's tile shape that evaluates
`f(args, i)` once at every slot `i` of the capacity, by the lane that owns the slot. `f`
returns `(event, daughters, free)`: an integer event code (any nonzero value, negative
too, is an event), the daughters the event wants (`Int32`; negative read as 0), and
whether the slot is free (`Bool`). The launch stores the event and free words and each
tile's counts, and its last workgroup to finish runs the spine: the exclusive scan of the
tile counts, the totals, the status and the tiles that compaction visits. `f` runs in a
kernel, so it must be device code. It must be pure within the
round: [`allocation_allocate!`](@ref) evaluates it again at the event slots and expects
the same daughters (a walked tile whose daughters differ sets the status). Any per-slot
result it stores (the trigger's event codes) must be the same at both calls. `args` is
converted for the device at every launch, unless it is already in device form
([`allocation_args`](@ref)). `f`'s kernel must accept the scan's workgroup size (give
`f` and `args` to [`AllocationScan`](@ref) as `producer`).

The second form reads `events` and `free` (`Bool`) and `daughters` (`Int32`), one per
slot of the capacity.
"""
function allocation_count!(a::AllocationScan, f::F, args) where {F}
    n = _alloc_tiles(a) * a.count_lanes
    a.count!(
        _ScanCall(a.params, f, args, a.bound);
        ndrange = n, workgroupsize = a.count_lanes
    )
    return nothing
end

function allocation_count!(
        a::AllocationScan, events::AbstractVector, daughters::AbstractVector,
        free::AbstractVector
    )
    _check_flags(events, free)
    _check_daughters(daughters)
    _check_inputs(a, events, daughters, free)
    return allocation_count!(a, _flag_slot, (; events, daughters, free))
end

# bounds: i ≤ the capacity, the length of the vectors (checked by `allocation_count!`)
@inline _flag_slot(args, i) =
    (@inbounds(args.events[i]), @inbounds(args.daughters[i]), @inbounds(args.free[i]))

"""
    allocation_args(a::AllocationScan, args)

`args` in the device form that the scan's kernels take (KernelAbstractions' argument
conversion of `a`'s backend), which a launch passes as it is. Pass the result to
[`allocation_count!`](@ref), [`allocation_allocate!`](@ref) and
[`allocation_scan!`](@ref) to convert once instead of at every launch, which costs host
time per field. The result refers to the arrays of `args` without keeping them alive:
keep `args` while it is used.
"""
allocation_args(a::AllocationScan, args) = _launch_args(a.count!, args)

"""
    allocation_allocate!(a::AllocationScan, f, args)
    allocation_allocate!(a::AllocationScan, events, daughters, free)

Enqueue the compaction over the capacity on `a`'s backend (no wait), once the round's
events are counted (and the spine run) with the same `f` and `args` (or vectors), by
[`allocation_count!`](@ref). Compaction evaluates `f`
again at the event slots it walks, for their daughters. The results are in `a.list`,
`a.first`, `a.free` and `a.totals` ([`AllocationScan`](@ref)). Counts out of range, or
words and daughters that disagree with the counts of a visited tile, set the status.
"""
function allocation_allocate!(a::AllocationScan, f::F, args) where {F}
    _alloc_compact_launch!(a, f, args)
    return nothing
end

function allocation_allocate!(
        a::AllocationScan, events::AbstractVector, daughters::AbstractVector,
        free::AbstractVector
    )
    _check_flags(events, free)
    _check_daughters(daughters)
    _check_inputs(a, events, daughters, free)
    return allocation_allocate!(a, _flag_slot, (; events, daughters, free))
end

"""
    allocation_scan!(a::AllocationScan, f, args)
    allocation_scan!(a::AllocationScan, events, daughters, free)

One round: [`allocation_count!`](@ref), then [`allocation_allocate!`](@ref).
"""
function allocation_scan!(a::AllocationScan, f::F, args) where {F}
    allocation_count!(a, f, args)
    allocation_allocate!(a, f, args)
    return nothing
end

function allocation_scan!(
        a::AllocationScan, events::AbstractVector, daughters::AbstractVector,
        free::AbstractVector
    )
    allocation_count!(a, events, daughters, free)
    allocation_allocate!(a, events, daughters, free)
    return nothing
end

"""The spine alone, as the producer's last workgroup runs it (`allocation_count!`): the
benchmark times it, and the tests run it again on counts they edit."""
function _alloc_spine_launch!(a::AllocationScan)
    a.spine!(a.params, a.bound; ndrange = a.lanes, workgroupsize = a.lanes)
    return nothing
end

"""The compaction launch of `allocation_allocate!` (also timed alone by the benchmark)."""
function _alloc_compact_launch!(a::AllocationScan, f::F, args) where {F}
    n = _alloc_tiles(a) * a.lanes
    a.compact!(_ScanCall(a.params, f, args, a.bound); ndrange = n, workgroupsize = a.lanes)
    return nothing
end

# ---------------------------------------------------------------------------------------
# Leaf primitives

"""`a + b` for `Int32` counters, clamped to the `Int32` range instead of wrapping."""
@inline _sat(a, b) =
    clamp(Int64(a) + Int64(b), Int64(typemin(Int32)), Int64(typemax(Int32))) % Int32
"""`a + b` clamped to the range of `a`'s width: `_sat` for `Int32` counters, the `Int64`
range for an `Int64` counter (the site walk's 64-bit region sizes)."""
@inline _sat_add(a, b) = _sat(a, b)
@inline function _sat_add(a::Int64, b::Integer)
    s, o = Base.Checked.add_with_overflow(a, b % Int64)
    return ifelse(o, ifelse(a < 0, typemin(Int64), typemax(Int64)), s)
end
@inline _add(a, b) = map(_sat_add, a, b)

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

"""
    _alloc_proceeds(proceed_words, i) -> Bool

Whether the event of slot `i` (`1 ≤ i ≤` the capacity) proceeds this round, from the scan's
`proceed_words` (device code; valid after the round's compaction, when the status is 0).
"""
@inline function _alloc_proceeds(words, i)
    w, bit = _alloc_word_bit(i)
    # bounds: i ≤ the capacity, so w ≤ the words, the length of `words`
    return @inbounds(words[w]) & bit != UInt32(0)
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

"""The daughters the event of slot `i` wants (negative read as 0), from the producer's
function `f`, as the count read them."""
@inline function _alloc_wanted(f::F, args, i) where {F}
    r = f(args, i)
    d = max(r[2] % Int32, Int32(0))
    return d, _alloc_fallback(r) & (d > Int32(0))
end

"""Whether a producer's result marks a fallback event (its optional fourth value)."""
@inline _alloc_fallback(::Tuple{Any, Any, Any}) = false
@inline _alloc_fallback(r::Tuple{Any, Any, Any, Any}) = r[4] != zero(r[4])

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
        ntuple(_ -> zero(eltype(lds)), Val(N))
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

"""The slots `lo:hi` of lane `t` of the producer's `Lc` lanes in tile `g`: `Kc` consecutive
slots, at most the tile's last and the capacity (`lo > hi` past them)."""
@inline function _count_slots(p, g, t)
    lo = (g - 1) * p.T + (t - 1) * p.Kc + 1
    return lo, min(lo + p.Kc - 1, g * p.T, p.n)
end

"""Whether slots `lo:hi` (`lo ≤ hi`) hold all of the word whose first slot is `ws + 1`
within the capacity `n`."""
@inline _alloc_whole_word(lo, hi, ws, n) = (lo <= ws + 1) & (hi >= min(ws + _ALLOC_BITS, n))

"""
    _alloc_lane_events!(p, lds, f, args, g, t)

Lane `t` of tile `g` evaluates `f(args, i)` at its slots (`_count_slots`) and returns its
sums: events, daughters, events with daughters, free slots. It stores the event and free
words that its slots fill (plain stores: the lane owns them). A word that holds the slots
of several lanes (`Kc < 32`) gets the lane's bits of it in buffer 2 of `lds` (zero for
none), which the word's first lane merges after a barrier (`_alloc_merge_words!`); a lane
has at most one such word.
"""
@inline function _alloc_lane_events!(p, lds, f::F, args, g, t) where {F}
    s = (Int32(0), Int32(0), Int32(0), Int32(0))
    xs, ys = UInt32(0), UInt32(0)
    lo, hi = _count_slots(p, g, t)
    ws = (lo - 1) ÷ _ALLOC_BITS * _ALLOC_BITS
    while (lo <= hi) & (ws < hi)
        a, b = max(lo, ws + 1), min(hi, ws + _ALLOC_BITS)
        # the slots a:b of the word: a whole word takes the loop of constant length
        x, y, c = b - a + 1 == _ALLOC_BITS ?
            _alloc_pack_events(f, args, ws, Val(_ALLOC_BITS)) :
            _alloc_pack_events(f, args, a - 1, b - a + 1)
        x, y = x << ((a - 1 - ws) % UInt32), y << ((a - 1 - ws) % UInt32)
        if _alloc_whole_word(lo, hi, ws, p.n)
            w = ws ÷ _ALLOC_BITS + 1
            # bounds: w ≤ the words, the length of the word vectors
            @inbounds p.event_words[w] = x
            @inbounds p.free_words[w] = y
            @inbounds p.proceed_words[w] = UInt32(0)
        else
            xs, ys = x, y
        end
        s = _add(s, c)
        ws += _ALLOC_BITS
    end
    # bounds: t ≤ Lc ≤ M, the rows of lds; 4 counters, 2 buffers
    @inbounds lds[t, 1, 2] = xs % Int32
    @inbounds lds[t, 2, 2] = ys % Int32
    return s
end

"""After the producer's barrier, lane `t` of tile `g` stores the word of its first slot
when it is the word's first lane and the word holds the slots of several lanes: the bits
that the word's `32 ÷ Kc` lanes put in buffer 2 of `lds` (`_alloc_lane_events!`)."""
@inline function _alloc_merge_words!(p, lds, g, t)
    lo, hi = _count_slots(p, g, t)
    ws = (lo - 1) ÷ _ALLOC_BITS * _ALLOC_BITS
    first = (lo <= hi) & (lo == ws + 1)
    (first & !_alloc_whole_word(lo, hi, ws, p.n)) || return nothing
    x, y = UInt32(0), UInt32(0)
    for u in t:min(t + _ALLOC_BITS ÷ p.Kc - 1, p.Lc)
        # bounds: u ≤ Lc ≤ M, the rows of lds
        x |= @inbounds(lds[u, 1, 2]) % UInt32
        y |= @inbounds(lds[u, 2, 2]) % UInt32
    end
    w = ws ÷ _ALLOC_BITS + 1
    # bounds: w ≤ the words, the length of the word vectors
    @inbounds p.event_words[w] = x
    @inbounds p.free_words[w] = y
    @inbounds p.proceed_words[w] = UInt32(0)
    return nothing
end

"""The event of slot `i`, the daughters it wants, whether the slot is free and whether
the event is a fallback event that wants daughters: `(event, daughters, free, fallback)`,
the daughters 0 without an event and negative ones read as 0."""
@inline function _alloc_slot_event(f::F, args, i) where {F}
    r = f(args, i)
    ev, dv, fv = r[1], r[2], r[3]
    e = ev != zero(ev)
    d = ifelse(e, max(dv % Int32, Int32(0)), Int32(0))
    return e, d, fv != zero(fv), _alloc_fallback(r) & (d > Int32(0))
end

"""
    _alloc_pack_events(f, args, base, m) -> (event word, free word, sums)

The event and free words of slots `base + 1` to `base + m` and their sums (events,
daughters, events with daughters other than fallback events, free slots). It only
reads, so a compiler may merge the producer's reads. The daughters wanted add up in 64
bits within a word and saturate once per word.

A whole word (`m = Val(32)`) runs a loop of constant length unrolled by 16 (launch-cost
§2.6). A partial unroll leaves the loop to the CPU loop vectorizer, so the CPU code is the
same as without it; a full unroll removes the loop before the loop vectorizer runs and
gives code about four times longer. On a GPU the unrolled body of 16 slots lets the
compiler merge each input's 16 neighboring reads into 16-byte loads, those of 1-byte
inputs too.
"""
@inline function _alloc_pack_events(f::F, args, base, m) where {F}
    x = UInt32(0)
    y = UInt32(0)
    d = Int64(0)
    k = Int32(0)
    for b in 1:m
        e, v, fr, fb = _alloc_slot_event(f, args, base + b)
        x |= _alloc_bit(e, b - 1)
        y |= _alloc_bit(fr, b - 1)
        d += Int64(v)
        k += ifelse(fb, Int32(0), min(v, Int32(1)))
    end
    return x, y, (count_ones(x) % Int32, _sat(Int32(0), d), k, count_ones(y) % Int32)
end
@inline function _alloc_pack_events(f::F, args, base, ::Val{N}) where {F, N}
    x = UInt32(0)
    y = UInt32(0)
    d = Int64(0)
    k = Int32(0)
    # partial unroll: the CPU loop vectorizer still runs; the count sets how many loads the
    # GPU compiler merges
    @unroll 16 for b in 1:N
        e, v, fr, fb = _alloc_slot_event(f, args, base + b)
        x |= _alloc_bit(e, b - 1)
        y |= _alloc_bit(fr, b - 1)
        d += Int64(v)
        k += ifelse(fb, Int32(0), min(v, Int32(1)))
    end
    return x, y, (count_ones(x) % Int32, _sat(Int32(0), d), k, count_ones(y) % Int32)
end

"""After the producer's lane scan, lane 1 stores tile `g`'s four counts (plain stores).
Lane 1, not lane `L`, stores (see the spine)."""
@inline function _alloc_tile_counts!(p, lds, g, t)
    if t == 1 && g <= p.tiles
        v = _lane_total(lds, p.csteps, p.Lc, Val(4))
        # bounds: g ≤ tiles, the columns of counts and the length of free_counts
        @inbounds p.counts[1, g] = v[1]
        @inbounds p.counts[2, g] = v[2]
        @inbounds p.counts[3, g] = v[3]
        @inbounds p.free_counts[g] = v[4]
    end
    return nothing
end

"""
The producer, one workgroup of `Lc` lanes per tile: every tile's event and free words and
counts, from `f(args, i)` at every slot.
"""
@kernel function _alloc_count!(c::_ScanCall{M}) where {M}
    lds = @localmem Int32 (M, 4, 2)
    g = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(c.p.gsz, g, t, prod(@groupsize()))
    _lds_set!(lds, t, 1, _alloc_lane_events!(c.p, lds, c.f, c.args, g, t))
    @synchronize
    _alloc_merge_words!(c.p, lds, @index(Group, Linear), @index(Local, Linear))
    @synchronize
    for k in 1:c.p.csteps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k, Val(4))
        @synchronize
    end
    gc = @index(Group, Linear)
    tc = @index(Local, Linear)
    _alloc_tile_counts!(c.p, lds, gc, tc)
    tc == 1 && _alloc_tile_done!(c.p, lds)
    @synchronize
    # the last workgroup to finish runs the spine (`_alloc_spine!`'s body) over every
    # tile's counts, in the same order as its own launch
    # bounds: lds has at least 1 row, 1 counter and 2 buffers
    spines = @uniform Int(@inbounds lds[1, 1, 2])
    for _ in 1:spines
        ts = @index(Local, Linear)
        _spine_reduce!(lds, c.p, ts)
        @synchronize
        for k in 1:c.p.steps
            tk = @index(Local, Linear)
            _lane_scan_step!(lds, tk, k, Val(4))
            @synchronize
        end
        tz = @index(Local, Linear)
        _spine_store!(c.p, lds, tz)
        tz == 1 && _totals_set!(c.p, _lane_total(lds, c.p.steps, c.p.L, Val(4)))
    end
end

"""
Lane 1 of a producer workgroup, after its tile's counts: counts the workgroup done (an
acquire-release add, so the last workgroup's lanes read every tile's counts) and sets
`lds[1, 1, 2]` to 1 in the last workgroup of the launch (which resets the count for the
next round), else 0. The flag takes no workgroup memory of its own (the scan's buffers
fill Metal's 32 KB at 1024 lanes): lane 1 has read the lane scan's total, no other lane
reads the buffers before the barrier that follows, and the spine writes only buffer 1
until its first barrier, after which every lane has read the flag.
"""
@inline function _alloc_tile_done!(p, lds)
    # bounds: done has 1 entry; lds at least 1 row, 1 counter and 2 buffers
    n = Atomix.@atomic :acquire_release p.done[1] += Int32(1)
    fin = n == p.tiles % Int32
    fin && (@inbounds p.done[1] = Int32(0))
    @inbounds lds[1, 1, 2] = Int32(fin)
    return nothing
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
leaves it open (one probe launch, then a read): on the CPU, the size KernelAbstractions
tunes for PoCL from `n` and the thread count; on a GPU, the backend's largest workgroup,
at most `n`. It bounds the scan's workgroup memory.
"""
function _probe_groupsize(backend, n::Integer)
    out = KernelAbstractions.zeros(backend, Int32, 1)
    _groupsize_probe!(backend)(out; ndrange = Int(n))
    return Int(only(_host_copy(out)))
end

"""
    _kernel_groupsize(backend, Val(M), f, args, c = f) -> Int

The fewest work items per workgroup that the backend picks for the producer, spine and
compact kernels, the first with the producer's `f` and the last with the compaction's `c`
inlined, both with `args`, launched over `M` items with the workgroup left open: the
backend sizes it from the compiled kernel's own limit (on Metal each pipeline has its
own). The probe's buffers have the scan's types and its sizes are zero, so the launches
call no `f`, and read and store nothing but the workgroup size. The rounds launch the
same kernels with their workgroup size given, so a kernel that the probe compiled for the
rounds' argument types is the one the rounds run. With `M == 1` (a device only, see
`_min_lanes`) the answer is 1 and nothing is launched.
"""
_kernel_groupsize(b, ::Val{1}, f::F, args, c::C = f) where {F, C} = 1
function _kernel_groupsize(b, V::Val{M}, f::F, args, c::C = f) where {M, F, C}
    p = merge(
        _alloc_params(b, 1, 1, 1),
        (;
            n = 0, tiles = 0, Kw = 1, Ks = 1, steps = 0, L = 1, T = 1, Lc = 1, Kc = 1,
            csteps = 0,
        )
    )
    probe(g::G) where {G} = (fill!(p.gsz, Int32(0)); g(); Int(only(_host_copy(p.gsz))))
    a = _launch_args(_groupsize_probe!(b), p)     # the scan's argument type
    w0 = probe(() -> _alloc_count!(b)(_ScanCall(a, f, args, V); ndrange = M))
    w1 = probe(() -> _alloc_spine!(b)(a, V; ndrange = M))
    w2 = probe(() -> _alloc_compact!(b)(_ScanCall(a, c, args, V); ndrange = M))
    return min(w0, w1, w2)
end

"""
    _scan_lanes(backend, tile) -> Int

The work items per workgroup of the allocation scan (and the bound of the site walk's) for
a tile of `tile` words: one per word on a device; exactly `_min_lanes` (2) on
KernelAbstractions' CPU backend, whatever the tile and the thread count. Two lanes avoid
PoCL's one-item barrier bug (`_min_lanes`) and keep the site walk's float sums repeatable
(site_walk.jl, "Accumulation"); wider CPU workgroups are left for later.
"""
_scan_lanes(backend, tile) = _lanes_at_least(backend, tile)
_scan_lanes(b::CPU, tile) = _min_lanes(b)

"""
    _min_lanes(backend) -> Int

The fewest work items per workgroup of the kernels with barriers (the allocation scan's
and the site walk's) on `backend`: 1 on a device; 2 on KernelAbstractions' CPU backend.
That backend is PoCL, which runs the code after a barrier twice in a workgroup of one
work item (KernelAbstractions.jl#996, pocl/pocl#2418): a scan's counts would then be added
twice. The kernels are correct with more lanes than a tile has words.
"""
_min_lanes(backend) = 1
_min_lanes(::CPU) = 2

"""`L` lanes, or `_min_lanes(backend)` if that is more (a launch of more work items than a
compiled kernel allows then fails in KernelAbstractions' check, not in silence)."""
_lanes_at_least(backend, L) = max(L, _min_lanes(backend))

"""Refuse `L` work items per workgroup below `_min_lanes(backend)`."""
function _check_min_lanes(backend, L)
    m = _min_lanes(backend)
    L >= m && return nothing
    throw(
        ArgumentError(
            "lanes must be at least $m on the $(Exec.backend_name(backend)) backend, " *
                "got $L: PoCL runs the code after a barrier twice in a workgroup of " *
                "one work item (KernelAbstractions.jl#996, pocl/pocl#2418)"
        )
    )
end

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

"""
    _count_per_lane(T, C) -> Int

The producer's slots per lane in a tile of `T` slots (a multiple of 32) with at most `C`
lanes: the fewest of 1, 2, 4, 8, 16 or a multiple of 32 such that `C` lanes hold the tile.
A lane's slots then lie within one word or fill whole words, and a word's lanes lie in one
tile. Each slot has a lane of its own when the tile has at most `C` slots.
"""
function _count_per_lane(T, C)
    q = cld(T, C)
    return q <= _ALLOC_BITS ? nextpow(2, q) : _ALLOC_BITS * cld(q, _ALLOC_BITS)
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
events with daughters (fallback events left out) in `0:events` and at most the daughters,
which are 0 when the tile holds no event.
"""
@inline function _tile_get(p, m)
    # bounds: m ≤ the tiles, the columns of counts and the length of free_counts
    e, d = @inbounds(p.counts[1, m]), @inbounds(p.counts[2, m])
    w = @inbounds(p.counts[3, m])
    f = @inbounds(p.free_counts[m])
    slots = (min(m * p.T, p.n) - (m - 1) * p.T) % Int32
    ok = (Int32(0) <= e <= slots) & (Int32(0) <= f <= slots) & (Int32(0) <= w <= e) &
        (w <= d) & ((d == Int32(0)) | (e > Int32(0)))
    return (e, d, f, w), ok
end

"""
Lane `t`'s sums of its tile counts into buffer 1; a lane holding a count out of range
reports `typemax(Int32)` events, so the total events exceed the capacity.

The daughters add up in 64 bits and saturate once (`_sat`), off the loop's chain of adds.
The other sums wrap: while every tile count is in range they are at most the capacity,
below `typemax(Int32)`, and otherwise the lane reports `typemax(Int32)` events instead
and the round is invalid. The lane scan saturates every counter (`_add`).
"""
@inline function _spine_reduce!(lds, p, t)
    e, d, f, w = Int32(0), Int64(0), Int32(0), Int32(0)
    ok = true
    for m in _lane_slots(1, t, p.Ks, p.tiles, p.L)
        c, okm = _tile_get(p, m)
        e += c[1]
        d += Int64(c[2])
        f += c[3]
        w += c[4]
        ok &= okm
    end
    _lds_set!(lds, t, 1, (ifelse(ok, e, typemax(Int32)), _sat(Int32(0), d), f, w))
    return nothing
end

"""
The exclusive prefix of each of lane `t`'s tiles into `sums[1:4, m]`, and whether
compaction visits the tile (`sums[5, m]`): no tile count is out of range, and the tile
holds an event without daughters, an event with daughters while the daughters wanted
before the tile are at most `F` (the first that waits may be there), or one of the first
`min(F, D)` free slots. The sums run as in `_spine_reduce!`: the daughters in 64 bits,
saturated at each store.
"""
@inline function _spine_store!(p, lds, t)
    total = _lane_total(lds, p.steps, p.L, Val(4))
    ok = total[1] <= p.n
    F = total[3]
    need = min(F, total[2])
    run = _lane_prefix(lds, t, p.steps, Val(4))
    e, d, f, w = run[1], Int64(run[2]), run[3], run[4]
    for m in _lane_slots(1, t, p.Ks, p.tiles, p.L)
        c, _ = _tile_get(p, m)
        ds = _sat(Int32(0), d)
        visit = ok & (
            (c[1] > c[4]) | (c[4] > Int32(0)) & (ds <= F) | (c[3] > Int32(0)) & (f < need)
        )
        # bounds: m ≤ the tiles, the columns of sums
        @inbounds p.sums[1, m] = e
        @inbounds p.sums[2, m] = ds
        @inbounds p.sums[3, m] = f
        @inbounds p.sums[4, m] = w
        @inbounds p.sums[5, m] = Int32(visit)
        e += c[1]
        d += Int64(c[2])
        f += c[3]
        w += c[4]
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
The spine alone, one workgroup of `L` lanes with `Ks` tile counts each: the exclusive
prefix of every tile's counts, the visit flags, the totals and the status
(`_alloc_spine_launch!`; the producer's last workgroup runs the same body).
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

"""
The lane-scan steps of compaction: none in a tile that is not visited (lane 1 reported
`-1` events, `_lane_reduce!`), else `steps`. Every lane reads it after the first barrier;
step 1 writes only buffer 2, and buffer 1 is written again only after step 1's barrier,
so every lane reads the flag before it can change. It needs no workgroup memory beyond the
scan's: the compaction's two buffers of four counters fill Metal's 32 KB at 1024 lanes.
"""
@inline _visit_steps(lds, steps) = @inbounds(lds[1, 1, 1]) < Int32(0) ? 0 : steps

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
any tile holds. In a tile that is not visited (`Kw = 0`) lane 1 reports `-1` events, the
visit flag that `_visit_steps` reads; no other count is ever negative.
"""
@inline function _lane_reduce!(lds, p, f::F, args, g, t, Kw) where {F}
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
            want, fb = _alloc_wanted(f, args, _alloc_lowest(x, base))
            d = _sat(d, want)
            k += ((want > Int32(0)) & !fb) % Int32
            x &= x - UInt32(1)
        end
        fc = ifelse(ew & fw == UInt32(0), count_ones(fw) % Int32, typemax(Int32))
        s = _add(s, (count_ones(ew) % Int32, d, fc, k))
    end
    if !many & (Kw > 0)
        # bounds: Kw > 0, so g is a visited tile, ≤ the tiles
        s = (s[1], @inbounds(p.counts[2, g]), s[3], @inbounds(p.counts[3, g]))
    end
    (t == 1) & (Kw == 0) && (s = (Int32(-1), s[2], s[3], s[4]))
    _lds_set!(lds, t, 1, s)
    return nothing
end

"""
Whether visited tile `g`'s words match its counts: `c` holds the population counts of its
event and free words (`c[1]`, `c[3]`), compared with the event and free counts the
producer stored, and in a walked tile the daughters and events with daughters (`c[2]`,
`c[4]`). A tile that does not match writes nothing, since its entries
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
disagree with the counts may count outside `1:n`; it sets the status, and such an entry is
dropped."""
@inline function _alloc_list!(p, k, i, first)
    if 1 <= k <= p.n
        # bounds: 1 ≤ k ≤ n, the length of list and first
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
the totals of what proceeds before it. A fallback event is listed in the first run, with
`first = -(D + 1)` when its daughters fit and 0 when they do not (a fallback event that
does not fit may be the first that does not fit). The lane stores the bits of the listed
events as its words of `proceed_words`. A free slot is listed until `min(F, D)` are. The
walk ends with the lane's daughters and events with daughters, which must match its
counts; if they do not, the lane sets the status after its entries are written.
"""
@inline function _lane_compact!(p, producer::P, args, lds, g, t, Kw) where {P}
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
        go = UInt32(0)
        while x != UInt32(0)
            i = _alloc_lowest(x, base)
            d, fb = _alloc_wanted(producer, args, i)
            if (d == Int32(0)) | fb
                fits = d <= F - D
                z += Int32(1)
                _alloc_list!(p, z, i, ifelse(fb & fits, -(D + Int32(1)), Int32(0)))
                go |= x & -x
                if fb & !fits & (D <= F)
                    # the first that does not fit: what proceeds with daughters is before it
                    @inbounds p.totals[_ALLOC_LISTED] = Z + W
                    @inbounds p.totals[_ALLOC_TAKEN] = D
                end
                D = _sat(D, d)
            else
                W += Int32(1)
                if d <= F - D
                    _alloc_list!(p, Z + W, i, D)
                    go |= x & -x
                elseif D <= F
                    @inbounds p.totals[_ALLOC_LISTED] = Z + W - Int32(1)
                    @inbounds p.totals[_ALLOC_TAKEN] = D
                end
                D = _sat(D, d)
            end
            x &= x - UInt32(1)
        end
        # bounds: w ≤ the words, the length of proceed_words
        @inbounds p.proceed_words[w] = go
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
status and writes nothing). Any other workgroup reads no word and skips the lane-scan
steps: the trip count comes from lane 1's first counter in buffer 1 (`_visit_steps`), the
same for every lane of the workgroup.
"""
@kernel function _alloc_compact!(c::_ScanCall{M}) where {M}
    lds = @localmem Int32 (M, 4, 2)
    g = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(c.p.gsz, g, t, prod(@groupsize()))
    _lane_reduce!(lds, c.p, c.f, c.args, g, t, _visit_words(c.p, g))
    @synchronize
    for k in 1:_visit_steps(lds, c.p.steps)
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k, Val(4))
        @synchronize
    end
    gz = @index(Group, Linear)
    tz = @index(Local, Linear)
    Kz = _visit_words(c.p, gz)
    if Kz > 0
        if _tile_matches(c.p, _lane_total(lds, c.p.steps, c.p.L, Val(4)), gz)
            _lane_compact!(c.p, c.f, c.args, lds, gz, tz, Kz)
        elseif tz == 1
            # bounds: totals has 7 entries
            @inbounds c.p.totals[_ALLOC_STATUS] = Int32(1)
        end
    end
end
