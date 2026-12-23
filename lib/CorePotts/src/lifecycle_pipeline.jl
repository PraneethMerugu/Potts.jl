# The lifecycle pipeline: division, removal and kind transition through the allocation scan
# (`allocation_scan.jl`) and the site walk (`site_walk.jl`). Every checked MCS enqueues a
# fixed sequence of launches with no host decision on a device:
#
#   count     (the scan's tiles) `before`, `release` and the trigger of every slot; the
#             normalized event code per cell; the plane normal of each division (by
#             cell: a zero normal drops the division, a NaN or ±Inf one drops it and
#             fails the run, D-385); event and free bits; tile counts; the last
#             workgroup runs the spine, the scan's totals (on the CPU a round without
#             events ends here: the host reads `totals[1]`, host memory)
#   compact   the event list; daughter `k` takes the `k`-th free slot; the longest prefix
#             of the divisions that fits proceeds, the rest wait; a transitioning division
#             that waits is listed without a daughter and still transitions
#   boxes     the exact boxes of the listed cells (one pass over the lattice)
#   regions   (one workgroup) the event records (new kind, daughter kind, the count's
#             plane normal and the centroid) by list position; the region sizes and
#             their offsets. The longest prefix of the list whose regions add up to fewer
#             sites than the largest value of the site index type is walked; the other
#             events wait for the next checked round and are counted as deferred, as
#             divisions whose daughters do not fit
#   pass 1    the tracker deltas of the new owners, from the unmodified lattice
#   pass 2    the new owners; `owner_changed` at every moved site; the frozen mask at
#             every visited site (the standard rule)
#   rules     (only with a transition rule) per walked event of a valid round: the
#             transition's state rule (`transition!`), on the cell columns before the
#             round's writes
#   label     (four launches, only with `pieces` columns) the pieces and the largest
#             piece of every walked cell and its daughter, by connected-component
#             labeling of their sites (`site_walk.jl`); after the rules, which read the
#             pieces columns before the round
#   fold      per event: column copies, generation, serial, event log record and link
#             cleanup of the cell and its daughter, then the trackers
#   cells     per walked event: the kinds, `divide!` (after the fold: it reads the split's
#             trackers), the statistics; one lane advances the serial counter and the
#             log counter and folds the round's counts
#
# The regions cannot fold into the scan (count, compact): a region is the exact box
# of a cell whose event proceeds, so its size is known only after compaction has set the
# proceed bits and every workgroup of the box pass has added to the box, and the end of a
# launch is the only barrier across workgroups. So the box pass and the regions are two
# launches after compaction, eight in all (nine with the rules).
#
# The rules have their own launch so that every rule reads the state before the round's
# writes: a rule may read another cell's kind, generation and `birth` (`y[partner]`), and
# in the fold a lane writes a removed cell's volume and a daughter's generation and serial
# while another lane runs its rule. The end of the launch orders every rule before the
# first write. A daughter copies its cell's columns in the fold, after the rule.
#
# Compartment clusters (`st.cell.cluster`, `compartments.jl`) add launches over the slots:
#
#   trigger   before the count: `before`, `release` and the trigger of every slot, the
#             normalized event codes (a cluster division at a non-root is dropped), and
#             the cluster scratch reset
#   prepare   before the count: the live members of each cluster (`nlive`, so a dead root
#             that still names its cluster is not free), the members of each dividing
#             cluster as a linked list (`head`, `nxt`) and its non-removed members
#             (`nmem`); a live member whose root is dead sets the re-root flag
#   plane     before the count, at each root (a lone cell is one): the plane of its
#             division, a cluster's from the cluster's moments summed over its live
#             members, with the cluster centroid (`cc`); a zero or non-finite normal drops
#             the division as in the count (D-385). The count then lists each dividing
#             root with `nmem` daughters and each of its other non-removed members as an
#             event without a daughter (its own division yields to the cluster's; its
#             transition stays). A member of a cluster whose division was dropped there
#             (`head` of its root is set) drops its own division, as with a deferred
#             cluster division; any other member takes the plane of its own division
#   join      the walk's join: the events have record targets (`_lc_target`), as a member
#             takes one of its root's daughters
#   mark      after the cells, only when the flag is set (the CPU skips the launch): each
#   rewrite   live member of a cluster whose root died takes the lowest live member of
#             the dead root's kind, else the lowest live member, as its root; the cluster
#             volume and surface move to the new root's entries; a dead slot is its own
#             cluster
#
# A dividing cluster divides as a unit: the root's daughters are consecutive free slots;
# the root takes the first, which names the new cluster, and the other non-removed members
# take the next in increasing id order. A member's target hook runs once the walked prefix
# is known, and the cluster divides only when the root and every non-removed member are
# walked; otherwise no member divides (the root's division waits; a removed member still
# gives its sites to the medium, and a transition still runs). Each member's event hook
# reads the cluster's plane and centroid (the plane stage summed the cluster's moments over
# its live members, the removed ones too, and evaluated `cluster_normal` on them); the
# member's sites on the positive side of the plane through the cluster centroid go to its
# daughter. The daughter kind and `cluster_divide!`
# take the root's event (its rule); the member's transition takes its own. The walk keeps
# the cluster volume and surface by label in pass 1.
#
# Removal into a cell (`remove = RemoveTo(…)`, D-332 P1, P2, D-344): the count stores
# the destination of each removed cell (`dest`: `to`, if it names a live other cell, else 0
# for the medium). The event hook follows the chain of a removed cell through `dest` while
# the destination is also removed, at most 16 links (`_lc_resolve`); a cell left in a cycle
# or a longer chain gives its sites to the medium and is counted (`remove_unresolved`).
# The resolved destination is the record target of the cell's sites (`_lc_retire_target`):
# it keeps its kind, and the walk adds the sites to its trackers. The hook also evaluates
# the rule's update values (`value!`, from the state before the round); the join applies
# them to the destination in increasing cell number (`add!`), after it recenters the
# destination's moments. A destination with its own event (a division or a transition) is
# held: in this round its event is declined (no daughter, no kind change, no rule, no
# statistics), and a second round in the same MCS (`phase = 2`) replays the held events
# alone (`_lc_replay!`: no trigger or `before`; `release` runs again, as the first round's
# removals free slots the second round's daughters can take), so the division plane reads
# the joined sites and moments. A cluster division is held whole through its root. A
# model with `pieces` columns is refused (the labeling covers the walked cells, not a
# destination).
#
# A quiet device MCS runs the same launches; their work items return at once. The
# statistics accumulate on the device (`dv.acc`) and are folded at the host read
# points (`_fold_lifecycle!`). A round whose scan or walk status is set changes
# nothing after the failing stage and is counted; the host throws at the next read point.
#
# Index bounds of the `@inbounds` below: a cell id (`c`, `d`, a link partner `b`) is ≤ the
# capacity, the length of every cell column and of `events`; a list position `k` is ≤ the
# listed events ≤ the capacity, the columns of the event records; a site `i` is ≤ the
# sites, the length of the frozen mask; `acc` has `_NACC` entries, `mcnt` 3, `mask`
# 4, the scan's totals 7 and the walk's `wtot` 3; `next` (the serial counter), the log's
# `next` and the re-root `flag` have 1; a cluster label is a cell id. The cluster scratch
# (`_lc_cluster_bufs`): `nlive`, `nmem`, `head`, `nxt`, `root_a`, `root_b` and `ok` have
# the capacity (by cell or label), `bias`, `tgt` and `ser` the capacity too (by list
# position), `cc` N rows by the capacity (by cell, as the records' `plane`), and `flag`
# 1. The retirement scratch (`_lc_retire_bufs`): `dest` and `held`
# (by cell), `tgt` and the update values `vals` (by list position) have the capacity.

# device accumulators (`dv.acc`, cumulative Int32; the host folds the differences,
# `_fold_lifecycle!`)
const _ACC_DIVISIONS = 1
const _ACC_REMOVALS = 2
const _ACC_TRANSITIONS = 3
const _ACC_DEFERRED = 4
const _ACC_EMPTY = 5
const _ACC_NOCLUSTER = 6            # EVENT_DIVIDE_CLUSTER without cluster state (an error)
# `transitioning` on an event other than a division (an error)
const _ACC_BADTRANS = 7
# the rounds whose scan or walk status was set, and the events that wait because their
# regions do not fit (also in the deferred count)
const _ACC_INVALID = 8
const _ACC_REGIONS = 9
# divisions in a state without the moment trackers (an error, thrown on the host)
const _ACC_NOMOMENTS = 10
# event log records past the end of the log (lost; `stats.lifecycle.log_lost`)
const _ACC_LOG_LOST = 11
# removed cells whose destination chain (`RemoveTo`) did not end within `_RETIRE_LINKS`
# links: their sites went to the medium (`stats.lifecycle.remove_unresolved`)
const _ACC_UNRESOLVED = 12
# `CreateCells`: the cells created, the sites skipped (their owner was in an event), the
# creations without a site (not born) and those without a free slot
const _ACC_CREATED = 13
const _ACC_CREATE_SKIPPED = 14
const _ACC_CREATE_EMPTY = 15
const _ACC_CREATE_DEFERRED = 16
# divisions skipped because their plane's normal was the zero vector (D-385;
# `stats.lifecycle.zero_normal_skips`), and those whose normal had a NaN or ±Inf component
# (an error, thrown on the host: `DivisionNormalError`)
const _ACC_ZERO_NORMAL = 17
const _ACC_BAD_NORMAL = 18
const _NACC = 18

# the longest destination chain of a removed cell (D-332 P1: four pointer-doubling steps)
const _RETIRE_LINKS = 16

# The event log (D-350): an `Int64` matrix of `_LOG_FIELDS` rows by record. The kind of a
# record is its event (only divisions are logged now); a zero `daughter` is a free row or a
# hole (a daughter allocated but not walked: its serial is never used).
const _LOG_KIND = 1
const _LOG_MCS = 2
const _LOG_PARENT = 3
const _LOG_DAUGHTER = 4
const _LOG_FIELDS = 4
const _LOG_DIVISION = Int64(1)
const _LogRecord = @NamedTuple{kind::Int64, mcs::Int64, parent::Int64, daughter::Int64}

# Cell columns that the lifecycle maintains itself (never copied from parent to daughter)
const _LIFECYCLE_OWNED = (
    :volume, :surface, :anchor, :m1, :m2, :generation, :birth, :cluster,
    :cluster_volume, :cluster_surface, :euler, :euler_full, :pieces,
    :largest_piece, :pieces_full, :largest_piece_full,
)

# `before` (`Lifecycle.before`, or `nothing`) runs for cell `c` first, in the same work
# item: the trigger of `c` reads only `c`'s own values of what it writes (its contract), so
# no barrier is needed between them (D-101)
@inline _before!(::Nothing, c, st, p, ctx, key, mcs) = nothing
@inline function _before!(f::F, c, st, p, ctx, key, mcs) where {F}
    c <= ncells(st) && f(st, p, ctx, key, mcs, c % Int32)
    return nothing
end

# Cell serials (D-066 item 3; `Lifecycle`): the `k`-th daughter (0-based `k`, in the
# allocation order) takes serial `next + k`. `births` is `nothing` without a `birth`
# column.
@inline _birth!(::Nothing, d, k) = nothing
@inline function _birth!(b, d, k)
    # `next` has one entry; d is a free slot
    @inbounds b.col[d] = b.next[1] + k % eltype(b.next)
    return nothing
end
function _births(st)
    if haskey(st.cell, :birth) && haskey(st.model, NEXT_BIRTH)
        return (; col = st.cell.birth, next = getfield(st.model, NEXT_BIRTH))
    else
        return nothing
    end
end

"""The event log of a state with cell serials (`_births`), else `nothing`: `rows`, the
records (`_LOG_FIELDS` by `n`, zero when free), and `next`, the rows the log has passed
since the host last drained it (`_drain_log!`)."""
function _lc_log(z, st, n)
    _births(st) === nothing && return nothing
    return (; rows = z(Int64, _LOG_FIELDS, n), next = z(Int64, 1))
end

# The record of a daughter (D-350): the daughter with serial offset `s` (0-based) writes
# row `next + s + 1`, which no other daughter of the round takes, so no atomic is needed.
# A row past the log is lost and counted. The host drains the log before a round can fill
# it (`_lc_log_bound!`), so a loss means the contract `taken ≤ E` broke.
@inline _lc_log!(::Nothing, b, acc, mcs, c, d, s) = nothing
@inline function _lc_log!(log, b, acc, mcs, c, d, s)
    # bounds: `next` has 1 entry
    j = @inbounds(log.next[1]) + Int64(s) + Int64(1)
    if j <= size(log.rows, 2)
        # bounds: s ≥ 0 and next ≥ 0, so 1 ≤ j ≤ the records (checked); the rows are
        # `_LOG_FIELDS`; c and d are cell ids ≤ the capacity, the length of `birth`
        @inbounds log.rows[_LOG_KIND, j] = _LOG_DIVISION
        @inbounds log.rows[_LOG_MCS, j] = Int64(mcs)
        @inbounds log.rows[_LOG_PARENT, j] = b.col[c]
        @inbounds log.rows[_LOG_DAUGHTER, j] = b.col[d]
    else
        Atomix.@atomic acc[_ACC_LOG_LOST] += Int32(1)
    end
    return nothing
end

# the event code `ev` with the rule bits of the raw trigger value `raw` (a ruled lifecycle)
@inline _with_rule(::Val{false}, ev, raw) = ev
@inline _with_rule(::Val{true}, ev, raw) = ev | ((raw >> _RULE_SHIFT) << _RULE_SHIFT)

# Single-cell views of a cluster's moments for `cluster_normal` (index-free reads)
struct _OneValue{T}
    v::T
end
@inline Base.getindex(a::_OneValue, c) = a.v
struct _OneColumn{V}
    v::V
end
# bounds: a.v is one cell's column (anchor, m1 or m2); d runs over that column's rows
@inline Base.getindex(a::_OneColumn, d, c) = @inbounds a.v[d]

# state `st` with the cell columns `cell` (the cluster plane's view of the state)
@inline _with_cell(st::CPMState, cell) =
    CPMState(st.ownership, cell, st.site, st.model, st.history)

# `_copy_column!` mapped over the columns: a functor, not a per-call closure
struct _CopyColumn{C, D}
    c::C
    d::D
end
@inline (f::_CopyColumn)(a) = _copy_column!(a, f.c, f.d)
@inline function _copy_column!(a::AbstractVector, c, d)
    # bounds: c, d ≤ cap = length(a)
    @inbounds a[d] = a[c]
    return nothing
end
@inline function _copy_column!(a::AbstractArray, c, d)
    n = length(a) ÷ size(a, ndims(a))               # entries per cell
    for k in 1:n
        # bounds: n entries per cell and c, d ≤ cap cells: both ranges are in a
        @inbounds a[(d - 1) * n + k] = a[(c - 1) * n + k]
    end
    return nothing
end

# The built-in planes compute in the state's float type, on the host and on a device (the
# pipeline compiles every plane of the model, also those of rules that never fire: a
# `Float64` default must not reach Metal)
_plane(::AlongMinorAxis, ::Type{T}) where {T} = AlongMinorAxis{T}()
_plane(::AlongMajorAxis, ::Type{T}) where {T} = AlongMajorAxis{T}()
_plane(::RandomPlane, ::Type{T}) where {T} = RandomPlane{T}()
_plane(s::SidedPlane, ::Type{T}) where {T} = SidedPlane(_plane(s.normal, T), s.side)
_plane(normal, ::Type) = normal

"""The standard-rule refresh of the frozen mask, `(; frozen, kinds)`, when the mask follows
the state by frozen kinds; else `nothing`."""
function _lc_refresh(sys, m)
    kinds = frozen_kinds(sys)
    (m isa MaskMobility && kinds !== nothing) || return nothing
    return (; m.frozen, kinds)
end

"""
The pipeline of a lifecycle: the allocation scan and the site walk over the state, the
event records, the cells kernel, the device statistics and their host fold buffers (the
fields `dv`, `acc`, `acc_seen`, `mask` and `mask_seen` are read by `_fold_lifecycle!`).
`items` bounds the items of a round's walk (`SiteWalk`; tests pass smaller
bounds).

The event log (`log`, D-350; `nothing` without cell serials) has `log_rows` records
(default twice the capacity). `logbound` bounds the rows written since the last drain,
`logh` is the host copy a drain reads into, and `records` holds the drained records.

The stages' arguments are converted once and follow the integrator (`sync_launch!`):
`launch` holds the objects they were converted from, the integrator's `(; st, ctx, key,
lc, refresh)` and `dv`, and `task` the task that converted them. A reconversion binds
the scan, the walk and `args` again to the integrator's objects and the pipeline's own
buffers (`scan`, `walk`, `events`, `rec`, `dv`).
"""
mutable struct LifecyclePipeline{S, W, H, A, K, X, Q, C, DV, E, R, G, L}
    scan::S
    walk::W
    const hooks::H
    args::A             # every argument but `p` and `mcs`, converted once
    const cells!::K
    const rules!::X     # the transition rules (`nothing` without a rule)
    const slots!::Q     # the launches over the slots of a model with clusters
    const create!::C    # the creation stages (`lifecycle_create.jl`), or nothing
    const items::Int    # work items of the cells kernel (the walk's grid)
    const dv::DV
    const events::E     # the normalized event code per cell
    const rec::R        # the event records by list position
    const log::G        # the event log (device), or nothing
    logbound::Int       # rows of the log written since the last drain, at most
    const logh::Matrix{Int64}
    const records::Vector{_LogRecord}
    launch::L
    task::Task
    const acc::Vector{Int32}
    const acc_seen::Vector{Int32}
    const mask::Vector{Int64}
    const mask_seen::Vector{Int64}
    const flagh::Vector{Int32}
    capacity_warned::Bool   # the capacity warning of this run was given (`reinit!` resets)
end

function LifecyclePipeline(
        backend, st, lc::Lifecycle, p, ctx, key, refresh; items = nothing,
        log_rows = nothing
    )
    N = ndims(ctx.lattice)
    cap = length(st.cell.kind)
    T = Exec.default_float(backend)
    z(E, dims...) = KernelAbstractions.zeros(backend, E, dims...)
    nsite = length(st.ownership)
    dv = (;
        acc = z(Int32, _NACC), mask = z(Int64, 4),
        mcnt = _sum_zeros(backend, site_index_type(nsite), 3),
    )
    _lcc_check(lc.create, st)
    lc.remove === nothing || isempty(_lc_pieces(st.cell)) || throw(
        ArgumentError(
            "lifecycle: a `RemoveTo` (`@remove … sites => ref`) cannot keep the `pieces` \
            trackers: the site walk labels only destinations that are themselves walked"
        )
    )
    rec = (;
        kn = z(Int32, cap), kd = z(Int32, cap), removed = z(Bool, cap),
        normal = z(T, N, cap), center = z(T, N, cap), plane = z(T, N, cap),
        cl = _lc_cluster_bufs(z, st, T, N, cap),
        rt = _lc_retire_bufs(z, st, lc.remove, cap),
        cr = _lcc_bufs(z, lc.create, T, N, cap),
    )
    events = z(Int32, cap)
    L = log_rows === nothing ? 2 * cap : Int(log_rows)
    log = _lc_log(z, st, L)
    o = (; st, ctx, key, lc, refresh)
    host = _lc_host(o, events, rec, dv, log)
    # The probes launch with the argument types of the rounds, so the kernels they compile
    # are the rounds': the scan's and the walk's results are empty stand-ins of their
    # types until both are built (kept alive here: converted arguments hold no reference)
    stand = _lc_probe_args(backend, nsite)
    a0 = _with_round(
        _launch_args(_groupsize_probe!(backend), merge(host, stand)),
        _lc_round(rec.rt, p, 0, 1)
    )
    hooks = _lc_hooks(rec.cl, rec.rt)
    scan, walk = GC.@preserve stand begin
        scan = AllocationScan(
            backend, cap; producer = (_lc_count, a0), compact = _lc_listed
        )
        walk = SiteWalk(
            scan, ctx.lattice, st.ownership, st.cell.kind, _lc_trackers(st, ctx, lc);
            rule = (_lc_record, _lc_owner, a0), hooks, items
        )
        scan, walk
    end
    args = allocation_args(scan, merge(host, _lc_scan_args(scan, walk)))
    cells! = _lc_cells!(backend, walk.lanes)
    return LifecyclePipeline(
        scan, walk, hooks, args, cells!,
        _lc_rules_kernel(backend, walk.lanes, lc.transition!),
        _lc_slots!(backend, walk.lanes), _lcc_kernel(backend, lc.create),
        walk.chunks * walk.lanes, dv, events, rec, log, 0,
        zeros(Int64, _LOG_FIELDS, log === nothing ? 0 : L), _LogRecord[],
        merge(o, (; dv)), current_task(), zeros(Int32, _NACC),
        zeros(Int32, _NACC), zeros(Int64, 4), zeros(Int64, 4), zeros(Int32, 1), false
    )
end

"""The walk's hooks: with clusters also the record targets (`_lc_target`); with a
`RemoveTo` the record targets of the removed cells and the holds (`_lc_retire_target`)
and the join (`_lc_join!`)."""
function _lc_hooks(::Nothing, ::Nothing)
    return WalkHooks(; event = _lc_event!, site = _lc_site!, fold = _lc_fold!)
end
function _lc_hooks(cl, ::Nothing)
    return WalkHooks(;
        event = _lc_event!, site = _lc_site!, fold = _lc_fold!, target = _lc_target
    )
end
function _lc_hooks(cl, rt)
    return WalkHooks(;
        event = _lc_event!, site = _lc_site!, fold = _lc_fold!,
        target = _lc_retire_target, join = _lc_join!
    )
end

"""The per-round arguments: `p` and `mcs`; with a `RemoveTo` also the round of the MCS
(`phase`: 1, or 2 for the held events, `_run_pipeline!`)."""
_lc_round(::Nothing, p, mcs, phase) = (; p, mcs = Int(mcs))
_lc_round(rt, p, mcs, phase) = (; p, mcs = Int(mcs), phase = Int32(phase))

"""
The scratch of a `RemoveTo` (else `nothing`): by cell, `dest`, the destination the count
gives a removed cell (0: the medium), and `held`, whether the cell's event waits for the
second round of the MCS (it receives the sites of a removed cell and transitions or
divides); by list position, `tgt`, the event's record target, and `vals`, the
increments of the updates, one buffer per written column with its element type.
"""
_lc_retire_bufs(z, st, ::Nothing, cap) = nothing
function _lc_retire_bufs(z, st, r::RemoveTo, cap)
    cols = r.columns
    for k in cols
        haskey(st.cell, k) || throw(
            ArgumentError(
                "lifecycle: the `RemoveTo` updates name the cell column `$k`, which the \
                state does not hold"
            )
        )
    end
    vals = NamedTuple{cols}(map(k -> z(eltype(getfield(st.cell, k)), cap), cols))
    return (; dest = z(Int32, cap), held = z(Int32, cap), tgt = z(Int32, cap), vals)
end

"""The `RemoveTo` arguments: the scratch and the hooks."""
_lc_retire_args(::Nothing, ::Nothing) = nothing
_lc_retire_args(b, r::RemoveTo) = (; b, to = r.to, value! = r.value!, add! = r.add!)

"""
The cluster scratch of a model with clusters (else `nothing`), by cell: `nlive`, the live
members of each cluster; `nmem`, the non-removed members of each dividing cluster; `head`
and `nxt`, the members of each dividing cluster as a linked list (0 ends it); `root_a`
and `root_b`, a re-rooted cluster's lowest live member of the dead root's kind and of any
kind; `ok`, whether a live cell's root is live. By list position: `bias`, the offset of
the member's centroid along the cluster plane; `tgt`, the event's target (0 for none);
`ser`, its daughter's serial offset. By root: `cc`, the centroid of a dividing cluster
(`N` rows). `flag[1]`: a root died this round (the re-root runs).
"""
function _lc_cluster_bufs(z, st, T, N, cap)
    _has_clusters(st) || return nothing
    return (;
        nlive = z(Int32, cap), nmem = z(Int32, cap), head = z(Int32, cap),
        nxt = z(Int32, cap), root_a = z(Int32, cap), root_b = z(Int32, cap),
        ok = z(Bool, cap), bias = z(T, cap), tgt = z(Int32, cap), ser = z(Int32, cap),
        cc = z(T, N, cap), flag = z(Int32, 1),
    )
end

"""The host form of every stage argument but the scan's and the walk's results and `p`
and `mcs`: the integrator's objects `o = (; st, ctx, key, lc, refresh)`, the event codes,
the records, the device statistics and the event log."""
function _lc_host(o, events, rec, dv, log)
    st, lc = o.st, o.lc
    names = keys(st.cell)
    cols = values(NamedTuple{_lc_names(_lc_copied, names)}(st.cell))
    links = values(NamedTuple{_lc_names(_is_adjacency, names)}(st.cell))
    return (;
        st, o.ctx, o.key, lat = o.ctx.lattice, events, rec, dv,
        before = lc.before, release = lc.release, trigger = lc.trigger, kind = lc.kind,
        daughter_kind = lc.daughter_kind, normal = _plane(lc.normal, eltype(rec.normal)),
        divide! = lc.divide!, transition! = lc.transition!,
        owner_changed = lc.owner_changed, ruled = lc.rules, cols,
        moments = Val(haskey(st.cell, :m1)),
        links, births = _births(st), log, o.refresh,
        cl = _lc_cluster_args(rec.cl, lc, rec, st, o.ctx),
        rt = _lc_retire_args(rec.rt, lc.remove),
        cr = _lcc_args(rec.cr, lc.create),
    )
end

# a cell column that a daughter copies from its parent
function _lc_copied(k::Symbol)
    return !(k in _LIFECYCLE_OWNED) && !_is_link_data(k) && !_is_scratch_column(k)
end

# The names of `names` that satisfy `keep`, in order. Not specialized on the names: the
# selection is compiled once, and not for every model's columns.
function _lc_names(keep::F, @nospecialize(names::Tuple)) where {F}
    kept = Symbol[]
    for k in names
        keep(k::Symbol) && push!(kept, k)
    end
    return Tuple(kept)
end

"""The cluster arguments: the scratch, `cluster_normal`, `cluster_divide!` and the
cluster columns the lifecycle keeps (`_lc_cluster_columns`)."""
_lc_cluster_args(::Nothing, lc, rec, st, ctx) = nothing
function _lc_cluster_args(b, lc, rec, st, ctx)
    cols = _lc_cluster_columns(st, ctx)
    return (;
        b, cnormal = _plane(lc.cluster_normal, eltype(rec.normal)),
        divide! = lc.cluster_divide!, vol = cols.volume, surf = cols.surface,
    )
end

"""The cluster columns the lifecycle keeps: `volume`, the cluster volume
when the state has one; `surface` and `relation`, the cluster surface and `ctx.surface`
when both exist; each `nothing` otherwise."""
function _lc_cluster_columns(st, ctx)
    cell = st.cell
    volume = haskey(cell, :cluster_volume) ? cell.cluster_volume : nothing
    s = haskey(cell, :cluster_surface) && haskey(ctx, :surface)
    return (;
        volume, surface = s ? cell.cluster_surface : nothing,
        relation = s ? ctx.surface : nothing,
    )
end

"""The trackers the walk keeps (`SiteWalk`); `lc`: the lifecycle whose declared site sums
and minima it keeps (`nothing`: none)."""
function _lc_trackers(st, ctx, lc = nothing)
    t = (;
        st.cell.volume, _lc_moments(st.cell)...,
        contacts = _lc_contacts(st, ctx), sums = _lc_sums(lc, st),
        mins = _lc_mins(lc, st), pieces = _lc_pieces(st.cell), _lc_euler(st.cell)...,
    )
    _has_clusters(st) || return t
    clusters = merge((; label = st.cell.cluster), _lc_cluster_columns(st, ctx))
    return merge(t, (; clusters))
end

_lc_sums(::Nothing, st) = ()
_lc_sums(lc::Lifecycle, st) = _declared_sums(lc, st)
_lc_mins(::Nothing, st) = ()
_lc_mins(lc::Lifecycle, st) = _declared_mins(lc, st)

# the moment columns (`anchor`, `m1`, `m2`), all or none
_lc_moments(cell) = haskey(cell, :m1) ? (; cell.anchor, cell.m1, cell.m2) : (;)

# the Euler columns present (`euler`, `euler_full`)
function _lc_euler(cell)
    face = haskey(cell, :euler) ? (; cell.euler) : (;)
    full = haskey(cell, :euler_full) ? (; cell.euler_full) : (;)
    return merge(face, full)
end

# The identity check of the stages' arguments (`_launch_holds`), before each MCS. `o` is
# the integrator's `(; st, ctx, key, lc, refresh)`. In a run in one task the objects stay
# the same, so the arguments are converted once.
function sync_launch!(D::LifecyclePipeline, o)
    _launch_holds(D.launch, D.task, merge(o, (; D.dv))) ||
        Base.invokelatest(_relaunch!, D, o)
    return nothing
end
function _relaunch!(D::LifecyclePipeline, o)
    host = _lc_host(o, D.events, D.rec, D.dv, D.log)
    scan = _reconvert(D.scan)
    st = o.st
    walk = _reconvert(
        D.walk, scan, o.ctx.lattice, st.ownership, st.cell.kind,
        _lc_trackers(st, o.ctx, o.lc)
    )
    full = merge(host, _lc_scan_args(scan, walk))
    # three launches, each argument no larger than one a round launches
    backend = scan.backend
    _handoff!(backend, full)
    _handoff!(backend, _alloc_host(scan))
    _handoff!(backend, walk.buffers)
    D.scan, D.walk = scan, walk
    D.args = allocation_args(scan, full)
    D.launch = merge(o, (; D.dv))
    D.task = current_task()
    return nothing
end
# a deep copy converts again, its scan and walk too, at its first round (see
# `_never_current`)
Base.deepcopy_internal(D::LifecyclePipeline, d::IdDict) = _deepcopy_unconverted(D, d)

"""The scan's and the walk's results that the hooks read."""
function _lc_scan_args(scan, walk)
    return (;
        list = scan.list, first = scan.first, free = scan.free, stotals = scan.totals,
        proceed = scan.proceed_words, wtot = walk.buffers.wtot,
        event_of = walk.buffers.event_of,
    )
end

"""
Stand-ins of `_lc_scan_args` for the probes of a pipeline over `nsite` sites, before its
scan and its walk are built: empty buffers of the same types (no event, no tile), so a
probe compiles a kernel for the argument types of the rounds. Keep the result alive while
arguments converted from it are used.
"""
function _lc_probe_args(backend, nsite)
    z(E, n) = KernelAbstractions.zeros(backend, E, n)
    wtot = z(site_index_type(nsite), _WALK_TOTALS)
    return _lc_scan_args(
        _alloc_params(backend, 1, 1, 1), (; buffers = (; wtot, event_of = z(Int32, 1)))
    )
end

"""The pieces columns the walk keeps by labeling: `pieces` and `largest_piece` (face
adjacency), `pieces_full` and `largest_piece_full` (full adjacency), those present."""
function _lc_pieces(cell)
    face = if haskey(cell, :pieces)
        ((; count = cell.pieces, largest = cell.largest_piece, adj = Val(false)),)
    else
        ()
    end
    full = if haskey(cell, :pieces_full)
        ((; count = cell.pieces_full, largest = cell.largest_piece_full, adj = Val(true)),)
    else
        ()
    end
    return (face..., full...)
end

"""The contact counts the walk keeps: the surface over `ctx.surface` (no kind mask: every
other owner counts, as in the sweep) and the counts of `ctx.contact_counts` (kinds 0 to
63, as in the sweep; each pair counts once, so over the relation without its weights)."""
function _lc_contacts(st, ctx)
    surface = if haskey(st.cell, :surface) && haskey(ctx, :surface)
        ((; count = st.cell.surface, relation = ctx.surface, mask = nothing),)
    else
        ()
    end
    cc = _contact_counts(ctx)
    counts = if cc === nothing
        ()
    else
        map(
            (x, col) -> (; count = col, relation = _pairs(x.relation), x.mask), cc.counts,
            _count_columns(st, cc)
        )
    end
    return (surface..., counts...)
end

function Base.show(io::IO, D::LifecyclePipeline)
    return print(io, "LifecyclePipeline(", D.scan, ", ", D.walk, ")")
end

# ---------------------------------------------------------------------------------------
# Host orchestration (enqueue only)

"""
Enqueue the pipeline of MCS `mcs` (an MCS the lifecycle does not check runs `before`
alone). Returns the number of launches. The count is the round's probe: the host waits
for it (its last workgroup runs the spine) and reads the event count (`_events_on`,
counted in `stats`), and a round without events ends there, with the re-root only when a
cluster root died (a second read of 4 bytes). An event round enqueues the re-root, whose
work items return at once when no root died.

With a `RemoveTo`, an event round is followed by a second round of the same MCS (`phase`
2): its count lists only the held events, those of the cells that received the sites of
a removed cell and transition or divide (D-332 P1, D-344), and reads no trigger. It runs
`release` again: the first round's removals free slots that its daughters can take. Its
probe is one more read on an event round; a quiet MCS reads one count, as before.
"""
function _run_pipeline!(
        D::LifecyclePipeline, lc::Lifecycle, st, p, ctx, key, mcs, backend, stats
    )
    mcs % lc.every != 0 && return _run_before(lc.before, st, p, ctx, key, mcs, backend)
    n, ev = _lc_run_round!(D, p, mcs, 1, backend, stats)
    if ev && D.rec.rt !== nothing
        n += first(_lc_run_round!(D, p, mcs, 2, backend, stats))
    end
    # the creations (`CreateCells`), their own round after the events (D-332 P1, D-345)
    a = _with_round(D.args, _lc_round(D.rec.rt, p, mcs, 1))
    return n + _lcc_apply!(D.create!, D, a, backend)
end

"""Enqueue round `phase` of MCS `mcs` (`_run_pipeline!`). Returns the number of launches
and whether the round had an event."""
function _lc_run_round!(D::LifecyclePipeline, p, mcs, phase, backend, stats)
    a = _with_round(D.args, _lc_round(D.rec.rt, p, mcs, phase))
    n = _lc_prepare!(D, a, a.cl)
    allocation_count!(D.scan, _lc_count, a)
    n += 1
    # the creation triggers read the state before the round, after `before`
    phase == 1 && (n += _lcc_trigger!(D.create!, a))
    _events_on(stats, backend, D) ||
        return (n + _lc_quiet_reroot!(D, a, a.cl, stats), false)
    _lc_log_bound!(D.log, D, stats)
    _alloc_compact_launch!(D.scan, _lc_listed, a)
    # the walk's launches as `site_walk!` makes them, with the rules between pass 2 and
    # the labeling; its check that the hooks' targets match the walk's holds by
    # construction (the constructor builds `walk` with `hooks`). The rules run before
    # the labeling: the labeling writes the pieces columns of the walked cells and
    # their daughters, and a rule reads every cell column, the pieces too, as it was
    # before the round.
    # The labeling reads only the ownership pass 2 wrote, which no rule writes.
    w, h = D.walk, D.hooks
    _walk_regions_launch!(w, h, a)
    _walk_pass1_launch!(w, _lc_record, _lc_owner, a)
    _walk_pass2_launch!(w, _lc_record, _lc_owner, a, h)
    n += _lc_rules_launch!(D.rules!, a, D.items)
    _walk_label_launch!(w, h, a)
    _walk_fold_launch!(w, h, a)
    _walk_join_launch!(w, h, a)
    D.cells!(a, D.items; ndrange = D.items)
    n += 7 + _walk_targets(h) + _walk_label_launches(w)
    return (n + _lc_reroot!(D, a, a.cl), true)
end

# The rules launch (`_lc_rules!`): only for a lifecycle with a transition rule, chosen by
# the rule's type
_lc_rules_kernel(backend, lanes, ::typeof(no_transition_rule)) = nothing
_lc_rules_kernel(backend, lanes, f) = _lc_rules!(backend, lanes)
_lc_rules_launch!(::Nothing, a, items) = 0
function _lc_rules_launch!(k, a, items)
    k(a, items; ndrange = items)
    return 1
end

# The cluster launches before the count (`trigger`, `prepare`) and after the cells (`mark`,
# `rewrite`: their work items return at once when no root died)
_lc_prepare!(D, a, ::Nothing) = 0
function _lc_prepare!(D, a, cl)
    D.slots!(a, _LcTrigger(), D.items; ndrange = D.items)
    D.slots!(a, _LcPrepare(), D.items; ndrange = D.items)
    D.slots!(a, _LcPlane(), D.items; ndrange = D.items)
    return 3
end
_lc_reroot!(D, a, ::Nothing) = 0
function _lc_reroot!(D, a, cl)
    D.slots!(a, _LcMark(), D.items; ndrange = D.items)
    D.slots!(a, _LcRewrite(), D.items; ndrange = D.items)
    return 2
end
# a round without events: the probe has waited for the prepare stage, the only writer of
# the re-root flag in such a round, so a read of 4 bytes tells whether a root died
_lc_quiet_reroot!(D, a, ::Nothing, stats) = 0
function _lc_quiet_reroot!(D, a, cl, stats)
    # the flag as allocated (`D.rec.cl`); `cl.b` is its form converted for the kernels
    counted_copy!(stats, D.flagh, 1, D.rec.cl.flag, 1, 1)
    # bounds: the host flag has 1 entry
    return @inbounds(D.flagh[1]) == 0 ? 0 : _lc_reroot!(D, a, cl)
end

"""
    _scan_events(stats, backend, scan, flagh) -> Bool

The probe of a pipeline round: wait for the work enqueued so far, then read the event
count of `scan`'s last count (its spine's totals) into host vector `flagh` (4 bytes; the
wait and the read counted in `stats`, neither on the CPU, where the totals are host
memory). Whether the round has an event.
"""
function _scan_events(stats, backend, scan, flagh)
    sync!(stats, backend)
    counted_copy!(stats, flagh, 1, scan.totals, _ALLOC_EVENTS, 1)
    # bounds: the host flag has 1 entry
    return @inbounds(flagh[1]) != 0
end

"""
The host bound of the event log before an event round, after its probe: the rows the round
can write are at most its events `E` (`flagh[1]`), since its daughters are (the contract
`taken ≤ E` of the allocation scan's producers, `_lc_count`). When the bound would pass
the log's length, the log is drained first (`_drain_log!`; the probe has waited for the
device). No round of at most `size(rows, 2)` events loses a record, and a quiet round reads
nothing more.
"""
_lc_log_bound!(::Nothing, D, stats) = nothing
function _lc_log_bound!(log, D, stats)
    # bounds: the host flag has 1 entry
    E = Int(@inbounds D.flagh[1])
    D.logbound + E > size(log.rows, 2) && _drain_log!(D, stats)
    D.logbound += E
    return nothing
end

"""
    _drain_log!(D::LifecyclePipeline, stats; keep = true)

Read the event log's rows written since the last drain to the host (one transfer of
`32 × logbound` bytes on a device, counted in `stats`; it waits for the device), append
its records to `D.records`, and zero those rows and the log counter. With `keep = false`
(`reinit!`), the rows are zeroed without a read. Nothing when the log is empty or absent.
Called at the host read points (`_fold_all!`, the end of a run, `PottsSolution`) and
before a round that could fill the log (`_lc_log_bound!`), never on a quiet round.
"""
function _drain_log!(D::LifecyclePipeline, stats; keep::Bool = true)
    log = D.log
    (log === nothing || D.logbound == 0) && return nothing
    n = min(D.logbound, size(log.rows, 2))
    if keep
        h = D.logh
        counted_copy!(stats, h, 1, log.rows, 1, _LOG_FIELDS * n)
        for j in 1:n
            h[_LOG_DAUGHTER, j] == 0 && continue
            push!(
                D.records, (;
                    kind = h[_LOG_KIND, j], mcs = h[_LOG_MCS, j],
                    parent = h[_LOG_PARENT, j], daughter = h[_LOG_DAUGHTER, j],
                )
            )
        end
    end
    fill!(view(log.rows, :, 1:n), zero(Int64))
    fill!(log.next, zero(Int64))
    D.logbound = 0
    return nothing
end

"""Whether a division was dropped for its normal (zero, or NaN or ±Inf) since the last
fold: the accumulators against their folded values (host memory on the CPU, the only
caller)."""
function _lc_plane_dropped(D::LifecyclePipeline)
    acc, seen = D.dv.acc, D.acc_seen
    # bounds: both have `_NACC` entries
    return (@inbounds(acc[_ACC_ZERO_NORMAL]) != @inbounds(seen[_ACC_ZERO_NORMAL])) |
        (@inbounds(acc[_ACC_BAD_NORMAL]) != @inbounds(seen[_ACC_BAD_NORMAL]))
end

"""Whether the last checked round had an event (`_scan_events`)."""
function _events_on(stats, backend, D::LifecyclePipeline)
    return _scan_events(stats, backend, D.scan, D.flagh)
end

"""
Enqueue the lifecycle of MCS `mcs` through its pipeline (`_run_pipeline!`). `refresh` is
`nothing` or `(frozen, kinds)` of a standard-rule frozen mask; `stats` counts the pipeline
probe's wait and read. Returns the number of kernel launches. The pipeline waits for its
probe on every backend and ends a round without events there.
"""
function run_lifecycle!(
        lc::Lifecycle, cache, st, p, ctx, key, mcs, backend, refresh, stats = nothing
    )
    D = cache.device
    sync_launch!(D, (; st, ctx, key, lc, refresh))
    return _run_pipeline!(D, lc, st, p, ctx, key, mcs, backend, stats)
end

@noinline function _warn_capacity(n::Int, need::Int, exact::Bool)
    @warn string(
        "lifecycle: all $n cell slots are in use; ",
        "divisions are deferred until slots free up. ", capacity_advice(need, exact),
    )
    return nothing
end

"""
    capacity_advice(need, exact) -> String

The advice of a capacity warning: raise `capacity` to at least `need` slots. With `exact`,
`need` is the slots in use plus the new cells requested in the MCS that deferred; without,
it is a lower bound (a device run, a model with a `RemoveTo` rule, or `@convert_sites`
read it after that MCS), and the advice says so.

# Arguments
- `need::Integer`: the slots needed, at least one more than the capacity.
- `exact::Bool`: whether `need` is exact.

# Returns
- `String`: one sentence for the warning.
"""
function capacity_advice(need::Integer, exact::Bool)
    return if exact
        "Raise `capacity` to at least $need (the slots in use plus the daughters " *
            "requested in the MCS that deferred); later divisions can need more."
    else
        "Raise `capacity` to at least $need; this count can be low (GPU runs, a " *
            "`RemoveTo` rule, `@convert_sites`), so leave headroom."
    end
end

"""
    _slots_needed(stats, scan) -> Int

The cell slots that the last round of allocation scan `scan` wanted: the slots in use when
it ran plus the new cells its events requested, and at least one more than the capacity.
The capacity warnings call it once per run, after a deferral. It reads 8 bytes of the
scan's totals (a transfer on a device, counted in `stats`). The value is exact for the
MCS that deferred only when that MCS's round is the last one the scan ran: on the CPU,
where the lifecycle folds after every event round, and in a model without a `RemoveTo`
rule: with one, round 2 of the same MCS overwrites the totals, also when it removes
nothing. Otherwise (a device, a `RemoveTo` rule, `@convert_sites` at the end of a solve)
it is a lower bound, at least the capacity plus 1 (`_capacity_exact`).
"""
@noinline function _slots_needed(stats, scan)
    t = zeros(Int32, 2)
    counted_copy!(stats, t, 1, scan.totals, _ALLOC_DAUGHTERS, 2)
    # the daughters wanted (saturating at typemax(Int32)) and the free slots
    wanted, free = Int(t[1]), Int(t[2])
    return max(scan.capacity - free + wanted, scan.capacity + 1)
end

"""
    _capacity_exact(backend, rec) -> Bool

Whether the lifecycle capacity warning's slot count is exact: on the host backend (the
lifecycle folds after every event round there) and when the model has no `RemoveTo` rule
(`rec.rt === nothing`; with one, round 2 of the same MCS overwrites the scan totals).
"""
_capacity_exact(backend, rec) = Exec.ishost(backend) && rec.rt === nothing

@noinline function _warn_zero_normal(t::Int)
    @warn string(
        "lifecycle: a division plane's normal was the zero vector (by MCS $t); ",
        "the division was skipped (no daughter, no state rules). The cell may divide ",
        "in a later MCS. `stats.lifecycle.zero_normal_skips` counts the skips.",
    )
    return nothing
end

"""
Fold the lifecycle pipeline's statistics and frozen-mask counts into `integ.stats` (and
`integ.nmobile`, and the host mobile-site list): one transfer each on a device, at a host
read point that synchronizes anyway; on the CPU also after every event round (`now`: the
MCS the next sweep runs, `integ.t + 1` there). Warns on the first deferral of the run for
want of slots (a region wait does not warn) and on the first division skipped for a zero
normal; throws on a cluster event without cluster state, a bad transition, a division in a
state without moment trackers, a division normal with a NaN or ±Inf component
(`DivisionNormalError`) and an invalid round. Every
count, the errors included, is reported once (`acc_seen`). `report = false` (`reinit!`)
folds without warning or throwing: the old run's counts are dropped.
"""
function _fold_lifecycle!(
        integ; report::Bool = true, now::Int = integ.t, count_stats = _stats(integ)
    )
    _fold_converts!(integ; report, count_stats)
    lc = integ.lcache
    lc === nothing && return nothing
    D = lc.device
    stats = _stats(integ)
    counted_copy!(count_stats, D.acc, D.dv.acc)
    δ(i) = Int(D.acc[i] - D.acc_seen[i])             # Int32 differences (wrap-safe)
    s = stats.lifecycle
    deferred = δ(_ACC_DEFERRED)
    # of which because the round's regions did not fit (not a capacity limit)
    regions = δ(_ACC_REGIONS)
    # the first deferral of the run for want of slots warns (a region wait does not);
    # `reinit!` (`report = false`) starts a new run
    report || (D.capacity_warned = false)
    if deferred > regions && !D.capacity_warned && report
        D.capacity_warned = true
        exact = _capacity_exact(getfield(integ, :backend), D.rec)
        _warn_capacity(length(D.events), _slots_needed(count_stats, D.scan), exact)
    end
    s.divisions += δ(_ACC_DIVISIONS)
    s.removals += δ(_ACC_REMOVALS)
    s.transitions += δ(_ACC_TRANSITIONS)
    s.deferred += deferred
    s.empty_daughters += δ(_ACC_EMPTY)
    skips = δ(_ACC_ZERO_NORMAL)
    skips > 0 && s.zero_normal_skips == 0 && report && _warn_zero_normal(integ.t)
    s.zero_normal_skips += skips
    s.log_lost += δ(_ACC_LOG_LOST)
    s.remove_unresolved += δ(_ACC_UNRESOLVED)
    s.creations += δ(_ACC_CREATED)
    s.create_skipped += δ(_ACC_CREATE_SKIPPED)
    s.create_empty += δ(_ACC_CREATE_EMPTY)
    s.create_deferred += δ(_ACC_CREATE_DEFERRED)
    nocluster = δ(_ACC_NOCLUSTER)
    badtrans = δ(_ACC_BADTRANS)
    invalid = δ(_ACC_INVALID)
    nomoments = δ(_ACC_NOMOMENTS)
    badnormal = δ(_ACC_BAD_NORMAL)
    D.acc_seen .= D.acc
    if integ.mscratch !== nothing
        counted_copy!(count_stats, D.mask, D.dv.mask)
        dD = D.mask[1] - D.mask_seen[1]
        dM = D.mask[2] - D.mask_seen[2]
        # the MCS after a refresh at MCS m (m + 1 … now − 1) ran with the old mobile count
        integ.nmobile += Int(dD)
        stats.attempts += Int(dD * (now - 1) - dM) * integ.f.attempts
        stats.refreshes += Int(D.mask[3] - D.mask_seen[3])
        # a site changed: the host mobile-site list (`SequentialCPM`, CPU) follows the mask
        m = integ.ctx.mobility
        D.mask[4] != D.mask_seen[4] && m isa MaskMobility && m.sites !== nothing &&
            _mobile_sites!(m.sites, m.frozen)
        D.mask_seen .= D.mask
    end
    report || return nothing
    nocluster > 0 &&
        throw(ArgumentError("lifecycle: EVENT_DIVIDE_CLUSTER needs cluster state \
            (`init_clusters`)"))
    badtrans > 0 && throw(_bad_transition_error(badtrans))
    nomoments > 0 && throw(
        ArgumentError(
            "lifecycle: a division needs the moment trackers: add \
            `init_moments(σ, lattice, capacity)` to the cell state"
        )
    )
    badnormal > 0 && throw(DivisionNormalError(badnormal, integ.t))
    invalid > 0 && throw(
        AssertionError(
            "lifecycle: $invalid round(s) with an invalid allocation or site walk; " *
                "the state is not consistent (internal error: please report it)"
        )
    )
    return nothing
end

# ---------------------------------------------------------------------------------------
# Count and compaction: the producers of the scan

"""The count's producer at slot `i`: `before`, `release`, then the trigger of a live
cell; stores the normalized event code, after the plane check of a division
(`_lc_plane_check`: a zero or non-finite normal drops it before it can take a slot).
Returns `(event, daughters, free, fallback)`.
With clusters the trigger has run (`_LcTrigger`): the producer reads the stored code, and
a non-removed member of a dividing cluster other than its root stores the cluster's
event (its own division yields; its transition and its rule stay). A dead slot is free
when no live cell names it as its cluster.

Contract (D-350): a round's daughters wanted are at most its events (`D ≤ E`, so
`taken ≤ E`). A cell without clusters wants at most one daughter. A dividing cluster's
root wants `nmem` daughters, its live members that are not removed (`_LcPrepare`; a dead
slot is no member), the root included; every such member other than the root is an event
that wants none (it stores the cluster's event here). The event log's host bound relies
on it (`_lc_log_bound!`)."""
@inline _lc_count(a, i) = _lc_count(a.cl, a, i)
@inline function _lc_count(::Nothing, a, i)
    st = a.st
    c = i % Int32
    replay = _lc_replay(a.rt, a)
    replay || _before!(a.before, c, st, a.p, a.ctx, a.key, a.mcs)
    _release!(a.release, st, c)
    replay && return _lc_replay_count!(a.rt, a, c)
    v = @inbounds st.cell.volume[c]
    e = EVENT_NONE
    if v > 0
        e = _lc_normalize(a, c, a.trigger(st, a.p, a.ctx, a.key, a.mcs, c) % Int32)
        e = _lc_plane_check(a.moments, a, c, e)
    end
    @inbounds a.events[c] = e
    _lc_dest!(a.rt, a, c, e)
    return _lc_wants(a.ruled, e, v == 0)
end

# ---------------------------------------------------------------------------------------
# Removal into a cell (`RemoveTo`): the destinations, the holds and the replay

"""Whether this round replays the held events (the second round of the MCS)."""
@inline _lc_replay(::Nothing, a) = false
@inline _lc_replay(rt, a) = a.phase == Int32(2)

"""The second round's count at slot `c` (without clusters): its replayed event
(`_lc_replay!`), wanted as the first round wants it. A replayed division takes its plane
again, from the joined sites and moments (`_lc_plane_check`)."""
@inline function _lc_replay_count!(rt, a, c)
    # bounds: c is a cell id ≤ the capacity, the length of the volume
    v = @inbounds a.st.cell.volume[c]
    e = _lc_replay!(rt, a, c, v)
    e2 = _lc_plane_check(a.moments, a, c, e)
    # bounds: c ≤ the capacity, the length of events
    e2 != e && (@inbounds a.events[c] = e2)
    return _lc_wants(a.ruled, e2, v == 0)
end

"""The second round's event of slot `c` (volume `v`): its stored code when its event was
held in the first round (and it is live), else none; the hold is cleared. No trigger or
`before` runs; the caller has run `release`."""
@inline function _lc_replay!(rt, a, c, v)
    b = rt.b
    # bounds: c is a cell id ≤ the capacity, the length of held and events
    h = @inbounds b.held[c]
    @inbounds b.held[c] = Int32(0)  # bounds: c ≤ the capacity (above)
    # bounds: c ≤ the capacity, the length of events
    e = ifelse((h != Int32(0)) & (v > 0), @inbounds(a.events[c]), EVENT_NONE)
    @inbounds a.events[c] = e
    return e
end

"""
The count's part of a `RemoveTo` at slot `c` with event code `raw`: the hold cleared and,
for a removal, the destination `to` gives, from the state before the round. The medium,
an id outside `1:capacity`, `c` itself and a dead cell give 0 (the medium). The count
writes no volume, so the read of another cell's volume sees the state before the round.
"""
@inline _lc_dest!(::Nothing, a, c, raw) = nothing
@inline function _lc_dest!(rt, a, c, raw)
    b = rt.b
    # bounds: c is a cell id ≤ the capacity, the length of held and dest
    @inbounds b.held[c] = Int32(0)
    _event(a.ruled, raw) == EVENT_REMOVE || return nothing
    st = a.st
    t = rt.to(st, a.p, a.ctx, a.key, a.mcs, c, _rule(raw)) % Int32
    ok = (t >= Int32(1)) & (t <= length(b.dest)) & (t != c)
    # bounds: 1 ≤ t ≤ the capacity when ok, the length of the volume
    ok = ok && @inbounds(st.cell.volume[t]) > 0
    # bounds: c is a cell id ≤ the capacity, the length of dest
    @inbounds b.dest[c] = ifelse(ok, t, Int32(0))
    return nothing
end

"""
The destination of removed cell `c`'s sites: its chain of destinations followed to the
first cell that is not removed in the round, or to the medium, over at most
`_RETIRE_LINKS` links. Returns `(t, lost)`: `lost` when the last link still ends at a
removed cell (a cycle or a longer chain), whose sites then go to the medium (`t = 0`).
The result depends only on the chain, not on cell numbers or the schedule.
"""
@inline function _lc_resolve(b, a, c)
    # bounds: c and every nonzero destination are cell ids ≤ the capacity (`_lc_dest!`),
    # the length of dest and events
    t = @inbounds b.dest[c]
    for n in 1:_RETIRE_LINKS
        # bounds: t ≠ 0 here, so 1 ≤ t ≤ the capacity (`_lc_dest!`)
        (t == Int32(0) || _event(a.ruled, @inbounds a.events[t]) != EVENT_REMOVE) &&
            return (t, false)
        n == _RETIRE_LINKS && break
        # bounds: t ≠ 0 (above), a cell id ≤ the capacity, the length of dest
        t = @inbounds b.dest[t]
    end
    return (Int32(0), true)
end

"""
The event hook's part of a `RemoveTo` at listed removal `k` (cell `c`, code `raw`): the
record target (`tgt`), the new kind of the moved sites (the destination's), the
increments of the updates (`value!`, on the state before the round), and the hold of the
destination's own event when it transitions or divides and proceeds this round (with a
dividing cluster, its root's too, so the cluster waits whole for the second round).
"""
@inline _lc_retire_event!(::Nothing, a, c, k, raw) = nothing
@inline function _lc_retire_event!(rt, a, c, k, raw)
    b = rt.b
    _event(a.ruled, raw) == EVENT_REMOVE || return nothing
    t, lost = _lc_resolve(b, a, c)
    lost && Atomix.@atomic a.dv.acc[_ACC_UNRESOLVED] += Int32(1)
    # bounds: k ≤ the listed events ≤ the capacity, the length of tgt and the records
    @inbounds b.tgt[k] = t
    t > Int32(0) || return nothing
    st = a.st
    # bounds: t is a cell id ≤ the capacity (`_lc_resolve`)
    kt = @inbounds(st.cell.kind[t]) % Int32
    # bounds: k ≤ the listed events ≤ the capacity, the length of the records
    @inbounds a.rec.kn[k] = kt
    @inbounds a.rec.kd[k] = kt  # bounds: as for kn
    rt.value!(st, a.p, a.ctx, a.key, a.mcs, c, b.vals, k, _rule(raw))
    # bounds: t is a cell id ≤ the capacity (`_lc_resolve`), the length of events
    et = _event(a.ruled, @inbounds a.events[t])
    if et != EVENT_NONE && _alloc_proceeds(a.proceed, t)
        Atomix.@atomic b.held[t] max Int32(1)
        _divides_with_cluster(et) && _lc_hold_root!(a.cl, a, b, t)
    end
    return nothing
end
@inline _lc_hold_root!(::Nothing, a, b, t) = nothing
@inline function _lc_hold_root!(cl, a, b, t)
    # bounds: t is a cell id, and so is its cluster label r
    r = @inbounds a.st.cell.cluster[t]
    _alloc_proceeds(a.proceed, r) && Atomix.@atomic b.held[r] max Int32(1)
    return nothing
end

"""Whether cell `c`'s event is held this round (always false without a `RemoveTo`)."""
@inline _lc_held(::Nothing, c) = false
# bounds: c is a cell id ≤ the capacity, the length of held
@inline _lc_held(rt, c) = @inbounds(rt.b.held[c]) != Int32(0)

"""
The target hook with a `RemoveTo` (`_lc_hooks`): a removal adds its sites to its
destination (the medium: none); a held event declines its daughter and keeps its kind (it
replays in the second round); any other event takes the target it has without a
`RemoveTo` (`_lc_target` with clusters, else its daughter). Every walked event stores its
target (`tgt`) for the record and the fold.
"""
@inline function _lc_retire_target(a, c, k, d)
    b = a.rt.b
    # bounds: c is a walked cell id ≤ the capacity, the length of events
    e = _event(a.ruled, @inbounds a.events[c])
    if e == EVENT_REMOVE
        _lc_base_target(a.cl, a, c, k, Int32(0))
        # bounds: k ≤ the walked events ≤ the capacity; tgt[k] is the event hook's
        t = @inbounds b.tgt[k]
        return (t, t > Int32(0))
    end
    if _lc_held(a.rt, c)
        # bounds: c is a cell id ≤ the capacity; k ≤ the capacity, the records' length
        @inbounds a.rec.kn[k] = @inbounds(a.st.cell.kind[c]) % Int32
        @inbounds b.tgt[k] = Int32(0)  # bounds: k ≤ the capacity, the length of tgt
        _lc_decline!(a.cl, k)
        return (Int32(0), false)
    end
    t, add = _lc_base_target(a.cl, a, c, k, d)
    @inbounds b.tgt[k] = t  # bounds: k ≤ the capacity, the length of tgt
    return (t, add)
end
@inline _lc_base_target(::Nothing, a, c, k, d) = (d, false)
@inline _lc_base_target(cl, a, c, k, d) = _lc_target(a, c, k, d)
@inline _lc_decline!(::Nothing, k) = nothing
# bounds: k ≤ the capacity, the length of tgt
@inline _lc_decline!(cl, k) = (@inbounds cl.b.tgt[k] = Int32(0); nothing)

"""The join hook with a `RemoveTo`: removed cell `c` (list position `k`) adds its
increments to its destination `t`'s columns (`add!`). The walk calls it for the cells
that join `t` in list order, increasing id, after `t`'s trackers took them all."""
@inline function _lc_join!(a, c, k, t)
    rt = a.rt
    # bounds: c is a walked cell id ≤ the capacity, the length of events
    raw = @inbounds a.events[c]
    rt.add!(a.st, a.p, a.ctx, a.key, a.mcs, t, rt.b.vals, k, _rule(raw))
    return nothing
end
@inline function _lc_count(cl, a, i)
    cell = a.st.cell
    ruled = a.ruled
    if @inbounds(cell.volume[i]) == 0
        return (EVENT_NONE, Int32(0), @inbounds(cl.b.nlive[i]) == Int32(0), false)
    end
    raw = @inbounds a.events[i]
    e = _event(ruled, raw)
    k = @inbounds cell.cluster[i]
    member = k != i && e != EVENT_REMOVE
    if member && _divides_with_cluster(_event(ruled, @inbounds a.events[k]))
        code = _transitions(e) ? _EVENT_DIVIDE_CLUSTER_TRANSITION : EVENT_DIVIDE_CLUSTER
        raw = _with_rule(ruled, code, raw)
        # bounds: i is a slot ≤ the capacity, the length of events
        @inbounds a.events[i] = raw
    elseif member
        # bounds: k is a cell id ≤ the capacity, the length of head
        checked = if @inbounds(cl.b.head[k]) != Int32(0)
            # the cluster's division fired and the plane stage skipped it (a zero or
            # non-finite normal, D-385): it still claims its members, as a deferred
            # cluster division does, so a member's own division is dropped (not counted)
            # and its transition stays
            _base_event(e) == EVENT_DIVIDE ? _with_rule(ruled, _undivided(e), raw) : raw
        else
            # a member whose cluster does not divide takes the plane of its own division
            # (a root took its plane in the plane stage, before any member reads its code)
            _lc_plane_check(a.moments, a, i % Int32, raw)
        end
        # bounds: i is a slot ≤ the capacity, the length of events
        checked != raw && (@inbounds a.events[i] = checked)
    end
    return _lc_listed(cl, a, i)
end

"""Compaction's producer at event slot `i`: the stored event (the trigger runs only in the
count). A dividing cluster's root wants one daughter per non-removed member, and a
transitioning one proceeds without them when they do not fit; its other members want
none."""
@inline _lc_listed(a, i) = _lc_listed(a.cl, a, i)
@inline _lc_listed(::Nothing, a, i) = _lc_wants(a.ruled, @inbounds(a.events[i]), false)
@inline function _lc_listed(cl, a, i)
    raw = @inbounds a.events[i]
    e = _event(a.ruled, raw)
    _divides_with_cluster(e) || return _lc_wants(a.ruled, raw, false)
    root = @inbounds(a.st.cell.cluster[i]) == i
    n = root ? @inbounds(cl.b.nmem[i]) : Int32(0)
    return (raw, n, false, root & _transitions(e))
end

"""`(event, daughters, free, fallback)` of event code `e`: a division wants one daughter,
and a transitioning division proceeds without it when it does not fit."""
@inline function _lc_wants(ruled, e, dead)
    ev = _event(ruled, e)
    divides = _base_event(ev) == EVENT_DIVIDE
    fallback = divides & ((ev & _TRANSITIONING) != Int32(0))
    return (e, Int32(divides), dead & (e == EVENT_NONE), fallback)
end

"""Cell `c`'s trigger value with the transition bit dropped from a non-division (counted,
thrown on the host) and a cluster division made a plain event unless `c` is a cluster's
root (without clusters counted, thrown on the host; at a member dropped)."""
@inline function _lc_normalize(a, c, raw)
    ruled = a.ruled
    e = _event(ruled, raw)
    if _bad_transition(e)
        Atomix.@atomic a.dv.acc[_ACC_BADTRANS] += Int32(1)
        e = _base_event(e)
        raw = _with_rule(ruled, e, raw)
    end
    if _base_event(e) == EVENT_DIVIDE_CLUSTER && !_lc_root(a.cl, a.st, c)
        _lc_nocluster!(a.cl, a.dv)
        raw = _with_rule(ruled, _undivided(e), raw)
    end
    return _lc_undivided(a.moments, a.dv, ruled, raw)
end

"""Event code `raw` in a state with the moment trackers (`Val(true)`): unchanged. Without
them a division has no plane: it is counted (thrown on the host) and dropped, its
transition kept."""
@inline _lc_undivided(::Val{true}, dv, ruled, raw) = raw
function _lc_undivided(::Val{false}, dv, ruled, raw)
    e = _event(ruled, raw)
    b = _base_event(e)
    ((b == EVENT_DIVIDE) | (b == EVENT_DIVIDE_CLUSTER)) || return raw
    Atomix.@atomic dv.acc[_ACC_NOMOMENTS] += Int32(1)
    return _with_rule(ruled, _undivided(e), raw)
end
@inline _lc_root(::Nothing, st, c) = false
@inline _lc_root(cl, st, c) = @inbounds(st.cell.cluster[c]) == c
@inline function _lc_nocluster!(::Nothing, dv)
    Atomix.@atomic dv.acc[_ACC_NOCLUSTER] += Int32(1)
    return nothing
end
@inline _lc_nocluster!(cl, dv) = nothing

# the outcomes of a division's normal (`_lc_normal`)
const _NORMAL_OK = Int32(0)
const _NORMAL_ZERO = Int32(1)
const _NORMAL_BAD = Int32(2)

"""
    _lc_normal(T, n) -> (v, code)

The normal `n` of a division plane in float type `T`, scaled by a power of two so that its
largest component lies in [1/2, 1) (`frexp`, `ldexp`). The scaling is exact for the
largest component and for every component whose scaled value is a normal number of `T`;
a component that becomes subnormal (for example the second of Float32 `(2f0, 3f-38)`)
is rounded. Its rounding is far below the rounding bound of `_daughter_side`, which
scales with max|nᵢ| (D-377), so it can change a side decision only at a site whose
offset already lies at that bound. A normal far below or above 1 (a subnormal one too)
splits as the same direction of unit size. `code` is `_NORMAL_ZERO` when every component
is zero in `T`, `_NORMAL_BAD` when one is NaN or ±Inf (`v` is then not used), else
`_NORMAL_OK`.
"""
@inline function _lc_normal(::Type{T}, n) where {T}
    v = map(T, n)
    m = zero(T)
    finite = true
    for q in 1:length(v)
        finite &= isfinite(v[q])
        m = max(m, abs(v[q]))
    end
    code = finite ? (iszero(m) ? _NORMAL_ZERO : _NORMAL_OK) : _NORMAL_BAD
    e = last(frexp(m))
    return map(x -> ldexp(x, -e), v), code
end

"""
The plane of event code `raw` at cell `c`, before the scan allocates a slot (D-385): a
division evaluates its normal (`normal`, with the event's rule) and keeps it by cell
(`_lc_keep_plane!`), so a division whose normal is zero or not finite takes no slot.
Without the moment trackers there is no division (`_lc_undivided`).
"""
@inline _lc_plane_check(::Val{false}, a, c, raw) = raw
@inline function _lc_plane_check(::Val{true}, a, c, raw)
    _base_event(_event(a.ruled, raw)) == EVENT_DIVIDE || return raw
    n = _plane_of(a.normal, a.st, a.p, a.ctx, a.key, a.mcs, c, raw)
    return _lc_keep_plane!(a, c, raw, n)
end

"""
Event code `raw` of cell `c` (a cluster's root, for a cluster division) whose division
has the plane normal `n`. A nonzero, finite normal keeps the code, and its scaled form
(`_lc_normal`) is stored by cell in the records' `plane`, which the event hook reads. A
zero normal drops the division: it is counted (`zero_normal_skips`), takes no slot, runs
no state rule and keeps its transition; the cell may divide in a later MCS. A NaN or ±Inf
component drops it too and is counted, and the host throws (`DivisionNormalError`).
"""
@inline function _lc_keep_plane!(a, c, raw, n)
    plane = a.rec.plane
    v, code = _lc_normal(eltype(plane), n)
    if code == _NORMAL_OK
        for q in 1:length(v)
            # bounds: q ≤ N, the rows of plane; c is a cell id ≤ the capacity
            @inbounds plane[q, c] = v[q]
        end
        return raw
    end
    i = code == _NORMAL_ZERO ? _ACC_ZERO_NORMAL : _ACC_BAD_NORMAL
    Atomix.@atomic a.dv.acc[i] += Int32(1)
    return _with_rule(a.ruled, _undivided(_event(a.ruled, raw)), raw)
end

# the stored plane normal of cell `c` (`_lc_keep_plane!`); bounds: c is a cell id ≤ the
# capacity, the columns of plane, which has N rows
@inline _lc_stored_plane(plane, c, ::Val{N}) where {N} =
    ntuple(q -> @inbounds(plane[q, c]), Val(N))

# ---------------------------------------------------------------------------------------
# The walk's rule and hooks

"""The event hook (regions): the record of listed event `k` (cell `c`, daughter `d`):
the new kind (the `kind` hook of a transition, else the cell's kind), whether it is
removed and, for a division, the daughter's kind, the plane normal and the centroid."""
@inline function _lc_event!(a, c, k, d)
    st = a.st
    raw = @inbounds a.events[c]
    e = _event(a.ruled, raw)
    kn = if _transitions(e)
        _kind_of(a.ruled, a.kind, st, a.p, a.ctx, a.key, a.mcs, c % Int32, raw) % Int32
    else
        @inbounds(st.cell.kind[c]) % Int32
    end
    rec = a.rec
    @inbounds rec.kn[k] = kn
    @inbounds rec.removed[k] = e == EVENT_REMOVE
    _lc_split!(a.moments, a.cl, a, c % Int32, k, d, raw, kn)
    _lc_retire_event!(a.rt, a, c % Int32, k, raw)
    return nothing
end

# A state without the moment trackers has no division (the count drops it), so the split
# code, which reads the moments, is not compiled for it: a device compiler refuses a
# missing column even on a branch that never runs.
@inline _lc_split!(::Val{false}, cl, a, c, k, d, raw, kn) = nothing
_lc_split!(::Val{true}, cl, a, c, k, d, raw, kn) = _lc_split!(cl, a, c, k, d, raw, kn)

"""The split of listed event `k` (cell `c`, daughter `d`, new kind `kn`): a division's
daughter kind, plane normal (the one the count stored, `_lc_keep_plane!`) and centroid.
With clusters, a member of a dividing cluster splits on the cluster plane (stored at the
root by the plane stage), with the daughter kind of the root's rule, and its centroid's
offset along the plane (`_lc_cluster_offset`); any other event's offset is 0."""
@inline function _lc_split!(::Nothing, a, c, k, d, raw, kn)
    d > 0 || return nothing
    st = a.st
    rec = a.rec
    @inbounds rec.kd[k] = _daughter_kind(
        a.ruled, a.daughter_kind, st, a.p, a.ctx, a.key, a.mcs, c, kn, raw
    ) % Int32
    # the normal the count evaluated (`_lc_plane_check`)
    n = _lc_stored_plane(rec.plane, c, Val(ndims(a.lat)))
    _lc_plane!(rec, st.cell, k, c, n)
    return nothing
end
@inline function _lc_split!(cl, a, c, k, d, raw, kn)
    T = eltype(a.rec.normal)
    if !_divides_with_cluster(_event(a.ruled, raw))
        @inbounds cl.b.bias[k] = zero(T)
        return _lc_split!(nothing, a, c, k, d, raw, kn)
    end
    st = a.st
    r = @inbounds st.cell.cluster[c]
    rr = @inbounds a.events[r]
    @inbounds a.rec.kd[k] = _daughter_kind(
        a.ruled, a.daughter_kind, st, a.p, a.ctx, a.key, a.mcs, c, kn, rr
    ) % Int32
    # the cluster's normal, which the plane stage evaluated at the root
    n = _lc_stored_plane(a.rec.plane, r, Val(ndims(a.lat)))
    _lc_plane!(a.rec, st.cell, k, c, n)
    @inbounds cl.b.bias[k] = _lc_cluster_offset(cl, a, r, c, n)
    return nothing
end
@inline function _lc_plane!(rec, cell, k, c, n)
    T = eltype(rec.normal)
    V = T(@inbounds cell.volume[c])
    for q in 1:length(n)
        @inbounds rec.normal[q, k] = T(n[q])
        @inbounds rec.center[q, k] = T(cell.m1[q, c]) / V
    end
    return nothing
end

"""
The plane of cluster `r`'s division (the plane stage, at the root): `cluster_normal`
evaluated on the cluster's moments, summed exactly in `Int64` about the root's anchor
over its live members (the removed ones too), with the root's event code `rr` (its rule).
Returns `(normal, centroid)`, the centroid of the cluster.
"""
@inline function _lc_cluster_plane(cl, a, r, rr)
    st = a.st
    cell = st.cell
    lat = a.lat
    N = ndims(lat)
    T = eltype(a.rec.normal)
    b = cl.b
    ar = anchor(cell, r, Val(N))
    VK = zero(eltype(cell.volume))
    m1K = ntuple(_ -> Int64(0), Val(N))
    m2K = ntuple(_ -> Int64(0), Val(npairs(N)))
    m = @inbounds b.head[r]
    while m != Int32(0)
        Vm, inc1, inc2 = _lc_member_moments(cell, lat, ar, m, Val(N))
        VK += Vm
        m1K = map(+, m1K, inc1)
        m2K = map(+, m2K, inc2)
        m = @inbounds b.nxt[m]
    end
    cellK = merge(
        cell,
        (;
            volume = _OneValue(VK), anchor = _OneColumn(ar),
            m1 = _OneColumn(m1K), m2 = _OneColumn(m2K),
        )
    )
    # the state with the cluster's cell columns: a cluster plane reads what a cell plane
    # reads (model, site and field columns, the ownership)
    stK = _with_cell(st, cellK)
    n = _plane_of(cl.cnormal, stK, a.p, a.ctx, a.key, a.mcs, r, rr)
    return n, centroid(T, cellK, lat, r)
end

"""The offset of member `c`'s centroid from the centroid of its dividing cluster `r`
(`cc`, from the plane stage) along the cluster's normal `n`."""
@inline function _lc_cluster_offset(cl, a, r, c, n)
    lat = a.lat
    N = ndims(lat)
    T = eltype(a.rec.normal)
    # bounds: r is a cell id ≤ the capacity, the columns of cc, which has N rows
    cK = ntuple(q -> @inbounds(cl.b.cc[q, r]), Val(N))
    cm = centroid(T, a.st.cell, lat, c)
    δ = _min_image(T, lat, ntuple(q -> cm[q] - cK[q], Val(N)))
    s = zero(T)
    for q in 1:N
        s += T(δ[q]) * T(n[q])
    end
    return s
end

"""Member `m`'s volume and moment sums about the cluster root's anchor `ar`."""
@inline function _lc_member_moments(cell, lat, ar, m, ::Val{N}) where {N}
    Vm = @inbounds cell.volume[m]
    δa = min_image(lat, anchor(cell, m, Val(N)), ar)
    m1m = ntuple(q -> Int64(@inbounds cell.m1[q, m]), Val(N))
    inc2 = ntuple(Val(npairs(N))) do q
        d, e = _unpair(N, q)
        Int64(@inbounds cell.m2[q, m]) + δa[d] * m1m[e] + δa[e] * m1m[d] +
            Int64(Vm) * δa[d] * δa[e]
    end
    inc1 = ntuple(q -> m1m[q] + Int64(Vm) * δa[q], Val(N))
    return Vm, inc1, inc2
end

"""The event data of listed event `k` from its record (the walk's `f`); with clusters the
daughter is the record target (`_lc_target`)."""
@inline function _lc_record(a, c, k, d)
    N = ndims(a.lat)
    rec = a.rec
    T = eltype(rec.normal)
    # bounds: k ≤ the listed events ≤ the capacity, the length of the records
    normal = ntuple(q -> @inbounds(rec.normal[q, k]), Val(N))
    # bounds: as above
    center = ntuple(q -> @inbounds(rec.center[q, k]), Val(N))
    bias = _lc_bias(a.cl, k, T)
    eps_big, base_tol = _side_bounds(center, normal, bias)
    return (;
        # bounds: k ≤ the listed events ≤ the capacity, the length of the records
        c = c % Int32, d = _lc_tgt(a, k, d) % Int32, kn = @inbounds(rec.kn[k]),
        kd = @inbounds(rec.kd[k]), removed = @inbounds(rec.removed[k]), lat = a.lat,
        normal, center, anchor = _lc_anchor(a.moments, a.st.cell, c, Val(N)), bias,
        eps_big, base_tol,
    )
end
# the anchor of cell `c`; `nothing` without the moment trackers (no division reads it)
@inline _lc_anchor(::Val{false}, cell, c, ::Val) = nothing
@inline _lc_anchor(::Val{true}, cell, c, V::Val) = anchor(cell, c, V)
# the record target of listed event `k` with daughter `d`: the target hook's (`tgt` of the
# `RemoveTo` scratch, else of the cluster scratch), else the daughter. A removal's is its
# add target (the medium: 0); for any other event it is a daughter or 0.
@inline _lc_tgt(a, k, d) = _lc_tgt(a.rt, a.cl, k, d)
@inline _lc_tgt(::Nothing, ::Nothing, k, d) = d
# bounds: k ≤ the listed events ≤ the capacity, the length of tgt
@inline _lc_tgt(::Nothing, cl, k, d) = @inbounds cl.b.tgt[k]
# bounds: as above
@inline _lc_tgt(rt, cl, k, d) = @inbounds rt.b.tgt[k]
@inline _lc_bias(::Nothing, k, ::Type{T}) where {T} = zero(T)
@inline _lc_bias(cl, k, ::Type{T}) where {T} = @inbounds cl.b.bias[k]

"""The new owner and kind of site `x` of event cell `e.c` (the walk's `g`): for a removal
its target (the medium, or with a `RemoveTo` its destination with the destination's
kind); for a division the daughter on the positive side of the plane through the
centroid (a cluster member's: the cluster centroid); else the cell with its new kind."""
@inline function _lc_owner(e, i, x)
    e.removed && return (e.d, ifelse(e.d > Int32(0), e.kd, Int32(0)))
    (e.d > 0) && _lc_side(e.anchor, e, x) && return (e.d, e.kd)
    return (e.c, e.kn)
end
# its decision at a site is fixed for the round, so pass 2 replays pass 1
_walk_replays(::typeof(_lc_owner)) = Val(true)
# the kind of new owner `n` (`_lc_owner`'s): the cell's new kind, else the daughter's (the
# medium's 0 is `_walk_new`'s)
@inline _walk_replay_kind(::typeof(_lc_owner), e, n) = ifelse(n == e.c, e.kn, e.kd)

"""Whether site `x` lies on the daughter's side of the plane of division record `e`
(anchor `a`); without the moment trackers (`a = nothing`) there is no division."""
@inline _lc_side(::Nothing, e, x) = false
@inline function _lc_side(a, e, x)
    return _daughter_side(
        e.lat, min_image(e.lat, x, a), e.center, e.normal, e.bias, e.eps_big, e.base_tol
    )
end
"""
Rounding bound factors of `_daughter_side` that stay constant over a division event:
`eps_big = _SIDE_ULPS * eps(T) * max|nᵢ|` and
`base_tol = _SIDE_ULPS * eps(T) * (‖center‖₁ max|nᵢ| + |bias|)`.
"""
@inline function _side_bounds(
        center::NTuple{N, T}, normal::NTuple{N, T}, bias::T
    ) where {N, T}
    big = zero(T)
    csum = zero(T)
    for q in 1:N
        big = max(big, abs(normal[q]))
        csum += abs(center[q])
    end
    tol = T(_SIDE_ULPS) * eps(T)
    return tol * big, tol * (csum * big + abs(bias))
end
"""
Whether the site at offset `δ` from the anchor lies on the daughter's side of the plane
through `center` (relative to the anchor) with `normal` and offset `bias`. A site on the
plane stays with the cell (`CanonicalSide`): the offset along the normal must exceed its
rounding bound, `_SIDE_ULPS` units of `eps(T)` times `(‖δ‖₁ + ‖center‖₁) max|nᵢ| + |bias|`,
so that rounding (of the centroid, the embedding or the normal, whose components carry
errors relative to its largest one: `cos(π/2) ≠ 0`) does not move a site that lies on the
plane in exact arithmetic.
"""
@inline function _daughter_side(lat, δ, center, normal, bias)
    eps_big, base_tol = _side_bounds(center, normal, bias)
    return _daughter_side(lat, δ, center, normal, bias, eps_big, base_tol)
end
@inline function _daughter_side(lat, δ, center, normal, bias, eps_big, base_tol)
    N = ndims(lat)
    T = eltype(normal)
    offset = embed(lat, ntuple(q -> T(δ[q]) - center[q], Val(N)))
    side = bias
    reach = zero(T)
    for q in 1:N
        side += T(offset[q]) * normal[q]
        reach += abs(T(δ[q]))
    end
    return side > reach * eps_big + base_tol
end
# the rounding bound of `_daughter_side` in units of eps: the offset sums at most 3 axes,
# each a subtraction, an embedding (coefficients of size ≤ 1) and a product, on a centroid
# and a normal that carry a few rounding errors of their own
const _SIDE_ULPS = 32

"""
The target hook (regions, after the walked prefix is known): the record target of walked
event `k` (cell `c`, daughter `d`) and its daughter's serial offset. A division targets
its daughter, which joins the cell's cluster (a lone cell's daughter is lone). A member
of a dividing cluster `r` targets its share of `r`'s daughters (`_lc_cluster_share`) when
the cluster divides, else nothing (a root declines its daughter, which the walk leaves
as it was). A daughter that roots a cluster starts with an empty cluster volume and
surface.
"""
@inline function _lc_target(a, c, k, d)
    cl = a.cl
    b = cl.b
    st = a.st
    if !_divides_with_cluster(_event(a.ruled, @inbounds a.events[c]))
        @inbounds b.tgt[k] = d
        @inbounds b.ser[k] = _lc_rank(a, k)
        if d > 0
            r = @inbounds st.cell.cluster[c]
            _lc_label!(cl, st.cell, d, @inbounds(b.nlive[r]) == Int32(1) ? d : r)
        end
        return (d, false)
    end
    r = @inbounds st.cell.cluster[c]
    go, rank, j = _lc_cluster_share(a, b, r, c)
    # bounds (when go): j < nmem[r], the root's daughters, so rank + j + 1 ≤ rank + nmem
    # ≤ the daughters taken ≤ the free slots listed ≤ the capacity, the length of free
    t = go ? @inbounds(a.free[rank + j + Int32(1)]) : Int32(0)
    # bounds: k ≤ the listed events ≤ the capacity, the length of tgt and ser
    @inbounds b.tgt[k] = t
    @inbounds b.ser[k] = rank + j
    # the root's daughter names the new cluster; bounds: t > 0 only when go, and
    # rank + 1 ≤ rank + j + 1 (above)
    t > 0 && _lc_label!(cl, st.cell, t, @inbounds(a.free[rank + Int32(1)]))
    return (t, false)
end

"""Daughter `t` joins cluster `r`; a root starts with no cluster volume and surface (the
columns the lifecycle keeps)."""
@inline function _lc_label!(cl, cell, t, r)
    @inbounds cell.cluster[t] = r
    if t == r
        _lc_zero!(cl.vol, t)
        _lc_zero!(cl.surf, t)
    end
    return nothing
end
@inline _lc_zero!(::Nothing, t) = nothing
# bounds: t is a cell id ≤ the capacity, the length of the column
@inline _lc_zero!(col, t) = (@inbounds col[t] = zero(eltype(col)); nothing)

"""
Whether cluster `r` divides this round, the free rank of its root's first daughter, and
member `c`'s place `j` among its daughters: the root first (0), then the other
non-removed members in increasing id order. The cluster divides when its root is walked
with its daughters and so is every non-removed member.
"""
@inline function _lc_cluster_share(a, b, r, c)
    # a held root (`RemoveTo`): the cluster waits whole for the second round
    go = _lc_walked(a, r) & !_lc_held(a.rt, r)
    kr = go ? Int(@inbounds a.event_of[r]) : 1
    go &= _lc_daughter(a, kr) > Int32(0)
    rank = _lc_rank(a, kr)
    j = Int32(c != r)
    m = @inbounds b.head[r]
    while m != Int32(0)
        if m != r && _event(a.ruled, @inbounds a.events[m]) != EVENT_REMOVE
            go &= _lc_walked(a, m)
            j += Int32(m < c)
        end
        m = @inbounds b.nxt[m]
    end
    return go, rank, ifelse(c == r, Int32(0), j)
end

"""Whether cell `q`'s event is walked this round (`_walk_touched`)."""
@inline function _lc_walked(a, q)
    _alloc_proceeds(a.proceed, q) || return false
    # bounds: q's event proceeds, so it is listed and event_of[q] was set this round
    return @inbounds(a.event_of[q]) <= @inbounds(a.wtot[_WALK_EVENTS])
end

"""The site hook (pass 2): the ownership hook at a moved site, and the frozen mask by the
standard rule at every visited site."""
@inline function _lc_site!(a, i, x, c, n, κ)
    n != c && _owner_changed!(a.owner_changed, a.st, i)
    _lc_frozen!(a.refresh, a.dv.mcnt, a.lat, i, n, κ)
    return nothing
end
@inline _lc_frozen!(::Nothing, mcnt, lat, i, n, κ) = nothing
@inline function _lc_frozen!(r, mcnt, lat, i, n, κ)
    f = !in_domain(lat, i) || (n != 0 && _in_kinds(κ, r.kinds))
    if f != @inbounds(r.frozen[i])
        @inbounds r.frozen[i] = f
        _atomic_add!(mcnt, (2,), f ? -one(eltype(mcnt)) : one(eltype(mcnt)))
        _atomic_add!(mcnt, (3,), one(eltype(mcnt)))
    end
    return nothing
end

"""The fold hook, before event `k`'s trackers: the daughter `d` (with clusters: the record
target) copies the cell's columns (after the rules launch: a transitioning cell's state
rule has run), takes the next generation and its serial, and the event log takes the
division's record (`_lc_log!`; the cell's serial does not change in the round); a removed
cell and the daughter lose their links (their partners drop them)."""
@inline function _lc_fold!(a, c, k, d0)
    st = a.st
    # a removal's target is no daughter: it adds the sites and keeps its columns and links
    d = @inbounds(a.rec.removed[k]) ? Int32(0) : _lc_tgt(a, k, d0)
    # the cell and its daughter are in an event of the MCS: a creation skips their sites
    _lcc_busy!(a.cr, c, a.mcs)
    d > 0 && _lcc_busy!(a.cr, d, a.mcs)
    if d > 0
        map(_CopyColumn(c, d), a.cols)
        @inbounds st.cell.generation[d] += one(eltype(st.cell.generation))
        s = _lc_ser(a.cl, a, k)
        _birth!(a.births, d, s)
        _lc_log!(a.log, a.births, a.dv.acc, a.mcs, c, d, s)
    end
    @inbounds(a.rec.removed[k]) && map(_Unlink(c % Int32), a.links)
    d > 0 && map(_Unlink(d % Int32), a.links)
    return nothing
end

@inline _lc_ser(::Nothing, a, k) = _lc_rank(a, k)
@inline _lc_ser(cl, a, k) = @inbounds cl.b.ser[k]

"""The 0-based free rank of listed event `k`'s daughter (its serial offset), as the walk
finds the daughter (`_walk_daughter`)."""
@inline function _lc_rank(a, k)
    z = @inbounds a.stotals[_ALLOC_NO_DAUGHTERS]
    j = @inbounds a.first[k]
    return ifelse(k > z, j, -j - Int32(1))
end

"""Cell `c` loses every link: each partner drops `c` from its row (the store is
symmetric), then `c`'s row is cleared."""
struct _Unlink
    c::Int32
end
@inline function (u::_Unlink)(L)
    c = u.c
    for q in 1:size(L, 1)
        b = @inbounds L[q, c]
        b == 0 && continue
        for r in 1:size(L, 1)
            @inbounds(L[r, b]) == c && (@inbounds L[r, b] = zero(eltype(L)))
        end
        @inbounds L[q, c] = zero(eltype(L))
    end
    return nothing
end

# the daughter-kind rule: with rule-carrying events it also gets the firing rule's index
@inline function _daughter_kind(
        ::Val{false}, f::F, st, p, ctx, key, mcs, c, k, raw
    ) where {F}
    return f(st, p, ctx, key, mcs, c, k)
end
@inline function _daughter_kind(
        ::Val{true}, f::F, st, p, ctx, key, mcs, c, k, raw
    ) where {F}
    return f(st, p, ctx, key, mcs, c, k, _rule(raw))
end

# ---------------------------------------------------------------------------------------
# Cells: kinds, `divide!` and the statistics, one lane per listed event

"""Item `j` of `n`: when the round has events, item 1 folds the round's counts; each item
then applies its walked events `j, j + n, …` of a valid round."""
@inline function _lc_cells_item!(a, j, n)
    s = a.stotals
    E = @inbounds s[_ALLOC_EVENTS]
    ok = (@inbounds(s[_ALLOC_STATUS]) == 0) & (@inbounds(a.wtot[_WALK_STATUS]) == 0)
    m = Int(@inbounds a.wtot[_WALK_EVENTS])
    (j == 1 && E > 0) && _lc_round!(a, ok, E, m)
    ok || return nothing
    k = j
    while k <= m
        _lc_cell!(a, k)
        k += n
    end
    return nothing
end

"""The counts of a round with `E` events, `m` of them walked: the events that wait (whose
daughters or regions do not fit), the serial counter, the log counter and the frozen
mask's counts; an invalid round is counted. The serial counter and the log counter
advance by every daughter the scan allocated, so a daughter of an event that is not
walked leaves a gap in the serials and a hole in the log."""
@inline function _lc_round!(a, ok, E, m)
    acc = a.dv.acc
    if !ok
        Atomix.@atomic acc[_ACC_INVALID] += Int32(1)
        return nothing
    end
    Atomix.@atomic acc[_ACC_DEFERRED] += E - m % Int32
    listed = @inbounds a.stotals[_ALLOC_LISTED]
    listed > m && Atomix.@atomic acc[_ACC_REGIONS] += listed - m % Int32
    # bounds: the scan's totals have 7 entries
    taken = @inbounds a.stotals[_ALLOC_TAKEN]
    _lc_advance!(a.births, taken)
    _lc_advance_log!(a.log, taken)
    _lc_mask_fold!(a.refresh, a.dv, a.mcs)
    return nothing
end
@inline _lc_advance!(::Nothing, taken) = nothing
@inline _lc_advance!(b, taken) = (@inbounds b.next[1] += taken; nothing)
@inline _lc_advance_log!(::Nothing, taken) = nothing
# bounds: the log's `next` has 1 entry
@inline _lc_advance_log!(log, taken) = (@inbounds log.next[1] += Int64(taken); nothing)
@inline _lc_mask_fold!(::Nothing, dv, mcs) = nothing
@inline function _lc_mask_fold!(r, dv, mcs)
    d = Int64(@inbounds dv.mcnt[2])
    @inbounds dv.mask[1] += d
    @inbounds dv.mask[2] += d * Int64(mcs)
    @inbounds dv.mask[3] += Int64(1)
    @inbounds dv.mask[4] += Int64(@inbounds dv.mcnt[3])
    @inbounds dv.mcnt[2] = zero(eltype(dv.mcnt))
    @inbounds dv.mcnt[3] = zero(eltype(dv.mcnt))
    return nothing
end

"""Walked event `k`: the new kinds of the cell and its daughter, then `divide!` (a
cluster member's: `cluster_divide!` with its root's event), which reads the split's
trackers; its counts. A division without its daughter waits (a cluster's: counted once,
at its root)."""
@inline function _lc_cell!(a, k)
    st = a.st
    c = @inbounds a.list[k]
    # a held event changes nothing in this round (it replays in the second)
    _lc_held(a.rt, c) && return nothing
    # bounds: k ≤ the walked events ≤ the capacity, the length of the records
    removed = @inbounds a.rec.removed[k]
    d = removed ? Int32(0) : _lc_tgt(a, k, _lc_daughter(a, k))
    # bounds: c = list[k] is a cell id ≤ the capacity, the length of events
    raw = @inbounds a.events[c]
    e = _event(a.ruled, raw)
    acc = a.dv.acc
    if _transitions(e)
        @inbounds st.cell.kind[c] = a.rec.kn[k]
        Atomix.@atomic acc[_ACC_TRANSITIONS] += Int32(1)
    end
    e == EVENT_REMOVE && Atomix.@atomic acc[_ACC_REMOVALS] += Int32(1)
    if d > 0
        @inbounds st.cell.kind[d] = a.rec.kd[k]
        Atomix.@atomic acc[_ACC_DIVISIONS] += Int32(1)
        @inbounds(st.cell.volume[d]) == 0 && Atomix.@atomic acc[_ACC_EMPTY] += Int32(1)
        _lc_divide!(a.cl, a, c, d, raw)
    elseif _lc_waits(a.cl, st, c, e)
        # a division listed without its daughter (transitioning, or its cluster's): it waits
        Atomix.@atomic acc[_ACC_DEFERRED] += Int32(1)
    end
    _lc_root_died!(a.cl, st.cell, c, d, e)
    return nothing
end
@inline function _lc_divide!(::Nothing, a, c, d, raw)
    return _divide_rule!(a.ruled, a.divide!, a.st, a.p, a.ctx, a.key, a.mcs, c, d, raw)
end
@inline function _lc_divide!(cl, a, c, d, raw)
    _divides_with_cluster(_event(a.ruled, raw)) || return _lc_divide!(nothing, a, c, d, raw)
    r = @inbounds a.st.cell.cluster[c]
    return _divide_rule!(
        a.ruled, cl.divide!, a.st, a.p, a.ctx, a.key, a.mcs, c, d, @inbounds(a.events[r])
    )
end
@inline _lc_waits(::Nothing, st, c, e) = _base_event(e) == EVENT_DIVIDE
@inline function _lc_waits(cl, st, c, e)
    return _base_event(e) == EVENT_DIVIDE ||
        (_divides_with_cluster(e) && @inbounds(st.cell.cluster[c]) == c)
end

"""Sets the re-root flag when walked cell `c` or its target `d` is a root left empty
while its cluster has other members (removed, or all its sites went to its daughter)."""
@inline _lc_root_died!(::Nothing, cell, c, d, e) = nothing
@inline function _lc_root_died!(cl, cell, c, d, e)
    b = cl.b
    died = @inbounds(cell.volume[c]) == 0 && @inbounds(cell.cluster[c]) == c &&
        @inbounds(b.nlive[c]) > Int32(1)
    if d > 0 && _divides_with_cluster(e) && @inbounds(cell.volume[d]) == 0 &&
            @inbounds(cell.cluster[d]) == d
        r = @inbounds cell.cluster[c]
        died |= @inbounds(b.nmem[r]) > Int32(1)
    end
    died && (@inbounds b.flag[1] = Int32(1))
    return nothing
end

"""The daughter of listed event `k` (0 without one), as the walk finds it."""
@inline function _lc_daughter(a, k)
    r = _lc_rank(a, k) + Int32(1)
    return r > Int32(0) ? @inbounds(a.free[r]) : Int32(0)
end

@kernel function _lc_cells!(a, n)
    j = @index(Global, Linear)
    _lc_cells_item!(a, j, n)
end

"""Item `j` of `n`: in a valid round, the state rule (`transition!`) of each transitioning
cell among the walked events `j, j + n, …`, before the fold and the cells write any cell
column, so every rule reads the state before the round's writes."""
@inline function _lc_rules_item!(a, j, n)
    s = a.stotals
    # bounds: the scan's totals have 7 entries and the walk's wtot 3
    ok = (@inbounds(s[_ALLOC_STATUS]) == 0) & (@inbounds(a.wtot[_WALK_STATUS]) == 0)
    ok || return nothing
    # bounds: wtot has 3 entries
    m = Int(@inbounds a.wtot[_WALK_EVENTS])
    st = a.st
    k = j
    while k <= m
        # bounds: k ≤ m, the walked events ≤ the listed events ≤ the capacity, the length
        # of list
        c = @inbounds a.list[k]
        # bounds: c is a cell id ≤ the capacity, the length of events
        raw = @inbounds a.events[c]
        _transitions(_event(a.ruled, raw)) && !_lc_held(a.rt, c) && _transition_rule!(
            a.ruled, a.transition!, st, a.p, a.ctx, a.key, a.mcs, c % Int32, raw
        )
        k += n
    end
    return nothing
end

@kernel function _lc_rules!(a, n)
    j = @index(Global, Linear)
    _lc_rules_item!(a, j, n)
end

# ---------------------------------------------------------------------------------------
# Clusters: the launches over the slots (`_lc_prepare!`, `_lc_reroot!`). Each workgroup
# takes one contiguous block of the slots and its lanes stride through it, so a lane's
# neighbors write the next slots (a device) and a CPU thread writes one block (no slot
# of another thread's shares its cache line, but at the block's ends).

struct _LcTrigger end
struct _LcPrepare end
struct _LcPlane end
struct _LcMark end
struct _LcRewrite end

@kernel function _lc_slots!(a, op, n)
    g = @index(Group, Linear)
    l = @index(Local, Linear)
    _lc_slots_item!(op, a, g, l, prod(@groupsize()), n)
end

"""Lane `l` of workgroup `g` (`L` lanes, `n` items in all): the slots `lo + l, lo + l + L,
…` of the workgroup's block `lo + 1:hi`, a multiple of `L` slots long."""
function _lc_slots_item!(op, a, g, l, L, n)
    cap = length(a.events)
    per = cld(cld(cap, max(n ÷ L, 1)), L) * L
    lo = (g - 1) * per
    hi = min(lo + per, cap)
    c = lo + l
    while c <= hi
        _lc_slot!(op, a, c % Int32)
        c += L
    end
    return nothing
end

"""Trigger: `before`, `release` and the trigger of slot `c`, its normalized event code
(a cluster division at a member is dropped), its removal destination, and the reset of
its cluster scratch. In the second round of a removal into a cell (`_lc_replay`), only
the held event of `c`."""
@inline function _lc_slot!(::_LcTrigger, a, c)
    st = a.st
    b = a.cl.b
    replay = _lc_replay(a.rt, a)
    replay || _before!(a.before, c, st, a.p, a.ctx, a.key, a.mcs)
    _release!(a.release, st, c)
    if replay
        # bounds: c is a cell id ≤ the capacity, the length of the volume
        _lc_replay!(a.rt, a, c, @inbounds st.cell.volume[c])
    else
        e = EVENT_NONE
        if @inbounds(st.cell.volume[c]) > 0
            e = _lc_normalize(a, c, a.trigger(st, a.p, a.ctx, a.key, a.mcs, c) % Int32)
        end
        # bounds: c is a slot ≤ the capacity, the length of events
        @inbounds a.events[c] = e
        _lc_dest!(a.rt, a, c, e)
    end
    @inbounds b.nlive[c] = Int32(0)
    @inbounds b.nmem[c] = Int32(0)
    @inbounds b.head[c] = Int32(0)
    @inbounds b.root_a[c] = typemax(Int32)
    @inbounds b.root_b[c] = typemax(Int32)
    c == 1 && (@inbounds b.flag[1] = Int32(0))
    return nothing
end

"""Prepare: a dead slot is its own cluster; a live cell counts in its cluster's `nlive`,
sets the re-root flag when its root is dead, and joins its cluster's member list (and
`nmem`, unless removed) when the cluster divides."""
@inline function _lc_slot!(::_LcPrepare, a, c)
    cell = a.st.cell
    b = a.cl.b
    if @inbounds(cell.volume[c]) == 0
        @inbounds cell.cluster[c] = c
        return nothing
    end
    r = @inbounds cell.cluster[c]
    Atomix.@atomic b.nlive[r] += Int32(1)
    @inbounds(cell.volume[r]) == 0 && (@inbounds b.flag[1] = Int32(1))
    if _divides_with_cluster(_event(a.ruled, @inbounds a.events[r]))
        prev = Atomix.@atomicswap b.head[r] = c
        @inbounds b.nxt[c] = prev
        _event(a.ruled, @inbounds a.events[c]) != EVENT_REMOVE &&
            Atomix.@atomic b.nmem[r] += Int32(1)
    end
    return nothing
end

"""Plane: at root `c` (a lone cell is one), the plane of its division, before the count
reads its code: a cell division's (`_lc_plane_check`) or a cluster division's, from the
member lists of the prepare stage, with the cluster centroid (`cc`). A zero or non-finite
normal drops the division (`_lc_keep_plane!`); the members of a dropped cluster division
drop their own divisions in the count (`head` of the root stays set). Any other member
takes its own plane in the count.
"""
@inline function _lc_slot!(::_LcPlane, a, c)
    # bounds: c is a slot ≤ the capacity, the length of cluster and events
    @inbounds(a.st.cell.cluster[c]) == c || return nothing
    raw = @inbounds a.events[c]
    checked = if _divides_with_cluster(_event(a.ruled, raw))
        _lc_cluster_check(a.moments, a.cl, a, c, raw)
    else
        _lc_plane_check(a.moments, a, c, raw)
    end
    # bounds: as above
    checked != raw && (@inbounds a.events[c] = checked)
    return nothing
end
# a state without the moment trackers has no division (the trigger drops it)
@inline _lc_cluster_check(::Val{false}, cl, a, r, raw) = raw
@inline function _lc_cluster_check(::Val{true}, cl, a, r, raw)
    n, cK = _lc_cluster_plane(cl, a, r, raw)
    checked = _lc_keep_plane!(a, r, raw, n)
    if checked == raw
        for q in 1:length(cK)
            # bounds: q ≤ N, the rows of cc; r is a cell id ≤ the capacity, its columns
            @inbounds cl.b.cc[q, r] = cK[q]
        end
    end
    return checked
end

"""Mark: a live cell whose root is dead offers itself as the cluster's
new root (the lowest of the dead root's kind, and the lowest of any kind)."""
@inline function _lc_slot!(::_LcMark, a, c)
    cell = a.st.cell
    b = a.cl.b
    @inbounds(b.flag[1]) == 0 && return nothing
    @inbounds(cell.volume[c]) > 0 || return nothing
    r = @inbounds cell.cluster[c]
    ok = @inbounds(cell.volume[r]) > 0 && @inbounds(cell.cluster[r]) == r
    @inbounds b.ok[c] = ok
    if !ok
        @inbounds(cell.kind[c]) == @inbounds(cell.kind[r]) &&
            Atomix.@atomic b.root_a[r] min c
        Atomix.@atomic b.root_b[r] min c
    end
    return nothing
end

"""Rewrite: a dead slot is its own cluster; a live cell whose root is dead takes the new
root, which takes the dead root's cluster volume and surface."""
@inline function _lc_slot!(::_LcRewrite, a, c)
    cell = a.st.cell
    b = a.cl.b
    @inbounds(b.flag[1]) == 0 && return nothing
    if @inbounds(cell.volume[c]) == 0
        @inbounds cell.cluster[c] = c
        return nothing
    end
    @inbounds(b.ok[c]) && return nothing
    r = @inbounds cell.cluster[c]
    ra = @inbounds b.root_a[r]
    n = ra != typemax(Int32) ? ra : @inbounds(b.root_b[r])
    @inbounds cell.cluster[c] = n
    if n == c
        # c was a member, so its own entries are 0
        _lc_move!(a.cl.vol, c, r)
        _lc_move!(a.cl.surf, c, r)
    end
    return nothing
end
@inline _lc_move!(::Nothing, c, r) = nothing
@inline function _lc_move!(col, c, r)
    # bounds: c and r are cell ids ≤ the capacity, the length of the column
    @inbounds col[c] = col[r]
    @inbounds col[r] = zero(eltype(col))
    return nothing
end
