# Paired 32-bit words: an `Int64` value held as a low word (`UInt32`) and a high word
# (`Int32`), `v = hi·2³² + lo`, so that its sums and minima need only 32-bit atomics (Metal
# has no 64-bit atomic adds). The lifecycle and `@convert_sites` pipelines keep every
# `Int64` sum and every 64-bit key in this form, on every backend; the float cell sums
# (`_cr_add!`) take it through `_paired`.

"""
    _PairedArray(lo, hi)

An `Int64` array held as two 32-bit word arrays of one shape: `lo` (`UInt32`) and `hi`
(`Int32`), each value `hi·2³² + lo`. A plain read joins the two words and a plain write
splits the value. The atomic operations need only 32-bit atomics:

- `_atomic_add!(a, I, v)` adds the low word, then the high word with the low word's carry.
  The sum is exact while it stays in the `Int64` range, in any order of the adds.
- A key minimum takes two passes in two launches: `_key_min_high!` takes the least high
  word, then `_key_min_low!` the least low word among the keys whose high word is that
  least one. The words order as the `Int64` keys do (signed high word, unsigned low word).

A value is whole only after the launch that adds to it has ended: a read during the
launch can see one word updated and the other not.
"""
struct _PairedArray{N, L <: AbstractArray{UInt32, N}, H <: AbstractArray{Int32, N}} <:
    AbstractArray{Int64, N}
    lo::L
    hi::H
end
Adapt.@adapt_structure _PairedArray

Base.size(a::_PairedArray) = size(a.lo)
Base.@propagate_inbounds function Base.getindex(
        a::_PairedArray{N}, I::Vararg{Int, N}
    ) where {N}
    return _paired_join(a.lo[I...], a.hi[I...])
end
Base.@propagate_inbounds function Base.setindex!(
        a::_PairedArray{N}, v, I::Vararg{Int, N}
    ) where {N}
    x = v % Int64
    a.lo[I...] = _paired_lo(x)
    a.hi[I...] = _paired_hi(x)
    return a
end
function Base.fill!(a::_PairedArray, v)
    x = v % Int64
    fill!(a.lo, _paired_lo(x))
    fill!(a.hi, _paired_hi(x))
    return a
end
# host copies (the words are copied, then joined or split on the host)
Base.Array(a::_PairedArray) = _paired_join.(Array(a.lo), Array(a.hi))
function Base.copyto!(a::_PairedArray, src::Array)
    v = src .% Int64
    copyto!(a.lo, _paired_lo.(v))
    copyto!(a.hi, _paired_hi.(v))
    return a
end

@inline _paired_join(lo::UInt32, hi::Int32) = (Int64(hi) << 32) + Int64(lo)
@inline _paired_lo(v::Int64) = v % UInt32
@inline _paired_hi(v::Int64) = (v >> 32) % Int32

"""
    _sum_zeros(backend, T, dims...)

A zero array of number type `T` on `backend` for atomic sums: a [`_PairedArray`](@ref)
for `Int64`, else an array of `T`. The width is the array's type: a 32-bit sum keeps one
atomic per add.
"""
function _sum_zeros(b, ::Type{Int64}, dims...)
    lo = KernelAbstractions.zeros(b, UInt32, dims...)
    return _PairedArray(lo, KernelAbstractions.zeros(b, Int32, dims...))
end
_sum_zeros(b, ::Type{T}, dims...) where {T} = KernelAbstractions.zeros(b, T, dims...)

"""
    _key_fill(backend, k, dims...)

An array on `backend` with every entry the key `k`, for atomic key minima: a
[`_PairedArray`](@ref) for an `Int64` key (two passes), else an array of `k`'s type (one
atomic).
"""
function _key_fill(b, k::Int64, dims...)
    a = _PairedArray(
        KernelAbstractions.allocate(b, UInt32, dims...),
        KernelAbstractions.allocate(b, Int32, dims...)
    )
    return fill!(a, k)
end
function _key_fill(b, k, dims...)
    a = KernelAbstractions.allocate(b, typeof(k), dims...)
    return fill!(a, k)
end

"""
    _atomic_add!(a, I::Tuple, v) -> nothing

Add `v` to `a[I...]` atomically: one atomic add for an array, two 32-bit atomic adds for a
[`_PairedArray`](@ref) (the high word only when it changes). `I` must be in bounds.
"""
@inline function _atomic_add!(a::AbstractArray, I::Tuple, v)
    k = _linear(a, I)
    @inbounds Atomix.@atomic a[k] += v                   # bounds: k is a[I...], I in bounds
    return nothing
end
@inline function _atomic_add!(a::_PairedArray, I::Tuple, v)
    q = v % Int64
    q == 0 && return nothing
    lo = _paired_lo(q)
    hi = _paired_hi(q)
    k = _linear(a.lo, I)                                 # a.hi has the size of a.lo
    new = @inbounds Atomix.@atomic a.lo[k] += lo         # bounds: k is a.lo[I...]
    hi += (new < lo) % Int32                              # the low word's carry
    hi != 0 && @inbounds Atomix.@atomic a.hi[k] += hi    # bounds: as above
    return nothing
end

# The linear index of the in-bounds index `I` of `a`, unchecked. An atomic takes it, not
# `I`: Atomix checks the bounds of a multi-index `a[I...]` (`LinearIndices`) even under
# `@inbounds`, and a check is a throw in device code.
@inline _linear(a, I::Tuple) = @inbounds LinearIndices(a)[I...]

"""
    _key_min!(a, I::Tuple, k) -> nothing

`a[I...]` lowered to key `k` by one atomic minimum (a 32-bit key array).
"""
@inline function _key_min!(a::AbstractArray, I::Tuple, k)
    j = _linear(a, I)
    @inbounds Atomix.@atomic a[j] min k                  # bounds: j is a[I...], I in bounds
    return nothing
end

"""
    _key_min_high!(a::_PairedArray, I::Tuple, k) -> nothing

The first pass of a 64-bit key minimum: the high word of `a[I...]` lowered to `k`'s.
"""
@inline function _key_min_high!(a::_PairedArray, I::Tuple, k::Int64)
    j = _linear(a.hi, I)
    @inbounds Atomix.@atomic a.hi[j] min _paired_hi(k)   # bounds: j is a.hi[I...]
    return nothing
end

"""
    _key_min_low!(a::_PairedArray, I::Tuple, k) -> nothing

The second pass of a 64-bit key minimum, in a launch after the first: the low word of
`a[I...]` lowered to `k`'s when `k`'s high word is the least (`_key_admits`).
"""
@inline function _key_min_low!(a::_PairedArray, I::Tuple, k::Int64)
    # bounds: I is in bounds of both words (the caller's), so j is a.lo[I...]
    j = _linear(a.lo, I)
    _key_admits(@inbounds(a.hi[j]), k) && @inbounds Atomix.@atomic a.lo[j] min _paired_lo(k)
    return nothing
end

"""Whether key `k` takes part in the second pass of a minimum whose least high word is
`h`: its high word is `h`."""
@inline _key_admits(h::Int32, k::Int64) = _paired_hi(k) == h
