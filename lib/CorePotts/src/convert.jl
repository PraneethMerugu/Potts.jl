# Site conversion passes (`@convert`) and the shared ownership-delta routine.
#
# A conversion pass moves sites from one cell of an entity (`from`) to another (`to`) at the
# MCS boundary, outside the copy sweep. Every candidate decides independently on the state
# at the start of the pass, with a counter-addressed draw, so the result does not depend on
# the order of the work items; only an entity that converts a site takes a slot, and chains
# and cycles of entities convert at once. A pass with float or integer write types
# (`_convert_slice`) runs through the allocation scan and the site walk
# (`convert_pipeline.jl`). Both give the slots in the order of the entities' `from` ids. A
# pass with an exact write type runs the stages below, on the CPU (the kernels as
# plain loops, `_launch`) and on a device (KernelAbstractions kernels, enqueued without a
# host round trip):
#
#   reset      (cells)  the pass scratch and its flags
#   entities   (cells)  each entity's `from` and `to` (alive referents, else 0); `from`'s
#                       entity; the slots that name a live cell's cluster (never reused)
#   decide     (sites)  a site of an entity's `from` converts iff the model's `decide` holds
#                       (the condition `at` and `u < clamp(p, 0, 1)`); per-entity counts and
#                       the lowest converted site by atomics
#   allocate   (one item, only when an entity with conversions has no `to`): every reference
#                       to a dead cell reset first (`release`), then each such entity, in
#                       the order of its `from` id, takes the lowest free slot (as
#                       division daughters do):
#                       kind, generation + 1, the next `birth` serial, the entity's
#                       cluster, unlinked, its cell variables at their defaults
#   transfer   (cells)  once per entity with its conversion count (`transfer`)
#   writes     (sites)  the per-conversion compound writes (atomic adds)
#   paint      (sites)  the ownership-delta routine at every converted site (volume and
#                       moment deltas in integer scratch, surface bond deltas, the ownership
#                       hook), on the owners before the pass; then σ is written
#   finalize   (cells)  volumes and moments from the scratch, recentered
#   recounts   contact counts, Euler columns and the cluster trackers (re-rooting), from σ,
#              as the device lifecycle rebuilds them; only after a pass that converted
#
# The scratch lives in the state (`convert_scratch`), so it follows the state to the device,
# through `with_capacity` and into checkpoints; its cell columns are never copied to a
# division daughter (`_is_scratch_column`).

const _SCRATCH_PREFIX = "#cv_"
"""
Whether cell column `name` is scratch (`convert_scratch`, or the cell-sum scratch of
`reduce_scratch`, the contact sums of `empty_contacts`): no daughter copies it.
"""
function _is_scratch_column(name::Symbol)
    return startswith(String(name), _SCRATCH_PREFIX) || startswith(String(name), "#cr_") ||
        startswith(String(name), "#ct_")
end

const _CV_FROM = Symbol("#cv_from")        # entity c's `from` (0: c is no entity this pass)
# entity c's `to` (0: none yet; the new slot once allocated)
const _CV_TO = Symbol("#cv_to")
const _CV_SRC = Symbol("#cv_src")          # the entity whose `from` is cell c (0: none)
const _CV_N = Symbol("#cv_n")              # conversions of entity c in this pass
# the lowest site entity c converts (its birthing conversion)
const _CV_FIRST = Symbol("#cv_first")
# 1 when entity c's `to` was allocated in this pass
const _CV_NEW = Symbol("#cv_new")
const _CV_HELD = Symbol("#cv_held")        # 1 when slot c names the cluster of a live cell
const _CV_DVOL = Symbol("#cv_dvol")        # volume change of cell c (paint → finalize)
# moment changes about cell c's anchor (N × capacity)
const _CV_DM1 = Symbol("#cv_dm1")
const _CV_DM2 = Symbol("#cv_dm2")          # (npairs(N) × capacity)
# cluster re-rooting scratch (`_dcluster_*_body!`)
const _CV_OKC = Symbol("#cv_okc")
const _CV_ROOTA = Symbol("#cv_rootA")
const _CV_ROOTB = Symbol("#cv_rootB")
# weighted surface changes in integer weight units (`_units_for`)
const _CV_WACC = Symbol("#cv_wacc")
const _CV_WLO = Symbol("#cv_wlo")          # (the paired 32-bit form of `#cv_wacc`, Metal)
const _CV_WHI = Symbol("#cv_whi")
# the compound writes' exact sums, rows j = 1:J (the pass's writes) of slot c (the
# write's target cell; slot 1 for a model variable): the largest biased exponent, the
# non-finite flags and the Int64 fixed-point sum (paired 32-bit words in the pipeline and
# on Metal), as `CellReduce`
const _CV_WEXP = Symbol("#cv_wexp")
const _CV_WFLAG = Symbol("#cv_wflag")
const _CV_WSUM = Symbol("#cv_wsum")
const _CV_WSLO = Symbol("#cv_wslo")
const _CV_WSHI = Symbol("#cv_wshi")
const _CV_SITE = Symbol("#cv_site")        # the entity converting site i in this pass, or 0
"""
    CONVERT_FLAGS

The `st.model` key of the conversion flags of a [`ConvertPass`](@ref).

The value is a vector `I[4]`, with `I = site_index_type` of the lattice. Its entries are:

 1. the sites converting in this pass;
 2. the sites asking for a slot in this pass;
 3. a pass with an exact write type (`Rational`, ...): the allocations deferred because
    no slot was free, since the last read point (a pass with float or integer writes
    counts them in its own Int64 counters);
 4. a pass with an exact write type: the entities skipped because their cells are too
    large for the Int32 moment scratch, since the last read point.

Every host read point adds entries 3 and 4 to `stats.lifecycle` (`conversions_deferred`
and `conversions_skipped`) and sets them to zero. Potts reports the totals once per solve.
"""
const CONVERT_FLAGS = Symbol("#cv_flag")
const _FLAG_CONVERTED = 1
const _FLAG_ALLOCATE = 2
const _FLAG_DEFERRED = 3
# entities skipped: too large for the Int32 moment scratch
const _FLAG_LARGE = 4

"""
    convert_scratch(dims, ncell, N; writes = 0) -> (; cell, site, model)

Return the state slots that a [`ConvertPass`](@ref) needs.

The slots are `name => array` pairs. The cell columns have `ncell` slots and grow with the
state. The site array has size `dims`. The model slot holds the flags
([`CONVERT_FLAGS`](@ref)). Every name starts with `#cv_`.

# Arguments
- `dims`: the lattice size.
- `ncell::Integer`: the number of cell slots.
- `N::Integer`: the number of spatial dimensions (for the moment scratch).

# Keywords
- `writes::Integer = 0`: the largest number of compound writes of a pass (the rows of the
  write sums).

# Returns
- `(; cell, site, model)`: three vectors of `Pair{Symbol, Any}`.

# Examples
```jldoctest
julia> using CorePotts

julia> s = CorePotts.convert_scratch((4, 4), 3, 2);

julia> length(s.site), s.model
(1, Pair{Symbol, Any}[Symbol("#cv_flag") => Int32[0, 0, 0, 0]])
```

See also [`ConvertPass`](@ref).
"""
function convert_scratch(dims, ncell::Integer, N::Integer; writes::Integer = 0)
    z(T, d...) = zeros(T, d...)
    big(n) = fill(typemax(Int32), n)
    # site indices and site counts (D-253): `first` and the flags, Int64 from 2³¹ − 1 sites
    I = site_index_type(prod(dims))
    cell = Pair{Symbol, Any}[
        _CV_FROM => z(Int32, ncell), _CV_TO => z(Int32, ncell), _CV_SRC => z(Int32, ncell),
        _CV_N => z(Int32, ncell), _CV_FIRST => fill(typemax(I), ncell),
        _CV_NEW => z(Int32, ncell), _CV_HELD => z(
            Int32, ncell
        ),
        _CV_DVOL => z(Int32, ncell), _CV_DM1 => z(Int32, N, ncell),
        _CV_DM2 => z(Int32, npairs(N), ncell),
        _CV_OKC => z(Bool, ncell), _CV_ROOTA => big(ncell), _CV_ROOTB => big(ncell),
        _CV_WACC => z(Int64, ncell), _CV_WLO => z(UInt32, ncell),
        _CV_WHI => z(Int32, ncell),
        _CV_WEXP => z(Int32, writes, ncell), _CV_WFLAG => z(Int32, writes, ncell),
        _CV_WSUM => z(
            Int64, writes, ncell
        ),
        _CV_WSLO => z(UInt32, writes, ncell), _CV_WSHI => z(Int32, writes, ncell),
    ]
    return (;
        cell, site = Pair{Symbol, Any}[_CV_SITE => z(Int32, dims...)],
        model = Pair{Symbol, Any}[CONVERT_FLAGS => z(I, 4)],
    )
end

"""
    ConvertPass(entity, decide; init!, transfer! = nothing, writes! = nothing,
                owner_changed = nothing, release = nothing, fresh = 0, links = (),
                limit = typemax(Int32), wcols = ())

Construct one site conversion pass, a phase of the MCS order.

Potts generates a `ConvertPass` from a `@convert` block. The pass runs as
`phase(st, p, ctx, key, mcs, backend)`. It needs the scratch of
[`convert_scratch`](@ref) in the state and the moment trackers. It makes no host round
trip on a device.

# Arguments
- `entity`: `entity(st, p, ctx, key, mcs, c) -> (is_entity::Bool, from, to)`. Tells
  whether live cell `c` is an entity of the pass, and gives its `from` and `to` cells. A
  dead referent or `0` reads as none.
- `decide`: `decide(st, p, ctx, key, mcs, i, from, to) -> Bool`. Tells whether site `i`,
  owned by `from`, converts. It reads the state at the start of the pass.

# Keywords
- `init!`: `init!(st, p, ctx, key, mcs, d, k)` sets the cell variables of a slot `d` that
  the pass allocates for kind `k` to their declared defaults. Required.
- `transfer! = nothing`: `transfer!(st, p, ctx, key, mcs, r, from, to, n)`, called once
  per entity `r` with `n` conversions.
- `writes! = nothing`: `writes!(st, p, ctx, key, mcs, i, from, to, created, acc)`, called
  once per converted site. `created` is true for exactly one conversion of an entity whose
  `to` this pass allocated (the lowest such site). Each compound write `j` is
  `cv_write!(acc, Val(j), dst, idx, w)`, which adds `w` to `dst[idx]`. A write into a
  float column is an exact sum: the pass runs `writes!` twice (an exponent pass and an
  Int64 fixed-point pass) and then adds each target's sum once. So the result does not
  depend on the order of the sites, and `writes!` must be pure: the same arguments must
  give the same values. A counter draw (`draw(key, mcs, …)`) is pure. Every write reads
  the state at the start of the writes. An integer column takes atomic adds. Any other
  number type adds in site order on the host and is refused on a device.
- `owner_changed = nothing`: `owner_changed(st, i)`, the ownership hook at every converted
  site (as in [`Lifecycle`](@ref)).
- `release = nothing`: `release(st, c)`, the reference reset (as in
  [`Lifecycle`](@ref)).
- `fresh::Integer = 0`: the kind of the cell allocated for an entity with conversions and
  no live `to`. With `0`, such an entity converts nothing.
- `links::Tuple = ()`: the names of the adjacency columns of the model's relationships. A
  slot that the pass allocates starts unlinked.
- `limit::Integer = typemax(Int32)`: the bound of the Int32 moment scratch. An entity whose
  `from` (or `from` relative to `to`) has larger second moments converts nothing and is
  counted in [`CONVERT_FLAGS`](@ref).
- `wcols::Tuple = ()`: the destination column of each compound write, in order. Each entry
  is wrapped in a `Part`.
- `name::Symbol = :convert`: the pass's name, unique among the passes of a model (its
  run-context entry).

See also [`cv_write!`](@ref), [`convert_scratch`](@ref).
"""
struct ConvertPass{K, EN, DE, IN, TR, WR, OC, RL, LK <: Tuple, WC <: Tuple}
    entity::EN
    decide::DE
    init!::IN
    transfer!::TR
    writes!::WR
    owner_changed::OC
    release::RL
    fresh::Int32
    links::LK
    limit::Int64
    wcols::WC
end
function ConvertPass(
        entity, decide; init!, transfer! = nothing, writes! = nothing,
        owner_changed = nothing, release = nothing,
        fresh::Integer = 0, links::Tuple = (),
        limit::Integer = typemax(Int32),
        wcols::Tuple = (), name::Symbol = :convert
    )
    f = (entity, decide, init!, transfer!, writes!, owner_changed, release)
    lk = map(n -> Part((:cell, n)), links)
    wc = map(Part, wcols)
    return ConvertPass{name, map(typeof, f)..., typeof(lk), typeof(wc)}(
        f..., Int32(fresh), lk, Int64(limit), wc
    )
end

# the pass scratch of a state (`convert_scratch`)
@inline function _cv(st)
    c = st.cell
    return (;
        from = getfield(c, _CV_FROM), to = getfield(c, _CV_TO),
        src = getfield(c, _CV_SRC), n = getfield(c, _CV_N),
        first = getfield(c, _CV_FIRST), new = getfield(c, _CV_NEW),
        held = getfield(c, _CV_HELD),
        dvol = getfield(c, _CV_DVOL), dm1 = getfield(c, _CV_DM1),
        dm2 = getfield(c, _CV_DM2),
        okc = getfield(c, _CV_OKC), rootA = getfield(c, _CV_ROOTA),
        rootB = getfield(c, _CV_ROOTB),
        wacc = getfield(c, _CV_WACC), wlo = getfield(c, _CV_WLO),
        whi = getfield(c, _CV_WHI),
        wexp = getfield(c, _CV_WEXP), wflag = getfield(c, _CV_WFLAG),
        wsum = getfield(c, _CV_WSUM),
        wslo = getfield(c, _CV_WSLO), wshi = getfield(c, _CV_WSHI),
        site = getfield(st.site, _CV_SITE), flag = getfield(st.model, CONVERT_FLAGS),
    )
end

# ---------------------------------------------------------------------------------------
# The shared ownership-delta routine (R8): one site of a round of simultaneous ownership
# changes, applied with atomics so that the round's sites run in parallel. `σ` holds the
# owners before the round (written after it), `after(j)` the owner of site `j` after it. The
# volume and moment changes accumulate in integer scratch (`sc.dvol`, `sc.dm1`, `sc.dm2`:
# exact in any order, about each cell's anchor; the anchor of a cell that is empty before
# the round must be set first), applied by `_ownership_finalize!`; the surface changes are
# added to `surf` bond by bond (each bond's change of a cell counted once: a changing site
# counts its own side, an unchanged neighbour's side is counted by the changing site).

@inline function _moment_delta!(sc, cell, lat, x, c, s::Int32)
    N = ndims(lat)
    δ = min_image(lat, x, anchor(cell, c, Val(N)))
    Atomix.@atomic sc.dvol[c] += s
    for k in 1:N
        # `% Int32`: offsets about a cell's anchor are small (the cell spans less than half
        # of a periodic axis, the moment tracker's own validity condition), and the sums
        # wrap
        Atomix.@atomic sc.dm1[k, c] += s * (δ[k] % Int32)
        for l in k:N
            Atomix.@atomic sc.dm2[_pair(N, k, l), c] += s * ((δ[k] * δ[l]) % Int32)
        end
    end
    return nothing
end

@inline function _surface_delta!(
        ::Nothing, rel, lat, σ, i, x, old, new, after::A, sc, u
    ) where {A}
    return nothing
end
@inline function _surface_delta!(
        surf, rel, lat, σ, i, x, old, new, after::A, sc, u
    ) where {A}
    T = eltype(surf)
    for k in 1:length(rel)
        inside, y = shift(lat, x, @inbounds rel.offsets[k])
        inside || continue
        j = linear_index(lat, y)
        a = @inbounds σ[j]                  # the neighbour's owner before the round
        b = after(j)                        # and after
        w = _wt(u, rel, k, T)               # a weight, or its integer units (`_wfold!`)
        # site i's side of the bond
        (old > 0 && old != a) && _wadd!(u, sc, surf, old, -w)
        (new > 0 && new != b) && _wadd!(u, sc, surf, new, w)
        # the neighbour's side, when the neighbour keeps its owner
        if a == b && a > 0
            a != old && _wadd!(u, sc, surf, a, -w)
            a != new && _wadd!(u, sc, surf, a, w)
        end
    end
    return nothing
end

"""
    _ownership_delta!(cell, sc, surf, rel, lat, σ, i, old, new, after, u)

Site `i` changes owner from `old` to `new` (0 is the medium) in a round of simultaneous
changes: the shared ownership-delta routine (R8). See above. `u` are the integer weight
units of a weighted float surface (`_units_for`, added in `sc.wacc` and folded into `surf`
by `_ownership_finalize!`), or `nothing` (atomic adds of the weights).
"""
@inline function _ownership_delta!(
        cell, sc, surf, rel, lat, σ, i, old, new, after::A, u
    ) where {A}
    x = coordinates(lat, i)
    old > 0 && _moment_delta!(sc, cell, lat, x, old, Int32(-1))
    new > 0 && _moment_delta!(sc, cell, lat, x, new, Int32(1))
    _surface_delta!(surf, rel, lat, σ, i, x, old, new, after, sc, u)
    return nothing
end

# cell c: the round's volume and moment changes applied, the scratch cleared, re-centred
# (bounds: c ∈ 1:capacity, every column's length; k ≤ N and q ≤ npairs(N), the row counts
# of `dm1`/`m1` and `dm2`/`m2`)
@inline function _ownership_finalize!(c, cell, sc, lat, surf, u)
    _wfold!(u, sc, surf, c, Val(false))
    N = ndims(lat)
    dv = @inbounds sc.dvol[c]
    any_m = dv != 0
    for k in 1:N
        any_m |= @inbounds(sc.dm1[k, c]) != 0
    end
    for q in 1:npairs(N)
        any_m |= @inbounds(sc.dm2[q, c]) != 0
    end
    any_m || return nothing                 # an untouched cell
    V = @inbounds(cell.volume[c]) + dv
    @inbounds cell.volume[c] = V
    @inbounds sc.dvol[c] = Int32(0)
    for k in 1:N
        @inbounds cell.m1[k, c] += eltype(cell.m1)(sc.dm1[k, c])
        @inbounds sc.dm1[k, c] = Int32(0)
    end
    for q in 1:npairs(N)
        @inbounds cell.m2[q, c] += eltype(cell.m2)(sc.dm2[q, c])
        @inbounds sc.dm2[q, c] = Int32(0)
    end
    _recenter!(cell, lat, c, V)
    return nothing
end

# ---------------------------------------------------------------------------------------
# Kernels of the pass (c ∈ 1:capacity, i ∈ 1:nsites: the launch ranges; every scratch
# column has the capacity's length and the site array the lattice's)

@inline function _cv_reset_body!(c, sc)
    if c == 1
        # bounds: the flag column has the _FLAG_* entries; c ≤ capacity (cell columns)
        @inbounds sc.flag[_FLAG_CONVERTED] = zero(eltype(sc.flag))
        @inbounds sc.flag[_FLAG_ALLOCATE] = zero(eltype(sc.flag))
    end
    @inbounds begin
        sc.from[c] = Int32(0)
        sc.to[c] = Int32(0)
        sc.src[c] = Int32(0)
        sc.n[c] = Int32(0)
        sc.first[c] = typemax(eltype(sc.first))
        sc.new[c] = Int32(0)
        sc.held[c] = Int32(0)
        sc.rootA[c] = typemax(Int32)
        sc.rootB[c] = typemax(Int32)
    end
    return nothing
end

@inline function _cv_entity_body!(
        c, entity::E, st, p, ctx, key, mcs, sc, limit, ::Val{CL}
    ) where {E, CL}
    vol = st.cell.volume
    # bounds: c ≤ capacity; cluster ids and from/to are cell ids, also ≤ capacity
    @inbounds(vol[c]) > 0 || return nothing
    # a live cell's cluster id is not a free slot, even when that slot's cell is dead
    CL && (@inbounds sc.held[st.cell.cluster[c]] = Int32(1))
    ok, f, t = entity(st, p, ctx, key, mcs, c % Int32)
    ok || return nothing
    _live_slot(vol, f) || return nothing
    t = _live_slot(vol, t) ? Int32(t) : Int32(0)
    t == f && return nothing
    if !_cv_moments_ok(st.cell, ctx.lattice, f, t, limit, Val(ndims(ctx.lattice)))
        Atomix.@atomic sc.flag[_FLAG_LARGE] += one(eltype(sc.flag))
        return nothing
    end
    @inbounds sc.from[c] = Int32(f)
    @inbounds sc.to[c] = t
    Atomix.@atomic sc.src[f] max (c % Int32)     # one entity per `from` (the highest)
    return nothing
end
# The moment scratch of a pass stays in Int32: about `from`'s anchor the converted sites' δ²
# sum to at most `m2[from]`; about `to`'s, |δ_to|² ≤ 2(|δ_from|² + |a_from − a_to|²), so
# with both terms ≤ limit/4 the sums of `to` stay ≤ limit (a fresh `to` takes `from`'s
# anchor). Bounds: f, t ∈ 1:capacity (live slots or 0), k ≤ N rows of m2.
@inline function _cv_moments_ok(cell, lat, f, t, limit, ::Val{N}) where {N}
    q = limit ÷ 4
    ok = true
    for k in 1:N
        # bounds: f is a live cell id ≤ capacity; _pair(N, k, k) ≤ npairs(N) rows of m2
        ok &= Int64(@inbounds(cell.m2[_pair(N, k, k), f])) <= q
    end
    if t > 0
        d = min_image(lat, anchor(cell, f, Val(N)), anchor(cell, t, Val(N)))
        v = Int64(@inbounds cell.volume[f])
        for k in 1:N
            ok &= v * Int64(d[k])^2 <= q
        end
    end
    return ok
end
# bounds: 0 < r ≤ length(vol), checked first
@inline _live_slot(vol, r) = (0 < r) & (r <= length(vol)) && @inbounds(vol[r] > 0)

@inline function _cv_decide_body!(i, decide::D, st, p, ctx, key, mcs, sc, fresh) where {D}
    # bounds: i ≤ nsites; owners, sources and targets are cell ids ≤ capacity
    @inbounds sc.site[i] = Int32(0)
    in_domain(ctx.lattice, i) || return nothing
    c = @inbounds st.ownership[i]
    c > 0 || return nothing
    r = @inbounds sc.src[c]
    r > 0 || return nothing
    t = @inbounds sc.to[r]
    (t > 0 || fresh > 0) || return nothing
    decide(st, p, ctx, key, mcs, i, c, t) || return nothing
    @inbounds sc.site[i] = r
    Atomix.@atomic sc.n[r] += Int32(1)
    # `site_index_type`: no wrap (D-253)
    Atomix.@atomic sc.first[r] min (i % eltype(sc.first))
    Atomix.@atomic sc.flag[_FLAG_CONVERTED] += one(eltype(sc.flag))
    t == 0 && Atomix.@atomic sc.flag[_FLAG_ALLOCATE] += one(eltype(sc.flag))
    return nothing
end

# one item: the reference reset, then the slots, lowest first, in the order of the entities'
# `from` cells (as the pipeline's pass gives them)
@inline function _cv_allocate_body!(
        _, ph::P, st, p, ctx, key, mcs, sc, links::LI,
        surf, births, ::Val{CL}
    ) where {P, LI, CL}
    # bounds: the flag entry exists; f, cursor ≤ cap = length(cell.kind) (loop guards); r
    # is an entity id (a cell id) or 0, checked
    @inbounds(sc.flag[_FLAG_ALLOCATE]) == 0 && return nothing
    cell = st.cell
    cap = length(cell.kind)
    _release_all!(ph.release, st, cap)
    cursor = 1
    for f in 1:cap
        r = @inbounds sc.src[f]
        r > 0 || continue
        (@inbounds(sc.n[r]) > 0 && @inbounds(sc.to[r]) == 0) || continue
        while cursor <= cap &&
                (@inbounds(cell.volume[cursor]) > 0 || @inbounds(sc.held[cursor]) != 0)
            cursor += 1
        end
        # no free slot: the entity converts nothing this pass
        if cursor > cap
            @inbounds sc.n[r] = Int32(0)
            Atomix.@atomic sc.flag[_FLAG_DEFERRED] += one(eltype(sc.flag))
            continue
        end
        d = cursor % Int32
        cursor += 1
        _fresh_slot!(
            cell, d, ph.fresh, r, @inbounds(sc.from[r]),
            links, surf, births, ctx.lattice, Val(CL)
        )
        ph.init!(st, p, ctx, key, mcs, d, ph.fresh)
        @inbounds sc.to[r] = d
        @inbounds sc.new[r] = Int32(1)
    end
    return nothing
end
@inline _release_all!(::Nothing, st, cap) = nothing
@inline function _release_all!(f::F, st, cap) where {F}
    for c in 1:cap
        f(st, c % Int32)
    end
    return nothing
end

# A new cell in free slot `d` (as a division daughter, D-066 item 3): kind `k`, a new
# generation, the next serial, the cluster of entity `r`, no links (its partners drop it),
# no surface; anchored at its source `f`'s anchor (its first sites are `f`'s, D-066 X2)
@inline function _fresh_slot!(
        cell, d, k, r, f, links::LI, surf, births, lat, ::Val{CL}
    ) where {LI, CL}
    N = ndims(lat)
    # bounds: d, r, f ≤ capacity; births.next has one entry; q ≤ N rows of anchor
    @inbounds cell.kind[d] = k
    @inbounds cell.generation[d] += one(eltype(cell.generation))
    if births !== nothing
        @inbounds births.col[d] = births.next[1]
        @inbounds births.next[1] += one(eltype(births.next))
    end
    CL && (@inbounds cell.cluster[d] = cell.cluster[r])
    for q in 1:N
        @inbounds cell.anchor[q, d] = cell.anchor[q, f]
    end
    surf === nothing || (@inbounds surf[d] = zero(eltype(surf)))
    map(_UnlinkSlot(d), links)
    return nothing
end
# `_unlink_slot!` mapped over the adjacencies: a functor, not a per-call closure
struct _UnlinkSlot{D}
    d::D
end
@inline (f::_UnlinkSlot)(L) = _unlink_slot!(L, f.d)
@inline function _unlink_slot!(L, d)
    for c in 1:size(L, 2), k in 1:size(L, 1)
        # bounds: k, c run over axes(L); d ≤ capacity = size(L, 2)
        @inbounds L[k, c] == d && (@inbounds L[k, c] = zero(eltype(L)))
    end
    for k in 1:size(L, 1)
        @inbounds L[k, d] = zero(eltype(L))
    end
    return nothing
end

@inline function _cv_transfer_body!(c, transfer!::F, st, p, ctx, key, mcs, sc) where {F}
    # bounds: c ≤ capacity (cell scratch columns)
    n = @inbounds sc.n[c]
    n > 0 || return nothing
    t = @inbounds sc.to[c]
    t > 0 || return nothing
    transfer!(st, p, ctx, key, mcs, c % Int32, @inbounds(sc.from[c]), t, n)
    return nothing
end

@inline function _cv_writes_body!(
        i, writes!::F, st, p, ctx, key, mcs, sc, acc::A
    ) where {F, A}
    # bounds: i ≤ nsites; r > 0 is a cell id ≤ capacity
    r = @inbounds sc.site[i]
    r > 0 || return nothing
    t = @inbounds sc.to[r]
    t > 0 || return nothing
    created = @inbounds(sc.new[r]) != 0 && @inbounds(sc.first[r]) == i % eltype(sc.first)
    writes!(st, p, ctx, key, mcs, i, @inbounds(sc.from[r]), t, created, acc)
    return nothing
end

# The compound writes. `writes!` runs in two passes, with `acc` = `_WriteExp` (the
# largest exponent per write and target) then `_WriteSum` (the fixed-point terms); then
# `_cv_wfold_body!` adds each target's sum to its column once. `j` is the write's row.
struct _WriteExp{S}
    sc::S
end
struct _WriteSum{S, P}
    sc::S
    L::Int
    paired::P
end
# the scratch follows the kernel arguments to the device (as a NamedTuple would)
Adapt.@adapt_structure _WriteExp
Adapt.adapt_structure(to, m::_WriteSum) = _WriteSum(Adapt.adapt(to, m.sc), m.L, m.paired)
@inline _wrow(sc, j, c) = (c - 1) * size(sc.wexp, 1) + j         # linear index of (j, c)
@inline _wfloat(::Type{T}) where {T} = T <: Union{Float16, Float32, Float64}
@inline _wsc_sum(sc) = (; acc = sc.wsum, lo = sc.wslo, hi = sc.wshi)

"""
    cv_write!(acc, Val(j), dst, idx, w)

Add `w` to `dst[idx]` as compound write `j` of a [`ConvertPass`](@ref).

Call it only from a pass's `writes!` function, with the `acc` that the pass gives. An
`idx` outside `1:length(dst)` (`0` for the medium, or a stale index) is skipped.

# Arguments
- `acc`: the accumulator that the pass gives to `writes!`.
- `Val(j)`: the write's position in the pass's `wcols`.
- `dst`: the destination column.
- `idx`: the destination index.
- `w`: the value to add.

# Returns
- No meaningful value; call it for its effect on `dst`.

See also [`ConvertPass`](@ref).
"""
@inline function cv_write!(m::_WriteExp, ::Val{j}, dst, idx, w) where {j}
    ((0 < idx) & (idx <= length(dst))) || return nothing
    _wfloat(eltype(dst)) || return nothing
    v = _cr_work(eltype(dst))(convert(eltype(dst), w))
    # j ≤ rows, idx ≤ capacity: in bounds
    r = _wrow(m.sc, j, idx)
    if !isfinite(v)
        bit = if isnan(v)
            Int32(1)
        elseif v > 0
            Int32(2)
        else
            Int32(4)
        end
        Atomix.@atomic m.sc.wflag[r] |= bit
    elseif !iszero(v)
        b = _cr_biased(v)
        b > (Atomix.@atomic :monotonic m.sc.wexp[r]) && Atomix.@atomic m.sc.wexp[r] max b
    end
    return nothing
end
@inline function cv_write!(m::_WriteSum, ::Val{j}, dst, idx, w) where {j}
    ((0 < idx) & (idx <= length(dst))) || return nothing
    T = eltype(dst)
    # integer columns: exact in any order
    _wfloat(T) || return atomic_add!(dst, idx, w)
    W = _cr_work(T)
    r = _wrow(m.sc, j, idx)
    # bounds: r = _wrow(sc, j, idx) with j ≤ size(wexp, 1) and idx ≤ capacity
    e = _cr_shift(W, @inbounds(m.sc.wexp[r]), m.L)
    _cr_add!(_wsc_sum(m.sc), r, _cr_term(W(convert(T, w)), e), m.paired)
    return nothing
end
struct _WriteAtomic end
@inline function cv_write!(::_WriteAtomic, ::Val{j}, dst, idx, w) where {j}
    return atomic_add!(
        dst, idx,
        w
    )
end
# host only (any other isbits number type): the writes in site order
struct _WriteSeq end
@inline function cv_write!(::_WriteSeq, ::Val{j}, dst, idx, w) where {j}
    # bounds: 0 < idx ≤ length(dst), checked first
    ((0 < idx) & (idx <= length(dst))) && (@inbounds dst[idx] += convert(eltype(dst), w))
    return nothing
end

@inline function _cv_wzero_body!(c, sc)
    for j in 1:size(sc.wexp, 1)
        r = _wrow(sc, j, c)                                # c ≤ capacity: in bounds
        # bounds: j ≤ size(wexp, 1) and c ≤ capacity give a row of every write scratch
        @inbounds begin
            sc.wexp[r] = 0
            sc.wflag[r] = 0
            sc.wsum[r] = 0
            sc.wslo[r] = 0
            sc.wshi[r] = 0
        end
    end
    return nothing
end
# slot c's sum of write j into `dst`, added once
@inline function _cw_fold!(dst, j, c, sc, L, paired)
    c <= length(dst) || return nothing                    # a model variable: slot 1 only
    T = eltype(dst)
    _wfloat(T) || return nothing
    r = _wrow(sc, j, c)
    # bounds: c ≤ length(dst) (checked above); r = _wrow(sc, j, c) as in cv_write!
    fl = @inbounds sc.wflag[r]
    b = @inbounds sc.wexp[r]
    if fl != 0
        v = if fl & Int32(1) != 0 || fl & Int32(6) == Int32(6)
            T(NaN)
        elseif fl & Int32(2) != 0
            T(Inf)
        else
            T(-Inf)
        end
        @inbounds dst[c] += v
    elseif b != 0
        W = _cr_work(T)
        @inbounds dst[c] += T(
            ldexp(W(_cr_acc(_wsc_sum(sc), r, paired)), -_cr_shift(W, b, L))
        )
    end
    return nothing
end
struct _WFold{C, S, L, P}
    c::C
    sc::S
    L::L
    paired::P
end
@inline (f::_WFold)(dst, j) = _cw_fold!(dst, j, f.c, f.sc, f.L, f.paired)
@inline function _cv_wfold_body!(c, dsts::D, js::J, sc, L, paired) where {D, J}
    map(_WFold(c, sc, L, paired), dsts, js)
    return nothing
end

"""Throws an `ArgumentError` when the write scratch `wexp` holds fewer than the pass's `J`
compound writes."""
function _cv_wscratch_check(wexp, J)
    size(wexp, 1) >= J && return nothing
    throw(
        ArgumentError(
            string(
                "the `@convert` pass has ", J,
                " compound writes and the state's write scratch holds ", size(wexp, 1),
                ": build the scratch with `convert_scratch(dims, ncell, N; writes \
                    = ", J, ")`"
            )
        )
    )
end

function _cv_writes!(ph::ConvertPass, st, p, ctx, key, mcs, sc, backend)
    dsts = map(P -> P(st), ph.wcols)
    n = length(st.ownership)
    cap = length(st.cell.kind)
    if !all(d -> _wfloat(eltype(d)) || eltype(d) <: Integer, dsts)
        Exec.ishost(backend) || throw(
            ArgumentError(
                string(
                    "run on the CPU: the `@convert` compound writes into ", join(
                        unique(string.(eltype.(dsts))), ", "
                    ),
                    " columns add in site order on the host, and a device has no atomics \
                        for these number types"
                )
            )
        )
        for i in 1:n
            _cv_writes_body!(i, ph.writes!, st, p, ctx, key, mcs, sc, _WriteSeq())
        end
        return 1
    end
    # negative controls only (tests): float atomics
    if _FLOAT_ATOMICS[]
        Exec.launch!(
            backend, _cv_writes_body!, n, (
                ph.writes!, st, p, ctx, key, mcs, sc, _WriteAtomic(),
            )
        )
        return 1
    end
    J = length(dsts)
    _cv_wscratch_check(sc.wexp, J)
    L = _reduce_bits(n)
    paired = Val(_paired(backend))
    Exec.launch!(backend, _cv_wzero_body!, cap, (sc,))
    Exec.launch!(
        backend, _cv_writes_body!, n, (
            ph.writes!, st, p, ctx, key, mcs, sc, _WriteExp(sc),
        )
    )
    Exec.launch!(
        backend, _cv_writes_body!, n, (
            ph.writes!, st, p, ctx, key, mcs, sc, _WriteSum(sc, L, paired),
        )
    )
    Exec.launch!(
        backend, _cv_wfold_body!, cap, (
            dsts, ntuple(identity, Val(J)), sc, L, paired,
        )
    )
    return 4
end

# the owner of site j after the pass (`_ownership_delta!`'s `after`)
struct _ConvertAfter{S, A, B}
    ownership::S
    site::A
    to::B
end
@inline function (a::_ConvertAfter)(j)
    # bounds: j ≤ nsites; r > 0 and t > 0 are cell ids ≤ capacity
    r = @inbounds a.site[j]
    r > 0 || return @inbounds a.ownership[j]
    t = @inbounds a.to[r]
    return t > 0 ? t : @inbounds(a.ownership[j])
end

@inline function _cv_paint_body!(i, st, ctx, sc, surf, rel, hook::H, u) where {H}
    # bounds: the flag entry exists; i ≤ nsites; r > 0 is a cell id ≤ capacity
    @inbounds(sc.flag[_FLAG_CONVERTED]) == 0 && return nothing
    r = @inbounds sc.site[i]
    r > 0 || return nothing
    t = @inbounds sc.to[r]
    t > 0 || return nothing
    _ownership_delta!(
        st.cell, sc, surf, rel, ctx.lattice, st.ownership, i, @inbounds(st.ownership[i]), t,
        _ConvertAfter(st.ownership, sc.site, sc.to), u
    )
    _owner_changed!(hook, st, i)
    return nothing
end

@inline function _cv_write_sigma_body!(i, σ, sc)
    # bounds: the flag entry exists; i ≤ nsites; r > 0 is a cell id ≤ capacity
    @inbounds(sc.flag[_FLAG_CONVERTED]) == 0 && return nothing
    r = @inbounds sc.site[i]
    r > 0 || return nothing
    t = @inbounds sc.to[r]
    t > 0 && (@inbounds σ[i] = t)
    return nothing
end

@inline function _cv_finalize_body!(c, cell, sc, lat, surf, u)
    # bounds: the flag column has the _FLAG_* entries
    @inbounds(sc.flag[_FLAG_CONVERTED]) == 0 && return nothing
    _ownership_finalize!(c, cell, sc, lat, surf, u)
    return nothing
end

# CPU: the flags are host memory, so a quiet pass skips its later stages without a
# transfer; a device enqueues them (their work items return at once)
_quiet(backend, flag, j) = false
# bounds: j is one of the _FLAG_* entries of the flag column
_quiet(::KernelAbstractions.CPU, flag, j) = @inbounds(flag[j]) == 0

function (ph::ConvertPass)(st, p, ctx, key, mcs, backend)
    return run_phase(ph, st, p, ctx, key, mcs, backend, nothing)
end
# `stats` counts the pipeline probes' waits and reads (`_run_convert!`)
function run_phase(ph::ConvertPass{K}, st, p, ctx, key, mcs, backend, stats) where {K}
    D = _cv_pipeline(ctx, Val(K))
    if D !== nothing
        # the stages read the context without the pipelines
        c = _cv_strip(ctx)
        sync_launch!(D, ph, (; st, ctx = c, key))
        return _run_convert!(D, ph, st, p, mcs, backend, stats)
    end
    sc = _cv(st)
    cap = length(st.cell.kind)
    n = length(st.ownership)
    lat = ctx.lattice
    CL = Val(_has_clusters(st))
    Exec.launch!(backend, _cv_reset_body!, cap, (sc,))
    Exec.launch!(
        backend, _cv_entity_body!, cap, (
            ph.entity, st, p, ctx, key, mcs, sc, ph.limit, CL,
        )
    )
    Exec.launch!(
        backend, _cv_decide_body!, n, (
            ph.decide, st, p, ctx, key, mcs, sc, ph.fresh,
        )
    )
    launches = 3
    _quiet(backend, sc.flag, _FLAG_CONVERTED) && return launches
    surf = haskey(st.cell, :surface) && haskey(ctx, :surface) ? st.cell.surface : nothing
    rel = haskey(ctx, :surface) ? ctx.surface : nothing
    su = surf === nothing ? nothing : _units_for(eltype(surf), rel, n, backend)
    links = map(L -> L(st), ph.links)
    if ph.fresh > 0
        Exec.launch!(
            backend, _cv_allocate_body!, 1,
            (
                ph, st, p, ctx, key, mcs, sc, links, surf, _births(st), CL,
            )
        )
        launches += 1
    end
    if ph.transfer! !== nothing
        Exec.launch!(
            backend, _cv_transfer_body!, cap, (
                ph.transfer!, st, p, ctx, key, mcs, sc,
            )
        )
        launches += 1
    end
    if ph.writes! !== nothing
        launches += _cv_writes!(ph, st, p, ctx, key, mcs, sc, backend)
    end
    Exec.launch!(
        backend, _cv_paint_body!, n, (
            st, ctx, sc, surf, rel, ph.owner_changed, su,
        )
    )
    Exec.launch!(backend, _cv_write_sigma_body!, n, (st.ownership, sc))
    Exec.launch!(backend, _cv_finalize_body!, cap, (st.cell, sc, lat, surf, su))
    launches += 3
    # the trackers rebuilt from σ (the bodies at the end of this file)
    dv = (;
        flag = sc.flag, okc = sc.okc, rootA = sc.rootA,
        rootB = sc.rootB, sc.wacc, sc.wlo, sc.whi,
    )
    par = Int32(_FLAG_CONVERTED)
    cc = _contact_counts(ctx)
    if cc !== nothing
        cols = _count_columns(st, cc)
        Exec.launch!(backend, _dcount_zero_body!, cap, (dv, par, cols))
        Exec.launch!(
            backend, _dcount_body!, n, (
                dv, par, st.ownership, st.cell.kind, cc, cols, lat,
            )
        )
        launches += 2
    end
    eul = _euler_columns(st.cell)
    if eul !== nothing
        Exec.launch!(backend, _deuler_zero_body!, cap, (dv, par, eul))
        Exec.launch!(
            backend, _deuler_body!, _euler_anchors(lat), (
                dv, par, st.ownership, eul, lat,
            )
        )
        launches += 2
    end
    if _has_clusters(st)
        cvol = haskey(st.cell, :cluster_volume) ? st.cell.cluster_volume : nothing
        csurf = if haskey(st.cell, :cluster_surface) && haskey(ctx, :surface)
            st.cell.cluster_surface
        else
            nothing
        end
        Exec.launch!(backend, _dcluster_mark_body!, cap, (dv, par, st.cell))
        Exec.launch!(backend, _dcluster_root_body!, cap, (dv, par, st.cell, cvol, csurf))
        launches += 2
        if cvol !== nothing
            Exec.launch!(backend, _dcluster_volume_body!, cap, (dv, par, st.cell, cvol))
            launches += 1
        end
        if csurf !== nothing
            cu = _units_for(eltype(csurf), ctx.surface, n, backend)
            Exec.launch!(
                backend, _dcluster_surface_body!, n,
                (
                    dv, par, st.ownership, st.cell, csurf, ctx.surface, lat, cu,
                )
            )
            launches += 1
            if cu !== nothing
                Exec.launch!(
                    backend, _dcluster_surface_fold_body!, cap, (
                        dv, par, csurf, cu,
                    )
                )
                launches += 1
            end
        end
    end
    return launches
end

# ---------------------------------------------------------------------------------------
# The recounts after a converting pass, on the slots and sites, as the bodies of
# contact_counts.jl and euler.jl: each work item returns at once unless the pass converted
# (`dv.flag[par]`; `par = _FLAG_CONVERTED`). Bounds of the `@inbounds` below: a cell id
# (`c`, a cluster id `k` or `K`, an owner `s > 0`) is ≤ the capacity, the length of every
# cell column and of the scratch `dv`; a site `i` is ≤ length(σ).

# bounds: par is one of the _FLAG_* entries of the flag column
@inline _on(dv, par) = @inbounds(dv.flag[par]) != 0

# A weighted surface in a float column adds integer weight units (`_units_for`) to
# `dv.wacc` (an exact, order-free sum); `_wfold!` adds the sum to the column once per cell
@inline _wadd!(::Nothing, dv, col, c, v) = (Atomix.@atomic col[c] += v; nothing)
@inline _wadd!(u::NamedTuple, dv, col, c, v) = _cr_add!(_wsc(dv), c, v, u.paired)
@inline _wsc(dv) = (; acc = dv.wacc, lo = dv.wlo, hi = dv.whi)
@inline _wfold!(::Nothing, dv, col, c, ::Val) = nothing
@inline function _wfold!(u::NamedTuple, dv, col, c, ::Val{ASSIGN}) where {ASSIGN}
    sc = _wsc(dv)
    a = _cr_acc(sc, c, u.paired)
    v = _wvalue(eltype(col), a, u.e)
    if ASSIGN
        @inbounds col[c] = v                              # c ≤ capacity = length(col)
    elseif a != 0
        @inbounds col[c] += v
    end
    @inbounds begin                                       # c ≤ capacity = length(sc.acc)
        sc.acc[c] = 0
        sc.lo[c] = 0
        sc.hi[c] = 0
    end
    return nothing
end

# Clusters: re-root clusters whose root died (the lowest live member of the old root's kind,
# else the lowest live member; `_normalize_clusters!`), free slots are their own cluster;
# then the cluster trackers from scratch

@inline function _dcluster_mark_body!(c, dv, par, cell)
    _on(dv, par) || return nothing
    # bounds: c and its cluster id k ≤ cap
    @inbounds(cell.volume[c]) > 0 || return nothing
    k = @inbounds cell.cluster[c]
    ok = @inbounds(cell.volume[k]) > 0 && @inbounds(cell.cluster[k]) == k
    @inbounds dv.okc[c] = ok
    if !ok
        @inbounds(cell.kind[c]) == @inbounds(cell.kind[k]) &&
            Atomix.@atomic dv.rootA[k] min (c % Int32)
        Atomix.@atomic dv.rootB[k] min (c % Int32)
    end
    return nothing
end

@inline function _dcluster_root_body!(c, dv, par, cell, cvol, csurf)
    _on(dv, par) || return nothing
    # bounds: c and its cluster id k ≤ cap
    if @inbounds(cell.volume[c]) == 0
        @inbounds cell.cluster[c] = c % Int32
    elseif !@inbounds(dv.okc[c])
        k = @inbounds cell.cluster[c]
        a = @inbounds dv.rootA[k]
        @inbounds cell.cluster[c] = a != typemax(Int32) ? a : dv.rootB[k]
    end
    cvol === nothing || (@inbounds cvol[c] = zero(eltype(cvol)))
    csurf === nothing || (@inbounds csurf[c] = zero(eltype(csurf)))
    return nothing
end

@inline function _dcluster_volume_body!(c, dv, par, cell, cvol)
    _on(dv, par) || return nothing
    # bounds: c ≤ cap
    V = @inbounds cell.volume[c]
    V > 0 || return nothing
    k = @inbounds cell.cluster[c]
    Atomix.@atomic cvol[k] += eltype(cvol)(V)
    return nothing
end

@inline function _dcluster_surface_body!(i, dv, par, σ, cell, csurf, rel, lat, u)
    _on(dv, par) || return nothing
    # bounds: i ≤ length(σ); owners s > 0 ≤ cap
    s = @inbounds σ[i]
    s > 0 || return nothing
    K = @inbounds cell.cluster[s]
    x = coordinates(lat, i)
    T = eltype(csurf)
    a = _wzero(u, T)
    for k in 1:length(rel)
        inside, y = shift(lat, x, @inbounds rel.offsets[k])
        inside || continue
        cluster_of(cell, @inbounds σ[linear_index(lat, y)]) != K && (a += _wt(u, rel, k, T))
    end
    a != zero(a) && _wadd!(u, dv, csurf, K, a)
    return nothing
end

# the cluster surfaces from their units (weighted float columns only)
@inline function _dcluster_surface_fold_body!(c, dv, par, csurf, u)
    _on(dv, par) || return nothing
    _wfold!(u, dv, csurf, c, Val(true))
    return nothing
end
