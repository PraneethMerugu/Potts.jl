# Random draws inside a model (D-150 G2): `randn()`, the bounded form `randn(μ, σ;
# lower_bound)`, and the guard that turns any other RNG call in a model body into an error
# naming it (a Base RNG call would otherwise run once, at build time, and become a
# constant).
#
# A draw is addressed by (seed, MCS, cell or site, occurrence): the occurrence is the draw's
# number in the model (`_next_number!`), shared by `rand()` and `randn()`.

"""`random_normal(n)`: the `n`-th authored draw of a model, standard normal."""
random_normal(n) = throw(ArgumentError("`random_normal` is symbolic-only"))
"""
`random_normal_above(n, μ, σ, lower_bound)`: the `n`-th authored draw, `μ + σ z` redrawn
while `≤ lower_bound`.
"""
function random_normal_above(n, μ, σ, lower_bound)
    throw(ArgumentError("`random_normal_above` is symbolic-only"))
end
Symbolics.@register_symbolic random_normal(n)
Symbolics.@register_symbolic random_normal_above(n, μ, σ, lower_bound)

"""
`randn()` inside a model: a standard normal draw with `rand()`'s contract, fresh per MCS and
per cell (or site), from its own counter-based stream (a pure function of the seed, the MCS,
the cell or site and the draw's occurrence in the model). Available in updates, equations,
division conditions and rules; not in energies, drives or constraints.

`randn(μ, σ)` is `μ + σ * randn()`. `randn(μ, σ; lower_bound)` redraws while the value is
`≤ lower_bound` (a truncated normal, e.g. `randn(2.0, 0.4; lower_bound = 0.0)` for a
positive size threshold): each attempt is a new draw of the same address, at most
`CorePotts.MAX_DRAW_ATTEMPTS` (64); if every attempt is `≤ lower_bound` the value is NaN and
the run's status word fails it (`ReturnCode.Failure`). For a bound below `μ + 2σ` that never
happens in practice (p⁶⁴).

Base's other forms (`randn(dims…)`, `randn(rng)`, `randn(T)`) are not model quantities; they
are errors when the model is built. Note that `randn(a, b)` is the mean and the SD here, not
dimensions.
"""
function _randn(args...; lower_bound = nothing)
    _in_default() &&
        throw(ArgumentError("`randn()` is not available in a variable's default; a cell \
            variable's default may draw `rand()` or `rand(set)`"))
    isempty(args) && lower_bound === nothing && return random_normal(Num(_next_number!()))
    length(args) == 2 ||
        _rng_error(:randn, args, lower_bound === nothing ? (;) : (; lower_bound))
    μ, σ = args
    for (what, v) in (("μ", μ), ("σ", σ), ("lower_bound", lower_bound))
        (v === nothing || v isa Real || v isa Num) ||
            throw(ArgumentError("`randn(μ, σ; lower_bound)`: `$what` must be a number or \
                a model expression, got $(repr(v))"))
    end
    σ isa Real && !(σ isa Num) && σ < 0 &&
        throw(ArgumentError("`randn(μ, \
            σ$(lower_bound === nothing ? "" : "; lower_bound"))`: σ = $σ is negative"))
    lower_bound === nothing && return μ + σ * random_normal(Num(_next_number!()))
    Threads.atomic_add!(_BOUNDED_BUILT, 1)
    return random_normal_above(Num(_next_number!()), μ, σ, lower_bound)
end

"""
`rand()` inside a model (`_rand()`, vocabulary.jl) and `rand(set)`; any other form of `rand`
is an error naming the call.
"""
_rand(args...) = _rng_error(:rand, args, (;))

"""
`rand(set)` inside a model: an element of `set` drawn with equal probability, fresh per MCS
and per cell (or site), from one `rand()` draw. `set` is a tuple or vector of numbers or
model expressions (such as kinds, `rand((stem, progenitor))`), or of vectors of one length
(such as division planes, `normal = rand(((1, 0), (0, 1)))`); the vectors' components share
the draw. A set of one element is that element, with no draw. A range of numbers lowers to
arithmetic on the draw (below). Available where `rand()` is.
"""
function _rand(set::Union{Tuple, AbstractVector})
    isempty(set) && throw(ArgumentError("`rand(set)`: the set is empty"))
    items = Any[_set_item(set, v) for v in set]
    lengths = unique(map(v -> v isa Tuple ? length(v) : 0, items))
    length(lengths) == 1 ||
        throw(ArgumentError("`rand(set)`: the elements are all numbers or all vectors of \
            one length; got $(repr(set))"))
    length(items) == 1 && return only(items)
    u = _rand()
    n = length(items)
    # element k for u ∈ [(k - 1)/n, k/n)
    pick(vs) = foldr(
        ((k, v), rest) -> ifelse(n * u < k, v, rest), collect(enumerate(vs))[1:(n - 1)];
        init = vs[n]
    )
    m = only(lengths)
    m == 0 && return pick(items)
    return ntuple(q -> pick([v[q] for v in items]), m)
end
"""
`rand(r)` for a range of numbers `r` (`1:6`, `-3:5`, `Base.OneTo(n)`, `10:-2:0`,
`0.0:0.25:1.0`): `first(r) + step(r) * k` with `k = floor(n * u)` for one `rand()` draw `u`
and `n = length(r)`, the element `rand(collect(r))` picks for the same draw, as an
expression of constant size in `n` (#183). On a float range, the value is computed in the
model's number type and can differ from `r[k + 1]` by rounding. `n` is at most 2²³ (a
`Float32` model's draw has 2²³ values); the draw's resolution biases an element by at most
`n / 2²³` (`n / 2³²` in a `Float64` model).
"""
function _rand(r::AbstractRange{<:Real})
    isempty(r) && throw(ArgumentError("`rand(set)`: the set is empty"))
    n = length(r)
    n == 1 && return first(r)
    n <= _RANGE_MAX || throw(
        ArgumentError("`rand(r)`: the range has $n elements, more than 2^23: a model's \
            `rand()` draw has 2^23 values in Float32, so some elements could not be drawn; \
            draw from a shorter range")
    )
    return first(r) + step(r) * _range_index(n * _rand(), n)
end
const _RANGE_MAX = 2^23
"""
`_range_index(x, n)`: `floor(x)` for `x = n u`, `u` in (0, 1), as an `Int32` clamped to
`0:(n - 1)` (branch-free and without a throw, for kernels; `n ≤ 2²³`).
"""
@inline function _range_index(x, n)        # untyped: `Num` methods are registered
    # in x's own type, then trunc (floor for x ≥ 0); the Int32 clamp catches a NaN
    k = unsafe_trunc(Int32, clamp(x, zero(x), oftype(x, n - 1)))
    return clamp(k, Int32(0), (n % Int32) - Int32(1))
end
Symbolics.@register_symbolic _range_index(x, n)
# piecewise constant: zero derivative (as `floor`)
Symbolics.@register_derivative _range_index(x, n) I Symbolics.unwrap(Num(0))
# a number or a model expression (a `Num`, or a raw symbolic term such as an `ifelse`)
_is_scalar_item(x) = x isa Real || x isa SymbolicUtils.BasicSymbolic
function _set_item(set, v)
    _is_scalar_item(v) && return v
    v isa Union{Tuple, AbstractVector} && !isempty(v) && all(_is_scalar_item, v) &&
        return Tuple(v)
    throw(ArgumentError("`rand(set)`: an element is a number, a model expression or a \
        vector of them; got $(repr(v)) in $(repr(set))"))
end

# What a model's construction built (D-150): every contact fold, bounded draw and fold that
# can fail (`argmax`, `only`) bumps a counter, and the constructor records whether its own
# window saw any in the system's metadata, so models without them skip the walks that look
# for them at `mtkcompile` and `PottsProblem`. A concurrent build can only turn a `false`
# into `true` (a walk, never a miss); systems built without the macro carry no record and
# are walked.
const _FOLDS_BUILT = Threads.Atomic{Int}(0)
const _BOUNDED_BUILT = Threads.Atomic{Int}(0)
const _CHECKED_BUILT = Threads.Atomic{Int}(0)
"""Metadata key: `(; folds, bounded, checked)`, what the model constructor built."""
struct _BuiltFeatures end
_feature_counts() = (_FOLDS_BUILT[], _BOUNDED_BUILT[], _CHECKED_BUILT[])
function _built_metadata(c0)
    return Base.ImmutableDict(
        Base.ImmutableDict{DataType, Any}(), _BuiltFeatures => (;
            folds = _FOLDS_BUILT[] != c0[1],
            bounded = _BOUNDED_BUILT[] != c0[2],
            checked = _CHECKED_BUILT[] != c0[3],
        )
    )
end
"""
Whether `sys` may contain feature `k` (`:folds`, `:bounded`, `:checked`): `false` only if
its constructor built none.
"""
function _may_have(sys, k::Symbol)
    m = get(_p(sys, :metadata), _BuiltFeatures, nothing)
    return m === nothing || getfield(m, k)::Bool
end

function _rng_error(name, args, kws)
    shown = join(
        Iterators.flatten(
            (
                map(repr, args), ("$k = $(repr(v))" for (k, v) in pairs(kws)),
            )
        ), ", "
    )
    throw(
        ArgumentError(
            "`$name($shown)` is not available in a model: the model's random draws are " *
                "`rand()` (uniform on (0, 1)), `rand(set)`, `randn()` and " *
                "`randn(μ, σ; lower_bound)`, " *
                "each fresh per MCS and per cell or site. A Base RNG call would run once, \
                    when the model is built"
        )
    )
end

# Random-number functions a model body may not call (Base and the Random stdlib): `rand`
# and `randn` are the model's own (`_rand`, `_randn`) unless qualified, the others are
# errors
const _RNG_NAMES = (
    :rand, :randn, :randexp, :rand!, :randn!, :randexp!, :randperm, :randperm!, :randcycle,
    :randcycle!, :shuffle, :shuffle!, :bitrand, :randstring, :randsubseq, :randsubseq!,
    :seed!,
)

"""
`_rng_call(name, args...; kws...)`: a call of an RNG function `name` written in a model
body, unqualified for the names the model does not bind (`randexp(…)`, `shuffle(…)`, …) or
qualified (`Base.rand(…)`, `Random.randn(…)`, …). `rand()`, `randn()` and
`randn(μ, σ; lower_bound)` are the model's draws; anything else is an `ArgumentError` naming
the call.
"""
function _rng_call(name::Symbol, args...; kws...)
    name === :rand && isempty(args) && isempty(kws) && return _rand()
    name === :randn && return _randn(args...; kws...)
    return _rng_error(name, args, NamedTuple(kws))
end

# The callee of a call expression, if it is an RNG function: `rand`, `Base.rand`,
# `Random.shuffle`, … (`nothing` otherwise). `rand` and `randn` unqualified are the model's
# own.
function _rng_callee(f)
    f isa Symbol && return f in _RNG_NAMES && !(f in (:rand, :randn)) ? f : nothing
    if f isa Expr && f.head === :. && length(f.args) == 2 && f.args[2] isa QuoteNode
        m, n = f.args[1], f.args[2].value
        (n isa Symbol && n in _RNG_NAMES) || return nothing
        (m === :Base || m === :Random || m == :(Random.Random)) && return n
    end
    return nothing
end

"""
The binding of `count` inside a model: `Base.count`, and the fold over a cell's contact
pairs `count(pred for _ in contacts)` / `count(pred for _ in contacts(rel))` (the macro
routes generator folds to `_fold_iter`/`_fold_or_gather`, which recognize `contacts`).
"""
struct _Count end
(::_Count)(args...; kws...) = count(args...; kws...)
Base.nameof(::_Count) = :count
Base.show(io::IO, ::_Count) = print(io, "count")

# `randn()` (two words of the draw at local index 0) and the bounded form
# (`bounded_gaussian`, its status word in the model state), lowered like `rand()` (lower.jl)
function _lower_normal(op, args, env)
    haskey(env.bind, :__draw) ||
        throw(PottsCompileError("`randn()` is only available in updates, equations, \
            division conditions and rules (not in $(_MODE_NAMES[env.mode]))"))
    key, mcs, entity = env.bind[:__draw]
    stream = CorePotts.stream_id(
        "Potts.draw.$(SymbolicUtils.unwrap_const(_unwrap(args[1])))"
    )
    op === random_normal &&
        return :(CorePotts.gaussian($(env.T), CorePotts.draw($key, $mcs, $entity, $stream)))
    μ, σ, lo = map(a -> lower(a, env), args[2:4])
    return :(
        CorePotts.bounded_gaussian(
            $(env.T), $key, $mcs, $entity, $stream, $μ, $σ, $lo,
            st.model.$(CorePotts.MODEL_STATUS)
        )
    )
end
