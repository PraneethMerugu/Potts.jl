# Cell creation at site sets (`CreateCells`, `@create`, D-345): its own round of each
# checked MCS, after the removals, transitions and divisions (D-332 P1). Two launches of
# one work item each:
#
#   trigger   after round 1's count (the state before the round, after `before`): each
#             rule's decision and ball, into `fire` and `geo`
#   apply     after the last round: each rule that fires, in rule order, takes the
#             lowest free slot that no event of the MCS used, moves the sites of its
#             ball to it one at a time through the model's commit (the trackers stay
#             exact), skips the sites of the cells in an event of the MCS (and, by
#             default, the frozen sites), and folds the frozen mask's counts
#
# A cell is in an event of the MCS when the site walk folded it (a cell that transitions,
# divides or is removed, or a daughter, in either round), or when a rule created it. The
# fold stamps it in `busy` with `mcs + 1`. On the CPU the apply launch runs only when a
# rule fires (`fire` is host memory there).
#
# The stages are serial: a creation is rare, and one work item orders the sites of every
# ball and the rules without atomics. A model without `CreateCells` has no stage and no
# buffer.
#
# Index bounds of the `@inbounds` below: a rule index `j` is ≤ the rules, the length of
# `fire` and the columns of `geo` (`N + 1` rows); a cell id `d` is ≤ the capacity, the
# length of every cell column and of `busy`; an owner read from `σ` is 0 or a cell id ≤
# the capacity; a site `i` is a `linear_index` of coordinates within the lattice, ≤ the
# sites; `acc` has `_NACC` entries.

"""The buffers of a `CreateCells` (else `nothing`): by cell, `busy`, the stamp
(`mcs + 1`) of the last MCS whose events used the cell; by rule, `fire` (1: the rule
fires) and `geo` (the ball: the center in rows `1:N`, the radius in row `N + 1`)."""
_lcc_bufs(z, ::Nothing, T, N, cap) = nothing
function _lcc_bufs(z, cr::CreateCells, T, N, cap)
    n = length(cr.kinds)
    return (; busy = z(Int64, cap), fire = z(Int32, n), geo = z(T, N + 1, n))
end

"""The `CreateCells` arguments of the stages: the buffers and the hooks."""
_lcc_args(::Nothing, ::Nothing) = nothing
function _lcc_args(b, cr::CreateCells)
    return (; b, cr.kinds, cr.skip_frozen, cr.trigger, cr.init!, cr.set!, cr.commit!)
end

"""The stages' kernel (one work item), or `nothing` without a `CreateCells`."""
_lcc_kernel(backend, ::Nothing) = nothing
_lcc_kernel(backend, ::CreateCells) = _lcc_stage!(backend, 1)

"""The refusals of a `CreateCells` on the state `st`: compartment clusters and the
`pieces` trackers (`ArgumentError`)."""
_lcc_check(::Nothing, st) = nothing
function _lcc_check(::CreateCells, st)
    _has_clusters(st) && throw(
        ArgumentError(
            "lifecycle: a `CreateCells` (`@create`) cannot run with compartment clusters"
        )
    )
    isempty(_lc_pieces(st.cell)) || throw(
        ArgumentError(
            "lifecycle: a `CreateCells` (`@create`) cannot keep the `pieces` trackers: \
            its commit has no connectivity check"
        )
    )
    return nothing
end

struct _LccTrigger end
struct _LccApply end

@kernel function _lcc_stage!(a, op)
    _ = @index(Global, Linear)
    _lcc_item!(op, a)
end

# Host orchestration: the trigger after round 1's count, the apply after the last round
_lcc_trigger!(::Nothing, a) = 0
function _lcc_trigger!(k, a)
    k(a, _LccTrigger(); ndrange = 1)
    return 1
end
_lcc_apply!(::Nothing, D, a, backend) = 0
function _lcc_apply!(k, D, a, backend)
    _lcc_quiet(backend, D.rec.cr) && return 0
    k(a, _LccApply(); ndrange = 1)
    return 1
end
# on the CPU `fire` is host memory, and the trigger launch has returned: no rule fires
_lcc_quiet(backend, b) = false
_lcc_quiet(::CPU, b) = !_lcc_fired(b)

"""Whether a rule of the last checked MCS fired (`fire`, host memory on the CPU)."""
_lcc_fired(::Nothing) = false
_lcc_fired(b) = any(!=(Int32(0)), b.fire)

"""The fold's stamp: cell `c` is in an event of MCS `mcs`."""
@inline _lcc_busy!(::Nothing, c, mcs) = nothing
@inline function _lcc_busy!(cr, c, mcs)
    # bounds: c is a cell id ≤ the capacity, the length of busy
    @inbounds cr.b.busy[c] = Int64(mcs) + Int64(1)
    return nothing
end

"""The trigger stage: each rule's decision and ball."""
@inline function _lcc_item!(::_LccTrigger, a)
    cr = a.cr
    b = cr.b
    N = ndims(a.lat)
    T = eltype(b.geo)
    for j in 1:length(cr.kinds)
        f, c, r = cr.trigger(a.st, a.p, a.ctx, a.key, a.mcs, j)
        # bounds: j ≤ the rules, the length of fire and the columns of geo
        @inbounds b.fire[j] = Int32(f)
        for q in 1:N
            # bounds: q ≤ N, the rows of geo, and j as above
            @inbounds b.geo[q, j] = convert(T, c[q])
        end
        @inbounds b.geo[N + 1, j] = convert(T, r)  # bounds: N + 1 rows, j as above
    end
    return nothing
end

"""The apply stage: each rule that fires creates its cell (`CreateCells`)."""
@inline function _lcc_item!(::_LccApply, a)
    cr = a.cr
    b = cr.b
    st = a.st
    cell = st.cell
    stamp = Int64(a.mcs) + Int64(1)
    acc = a.dv.acc
    painted = false
    for j in 1:length(cr.kinds)
        # bounds: j ≤ the rules, the length of fire
        @inbounds(b.fire[j]) == Int32(0) && continue
        d = _lcc_slot(cell.volume, b.busy, stamp)
        if d == Int32(0)
            @inbounds acc[_ACC_CREATE_DEFERRED] += Int32(1)  # bounds: _NACC entries
            continue
        end
        k = @inbounds cr.kinds[j]  # bounds: j ≤ the rules, the length of kinds
        # bounds: j ≤ the rules, the length of skip_frozen
        skip_frozen = @inbounds cr.skip_frozen[j]
        # bounds: d is a cell id ≤ the capacity (`_lcc_slot`)
        k0 = @inbounds cell.kind[d]
        # bounds: as above
        @inbounds cell.kind[d] = convert(eltype(cell.kind), k)
        @inbounds cell.generation[d] += one(eltype(cell.generation))  # bounds: as above
        map(_Unlink(d), a.links)
        cr.init!(st, a.p, a.ctx, a.key, a.mcs, d, k)
        @inbounds b.busy[d] = stamp  # bounds: d ≤ the capacity, the length of busy
        moved, skipped = _lcc_paint!(a, b, d, k, j, stamp, skip_frozen)
        @inbounds acc[_ACC_CREATE_SKIPPED] += skipped  # bounds: _NACC entries
        painted |= moved > Int32(0)
        if moved == Int32(0)
            # not born (D-066): the slot stays free with its kind and generation
            @inbounds cell.kind[d] = k0  # bounds: d ≤ the capacity, as above
            @inbounds cell.generation[d] -= one(eltype(cell.generation))  # bounds: as above
            @inbounds acc[_ACC_CREATE_EMPTY] += Int32(1)  # bounds: _NACC entries
            continue
        end
        _birth!(a.births, d, Int32(0))
        _lc_advance!(a.births, Int32(1))
        cr.set!(st, a.p, a.ctx, a.key, a.mcs, d, j)
        @inbounds acc[_ACC_CREATED] += Int32(1)  # bounds: _NACC entries
    end
    painted && _lc_mask_fold!(a.refresh, a.dv, a.mcs)
    return nothing
end

"""The lowest free slot (volume 0) that no event of the MCS used, or 0."""
@inline function _lcc_slot(volume, busy, stamp)
    for d in 1:length(volume)
        # bounds: d ≤ the capacity, the length of volume and busy
        (@inbounds(volume[d]) == 0) & (@inbounds(busy[d]) != stamp) && return d % Int32
    end
    return Int32(0)
end

"""
Move the sites of rule `j`'s ball to new cell `d` of kind `k`, one site at a time through
the commit, in lattice order of the ball's box. Returns `(moved, skipped)`: the sites
moved, and those skipped because their owner is in an event of the MCS (`stamp`) or,
with `skip_frozen`, because the site is frozen (`ctx.mobility`).
"""
@inline function _lcc_paint!(a, b, d, k, j, stamp, skip_frozen)
    lat = a.lat
    N = ndims(lat)
    T = eltype(b.geo)
    # bounds: q ≤ N + 1, the rows of geo; j ≤ the rules, its columns
    c = ntuple(q -> @inbounds(b.geo[q, j]), Val(N))
    # bounds: N + 1 rows, j ≤ the rules, as above
    r = @inbounds b.geo[N + 1, j]
    moved = Int32(0)
    skipped = Int32(0)
    (all(isfinite, c) & isfinite(r) & (r >= zero(T))) || return (moved, skipped)
    h = _lcc_spacing(a.ctx, T, Val(N))
    x0 = _lcc_unembed(lat, ntuple(q -> c[q] / h[q], Val(N)))
    # a periodic axis: the center's image in the lattice's period
    xc = ntuple(
        q -> lat.periodic[q] ? mod(x0[q] - one(T), T(lat.dims[q])) + one(T) : x0[q], Val(N)
    )
    w = _lcc_halfwidth(lat, r, h)
    box = ntuple(q -> _lcc_range(xc[q], w[q], lat.dims[q], lat.periodic[q]), Val(N))
    r2 = r * r
    tol = r2 + r2 * T(16) * eps(T)
    σ = a.st.ownership
    for I in CartesianIndices(box)
        x = Tuple(I)
        δ = embed(lat, ntuple(q -> T(x[q]) - xc[q], Val(N)))
        s = zero(T)
        for q in 1:N
            e = δ[q] * h[q]
            s += e * e
        end
        s <= tol || continue
        y = ntuple(q -> mod1(x[q], lat.dims[q]), Val(N))
        i = linear_index(lat, y)
        in_domain(lat, i) || continue
        o = @inbounds σ[i]  # bounds: i ≤ the sites (y within the lattice)
        o == d && continue
        # bounds: an owner o ≠ 0 is a cell id ≤ the capacity, the length of busy
        if ((o != 0) && (@inbounds(b.busy[o]) == stamp)) ||
                (skip_frozen && _lcc_frozen(a.ctx, i))
            skipped += Int32(1)
            continue
        end
        @inbounds σ[i] = d  # bounds: i ≤ the sites (above)
        a.cr.commit!(a.st, a.p, Proposal(i, i, y, 0, o % Int32, d), a.ctx)
        _owner_changed!(a.owner_changed, a.st, i)
        _lc_frozen!(a.refresh, a.dv.mcnt, lat, i, d, k)
        moved += Int32(1)
    end
    return (moved, skipped)
end

"""Whether site `i` is frozen: `!is_mobile` under the context's mobility (a static mask
or frozen kinds, `MaskMobility`); no site is frozen without one."""
@inline function _lcc_frozen(ctx, i)
    haskey(ctx, :mobility) || return false
    return !is_mobile(ctx.mobility, i)
end

"""The lattice spacing per axis (`ctx.spacing`, else 1) in type `T`."""
@inline function _lcc_spacing(ctx, ::Type{T}, ::Val{N}) where {T, N}
    haskey(ctx, :spacing) && return ntuple(q -> T(ctx.spacing[q]), Val(N))
    return ntuple(_ -> one(T), Val(N))
end

"""The lattice coordinates of embedded position `v` (the inverse of `embed`)."""
@inline _lcc_unembed(::Lattice{N, M, Square}, v) where {N, M} = v
@inline function _lcc_unembed(::Lattice{2, M, Hexagonal}, v) where {M}
    T = typeof(v[1])
    x2 = v[2] * 2 / sqrt(T(3))
    return (v[1] - x2 / 2, x2)
end

"""Per axis, a half-width in lattice coordinates of the box that holds a ball of radius
`r` (spacing `h`)."""
@inline _lcc_halfwidth(::Lattice{N, M, Square}, r, h) where {N, M} =
    ntuple(q -> r / h[q], Val(N))
@inline function _lcc_halfwidth(::Lattice{2, M, Hexagonal}, r, h) where {M}
    T = typeof(r)
    s = sqrt(T(3))
    return (r / h[1] + r / (s * h[2]), 2 * r / (s * h[2]))
end

"""The box of a ball along one axis: center `x`, half-width `w`, `L` sites. A closed axis
clips it to `1:L`; a periodic axis keeps at most one period, around the center."""
@inline function _lcc_range(x::T, w::T, L::Int, periodic::Bool) where {T}
    if periodic
        # x lies in [1, L + 1): every offset from x in lo:(lo + L - 1) lies in (-L/2, L/2]
        if 2 * w + 1 >= L
            lo = unsafe_trunc(Int, floor(x - T(L) / 2)) + 1
            return lo:(lo + L - 1)
        end
        return unsafe_trunc(Int, floor(x - w)):unsafe_trunc(Int, ceil(x + w))
    end
    lo = max(x - w, one(T))
    hi = min(x + w, T(L))
    lo > hi && return 1:0
    return unsafe_trunc(Int, ceil(lo)):unsafe_trunc(Int, floor(hi))
end
