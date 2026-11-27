# A site conversion pass (`ConvertPass`) through the allocation scan (`allocation_scan.jl`)
# and the site walk (`site_walk.jl`). An event is the `from` cell of an entity; its record
# target is the entity's live `to` (added to), or a speculative free slot (set) when it
# has none and the pass has a `fresh` kind. Every pass enqueues a fixed sequence of
# launches with no host decision on a device:
#
#   prepare   (slots) the round's entities: each live cell's cluster slot is held; an
#             entity with a live `from` stores its `to` and bids for `from` (the highest
#             entity wins, as the planner's)
#   count     (the scan's tiles) the event of every `from`: none when its `to` is itself
#             an event cell this round (it waits: an add target must not change)
#   spine     the scan's totals (on the CPU a round without events ends here)
#   compact   the event list: the events with a live `to` first, then those that want a
#             slot; the `k`-th takes the `k`-th free slot; the longest prefix that fits
#             proceeds, the rest wait (deferred)
#   boxes     the exact boxes of the listed cells
#   regions   the event records (target, its kind) and the region offsets
#   decide    (pass-2 shape, nothing moves) `decide` once at each site of a walked event;
#             the marks, the per-event counts and the lowest converted site
#   release   (slots, only after a decide that wants a fresh slot) the reference reset
#   pre       per walked event with conversions: the slot's kind, generation, serial,
#             cluster, links and defaults (`init!`), then `transfer!`
#   writes    (two pass-2 shapes, only with `writes!`) the exact sums of the compound
#             writes, as the planner's
#   pass 1    the tracker deltas of the new owners (a marked site goes to the target)
#   pass 2    the new owners; `owner_changed` at every moved site
#   fold      the event cells' and the slots' trackers; join: the live targets' trackers
#   cells     the round's counts and the serial counter; the write sums of the touched
#             slots, added once
#   clusters  (slots, three launches, only after a round that converted) re-rooting and
#             the cluster volume, as the planner's
#
# A slot that receives no site stays free: it gets no generation and no defaults, and its
# serial is skipped. The pipeline lives in the run context (`_CV_CTX`), one per pass, so it
# follows the integrator; a pass called without it (outside the slice, `_convert_slice`)
# runs the planner's pass.
#
# Index bounds of the `@inbounds` below: a cell id (`c`, `f`, `t`, `r`, `d`, a cluster id)
# is ≤ the capacity, the length of every cell column and every per-cell buffer; a list
# position `k` is ≤ the listed events ≤ the capacity; a site `i` is ≤ the sites, the length
# of the marks; `gate`, `wn` and `next` have 1 entry, `acc` 2, the flags 4, the scan's
# totals 7 and the walk's `wtot` 3.

const _CV_CTX = Symbol("#convert")
const _CVA_INVALID = 1      # acc: the rounds whose scan or walk status was set
const _CVA_REGIONS = 2      # acc: the events that waited because their regions did not fit
const _CVA_N = 2

"""The run-context entry of the conversion pipelines, by pass name (adapted to `nothing`:
no kernel reads it)."""
struct ConvertHandle{P <: NamedTuple}
    pipes::P
end
Adapt.adapt_structure(to, ::ConvertHandle) = nothing

"""
    _convert_slice(ph, st, ctx, backend) -> Bool

Whether pass `ph` on state `st` with run context `ctx` runs through the pipeline on
`backend`: a backend with 64-bit atomics, the pass scratch present, the moment trackers,
an `Int32` ownership, every surface and contact count an integer count over an
unweighted symmetric relation, no Euler columns, no `pieces` and no cluster surface, and
every compound write into a float or integer column. Every other pass keeps the planner's.
Removed with the planner's pass.
"""
function _convert_slice(ph::ConvertPass, st, ctx, backend)
    cell = st.cell
    _PIPELINE_ON[] && _atomic64(backend) && !_FLOAT_ATOMICS[] || return false
    (haskey(cell, _CV_FROM) && haskey(cell, :m1)) || return false
    (eltype(st.ownership) === Int32 && nsites(ctx.lattice) < typemax(Int32)) ||
        return false
    (_has_pieces(st) || _euler_columns(cell) !== nothing) && return false
    haskey(cell, :cluster_surface) && return false
    (_pipeline_surface(cell, ctx) && _pipeline_counts(_contact_counts(ctx), st)) ||
        return false
    dsts = map(P -> P(st), ph.wcols)
    all(d -> _wfloat(eltype(d)) || eltype(d) <: Integer, dsts) || return false
    return size(getfield(cell, _CV_WEXP), 1) >= length(dsts)
end

"""
    convert_contexts(phases, st, p, ctx, key, backend) -> NamedTuple

The run-context entry of the conversion pipelines of `phases` (`(;)` when no pass is in
the slice), built once per integrator after the rest of `ctx`.
"""
function convert_contexts(phases::Phases, st, p, ctx, key, backend)
    pipes = (;)
    for e in phases.mcs
        for t in (e isa Repeat ? e.entries : (e,))
            t isa Tuple || continue
            for ph in t
                ph isa ConvertPass || continue
                K = _cv_name(ph)
                haskey(pipes, K) && throw(
                    ArgumentError("two conversion passes are named `$K`; name each one")
                )
                _convert_slice(ph, st, ctx, backend) || continue
                D = ConvertPipeline(backend, st, ph, p, ctx, key)
                pipes = merge(pipes, NamedTuple{(K,)}((D,)))
            end
        end
    end
    isempty(pipes) && return (;)
    return NamedTuple{(_CV_CTX,)}((ConvertHandle(pipes),))
end
_cv_name(::ConvertPass{K}) where {K} = K

# the pipeline of pass `K` in the run context, or `nothing`
@inline function _cv_pipeline(ctx::NamedTuple, ::Val{K}) where {K}
    haskey(ctx, _CV_CTX) || return nothing
    pipes = getfield(ctx, _CV_CTX).pipes
    return haskey(pipes, K) ? getfield(pipes, K) : nothing
end
_cv_pipeline(ctx, ::Val) = nothing
# the run context without the pipelines (what the stages and the model's functions read)
@inline _cv_strip(ctx::NamedTuple{N}) where {N} = NamedTuple{_cv_names(Val(N))}(ctx)
_cv_names(::Val{N}) where {N} = filter(!=(_CV_CTX), N)

"""
The pipeline of one conversion pass: the allocation scan and the site walk over the
state, its per-cell buffers, its kernels and its device statistics (`dv.acc`, read by
`_fold_converts!`). The stages' arguments are converted once and follow the integrator
as the lifecycle pipeline's (`sync_launch!`): `launch` holds the objects they were
converted from, `(; st, ctx, key)` (the context without the pipelines), and `task` the
task that converted them. `stamp` numbers the rounds (the prepare stage's marks).
"""
mutable struct ConvertPipeline{S, W, H, A, K, B, L}
    scan::S
    walk::W
    const hooks::H      # (; walk, decide, wexp, wsum)
    args::A
    const kernels::K    # (; prepare!, release!, pre!, cells!, mark!, root!, tail!)
    const items::Int
    const bufs::B
    launch::L
    task::Task
    stamp::Int32
    const acc::Vector{Int32}
    const acc_seen::Vector{Int32}
end

function ConvertPipeline(backend, st, ph::ConvertPass, p, ctx, key)
    cap = length(st.cell.kind)
    z(E, dims...) = KernelAbstractions.zeros(backend, E, dims...)
    I = eltype(getfield(st.cell, _CV_FIRST))
    bufs = (;
        src = z(Int64, cap), held = z(Int32, cap), eto = z(Int32, cap),
        events = z(Int32, cap), ent = z(Int32, cap), tgt = z(Int32, cap),
        to = z(Int32, cap), kt = z(Int32, cap), cnt = z(Int32, cap),
        low = _walk_fill(backend, typemax(I), cap), gate = z(Int32, 1),
        seen = z(Int32, cap), list = z(Int32, cap), wn = z(Int32, 1),
        acc = z(Int32, _CVA_N),
    )
    o = (; st, ctx = _cv_strip(ctx), key)
    host = _cv_host(o, ph, bufs, backend)
    k = _groupsize_probe!(backend)
    round = (; p, mcs = 0, stamp = Int32(0))
    scan = AllocationScan(
        backend, cap; producer = (_cv_count, _with_round(_launch_args(k, host), round))
    )
    hooks = (;
        walk = WalkHooks(; event = _cv_event!, target = _cv_target, site = _cv_site!),
        decide = WalkHooks(; site = _cv_decide!),
        wexp = WalkHooks(; site = _cv_wexp!), wsum = WalkHooks(; site = _cv_wsum!),
    )
    a0 = _with_round(_launch_args(k, merge(host, _lc_scan_args(scan, nothing))), round)
    lat, tr = o.ctx.lattice, _lc_trackers(st, o.ctx)
    M = _scan_lanes(backend, _probe_groupsize(backend, nsites(lat)))
    pp = _walk_params(scan, lat, st.ownership, st.cell.kind, tr, 1, 1; targets = true)
    gs(g, h) = _walk_groupsize(backend, Val(M), pp, _cv_record, g, a0, h)
    L = min(
        M, gs(_cv_owner, hooks.walk), gs(_cv_keep, hooks.decide),
        gs(_cv_keep, hooks.wexp), gs(_cv_keep, hooks.wsum)
    )
    walk = SiteWalk(
        scan, lat, st.ownership, st.cell.kind, tr, L, M;
        rule = (_cv_record, _cv_owner, a0), hooks = hooks.walk
    )
    args = allocation_args(scan, merge(host, _lc_scan_args(scan, walk)))
    l = walk.lanes
    kernels = (;
        prepare! = _cv_prepare!(backend, l), release! = _cv_release!(backend, l),
        pre! = _cv_pre!(backend, l), cells! = _cv_cells!(backend, l),
        mark! = _cv_mark!(backend, l), root! = _cv_root!(backend, l),
        tail! = _cv_tail!(backend, l),
    )
    return ConvertPipeline(
        scan, walk, hooks, args, kernels, walk.chunks * walk.lanes, bufs, o,
        current_task(), Int32(0), zeros(Int32, _CVA_N), zeros(Int32, _CVA_N)
    )
end

"""The host form of every stage argument but the scan's and the walk's results, `p`,
`mcs` and `stamp`: the integrator's objects `o = (; st, ctx, key)`, the pass's functions
and the pipeline's buffers."""
function _cv_host(o, ph::ConvertPass, bufs, backend)
    st = o.st
    sc = _cv(st)
    cell = st.cell
    dsts = map(P -> P(st), ph.wcols)
    cvol = haskey(cell, :cluster_volume) ? cell.cluster_volume : nothing
    return (;
        st, o.ctx, o.key, lat = o.ctx.lattice, cv = bufs,
        entity = ph.entity, decide = ph.decide, init! = ph.init!, transfer! = ph.transfer!,
        writes! = ph.writes!, owner_changed = ph.owner_changed, release = ph.release,
        fresh = ph.fresh, links = map(L -> L(st), ph.links), births = _births(st),
        clusters = _has_clusters(st) ? cell.cluster : nothing, cvol,
        mark = sc.site, flag = sc.flag,
        cl = (; flag = bufs.gate, sc.okc, sc.rootA, sc.rootB),
        wsc = (; sc.wexp, sc.wflag, sc.wsum, sc.wslo, sc.wshi),
        wdst = dsts, wjs = ntuple(identity, Val(length(dsts))),
        wL = _reduce_bits(length(st.ownership)), paired = Val(_paired(backend)),
    )
end

# The identity check of the stages' arguments before each pass (`_launch_holds`): `o` is
# `(; st, ctx, key)`, the context without the pipelines.
function sync_launch!(D::ConvertPipeline, ph::ConvertPass, o)
    _launch_holds(D.launch, D.task, o) || Base.invokelatest(_relaunch!, D, ph, o)
    return nothing
end
function _relaunch!(D::ConvertPipeline, ph::ConvertPass, o)
    backend = D.scan.backend
    host = _cv_host(o, ph, D.bufs, backend)
    scan = _reconvert(D.scan)
    st = o.st
    walk = _reconvert(
        D.walk, scan, o.ctx.lattice, st.ownership, st.cell.kind, _lc_trackers(st, o.ctx)
    )
    full = merge(host, _lc_scan_args(scan, walk))
    _handoff!(backend, full)
    _handoff!(backend, _alloc_host(scan))
    _handoff!(backend, walk.buffers)
    D.scan, D.walk = scan, walk
    D.args = allocation_args(scan, full)
    D.launch = o
    D.task = current_task()
    return nothing
end

function Base.show(io::IO, D::ConvertPipeline)
    return print(io, "ConvertPipeline(", D.scan, ", ", D.walk, ")")
end

# ---------------------------------------------------------------------------------------
# Host orchestration (enqueue only)

"""
Enqueue pass `ph` of MCS `mcs` through its pipeline `D`, whose stage arguments hold state
`st` (`sync_launch!`). Returns the number of launches: on the CPU a round without events
ends after the spine (three launches), and the release and the cluster launches run only
when their gates are set.
"""
function _run_convert!(D::ConvertPipeline, ph::ConvertPass, st, p, mcs, backend)
    D.stamp = D.stamp == typemax(Int32) ? Int32(1) : D.stamp + Int32(1)
    a = _with_round(D.args, (; p, mcs = Int(mcs), stamp = D.stamp))
    kn, cap, items = D.kernels, D.scan.capacity, D.items
    kn.prepare!(a; ndrange = cap)
    allocation_count!(D.scan, _cv_count, a)
    _alloc_spine_launch!(D.scan)
    _pipeline_quiet(backend, D) && return 3
    _alloc_compact_launch!(D.scan, _cv_listed, a)
    w, h = D.walk, D.hooks
    _walk_regions_launch!(w, h.walk, a)
    _walk_pass2_launch!(w, _cv_record, _cv_keep, a, h.decide)
    n = 7
    if ph.release !== nothing && _cv_on(backend, _cv(st).flag, _FLAG_ALLOCATE)
        kn.release!(a; ndrange = cap)
        n += 1
    end
    kn.pre!(a, items; ndrange = items)
    if ph.writes! !== nothing
        _walk_pass2_launch!(w, _cv_record, _cv_keep, a, h.wexp)
        _walk_pass2_launch!(w, _cv_record, _cv_keep, a, h.wsum)
        n += 2
    end
    _walk_pass1_launch!(w, _cv_record, _cv_owner, a)
    _walk_pass2_launch!(w, _cv_record, _cv_owner, a, h.walk)
    _walk_fold_launch!(w, h.walk, a)
    _walk_join_launch!(w, h.walk, a)
    kn.cells!(a, items; ndrange = items)
    n += 6
    if _has_clusters(st) && _cv_on(backend, D.bufs.gate, 1)
        kn.mark!(a; ndrange = cap)
        kn.root!(a; ndrange = cap)
        kn.tail!(a; ndrange = cap)
        n += 3
    end
    return n
end

# whether gate entry `j` may be set: on the CPU a read of host memory (the launches before
# have completed); a device enqueues the gated launches (their work items return at once)
_cv_on(backend, v, j) = true
# bounds: j is an entry of the gate or flag vector
_cv_on(::CPU, v, j) = @inbounds(v[j]) != 0

# ---------------------------------------------------------------------------------------
# Prepare, count and compaction

"""Slot `c`: item 1 clears the round's flags and gates; a live cell holds its cluster's
slot; an entity with a live `from` stores its `to` (live, else 0) and bids for `from`."""
@inline function _cv_prepare_item!(a, c)
    cv = a.cv
    if c == 1
        @inbounds a.flag[_FLAG_CONVERTED] = zero(eltype(a.flag))
        @inbounds a.flag[_FLAG_ALLOCATE] = zero(eltype(a.flag))
        @inbounds cv.gate[1] = Int32(0)
        @inbounds cv.wn[1] = Int32(0)
    end
    st = a.st
    vol = st.cell.volume
    @inbounds(vol[c]) > 0 || return nothing
    _cv_hold!(a.clusters, cv.held, c, a.stamp)
    ok, f, t = a.entity(st, a.p, a.ctx, a.key, a.mcs, c % Int32)
    ok || return nothing
    _live_slot(vol, f) || return nothing
    t = _live_slot(vol, t) ? Int32(t) : Int32(0)
    t == f && return nothing
    @inbounds cv.eto[c] = t
    Atomix.@atomic cv.src[f] max ((Int64(a.stamp) << 32) | Int64(c))
    return nothing
end
@inline _cv_hold!(::Nothing, held, c, stamp) = nothing
@inline _cv_hold!(cluster, held, c, stamp) = (@inbounds held[cluster[c]] = stamp; nothing)

"""The entity that won `from` cell `f` this round, its `to`, and whether it has an event
(a live `to`, or a `fresh` kind for a slot)."""
@inline function _cv_winner(a, f)
    s = @inbounds a.cv.src[f]
    (s >> 32) % Int32 == a.stamp || return Int32(0), Int32(0), false
    r = (s & Int64(typemax(UInt32))) % Int32
    t = @inbounds a.cv.eto[r]
    return r, t, (t > Int32(0)) | (a.fresh > Int32(0))
end

"""The count's producer at slot `i`: the event of `from` cell `i` (1 with a live `to`, 2
for a slot; none while its `to` is an event cell itself); stores it with its entity and
`to`. Returns `(event, daughters, free)`: a free slot is dead and holds no cluster."""
@inline function _cv_count(a, i)
    cv = a.cv
    v = @inbounds a.st.cell.volume[i]
    e = Int32(0)
    if v > 0
        r, t, on = _cv_winner(a, i)
        if on && !((t > Int32(0)) && _cv_winner(a, t)[3])
            e = ifelse(t > Int32(0), Int32(1), Int32(2))
            @inbounds cv.ent[i] = r
            @inbounds cv.tgt[i] = t
        end
    end
    @inbounds cv.events[i] = e
    free = (v == 0) & (@inbounds(cv.held[i]) != a.stamp)
    return (e, Int32(e == Int32(2)), free)
end

"""Compaction's producer at event slot `i`: the stored event."""
@inline function _cv_listed(a, i)
    e = @inbounds a.cv.events[i]
    return (e, Int32(e == Int32(2)), false)
end

@kernel function _cv_prepare!(a)
    c = @index(Global, Linear)
    _cv_prepare_item!(a, c)
end

# ---------------------------------------------------------------------------------------
# The walk's rule and hooks

"""The event hook (regions): event cell `c`'s target (its slot `d`, else its live `to`)
and the target's kind; the counts of the decide stage cleared."""
@inline function _cv_event!(a, c, k, d)
    cv = a.cv
    t = @inbounds cv.tgt[c]
    @inbounds cv.to[c] = ifelse(d > 0, d % Int32, t)
    @inbounds cv.kt[c] = d > 0 ? a.fresh : @inbounds(a.st.cell.kind[t]) % Int32
    @inbounds cv.cnt[c] = Int32(0)
    @inbounds cv.low[c] = typemax(eltype(cv.low))
    return nothing
end

"""The record target: the slot (set), else the live `to` (added to)."""
@inline function _cv_target(a, c, k, d)
    d > 0 && return (d % Int32, false)
    return (@inbounds(a.cv.tgt[c]), true)
end

"""The event data of event cell `c` (the walk's `f`)."""
@inline function _cv_record(a, c, k, d)
    cv = a.cv
    return (;
        c = c % Int32, t = @inbounds(cv.to[c]),
        kc = @inbounds(a.st.cell.kind[c]) % Int32, kt = @inbounds(cv.kt[c]),
        mark = a.mark,
    )
end

"""The new owner and kind of site `i` of event cell `e.c` (the walk's `g`): the target
at a site the decide stage marked, else the cell."""
@inline function _cv_owner(e, i, x)
    @inbounds(e.mark[i]) != 0 && return (e.t, e.kt)
    return (e.c, e.kc)
end
"""No site moves (the decide and write stages)."""
@inline _cv_keep(e, i, x) = (e.c, e.kc)

"""The decide stage's site hook at site `i` of event cell `c`: `decide` once, with the
entity's `to` (0 for a slot, as the planner's); the mark, the count, the lowest site and
the flags."""
@inline function _cv_decide!(a, i, x, c, n, κ)
    cv = a.cv
    t = @inbounds cv.tgt[c]
    m = in_domain(a.lat, i) && a.decide(a.st, a.p, a.ctx, a.key, a.mcs, i, c, t)
    @inbounds a.mark[i] = Int32(m)
    m || return nothing
    Atomix.@atomic cv.cnt[c] += Int32(1)
    Atomix.@atomic cv.low[c] min (i % eltype(cv.low))
    Atomix.@atomic a.flag[_FLAG_CONVERTED] += one(eltype(a.flag))
    t == 0 && Atomix.@atomic a.flag[_FLAG_ALLOCATE] += one(eltype(a.flag))
    return nothing
end

"""Pass 2's site hook: the ownership hook at a moved site."""
@inline function _cv_site!(a, i, x, c, n, κ)
    n != c && _owner_changed!(a.owner_changed, a.st, i)
    return nothing
end

# The write stages' site hooks: `writes!` at each marked site, with the event's target;
# `created` at the lowest converted site of an event whose target is its slot
@inline function _cv_write_site!(a, i, c, acc::A) where {A}
    @inbounds(a.mark[i]) != 0 || return nothing
    cv = a.cv
    created = (@inbounds(cv.tgt[c]) == 0) & (@inbounds(cv.low[c]) == i % eltype(cv.low))
    a.writes!(a.st, a.p, a.ctx, a.key, a.mcs, i, c, @inbounds(cv.to[c]), created, acc)
    return nothing
end
@inline function _cv_wexp!(a, i, x, c, n, κ)
    return _cv_write_site!(a, i, c, _WriteExpList(_WriteExp(a.wsc), a.cv))
end
@inline function _cv_wsum!(a, i, x, c, n, κ)
    return _cv_write_site!(a, i, c, _WriteSum(a.wsc, a.wL, a.paired))
end

"""The exponent pass's accumulator: `_WriteExp`, and the first write into a float slot
lists the slot (`seen`, `list`, `wn`), so the cells stage adds each sum once."""
struct _WriteExpList{M, C}
    m::M
    cv::C
end
@inline function cv_write!(w::_WriteExpList, ::Val{j}, dst, idx, v) where {j}
    ((0 < idx) & (idx <= length(dst))) || return nothing
    _wfloat(eltype(dst)) || return nothing
    cv = w.cv
    # bounds: 0 < idx ≤ length(dst) ≤ the capacity (a cell column, or a model variable's
    # slot 1); the list has the capacity's length and takes each slot once
    if @inbounds(cv.seen[idx]) == 0 && (Atomix.@atomicswap cv.seen[idx] = Int32(1)) == 0
        q = Atomix.@atomic cv.wn[1] += Int32(1)
        @inbounds cv.list[q] = idx % Int32
    end
    return cv_write!(w.m, Val(j), dst, idx, v)
end

# ---------------------------------------------------------------------------------------
# Release, pre, cells

"""The reference reset at slot `c`, after a decide that wants a fresh slot (as the
planner's: before any slot takes a cell)."""
@inline function _cv_release_item!(a, c)
    @inbounds(a.flag[_FLAG_ALLOCATE]) == 0 && return nothing
    a.release(a.st, c % Int32)
    return nothing
end
@kernel function _cv_release!(a)
    c = @index(Global, Linear)
    _cv_release_item!(a, c)
end

"""Whether the round's scan and walk are valid."""
@inline function _cv_valid(a)
    return (@inbounds(a.stotals[_ALLOC_STATUS]) == 0) &
        (@inbounds(a.wtot[_WALK_STATUS]) == 0)
end

"""Item `j` of `n`: the walked events `j, j + n, …` with conversions; a slot becomes a
cell of the `fresh` kind (generation, serial, the entity's cluster, no links, its
defaults), then `transfer!` with the count."""
@inline function _cv_pre_item!(a, j, n)
    _cv_valid(a) || return nothing
    m = Int(@inbounds a.wtot[_WALK_EVENTS])
    k = j
    while k <= m
        _cv_pre_event!(a, k)
        k += n
    end
    return nothing
end
@inline function _cv_pre_event!(a, k)
    cv = a.cv
    c = @inbounds a.list[k]
    cnt = @inbounds cv.cnt[c]
    cnt > 0 || return nothing
    st = a.st
    Atomix.@atomic cv.gate[1] max Int32(1)
    r = @inbounds cv.ent[c]
    d = _lc_daughter(a, k)
    if d > 0
        cell = st.cell
        @inbounds cell.kind[d] = a.fresh
        @inbounds cell.generation[d] += one(eltype(cell.generation))
        _birth!(a.births, d, _lc_rank(a, k))
        _cv_cluster!(a.clusters, d, r)
        map(_Unlink(d % Int32), a.links)
        a.init!(st, a.p, a.ctx, a.key, a.mcs, d % Int32, a.fresh)
    end
    _cv_transfer!(a.transfer!, a, r, c, @inbounds(cv.to[c]), cnt)
    return nothing
end
@inline _cv_cluster!(::Nothing, d, r) = nothing
@inline _cv_cluster!(cl, d, r) = (@inbounds cl[d] = cl[r]; nothing)
@inline _cv_transfer!(::Nothing, a, r, f, t, n) = nothing
@inline function _cv_transfer!(tr::F, a, r, f, t, n) where {F}
    tr(a.st, a.p, a.ctx, a.key, a.mcs, r, f, t, n)
    return nothing
end
@kernel function _cv_pre!(a, n)
    j = @index(Global, Linear)
    _cv_pre_item!(a, j, n)
end

"""Item `j` of `n`: item 1 counts the round (an invalid round; the events whose slot or
regions do not fit; the serial counter advances past every slot taken); each item adds
the write sums of its listed slots `j, j + n, …` once and clears them."""
@inline function _cv_cells_item!(a, j, n)
    s = a.stotals
    E = @inbounds s[_ALLOC_EVENTS]
    (j == 1 && E > 0) && _cv_round!(a, _cv_valid(a), E)
    cv = a.cv
    w = Int(@inbounds cv.wn[1])
    q = j
    while q <= w
        c = @inbounds cv.list[q]
        _cv_wfold_body!(c, a.wdst, a.wjs, a.wsc, a.wL, a.paired)
        _cv_wzero_body!(c, a.wsc)
        @inbounds cv.seen[c] = Int32(0)
        q += n
    end
    return nothing
end
@inline function _cv_round!(a, ok, E)
    acc = a.cv.acc
    if !ok
        Atomix.@atomic acc[_CVA_INVALID] += Int32(1)
        return nothing
    end
    listed = @inbounds a.stotals[_ALLOC_LISTED]
    m = @inbounds a.wtot[_WALK_EVENTS]
    E > listed && Atomix.@atomic a.flag[_FLAG_DEFERRED] += (E - listed) % eltype(a.flag)
    listed > m && Atomix.@atomic acc[_CVA_REGIONS] += (listed - m) % Int32
    _lc_advance!(a.births, @inbounds a.stotals[_ALLOC_TAKEN])
    return nothing
end
@kernel function _cv_cells!(a, n)
    j = @index(Global, Linear)
    _cv_cells_item!(a, j, n)
end

# The cluster trackers after a round that converted (the planner's bodies, gated on
# `gate`): mark, root, then the cluster volume and the re-rooting scratch reset
@kernel function _cv_mark!(a)
    c = @index(Global, Linear)
    _dcluster_mark_body!(c, a.cl, 1, a.st.cell)
end
@kernel function _cv_root!(a)
    c = @index(Global, Linear)
    _dcluster_root_body!(c, a.cl, 1, a.st.cell, a.cvol, nothing)
end
@kernel function _cv_tail!(a)
    c = @index(Global, Linear)
    _cv_tail_item!(a, c)
end
@inline function _cv_tail_item!(a, c)
    a.cvol === nothing || _dcluster_volume_body!(c, a.cl, 1, a.st.cell, a.cvol)
    @inbounds a.cl.rootA[c] = typemax(Int32)
    @inbounds a.cl.rootB[c] = typemax(Int32)
    return nothing
end

# ---------------------------------------------------------------------------------------
# Host read points

"""Fold the conversion pipelines' device counts of integrator `integ` (read points, as
`_fold_lifecycle!`): throws on a round whose scan or walk status was set; `report =
false` drops the counts."""
function _fold_converts!(integ; report::Bool = true)
    ctx = integ.ctx
    ctx isa NamedTuple && haskey(ctx, _CV_CTX) || return nothing
    stats = _stats(integ)
    foreach(D -> _fold_convert!(stats, D, report), values(getfield(ctx, _CV_CTX).pipes))
    return nothing
end
function _fold_convert!(stats, D::ConvertPipeline, report)
    counted_copy!(stats, D.acc, D.bufs.acc)
    invalid = Int(D.acc[_CVA_INVALID] - D.acc_seen[_CVA_INVALID])
    D.acc_seen .= D.acc
    (report && invalid > 0) && throw(
        AssertionError(
            "@convert: $invalid round(s) with an invalid allocation or site walk; the " *
                "state is not consistent (internal error: please report it)"
        )
    )
    return nothing
end
