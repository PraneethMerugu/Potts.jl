# A serial host reference of one site conversion pass (`ConvertPass`). It applies the pass's
# rules cell by cell in id order and site by site in site order:
#
#   1. the held slots (the cluster of each live cell); each live cell's entity, in id
#      order: a live `from` other than its `to` is bid for, and the highest entity wins;
#      with pieces, every such live `to` is aimed at
#   2. the candidate of each `from`: an add event with a live `to` (which may itself be a
#      candidate: chains and cycles), a slot event without one (only with a `fresh` kind).
#      With pieces, an aimed live cell that is no candidate is listed too (target only).
#      The longest prefix of the listed cells in id order whose regions (each cell's,
#      `ref_regions`) add up to fewer sites than `items` proceeds; the candidates of the
#      rest wait (they decide nothing and convert nothing; counted as `waited`)
#   3. `decide` at every site of every walked candidate's `from` (with `to = 0` for a slot
#      event), on the state at the start of the pass; the flags count every site that
#      decides to convert; a walked cell that receives a site is hit
#   4. the free slots (dead and not held, ascending); the j-th slot event in `from` id
#      order among those that convert a site takes the j-th free slot; the rest are
#      deferred and convert nothing. With pieces, an add event whose target is not walked
#      again (a converting event that is not deferred, or a hit cell that converts
#      nothing) waits: it converts nothing (counted as `waited`)
#   5. `release` at every slot when some site asks for a fresh slot
#   6. per event that converts, in list order (add events, then slot events, each in id
#      order): a slot becomes a cell of the `fresh` kind (generation, serial, the entity's
#      cluster, unlinked, `init!`), then `transfer!`
#   7. `writes!` at each converted site, in site order; `created` at the lowest converted
#      site of a slot event
#   8. the new owners, `owner_changed` at each converted site
#   9. the trackers recounted from σ: a slot takes the anchor of its event's `from`; the
#      volume, the moments then recentered, the surface, the contact counts,
#      the Euler columns and the pieces
#  10. after a pass that converted, the clusters re-rooted (a cell whose root is dead or
#      names another cluster joins the lowest live member of its root's kind, else the
#      lowest member) and the cluster volumes and surfaces recounted
#  11. the flags: the sites that decide to convert and those that ask for a slot (the
#      deferred slot events are counted by the pipeline, not in the flags)
#
# The serial counter advances past every slot taken, and only an event that converts takes
# one. `st` is a host copy of the state (`ownership`, `cell`, `site` and `model`), changed
# in place. The negative controls: `decide_mcs` (a decide of another MCS) and `unused` (a
# slot event that converts nothing still takes a slot). `waits`, when given, receives the
# candidates that waited.

# the reference's compound writes: each added to its target in site order
using CorePotts: in_domain, recompute_surface, recompute_contact_count, recompute_euler,
    recompute_pieces, min_image, recompute_cluster_surface
struct RefWriteSeq end
function CorePotts.cv_write!(::RefWriteSeq, ::Val, dst, idx, w)
    (0 < idx <= length(dst)) && (dst[idx] += convert(eltype(dst), w))
    return nothing
end

function cv_reference_round!(
        st, ph, p, ctx, key, mcs; decide_mcs = mcs, unused = false,
        items = typemax(Int32), waits = nothing
    )
    lat = ctx.lattice
    cell = st.cell
    cap = length(cell.kind)
    flags = getfield(st.model, CONVERT_FLAGS)
    flags[1] = flags[2] = 0
    vol0 = copy(cell.volume)
    σ0 = copy(st.ownership)
    anchor0 = copy(cell.anchor)
    pieces = haskey(cell, :pieces) || haskey(cell, :pieces_full)
    live(c) = 0 < c <= cap && vol0[c] > 0
    clusters = haskey(cell, :cluster)
    # 1: held slots, the entities' bids
    held = falses(cap)
    clusters && foreach(c -> live(c) && (held[cell.cluster[c]] = true), 1:cap)
    src = zeros(Int32, cap)
    eto = zeros(Int32, cap)
    aim = falses(cap)
    for c in 1:cap
        live(c) || continue
        ok, f, t = ph.entity(st, p, ctx, key, mcs, Int32(c))
        (ok && live(f)) || continue
        t = live(t) ? Int32(t) : Int32(0)
        t == f && continue
        eto[c] = t
        src[f] = max(src[f], Int32(c))
        pieces && t > 0 && (aim[t] = true)
    end
    # 2: the candidates
    ev = zeros(Int32, cap)
    for f in 1:cap
        (live(f) && src[f] > 0) || continue
        t = eto[src[f]]
        (t > 0 || ph.fresh > 0) || continue
        ev[f] = t > 0 ? 1 : 2
    end
    listed = filter(f -> ev[f] > 0 || (live(f) && aim[f]), 1:cap)
    reach = cumsum(ref_regions(σ0, lat, cap)[listed])
    walked = count(<(items), reach)
    walk1 = falses(cap)
    walk1[listed[1:walked]] .= true
    late = filter(f -> ev[f] > 0, listed[(walked + 1):end])
    waited = length(late)
    foreach(f -> ev[f] = 0, late)
    waits === nothing || append!(waits, late)
    # 3: decide
    mark = falses(length(σ0))
    cnt = zeros(Int32, cap)
    low = fill(typemax(Int), cap)
    hit = falses(cap)
    for i in eachindex(σ0)
        f = σ0[i]
        (f > 0 && ev[f] > 0) || continue
        tg = ev[f] == 1 ? eto[src[f]] : Int32(0)
        m = in_domain(lat, i) && ph.decide(st, p, ctx, key, decide_mcs, i, Int32(f), tg)
        m || continue
        mark[i] = true
        cnt[f] += 1
        low[f] = min(low[f], i)
        flags[1] += 1
        tg == 0 && (flags[2] += 1)
        tg > 0 && walk1[tg] && (hit[tg] = true)
    end
    # 4: slots, only for the slot events that convert
    decided = copy(cnt)
    free = [c for c in 1:cap if vol0[c] == 0 && !held[c]]
    slot = zeros(Int32, cap)
    rank = zeros(Int, cap)
    j = 0
    deferred = 0
    for f in 1:cap
        (ev[f] == 2 && (cnt[f] > 0 || unused)) || continue
        j += 1
        if j <= length(free)
            slot[f] = free[j]
            rank[f] = j - 1
        else
            deferred += cnt[f] > 0
            cnt[f] = 0
        end
    end
    taken = count(>(0), slot)
    # with pieces, the cells walked again: the events that convert (not deferred) and the
    # hit cells that convert nothing; an add event whose target is not among them waits
    if pieces
        walk2 = [cnt[f] > 0 || (decided[f] == 0 && walk1[f] && hit[f]) for f in 1:cap]
        for f in 1:cap
            (ev[f] == 1 && cnt[f] > 0 && !walk2[eto[src[f]]]) || continue
            cnt[f] = 0
            waited += 1
            waits === nothing || push!(waits, Int32(f))
        end
    end
    # a deferred or waiting event's sites stay
    foreach(i -> mark[i] && cnt[σ0[i]] == 0 && (mark[i] = false), eachindex(σ0))
    to = [ev[f] == 1 ? eto[src[f]] : slot[f] for f in 1:cap]
    list = [filter(f -> ev[f] == 1, 1:cap); filter(f -> ev[f] == 2, 1:cap)]
    # 5: release
    (ph.release !== nothing && flags[2] > 0) &&
        foreach(c -> ph.release(st, Int32(c)), 1:cap)
    # 6: slots become cells, then transfer
    births = CorePotts._births(st)
    next = births === nothing ? 0 : births.next[1]
    for f in list
        (cnt[f] > 0 || slot[f] > 0) || continue
        r = src[f]
        d = slot[f]
        if d > 0
            cell.kind[d] = ph.fresh
            cell.generation[d] += 1
            births === nothing || (births.col[d] = next + rank[f])
            clusters && (cell.cluster[d] = cell.cluster[r])
            for k in keys(cell)
                CorePotts._is_adjacency(k) && ref_unlink!(getfield(cell, k), d)
            end
            ph.init!(st, p, ctx, key, mcs, d, ph.fresh)
        end
        cnt[f] > 0 && ph.transfer! !== nothing &&
            ph.transfer!(st, p, ctx, key, mcs, r, Int32(f), to[f], cnt[f])
    end
    births === nothing || (births.next[1] += taken)
    # 7: writes, in site order
    if ph.writes! !== nothing
        for i in eachindex(σ0)
            mark[i] || continue
            f = σ0[i]
            created = ev[f] == 2 && low[f] == i
            ph.writes!(st, p, ctx, key, mcs, i, f, to[f], created, RefWriteSeq())
        end
    end
    # 8: owners
    σ = st.ownership
    for i in eachindex(σ0)
        mark[i] || continue
        σ[i] = to[σ0[i]]
        ph.owner_changed === nothing || ph.owner_changed(st, i)
    end
    # 9: trackers
    cell.volume .= 0
    foreach(c -> c > 0 && (cell.volume[c] += 1), σ)
    ref_moments!(cell, σ, lat, anchor0, slot, list)
    if haskey(cell, :surface)
        S = recompute_surface(σ, lat, ctx.surface, cap; T = eltype(cell.surface))
        cell.surface .= S
    end
    cc = CorePotts._contact_counts(ctx)
    if cc !== nothing
        for (x, col) in zip(cc.counts, CorePotts._count_columns(st, cc))
            col .= recompute_contact_count(σ, cell.kind, lat, x.relation, x.mask, cap)
        end
    end
    haskey(cell, :euler) && (cell.euler .= recompute_euler(σ, lat, Val(:face), cap))
    haskey(cell, :euler_full) &&
        (cell.euler_full .= recompute_euler(σ, lat, Val(:full), cap))
    cols = ((:pieces, :largest_piece, false), (:pieces_full, :largest_piece_full, true))
    for (k, l, adj) in cols
        haskey(cell, k) || continue
        P, L = recompute_pieces(σ, lat, Val(adj), cap)
        getfield(cell, k) .= P
        getfield(cell, l) .= L
    end
    # 10: clusters
    any(>(0), cnt) && clusters && cv_reroot!(cell, σ, lat, ctx)
    used = count(f -> slot[f] > 0 && cnt[f] > 0, 1:cap)
    # the add events whose target is itself a converting `from` (chains and cycles)
    chained = count(f -> ev[f] == 1 && cnt[f] > 0 && cnt[to[f]] > 0, 1:cap)
    return (; converted = Int(flags[1]), deferred, used, chained, waited)
end

"""The moments of `cell` recounted from `σ`: a slot takes the anchor of its event's `from`
(`anchor0`, the anchors before the pass); the moments about each anchor, recentered."""
function ref_moments!(cell, σ, lat, anchor0, slot, list)
    N = ndims(lat)
    foreach(f -> slot[f] > 0 && (cell.anchor[:, slot[f]] .= anchor0[:, f]), list)
    cell.m1 .= 0
    cell.m2 .= 0
    for i in eachindex(σ)
        c = σ[i]
        c == 0 && continue
        a = ntuple(q -> Int(cell.anchor[q, c]), N)
        δ = min_image(lat, coordinates(lat, i), a)
        CorePotts._accumulate!(cell.m1, cell.m2, c, δ, 1)
    end
    foreach(eachindex(cell.volume)) do c
        CorePotts._recenter!(cell, lat, c, Int(cell.volume[c]))
    end
    return nothing
end

"""Re-root the clusters of `cell` serially and recount the cluster volumes and the
cluster surfaces (over `ctx.surface`) from `σ`."""
function cv_reroot!(cell, σ, lat, ctx)
    cap = length(cell.kind)
    V = cell.volume
    k0 = copy(cell.cluster)
    ok(c) = V[k0[c]] > 0 && k0[k0[c]] == k0[c]
    for c in 1:cap
        if V[c] == 0
            cell.cluster[c] = c
        elseif !ok(c)
            k = k0[c]
            members = [b for b in 1:cap if V[b] > 0 && k0[b] == k]
            same = filter(b -> cell.kind[b] == cell.kind[k], members)
            cell.cluster[c] = minimum(isempty(same) ? members : same)
        end
    end
    if haskey(cell, :cluster_volume)
        cell.cluster_volume .= 0
        foreach(c -> V[c] > 0 && (cell.cluster_volume[cell.cluster[c]] += V[c]), 1:cap)
    end
    if haskey(cell, :cluster_surface) && haskey(ctx, :surface)
        T = eltype(cell.cluster_surface)
        S = recompute_cluster_surface(σ, cell.cluster, lat, ctx.surface; T)
        cell.cluster_surface .= S
    end
    return nothing
end
