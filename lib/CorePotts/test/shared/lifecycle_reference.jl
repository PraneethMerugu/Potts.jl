# A serial host reference of one lifecycle MCS, for models without clusters. It applies
# the lifecycle's rules cell by cell in id order:
#
#   0. `before` for every slot; on an MCS the lifecycle does not check (`every`) nothing
#      else
#   1. `release` for every slot, then the trigger of every live cell (with rule-carrying
#      events, the event and the rule index of its value)
#   2. the free slots: the dead cells without an event, in ascending id order
#   3. the divisions in id order: the j-th takes the j-th free slot when there is one and
#      waits otherwise; a transitioning division that waits still transitions
#   4. the list: the events without a daughter (removals, transitions, transitioning
#      divisions, a rule's value without an event) in id order, then the divisions with
#      one in id order. Its longest prefix whose regions (`ref_regions`) add up to fewer
#      sites than `items` proceeds; the rest wait (counted as deferred; their daughters
#      stay free, and their serials are skipped)
#   5. the new owners from the state before the round: a removed cell's sites go to the
#      medium; a division gives its daughter the sites on the positive side of the plane
#      through the centroid
#   6. the kinds (a transition's `kind` hook, the daughter's `daughter_kind`)
#   7. per division: the daughter copies the parent's other columns, takes the next
#      generation and its serial; then a removed cell and every daughter lose their links
#      (each partner drops them)
#   8. the trackers recounted from the new ownership: the volume, the moments (when the
#      state keeps them) about the anchor (a daughter takes its parent's) then
#      recentered, the surface (every other
#      owner counts, whatever its kind), the contact counts, the Euler columns and the
#      pieces columns (face and full adjacency); then `divide!` per division
#   9. the frozen mask by the standard rule, recomputed over every site
#
# It returns the counts of the round. `st` is a host copy of the state (`ownership`, `cell`
# and `model`), changed in place.

using CorePotts: EVENT_TRANSITION, min_image, recompute_pieces, EVENT_DIVIDE, EVENT_REMOVE,
    recompute_surface, recompute_contact_count, recompute_euler
"""
The normal of the division plane `n` at cell `c` whose trigger value is `raw`, written out
here rather than taken from the pipeline (`CorePotts._plane_of`): a `RuledPlane` gets the
rule index of `raw` (the bits above the event byte), any other normal is called without
it.
"""
function ref_plane(n, st, p, ctx, key, mcs, c, raw)
    n isa CorePotts.RuledPlane || return n(st, p, ctx, key, mcs, c)
    return n.f(st, p, ctx, key, mcs, c, raw >> 8)
end

"""The `(transitions, base event)` of a trigger value (without a rule index)."""
function ref_event(e)
    b = e & ~CorePotts._TRANSITIONING
    return (b == EVENT_TRANSITION || b != e, b)
end

"""The number of sites in the walk's region of each cell of `σ` (0 without sites): per
axis of length `E`, the span of the cell's coordinates `x` (0-based) or, on a periodic
axis when it is smaller, of `(x + E ÷ 2) mod E`."""
function ref_regions(σ, lat, cap)
    N = ndims(lat)
    lo = fill(typemax(Int), 2N, cap)
    hi = fill(typemin(Int), 2N, cap)
    for i in eachindex(σ)
        c = σ[i]
        c == 0 && continue
        x = coordinates(lat, i) .- 1
        f = (x..., ntuple(k -> mod(x[k] + lat.dims[k] ÷ 2, lat.dims[k]), N)...)
        lo[:, c] .= min.(lo[:, c], f)
        hi[:, c] .= max.(hi[:, c], f)
    end
    function span(c, k)
        s0, s1 = hi[k, c] - lo[k, c] + 1, hi[N + k, c] - lo[N + k, c] + 1
        return lat.periodic[k] && s1 < s0 ? s1 : s0
    end
    return [lo[1, c] > hi[1, c] ? 0 : prod(k -> span(c, k), 1:N) for c in 1:cap]
end

"""The moments of `cell` recounted from `σ` about each cell's anchor (a daughter, of
`daughter`, takes its parent's from `anchor0`), then recentered."""
function ref_moments!(cell, σ, lat, daughter, anchor0)
    N = ndims(lat)
    for c in eachindex(daughter)
        d = daughter[c]
        d > 0 && (cell.anchor[:, d] .= anchor0[:, c])
    end
    cell.m1 .= 0
    cell.m2 .= 0
    for i in eachindex(σ)
        c = σ[i]
        c == 0 && continue
        a = ntuple(q -> Int(cell.anchor[q, c]), N)
        δ = min_image(lat, coordinates(lat, i), a)
        CorePotts._accumulate!(cell.m1, cell.m2, c, δ, 1)
    end
    for c in eachindex(cell.volume)
        CorePotts._recenter!(cell, lat, c, Int(cell.volume[c]))
    end
    return nothing
end

"""The pieces columns of `cell` (those present) recounted from `σ` by
`recompute_pieces`. `swap`: each column by the other adjacency (a negative control)."""
function ref_pieces!(cell, σ, lat; swap = false)
    cap = length(cell.kind)
    if haskey(cell, :pieces)
        P, L = recompute_pieces(σ, lat, Val(swap), cap)
        cell.pieces .= P
        cell.largest_piece .= L
    end
    if haskey(cell, :pieces_full)
        P, L = recompute_pieces(σ, lat, Val(!swap), cap)
        cell.pieces_full .= P
        cell.largest_piece_full .= L
    end
    return nothing
end

"""Cell `c` loses its links in adjacency `L`: each partner drops `c`, and `c`'s row is
cleared."""
function ref_unlink!(L, c)
    for q in axes(L, 1)
        b = L[q, c]
        b == 0 && continue
        foreach(r -> L[r, b] == c && (L[r, b] = 0), axes(L, 1))
        L[q, c] = 0
    end
    return nothing
end

function reference_round!(
        st, lc, p, ctx, key, mcs, T; frozen = nothing, fkinds = (), divide_first = false,
        items = typemax(Int32), swap = false
    )
    lat = ctx.lattice
    N = ndims(lat)
    cell = st.cell
    cap = length(cell.kind)
    none = (; divisions = 0, deferred = 0, transitions = 0, removals = 0)
    # 0-1: `before`, and on an MCS the lifecycle checks, `release`, then the triggers
    lc.before === nothing || foreach(c -> lc.before(st, p, ctx, key, mcs, Int32(c)), 1:cap)
    mcs % lc.every == 0 || return none
    lc.release === nothing || foreach(c -> lc.release(st, Int32(c)), 1:cap)
    σ0 = copy(st.ownership)
    vol0 = copy(cell.volume)
    moments = haskey(cell, :m1)
    anchor0 = moments ? copy(cell.anchor) : nothing
    m10 = moments ? copy(cell.m1) : nothing
    kind0 = copy(cell.kind)
    raw = [
        vol0[c] > 0 ? Int32(lc.trigger(st, p, ctx, key, mcs, Int32(c))) : Int32(0)
            for c in 1:cap
    ]
    ev = [CorePotts._event(lc.rules, r) for r in raw]
    # 2-3: free slots, daughters
    free = [c for c in 1:cap if vol0[c] == 0 && raw[c] == 0]
    daughter = zeros(Int32, cap)
    rank = zeros(Int, cap)
    j = 0
    deferred = 0
    for c in 1:cap
        _, b = ref_event(ev[c])
        b == EVENT_DIVIDE || continue
        j += 1
        if j <= length(free)
            daughter[c] = free[j]
            rank[c] = j - 1
        else
            deferred += 1
        end
    end
    taken = count(>(0), daughter)
    # 4: the list and its prefix whose regions fit; the rest wait
    plain(c) = ev[c] == EVENT_DIVIDE
    list = [
        filter(c -> raw[c] != 0 && !plain(c), 1:cap);
        filter(c -> plain(c) && daughter[c] > 0, 1:cap)
    ]
    reach = cumsum(ref_regions(σ0, lat, cap)[list])
    walked = count(<(items), reach)
    for c in list[(walked + 1):end]
        deferred += 1
        # a transitioning division that waits for its daughter was counted above
        ref_event(ev[c])[2] == EVENT_DIVIDE && daughter[c] == 0 && (deferred -= 1)
        raw[c] = ev[c] = 0
        daughter[c] = 0
    end
    # 5-6: records on the state before the round, then the new owners and kinds
    plane = CorePotts._plane(lc.normal, T)
    kn = copy(kind0)
    kd = zeros(Int32, cap)
    normal = Dict{Int, NTuple{N, T}}()
    center = Dict{Int, NTuple{N, T}}()
    for c in 1:cap
        ev[c] == 0 && continue
        tr, _ = ref_event(ev[c])
        tr && (
            kn[c] = Int32(
                CorePotts._kind_of(
                    lc.rules, lc.kind, st, p, ctx, key, mcs, Int32(c), raw[c]
                )
            )
        )
        d = daughter[c]
        d > 0 || continue
        kd[c] = Int32(
            CorePotts._daughter_kind(
                lc.rules, lc.daughter_kind, st, p, ctx, key, mcs, Int32(c), kn[c], raw[c]
            )
        )
        normal[c] = Tuple(ref_plane(plane, st, p, ctx, key, mcs, Int32(c), raw[c]))
        center[c] = ntuple(q -> T(m10[q, c]) / T(vol0[c]), N)
    end
    σ = st.ownership
    for i in eachindex(σ0)
        c = σ0[i]
        c == 0 && continue
        _, b = ref_event(ev[c])
        if b == EVENT_REMOVE
            σ[i] = 0
        elseif daughter[c] > 0
            x = coordinates(lat, i)
            a = ntuple(q -> Int(anchor0[q, c]), N)
            δ = min_image(lat, x, a)
            # shared tie rule (`_SIDE_ULPS`, unit-tested in `division_plane_tests.jl`)
            CorePotts._daughter_side(lat, δ, center[c], normal[c], zero(T)) &&
                (σ[i] = daughter[c])
        end
    end
    cell.kind .= kn
    foreach(c -> daughter[c] > 0 && (cell.kind[daughter[c]] = kd[c]), 1:cap)
    # 7: the daughter copies the parent's other columns (the trackers are recounted after),
    # takes the next generation and its serial
    owned = CorePotts._LIFECYCLE_OWNED
    births = CorePotts._births(st)
    next = births === nothing ? 0 : births.next[1]
    for c in 1:cap
        d = daughter[c]
        d > 0 || continue
        for k in keys(cell)
            (k in owned || k === :kind) && continue
            (CorePotts._is_link_data(k) || CorePotts._is_scratch_column(k)) && continue
            col = getfield(cell, k)
            if col isa AbstractMatrix
                col[:, d] .= col[:, c]
            else
                col[d] = col[c]
            end
        end
        cell.generation[d] += 1
        births === nothing || (births.col[d] = next + rank[c])
    end
    births === nothing || (births.next[1] += taken)
    # a removed cell and every daughter lose their links
    for k in keys(cell)
        CorePotts._is_adjacency(k) || continue
        L = getfield(cell, k)
        foreach(c -> ref_event(ev[c])[2] == EVENT_REMOVE && ref_unlink!(L, c), 1:cap)
        foreach(c -> daughter[c] > 0 && ref_unlink!(L, daughter[c]), 1:cap)
    end
    divide!(c) = CorePotts._divide_rule!(
        lc.rules, lc.divide!, st, p, ctx, key, mcs, Int32(c), daughter[c], raw[c]
    )
    # a negative control: `divide!` before the trackers (it reads the volumes before the
    # round)
    divide_first && foreach(c -> daughter[c] > 0 && divide!(c), 1:cap)
    # 8: trackers
    cell.volume .= 0
    foreach(c -> c > 0 && (cell.volume[c] += 1), σ)
    moments && ref_moments!(cell, σ, lat, daughter, anchor0)
    if haskey(cell, :surface) && haskey(ctx, :surface)
        T_s = eltype(cell.surface)
        cell.surface .= recompute_surface(σ, lat, ctx.surface, cap; T = T_s)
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
    ref_pieces!(cell, σ, lat; swap)
    # then `divide!`, which reads the recounted trackers
    divide_first || foreach(c -> daughter[c] > 0 && divide!(c), 1:cap)
    # 9: the frozen mask
    if frozen !== nothing
        for i in eachindex(σ)
            frozen[i] = !in_domain(lat, i) || (σ[i] != 0 && cell.kind[σ[i]] in fkinds)
        end
    end
    transitions = count(c -> ev[c] != 0 && ref_event(ev[c])[1], 1:cap)
    removals = count(c -> ref_event(ev[c])[2] == EVENT_REMOVE, 1:cap)
    divisions = count(>(0), daughter)
    return (; divisions, deferred, transitions, removals)
end
