# Proposal laws (D-052, D-332): how a copy attempt picks its source among the target's
# proposal neighbors. A plain relation draws one neighbor uniformly; `UnlikeNeighbor`
# draws one uniformly among the neighbors of another cell. The law is part of the context's
# type (`LAW_KEY`): a context without the key compiles to the uniform draw, unchanged.

"""
    UnlikeNeighbor(relation)

The proposal law that draws the source of a copy among the target's neighbors of another
cell.

A copy attempt draws its target site as with a plain relation. Of the target's proposal
neighbors that are on the lattice, mobile and owned by another cell than the target's, it
then draws the source uniformly. A target without such a neighbor makes a null attempt, so
one MCS still counts one attempt per mobile site, and the attempts are not concentrated on
the cell boundaries. Pass it wherever a proposal relation goes:
`PottsProblem(…; proposal = UnlikeNeighbor(Moore(1)))`, `SequentialCPM(; proposal)`,
`CheckerboardCPM(; proposal)`, or `@neighborhoods proposal = UnlikeNeighbor(Moore(1))` in a
model.

A plain relation draws each neighbor with probability `1/K`, so a copy that has no effect
(a source of the target's own cell) is often drawn. `UnlikeNeighbor` draws only copies that
change the state, and so changes the kinetics. It is not symmetric: use
[`MetropolisHastings`](@ref) for a chain with the Boltzmann distribution as its stationary
law.

# Arguments
- `relation`: the proposal relation, a relation spec ([`Moore`](@ref),
  [`VonNeumann`](@ref), [`NeighborOrder`](@ref), …) or a resolved relation. Weights of a
  weighted relation are ignored.

# Examples
```jldoctest
julia> using CorePotts

julia> UnlikeNeighbor(Moore(1))
UnlikeNeighbor(Moore(1, false))
```

See also [`MetropolisHastings`](@ref), [`SequentialCPM`](@ref), [`PottsProblem`](@ref).
"""
struct UnlikeNeighbor{R}
    relation::R
    function UnlikeNeighbor(relation::R) where {R}
        relation isa Union{AbstractRelationSpec, Relation} || throw(
            ArgumentError(
                "UnlikeNeighbor: the relation must be a relation spec such as Moore(1) or \
                    a resolved relation, got $(repr(relation))"
            )
        )
        return new{R}(relation)
    end
end

function Base.show(io::IO, law::UnlikeNeighbor)
    print(io, "UnlikeNeighbor(", repr(law.relation; context = io), ")")
    return nothing
end

"""
    proposal_relation(proposal)

The relation a proposal draws its targets from: `proposal` itself when it is a relation,
and the law's relation for `UnlikeNeighbor`.
"""
proposal_relation(proposal) = proposal
proposal_relation(law::UnlikeNeighbor) = law.relation

# The law in the copy-step context: `UnlikeSource()` under the key `#law` (not an
# identifier, so no model name can clash), or no key for the uniform draw.
struct UnlikeSource end
const LAW_KEY = Symbol("#law")
_law_ctx(proposal) = (;)
_law_ctx(::UnlikeNeighbor) = NamedTuple{(LAW_KEY,)}((UnlikeSource(),))

# the context's proposal law: `nothing` (uniform) or `UnlikeSource()`, from its type
@inline function _proposal_law(ctx::NamedTuple{names}) where {names}
    return _proposal_law(ctx, Val(LAW_KEY in names))
end
@inline _proposal_law(::NamedTuple, ::Val{false}) = nothing
@inline _proposal_law(ctx::NamedTuple, ::Val{true}) = getfield(ctx, LAW_KEY)

# The owners of the proposal neighbors of target `t` (at `x`): the cell of each offset's
# site, or -1 for a site off the lattice, frozen, or `t` itself (the zero offset).
function _proposal_owners(σ, mob, lat, offsets::NTuple{K}, t, x) where {K}
    return ntuple(Val(K)) do k
        # bounds: k ≤ K = length(offsets)
        inside, y = shift(lat, x, @inbounds offsets[k])
        inside || return Int32(-1)
        s = linear_index(lat, y)
        (s != t && is_mobile(mob, s)) || return Int32(-1)
        # bounds: an inside site's linear index is ≤ nsites = length(σ)
        return @inbounds(σ[s]) % Int32
    end
end

# The direction (1:K) of the source of a copy at target `t` (at `x`) from the draw `rd`,
# under the context's proposal law; 0 for a null attempt. The uniform law draws any offset,
# and the attempt's own checks null it.
function _source_dir(rd::UInt32, σ, ctx, t, x)
    return _source_dir(_proposal_law(ctx), rd, σ, ctx, t, x)
end
function _source_dir(::Nothing, rd::UInt32, σ, ctx, t, x)
    K = length(ctx.proposal)
    return Int((UInt64(rd) * UInt64(K)) >> 32) + 1     # `bounded(rd, K) + 1`, inlined
end
function _source_dir(::UnlikeSource, rd::UInt32, σ, ctx, t, x)
    own = _proposal_owners(σ, ctx.mobility, ctx.lattice, ctx.proposal.offsets, t, x)
    a = @inbounds(σ[t]) % Int32                         # bounds: t is a site
    u = 0
    for o in own
        u += (o != Int32(-1)) & (o != a)
    end
    u == 0 && return 0
    r = bounded(rd, u)                                  # the r-th unlike neighbor, 0-based
    dir = 0
    c = 0
    for k in eachindex(own)
        o = @inbounds own[k]                            # bounds: k ∈ eachindex(own)
        hit = (o != Int32(-1)) & (o != a)
        dir = ifelse(hit & (c == r), k, dir)
        c += hit
    end
    return dir
end

"""
    proposal_ratio(law, owners, a, b, T) -> T

The Hastings ratio `R` of the copy of cell `b` onto a target of cell `a`: the probability
of the reverse copy over that of the copy, under the proposal law `law` (`nothing` for the
uniform law, `UnlikeSource()`). `owners` are the target's neighbor owners
(`_proposal_owners`). `R = 0` when `a` has no other neighbor of the target: the reverse copy
cannot be drawn.
"""
function proposal_ratio(law, owners::NTuple{K, Int32}, a, b, ::Type{T}) where {K, T}
    m = 0
    na = 0
    nb = 0
    for o in owners
        m += o != Int32(-1)
        na += o == a
        nb += o == b
    end
    return _ratio(law, m, na, nb, T)
end
# na / nb, the counts of the uniform law (K cancels); nb ≥ 1 (the source)
@inline _ratio(::Nothing, m, na, nb, ::Type{T}) where {T} = T(na) / T(nb)
# (na / (m - nb)) / (nb / (m - na)); m - nb ≥ na, so na = 0 is the only zero denominator
@inline function _ratio(::UnlikeSource, m, na, nb, ::Type{T}) where {T}
    return na == 0 ? zero(T) : T(na * (m - na)) / T(nb * (m - nb))
end

# The acceptance of a copy `prop` with energy change `dH` and uniform `u`. Only
# `MetropolisHastings` reads the proposal ratio; the other laws compile to `accept`.
_accept(law, σ, ctx, prop, dH::T, temperature::T, u::T) where {T} =
    accept(law, dH, temperature, u)
function _accept(
        law::MetropolisHastings, σ, ctx, prop, dH::T, temperature::T, u::T
    ) where {T}
    own = _proposal_owners(
        σ, ctx.mobility, ctx.lattice, ctx.proposal.offsets, prop.target, prop.x
    )
    R = proposal_ratio(_proposal_law(ctx), own, prop.old, prop.new, T)
    return accept(law, dH, temperature, u, R)
end
