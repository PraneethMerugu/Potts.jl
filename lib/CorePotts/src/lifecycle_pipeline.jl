# The lifecycle pipeline: division, removal and kind transition through the allocation scan
# (`allocation_scan.jl`) and the site walk (`site_walk.jl`). Every checked MCS enqueues a
# fixed sequence of launches with no host decision on a device:
#
#   count     (the scan's tiles) `before`, `release` and the trigger of every slot; the
#             normalized event code per cell; event and free bits; tile counts
#   spine     the scan's totals (on the CPU a round without events ends here: the host
#             reads `totals[1]`, host memory)
#   compact   the event list; daughter `k` takes the `k`-th free slot; the longest prefix
#             of the divisions that fits proceeds, the rest wait; a transitioning division
#             that waits is listed without a daughter and still transitions
#   boxes     the exact boxes of the listed cells (one pass over the lattice)
#   regions   (one workgroup) the event records (new kind, daughter kind, plane normal and
#             centroid) by list position; the region sizes and their offsets. The longest
#             prefix of the list whose regions add up to fewer than `typemax(Int32)` sites
#             is walked; the other events wait for the next checked round and are counted
#             as deferred, as divisions whose daughters do not fit
#   pass 1    the tracker deltas of the new owners, from the unmodified lattice
#   pass 2    the new owners; `owner_changed` at every moved site; the frozen mask at
#             every visited site (the standard rule)
#   fold      per event: column copies, generation, serial and link cleanup of the cell
#             and its daughter, then the trackers
#   cells     per walked event: the kinds, `divide!` (after the fold: it reads the split's
#             trackers), the statistics; one lane advances the serial counter and folds
#             the round's counts
#
# The regions cannot fold into the scan (count, spine, compact): a region is the exact box
# of a cell whose event proceeds, so its size is known only after compaction has set the
# proceed bits and every workgroup of the box pass has added to the box, and the end of a
# launch is the only barrier across workgroups. So the box pass and the regions are two
# launches after compaction, nine in all.
#
# A quiet device MCS runs the same launches; their work items return at once. The
# statistics accumulate on the device (`dv.acc`, as the planner's) and are folded at the
# host read points (`_fold_lifecycle!`). A round whose scan or walk status is set changes
# nothing after the failing stage and is counted; the host throws at the next read point.
#
# Temporary routing: models outside the slice (`_pipeline_slice`) keep the planner
# (`lifecycle_planner.jl`). Removed before merge.
#
# Index bounds of the `@inbounds` below: a cell id (`c`, `d`, a link partner `b`) is ≤ the
# capacity, the length of every cell column and of `events`; a list position `k` is ≤ the
# listed events ≤ the capacity, the columns of the event records; a site `i` is ≤ the
# sites, the length of the frozen mask; `acc` has `_PIPE_NACC` entries, `mcnt` 3, `mask`
# 4, the scan's totals 7 and the walk's `wtot` 3; `next` (the serial counter) has 1.

# the planner's accumulators, the rounds whose scan or walk status was set, and the events
# that wait because their regions do not fit (also in the deferred count)
const _ACC_INVALID = _NACC + 1
const _ACC_REGIONS = _NACC + 2
const _PIPE_NACC = _NACC + 2

# The switch of the routing: off, every model keeps the planner (the planner's own tests
# turn it off). Removed before merge.
const _PIPELINE_ON = Ref(true)

"""
    _pipeline_slice(lc, st, ctx, sys, backend) -> Bool

Whether the lifecycle `lc` of a model with state `st`, run context `ctx` and system `sys`
runs through the pipeline on `backend`: a backend with 64-bit atomics (the walk adds
`Int64` moment partials; Metal keeps the planner), no clusters, no `pieces` columns, no
Euler columns, no conversion pass, no `rebuild!`, no custom frozen rule, the moment
trackers present, an `Int32` ownership, and every surface and contact count an integer
count over an unweighted symmetric relation. Every other model keeps the planner. Removed
before merge.
"""
function _pipeline_slice(lc::Lifecycle, st, ctx, sys, backend)   # removed before merge
    cell = st.cell
    return _PIPELINE_ON[] && _atomic64(backend) && !_has_clusters(st) && !_has_pieces(st) &&
        _euler_columns(cell) === nothing &&
        !haskey(cell, _CV_FROM) && lc.rebuild! === no_rebuild && !_custom_frozen(sys) &&
        haskey(cell, :m1) && eltype(st.ownership) === Int32 &&
        nsites(ctx.lattice) < typemax(Int32) && _pipeline_surface(cell, ctx) &&
        _pipeline_counts(_contact_counts(ctx), st)
end
function _pipeline_surface(cell, ctx)    # removed before merge
    (haskey(cell, :surface) && haskey(ctx, :surface)) || return true
    return eltype(cell.surface) <: Integer && _pipeline_relation(ctx.surface)
end
_pipeline_counts(::Nothing, st) = true    # removed before merge
function _pipeline_counts(cc::ContactCounts, st)    # removed before merge
    return all(x -> _pipeline_relation(x.relation), cc.counts) &&
        all(c -> eltype(c) <: Integer, _count_columns(st, cc))
end
function _pipeline_relation(r)    # removed before merge
    return r isa Relation && is_symmetric(r) && r.weights === nothing
end

"""The standard-rule refresh of the frozen mask, `(; frozen, kinds)`, when the mask follows
the state by frozen kinds; else `nothing`."""
function _lc_refresh(sys, m)
    (m isa MaskMobility && frozen_varies(sys) && frozen_kinds(sys) !== nothing) ||
        return nothing
    return (; m.frozen, kinds = frozen_kinds(sys))
end

"""
The pipeline of a lifecycle: the allocation scan and the site walk over the state, the
event records, the cells kernel, the device statistics and their host fold buffers (the
fields `dv`, `acc`, `acc_seen`, `mask` and `mask_seen` are read by `_fold_lifecycle!` as
the planner's). `items` bounds the items of a round's walk (`SiteWalk`; tests pass smaller
bounds).

The stages' arguments are converted once and follow the integrator (`sync_launch!`):
`launch` holds the objects they were converted from, the integrator's `(; st, ctx, key,
lc, refresh)` and `dv`, and `task` the task that converted them. A reconversion binds
the scan, the walk and `args` again to the integrator's objects and the pipeline's own
buffers (`scan`, `walk`, `events`, `rec`, `dv`).
"""
mutable struct LifecyclePipeline{S, W, H, A, K, DV, E, R, L}
    scan::S
    walk::W
    const hooks::H
    args::A             # every argument but `p` and `mcs`, converted once
    const cells!::K
    const items::Int    # work items of the cells kernel (the walk's grid)
    const dv::DV
    const events::E     # the normalized event code per cell
    const rec::R        # the event records by list position
    launch::L
    task::Task
    const acc::Vector{Int32}
    const acc_seen::Vector{Int32}
    const mask::Vector{Int64}
    const mask_seen::Vector{Int64}
    const flagh::Vector{Int32}
end

function LifecyclePipeline(
        backend, st, lc::Lifecycle, p, ctx, key, refresh; items = typemax(Int32)
    )
    N = ndims(ctx.lattice)
    cap = length(st.cell.kind)
    T = Exec.default_float(backend)
    z(E, dims...) = KernelAbstractions.zeros(backend, E, dims...)
    nsite = length(st.ownership)
    dv = (;
        acc = z(Int32, _PIPE_NACC), mask = z(Int64, 4),
        mcnt = z(_atomic64(backend) ? site_index_type(nsite) : Int32, 3),
    )
    rec = (;
        kn = z(Int32, cap), kd = z(Int32, cap), removed = z(Bool, cap),
        normal = z(T, N, cap), center = z(T, N, cap),
    )
    events = z(Int32, cap)
    o = (; st, ctx, key, lc, refresh)
    host = _lc_host(o, events, rec, dv)
    # the probes launch with the argument types of the rounds
    k = _groupsize_probe!(backend)
    round = (; p, mcs = 0)
    scan = AllocationScan(
        backend, cap; producer = (_lc_count, _with_round(_launch_args(k, host), round))
    )
    hooks = WalkHooks(; event = _lc_event!, site = _lc_site!, fold = _lc_fold!)
    rule = (
        _lc_record, _lc_owner,
        _with_round(_launch_args(k, merge(host, _lc_scan_args(scan, nothing))), round),
    )
    walk = SiteWalk(
        scan, ctx.lattice, st.ownership, st.cell.kind, _lc_trackers(st, ctx); rule, hooks,
        items
    )
    args = allocation_args(scan, merge(host, _lc_scan_args(scan, walk)))
    cells! = _lc_cells!(backend, walk.lanes)
    return LifecyclePipeline(
        scan, walk, hooks, args, cells!, walk.chunks * walk.lanes, dv, events, rec,
        merge(o, (; dv)), current_task(), zeros(Int32, _PIPE_NACC),
        zeros(Int32, _PIPE_NACC), zeros(Int64, 4), zeros(Int64, 4), zeros(Int32, 1)
    )
end

"""The host form of every stage argument but the scan's and the walk's results and `p`
and `mcs`: the integrator's objects `o = (; st, ctx, key, lc, refresh)`, the event codes,
the records and the device statistics."""
function _lc_host(o, events, rec, dv)
    st, lc = o.st, o.lc
    names = keys(st.cell)
    cols = Tuple(
        getfield(st.cell, k)
            for k in names
            if !(k in _LIFECYCLE_OWNED) && !_is_link_data(k) && !_is_scratch_column(k)
    )
    links = Tuple(getfield(st.cell, k) for k in names if _is_adjacency(k))
    return (;
        st, o.ctx, o.key, lat = o.ctx.lattice, events, rec, dv,
        before = lc.before, release = lc.release, trigger = lc.trigger, kind = lc.kind,
        daughter_kind = lc.daughter_kind, normal = _plane(lc.normal, eltype(rec.normal)),
        divide! = lc.divide!, transition! = lc.transition!,
        owner_changed = lc.owner_changed, ruled = lc.rules, cols,
        links, births = _births(st), o.refresh,
    )
end

"""The trackers the walk keeps (`SiteWalk`)."""
function _lc_trackers(st, ctx)
    return (;
        st.cell.volume, st.cell.anchor, st.cell.m1, st.cell.m2,
        contacts = _lc_contacts(st, ctx), sums = (),
    )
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
    host = _lc_host(o, D.events, D.rec, D.dv)
    scan = _reconvert(D.scan)
    st = o.st
    walk = _reconvert(
        D.walk, scan, o.ctx.lattice, st.ownership, st.cell.kind, _lc_trackers(st, o.ctx)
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

"""The scan's and the walk's results that the hooks read (the walk's status: `nothing`
while the walk is built)."""
function _lc_scan_args(scan, walk)
    return (;
        list = scan.list, first = scan.first, free = scan.free, stotals = scan.totals,
        wtot = walk === nothing ? scan.totals : walk.buffers.wtot,
    )
end

"""The contact counts the walk keeps: the surface over `ctx.surface` (no kind mask: every
other owner counts, as in the sweep) and the counts of `ctx.contact_counts` (kinds 0 to
63, as in the sweep)."""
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
            (x, col) -> (; count = col, x.relation, x.mask), cc.counts,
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
alone). Returns the number of launches: on the CPU a round without events ends after the
spine (two launches).
"""
function _run_pipeline!(D::LifecyclePipeline, lc::Lifecycle, st, p, ctx, key, mcs, backend)
    mcs % lc.every != 0 && return _run_before(lc.before, st, p, ctx, key, mcs, backend)
    a = _with_round(D.args, (; p, mcs = Int(mcs)))
    allocation_count!(D.scan, _lc_count, a)
    _alloc_spine_launch!(D.scan)
    _pipeline_quiet(backend, D) && return 2
    _alloc_compact_launch!(D.scan, _lc_listed, a)
    site_walk!(D.walk, _lc_record, _lc_owner, a, D.hooks)
    D.cells!(a, D.items; ndrange = D.items)
    return 9
end

# A round without events on the CPU: the scan's totals are host memory, and the
# launches before have completed
_pipeline_quiet(backend, D) = false
# bounds: the totals have 7 entries
_pipeline_quiet(::CPU, D) = @inbounds(D.scan.totals[_ALLOC_EVENTS]) == 0

"""Whether the last checked round had an event (the CPU: a read of host memory; a device:
one synchronizing read of 4 bytes, counted in `stats`)."""
_events_on(stats, ::CPU, D::LifecyclePipeline) = !_pipeline_quiet(CPU(), D)
function _events_on(stats, backend, D::LifecyclePipeline)
    sync!(stats, backend)
    counted_copy!(stats, D.flagh, 1, D.scan.totals, _ALLOC_EVENTS, 1)
    return D.flagh[1] != 0
end

# since the last fold: the rounds whose status was set, and the events that waited because
# their regions did not fit (the planner has neither)
_invalid_rounds(D) = 0
_invalid_rounds(D::LifecyclePipeline) = Int(D.acc[_ACC_INVALID] - D.acc_seen[_ACC_INVALID])
_region_waits(D) = 0
_region_waits(D::LifecyclePipeline) = Int(D.acc[_ACC_REGIONS] - D.acc_seen[_ACC_REGIONS])

# ---------------------------------------------------------------------------------------
# Count and compaction: the producers of the scan

"""The count's producer at slot `i`: `before`, `release`, then the trigger of a live
cell; stores the normalized event code. Returns `(event, daughters, free, fallback)`."""
@inline function _lc_count(a, i)
    st = a.st
    c = i % Int32
    _before!(a.before, c, st, a.p, a.ctx, a.key, a.mcs)
    _release!(a.release, st, c)
    v = @inbounds st.cell.volume[c]
    e = EVENT_NONE
    if v > 0
        e = _lc_normalize(a, a.trigger(st, a.p, a.ctx, a.key, a.mcs, c) % Int32)
    end
    @inbounds a.events[c] = e
    return _lc_wants(a.ruled, e, v == 0)
end

"""Compaction's producer at event slot `i`: the stored event (the trigger runs only in the
count)."""
@inline _lc_listed(a, i) = _lc_wants(a.ruled, @inbounds(a.events[i]), false)

"""`(event, daughters, free, fallback)` of event code `e`: a division wants one daughter,
and a transitioning division proceeds without it when it does not fit."""
@inline function _lc_wants(ruled, e, dead)
    ev = _event(ruled, e)
    divides = _base_event(ev) == EVENT_DIVIDE
    fallback = divides & ((ev & _TRANSITIONING) != Int32(0))
    return (e, Int32(divides), dead & (e == EVENT_NONE), fallback)
end

"""The trigger's value with the transition bit dropped from a non-division and a cluster
division made a plain event (each counted, thrown on the host)."""
@inline function _lc_normalize(a, raw)
    ruled = a.ruled
    e = _event(ruled, raw)
    if _bad_transition(e)
        Atomix.@atomic a.dv.acc[_ACC_BADTRANS] += Int32(1)
        e = _base_event(e)
        raw = _with_rule(ruled, e, raw)
    end
    if _base_event(e) == EVENT_DIVIDE_CLUSTER
        Atomix.@atomic a.dv.acc[_ACC_NOCLUSTER] += Int32(1)
        raw = _with_rule(ruled, _undivided(e), raw)
    end
    return raw
end

# ---------------------------------------------------------------------------------------
# The walk's rule and hooks

"""The event hook (regions): the record of listed event `k` (cell `c`, daughter `d`):
the new kind (the `kind` hook of a transition, else the cell's kind), whether it is
removed and, with a daughter, the daughter's kind, the plane normal and the centroid."""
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
    if d > 0
        @inbounds rec.kd[k] = _daughter_kind(
            a.ruled, a.daughter_kind, st, a.p, a.ctx, a.key, a.mcs, c % Int32, kn, raw
        ) % Int32
        n = a.normal(st, a.p, a.ctx, a.key, a.mcs, c % Int32)
        T = eltype(rec.normal)
        V = T(@inbounds st.cell.volume[c])
        for q in 1:length(n)
            @inbounds rec.normal[q, k] = n[q]
            @inbounds rec.center[q, k] = T(st.cell.m1[q, c]) / V
        end
    end
    return nothing
end

"""The event data of listed event `k` from its record (the walk's `f`)."""
@inline function _lc_record(a, c, k, d)
    N = ndims(a.lat)
    rec = a.rec
    return (;
        c = c % Int32, d = d % Int32, kn = @inbounds(rec.kn[k]), kd = @inbounds(rec.kd[k]),
        removed = @inbounds(rec.removed[k]), lat = a.lat,
        normal = ntuple(q -> @inbounds(rec.normal[q, k]), Val(N)),
        center = ntuple(q -> @inbounds(rec.center[q, k]), Val(N)),
        anchor = anchor(a.st.cell, c, Val(N)),
    )
end

"""The new owner and kind of site `x` of event cell `e.c` (the walk's `g`): the medium for
a removal; for a division the daughter on the positive side of the plane through the
centroid, as the planner's partition; else the cell with its new kind."""
@inline function _lc_owner(e, i, x)
    e.removed && return (Int32(0), Int32(0))
    if e.d > 0
        N = ndims(e.lat)
        T = eltype(e.normal)
        δ = min_image(e.lat, x, e.anchor)
        offset = embed(e.lat, ntuple(q -> T(δ[q]) - e.center[q], Val(N)))
        side = zero(T)
        for q in 1:N
            side += T(offset[q]) * e.normal[q]
        end
        side > 0 && return (e.d, e.kd)
    end
    return (e.c, e.kn)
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
        Atomix.@atomic mcnt[2] += f ? -one(eltype(mcnt)) : one(eltype(mcnt))
        Atomix.@atomic mcnt[3] += one(eltype(mcnt))
    end
    return nothing
end

"""The fold hook, before event `k`'s trackers: a transitioning cell runs its state rule
(`transition!`), then the daughter `d` copies the cell's columns, takes the next
generation and its serial; a removed cell and the daughter lose their links (their
partners drop them)."""
@inline function _lc_fold!(a, c, k, d)
    st = a.st
    raw = @inbounds a.events[c]
    _transitions(_event(a.ruled, raw)) && _transition_rule!(
        a.ruled, a.transition!, st, a.p, a.ctx, a.key, a.mcs, c % Int32, raw
    )
    if d > 0
        map(_CopyColumn(c, d), a.cols)
        @inbounds st.cell.generation[d] += one(eltype(st.cell.generation))
        _birth!(a.births, d, _lc_rank(a, k))
    end
    @inbounds(a.rec.removed[k]) && map(_Unlink(c % Int32), a.links)
    d > 0 && map(_Unlink(d % Int32), a.links)
    return nothing
end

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
daughters or regions do not fit), the serial counter and the frozen mask's counts; an
invalid round is counted. The serial counter advances by every daughter the scan
allocated, so a daughter of an event that is not walked leaves a gap in the serials."""
@inline function _lc_round!(a, ok, E, m)
    acc = a.dv.acc
    if !ok
        Atomix.@atomic acc[_ACC_INVALID] += Int32(1)
        return nothing
    end
    Atomix.@atomic acc[_ACC_DEFERRED] += E - m % Int32
    listed = @inbounds a.stotals[_ALLOC_LISTED]
    listed > m && Atomix.@atomic acc[_ACC_REGIONS] += listed - m % Int32
    _lc_advance!(a.births, @inbounds a.stotals[_ALLOC_TAKEN])
    _lc_mask_fold!(a.refresh, a.dv, a.mcs)
    return nothing
end
@inline _lc_advance!(::Nothing, taken) = nothing
@inline _lc_advance!(b, taken) = (@inbounds b.next[1] += taken; nothing)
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

"""Walked event `k`: the new kinds of the cell and its daughter, then `divide!`, which
reads the split's trackers; its counts."""
@inline function _lc_cell!(a, k)
    st = a.st
    c = @inbounds a.list[k]
    d = _lc_daughter(a, k)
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
        _divide_rule!(a.ruled, a.divide!, st, a.p, a.ctx, a.key, a.mcs, c, d, raw)
    elseif _base_event(e) == EVENT_DIVIDE
        # a transitioning division listed without its daughter: it waits
        Atomix.@atomic acc[_ACC_DEFERRED] += Int32(1)
    end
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
