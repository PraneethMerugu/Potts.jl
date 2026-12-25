# Cell geometry: exact, periodic-safe moment trackers and CompuCell3D shape descriptors.
#
# Each cell keeps an integer anchor site and integer sums over its sites of the
# minimum-image offset δ = x − anchor (ties at half a periodic box resolve to +):
#   m1[d, c] = Σ δ_d,   m2[p, c] = Σ δ_d δ_e   (p enumerates d ≤ e)
# Integer sums never drift and stay small, so float precision is only spent on the final
# division. When a cell's mean offset leaves ±RECENTER the anchor moves to the nearest
# site of the mean and the sums are shifted exactly. The tracker is valid while every cell
# spans less than half of each periodic axis.

const RECENTER = 2

npairs(N) = N * (N + 1) ÷ 2
@inline _pair(N, d, e) = (d - 1) * N - (d - 1) * (d - 2) ÷ 2 + (e - d + 1)   # d ≤ e

"""
    min_image(lattice, x, a) -> NTuple{N, Int}

Return the minimum-image offset of site `x` from site `a`.

On a periodic axis of length `n` the offset is wrapped into `(-n/2, n/2]`, so a tie at
half the axis resolves to the positive side. On a closed axis it is `x - a`.

Pass lattice coordinates, in `1:n` on each periodic axis; a stored anchor must be one too.
The wrap is a single shift by `n`: it is exact while `|x[d] - a[d]| ≤ n`, and beyond that
the result can lie outside `(-n/2, n/2]`.

# Arguments
- `lattice::Lattice{N}`: the lattice.
- `x::NTuple{N, Int}`, `a::NTuple{N, Int}`: lattice coordinates.

# Returns
- `NTuple{N, Int}`: the offset.

# Examples
```jldoctest
julia> using CorePotts

julia> using CorePotts: min_image

julia> l = Lattice((10,));

julia> min_image(l, (9,), (1,)), min_image(l, (6,), (1,))
((-2,), (5,))
```
"""
@inline function min_image(l::Lattice{N}, x::NTuple{N, Int}, a::NTuple{N, Int}) where {N}
    return ntuple(d -> _wrap(x[d] - a[d], l.dims[d], l.periodic[d]), Val(N))
end

# The offset δ of two coordinates of an axis of length n, wrapped into (-n/2, n/2] on a
# periodic axis. For |δ| ≤ n (two sites; or a site and the anchor 0 of a padded, empty
# cell slot) h lies in [-n, 2n), so one wrap is enough and there is no division. A closed
# axis returns δ at once: computing the wrap there and selecting doubled the CPU cell-box
# walk on closed lattices (measured on that walk). The flag is the same for every work
# item, so the branch does not diverge on a device.
@inline function _wrap(δ::Int, n::Int, periodic::Bool)
    periodic || return δ
    h = δ + cld(n, 2) - 1
    return ifelse(h < 0, δ + n, ifelse(h >= n, δ - n, δ))
end

# bounds: c ≤ capacity and d ≤ N, the rows of anchor
@inline function anchor(cell, c, ::Val{N}) where {N}
    return ntuple(
        d -> Int(@inbounds cell.anchor[d, c]),
        Val(N)
    )
end

"""
    init_moments(σ, lattice, ncell) -> (; anchor, m1, m2)

Compute the moment trackers of every cell from scratch.

Each cell keeps an integer anchor site and integer sums over its sites of the
minimum-image offset `δ = x − anchor`: `m1[d, c] = Σ δ_d` and `m2[p, c] = Σ δ_d δ_e`, with
`p` running over the pairs `d ≤ e`. Integer sums do not drift. Each anchor starts at the
rounded per-axis center of the cell's sites (the circular mean on a periodic axis). The
trackers stay valid while every cell spans less than half of each periodic axis.

# Arguments
- `σ`: the `ownership` array, on the host.
- `lattice::Lattice{N}`: the lattice.
- `ncell::Integer`: the number of cell slots.

# Returns
- A `NamedTuple` `(; anchor, m1, m2)`: `anchor::Matrix{Int32}` (`N × ncell`),
  `m1::Matrix{Int64}` (`N × ncell`) and `m2::Matrix{Int64}` (`N(N+1)/2 × ncell`). Merge it
  with the volumes into `st.cell`.

# Examples
```jldoctest
julia> using CorePotts

julia> using CorePotts: init_moments

julia> l = Lattice((10, 10); boundary = Closed()); σ = zeros(Int32, 10, 10);

julia> σ[3:6, 4:5] .= 1; cell = merge((; volume = Int32[8]), init_moments(σ, l, 1));

julia> centroid(cell, l, 1)
(4.5, 4.5)
```

See also [`commit_moments!`](@ref), [`centroid`](@ref), [`covariance`](@ref).
"""
function init_moments(σ, l::Lattice{N}, ncell::Integer) where {N}
    S = zeros(N, ncell)
    C = zeros(N, ncell)
    M = zeros(N, ncell)
    V = zeros(Int, ncell)
    for i in 1:nsites(l)
        c = σ[i]
        c == 0 && continue
        x = coordinates(l, i)
        V[c] += 1
        for d in 1:N
            θ = 2π * (x[d] - 1) / l.dims[d]
            S[d, c] += sin(θ)
            C[d, c] += cos(θ)
            M[d, c] += x[d]
        end
    end
    anchor = ones(Int32, N, ncell)
    for c in 1:ncell, d in 1:N
        V[c] == 0 && continue
        n = l.dims[d]
        center = l.periodic[d] ? atan(S[d, c], C[d, c]) * n / 2π + 1 : M[d, c] / V[c]
        anchor[d, c] = l.periodic[d] ? mod1(round(Int, center), n) : round(Int, center)
    end
    m1 = zeros(Int64, N, ncell)
    m2 = zeros(Int64, npairs(N), ncell)
    for i in 1:nsites(l)
        c = σ[i]
        c == 0 && continue
        a = ntuple(d -> Int(anchor[d, c]), N)
        _accumulate!(m1, m2, c, min_image(l, coordinates(l, i), a), 1)
    end
    cell = (; anchor, m1, m2)
    for c in 1:ncell
        _recenter!(cell, l, c, V[c])
    end
    return cell
end

@inline function _accumulate!(m1, m2, c, δ::NTuple{N, Int}, s::Int) where {N}
    for d in 1:N
        # bounds: c ≤ capacity; d, e ≤ N index the N rows of m1 and npairs(N) of m2
        @inbounds m1[d, c] += s * δ[d]
        for e in d:N
            @inbounds m2[_pair(N, d, e), c] += s * δ[d] * δ[e]
        end
    end
    return nothing
end

@inline function _recenter!(cell, l::Lattice{N}, c, V) where {N}
    V > 0 || return nothing
    # bounds: c ≤ the capacity, the columns of m1, m2 and the anchors; d ≤ N and p ≤
    # npairs(N), their rows. Every tuple index below is a constant (an unrolled `ntuple`),
    # so no index is checked and no tuple goes to the stack
    m1 = ntuple(d -> @inbounds(cell.m1[d, c]), Val(N))
    # round(mean): a floor division by 2V ≥ 2 (V > 0 above), with no zero check
    shift = map(m -> Int(_fld(promote(2 * m + V, 2V)...)), m1)
    any(s -> abs(s) >= RECENTER, shift) || return nothing
    _shift_pair_sums!(cell, c, shift)      # the contact-point sums are about the anchor
    # Σ(δ−s)(δ−s)ᵀ = m2 − s m1ᵀ − m1 sᵀ + V s sᵀ, pair (d, e), d ≤ e
    @inline function moved_row(d)
        @inline function moved_pair(e)
            e >= d || return nothing
            @inbounds cell.m2[_pair(N, d, e), c] += -shift[d] * m1[e] -
                shift[e] * m1[d] + V * shift[d] * shift[e]
            return nothing
        end
        ntuple(moved_pair, Val(N))
        return nothing
    end
    ntuple(moved_row, Val(N))
    @inline function moved_axis(d)
        @inbounds cell.m1[d, c] = m1[d] - V * shift[d]
        a = @inbounds(cell.anchor[d, c]) + shift[d]
        # unchecked: the axis has n ≥ 1 sites (`Lattice`), and the anchor stays a
        # coordinate in 1:n (wrapped on a periodic axis; on a closed one it is the rounded
        # mean of coordinates in 1:n), so it fits its type
        n = l.dims[d]
        @inbounds cell.anchor[d, c] = (l.periodic[d] ? _mod1(a, n) : a) %
            eltype(cell.anchor)
        return nothing
    end
    ntuple(moved_axis, Val(N))
    return nothing
end

"""
    commit_moments!(cell, ctx, prop) -> nothing
    commit_moments!(cell, lattice, prop) -> nothing

Move the target site of an accepted copy from the losing to the gaining cell in the moment
trackers.

Call it after [`commit_volume!`](@ref), because re-centering reads the updated volumes. A
cell's anchor moves to the nearest site of its mean when the mean offset reaches 2 sites,
and the sums shift exactly. A cell that gains its first site is anchored there.

In a `commit!`, pass the context `ctx`. On the lockless checkerboard the sums then move by
atomic adds and the anchors re-center once per MCS, since another copy of the cell may be
in flight. The `lattice` form re-centers at every copy.

# Arguments
- `cell`: the cell columns, with `volume`, `anchor`, `m1` and `m2` (`st.cell`).
- `ctx::NamedTuple`: the copy-step context.
- `lattice::Lattice{N}`: the lattice.
- `prop::Proposal{N}`: the accepted copy.

# Returns
- `nothing`.

See also [`init_moments`](@ref).
"""
@inline function commit_moments!(cell, l::Lattice{N}, prop::Proposal{N}) where {N}
    if prop.old != 0
        _accumulate!(
            cell.m1, cell.m2, prop.old,
            min_image(l, prop.x, anchor(cell, prop.old, Val(N))), -1
        )
        _recenter!(cell, l, prop.old, @inbounds cell.volume[prop.old])
    end
    if prop.new != 0
        if @inbounds(cell.volume[prop.new]) == 1   # first site: anchor there
            for d in 1:N
                @inbounds cell.anchor[d, prop.new] = prop.x[d]
            end
        end
        _accumulate!(
            cell.m1, cell.m2, prop.new,
            min_image(l, prop.x, anchor(cell, prop.new, Val(N))), 1
        )
        _recenter!(cell, l, prop.new, @inbounds cell.volume[prop.new])
    end
    return nothing
end

# `commit_moments!` from a copy function: on the lockless checkerboard (`ctx.lockless`) the
# sums move by atomic adds and the anchors re-center once per MCS (`recenter_kernel!`),
# since a re-centering rewrites a cell's sums and another copy of the cell may be in flight
@inline function commit_moments!(cell, ctx::NamedTuple, prop::Proposal)
    if _lockless(ctx)
        return _commit_moments_atomic!(cell, ctx.lattice, prop)
    else
        return commit_moments!(cell, ctx.lattice, prop)
    end
end

@inline function _commit_moments_atomic!(cell, l::Lattice{N}, prop::Proposal{N}) where {N}
    if prop.old != 0
        _accumulate_atomic!(
            cell.m1, cell.m2, prop.old,
            min_image(l, prop.x, anchor(cell, prop.old, Val(N))), -1
        )
    end
    if prop.new != 0
        if @inbounds(cell.volume[prop.new]) == 1   # first site: anchor there
            for d in 1:N
                # bounds: d ≤ N, the rows of anchor; prop.new ≤ capacity, its columns.
                # unchecked: x[d] is a coordinate in 1:dims[d] ≤ typemax(Int32)
                # (`BlockLayout`), so it fits the anchor's type (as in `_recenter!`)
                @inbounds cell.anchor[d, prop.new] = prop.x[d] % eltype(cell.anchor)
            end
        end
        _accumulate_atomic!(
            cell.m1, cell.m2, prop.new,
            min_image(l, prop.x, anchor(cell, prop.new, Val(N))), 1
        )
    end
    return nothing
end

@inline function _accumulate_atomic!(m1, m2, c, δ::NTuple{N, Int}, s::Int) where {N}
    for d in 1:N
        # bounds: c ≤ capacity; d, e ≤ N index the N rows of m1 and npairs(N) of m2
        @inbounds Atomix.@atomic m1[d, c] += convert(eltype(m1), s * δ[d])
        for e in d:N
            @inbounds Atomix.@atomic m2[_pair(N, d, e), c] +=
                convert(eltype(m2), s * δ[d] * δ[e])
        end
    end
    return nothing
end

# ---------------------------------------------------------------------------------------
# Queries (host or device). `T` is the float type of the result.

# bounds: c is a cell id ≤ capacity (callers pass ids from σ or a proposal)
"""
    centroid(T, cell, lattice, c) -> NTuple{N, T}
    centroid(cell, lattice, c) -> NTuple{N, Float64}

Return the centroid of cell `c` in lattice coordinates.

On a periodic axis of length `n` the centroid is wrapped into `[1, n + 1)`. The cell must
not be empty.

# Arguments
- `T`: the float type of the result (`Float64` when left out).
- `cell`: the cell columns, with `volume`, `anchor` and `m1`.
- `lattice::Lattice`: the lattice.
- `c`: the cell number, in `1:capacity`.

# Returns
- `NTuple{N, T}`: the centroid.

# Examples
```jldoctest
julia> using CorePotts

julia> using CorePotts: init_moments

julia> l = Lattice((10, 10)); σ = zeros(Int32, 10, 10); σ[[1, 10], 1] .= 1;

julia> cell = merge((; volume = Int32[2]), init_moments(σ, l, 1));

julia> centroid(Float32, cell, l, 1)
(10.5f0, 1.0f0)
```

See also [`centroid_position`](@ref), [`init_moments`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
@inline function centroid(::Type{T}, cell, l::Lattice, c) where {T}
    return _centroid(
        T, cell, l, c, @inbounds cell.volume[c]
    )
end
# … from an already-loaded volume `V` (one load for a caller that also tests `V`, e.g.
# `link_delta`'s dead-partner skip: no second, possibly racing, read of the volume)
@inline function _centroid(::Type{T}, cell, l::Lattice{N}, c, V) where {T, N}
    return ntuple(Val(N)) do d
        # bounds: c ≤ capacity; d ≤ N, the rows of anchor and m1
        x = T(@inbounds cell.anchor[d, c]) + T(@inbounds cell.m1[d, c]) / T(V)
        l.periodic[d] ? mod(x - one(T), T(l.dims[d])) + one(T) : x
    end
end
centroid(cell, l::Lattice, c) = centroid(Float64, cell, l, c)

"""
    centroid_position(T, cell, lattice, c) -> NTuple{N, T}

Return the centroid of cell `c` as a Cartesian position: [`embed`](@ref) of
[`centroid`](@ref).

On a square lattice it equals the centroid.

# Arguments
- `T`: the float type of the result.
- `cell`: the cell columns, with `volume`, `anchor` and `m1`.
- `lattice::Lattice`: the lattice.
- `c`: the cell number.

# Returns
- `NTuple{N, T}`: the position.

See also [`centroid`](@ref), [`embed`](@ref).
"""
@inline function centroid_position(::Type{T}, cell, l::Lattice, c) where {T}
    return embed(
        l,
        centroid(T, cell, l, c)
    )
end

"""
    centroid_shift(T, cell, lattice, c, x, s) -> NTuple{N, T}

Return the displacement of the centroid of cell `c` if site `x` is added (`s = +1`) or
removed (`s = -1`), without changing the trackers.

Drives use it as the centroid change of a copy. A copy that would leave the cell empty
returns zeros. For a cell with no sites that gains `x`, it returns the minimum-image offset
of `x` from the cell's stored anchor.

# Arguments
- `T`: the float type of the result.
- `cell`: the cell columns, with `volume`, `anchor` and `m1`.
- `lattice::Lattice{N}`: the lattice.
- `c`: the cell number.
- `x::NTuple{N, Int}`: the site's coordinates.
- `s::Int`: `+1` to add the site, `-1` to remove it.

# Returns
- `NTuple{N, T}`: the displacement, in lattice coordinates.

See also [`centroid`](@ref), [`chemotaxis_delta`](@ref).
"""
@inline function centroid_shift(
        ::Type{T}, cell, l::Lattice{N}, c, x::NTuple{N, Int},
        s::Int
    ) where {T, N}
    # bounds: c is a cell id ≤ capacity; k ≤ N rows (and pairs) of the moments
    V = Int(@inbounds cell.volume[c])
    V + s <= 0 && return ntuple(_ -> zero(T), Val(N))
    δ = min_image(l, x, anchor(cell, c, Val(N)))
    return ntuple(Val(N)) do d
        m = @inbounds cell.m1[d, c]
        V == 0 ? T(δ[d]) : T(m + s * δ[d]) / T(V + s) - T(m) / T(V)
    end
end

"""
    covariance(T, cell, c, Val(N)) -> NTuple{N(N+1)/2, T}

Return the covariance of the site coordinates of cell `c`, as its upper triangle.

The entries are in row order over the pairs `d ≤ e`: `(xx, xy, yy)` in 2D, and
`(xx, xy, xz, yy, yz, zz)` in 3D. The coordinates are lattice coordinates; use
[`embed_covariance`](@ref) for Cartesian ones on a hexagonal lattice.

# Arguments
- `T`: the float type of the result.
- `cell`: the cell columns, with `volume`, `m1` and `m2`.
- `c`: the cell number; the cell must not be empty.
- `Val(N)`: the lattice dimension.

# Returns
- The upper triangle, a tuple of `T`.

# Examples
```jldoctest
julia> using CorePotts

julia> using CorePotts: init_moments

julia> l = Lattice((10, 10); boundary = Closed()); σ = zeros(Int32, 10, 10);

julia> σ[3:6, 4:5] .= 1; cell = merge((; volume = Int32[8]), init_moments(σ, l, 1));

julia> covariance(Float64, cell, 1, Val(2))
(1.25, 0.0, 0.25)
```

See also [`principal_moments`](@ref), [`cell_shape`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
@inline function covariance(::Type{T}, cell, c, ::Val{N}) where {T, N}
    # bounds: c is a cell id ≤ capacity; p ≤ npairs(N) rows of m2
    V = T(@inbounds cell.volume[c])
    # an inlined closure: its environment holds `cell`, which then stays off the stack of
    # the checkerboard's block kernel (D-403)
    @inline function entry(p)
        d, e = _unpair(N, p)
        return T(@inbounds cell.m2[p, c]) / V -
            T(@inbounds cell.m1[d, c]) * T(@inbounds cell.m1[e, c]) / V^2
    end
    return ntuple(entry, Val(npairs(N)))
end
@inline function _unpair(N, p)
    d = 1
    while p > N - d + 1
        p -= N - d + 1
        d += 1
    end
    return d, d + p - 1
end

"""
    principal_moments(C) -> NTuple

Return the eigenvalues of a symmetric 2 × 2 or 3 × 3 matrix, in descending order.

# Arguments
- `C`: the upper triangle, `(a, b, d)` for `[a b; b d]` or `(a, b, c, d, e, f)` for
  `[a b c; b d e; c e f]`, as [`covariance`](@ref) returns it.

# Returns
- The eigenvalues, a 2-tuple or a 3-tuple.

# Examples
```jldoctest
julia> using CorePotts

julia> principal_moments((2.0, 0.0, 1.0))
(2.0, 1.0)
```

See also [`covariance`](@ref), [`cell_shape`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
@inline function principal_moments(C::NTuple{3, T}) where {T}
    a, b, d = C                                   # [a b; b d]
    m = (a + d) / 2
    r = sqrt(((a - d) / 2)^2 + b^2)
    return (m + r, m - r)
end
@inline function principal_moments(C::NTuple{6, T}) where {T}
    a, b, c, d, e, f = C                          # [a b c; b d e; c e f]
    p1 = b^2 + c^2 + e^2
    q = (a + d + f) / 3
    p1 <= eps(T) * max(abs(a), abs(d), abs(f), one(T))^2 &&
        return _sort3(a, d, f)
    p2 = (a - q)^2 + (d - q)^2 + (f - q)^2 + 2p1
    p = sqrt(p2 / 6)
    B = ((a - q) / p, b / p, c / p, (d - q) / p, e / p, (f - q) / p)
    detB = B[1] * (B[4] * B[6] - B[5]^2) - B[2] * (B[2] * B[6] - B[5] * B[3]) +
        B[3] * (B[2] * B[5] - B[4] * B[3])
    φ = acos(clamp(detB / 2, -one(T), one(T))) / 3
    λ1 = q + 2p * cos(φ)
    λ3 = q + 2p * cos(φ + 2T(π) / 3)
    return (λ1, 3q - λ1 - λ3, λ3)
end
@inline function _sort3(a, b, c)
    a < b && ((a, b) = (b, a))
    b < c && ((b, c) = (c, b))
    a < b && ((a, b) = (b, a))
    return (a, b, c)
end

"""
    cell_shape(T, cell, lattice, c) -> NamedTuple
    cell_shape(cell, lattice, c) -> NamedTuple

Return CompuCell3D's shape descriptors of cell `c`, from the eigenvalues `λ₁ ≥ λ₂ (≥ λ₃)`
of its covariance.

- 2D: `major_length = 4√λ₁` and `minor_length = 4√λ₂`, the full axes of the uniform
  ellipse with that covariance. `eccentricity = √(1 − λ₂/λ₁)`, computed as
  `CorePotts.eccentricity` does, and `orientation` is the angle of the major axis to the
  x axis, in radians. The covariance is in Cartesian coordinates
  ([`embed_covariance`](@ref)).
- 3D: `semiaxes = √(5λᵢ)` (the uniform ellipsoid), `major_length = 2√(5λ₁)`,
  `minor_length = 2√(5λ₃)` and `eccentricity = √(1 − λ₃/λ₁)`.
- Both: `elongation = major_length / minor_length`.

Negative eigenvalues from rounding are clamped to 0. `eccentricity` is 0 when `λ₁ = 0`.

# Arguments
- `T`: the float type of the result (`Float64` when left out).
- `cell`: the cell columns, with `volume`, `m1` and `m2`.
- `lattice::Lattice`: a 2D or 3D lattice.
- `c`: the cell number; the cell must not be empty.

# Returns
- 2D: `(; major_length, minor_length, elongation, eccentricity, orientation)`.
- 3D: `(; major_length, minor_length, semiaxes, elongation, eccentricity)`.

# Examples
```jldoctest
julia> using CorePotts

julia> using CorePotts: init_moments

julia> l = Lattice((10, 10); boundary = Closed()); σ = zeros(Int32, 10, 10);

julia> σ[3:6, 4:5] .= 1; cell = merge((; volume = Int32[8]), init_moments(σ, l, 1));

julia> s = cell_shape(cell, l, 1); s.minor_length, s.orientation
(2.0, 0.0)
```

See also [`major_length`](@ref), [`covariance`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
@inline function cell_shape(::Type{T}, cell, l::Lattice{2}, c) where {T}
    C = embed_covariance(l, covariance(T, cell, c, Val(2)))
    λ1, λ2 = principal_moments(C)
    λ2 = max(λ2, zero(T))
    major, minor = 4sqrt(λ1), 4sqrt(λ2)
    ε, θ = eccentricity(T, cell, l, c), orientation(T, cell, l, c)
    return (;
        major_length = major, minor_length = minor, elongation = major / minor,
        eccentricity = ε, orientation = θ,
    )
end
@inline function cell_shape(::Type{T}, cell, l::Lattice{3}, c) where {T}
    λ = map(v -> max(v, zero(T)), principal_moments(covariance(T, cell, c, Val(3))))
    semiaxes = map(v -> sqrt(5v), λ)
    major, minor = 2semiaxes[1], 2semiaxes[3]
    return (;
        major_length = major, minor_length = minor, semiaxes,
        elongation = major / minor, eccentricity = if λ[1] > 0
            sqrt(1 - λ[3] / λ[1])
        else
            zero(T)
        end,
    )
end
cell_shape(cell, l::Lattice, c) = cell_shape(Float64, cell, l, c)

# Major length from the covariance upper triangle (square-lattice axes), as in `shape`
@inline function _major_length(l::Lattice{2}, C::NTuple{3, T}) where {T}
    return 4sqrt(max(first(principal_moments(embed_covariance(l, C))), zero(T)))
end
@inline function _major_length(::Lattice{3}, C::NTuple{6, T}) where {T}
    return 2sqrt(5max(first(principal_moments(C)), zero(T)))
end

"""
    major_length(T, cell, lattice, c) -> T

Return the major length of cell `c`: `cell_shape(T, cell, lattice, c).major_length`
alone.

It is `4√λ₁` of the covariance in 2D and `2√(5λ₁)` in 3D, with `λ₁` its largest
eigenvalue. An empty cell returns zero.

# Arguments
- `T`: the float type of the result.
- `cell`: the cell columns, with `volume`, `m1` and `m2`.
- `lattice::Lattice`: a 2D or 3D lattice.
- `c`: the cell number.

# Returns
- `T`: the major length, in lattice units.

See also [`major_length_after`](@ref), [`cell_shape`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
@inline function major_length(::Type{T}, cell, l::Lattice{N}, c) where {T, N}
    # bounds: c is a cell id ≤ capacity
    @inbounds(cell.volume[c]) > 0 || return zero(T)
    return _major_length(l, covariance(T, cell, c, Val(N)))
end

"""
    major_length_after(T, cell, lattice, c, x, s) -> T

Return the [`major_length`](@ref) of cell `c` if site `x` is added (`s = +1`) or removed
(`s = -1`), without changing the trackers.

A length constraint computes its energy change from it. A copy that would leave the cell
empty returns zero.

# Arguments
- `T`: the float type of the result.
- `cell`: the cell columns, with `volume`, `anchor`, `m1` and `m2`.
- `lattice::Lattice{N}`: a 2D or 3D lattice.
- `c`: the cell number.
- `x::NTuple{N, Int}`: the site's coordinates.
- `s::Int`: `+1` to add the site, `-1` to remove it.

# Returns
- `T`: the major length after the change.

See also [`major_length`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
@inline function major_length_after(
        ::Type{T}, cell, l::Lattice{N}, c, x::NTuple{N, Int},
        s::Int
    ) where {T, N}
    # bounds: c is a cell id ≤ capacity; the moment rows as in centroid_shift
    V = Int(@inbounds cell.volume[c]) + s
    V > 0 || return zero(T)
    δ = V == 1 && s > 0 ? ntuple(_ -> 0, Val(N)) : min_image(l, x, anchor(cell, c, Val(N)))
    m1 = ntuple(d -> T(@inbounds(cell.m1[d, c]) + s * δ[d]), Val(N))
    # an inlined closure: its environment holds `cell` (D-403, as in `covariance`)
    @inline function entry(p)
        d, e = _unpair(N, p)
        return (T(@inbounds(cell.m2[p, c]) + s * δ[d] * δ[e])) / T(V) -
            m1[d] * m1[e] / T(V)^2
    end
    C = ntuple(entry, Val(npairs(N)))
    return _major_length(l, C)
end

# ---------------------------------------------------------------------------------------
# Moment-tensor descriptors: exact before and after a copy, from the integer sums

# The volume and moment sums of cell `c`, as `Int`s
@inline function _moments(cell, c, ::Val{N}) where {N}
    # bounds: c is a cell id ≤ capacity; d ≤ N and p ≤ npairs(N), the rows of m1 and m2
    V = Int(@inbounds cell.volume[c])
    m1 = ntuple(d -> Int(@inbounds cell.m1[d, c]), Val(N))
    m2 = ntuple(p -> Int(@inbounds cell.m2[p, c]), Val(npairs(N)))
    return V, m1, m2
end

# The volume and moment sums of cell `c` if site `x` is added (`s = +1`) or removed
# (`s = -1`), as in `major_length_after`: a cell that gains its first site takes it as
# anchor
@inline function _moments_after(
        cell, l::Lattice{N}, c, x::NTuple{N, Int}, s::Int
    ) where {N}
    V0, a1, a2 = _moments(cell, c, Val(N))
    V = V0 + s
    δ = V == 1 && s > 0 ? ntuple(_ -> 0, Val(N)) : min_image(l, x, anchor(cell, c, Val(N)))
    m1 = ntuple(d -> a1[d] + s * δ[d], Val(N))
    m2 = ntuple(Val(npairs(N))) do p
        d, e = _unpair(N, p)
        a2[p] + s * δ[d] * δ[e]
    end
    return V, m1, m2
end

# V² times the covariance upper triangle, exactly: V m2 − m1 m1ᵀ, in integers.
# Overflow bound: each product must stay below 2^63 ≈ 9.2·10¹⁸. The anchor follows the
# centroid (the mean offset m1 / V stays within about RECENTER per axis), so m1_d m1_e is
# small and V m2 ≈ V² ⟨δ_d δ_e⟩ dominates: a compact 2D cell (a disk, ⟨δ_x²⟩ = V / 4π)
# reaches 2^63 at about 4·10⁶ sites and a 3D ball at about 2·10⁷. An elongated cell
# reaches it sooner (a rod of length L, one site wide: V m2 ≈ L⁴ / 12, at L ≈ 10⁵). No
# check runs here, because a kernel leaf cannot throw; the limits are far above the cell
# sizes of CPM models (10² to 10⁴ sites). The docstrings of the descriptors state them.
@inline function _scaled_covariance(V::Int, m1::NTuple{N, Int}, m2) where {N}
    return ntuple(Val(npairs(N))) do p
        d, e = _unpair(N, p)
        V * m2[p] - m1[d] * m1[e]
    end
end

# The covariance in Cartesian coordinates (`embed_covariance`), in `T`, of a non-empty cell
@inline function _cartesian_covariance(::Type{T}, l::Lattice, V::Int, m1, m2) where {T}
    W = T(V * V)
    return embed_covariance(l, map(v -> T(v) / W, _scaled_covariance(V, m1, m2)))
end

# The trace of the Cartesian embedding of an integer upper triangle `S`: integer on every
# lattice (hexagonal: |(q + r/2, r√3/2)|² = q² + qr + r²)
@inline _embedded_trace(::Lattice{2, M, Square}, S) where {M} = S[1] + S[3]
@inline _embedded_trace(::Lattice{2, M, Hexagonal}, S) where {M} = S[1] + S[2] + S[3]
@inline _embedded_trace(::Lattice{3, M, Square}, S) where {M} = S[1] + S[4] + S[6]

# The smallest and the largest eigenvalue of the Cartesian covariance, clamped to ≥ 0
@inline function _extreme_moments(::Type{T}, l::Lattice{2}, V, m1, m2) where {T}
    λ = principal_moments(_cartesian_covariance(T, l, V, m1, m2))
    return max(λ[1], zero(T)), max(λ[2], zero(T))
end
@inline function _extreme_moments(::Type{T}, l::Lattice{3}, V, m1, m2) where {T}
    λ = principal_moments(_cartesian_covariance(T, l, V, m1, m2))
    return max(λ[1], zero(T)), max(λ[3], zero(T))
end

@inline function _minor_length(::Type{T}, l::Lattice{N}, V, m1, m2) where {T, N}
    V > 0 || return zero(T)
    λmin = last(_extreme_moments(T, l, V, m1, m2))
    return N == 2 ? 4sqrt(λmin) : 2sqrt(5λmin)
end
# 2D: the eccentricity from the exact integer sums, in the stable form (D-381, amended
# for #173). The naive `√(1 − λ_min/λ_max)` cancels near a round cell: its error is a few
# units of `eps(T)` in ε², so about `√eps(T)` in ε (up to about 4·10⁻⁴ in Float32).
# With the terms `(P, Q, τ)` of `_axis_terms` and `R = √(P² + Q²)`, the eigenvalues are
# proportional to `τ ± R`, and `ε² = 1 − (τ − R)/(τ + R) = 2R/(τ + R)` has no cancellation:
# P, Q and τ come from exact integers, each rounded once. A round cell (P = Q = 0) gives 0
# exactly. Rounding can put 2R/(τ + R) just above 1 for a one-site-wide rod, so it is
# clamped to 1.
@inline function _eccentricity(::Type{T}, l::Lattice{2}, V, m1, m2) where {T}
    V > 0 || return zero(T)
    P, Q, τ = _axis_terms(T, l, _scaled_covariance(V, m1, m2))
    return _stable_eccentricity(τ, _axis_radius(P, Q))
end
@inline function _eccentricity(::Type{T}, l::Lattice{3}, V, m1, m2) where {T}
    V > 0 || return zero(T)
    λmax, λmin = _extreme_moments(T, l, V, m1, m2)
    return λmax > 0 ? sqrt(max(1 - λmin / λmax, zero(T))) : zero(T)
end

# The terms of the 2D Cartesian covariance `C`, from the exact integer upper triangle
# `S = V²C_lattice` (`_scaled_covariance`):
# `(P, Q, τ) = s·(C_xx − C_yy, 2C_xy, C_xx + C_yy)` for one scale `s > 0`. The eigenvalues
# of `C` are then `s⁻¹(τ ± R)/2`, with `R = √(P² + Q²)`. P and τ are integers converted
# once; on a hexagonal lattice Q is an integer times √3. The hexagonal terms and their
# intermediates reach about twice the embedded trace, which lowers that lattice's bound of
# `_scaled_covariance` for a compact cell from about 4·10⁶ to about 3·10⁶ sites.
@inline function _axis_terms(::Type{T}, ::Lattice{2, M, Square}, S) where {T, M}
    return T(S[1] - S[3]), T(2 * S[2]), T(S[1] + S[3])
end
@inline function _axis_terms(::Type{T}, ::Lattice{2, M, Hexagonal}, S) where {T, M}
    # 4·(the embedded S) = (4a + 4b + d, √3(2b + d), 3d) (`embed_covariance`), halved
    a, b, d = S
    return T(2 * (a + b) - d), sqrt(T(3)) * T(2 * b + d), 2 * T(a + b + d)
end
# R = √(P² + Q²) without `hypot`, which widens Float32 to Float64 (no doubles on a device).
# Within the cell-size bounds the terms stay below 2^63, so P² + Q² < 2^127 and cannot
# overflow Float32 (floatmax ≈ 2^128).
@inline _axis_radius(P, Q) = sqrt(P * P + Q * Q)
# The sums of a cell give τ ≥ R, so 2R/(τ + R) lies in [0, 1]. A live read on the lockless
# checkerboard (D-370) can mix a partner's sums from before and after a copy that another
# block commits; such sums can give τ < R and even τ + R < 0 (the eigenvalues
# (τ ± R)/2 are then negative). The eigenvalues are clamped to 0 as in
# `_extreme_moments`: λ_min < 0 gives 1 (the `min`), and λ_max = (τ + R)/2 ≤ 0 gives 0, as
# a cell with λ_max = 0 does. The value is then wrong but finite, never a throw or a NaN.
# Sums of a cell never reach the second branch, so it changes no consistent value.
@inline function _stable_eccentricity(τ::T, R::T) where {T}
    R > 0 || return zero(T)
    s = τ + R
    s > 0 || return zero(T)
    return sqrt(min(2R / s, one(T)))
end

# The unit major axis (Cartesian) of the terms `(P, Q)` and `R = √(P² + Q²)`: the
# eigenvector of the larger eigenvalue, `(P + R, Q)` for P ≥ 0 and `(Q, R − P)` for P < 0,
# so that no branch cancels. Both are divided by R first: P + R reaches 2R, whose square
# would overflow Float32 for R near 2^63, while the scaled components stay within [-2, 2].
# It is the axis `orientation` reports, up to its sign. A round cell (R = 0) gives
# `(1, 0)`, which matches `orientation = 0`.
@inline function _major_axis(P::T, Q::T, R::T) where {T}
    R > 0 || return (one(T), zero(T))
    p, q = P / R, Q / R
    v1, v2 = p >= 0 ? (p + one(T), q) : (q, one(T) - p)
    n = sqrt(v1 * v1 + v2 * v2)
    return (v1 / n, v2 / n)
end

# The long axis and the eccentricity of a 2D cell from its sums: `(axis, ε)`, with `axis`
# the unit major axis of `_major_axis` and `ε` equal to `_eccentricity`, bit for bit. An
# empty cell gives `((1, 0), 0)`.
@inline function _cell_axis(::Type{T}, l::Lattice{2}, V, m1, m2) where {T}
    V > 0 || return ((one(T), zero(T)), zero(T))
    P, Q, τ = _axis_terms(T, l, _scaled_covariance(V, m1, m2))
    R = _axis_radius(P, Q)
    return _major_axis(P, Q, R), _stable_eccentricity(τ, R)
end

# The unsigned distance of a point from a cell's long axis, measured from the cell's
# centroid: `|r × axis|`, with `r` the offset of the point from the centroid in lattice
# coordinates (embedded first, so Cartesian on a hexagonal lattice) and `axis` a unit
# Cartesian vector (`_cell_axis`). It is Zajac's `r sin θ` (D-386) and the DSL's
# `axis_distance` (#173).
@inline function _axis_distance(
        l::Lattice{2}, r::NTuple{2, T}, axis::NTuple{2, T}
    ) where {T}
    p = embed(l, r)
    return abs(p[1] * axis[2] - p[2] * axis[1])
end
# The angle of the long axis from the exact terms of `_axis_terms` (D-381, amended for
# #225): `atan(Q, P)/2 = atan(2C_xy, C_xx − C_yy)/2`, without the cancellation of
# `C_xx − C_yy` in the float covariance near a round cell. It is the angle of
# `_major_axis`. A round cell (P = Q = 0) gives `atan(0, 0)/2 = 0`. Q is never `-0.0` (an
# integer converted, or one times √3), so the angle lies in `(−π/2, π/2]`.
@inline function _orientation(::Type{T}, l::Lattice{2}, V, m1, m2) where {T}
    V > 0 || return zero(T)
    P, Q, _ = _axis_terms(T, l, _scaled_covariance(V, m1, m2))
    return atan(Q, P) / 2
end
@inline function _polar_moment(::Type{T}, l::Lattice, V, m1, m2) where {T}
    V > 0 || return zero(T)
    return T(_embedded_trace(l, _scaled_covariance(V, m1, m2))) / T(V)
end

"""
    minor_length(T, cell, lattice, c) -> T

Return the minor length of cell `c`: `cell_shape(T, cell, lattice, c).minor_length`
alone.

It is `4√λ_min` of the covariance of the cell's sites in 2D and `2√(5λ_min)` in 3D, with
`λ_min` its smallest eigenvalue (clamped to 0), in Cartesian coordinates on a hexagonal
lattice. The covariance comes from the exact integer moment sums. An empty cell returns
zero.

The descriptors form `V m2 − m1 m1ᵀ` in `Int64`, which holds a compact cell of up to
about 4·10⁶ sites in 2D and 2·10⁷ in 3D, and a one-site-wide rod up to about 10⁵ sites
long. A larger cell overflows without a warning.

# Arguments
- `T`: the float type of the result.
- `cell`: the cell columns, with `volume`, `m1` and `m2`.
- `lattice::Lattice`: a 2D or 3D lattice.
- `c`: the cell number.

# Returns
- `T`: the minor length, in lattice units.

See also `CorePotts.minor_length_after`, [`major_length`](@ref), [`cell_shape`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
@inline function minor_length(::Type{T}, cell, l::Lattice{N}, c) where {T, N}
    return _minor_length(T, l, _moments(cell, c, Val(N))...)
end

"""
    minor_length_after(T, cell, lattice, c, x, s) -> T

Return `CorePotts.minor_length` of cell `c` if site `x` is added (`s = +1`) or removed
(`s = -1`), without changing the trackers. A copy that would leave the cell empty returns
zero.

# Arguments
- `T`: the float type of the result.
- `cell`: the cell columns, with `volume`, `anchor`, `m1` and `m2`.
- `lattice::Lattice{N}`: a 2D or 3D lattice.
- `c`: the cell number.
- `x::NTuple{N, Int}`: the site's coordinates.
- `s::Int`: `+1` to add the site, `-1` to remove it.

# Returns
- `T`: the minor length after the change.

See also [`major_length_after`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
@inline function minor_length_after(
        ::Type{T}, cell, l::Lattice{N}, c, x::NTuple{N, Int}, s::Int
    ) where {T, N}
    return _minor_length(T, l, _moments_after(cell, l, c, x, s)...)
end

"""
    eccentricity(T, cell, lattice, c) -> T

Return the eccentricity of cell `c`: `cell_shape(T, cell, lattice, c).eccentricity`
alone.

It is `√(1 − λ_min/λ_max)` of the eigenvalues of the covariance of the cell's sites (in
Cartesian coordinates on a hexagonal lattice): 0 for a round cell, towards 1 for a long
one. It is 0 when `λ_max = 0` (a single site) and for an empty cell. The cell size is
limited as for `CorePotts.minor_length`, and in 2D somewhat more: the stable form below
adds the integer moment terms (up to about twice their trace), so it holds a compact cell
of up to about 3·10⁶ sites on a hexagonal lattice and a one-site-wide rod up to about
8·10⁴ sites long.

In 2D the value is computed in a stable form, `ε² = 2R/(τ + R)`, with `τ` the sum and
`R` the difference of the eigenvalues, both from the exact integer moment sums. The
direct form cancels near a round cell, where its error in `Float32` reaches about
`√eps(Float32)` (D-381, amended for #173). A cell with equal eigenvalues gives exactly 0.

# Arguments
- `T`: the float type of the result.
- `cell`: the cell columns, with `volume`, `m1` and `m2`.
- `lattice::Lattice`: a 2D or 3D lattice.
- `c`: the cell number.

# Returns
- `T`: the eccentricity, in `[0, 1)`.

See also `CorePotts.eccentricity_after`, [`cell_shape`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
@inline function eccentricity(::Type{T}, cell, l::Lattice{N}, c) where {T, N}
    return _eccentricity(T, l, _moments(cell, c, Val(N))...)
end

"""
    eccentricity_after(T, cell, lattice, c, x, s) -> T

Return `CorePotts.eccentricity` of cell `c` if site `x` is added (`s = +1`) or removed
(`s = -1`), without changing the trackers. A copy that would leave the cell empty returns
zero.

The arguments are those of `CorePotts.minor_length_after`.

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
@inline function eccentricity_after(
        ::Type{T}, cell, l::Lattice{N}, c, x::NTuple{N, Int}, s::Int
    ) where {T, N}
    return _eccentricity(T, l, _moments_after(cell, l, c, x, s)...)
end

"""
    orientation(T, cell, lattice, c) -> T

Return the angle of the major axis of cell `c` to the x axis, in radians:
`cell_shape(T, cell, lattice, c).orientation` alone. 2D lattices only.

The angle is `atan(2C_xy, C_xx − C_yy) / 2` of the covariance `C` of the cell's sites, in
Cartesian coordinates on a hexagonal lattice, and lies in `(−π/2, π/2]`. Both arguments are
formed from the exact integer moment sums and rounded once, so the angle keeps its
precision near a round cell, also in `Float32`; it is the long axis that `axis_distance`
measures from. An axis has no
sign, so `θ` and `θ ± π` are the same axis: the angle jumps from `π/2` to near `−π/2` as the
axis turns through the y axis. Functions of `2θ` (`cos(2θ)`, `sin(2θ)`) are continuous.
The angle is 0 when the axis is undefined (a round cell, a single site) and for an empty
cell. The cell size is limited as for `CorePotts.minor_length`.

# Arguments
- `T`: the float type of the result.
- `cell`: the cell columns, with `volume`, `m1` and `m2`.
- `lattice::Lattice{2}`: a 2D lattice.
- `c`: the cell number.

# Returns
- `T`: the angle, in `(−π/2, π/2]`.

See also `CorePotts.orientation_after`, [`cell_shape`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
@inline function orientation(::Type{T}, cell, l::Lattice{2}, c) where {T}
    return _orientation(T, l, _moments(cell, c, Val(2))...)
end

"""
    orientation_after(T, cell, lattice, c, x, s) -> T

Return `CorePotts.orientation` of cell `c` if site `x` is added (`s = +1`) or removed
(`s = -1`), without changing the trackers. A copy that would leave the cell empty returns
zero. 2D lattices only.

The arguments are those of `CorePotts.minor_length_after`, on a `Lattice{2}`.

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
@inline function orientation_after(
        ::Type{T}, cell, l::Lattice{2}, c, x::NTuple{2, Int}, s::Int
    ) where {T}
    return _orientation(T, l, _moments_after(cell, l, c, x, s)...)
end

"""
    polar_moment(T, cell, lattice, c) -> T

Return the polar moment of cell `c`: `Σ |x − x̄|²` over its sites, with `x̄` its centroid.

It is the trace of the second central moment sums, `V · tr(C)` of the covariance `C`, in
Cartesian coordinates on a hexagonal lattice, so each site counts once whatever its area.
In 2D it is the moment of inertia about the axis through the centroid normal to the plane.
The numerator is an exact integer, `tr(V m2 − m1 m1ᵀ)`; one division by `V` rounds it. An
empty cell returns zero. The cell size is limited as for `CorePotts.minor_length`.

# Arguments
- `T`: the float type of the result.
- `cell`: the cell columns, with `volume`, `m1` and `m2`.
- `lattice::Lattice`: a 2D or 3D lattice.
- `c`: the cell number.

# Returns
- `T`: the polar moment, in squared lattice units.

See also `CorePotts.polar_moment_after`, [`covariance`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
@inline function polar_moment(::Type{T}, cell, l::Lattice{N}, c) where {T, N}
    return _polar_moment(T, l, _moments(cell, c, Val(N))...)
end

"""
    polar_moment_after(T, cell, lattice, c, x, s) -> T

Return `CorePotts.polar_moment` of cell `c` if site `x` is added (`s = +1`) or removed
(`s = -1`), without changing the trackers. A copy that would leave the cell empty returns
zero.

The arguments are those of `CorePotts.minor_length_after`.

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
@inline function polar_moment_after(
        ::Type{T}, cell, l::Lattice{N}, c, x::NTuple{N, Int}, s::Int
    ) where {T, N}
    return _polar_moment(T, l, _moments_after(cell, l, c, x, s)...)
end
