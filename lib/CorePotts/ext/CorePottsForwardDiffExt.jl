# The float parts of a ForwardDiff `Dual` of a float, for the exact sums (cell sums and
# `@convert_sites` compound writes, spatial.jl): part 1 is the value, part k + 1 the partial
# k. Each part is summed by the float path, and the Dual is rebuilt with the same tag.
module CorePottsForwardDiffExt

using CorePotts: CorePotts
using ForwardDiff: Dual, Partials, partials, value

CorePotts._nparts(::Type{Dual{Tg, V, N}}) where {Tg, V <: CorePotts._PartFloat, N} = N + 1
CorePotts._part_type(::Type{Dual{Tg, V, N}}) where {Tg, V <: CorePotts._PartFloat, N} = V

@inline CorePotts._get_part(d::Dual, ::Val{1}) = value(d)
# a static k ≤ N + 1 indexes the partials' tuple directly (no bounds check remains)
@inline CorePotts._get_part(d::Dual, ::Val{k}) where {k} = partials(d).values[k - 1]

@inline function CorePotts._set_part(d::Dual{Tg, V, N}, ::Val{1}, v::V) where {Tg, V, N}
    return Dual{Tg}(v, partials(d))
end
@inline function CorePotts._set_part(
        d::Dual{Tg, V, N}, ::Val{k}, v::V
    ) where {Tg, V, N, k}
    ps = partials(d).values
    return Dual{Tg}(value(d), Partials(ntuple(q -> ifelse(q == k - 1, v, ps[q]), Val(N))))
end

end
