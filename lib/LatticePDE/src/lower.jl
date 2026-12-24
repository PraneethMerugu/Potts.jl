# The canonical lowering (moved from PottsDynamics `lower.jl`): an MTK term becomes IR nodes
# in a `KernelBuilder`. Order independence (D-107) comes from the builder: every node is
# interned and the operands of a commutative op are sorted structurally, so Symbolics' hash
# order of a sum's operands never reaches the IR. Literals stay Float64 in the IR and are
# rounded once to `T` at emission; `ifelse` is lazy (COND, D-014).
#
# Spatial operators lower to the face-flux form (§5.2): one per-axis second difference
# `(1/h²) Σ± K_face (c± − c)`, summed over axes for `laplacian` and `DivKGrad`. A raw
# `Dx(Dx(c))` or `Dx(K * Dx(c))` lowers through the same primitive, so it gives the same IR.
# Neighbor values of `c` are `RESOLVE` loads (pass 2 applies the face rules). A face
# coefficient is evaluated at the neighbor with `RESOLVE` loads of the fields that have face
# rules (the rate fields: at a face of the box it takes the field's ghost value, the value
# the face rule gives the gradient; user OK 2026-10-26) and `CLAMP` loads of the others (an
# input or aux field takes the inner value).

const RAW_HINT = "write a spatial operator as `laplacian(c)`, `DivKGrad(:harmonic)(K, \
    c)`, `Dx(Dx(c))` or `Dx(K * Dx(c))`"

"""
Everything a lowering needs. `fields` maps a dependent variable's operation to its field ids
(one per component) and lanes; `params` a scalar parameter to its slot; `tables` an array
parameter to its table id; `spacing` a `lattice_spacing` parameter to its axis. `offset` and
`policy` shift every load (a coefficient evaluated at a neighbor). `map`: offset reads are
allowed. `leaf(x, env)` may lower a term itself (CPM reads from PottsDynamics) or return `nothing`.
"""
struct Env{N, B, L}
    kb::B
    fields::Dict{Any, Tuple{Vector{Int32}, Scalar}}
    params::Dict{Any, Int}
    tables::Dict{Any, Tuple{Int32, Scalar}}
    spacing::Dict{Any, Int}
    t::Any
    xs::Vector
    lo::NTuple{N, Float64}
    h::NTuple{N, Float64}
    map::Bool
    offset::NTuple{N, Int}
    policy::Bpolicy
    leaf::L
    hex::Bool                          # hexagonal grid (axial coordinates, 2D)
    domain::Int32                      # field id of the domain's Bool input, 0 for the box
    # the fields whose face-coefficient reads take the ghost value
    ghosted::Vector{Int32}
    # `Coarse` levels: the kernel's level (`h` is its spacing), each field's level by
    # its operation (a field missing from it is fine), the fine dims (an axis of size 1 is
    # never coarsened), and `child > 0` inside a fold over the children `child` levels down
    level::Int
    flev::Dict{Any, Int}
    dims::NTuple{N, Int}
    child::Int
    # the mask predicate of the coarse field whose equation (or operator row) is lowered,
    # when it reads fine fields: every fold averages over the block's free children, the
    # children where the predicate is false; `nothing` elsewhere
    free::Any
    # the irregular domain's Bool input, when it is finer than the field's level and the
    # fold is a blending field's: the free support intersects the in-domain children. The
    # mask is a per-site modelling choice, the domain is where the equation is defined.
    domfree::Any
end
function Env(
        kb, fields, params, tables, spacing, t, xs, lo::NTuple{N},
        h, map, offset, policy, leaf, hex, domain
    ) where {N}
    return Env(
        kb, fields, params, tables, spacing, t, xs, lo, h,
        map, offset, policy, leaf, hex, domain, Int32[]
    )
end
function Env(
        kb, fields, params, tables, spacing, t, xs, lo::NTuple{N}, h,
        map, offset, policy, leaf, hex, domain, ghosted
    ) where {N}
    return Env(
        kb, fields, params, tables, spacing, t, xs, lo, h,
        map, offset, policy, leaf, hex, domain, ghosted, 0,
        Dict{Any, Int}(), ntuple(_ -> 2, N), 0
    )
end
function Env(
        kb, fields, params, tables, spacing, t, xs, lo::NTuple{N}, h,
        map, offset, policy, leaf, hex, domain, ghosted, level, flev,
        dims, child
    ) where {N}
    return Env(
        kb, fields, params, tables, spacing, t, xs, lo, h, map, offset,
        policy, leaf, hex, domain, ghosted, level, flev, dims,
        child, nothing, nothing
    )
end
# a coefficient at a neighbor: `face = true` (a face coefficient of a second difference)
# reads the ghosted fields with `RESOLVE`, the others with `CLAMP`
function _shift(e::Env{N}, o; face::Bool = false) where {N}
    return Env(
        e.kb, e.fields, e.params, e.tables, e.spacing, e.t, e.xs, e.lo, e.h,
        e.map, ntuple(d -> e.offset[d] + o[d], N), face ? RESOLVE : CLAMP,
        e.leaf, e.hex, e.domain, e.ghosted, e.level,
        e.flev, e.dims, e.child, e.free, e.domfree
    )
end
# the environment inside a fold over the children `m` levels down
function _infold(e::Env, m)
    return Env(
        e.kb, e.fields, e.params, e.tables, e.spacing, e.t,
        e.xs, e.lo, e.h, e.map, e.offset, e.policy,
        e.leaf, e.hex, e.domain, e.ghosted, e.level, e.flev, e.dims, m, e.free, e.domfree
    )
end
_flevel(e::Env, op) = get(e.flev, op, 0)
"""
    level_spacing(h, dims, level) -> NTuple

The spacing of `Coarse` level `level` (the factor `2^level`) of a grid of spacing `h` and
`dims` sites: `2^level h` on every axis but one of size 1, which is never coarsened.
"""
function level_spacing(h::NTuple{N}, dims, level::Integer) where {N}
    return ntuple(d -> dims[d] == 1 ? h[d] : h[d] * 2^level, N)
end
_unit(::Env{N}, d, s) where {N} = ntuple(i -> i == d ? s : 0, N)
# the term as written
_lerr(x, msg) = throw(ArgumentError(as_written("cannot lower `$x`: $msg")))
_type(e::Env, i) = e.kb.nodes[i].type

# numeric operands: a Bool counts as 0/1 (I32, or REAL next to a float)
function _num(e::Env, ids)
    t = any(i -> isfloat(_type(e, i)), ids) ? REAL : nothing
    return [_type(e, i) == BOOL ? cast!(e.kb, i, t === nothing ? I32 : t) : i for i in ids]
end
# build time: arith! is varargs, so the node ids are splatted into it
_op(e::Env, op, ids...) = arith!(e.kb, op, _num(e, collect(Int32, ids))...)
_real(e::Env, i) = cast!(e.kb, _num(e, [i])[1], REAL)
function _bool(e::Env, i)
    return if _type(e, i) == BOOL
        i
    else
        node!(e.kb, NOT, BOOL, Int32[_cmp(e, EQ, i, constant!(e.kb, 0, I32))])
    end
end
_cmp(e::Env, op, a, b) = compare!(e.kb, op, _num(e, [a, b])...)

function _literal(e::Env, v)
    v isa Bool && return constant!(e.kb, v, BOOL)
    v isa Integer && return constant!(e.kb, v, I32)
    v isa Real && return constant!(e.kb, v)
    return _lerr(v, "a literal of type $(typeof(v)) has no lattice value")
end

# integer lattice offset of the argument `arg` of axis `d`: `x + a*dx` with `dx` tagged axis
# d
function _offset(e::Env, arg, d)
    x = e.xs[d]
    isequal(arg, x) && return 0
    δ = unwrap(Symbolics.expand(arg - x))
    _iszero(δ) && return 0
    vs = Symbolics.get_variables(δ)
    length(vs) == 1 && get(e.spacing, only(vs), 0) == d ||
        _lerr(arg, "an offset read is `$x + a * dx` with `dx` a parameter tagged \
            `lattice_spacing = $d`")
    a = unwrap_const(unwrap(substitute(δ, Dict(only(vs) => 1))))
    (a isa Real && isinteger(a) && _iszero(Symbolics.expand(δ - Int(a) * only(vs)))) ||
        _lerr(arg, "the lattice offset must be `a * dx` with `a` an integer literal")
    return Int(a)
end

"""Load of a field read `c(t, x + a*dx, …)` (component `comp`)."""
function _load(e::Env{N}, u, comp) where {N}
    ids, lane = e.fields[operation(u)]
    a = arguments(u)
    (length(a) == N + 1 && isequal(a[1], e.t)) ||
        _lerr(u, "a field is read as `c($(join([e.t; e.xs], ", ")))`")
    o = ntuple(d -> _offset(e, a[d + 1], d), N)
    any(!iszero, o) && !e.map &&
        _lerr(u, "offset reads are allowed only in map equations `Shift(t, 1)(c) ~ \
            rhs`; $RAW_HINT")
    (comp == 0 ? length(ids) == 1 : 1 <= comp <= length(ids)) ||
        _lerr(u, "an array field is read per component, `u(t, x, y)[i]`")
    f = ids[max(comp, 1)]
    rel = _flevel(e, operation(u)) - e.level
    rel == 0 || return _level_load(e, u, f, lane, o, rel)
    e.level > 0 && any(!iszero, o) && (o = _level_offset(e, u, o, e.level))
    # map read: wraps on a periodic axis, else 0 outside
    any(!iszero, o) &&
        return load!(
        e.kb, f, lane; offset = ntuple(d -> o[d] + e.offset[d], N), policy = ZERO
    )
    pol = if any(!iszero, e.offset)
        e.policy == RESOLVE && f in e.ghosted ? RESOLVE : CLAMP
    else
        e.policy
    end
    return load!(e.kb, f, lane; offset = e.offset, policy = pol)
end
# A read of a field on another `Coarse` level than the kernel's. A coarser field (`rel >
# 0`) reads the node whose block holds the site (piecewise-constant prolongation), at a
# neighbor the node of the neighbor's block (no ghost value: the boundary node). A finer
# field (`rel < 0`) is read inside a fold only (`_fold`), at each child; its offsets are in
# its own level's sites. (Inside a fold, a field of the term's own grid or a coarser one is
# read at the node: it is constant over the block.) A map's offset `x + a dx` counts fine
# sites, so `a` must be a whole number of the level's.
function _level_load(e::Env{N}, u, f, lane, o, rel) where {N}
    lf = e.level + rel
    rel < 0 && e.child == 0 &&
        throw(AssertionError("a field on a finer grid is read in a term of a coarser one \
            only through a fold of fine reads (an internal error: please report it)"))
    # the map offset in sites of the frame of the access: the kernel's (a coarser field) or
    # the field's own (a finer field, inside a fold)
    fr = rel >= 0 ? e.level : lf
    o = _level_offset(e, u, o, fr)
    off = ntuple(
        d -> o[d] +
            (rel < 0 && e.dims[d] != 1 ? e.offset[d] * 2^(-rel) : e.offset[d]), N
    )
    pol = if all(iszero, off)
        INSIDE
    elseif any(!iszero, o)
        ZERO
    else
        CLAMP
    end
    return load!(e.kb, f, lane; offset = off, level = rel, policy = pol)
end

# a map's offset `x + a dx` (fine sites: `dx` is the fine spacing) in sites of level `fr`
function _level_offset(e::Env{N}, u, o, fr) where {N}
    fr == 0 && return o
    any(d -> e.dims[d] != 1 && o[d] % 2^fr != 0, 1:N) && _lerr(
        u,
        "the offset read counts fine sites (`dx` is the fine spacing), and this field \
            lives on a grid coarsened by $(2^fr): give an offset that is a multiple \
                of $(2^fr) sites (`$(2^fr) * dx`)"
    )
    return ntuple(d -> e.dims[d] == 1 ? o[d] : o[d] ÷ 2^fr, N)
end

# Folds of fine reads in a term on a `Coarse` grid.
# A term of a coarse field that reads fields of a finer grid (the CPM inputs, a fine field)
# reads them through the block of children of each coarse node. One rule holds for every
# fine read, real, Bool or integer (`kind`), so a CPM value bound to an input and the same
# value written in the equation fold alike (user ruling 2026-11-11):
# - the largest subterm that reads a fine field and is not linear in its fine reads is
#   folded as a whole by the mean over the children, each fine read at the child and each
#   read of the term's own grid at the node. A sum is folded per summand and a product keeps
#   its factors without fine reads outside the fold, so the coarse sum times the block size
#   is the fine sum of the term (the restriction conserves mass: `max(g − gT, 0)`, `g/(K +
#   g)`, `value_at(S, kind) g`, `kind == P` and `value_at(R, kind)` are restricted exactly).
#   A condition used as a number (in a sum, a product, an operator coefficient, the right
#   side itself) is a 0/1 value and folds by the mean too: `kind == P` on a block a third of
#   whose sites are P is 1/3;
# - in the equation (and the operator row) of a coarse field with a mask whose predicate
#   reads fine fields (user ruling 2026-11-12), the mean is over the block's free children
#   (the children where the predicate is false): the node holds the value of its free part,
#   and its free volume times the folded term is the fine sum of the term over the free
#   sites. On a block no child of which is free (the node is masked: it holds the mask
#   value) the mean is over every child, as on a block with no masked child;
# - a condition where a condition is used is folded by count: a mask's predicate holds at a
#   node when it holds at every child (`:all`), the domain when it holds at more than half
#   of them (`:majority`, `_cond`).
function _fold_kind(u, e::Env)
    (e.level > 0 && e.child == 0) || return nothing
    fine = _fine_ops(e)
    isempty(fine) && return nothing
    _reads(u, fine) || return nothing
    (
        _isfield(e, u) ||
            (iscall(u) && operation(u) === getindex && _isfield(e, unwrap(arguments(u)[1])))
    ) &&
        return :mean
    _isbool_term(u) && return :mean
    f = operation(u)
    # a spatial operator runs on the term's grid: its coefficients fold at each face
    # (`_secdiff`)
    (f === laplacian || f isa DivKGrad || f isa Advect || f isa Differential) &&
        return nothing
    f === (*) && return :product
    (f === (+) || f === (-) || f === identity) && return nothing
    f === (/) && !_reads(arguments(u)[2], fine) && return nothing
    return :mean
end
_fine_ops(e::Env) = Any[op for (op, l) in e.flev if l < e.level]
function _isbool_term(u)
    return (
        iscall(u) && (
            operation(u) === ismember || operation(u) === (!) || operation(u) === (!=) ||
                operation(u) === (&) || operation(u) === (|) ||
                any(r -> r[1] === operation(u), _CMP)
        )
    ) ||
        SymbolicUtils.symtype(u) <: Bool
end
# a product on a coarse grid: the factors without fine reads stay outside; the factors with
# fine reads fold together by the mean when there are two or more (a single one folds
# itself)
function _fold_product(u, e::Env)
    fine = _fine_ops(e)
    a = arguments(u)
    F = [y for y in a if _reads(y, fine)]
    ids = Int32[lower(y, e) for y in a if !_reads(y, fine)]
    if length(F) >= 2
        push!(ids, _fold(*(F...), e, :mean))
    else
        append!(ids, Int32[lower(y, e) for y in F])
    end
    return _op(e, MUL, ids...)
end
"""
    _cond(u, env; fold = :majority) -> node id

The condition `u` where a condition is used (a mask's predicate, the domain). On a `Coarse`
grid a condition that reads fine fields is true at a node when it holds on more than half of
the node's block (`fold = :majority`, the domain) or on all of it (`fold = :all`, a mask's
predicate); as a number it folds by the mean (`_fold_kind`).
"""
function _cond(u, e::Env; fold::Symbol = :majority)
    v = unwrap(u)
    if e.level > 0 && e.child == 0 && v isa SymbolicUtils.BasicSymbolic &&
            !isempty(_fine_ops(e)) && _reads(v, _fine_ops(e))
        return _fold(v, e, fold)
    end
    return _bool(e, lower(u, e))
end
"""
    reads_fine(pred, flev, level) -> Bool

Whether the term `pred` (a mask's predicate) reads a field of a finer grid than `level`, by
the fields' levels `flev` (operation => level; a field missing from it is on the fine grid):
then a coarse field masked by it blends.
"""
function reads_fine(pred, flev, level)
    return level > 0 && _reads(unwrap(pred), Any[op for (op, l) in flev if l < level])
end
# at a neighbor (an operator coefficient, a velocity), the fold reads the neighbor node's
# block, clamped onto the box in the coarse frame: across a closed face of the box, the
# node's own block (as a field of the coarse grid is read there), one select per shifted
# axis
function _fold(u, e::Env{N}, kind, axes = [d for d in 1:N if e.offset[d] != 0]) where {N}
    isempty(axes) && return _fold_children(u, e, kind)
    ax = axes[1]
    abs(e.offset[ax]) == 1 ||
        throw(AssertionError("a fine read at a coarse neighbor more than one node away \
            (an internal error: please report it)"))
    lid = minimum(
        ids[1]
            for (op, (ids, _)) in e.fields if !(op isa Tuple) && _flevel(e, op) == e.level
    )
    ins = node!(
        e.kb, INSIDE_OP,
        BOOL,
        Int32[],
        access!(
            e.kb, Access{N}(
                lid, Int8(0), Sel(Int16(1)),
                Sel(NTuple{N, Int16}(ntuple(d -> d == ax ? e.offset[d] : 0, N))), Int8(0),
                INSIDE
            )
        )
    )
    out = Env(
        e.kb, e.fields, e.params, e.tables, e.spacing, e.t, e.xs, e.lo, e.h, e.map,
        ntuple(d -> d == ax ? 0 : e.offset[d], N), e.policy, e.leaf, e.hex, e.domain,
        e.ghosted, e.level, e.flev, e.dims, e.child,
        e.free, e.domfree
    )
    return select!(
        e.kb, ins, _fold(u, e, kind, axes[2:end]),
        _fold(u, out, kind, axes[2:end])
    )
end
function _fold_children(u, e::Env{N}, kind) where {N}
    m = e.level - minimum(_flevel(e, op) for op in _fine_ops(e) if _reads(u, Any[op]))
    n = prod(d -> e.dims[d] == 1 ? 1 : 2^m, 1:N)       # the children of a node
    v = lower(u, _infold(e, m))
    if kind === :majority || kind === :all
        cnt = node!(e.kb, RESTRICT, I32, Int32[cast!(e.kb, _bool(e, v), I32)], 0)
        kind === :all && return _cmp(e, EQ, constant!(e.kb, n, I32), cnt)
        return _cmp(
            e, LT, constant!(e.kb, n, I32),
            arith!(e.kb, MUL, constant!(e.kb, 2, I32), cnt)
        )
    end
    whole = _op(
        e, MUL, constant!(e.kb, 1 / n), node!(
            e.kb, RESTRICT, REAL, Int32[_real(e, v)], 0
        )
    )
    (e.free === nothing || !_reads(unwrap(e.free), _fine_ops(e))) && return whole
    # the mean over the free children: Σ_free v / #free, the whole block's mean where no
    # child is free. With no masked child the free mean is the whole mean; when the
    # predicate's fold depth equals the term's (`mf == m`) it is the whole mean bitwise
    # (`#free = n`, a power of two, and the same children in the same order); a predicate
    # read at a finer depth (`mf > m`) is equal mathematically, not bitwise, so the all-free
    # case returns `whole`.
    mf = max(
        m, e.level - minimum(
            _flevel(e, op)
                for op in _fine_ops(e) if _reads(unwrap(e.free), Any[op])
        )
    )
    # (the domain's reads are inside the same RESTRICT: its depth counts too, or `allfree`
    # misses)
    if e.domfree !== nothing && _reads(unwrap(e.domfree), _fine_ops(e))
        mf = max(
            mf,
            e.level - minimum(
                _flevel(e, op)
                    for op in _fine_ops(e) if _reads(unwrap(e.domfree), Any[op])
            )
        )
    end
    ef = _infold(e, mf)
    held = _bool(e, lower(e.free, ef))
    zero_, one_ = constant!(e.kb, 0.0), constant!(e.kb, 1.0)
    # the irregular domain intersects the free support: a child outside
    # the domain never contributes to an owned node's value, whatever its mask state. The
    # mask is a per-site modelling choice, the domain is where the equation is defined; the
    # fold honours both. With no in-domain free child, the support is the whole in-domain
    # set (the block where the field lives everywhere); a node with no in-domain child is
    # not owned and keeps `whole`.
    if e.domfree === nothing || !_reads(unwrap(e.domfree), _fine_ops(e))
        sfree = node!(
            e.kb, RESTRICT, REAL, Int32[select!(e.kb, held, zero_, _real(e, v))], 0
        )
        nfree = node!(e.kb, RESTRICT, REAL, Int32[select!(e.kb, held, zero_, one_)], 0)
        nfine = prod(d -> e.dims[d] == 1 ? 1.0 : 2.0^mf, 1:N)
        allfree = _cmp(e, EQ, nfree, constant!(e.kb, nfine))
        return select!(
            e.kb, allfree, whole,
            select!(e.kb, _cmp(e, EQ, nfree, zero_), whole, _op(e, DIV, sfree, nfree))
        )
    end
    ind = _bool(e, lower(e.domfree, ef))
    out = node!(e.kb, NOT, BOOL, Int32[ind])
    held = node!(e.kb, OR, BOOL, Int32[held, out])
    sind = node!(e.kb, RESTRICT, REAL, Int32[select!(e.kb, ind, _real(e, v), zero_)], 0)
    nind = node!(e.kb, RESTRICT, REAL, Int32[select!(e.kb, ind, one_, zero_)], 0)
    sfree = node!(e.kb, RESTRICT, REAL, Int32[select!(e.kb, held, zero_, _real(e, v))], 0)
    nfree = node!(e.kb, RESTRICT, REAL, Int32[select!(e.kb, held, zero_, one_)], 0)
    nfine = prod(d -> e.dims[d] == 1 ? 1.0 : 2.0^mf, 1:N)
    allfree = _cmp(e, EQ, nfree, constant!(e.kb, nfine))    # every child in-domain and free
    noind = _cmp(e, EQ, nind, zero_)
    nofree = _cmp(e, EQ, nfree, zero_)
    return select!(
        e.kb, allfree, whole,
        select!(
            e.kb, nofree, select!(e.kb, noind, whole, _op(e, DIV, sind, nind)),
            _op(e, DIV, sfree, nfree)
        )
    )
end
# a spatial operator reads its field on the field's own grid. In an equation of a field on
# another `Coarse` level `crossgrid_form` has already made it an aux field of the operand's
# grid; the places it does not reach (a face value, a mask) keep this refusal
function _same_level!(e::Env, u, what)
    _flevel(e, operation(u)) == e.level && return nothing
    lf = _flevel(e, operation(u))
    return _lerr(
        u, string(
            what, " reads `", operation(u), "` on ",
            lf == 0 ? "the fine grid" : "`Coarse($(2^lf))`", ", and the ",
            "term is evaluated on ", if e.level == 0
                "the fine grid"
            else
                "`Coarse($(2^e.level))`"
            end,
            "; a spatial operator reads its ",
            "field on that field's own grid; outside an equation (a face value, a mask) \
                write it as an aux field on the ",
            "grid of `", operation(u), "` (`L ~ laplacian(", operation(u),
            ")` with `lattice_level` as `", operation(u), "`'s) and read `L`"
        )
    )
end
_isfield(e::Env, u) = iscall(u) && haskey(e.fields, operation(u))
function _fieldarg(e::Env, u)
    u = unwrap(u)
    return if _isfield(e, u)
        (u, 0)
    elseif iscall(u) && operation(u) === getindex && _isfield(e, unwrap(arguments(u)[1]))
        (unwrap(arguments(u)[1]), Int(unwrap_const(arguments(u)[2])))
    else
        _lerr(u, "the operand must be a field read `c(t, x, y)`")
    end
end

"""Per-axis flux-form second difference `(1/h²) Σ± K_face (c± − c)` (K = nothing: K ≡ 1)."""
function _secdiff(e::Env, d, K, c, mean)
    any(!iszero, e.offset) && _lerr(c, "a spatial operator inside an operator coefficient")
    u, comp = _fieldarg(e, c)
    e.fields[operation(u)][2] in (U8, I32, U32) &&
        _lerr(c, "a spatial operator of an integer input")
    _same_level!(e, u, "the spatial operator")
    ids, lane = e.fields[operation(u)]
    ld(o) = load!(e.kb, ids[max(comp, 1)], lane; offset = o, policy = RESOLVE)
    c0 = ld(e.offset)
    Kc = K === nothing ? nothing : _real(e, lower(K, e))
    terms = map((-1, 1)) do s
        o = _unit(e, d, s)
        diff = _op(e, ADD, ld(o), arith!(e.kb, NEG, c0))
        K === nothing && return diff
        Kn = _real(e, lower(K, _shift(e, o; face = true)))
        sum_ = _op(e, ADD, Kc, Kn)
        face = if mean === :arithmetic
            _op(e, MUL, constant!(e.kb, 0.5), sum_)
        else
            select!(
                e.kb, _cmp(e, EQ, sum_, constant!(e.kb, 0.0)), constant!(e.kb, 0.0),
                _op(e, DIV, _op(e, MUL, constant!(e.kb, 2.0), Kc, Kn), sum_)
            )
        end
        return _op(e, MUL, face, diff)
    end
    return _op(e, MUL, constant!(e.kb, 1 / e.h[d]^2), _op(e, ADD, terms...))
end
# the six neighbors of a hexagonal site in axial coordinates
const HEX6 = ((1, 0), (-1, 0), (0, 1), (0, -1), (1, -1), (-1, 1))

"""
Hexagonal `Δc ≈ 2/(3h²) Σₙ (cₙ − c)`. A neighbor outside the domain reads `c` (zero flux). A
neighbor outside the box reads the ghost of the face it leaves through (a field with no
face condition, `e.ghosted` without it, reads `c` there: zero flux): an axial
neighbor its own face's, a diagonal neighbor `±(e₁ − e₂)` axis 1's face when it leaves along
axis 1 (a corner site's too), else axis 2's; the ghost is the `RESOLVE` read one step along
that axis, so the face rule (zero flux, Dirichlet, Robin; lattice units along the link)
applies with the site's own value, as the solver's ghost rule does (`Solvers.CellOperator`,
`hex = true`).
"""
function _hexlap(e::Env{N}, c) where {N}
    any(!iszero, e.offset) && _lerr(c, "a spatial operator inside an operator coefficient")
    u, comp = _fieldarg(e, c)
    e.fields[operation(u)][2] in (U8, I32, U32) &&
        _lerr(c, "a spatial operator of an integer input")
    _same_level!(e, u, "the spatial operator")
    ids, lane = e.fields[operation(u)]
    f = ids[max(comp, 1)]
    c0 = load!(e.kb, f, lane; offset = (0, 0), policy = INSIDE)
    function inside(fid, o)
        return node!(
            e.kb, INSIDE_OP,
            BOOL,
            Int32[],
            access!(
                e.kb, Access{N}(
                    fid, Int8(0), Sel(Int16(1)), Sel(NTuple{N, Int16}(o)), Int8(0), INSIDE
                )
            )
        )
    end
    indom(o) = _indomain(e.kb, e.domain, N, o)
    ghost(o) = load!(e.kb, f, lane; offset = o, policy = RESOLVE)
    terms = map(HEX6) do o
        # no face condition but zero flux: the site's own value
        if !(f in e.ghosted)
            ok = inside(f, o)
            e.domain == 0 ||
                (ok = node!(e.kb, AND, BOOL, Int32[ok, indom(o), indom((0, 0))]))
            return _op(
                e, ADD,
                select!(e.kb, ok, load!(e.kb, f, lane; offset = o, policy = CLAMP), c0),
                arith!(e.kb, NEG, c0)
            )
        end
        nb = load!(e.kb, f, lane; offset = o, policy = CLAMP)
        e.domain == 0 ||
            (
            nb = select!(
                e.kb, node!(e.kb, AND, BOOL, Int32[indom(o), indom((0, 0))]), nb,
                c0
            )
        )
        g = if all(!iszero, o)
            select!(e.kb, inside(f, (o[1], 0)), ghost((0, o[2])), ghost((o[1], 0)))
        else
            ghost(o)
        end
        _op(e, ADD, select!(e.kb, inside(f, o), nb, g), arith!(e.kb, NEG, c0))
    end
    return _op(e, MUL, constant!(e.kb, 2 / (3 * e.h[1]^2)), _op(e, ADD, terms...))
end

function _axis(e::Env, x)
    (
        d = findfirst(v -> isequal(v, x), e.xs);
        d === nothing ? _lerr(x, "not a spatial variable") : d
    )
end

"""
First-order upwind `∇⋅(u c)`; a closed face carries no advective flux. The velocity is an
array field `u(t, x, y)` with one component per axis, or a vector of one term per axis
(`[ux, uy]`: parameters, fields, any lowered term), each evaluated at the site and at its
neighbor as an operator coefficient is.
"""
function _advect(e::Env{N}, uvel, c) where {N}
    v = unwrap(uvel)
    comps = velocity_terms(v)
    if comps === nothing
        _isfield(e, v) && length(e.fields[operation(v)][1]) == N || _lerr(
            uvel, "`Advect` takes the velocity array field `u(t, x, y)` with $N " *
                "components, or a vector of $N terms (`[ux, uy]`)"
        )
    else
        length(comps) == N ||
            _lerr(uvel, "`Advect` takes a velocity of $N components (one per axis); \
                got $(length(comps))")
    end
    # (a velocity field on another `Coarse` level is read as any field read is there)
    function vel(d, o)
        if comps === nothing
            if _flevel(e, operation(v)) == e.level
                return _real(
                    e,
                    load!(
                        e.kb, e.fields[operation(v)][1][d],
                        e.fields[operation(v)][2]; offset = o, policy = CLAMP
                    )
                )
            else
                return _real(e, lower(unwrap(Symbolics.wrap(v)[d]), _shift(e, o)))
            end
        else
            return _real(e, lower(comps[d], _shift(e, o)))
        end
    end
    u, comp = _fieldarg(e, c)
    _same_level!(e, u, "`Advect`")
    function cl(o)
        return load!(
            e.kb, e.fields[operation(u)][1][max(comp, 1)], e.fields[operation(u)][2];
            offset = o, policy = RESOLVE
        )
    end
    z = _unit(e, 1, 0)
    divs = map(1:N) do d
        fl = map((-1, 1)) do s
            o = _unit(e, d, s)
            uf = _op(e, MUL, constant!(e.kb, 0.5), _op(e, ADD, vel(d, z), vel(d, o)))
            up, dn = s > 0 ? (cl(z), cl(o)) : (cl(o), cl(z))      # upwind side for uf > 0
            F = select!(
                e.kb, _cmp(e, LT, constant!(e.kb, 0.0), uf), _op(e, MUL, uf, up),
                _op(e, MUL, uf, dn)
            )
            ins = node!(
                e.kb, INSIDE_OP,
                BOOL,
                Int32[],
                access!(
                    e.kb, Access{N}(
                        e.fields[operation(u)][1][max(comp, 1)], Int8(0), Sel(Int16(1)),
                        Sel(
                            NTuple{
                                N, Int16,
                            }(o)
                        ), Int8(0), INSIDE
                    )
                )
            )
            F = select!(e.kb, ins, F, constant!(e.kb, 0.0))
            return s > 0 ? F : arith!(e.kb, NEG, F)
        end
        _op(e, MUL, constant!(e.kb, 1 / e.h[d]), _op(e, ADD, fl...))
    end
    return _op(e, ADD, divs...)
end

"""
    velocity_terms(v) -> Vector or nothing

The terms of a velocity written as a vector, one per axis: a symbolic array literal
(`Advect(Upwind1())([ux, uy], c)`) or a vector of numbers (`[0.3, 0.0]`, a constant).

# Arguments
- `v`: the velocity of an `Advect` term.

# Returns
- One term per axis, or `nothing` for any other velocity (an array field `u(t, x, y)`).
"""
function velocity_terms(v)
    w = unwrap_const(unwrap(v))
    w isa AbstractVector{<:Number} && return collect(w)          # a constant velocity
    iscall(v) && operation(v) === SymbolicUtils.array_literal || return nothing
    # (the literal's shape, a tuple, comes first)
    return [y for y in arguments(v) if !(unwrap_const(y) isa Tuple)]
end

# matched with `===`, never through a hash (D-107: another build hashes functions
# differently)
const _UNARY = ((sqrt, SQRT), (exp, EXP), (log, LOG), (abs, ABS))
const _CMP = (
    ((<), LT, false), ((<=), LE, false), ((>), LT, true),
    ((>=), LE, true), ((==), EQ, false),
)
# the other calls `lower` takes by identity: arithmetic, `ifelse` and the logic of
# conditions
const _OPS = (+, -, *, /, ^, min, max, clamp, ifelse, !=, !, &, |)

# the declared size of the array parameter `T` (`(n,)` for `T[1:n]`, `(n1, n2)` for `J[1:n1,
# 1:n2]`); a table is stored flat, in column-major order (`vec(J)`)
_table_dims(T) = Tuple(length.(SymbolicUtils.shape(unwrap(T))))

# the place of the literal entry `ix` of table `T` (read as `u`) in its flat, column-major
# storage: one integer literal per axis, each inside its axis
function _entry(u, T, ix)
    dims = _table_dims(T)
    length(ix) == length(dims) && all(i -> i isa Real && isinteger(i), ix) ||
        _lerr(
        u, "an entry of a table takes one integer literal per axis ($(length(dims))); " *
            "read a computed index with `value_at`"
    )
    n = Int.(ix)
    all(d -> 1 <= n[d] <= dims[d], eachindex(n)) ||
        _lerr(u, "the entry is outside the table's size $(join(dims, "×"))")
    return LinearIndices(dims)[n...]
end

# `value_at(J, a, b)`: one read of the flat table at `(clamp(b) − 1) n1 + clamp(a)`, each
# index clamped into its axis; index 0 in either argument gives index 0, which reads 0
# (`oob = :zero_at_0`), as the host method does
function _pair_read(e::Env, u, a)
    J = unwrap(a[1])
    haskey(e.tables, J) ||
        _lerr(u, "`value_at(J, a, b)` reads an array parameter `J`")
    dims = _table_dims(J)
    length(dims) == 2 ||
        _lerr(u, "`value_at(J, a, b)` reads a matrix parameter (`J[1:n1, 1:n2]`)")
    i, j = (cast!(e.kb, _num(e, [lower(y, e)])[1], I32) for y in a[2:3])
    k(v) = constant!(e.kb, v, I32)
    z = node!(e.kb, OR, BOOL, Int32[_cmp(e, EQ, i, k(0)), _cmp(e, EQ, j, k(0))])
    ci, cj = (_op(e, MIN, _op(e, MAX, x, k(1)), k(n)) for (x, n) in zip((i, j), dims))
    flat = _op(e, ADD, _op(e, MUL, _op(e, ADD, cj, k(-1)), k(dims[1])), ci)
    return table!(e.kb, e.tables[J]..., select!(e.kb, z, k(0), flat))
end

# the supported calls, for the refusal of any other call
const CALLS_HINT = "the supported calls are `+ - * / ^`, `min`, `max`, `clamp`, \
    `== != < <= > >= ! & |`, `ifelse`, `sqrt`, `exp`, `log`, `abs`, \
    $(join(("`$f`" for f in CALLS), ", ")); a registered or special function \
    (`erf`, `@register_symbolic`) has no device body and is not one of them"

"""
    lowers_call(f) -> Bool

Whether the lattice lowering takes a call of `f` inside a term: arithmetic (`+ - * / ^`,
`min`, `max`, `clamp`), comparisons and logic (`== != < <= > >= ! & |`), `ifelse`, `sqrt`,
`exp`, `log`, `abs` and the calls of the IR (`sin`, `cos`, `tan`, `tanh`, `sinh`, `cosh`,
`cbrt`, `exp2`, `log2`, `log10`, `expm1`, `log1p`, `atan`, `floor`, `ceil`, `round`,
`sign`, `mod`, `rem`), and `identity` (SymbolicUtils keeps `π` and `ℯ` as
`identity(π)`). `mod` and `rem` are Base's float methods; `clamp(x, lo, hi)` lowers as
Base's `ifelse(x > hi, hi, ifelse(x < lo, lo, x))`. A special function (`erf`) or a
function registered with `@register_symbolic` is not taken: it has no device body in the
IR. It is the one
allowlist across callers: any caller that converts its own terms (`PottsDynamics`) asks it, so a
call lowers consistently everywhere.
The operators (`laplacian`, `DivKGrad`, `Advect`, `Differential`), the reads (`value_at`,
`ismember`) and the field reads are terms of their own, not calls in this sense.

# Arguments
- `f`: a function.

# Returns
- `true` when the lowering takes a call of `f`.

# Examples
```jldoctest
julia> using LatticePDE

julia> LatticePDE.lowers_call(exp), LatticePDE.lowers_call(x -> x)
(true, false)
```
"""
function lowers_call(f)
    return f === identity || any(g -> g === f, _OPS) || any(r -> r[1] === f, _CMP) ||
        any(r -> r[1] === f, _UNARY) ||
        (f isa Function && nameof(f) in CALLS)
end

"""
    lower(x, env) -> node id

Lower the MTK term `x` into `env.kb`. Every term without a lattice meaning is an
`ArgumentError` that names it and the supported form.
"""
function lower(x, e::Env{N}) where {N}
    u = unwrap(x)
    u isa SymbolicUtils.BasicSymbolic || return _literal(e, u)
    SymbolicUtils.isconst(u) && return _literal(e, unwrap_const(u))
    if !(e.leaf isa Nothing)
        r = e.leaf(u, e)
        r === nothing || return r
    end
    fk = _fold_kind(u, e)                                  # fine reads in a coarse term
    fk === :product && return _fold_product(u, e)
    fk === nothing || return _fold(u, e, fk)
    if SymbolicUtils.issym(u)
        haskey(e.params, u) && return param!(e.kb, e.params[u])
        isequal(u, e.t) && return runtime!(e.kb, RUNTIME_T)
        # cell-center coordinate lo + (i − ½) h
        d = findfirst(v -> isequal(v, u), e.xs)
        d === nothing &&
            _lerr(u, "not a declared parameter (`ps`), dependent or independent variable")
        i = _real(e, _op(e, ADD, coord!(e.kb, d), constant!(e.kb, e.offset[d], I32)))
        return _op(
            e, ADD, constant!(e.kb, e.lo[d] - e.h[d] / 2),
            _op(e, MUL, constant!(e.kb, e.h[d]), i)
        )
    end
    f, a = operation(u), arguments(u)
    _isfield(e, u) && return _load(e, u, 0)
    # an irrational kept symbolically (`identity(Const(π))`, SymbolicUtils 4): its value
    f === identity && length(a) == 1 && return lower(a[1], e)
    if f === getindex
        b = unwrap(a[1])
        _isfield(e, b) && return _load(e, b, Int(unwrap_const(a[2])))
        # an entry `T[i]` or `J[i, j]`: its place in the flat, column-major table
        haskey(e.tables, b) &&
            return table!(
            e.kb, e.tables[b]...,
            constant!(e.kb, _entry(u, b, map(y -> unwrap_const(unwrap(y)), a[2:end])), I32)
        )
        _lerr(u, "indexing is defined for array fields and array parameters only")
    end
    (f isa Shift || f isa Hold || f isa Sample || f isa Pre) &&
        _lerr(u, "`$f` has no meaning on the right side; $SHIFT_HINT")
    e.hex && (f isa DivKGrad || f isa Differential || f isa Advect) &&
        _lerr(u, "only `laplacian(c)` is defined on a hexagonal grid")
    f === laplacian && e.hex && return _hexlap(e, a[1])
    f === laplacian &&
        return _op(e, ADD, (_secdiff(e, d, nothing, a[1], :harmonic) for d in 1:N)...)
    f isa DivKGrad &&
        return _op(e, ADD, (_secdiff(e, d, a[1], a[2], f.mean) for d in 1:N)...)
    if f isa Differential
        r = _raw_flux(u)
        r === nothing && _lerr(u, "a raw derivative that is not a flux form; $RAW_HINT")
        return _secdiff(e, _axis(e, f.x), r[1], r[2], :harmonic)
    end
    f isa Advect && return _advect(e, a[1], a[2])
    if f === ismember
        k, s = lower(a[1], e), unwrap_const(a[2])
        s isa Tuple && all(v -> v isa Integer, s) ||
            _lerr(u, "the kind set is a tuple of integer literals")
        eqs = Int32[_cmp(e, EQ, k, constant!(e.kb, v, I32)) for v in s]
        return length(eqs) == 1 ? eqs[1] : node!(e.kb, OR, BOOL, eqs)
    end
    if f === value_at && length(a) == 2
        haskey(e.tables, unwrap(a[1])) ||
            _lerr(u, "`value_at(T, k)` reads an array parameter `T`; site and cell reads \
                are CPM terms")
        return table!(
            e.kb, e.tables[unwrap(a[1])]...,
            cast!(e.kb, _num(e, [lower(a[2], e)])[1], I32)
        )
    end
    f === value_at && length(a) == 3 && return _pair_read(e, u, a)
    f === ifelse && return cond!(
        e.kb, _bool(e, lower(a[1], e)), _num(
            e, [
                lower(a[2], e), lower(a[3], e),
            ]
        )...
    )
    i = findfirst(r -> r[1] === f, _CMP)
    if i !== nothing
        _, op, swap = _CMP[i]
        p, q = lower(a[1], e), lower(a[2], e)
        return swap ? _cmp(e, op, q, p) : _cmp(e, op, p, q)
    end
    f === (!=) &&
        return node!(e.kb, NOT, BOOL, Int32[_cmp(e, EQ, lower(a[1], e), lower(a[2], e))])
    f === (!) && return node!(e.kb, NOT, BOOL, Int32[_bool(e, lower(a[1], e))])
    (f === (&) || f === (|)) &&
        return node!(
        e.kb, f === (&) ? AND : OR, BOOL, Int32[
            _bool(e, lower(y, e))
                for y in a
        ]
    )
    ids = Int32[lower(y, e) for y in a]
    f === (+) && return _op(e, ADD, ids...)
    f === (*) && return _op(e, MUL, ids...)
    if f === (-)
        length(ids) == 1 && return arith!(e.kb, NEG, _num(e, ids)...)
        return _op(e, ADD, ids[1], arith!(e.kb, NEG, _num(e, ids[2:2])...))
    end
    f === (/) && return arith!(e.kb, DIV, _real(e, ids[1]), _real(e, ids[2]))
    (f === min || f === max) && return _op(e, f === min ? MIN : MAX, ids...)
    if f === (^)
        p = unwrap_const(unwrap(a[2]))
        p isa Real && isinteger(p) &&
            return node!(
            e.kb, POWI, _type(e, _num(e, ids[1:1])[1]), _num(e, ids[1:1]), Int(p)
        )
        p isa Real && p == 0.5 && return arith!(e.kb, SQRT, _real(e, ids[1]))
        return arith!(
            e.kb, EXP,
            _op(e, MUL, _real(e, ids[2]), arith!(e.kb, LOG, _real(e, ids[1])))
        )
    end
    i = findfirst(r -> r[1] === f, _UNARY)
    i === nothing || return arith!(e.kb, _UNARY[i][2], _real(e, ids[1]); type = REAL)
    # `clamp(x, lo, hi)` as Base defines it: `ifelse(x > hi, hi, ifelse(x < lo, lo, x))`
    if f === clamp && length(ids) == 3
        x, lo, hi = _num(e, ids)
        return cond!(e.kb, _cmp(e, LT, hi, x), hi, cond!(e.kb, _cmp(e, LT, x, lo), lo, x))
    end
    f isa Function && nameof(f) in CALLS && length(ids) == call_arity(nameof(f)) &&
        return call!(e.kb, nameof(f), ids...)
    return _lerr(u, "`$f` has no lattice lowering; $CALLS_HINT")
end
