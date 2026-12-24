# Site conversion passes (`@convert_sites`).
#
# A conversion pass moves sites from one cell of an entity (`from`) to another (`to`) at the
# MCS boundary, outside the copy sweep. Every candidate decides independently on the state
# at the start of the pass, with a counter-addressed draw, so the result does not depend on
# the order of the work items; only an entity that converts a site takes a slot, and chains
# and cycles of entities convert at once. Every pass runs through the allocation scan and
# the site walk (`convert_pipeline.jl`), on the CPU and on a device. This file holds the
# pass type, its state scratch and the exact sums of its compound writes.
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

# its element type is the site index type of the pass (`site_index_type`)
const _CV_FIRST = Symbol("#cv_first")
# cluster re-rooting scratch (`_lc_slot!`)
const _CV_OKC = Symbol("#cv_okc")
const _CV_ROOTA = Symbol("#cv_rootA")
const _CV_ROOTB = Symbol("#cv_rootB")
# the compound writes' exact sums, rows j = 1:J (the pass's writes) of slot c (the
# write's target cell; slot 1 for a model variable): the largest biased exponent, the
# non-finite flags and the Int64 fixed-point sum (paired 32-bit words), as `CellReduce`;
# reused for each float part of the written columns
const _CV_WEXP = Symbol("#cv_wexp")
const _CV_WFLAG = Symbol("#cv_wflag")
const _CV_WSUM = Symbol("#cv_wsum")
const _CV_WSLO = Symbol("#cv_wslo")
const _CV_WSHI = Symbol("#cv_wshi")
const _CV_SITE = Symbol("#cv_site")        # the cell converting site i in this pass, or 0
"""
    CONVERT_FLAGS

The `st.model` key of the conversion flags of a [`ConvertPass`](@ref).

The value is a vector `I[2]`, with `I = site_index_type` of the lattice. Its entries are:

 1. the sites converting in this pass;
 2. the sites asking for a slot in this pass.

The pass counts its deferred slot events and its waits in its own Int64 counters; every
host read point adds them to `stats.lifecycle` (`conversions_deferred`,
`conversions_waited`). PottsDynamics reports the totals once per solve.
"""
const CONVERT_FLAGS = Symbol("#cv_flag")
const _FLAG_CONVERTED = 1
const _FLAG_ALLOCATE = 2

"""
    convert_scratch(dims, ncell; writes = 0) -> (; cell, site, model)

Return the state slots that a [`ConvertPass`](@ref) needs.

The slots are `name => array` pairs. The cell columns have `ncell` slots and grow with the
state. The site array has size `dims`. The model slot holds the flags
([`CONVERT_FLAGS`](@ref)). Every name starts with `#cv_`.

# Arguments
- `dims`: the lattice size.
- `ncell::Integer`: the number of cell slots.

# Keywords
- `writes::Integer = 0`: the largest number of compound writes of a pass (the rows of the
  write sums).

# Returns
- `(; cell, site, model)`: three vectors of `Pair{Symbol, Any}`.

# Examples
```jldoctest
julia> using CorePotts

julia> s = CorePotts.convert_scratch((4, 4), 3);

julia> length(s.site), s.model
(1, Pair{Symbol, Any}[Symbol("#cv_flag") => Int32[0, 0]])
```

See also [`ConvertPass`](@ref).
"""
function convert_scratch(dims, ncell::Integer; writes::Integer = 0)
    z(T, d...) = zeros(T, d...)
    big(n) = fill(typemax(Int32), n)
    # site indices and site counts (D-253): `first` and the flags, Int64 from 2³¹ − 1 sites
    I = site_index_type(prod(dims))
    cell = Pair{Symbol, Any}[
        _CV_FIRST => fill(typemax(I), ncell),
        _CV_OKC => z(Bool, ncell), _CV_ROOTA => big(ncell), _CV_ROOTB => big(ncell),
        _CV_WEXP => z(Int32, writes, ncell), _CV_WFLAG => z(Int32, writes, ncell),
        _CV_WSUM => z(Int64, writes, ncell),
        _CV_WSLO => z(UInt32, writes, ncell), _CV_WSHI => z(Int32, writes, ncell),
    ]
    return (;
        cell, site = Pair{Symbol, Any}[_CV_SITE => z(Int32, dims...)],
        model = Pair{Symbol, Any}[CONVERT_FLAGS => z(I, 2)],
    )
end

"""
    ConvertPass(entity, decide; init!, transfer! = nothing, writes! = nothing,
                owner_changed = nothing, release = nothing, fresh = 0, links = (),
                wcols = ())

Construct one site conversion pass, a phase of the MCS order.

PottsDynamics generates a `ConvertPass` from a `@convert_sites` block. The pass runs as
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
  Int64 fixed-point pass) and then adds each target's sum once. A write into a
  `ForwardDiff.Dual` of a float with `N` partials is summed by parts: the two passes and
  the add run once for each of its `N + 1` float parts (the value, then each partial). So
  the result does not depend on the order of the sites, and `writes!` must be pure: the
  same arguments must give the same values. A counter draw (`draw(key, mcs, …)`) is pure.
  `writes!` must not read a column that the pass writes. An integer column takes atomic
  adds. Any other number type (`Rational`) is refused on every backend when the integrator
  is created: its addition can throw (overflow), and a kernel cannot throw.
- `owner_changed = nothing`: `owner_changed(st, i)`, the ownership hook at every converted
  site (as in [`Lifecycle`](@ref)).
- `release = nothing`: `release(st, c)`, the reference reset (as in
  [`Lifecycle`](@ref)).
- `fresh::Integer = 0`: the kind of the cell allocated for an entity with conversions and
  no live `to`. With `0`, such an entity converts nothing.
- `links::Tuple = ()`: the names of the adjacency columns of the model's relationships. A
  slot that the pass allocates starts unlinked.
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
    wcols::WC
end
function ConvertPass(
        entity, decide; init!, transfer! = nothing, writes! = nothing,
        owner_changed = nothing, release = nothing,
        fresh::Integer = 0, links::Tuple = (),
        wcols::Tuple = (), name::Symbol = :convert
    )
    f = (entity, decide, init!, transfer!, writes!, owner_changed, release)
    lk = map(n -> Part((:cell, n)), links)
    wc = map(Part, wcols)
    return ConvertPass{name, map(typeof, f)..., typeof(lk), typeof(wc)}(
        f..., Int32(fresh), lk, wc
    )
end

# the pass scratch of a state (`convert_scratch`)
@inline function _cv(st)
    c = st.cell
    return (;
        first = getfield(c, _CV_FIRST),
        okc = getfield(c, _CV_OKC), rootA = getfield(c, _CV_ROOTA),
        rootB = getfield(c, _CV_ROOTB),
        wexp = getfield(c, _CV_WEXP), wflag = getfield(c, _CV_WFLAG),
        wsum = getfield(c, _CV_WSUM),
        wslo = getfield(c, _CV_WSLO), wshi = getfield(c, _CV_WSHI),
        site = getfield(st.site, _CV_SITE), flag = getfield(st.model, CONVERT_FLAGS),
    )
end

# bounds: 0 < r ≤ length(vol), checked first
@inline _live_slot(vol, r) = (0 < r) & (r <= length(vol)) && @inbounds(vol[r] > 0)

# The compound writes, for each float part `k` of the written columns (`_nparts`: 1 for a
# float, N + 1 for a Dual): `writes!` runs in two passes, with `acc` = `_WriteExp` (the
# largest exponent of part k per write and target) then `_WriteSum` (the fixed-point
# terms of part k); then `_cv_wfold_slot!` adds each target's sum to part k of its column
# once. `j` is the write's row; a column with fewer parts than k is skipped, and an
# integer column takes its atomic add in part 1.
struct _WriteExp{S, K <: Val}
    sc::S
    part::K
end
struct _WriteSum{S, P, K <: Val}
    sc::S
    L::Int
    paired::P
    part::K
end
@inline _wrow(sc, j, c) = (c - 1) * size(sc.wexp, 1) + j         # linear index of (j, c)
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
    T = eltype(dst)
    _has_part(T, m.part) || return nothing
    v = _cr_work(_part_type(T))(_get_part(convert(T, w), m.part))
    # bounds of the three atomics below: j ≤ rows, idx ≤ capacity, so r ≤ the length of
    # wexp and of wflag (both `writes × capacity`, `convert_scratch`)
    r = _wrow(m.sc, j, idx)
    if !isfinite(v)
        bit = if isnan(v)
            Int32(1)
        elseif v > 0
            Int32(2)
        else
            Int32(4)
        end
        @inbounds Atomix.@atomic m.sc.wflag[r] |= bit
    elseif !iszero(v)
        b = _cr_biased(v)
        b > (@inbounds Atomix.@atomic :monotonic m.sc.wexp[r]) &&
            @inbounds Atomix.@atomic m.sc.wexp[r] max b
    end
    return nothing
end
@inline function cv_write!(m::_WriteSum, ::Val{j}, dst, idx, w) where {j}
    ((0 < idx) & (idx <= length(dst))) || return nothing
    T = eltype(dst)
    # integer columns: exact in any order, added once (in part 1)
    T <: Integer && return _cv_int_add!(m.part, dst, idx, w)
    _has_part(T, m.part) || return nothing
    W = _cr_work(_part_type(T))
    r = _wrow(m.sc, j, idx)
    # bounds: r = _wrow(sc, j, idx) with j ≤ size(wexp, 1) and idx ≤ capacity
    e = _cr_shift(W, @inbounds(m.sc.wexp[r]), m.L)
    q = _cr_term(W(_get_part(convert(T, w), m.part)), e)
    _cr_add!(_wsc_sum(m.sc), r, q, m.paired)
    return nothing
end
@inline _cv_int_add!(::Val{1}, dst, idx, w) = atomic_add!(dst, idx, w)
@inline _cv_int_add!(::Val, dst, idx, w) = nothing
# the negative control of the sums (`_FLOAT_ATOMICS`, float columns; tests only): float
# atomics, added once (in part 1)
struct _WriteAtomic{K <: Val}
    part::K
end
@inline cv_write!(m::_WriteAtomic, ::Val, dst, idx, w) = _cv_int_add!(m.part, dst, idx, w)

@inline function _cv_wzero_slot!(c, sc)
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
# slot c's sum of part k of write j into `dst`, added once
@inline function _cw_fold!(dst, j, c, sc, L, paired, part::Val)
    c <= length(dst) || return nothing                    # a model variable: slot 1 only
    _has_part(eltype(dst), part) || return nothing
    T = _part_type(eltype(dst))
    r = _wrow(sc, j, c)
    # bounds: c ≤ length(dst) (checked above); r = _wrow(sc, j, c) as in cv_write!
    fl = @inbounds sc.wflag[r]
    b = @inbounds sc.wexp[r]
    v = if fl != 0
        if fl & Int32(1) != 0 || fl & Int32(6) == Int32(6)
            T(NaN)
        elseif fl & Int32(2) != 0
            T(Inf)
        else
            T(-Inf)
        end
    elseif b != 0
        W = _cr_work(T)
        T(ldexp(W(_cr_acc(_wsc_sum(sc), r, paired)), -_cr_shift(W, b, L)))
    else
        return nothing
    end
    x = @inbounds dst[c]
    @inbounds dst[c] = _set_part(x, part, _get_part(x, part) + v)
    return nothing
end
struct _WFold{C, S, L, P, K}
    c::C
    sc::S
    L::L
    paired::P
    part::K
end
@inline (f::_WFold)(dst, j) = _cw_fold!(dst, j, f.c, f.sc, f.L, f.paired, f.part)
@inline function _cv_wfold_slot!(c, dsts::D, js::J, sc, L, paired, part) where {D, J}
    map(_WFold(c, sc, L, paired, part), dsts, js)
    return nothing
end

"""Throws an `ArgumentError` when the write scratch `wexp` holds fewer than the pass's `J`
compound writes."""
function _cv_wscratch_check(wexp, J)
    size(wexp, 1) >= J && return nothing
    throw(
        ArgumentError(
            string(
                "the `@convert_sites` pass has ", J,
                " compound writes and the state's write scratch holds ", size(wexp, 1),
                ": build the scratch with `convert_scratch(dims, ncell; writes = ", J,
                ")`"
            )
        )
    )
end

"""Throws an `ArgumentError` when a compound write of the pass goes into a column whose
type has no float parts and is not an integer (`_check_sum_type`)."""
function _cv_wtype_check(wcols::Tuple, st)
    for P in wcols
        _check_sum_type(
            eltype(P(st)), "the `@convert_sites` compound write", _part_name(typeof(P))
        )
    end
    return nothing
end

function (ph::ConvertPass)(st, p, ctx, key, mcs, backend)
    return run_phase(ph, st, p, ctx, key, mcs, backend, nothing)
end
# `stats`: the CPU probe's wait and read go through it and count nothing; a device round
# has no wait or read (`_run_convert!`)
function run_phase(ph::ConvertPass{K}, st, p, ctx, key, mcs, backend, stats) where {K}
    D = _cv_pipeline(ctx, Val(K))
    D === nothing && throw(
        ArgumentError(
            "the conversion pass `$K` runs through its pipeline, which the integrator \
                builds (`convert_contexts`): run it through `init` or `solve`"
        )
    )
    # the stages read the context without the pipelines
    c = _cv_strip(ctx)
    sync_launch!(D, ph, (; st, ctx = c, key))
    return _run_convert!(D, ph, st, p, mcs, backend, stats)
end
