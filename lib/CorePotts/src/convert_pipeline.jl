# A site conversion pass (`ConvertPass`) through the allocation scan (`allocation_scan.jl`)
# and the site walk (`site_walk.jl`). An event is the `from` cell of an entity; its record
# target is the entity's live `to` (added to), or a free slot (set) when it has none and
# the pass has a `fresh` kind. Every candidate decides first, with no slot; then only the
# events that convert a site are listed again, and only those slot events take a slot and
# a serial (in the order of the `from` ids). An add target may itself be an event cell of
# the round: chains and cycles convert at once, from the state at the start of the pass.
# Every pass enqueues a fixed sequence of launches with no host decision on a device:
#
#   prepare   (slots) the round's entities: each live cell's cluster slot is held; an
#             entity with a live `from` stores its `to` and bids for `from` (the highest
#             entity wins); the decide counts cleared; with
#             pieces, every live `to` aimed at
#   count     (the scan's tiles) the candidate of every `from`: an add event with a live
#             `to`, else a slot event (only with a `fresh` kind); with pieces, an aimed
#             cell that is no candidate as a target-only entry; no slots; the last
#             workgroup runs the spine, the scan's totals (on the CPU, a round without
#             candidates ends here: the totals are host memory)
#   compact   the candidate list
#   boxes     the exact boxes of the listed cells
#   regions   the region offsets (the regions past the walk's bound wait)
#   decide    (pass-2 shape, nothing moves) `decide` once at each site of a walked
#             candidate, with `to = 0` for a slot event; the marks, the per-event counts,
#             the lowest converted site and (with pieces) the walked targets that receive
#             a site
#   middle    (slots) the candidates that wait counted; the reference reset after a
#             decide that wants a fresh slot; the boxes of the entries that convert
#             nothing and receive nothing emptied
#   count     the events that convert a site: the add events, then the slot events, each
#             in id order; the `k`-th slot event takes the `k`-th free slot, and the rest
#             are deferred; with pieces, the walked targets that receive a site and
#             convert nothing as target-only entries; the spine
#   compact   the event list (a sub-list of the walked candidates, so its regions fit)
#   regions   on the decide stage's boxes: the event records (target, its kind); with
#             pieces, an add event whose target is not walked waits (it keeps its sites)
#   pre       per walked event: the slot's kind, generation, serial, cluster, links and
#             defaults (`init!`), then `transfer!`
#   writes    (only with `writes!`, per float part of the written columns) the exact
#             sums of the compound writes: two pass-2 shapes, then the fold of a part
#             before the last (the cells stage adds the last)
#   pass 1    the tracker deltas of the new owners (a site its cell marked goes to the
#             target)
#   pass 2    the new owners; `owner_changed` at every moved site (a site moved into a
#             walked add target carries another cell's mark: it stays)
#   labeling  (four launches, only with pieces) the pieces of the walked cells and their
#             targets (`origin`: a site was its event cell's when the cell marked it, or
#             when no cell marked it and the cell still owns it)
#   fold      the event cells' and the slots' trackers; join: the live targets' trackers
#   cells     the round's counts and the serial counter; the write sums of the touched
#             slots, added once; the boxes of the deferred events emptied
#   clusters  (slots, three launches, with clusters) re-rooting, as the lifecycle's: a
#             new root takes the dead root's cluster volume and surface (mark and root
#             return at once when no slot converted; tail resets the root scratch)
#
# A slot event takes a slot only when it converts a site, so no slot or serial is spent on
# an event that converts nothing. The pipeline lives in the run context (`_CV_CTX`), one
# per pass, so it follows the integrator; every pass runs through it.
#
# Index bounds of the `@inbounds` below: a cell id (`c`, `f`, `t`, `r`, `d`, a cluster id)
# is ≤ the capacity, the length of every cell column and every per-cell buffer; a list
# position `k` is ≤ the listed events ≤ the capacity; a site `i` is ≤ the sites, the length
# of the marks; `gate`, `wn` and `next` have 1 entry, `wait` 2, `acc` 3, the flags 2, the
# scan's totals 7 and the walk's `wtot` 3.

const _CV_CTX = Symbol("#convert")
const _CVA_INVALID = 1      # acc: the rounds whose scan or walk status was set
const _CVA_REGIONS = 2      # acc: the events that waited because their regions did not fit
const _CVA_DEFERRED = 3     # acc: the slot events that converted and found no free slot
const _CVA_N = 3

"""The run-context entry of the conversion pipelines, by pass name (adapted to `nothing`:
no kernel reads it)."""
struct ConvertHandle{P <: NamedTuple}
    pipes::P
end
Adapt.adapt_structure(to, ::ConvertHandle) = nothing

"""
    convert_contexts(phases, st, p, ctx, key, backend) -> NamedTuple

The run-context entry of the conversion pipelines of `phases` (`(;)` without a pass), built
once per integrator after the rest of `ctx`.
"""
function convert_contexts(phases::Phases, st, p, ctx, key, backend)
    pipes = (;)
    names = ()
    for e in phases.mcs
        for t in (e isa Repeat ? e.entries : (e,))
            t isa Tuple || continue
            for ph in t
                ph isa ConvertPass || continue
                K = _cv_name(ph)
                K in names && throw(
                    ArgumentError("two conversion passes are named `$K`; name each one")
                )
                names = (names..., K)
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
task that converted them. `stamp` numbers the rounds (the prepare stage's marks). The
counts are Int64, so they do not wrap between read points. `items` bounds the items of a
round's walk (`SiteWalk`; tests pass smaller bounds to make candidates wait).
"""
mutable struct ConvertPipeline{S, W, H, A, K, B, L}
    scan::S
    walk::W
    const hooks::H      # (; walk, decide, low, wexp, wsum, wparts)
    args::A
    # (; prepare!, middle!, pre!, wpart!, cells!, mark!, root!, tail!)
    const kernels::K
    const items::Int
    const bufs::B
    launch::L
    task::Task
    stamp::Int32
    const acc::Vector{Int64}
    const acc_seen::Vector{Int64}
    const flagh::Vector{Int32}      # the CPU probe's count (`_cv_candidates`)
end

function ConvertPipeline(
        backend, st, ph::ConvertPass, p, ctx, key; items = nothing
    )
    cap = length(st.cell.kind)
    haskey(st.cell, :m1) || throw(
        ArgumentError(
            "a `@convert_sites` pass needs the moment trackers (the cell column `m1`): add \
            `init_moments(σ, lattice, capacity)` to the cell state"
        )
    )
    haskey(st.cell, _CV_FIRST) || throw(
        ArgumentError(
            "a `@convert_sites` pass needs its scratch in the state: add the slots of \
            `convert_scratch(dims, capacity; writes)`"
        )
    )
    _cv_wscratch_check(getfield(st.cell, _CV_WEXP), length(ph.wcols))
    _cv_wtype_check(ph.wcols, st)
    z(E, dims...) = KernelAbstractions.zeros(backend, E, dims...)
    I = eltype(getfield(st.cell, _CV_FIRST))
    # with pieces: the round's possible add targets (`aim`), the walked targets that
    # receive a site (`hit`), both by stamp
    pc = _has_pieces(st) ? (; aim = z(Int32, cap), hit = z(Int32, cap)) : nothing
    bufs = (;
        src = z(Int32, cap), held = z(Int32, cap), eto = z(Int32, cap),
        events = z(Int32, cap), ent = z(Int32, cap), tgt = z(Int32, cap),
        to = z(Int32, cap), kt = z(Int32, cap), cnt = _sum_zeros(backend, I, cap),
        low = _key_fill(backend, typemax(I), cap), gate = z(Int32, 1),
        seen = z(Int32, cap), list = z(Int32, cap), wn = z(Int32, 1),
        wait = z(Int32, 2), acc = z(Int64, _CVA_N), pc,
    )
    o = (; st, ctx = _cv_strip(ctx), key)
    host = _cv_host(o, ph, bufs, backend)
    lat, tr = o.ctx.lattice, _lc_trackers(st, o.ctx)
    N = ndims(lat)
    # The probes launch with the argument types of the rounds, so the kernels they compile
    # are the rounds': the scan's and the walk's results and the walk's boxes are empty
    # stand-ins of their types until both are built (kept alive in `stand`: converted
    # arguments hold no reference)
    sb = _alloc_params(backend, 1, 1, 1)
    stand = merge(
        _lc_probe_args(backend, nsites(lat)),
        _cv_walk_args(sb, _walk_empty_boxes(backend, N, 1, site_index_type(nsites(lat))))
    )
    a0 = _with_round(
        _launch_args(_groupsize_probe!(backend), merge(host, stand)),
        (; p, mcs = 0, stamp = Int32(0), wpart = Val(1))
    )
    Ms = _scan_lanes(backend, _probe_groupsize(backend, cap))
    # the count and the compaction of the candidates, then of the events
    gp(f::F, c::C) where {F, C} = _kernel_groupsize(backend, Val(Ms), f, a0, c)
    C0 = GC.@preserve stand min(
        Ms, gp(_cv_count, _cv_listed), gp(_cv_event_count, _cv_slot_count)
    )
    C = _lanes_at_least(backend, C0)
    Ls = _lanes_at_least(backend, min(C, _alloc_words(cap)))
    scan = AllocationScan(backend, cap, Ls, Ms, C)
    hooks = (;
        walk = WalkHooks(;
            event = _cv_event!, target = _cv_target, site = _cv_site!, origin = _cv_origin
        ),
        decide = WalkHooks(; site = _cv_decide!), low = WalkHooks(; site = _cv_low!),
        wexp = WalkHooks(; site = _cv_wexp!), wsum = WalkHooks(; site = _cv_wsum!),
        wparts = Val(_cv_nparts(map(P -> P(st), ph.wcols))),
    )
    M = _scan_lanes(backend, _probe_groupsize(backend, nsites(lat)))
    pp = _walk_params(scan, lat, st.ownership, st.cell.kind, tr, 1, 1; targets = true)
    # every kernel a round launches, and no other: the walk with its own hooks; the
    # regions and pass 2 of the decide stage; pass 2 alone of the other stages
    gs(h, R) = _walk_groupsize(backend, Val(M), pp, _cv_record, _cv_keep, a0, h, R)
    walk = GC.@preserve stand begin
        L = min(
            M, _walk_groupsize(backend, Val(M), pp, _cv_record, _cv_owner, a0, hooks.walk),
            gs(hooks.decide, Val(true)), _cv_low_groups(bufs.low, gs, hooks)
        )
        # the write rounds run (and compile) only for a pass with writes: without them
        # the hooks call `nothing`, which a device compiler refuses even where it never
        # runs
        if ph.writes! !== nothing
            L = min(L, gs(hooks.wexp, Val(false)), gs(hooks.wsum, Val(false)))
        end
        L = _lanes_at_least(backend, L)
        SiteWalk(
            scan, lat, st.ownership, st.cell.kind, tr, L, M;
            rule = (_cv_record, _cv_owner, a0), hooks = hooks.walk, items
        )
    end
    wa = _cv_walk_args(scan, walk.buffers.boxes)
    args = allocation_args(scan, merge(host, _lc_scan_args(scan, walk), wa))
    l = walk.lanes
    kernels = (;
        prepare! = _cv_prepare!(backend, l), middle! = _cv_middle!(backend, l),
        pre! = _cv_pre!(backend, l), wpart! = _cv_wpart!(backend, l),
        cells! = _cv_cells!(backend, l),
        mark! = _cv_mark!(backend, l), root! = _cv_root!(backend, l),
        tail! = _cv_tail!(backend, l),
    )
    return ConvertPipeline(
        scan, walk, hooks, args, kernels, walk.chunks * walk.lanes, bufs, o,
        current_task(), Int32(0), zeros(Int64, _CVA_N), zeros(Int64, _CVA_N),
        zeros(Int32, 1)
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
    cols = _lc_cluster_columns(st, o.ctx)
    return (;
        st, o.ctx, o.key, lat = o.ctx.lattice, cv = bufs,
        entity = ph.entity, decide = ph.decide, init! = ph.init!, transfer! = ph.transfer!,
        writes! = ph.writes!, owner_changed = ph.owner_changed, release = ph.release,
        fresh = ph.fresh, links = map(L -> L(st), ph.links), births = _births(st),
        clusters = _has_clusters(st) ? cell.cluster : nothing, mark = sc.site,
        flag = sc.flag,
        # the lifecycle's re-rooting arguments (`_lc_slot!`): the scratch, gated on
        # `gate`, and the cluster columns the walk keeps
        cl = (;
            b = (; flag = bufs.gate, ok = sc.okc, root_a = sc.rootA, root_b = sc.rootB),
            vol = cols.volume, surf = cols.surface,
        ),
        wsc = (; sc.wexp, sc.wflag, sc.wsum, sc.wslo, sc.wshi),
        wdst = dsts, wjs = ntuple(identity, Val(length(dsts))),
        wL = _reduce_bits(length(st.ownership)), paired = Val(true),
        # the negative control of the write sums (tests only): float atomics
        watomic = Val(_FLOAT_ATOMICS[]),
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
    full = merge(host, _lc_scan_args(scan, walk), _cv_walk_args(scan, walk.buffers.boxes))
    _handoff!(backend, full)
    _handoff!(backend, _alloc_host(scan))
    _handoff!(backend, walk.buffers)
    D.scan, D.walk = scan, walk
    D.args = allocation_args(scan, full)
    D.launch = o
    D.task = current_task()
    return nothing
end
# a deep copy converts again, its scan and walk too, at its first pass (see
# `_never_current`)
Base.deepcopy_internal(D::ConvertPipeline, d::IdDict) = _deepcopy_unconverted(D, d)

# the walk's boxes (`boxes`, the stand-in before the walk is built) and the scan's proceed
# bits, which the middle and cells stages read
_cv_walk_args(scan, boxes) = (; boxes, proceed = scan.proceed_words)

function Base.show(io::IO, D::ConvertPipeline)
    return print(io, "ConvertPipeline(", D.scan, ", ", D.walk, ")")
end

# ---------------------------------------------------------------------------------------
# Host orchestration (enqueue only)

"""
Enqueue pass `ph` of MCS `mcs` through its pipeline `D`, whose stage arguments hold state
`st` (`sync_launch!`). Returns the number of launches. On the CPU the first count is the
round's probe (its last workgroup runs the spine): the scan's totals are host memory, so
a round without candidates ends after it (two launches, `_cv_candidates`). A device
enqueues every launch with no host wait or read (D-233: 0 syncs, 0 transfers, 0 B per
MCS). Every later launch has a size fixed by the pipeline, and the events of the second
count are a subset of the candidates (a candidate that converts a site, or a target-only
entry that the first count listed), so with no candidate or no event they find empty
lists and change nothing. The compound writes take three launches per float part of the
written columns (`_cv_nparts`), less one: the last part's sums are added by the cells
stage. Every round that reaches them enqueues the three cluster launches of a model with
clusters: the work items of `mark` and `root` return at once when their gate is not set,
and `tail` writes the reset values of the root scratch again. Site indices of 64 bits add
one launch after the decide stage (`_cv_low_launch!`).
"""
function _run_convert!(D::ConvertPipeline, ph::ConvertPass, st, p, mcs, backend, stats)
    D.stamp = D.stamp == typemax(Int32) ? Int32(1) : D.stamp + Int32(1)
    a = _with_round(D.args, (; p, mcs = Int(mcs), stamp = D.stamp, wpart = Val(1)))
    kn, cap, items, scan = D.kernels, D.scan.capacity, D.items, D.scan
    kn.prepare!(a; ndrange = cap)
    allocation_count!(scan, _cv_count, a)
    _cv_candidates(stats, backend, scan, D.flagh) || return 2
    _alloc_compact_launch!(scan, _cv_listed, a)
    w, h = D.walk, D.hooks
    _walk_regions_launch!(w, h.decide, a)
    _walk_pass2_launch!(w, _cv_record, _cv_keep, a, h.decide)
    nl = _cv_low_launch!(D.bufs.low, w, a, h)
    kn.middle!(a; ndrange = cap)
    allocation_count!(scan, _cv_event_count, a)
    _alloc_compact_launch!(scan, _cv_slot_count, a)
    _walk_relist_launch!(w, h.walk, a)
    kn.pre!(a, items; ndrange = items)
    n = 11 + nl
    if ph.writes! !== nothing
        parts = ntuple(Val, h.wparts)
        n += sum(map(_CvWritePart(D, p, mcs, h.wparts), parts))
    end
    _walk_pass1_launch!(w, _cv_record, _cv_owner, a)
    _walk_pass2_launch!(w, _cv_record, _cv_owner, a, h.walk)
    _walk_label_launch!(w, h.walk, a)
    _walk_fold_launch!(w, h.walk, a)
    _walk_join_launch!(w, h.walk, a)
    # the cells stage adds the sums of the last part of the writes
    al = _with_round(D.args, (; p, mcs = Int(mcs), stamp = D.stamp, wpart = h.wparts))
    kn.cells!(al, items; ndrange = items)
    n += 5 + _walk_label_launches(w)
    if _has_clusters(st)
        kn.mark!(a; ndrange = cap)
        kn.root!(a; ndrange = cap)
        kn.tail!(a; ndrange = cap)
        n += 3
    end
    return n
end

# Whether the round may have a candidate (`_run_convert!`). On the CPU the probe
# (`_scan_events`) reads the scan's totals, which are host memory (the launches before have
# completed): free, and a round without candidates ends there. A device does not wait or
# read (D-233; D-365's lifecycle probe does not apply to `@convert_sites`): its later
# launches find empty lists.
_cv_candidates(stats, backend, scan, flagh) = true
function _cv_candidates(stats, backend::CPU, scan, flagh)
    return _scan_events(stats, backend, scan, flagh)
end

# the number of float parts of the compound writes: the most parts of a written column (an
# integer column counts as one part)
_cv_nparts(dsts::Tuple) = maximum(d -> something(_nparts(eltype(d)), 1), dsts; init = 1)

"""The write launches of part `k` of `P` (`_run_convert!`): the exponent and the sums
passes, then, for a part before the last, the fold of the part's sums
(`_cv_wpart!`). Returns the number of launches."""
struct _CvWritePart{D, Q, M, P}
    D::D
    p::Q
    mcs::M
    last::P
end
function (r::_CvWritePart)(part::Val{k}) where {k}
    D = r.D
    w, h = D.walk, D.hooks
    a = _with_round(D.args, (; r.p, mcs = Int(r.mcs), stamp = D.stamp, wpart = part))
    _walk_pass2_launch!(w, _cv_record, _cv_keep, a, h.wexp)
    _walk_pass2_launch!(w, _cv_record, _cv_keep, a, h.wsum)
    part === r.last && return 2
    D.kernels.wpart!(a, D.items; ndrange = D.items)
    return 3
end

# ---------------------------------------------------------------------------------------
# Prepare, count and compaction

"""Slot `c`: item 1 clears the round's flags, gates and wait counts; the decide count and
lowest site of `c` cleared; a live cell holds its cluster's slot; an entity with a live
`from` stores its `to` (live, else 0) and bids for `from`: an atomic max of its slot into
`src[from]`, which the count stage reads and clears (`_cv_count`). With pieces, a live
`to` is aimed at (`_cv_aim!`)."""
@inline function _cv_prepare_item!(a, c)
    cv = a.cv
    if c == 1
        @inbounds a.flag[_FLAG_CONVERTED] = zero(eltype(a.flag))
        @inbounds a.flag[_FLAG_ALLOCATE] = zero(eltype(a.flag))
        @inbounds cv.gate[1] = Int32(0)
        @inbounds cv.wn[1] = Int32(0)
        @inbounds cv.wait[1] = Int32(0)
        @inbounds cv.wait[2] = Int32(0)
    end
    @inbounds cv.cnt[c] = zero(eltype(cv.cnt))
    @inbounds cv.low[c] = typemax(eltype(cv.low))
    st = a.st
    vol = st.cell.volume
    @inbounds(vol[c]) > 0 || return nothing
    _cv_hold!(a.clusters, cv.held, c, a.stamp)
    ok, f, t = a.entity(st, a.p, a.ctx, a.key, a.mcs, c % Int32)
    ok || return nothing
    _live_slot(vol, f) || return nothing
    t = _live_slot(vol, t) ? t % Int32 : Int32(0)
    t == f && return nothing
    @inbounds cv.eto[c] = t
    Atomix.@atomic cv.src[f] max c % Int32
    _cv_aim!(cv.pc, t, a.stamp)
    return nothing
end
@inline _cv_hold!(::Nothing, held, c, stamp) = nothing
@inline _cv_hold!(cluster, held, c, stamp) = (@inbounds held[cluster[c]] = stamp; nothing)

# Pieces. The labeling counts an add target's pieces only when the target is walked
# (`_walk_lane_push!`): its own region holds the sites it keeps. Every live `to` of an
# entity is aimed at in the prepare stage (every writer stores the same stamp), and the
# count lists an aimed cell that is not a candidate as a target-only entry (3), which
# decides nothing. The decide stage marks each walked target that receives a site
# (`hit`); the second count lists a hit target that converts nothing as a target-only
# entry. An add event whose target the second walk does not reach (a slot event with no
# free slot) waits: it keeps its sites (`_cv_target`). Without pieces nothing is aimed.
@inline _cv_aim!(::Nothing, t, stamp) = nothing
@inline function _cv_aim!(pc, t, stamp)
    # bounds: t is 0 or a live cell id ≤ the capacity, the length of aim
    t > Int32(0) && (@inbounds pc.aim[t] = stamp)
    return nothing
end
# bounds (both): a cell id ≤ the capacity, the length of aim and hit
@inline _cv_aimed(::Nothing, c, stamp) = false
@inline _cv_aimed(pc, c, stamp) = @inbounds(pc.aim[c]) == stamp
@inline _cv_hit(::Nothing, c, stamp) = false
@inline _cv_hit(pc, c, stamp) = @inbounds(pc.hit[c]) == stamp
@inline _cv_hit!(::Nothing, a, t) = nothing
@inline function _cv_hit!(pc, a, t)
    # bounds: t is 0 or a live cell id ≤ the capacity, the length of hit
    (t > Int32(0) && _walk_touched(a, t)) && (@inbounds pc.hit[t] = a.stamp)
    return nothing
end

"""The entity that won `from` cell `f` this round, its `to`, and whether it has an event
(a live `to`, or a `fresh` kind for a slot)."""
@inline function _cv_winner(a, f)
    r = @inbounds a.cv.src[f]
    r == Int32(0) && return Int32(0), Int32(0), false
    t = @inbounds a.cv.eto[r]
    return r, t, (t > Int32(0)) | (a.fresh > Int32(0))
end

"""The candidates' count producer at slot `i`: the candidate of `from` cell `i` (1 with a
live `to`, 2 for a slot event), else 3 for an aimed live cell (with pieces); stores it with
its entity and `to`, and clears the bids for `i` (the count calls this once at every slot,
the last read of `src[i]` in the round). Returns `(event, daughters, free)`: the decide
stage takes no slot."""
@inline function _cv_count(a, i)
    cv = a.cv
    v = @inbounds a.st.cell.volume[i]
    e = Int32(0)
    if v > 0
        r, t, on = _cv_winner(a, i)
        if on
            e = ifelse(t > Int32(0), Int32(1), Int32(2))
            @inbounds cv.ent[i] = r
            @inbounds cv.tgt[i] = t
        elseif _cv_aimed(cv.pc, i, a.stamp)
            e = Int32(3)
            @inbounds cv.tgt[i] = Int32(0)
        end
    end
    # bounds: a scan slot `i` is a cell id, ≤ the capacity, the length of src and events
    @inbounds cv.src[i] = Int32(0)
    @inbounds cv.events[i] = e
    return (e, Int32(0), false)
end

"""The candidates' compaction producer at slot `i`: the stored candidate."""
# bounds: a scan slot `i` is a cell id, ≤ the capacity
@inline _cv_listed(a, i) = (@inbounds(a.cv.events[i]), Int32(0), false)

"""The events' producer at slot `i` (compaction): the candidate of `from` cell `i` when it
converts a site, a slot event with one slot; else a target-only entry (3) when a walked
event converts a site into `i` (with pieces). Returns `(event, daughters, free)`: a free
slot is dead and holds no cluster."""
@inline function _cv_slot_count(a, i)
    cv = a.cv
    # bounds: a scan slot `i` is a cell id, ≤ the capacity
    hit = ifelse(_cv_hit(cv.pc, i, a.stamp), Int32(3), Int32(0))
    e = ifelse(@inbounds(cv.cnt[i]) > Int32(0), @inbounds(cv.events[i]), hit)
    free = (@inbounds(a.st.cell.volume[i]) == 0) & (@inbounds(cv.held[i]) != a.stamp)
    return (e, Int32(e == Int32(2)), free)
end
"""The events' count producer at slot `i`: `_cv_slot_count`; slot 1 (evaluated once) adds
the decide round's waiting candidates (`_cv_middle_item!`, 0 in an invalid round) to the
counts, the only writer of `acc`. It reads only the pipeline's buffers, which the scan's
group size probe has."""
@inline function _cv_event_count(a, i)
    if i == 1
        # bounds: acc has `_CVA_N` entries, wait 2
        @inbounds a.cv.acc[_CVA_REGIONS] += Int64(@inbounds a.cv.wait[1])
    end
    return _cv_slot_count(a, i)
end

@kernel function _cv_prepare!(a)
    c = @index(Global, Linear)
    _cv_prepare_item!(a, c)
end

# ---------------------------------------------------------------------------------------
# The walk's rule and hooks

"""The event hook (the event list's regions): event cell `c`'s target (its slot `d`, else
its live `to`; `c` itself for a target-only entry, which converts nothing) and the
target's kind."""
@inline function _cv_event!(a, c, k, d)
    cv = a.cv
    on = @inbounds(cv.cnt[c]) > Int32(0)
    u = ifelse(d > 0, d % Int32, ifelse(on, @inbounds(cv.tgt[c]), c % Int32))
    @inbounds cv.to[c] = u
    # bounds: u is c, a live `to` or a slot, a cell id ≤ the capacity
    @inbounds cv.kt[c] = d > 0 ? a.fresh : @inbounds(a.st.cell.kind[u]) % Int32
    return nothing
end

"""The record target: the slot (set), else the live `to` (added to); none for a
target-only entry. With pieces, an add event whose target is not walked waits: its
target becomes itself (it keeps its sites) and it is counted."""
@inline function _cv_target(a, c, k, d)
    d > 0 && return (d % Int32, false)
    cv = a.cv
    t = @inbounds cv.to[c]
    t == c && return (Int32(0), false)
    _cv_reached(cv.pc, a, t) && return (t, true)
    @inbounds cv.to[c] = c % Int32
    @inbounds cv.kt[c] = @inbounds(a.st.cell.kind[c]) % Int32
    Atomix.@atomic cv.wait[2] += Int32(1)
    return (Int32(0), false)
end
@inline _cv_reached(::Nothing, a, t) = true
@inline _cv_reached(pc, a, t) = _walk_touched(a, t)

"""The labeling's `origin`: site `i` of event cell `c`'s region, owned by `q` after the
round, was `c`'s before it when `c` marked it, or when `q` is `c` and no cell marked it
(the marks of a walked cell's sites are this round's, `_cv_owner`)."""
@inline function _cv_origin(a, i, c, q)
    # bounds: i is a site of the lattice, ≤ the length of the marks
    m = @inbounds a.mark[i]
    return (m == c) | ((m == Int32(0)) & (q == c))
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

"""
The new owner and kind of site `i` of event cell `e.c` (the walk's `g`): the target at a
site that `e.c` decided to convert, else the cell. A site that the round moved into `e.c`
(a walked add target) carries another cell's mark: pass 2 keeps it.

The marks are not reset between rounds. They need not be: every site that the walk reads
here was decided in this round. The second list is a sub-list of the decided prefix, and
its regions use the boxes of the decide stage, so each site in a region is a site of a
decided cell (the decide stage wrote its mark, `c` or 0) or a site moved into it by
another decided cell this round (marked with that cell's id).
"""
@inline function _cv_owner(e, i, x)
    @inbounds(e.mark[i]) == e.c && return (e.t, e.kt)
    return (e.c, e.kc)
end
# its decision at a site is fixed for the round (the marks), so pass 2 replays pass 1; a
# site moved into `e.c` holds `e.c` as its new owner and stays, as here
_walk_replays(::typeof(_cv_owner)) = Val(true)
# the kind of new owner `n` (`_cv_owner`'s; `t ≠ c`)
@inline _walk_replay_kind(::typeof(_cv_owner), e, n) = ifelse(n == e.c, e.kc, e.kt)
"""No site moves (the decide and write stages)."""
@inline _cv_keep(e, i, x) = (e.c, e.kc)

"""The decide stage's site hook at site `i` of event cell `c`: `decide` once, with the
entity's `to` (0 for a slot), none at a target-only entry; the
mark (the cell that converts the site, else 0), the count, the lowest site, the flags and
the target's hit."""
@inline function _cv_decide!(a, i, x, c, n, κ)
    cv = a.cv
    t = @inbounds cv.tgt[c]
    m = @inbounds(cv.events[c]) != Int32(3) && in_domain(a.lat, i) &&
        a.decide(a.st, a.p, a.ctx, a.key, a.mcs, i, c, t)
    @inbounds a.mark[i] = ifelse(m, c % Int32, Int32(0))
    m || return nothing
    _cv_hit!(cv.pc, a, t)
    _atomic_add!(cv.cnt, (c,), one(eltype(cv.cnt)))
    _cv_low_first!(cv.low, c, i % eltype(cv.low))
    # bounds: the flags have 2 entries (`convert_scratch`), _FLAG_CONVERTED = 1 and
    # _FLAG_ALLOCATE = 2
    @inbounds Atomix.@atomic a.flag[_FLAG_CONVERTED] += one(eltype(a.flag))
    t == 0 && @inbounds Atomix.@atomic a.flag[_FLAG_ALLOCATE] += one(eltype(a.flag))
    return nothing
end

# The lowest decided site of event cell `c`: one atomic min of a 32-bit site index; the
# high word of a 64-bit one, whose low word a second launch over the same sites takes
# (`_cv_low!`, the two passes of `_PairedArray`)
@inline _cv_low_first!(low::AbstractArray, c, i) = _key_min!(low, (c,), i)
@inline _cv_low_first!(low::_PairedArray, c, i) = _key_min_high!(low, (c,), i)
"""The second pass of the lowest decided site (64-bit site indices): at a site that `c`
decided to convert (its mark is `c`), the low word."""
@inline function _cv_low!(a, i, x, c, n, κ)
    # bounds: i is a site of the lattice, ≤ the length of the marks
    @inbounds(a.mark[i]) == c && _key_min_low!(a.cv.low, (c,), i % Int64)
    return nothing
end
# the launch of the second pass, only for 64-bit site indices (the number of launches),
# and its workgroup limit for the probe
_cv_low_launch!(::AbstractArray, w, a, h) = 0
function _cv_low_launch!(::_PairedArray, w, a, h)
    _walk_pass2_launch!(w, _cv_record, _cv_keep, a, h.low)
    return 1
end
_cv_low_groups(::AbstractArray, gs::F, h) where {F} = typemax(Int)
_cv_low_groups(::_PairedArray, gs::F, h) where {F} = gs(h.low, Val(false))

"""Pass 2's site hook: the ownership hook at a moved site."""
@inline function _cv_site!(a, i, x, c, n, κ)
    n != c && _owner_changed!(a.owner_changed, a.st, i)
    return nothing
end

# The write stages' site hooks: `writes!` at each site that event cell `c` decided to
# convert (its mark is `c`), with the event's target (none for an event that waits);
# `created` at the lowest converted site of an event whose target is its slot
@inline function _cv_write_site!(a, i, c, acc::A) where {A}
    @inbounds(a.mark[i]) == c || return nothing
    cv = a.cv
    @inbounds(cv.to[c]) == c && return nothing
    created = (@inbounds(cv.tgt[c]) == 0) & (@inbounds(cv.low[c]) == i % eltype(cv.low))
    a.writes!(a.st, a.p, a.ctx, a.key, a.mcs, i, c, @inbounds(cv.to[c]), created, acc)
    return nothing
end
@inline function _cv_wexp!(a, i, x, c, n, κ)
    return _cv_write_site!(a, i, c, _WriteExpList(_WriteExp(a.wsc, a.wpart), a.cv))
end
@inline function _cv_wsum!(a, i, x, c, n, κ)
    return _cv_write_site!(a, i, c, _cv_wsum_acc(a.watomic, a))
end
# the sums pass's accumulator of part `a.wpart`: the fixed-point terms, or the float
# atomics of the negative control (`_FLOAT_ATOMICS`, float columns; the fold then adds the
# zero sums)
@inline _cv_wsum_acc(::Val{false}, a) = _WriteSum(a.wsc, a.wL, a.paired, a.wpart)
@inline _cv_wsum_acc(::Val{true}, a) = _WriteAtomic(a.wpart)

"""The exponent pass's accumulator: `_WriteExp`, and the first write into a slot of a
column with float parts lists the slot (`seen`, `list`, `wn`; part 1 lists every such
slot, and the list stays for the later parts), so each part's sum is added once."""
struct _WriteExpList{M, C}
    m::M
    cv::C
end
@inline function cv_write!(w::_WriteExpList, ::Val{j}, dst, idx, v) where {j}
    ((0 < idx) & (idx <= length(dst))) || return nothing
    _has_part(eltype(dst), w.m.part) || return nothing
    cv = w.cv
    # bounds: 0 < idx ≤ length(dst) ≤ the capacity (a cell column, or a model variable's
    # slot 1), the length of seen; wn has 1 entry; the list has the capacity's length and
    # takes each slot once, so q ≤ the capacity
    if @inbounds(cv.seen[idx]) == 0 &&
            (@inbounds Atomix.@atomicswap cv.seen[idx] = Int32(1)) == 0
        q = @inbounds Atomix.@atomic cv.wn[1] += Int32(1)
        @inbounds cv.list[q] = idx % Int32
    end
    return cv_write!(w.m, Val(j), dst, idx, v)
end

# ---------------------------------------------------------------------------------------
# Release, pre, cells

"""Slot `c` after the decide stage: item 1 counts an invalid round; the reference reset
after a decide that wants a fresh slot (before any slot takes a cell); a candidate whose
region did not fit in a valid round is counted (it waits, as the events of the lifecycle;
`_cv_event_count` adds the count); an entry that converts nothing and is no hit target
empties its box (the event list does not walk it)."""
@inline function _cv_middle_item!(a, c)
    if c == 1 && !_cv_valid(a)
        # item 1 of its launch is the only writer of acc (`_CVA_N` entries)
        @inbounds a.cv.acc[_CVA_INVALID] += Int64(1)
    end
    _cv_release!(a.release, a, c)
    cv = a.cv
    # bounds: c ≤ the capacity, the length of events and cnt
    e = @inbounds cv.events[c]
    ((e == Int32(1)) | (e == Int32(2))) && _cv_valid(a) && !_walk_touched(a, c) &&
        Atomix.@atomic cv.wait[1] += Int32(1)
    off = (e > Int32(0)) & (@inbounds(cv.cnt[c]) == Int32(0)) & !_cv_hit(cv.pc, c, a.stamp)
    off && _walk_box_clear!(a.boxes, c)
    return nothing
end
@inline _cv_release!(::Nothing, a, c) = nothing
@inline function _cv_release!(f::F, a, c) where {F}
    @inbounds(a.flag[_FLAG_ALLOCATE]) == 0 && return nothing
    f(a.st, c % Int32)
    return nothing
end
@kernel function _cv_middle!(a)
    c = @index(Global, Linear)
    _cv_middle_item!(a, c)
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
    # a target-only entry and an event that waits (its target is itself) convert nothing
    (cnt > 0 && @inbounds(cv.to[c]) != c) || return nothing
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

"""Item `j` of `n` of a part `a.wpart` before the last of the compound writes: adds the
part's sums of the listed slots `j, j + n, …` once and clears them; the list stays for the
next part."""
@inline function _cv_wpart_item!(a, j, n)
    cv = a.cv
    w = Int(@inbounds cv.wn[1])
    q = j
    while q <= w
        c = @inbounds cv.list[q]
        _cv_wfold_slot!(c, a.wdst, a.wjs, a.wsc, a.wL, a.paired, a.wpart)
        _cv_wzero_slot!(c, a.wsc)
        q += n
    end
    return nothing
end
@kernel function _cv_wpart!(a, n)
    j = @index(Global, Linear)
    _cv_wpart_item!(a, j, n)
end

"""Item `j` of `n`: item 1 counts the round (an invalid round; the slot events with no
free slot; the serial counter advances past every slot taken); each item adds the last
part's write sums of its listed slots `j, j + n, …` once and clears them, and empties the
boxes of its deferred events among the slots `j, j + n, …`."""
@inline function _cv_cells_item!(a, j, n)
    s = a.stotals
    E = @inbounds s[_ALLOC_EVENTS]
    (j == 1 && E > 0) && _cv_round!(a, _cv_valid(a), E)
    cv = a.cv
    w = Int(@inbounds cv.wn[1])
    q = j
    while q <= w
        c = @inbounds cv.list[q]
        _cv_wfold_slot!(c, a.wdst, a.wjs, a.wsc, a.wL, a.paired, a.wpart)
        _cv_wzero_slot!(c, a.wsc)
        @inbounds cv.seen[c] = Int32(0)
        q += n
    end
    c = j
    while c <= length(cv.cnt)
        _cv_unlisted!(a, c)
        c += n
    end
    return nothing
end
# an event that converts a site but was not listed (no free slot) keeps the box of the
# decide stage: emptied here (the fold empties the listed ones)
@inline function _cv_unlisted!(a, c)
    cv = a.cv
    # bounds: c ≤ the capacity, the length of events and cnt
    on = (@inbounds(cv.events[c]) > Int32(0)) & (@inbounds(cv.cnt[c]) > Int32(0))
    (on && !_alloc_proceeds(a.proceed, c)) && _walk_box_clear!(a.boxes, c)
    return nothing
end
@inline function _cv_round!(a, ok, E)
    # item 1 of its launch is the only writer of acc (`_CVA_N` entries): plain adds
    acc = a.cv.acc
    if !ok
        @inbounds acc[_CVA_INVALID] += Int64(1)
        return nothing
    end
    listed = @inbounds a.stotals[_ALLOC_LISTED]
    m = @inbounds a.wtot[_WALK_EVENTS]
    E > listed && (@inbounds acc[_CVA_DEFERRED] += Int64(E - listed))
    listed > m && (@inbounds acc[_CVA_REGIONS] += Int64(listed - m))
    # the add events that waited for their targets (`_cv_target`; wait has 2 entries)
    @inbounds acc[_CVA_REGIONS] += Int64(@inbounds a.cv.wait[2])
    _lc_advance!(a.births, @inbounds a.stotals[_ALLOC_TAKEN])
    return nothing
end
@kernel function _cv_cells!(a, n)
    j = @index(Global, Linear)
    _cv_cells_item!(a, j, n)
end

# The clusters after a round that converted (the lifecycle's re-rooting, gated on
# `gate`; the walk keeps the cluster volume and surface by label): mark, then rewrite
# (a new root takes the dead root's cluster columns), then the re-rooting scratch reset
@kernel function _cv_mark!(a)
    c = @index(Global, Linear)
    _lc_slot!(_LcMark(), a, c % Int32)
end
@kernel function _cv_root!(a)
    c = @index(Global, Linear)
    _lc_slot!(_LcRewrite(), a, c % Int32)
end
@kernel function _cv_tail!(a)
    c = @index(Global, Linear)
    _cv_tail_item!(a, c)
end
@inline function _cv_tail_item!(a, c)
    b = a.cl.b
    # bounds: c ≤ the capacity, the length of the root scratch
    @inbounds b.root_a[c] = typemax(Int32)
    @inbounds b.root_b[c] = typemax(Int32)
    return nothing
end

# ---------------------------------------------------------------------------------------
# Host read points

"""Fold the conversion counts of integrator `integ` into `stats.lifecycle` (read points,
as `_fold_lifecycle!`): the pipelines' Int64 counts of deferred slot events and region
waits; throws on a round whose scan or walk status was set. `report = false` throws
nothing."""
function _fold_converts!(integ; report::Bool = true, count_stats = _stats(integ))
    stats = _stats(integ)
    ctx = integ.ctx
    ctx isa NamedTuple && haskey(ctx, _CV_CTX) || return nothing
    foreach(
        D -> _fold_convert!(stats, D, report, count_stats),
        values(getfield(ctx, _CV_CTX).pipes)
    )
    return nothing
end
"""
    convert_slots_needed(integ) -> Int

A lower bound on the cell slots that `integ`'s `@convert_sites` passes need: for each pass,
the slots in use plus the new cells its entities requested in its last round, and at least
one more than the capacity. It is a lower bound, not the exact need of the MCS that
deferred: the deferral warning reads it at the end of the solve, after that MCS, and a pass
sees only the slots that earlier passes left free. It reads 8 bytes of each pass's
allocation scan, not counted in the run's statistics.

# Arguments
- `integ`: the integrator, after its solve.

# Returns
- `Int`: the bound, the largest over the passes.
"""
function convert_slots_needed(integ)
    ctx = integ.ctx
    n = length(integ.state.cell.kind) + 1
    ctx isa NamedTuple && haskey(ctx, _CV_CTX) || return n
    pipes = values(getfield(ctx, _CV_CTX).pipes)
    return max(n, maximum(D -> _slots_needed(nothing, D.scan), pipes; init = n))
end

function _fold_convert!(stats, D::ConvertPipeline, report, count_stats = stats)
    counted_copy!(count_stats, D.acc, D.bufs.acc)
    δ(i) = Int(D.acc[i] - D.acc_seen[i])
    invalid = δ(_CVA_INVALID)
    stats.lifecycle.conversions_waited += δ(_CVA_REGIONS)
    stats.lifecycle.conversions_deferred += δ(_CVA_DEFERRED)
    D.acc_seen .= D.acc
    (report && invalid > 0) && throw(
        AssertionError(
            "@convert_sites: $invalid round(s) with an invalid allocation or site walk; " *
                "the state is not consistent (internal error: please report it)"
        )
    )
    return nothing
end
