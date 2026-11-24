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
# buffers). The lanes: the fewest work items any of the three compiled scan kernels takes
# in a launch whose workgroup the backend picks (`_kernel_groupsize`), at most the
# capacity. KernelAbstractions' CPU backend runs the items of a workgroup one after another
# in one task, so there one lane walks the whole tile (`_scan_lanes`). The slots per lane:
# the fewest such that the tiles of the capacity fit one spine workgroup (`_scan_per_lane`),
# so the spine is a single pass.
#
# Index bounds of the `@inbounds` below: a slot `i` is ≤ `n` ≤ the capacity, the length of
# the input vectors and of `list`, `first` and `free`; a tile `g` is ≤ the tiles of the
# capacity, the columns of `sums`; a lane `t` is ≤ the workgroup size ≤ `M`, the first
# dimension of the workgroup memory, and `L` ≤ `M`; counter `j` ≤ 3 and buffer `b` ≤ 2;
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
`Int32`). [`allocation_scan!`](@ref) runs it; its results stay on the device:

- `list[1:m]`: the slots whose events proceed, in ascending order (`m` = `totals[4]`);
- `first[1:m]`: the daughters wanted before each listed event (its first daughter takes
  free slot `free[first[k] + 1]`);
- `free[1:f]`: the free slots in ascending order (`f` = `totals[3]`);
- `totals`: events wanted, daughters wanted, free slots, events that proceed, daughters
  allocated (`Int32`).

The workgroup is probed once here from the compiled scan kernels (`_kernel_groupsize`), and
every buffer is sized by `capacity`; a scan allocates nothing but what the backend's
launches allocate.
"""
struct AllocationScan{
        B, V <: AbstractVector{Int32}, S <: AbstractMatrix{Int32}, K1, K2, K3, M,
    }
    backend::B
    capacity::Int
    lanes::Int          # work items per workgroup
    per_lane::Int       # consecutive slots (or tile sums) per work item
    steps::Int          # steps of the scan across the lanes
    bound::Val{M}       # the rows of the workgroup memory, at least `lanes`
    sums::S             # (3, tiles): tile sums, then their exclusive prefixes
    totals::V
    list::V
    first::V
    free::V
    groupsize::V        # the work items per workgroup of the last launch
    reduce!::K1
    spine!::K2
    compact!::K3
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
    return AllocationScan(
        backend, Int(capacity), Int(L), K, _scan_steps(L), Val(Int(M)),
        z(3, cld(capacity, L * K)), z(5), z(capacity), z(capacity), z(capacity), z(1),
        _alloc_reduce!(backend), _alloc_spine!(backend), _alloc_compact!(backend)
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

"""
    allocation_scan!(a::AllocationScan, events, daughters, free; n = a.capacity)

Enqueue the allocation scan of slots `1:n` on `a`'s backend (no wait). `events[i]` and
`free[i]` (`Bool`) are true when slot `i` has an event or is free; `daughters[i]`
(`Int32`) is the number of daughters its event wants (ignored without an event, read as 0
when negative). The daughters wanted must sum to at most `typemax(Int32)`. The results are
in `a.list`, `a.first`, `a.free` and `a.totals` ([`AllocationScan`](@ref)). Other element
types throw an `ArgumentError`: the workgroup was probed for these.
"""
function allocation_scan!(
        a::AllocationScan, events::AbstractVector, daughters::AbstractVector,
        free::AbstractVector; n::Integer = a.capacity
    )
    (eltype(events) === Bool && eltype(free) === Bool && eltype(daughters) === Int32) ||
        throw(ArgumentError("events and free must hold Bool, daughters Int32"))
    0 <= n <= a.capacity ||
        throw(ArgumentError("n = $n is outside 0:$(a.capacity), the scan's capacity"))
    (length(events) >= n && length(daughters) >= n && length(free) >= n) ||
        throw(DimensionMismatch("events, daughters and free must hold n = $n slots"))
    L, K, M, gsz, n = a.lanes, a.per_lane, a.bound, a.groupsize, Int(n)
    tiles = cld(n, L * K)
    a.reduce!(
        a.sums, gsz, events, daughters, free, n, tiles, K, a.steps, L, M;
        ndrange = tiles * L, workgroupsize = L
    )
    a.spine!(
        a.sums, a.totals, gsz, tiles, K, a.steps, L, M; ndrange = L, workgroupsize = L
    )
    a.compact!(
        a.list, a.first, a.free, a.totals, a.sums, gsz, events, daughters, free, n, tiles,
        K, a.steps, L, M; ndrange = tiles * L, workgroupsize = L
    )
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

The fewest work items per workgroup that the backend picks for any of `a`'s three compiled
scan kernels, launched over `M` items (`a.bound`) with the workgroup left open: the
backend sizes it from the compiled kernel's own limit (on Metal each pipeline has its
own). The launches scan no slot (`n = 0`, no tile) and use the input element types that
[`allocation_scan!`](@ref) accepts, so they compile the kernels a scan launches.
"""
function _kernel_groupsize(a::AllocationScan)
    b, gsz, V = a.backend, a.groupsize, a.bound
    M = _bound(V)
    e, d = KernelAbstractions.zeros(b, Bool, 1), KernelAbstractions.zeros(b, Int32, 1)
    # n = 0 and no tile: no slot is read and no sum written; one lane's scan
    probe(f::F) where {F} = (fill!(gsz, Int32(0)); f(); Int(only(_host_copy(gsz))))
    w1 = probe(() -> a.reduce!(a.sums, gsz, e, d, e, 0, 0, 1, 0, 1, V; ndrange = M))
    w2 = probe(() -> a.spine!(a.sums, a.totals, gsz, 0, 1, 0, 1, V; ndrange = M))
    w3 = probe() do
        a.compact!(
            a.list, a.first, a.free, a.totals, a.sums, gsz, e, d, e, 0, 0, 1, 0, 1, V;
            ndrange = M
        )
    end
    return min(w1, w2, w3)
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
fit one spine workgroup of `L` lanes with `K` tile sums each: the smallest `K` with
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

# lane 1 of workgroup 1 records the workgroup size (probed by `_kernel_groupsize`)
@inline function _groupsize_set!(gsz, g, t, w)
    # bounds: gsz has one entry
    (g == 1 && t == 1) && (@inbounds gsz[1] = w % Int32)
    return nothing
end

# ---------------------------------------------------------------------------------------
# Reduce: the counter sums of each tile into `sums[:, g]`
#
# Lane 1, not lane `L`, writes the sums a workgroup ends with (`lds[L, :, b]`): a comparison
# that only the last lane can satisfy is one a device compiler may fold away when it
# mis-states the index range (AMDGPU.jl 2.8 drops lane 1024).

"""
Pass 1 of the allocation scan: workgroup `g` of `L` lanes sums the counters of tile `g`
into `sums[:, g]` (tiles ≤ `tiles` only).
"""
@kernel function _alloc_reduce!(
        sums, gsz, events, daughters, free, n, tiles, K, steps, L, ::Val{M}
    ) where {M}
    lds = @localmem Int32 (M, 3, 2)
    g = @index(Group, Linear)
    t = @index(Local, Linear)
    _groupsize_set!(gsz, g, t, prod(@groupsize()))
    _lane_reduce!(lds, events, daughters, free, g, t, K, n, L)
    @synchronize
    for k in 1:steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k)
        @synchronize
    end
    gz = @index(Group, Linear)
    tz = @index(Local, Linear)
    (tz == 1 && gz <= tiles) && _sum_set!(sums, gz, _lds_get(lds, L, _scan_buffer(steps)))
end

# ---------------------------------------------------------------------------------------
# Spine: the exclusive scan of the tile sums in one pass (`tiles ≤ L·K`)

@inline function _spine_reduce!(lds, sums, t, K, tiles, L)
    s = (Int32(0), Int32(0), Int32(0))
    for m in _lane_slots(1, t, K, tiles, L)
        s = _add3(s, _sum_get(sums, m))
    end
    _lds_set!(lds, t, 1, s)
    return nothing
end

@inline function _spine_store!(sums, lds, t, K, tiles, steps, L)
    run = _lane_prefix(lds, t, steps)
    for m in _lane_slots(1, t, K, tiles, L)
        v = _sum_get(sums, m)
        _sum_set!(sums, m, run)
        run = _add3(run, v)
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

"""
Pass 2 of the allocation scan, one workgroup of `L` lanes with `K` tile sums each: the
exclusive prefix of every tile sum (in place) and the totals.
"""
@kernel function _alloc_spine!(sums, totals, gsz, tiles, K, steps, L, ::Val{M}) where {M}
    lds = @localmem Int32 (M, 3, 2)
    t = @index(Local, Linear)
    _groupsize_set!(gsz, 1, t, prod(@groupsize()))
    _spine_reduce!(lds, sums, t, K, tiles, L)
    @synchronize
    for k in 1:steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k)
        @synchronize
    end
    tz = @index(Local, Linear)
    _spine_store!(sums, lds, tz, K, tiles, steps, L)
    tz == 1 && _totals_set!(totals, _lds_get(lds, L, _scan_buffer(steps)))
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
Pass 3 of the allocation scan: workgroup `g` of `L` lanes scans tile `g` from its prefix
`sums[:, g]` and writes the event list, the first daughter ranks and the free list.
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
    L > 1 && _lane_reduce!(lds, events, daughters, free, g, t, K, n, L)
    @synchronize
    for k in 1:steps
        tk = @index(Local, Linear)
        _lane_scan_step!(lds, tk, k)
        @synchronize
    end
    gz = @index(Group, Linear)
    tz = @index(Local, Linear)
    if gz <= tiles
        _lane_compact!(
            list, first, freel, totals,
            _add3(_sum_get(sums, gz), _lane_prefix(lds, tz, steps)),
            events, daughters, free, gz, tz, K, n, L
        )
    end
end
