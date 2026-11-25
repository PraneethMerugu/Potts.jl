# A serial host reference of one checked lifecycle round, for models without clusters or
# rule-carrying events. It applies the lifecycle's rules cell by cell in id order:
#
#   1. the trigger of every live cell, on the state before the round
#   2. the free slots: the dead cells without an event, in ascending id order
#   3. the divisions in id order: the j-th takes the j-th free slot when there is one and
#      waits otherwise; a transitioning division that waits still transitions
#   4. the new owners from the state before the round: a removed cell's sites go to the
#      medium; a division gives its daughter the sites on the positive side of the plane
#      through the centroid
#   5. the kinds (a transition's `kind` hook, the daughter's `daughter_kind`)
#   6. per division: the daughter copies the parent's other columns, takes the next
#      generation and its serial
#   7. the trackers recounted from the new ownership: the volume, the moments about the
#      anchor (a daughter takes its parent's) then recentered, the surface and the contact
#      counts; then `divide!` per division
#   8. the frozen mask by the standard rule, recomputed over every site
#
# It returns the counts of the round. `st` is a host copy of the state (`ownership`, `cell`
# and `model`), changed in place.

"""The `(transitions, base event)` of a trigger value (without a rule index)."""
function ref_event(e)
    b = e & ~CorePotts._TRANSITIONING
    return (b == EVENT_TRANSITION || b != e, b)
end

function reference_round!(
        st, lc, p, ctx, key, mcs, T; frozen = nothing, fkinds = (), divide_first = false
    )
    lat = ctx.lattice
    N = ndims(lat)
    cell = st.cell
    cap = length(cell.kind)
    σ0 = copy(st.ownership)
    vol0 = copy(cell.volume)
    anchor0 = copy(cell.anchor)
    m10 = copy(cell.m1)
    kind0 = copy(cell.kind)
    # 1-3: events, free slots, daughters
    ev = [
        vol0[c] > 0 ? Int32(lc.trigger(st, p, ctx, key, mcs, Int32(c))) : Int32(0)
            for c in 1:cap
    ]
    free = [c for c in 1:cap if vol0[c] == 0 && ev[c] == 0]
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
    # 4-5: records on the state before the round, then the new owners and kinds
    plane = CorePotts._plane(lc.normal, T)
    kn = copy(kind0)
    kd = zeros(Int32, cap)
    normal = Dict{Int, NTuple{N, T}}()
    center = Dict{Int, NTuple{N, T}}()
    for c in 1:cap
        ev[c] == 0 && continue
        tr, _ = ref_event(ev[c])
        tr && (kn[c] = Int32(lc.kind(st, p, ctx, key, mcs, Int32(c))))
        d = daughter[c]
        d > 0 || continue
        kd[c] = Int32(lc.daughter_kind(st, p, ctx, key, mcs, Int32(c), kn[c]))
        normal[c] = Tuple(plane(st, p, ctx, key, mcs, Int32(c)))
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
            off = CorePotts.embed(lat, ntuple(q -> T(δ[q]) - center[c][q], N))
            side = zero(T)
            for q in 1:N
                side += T(off[q]) * normal[c][q]
            end
            side > 0 && (σ[i] = daughter[c])
        end
    end
    cell.kind .= kn
    foreach(c -> daughter[c] > 0 && (cell.kind[daughter[c]] = kd[c]), 1:cap)
    # 6: the daughter copies the parent's other columns (the trackers are recounted after),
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
    # a negative control: `divide!` before the trackers (it reads the volumes before the
    # round)
    if divide_first
        for c in 1:cap
            daughter[c] > 0 && lc.divide!(st, p, ctx, key, mcs, Int32(c), daughter[c])
        end
    end
    # 7: trackers
    parent = zeros(Int, cap)
    foreach(c -> daughter[c] > 0 && (parent[daughter[c]] = c), 1:cap)
    for c in 1:cap
        parent[c] > 0 && (cell.anchor[:, c] .= anchor0[:, parent[c]])
    end
    cell.volume .= 0
    cell.m1 .= 0
    cell.m2 .= 0
    for i in eachindex(σ)
        c = σ[i]
        c == 0 && continue
        cell.volume[c] += 1
        a = ntuple(q -> Int(cell.anchor[q, c]), N)
        δ = min_image(lat, coordinates(lat, i), a)
        CorePotts._accumulate!(cell.m1, cell.m2, c, δ, 1)
    end
    for c in 1:cap
        CorePotts._recenter!(cell, lat, c, Int(cell.volume[c]))
    end
    if haskey(cell, :surface) && haskey(ctx, :surface)
        cell.surface .= recompute_contact_count(
            σ, cell.kind, lat, ctx.surface, typemax(UInt64), cap
        )
    end
    cc = CorePotts._contact_counts(ctx)
    if cc !== nothing
        for (x, col) in zip(cc.counts, CorePotts._count_columns(st, cc))
            col .= recompute_contact_count(σ, cell.kind, lat, x.relation, x.mask, cap)
        end
    end
    # then `divide!`, which reads the recounted trackers
    divide_first || for c in 1:cap
        daughter[c] > 0 && lc.divide!(st, p, ctx, key, mcs, Int32(c), daughter[c])
    end
    # 8: the frozen mask
    if frozen !== nothing
        for i in eachindex(σ)
            frozen[i] = !in_domain(lat, i) || (σ[i] != 0 && cell.kind[σ[i]] in fkinds)
        end
    end
    transitions = count(c -> ev[c] != 0 && ref_event(ev[c])[1], 1:cap)
    removals = count(c -> ref_event(ev[c])[2] == EVENT_REMOVE, 1:cap)
    return (; divisions = taken, deferred, transitions, removals)
end
