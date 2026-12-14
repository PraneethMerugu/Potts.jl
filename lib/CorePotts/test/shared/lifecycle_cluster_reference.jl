# A serial host reference of one lifecycle MCS for models with compartment clusters
# (`cluster`, optionally `cluster_volume` and `cluster_surface`). It needs
# `lifecycle_reference.jl` (`ref_event`, `ref_regions`, `ref_unlink!`) and applies the
# lifecycle's rules cell by cell in id order, as `reference_round!` does, with these
# cluster rules:
#
#   - a dead slot is its own cluster; a free slot is a dead cell without an event that no
#     live cell names as its cluster
#   - a cluster division (`EVENT_DIVIDE_CLUSTER`) counts only at a root (a cell that is its
#     own cluster); at any other cell only its transition stays
#   - every non-removed member of a dividing cluster other than its root has the cluster's
#     event, without a daughter: its own division yields, its transition and its rule stay
#   - the events that want daughters (a division: one; a dividing root: one per
#     non-removed member) take the free slots in id order as the longest prefix that fits;
#     a transitioning one is listed without them, any other waits
#   - the list: the events without daughters (and the transitioning ones) in id order,
#     then the events with daughters in id order; its longest prefix whose regions add up
#     to fewer sites than `items` is walked, the rest wait
#   - a cluster divides when its root (with its daughters) and every non-removed member
#     are walked: the root takes the first daughter, which names the new cluster, and the
#     other members the next in increasing id order. A member's sites on the positive side
#     of the cluster plane go to its daughter: the plane of `cluster_normal` on the
#     cluster's moments (its sites before the round, about the root's anchor) through the
#     cluster centroid. The daughter kind and `cluster_divide!` take the root's event; the
#     member's transition takes its own. A division that does not happen waits (a
#     cluster's counted once, at its root)
#   - a cell's daughter joins the cell's cluster (a lone cell's daughter is lone)
#   - after the round, every cluster whose root is dead takes its lowest live member of
#     the dead root's kind (else its lowest live member) as root. The cluster volume and
#     surface are recounted from the labels before `divide!` and after the re-rooting;
#     the pieces columns before `divide!`
#
# The pipeline keeps a dead slot's label until a round re-roots or the next round
# starts, so callers compare the labels of live cells only. It returns the counts of the
# round, the clusters that divided and those re-rooted. `st` is a host copy of the state,
# changed in place. The negative controls: `member_rule = :root` transitions a member of a
# dividing cluster by its root's rule; `root_first = false` gives the daughters in id
# order.

using CorePotts: min_image, recompute_cluster_volume, recompute_cluster_surface,
    EVENT_DIVIDE_CLUSTER, EVENT_TRANSITION, EVENT_NONE, EVENT_REMOVE, EVENT_DIVIDE,
    recompute_surface, recompute_contact_count
const _RC = CorePotts

"""The cluster's moments about its root `r`'s anchor from the sites of `σ0`, with `cell`
the state before the round: the cell columns with `r`'s entries replaced (the view
`cluster_normal` reads)."""
function ref_cluster_view(σ0, cell, lat, cl, r)
    N = ndims(lat)
    ar = ntuple(q -> Int(cell.anchor[q, r]), N)
    V = 0
    m1 = zeros(Int64, N, 1)
    m2 = zeros(Int64, _RC.npairs(N), 1)
    for i in eachindex(σ0)
        m = σ0[i]
        (m > 0 && cl[m] == r) || continue
        am = ntuple(q -> Int(cell.anchor[q, m]), N)
        # the site's offset from the root's anchor through its own cell's anchor
        δ = min_image(lat, am, ar) .+ min_image(lat, coordinates(lat, i), am)
        V += 1
        _RC._accumulate!(m1, m2, 1, δ, 1)
    end
    volume = copy(cell.volume)
    M1 = copy(cell.m1)
    M2 = copy(cell.m2)
    volume[r] = V
    M1[:, r] .= m1[:, 1]
    M2[:, r] .= m2[:, 1]
    return merge(cell, (; volume, m1 = M1, m2 = M2))
end

function ref_cluster_trackers!(cell, σ, lat, ctx)
    cl = cell.cluster
    if haskey(cell, :cluster_volume)
        cell.cluster_volume .= recompute_cluster_volume(σ, cl)
    end
    # without a surface relation the cluster surface is not kept
    (haskey(cell, :cluster_surface) && haskey(ctx, :surface)) || return nothing
    T = eltype(cell.cluster_surface)
    cell.cluster_surface .= recompute_cluster_surface(σ, cl, lat, ctx.surface; T)
    return nothing
end

function reference_cluster_round!(
        st, lc, p, ctx, key, mcs, T; items = typemax(Int32), member_rule = :own,
        root_first = true
    )
    lat = ctx.lattice
    N = ndims(lat)
    cell = st.cell
    cl = cell.cluster
    cap = length(cell.kind)
    rules = lc.rules
    none = (;
        divisions = 0, deferred = 0, transitions = 0, removals = 0, clusters = 0,
        reroots = 0,
    )
    lc.before === nothing || foreach(c -> lc.before(st, p, ctx, key, mcs, Int32(c)), 1:cap)
    mcs % lc.every == 0 || return none
    lc.release === nothing || foreach(c -> lc.release(st, Int32(c)), 1:cap)
    live = cell.volume .> 0
    foreach(c -> live[c] || (cl[c] = c), 1:cap)
    σ0 = copy(st.ownership)
    pre = deepcopy(cell)
    raw = map(1:cap) do c
        live[c] ? Int32(lc.trigger(st, p, ctx, key, mcs, Int32(c))) : Int32(0)
    end
    base(c) = ref_event(_RC._event(rules, raw[c]))[2]
    trans(c) = ref_event(_RC._event(rules, raw[c]))[1]
    # a cluster division only at a root
    for c in 1:cap
        (base(c) == EVENT_DIVIDE_CLUSTER && cl[c] != c) || continue
        raw[c] = _RC._with_rule(rules, trans(c) ? EVENT_TRANSITION : EVENT_NONE, raw[c])
    end
    nlive = zeros(Int, cap)
    foreach(c -> live[c] && (nlive[cl[c]] += 1), 1:cap)
    # the dividing clusters: the root, then the other non-removed members in id order
    share = Dict{Int, Vector{Int}}()
    for r in 1:cap
        (live[r] && cl[r] == r && base(r) == EVENT_DIVIDE_CLUSTER) || continue
        ms = filter(c -> live[c] && cl[c] == r && c != r && base(c) != EVENT_REMOVE, 1:cap)
        share[r] = root_first ? [r; ms] : sort!([r; ms])
    end
    for sh in values(share), c in sh[2:end]
        code = trans(c) ? _RC._EVENT_DIVIDE_CLUSTER_TRANSITION : EVENT_DIVIDE_CLUSTER
        raw[c] = _RC._with_rule(rules, code, raw[c])
    end
    root(c) = haskey(share, c)
    wants(c) = base(c) == EVENT_DIVIDE ? 1 : root(c) ? length(share[c]) : 0
    # the free slots and the daughters: the longest prefix that fits
    free = [c for c in 1:cap if !live[c] && raw[c] == 0 && nlive[c] == 0]
    first = fill(-1, cap)
    D = 0
    for c in 1:cap
        d = wants(c)
        d > 0 || continue
        d <= length(free) - D && (first[c] = D)
        D += d
    end
    taken = sum(c -> first[c] >= 0 ? wants(c) : 0, 1:cap; init = 0)
    # the list and its walked prefix
    late(c) = wants(c) > 0 && !trans(c)
    list = [
        filter(c -> raw[c] != 0 && !late(c), 1:cap);
        filter(c -> late(c) && first[c] >= 0, 1:cap)
    ]
    reach = cumsum(ref_regions(σ0, lat, cap)[list])
    walked = falses(cap)
    foreach(c -> walked[c] = true, list[1:count(<(items), reach)])
    # the targets and their serial offsets
    target = zeros(Int32, cap)
    ser = zeros(Int, cap)
    for c in 1:cap
        (walked[c] && base(c) == EVENT_DIVIDE && first[c] >= 0) || continue
        target[c] = free[first[c] + 1]
        ser[c] = first[c]
    end
    divided = 0
    for (r, sh) in share
        (walked[r] && first[r] >= 0 && all(c -> walked[c], sh)) || continue
        divided += 1
        for (j, c) in enumerate(sh)
            target[c] = free[first[r] + j]
            ser[c] = first[r] + j - 1
        end
    end
    deferred = count(1:cap) do c
        raw[c] == 0 && return false
        !walked[c] && return true
        return target[c] == 0 && (base(c) == EVENT_DIVIDE || root(c))
    end
    # the records, on the state before the round
    plane = _RC._plane(lc.normal, T)
    cplane = _RC._plane(lc.cluster_normal, T)
    kn = copy(pre.kind)
    kd = zeros(Int32, cap)
    normal = Dict{Int, NTuple{N, T}}()
    center = Dict{Int, NTuple{N, T}}()
    bias = Dict{Int, T}()
    for c in 1:cap
        walked[c] || continue
        # a member's own rule (the control: its root's)
        own = member_rule === :root && base(c) == EVENT_DIVIDE_CLUSTER ? raw[cl[c]] : raw[c]
        trans(c) && (
            kn[c] = Int32(_RC._kind_of(rules, lc.kind, st, p, ctx, key, mcs, Int32(c), own))
        )
        target[c] > 0 || continue
        clus = base(c) == EVENT_DIVIDE_CLUSTER
        r = clus ? Int(cl[c]) : c
        kd[c] = Int32(
            _RC._daughter_kind(
                rules, lc.daughter_kind, st, p, ctx, key, mcs, Int32(c), kn[c], raw[r]
            )
        )
        center[c] = ntuple(q -> T(pre.m1[q, c]) / T(pre.volume[c]), N)
        if clus
            view = ref_cluster_view(σ0, pre, lat, cl, r)
            # the state with only the cell columns replaced by the cluster's (the
            # `cluster_normal` contract, as `_with_cell`); `st` is the host copy, a
            # `NamedTuple` (`ownership`, `cell`, `model`), so it is merged, not rebuilt as a
            # `CPMState`
            stK = merge(st, (; ownership = σ0, cell = view))
            n = Tuple(ref_plane(cplane, stK, p, ctx, key, mcs, Int32(r), raw[r]))
            cK = _RC.centroid(T, view, lat, r)
            cm = _RC.centroid(T, pre, lat, c)
            δ = _RC._min_image(T, lat, ntuple(q -> cm[q] - cK[q], N))
            s = zero(T)
            for q in 1:N
                s += T(δ[q]) * T(n[q])
            end
            normal[c], bias[c] = map(T, n), s
        else
            n = ref_plane(plane, st, p, ctx, key, mcs, Int32(c), raw[c])
            normal[c] = map(T, Tuple(n))
            bias[c] = zero(T)
        end
    end
    # the new owners
    σ = st.ownership
    for i in eachindex(σ0)
        c = σ0[i]
        (c > 0 && walked[c]) || continue
        if base(c) == EVENT_REMOVE
            σ[i] = 0
        elseif target[c] > 0
            a = ntuple(q -> Int(pre.anchor[q, c]), N)
            δ = min_image(lat, coordinates(lat, i), a)
            # shared tie rule (`_SIDE_ULPS`, unit-tested in `division_plane_tests.jl`)
            _RC._daughter_side(lat, δ, center[c], normal[c], bias[c]) &&
                (σ[i] = target[c])
        end
    end
    # kinds, labels, copies, serials
    cell.kind .= kn
    owned = _RC._LIFECYCLE_OWNED
    births = _RC._births(st)
    next = births === nothing ? 0 : births.next[1]
    for c in 1:cap
        t = target[c]
        t > 0 || continue
        cell.kind[t] = kd[c]
        cl[t] = base(c) == EVENT_DIVIDE_CLUSTER ? target[cl[c]] :
            nlive[cl[c]] == 1 ? t : cl[c]
        for k in keys(cell)
            (k in owned || k === :kind) && continue
            (_RC._is_link_data(k) || _RC._is_scratch_column(k)) && continue
            col = getfield(cell, k)
            col isa AbstractMatrix ? (col[:, t] .= col[:, c]) : (col[t] = col[c])
        end
        cell.generation[t] += 1
        births === nothing || (births.col[t] = next + ser[c])
    end
    births === nothing || (births.next[1] += taken)
    removed(c) = walked[c] && base(c) == EVENT_REMOVE
    for k in keys(cell)
        _RC._is_adjacency(k) || continue
        L = getfield(cell, k)
        foreach(c -> removed(c) && ref_unlink!(L, c), 1:cap)
        foreach(c -> target[c] > 0 && ref_unlink!(L, target[c]), 1:cap)
    end
    # the trackers from the new ownership (a daughter takes its parent's anchor)
    for c in 1:cap
        target[c] > 0 && (cell.anchor[:, target[c]] .= pre.anchor[:, c])
    end
    cell.volume .= 0
    cell.m1 .= 0
    cell.m2 .= 0
    for i in eachindex(σ)
        c = σ[i]
        c == 0 && continue
        cell.volume[c] += 1
        δ = min_image(lat, coordinates(lat, i), ntuple(q -> Int(cell.anchor[q, c]), N))
        _RC._accumulate!(cell.m1, cell.m2, c, δ, 1)
    end
    foreach(c -> _RC._recenter!(cell, lat, c, Int(cell.volume[c])), 1:cap)
    if haskey(cell, :surface) && haskey(ctx, :surface)
        S = recompute_surface(σ, lat, ctx.surface, cap; T = eltype(cell.surface))
        cell.surface .= S
    end
    cc = _RC._contact_counts(ctx)
    if cc !== nothing
        for (x, col) in zip(cc.counts, _RC._count_columns(st, cc))
            col .= recompute_contact_count(σ, cell.kind, lat, x.relation, x.mask, cap)
        end
    end
    ref_pieces!(cell, σ, lat)
    # the cluster trackers by label (a label may still name a dead root)
    ref_cluster_trackers!(cell, σ, lat, ctx)
    # `divide!` and `cluster_divide!` read the new trackers
    for c in 1:cap
        t = target[c]
        t > 0 || continue
        if base(c) == EVENT_DIVIDE_CLUSTER
            _RC._divide_rule!(
                rules, lc.cluster_divide!, st, p, ctx, key, mcs, Int32(c), t, raw[cl[c]]
            )
        else
            _RC._divide_rule!(rules, lc.divide!, st, p, ctx, key, mcs, Int32(c), t, raw[c])
        end
    end
    # re-root the clusters whose root is dead; then the cluster trackers
    alive = cell.volume .> 0
    orphans = Dict{Int, Vector{Int}}()
    for c in 1:cap
        alive[c] || continue
        r = Int(cl[c])
        (alive[r] && cl[r] == r) || push!(get!(orphans, r, Int[]), c)
    end
    for (r, ms) in orphans
        same = filter(c -> cell.kind[c] == cell.kind[r], ms)
        new = isempty(same) ? minimum(ms) : minimum(same)
        foreach(c -> cl[c] = new, ms)
    end
    foreach(c -> alive[c] || (cl[c] = c), 1:cap)
    ref_cluster_trackers!(cell, σ, lat, ctx)
    transitions = count(c -> walked[c] && trans(c), 1:cap)
    removals = count(removed, 1:cap)
    divisions = count(>(0), target)
    return (;
        divisions, deferred, transitions, removals, clusters = divided,
        reroots = length(orphans),
    )
end
