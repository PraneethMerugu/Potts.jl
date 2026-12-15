# Moment-tensor descriptors (W5.3a): `minor_length`, `eccentricity`, `orientation`,
# `polar_moment` and their after-copy values, against closed forms, a brute-force sum over
# the sites, `cell_shape` and the committed trackers.

@testsetup module CP_moments
using Test, CorePotts
using CorePotts: init_moments, min_image, commit_moments!
using CorePotts: coordinates, minor_length, minor_length_after, eccentricity,
    eccentricity_after, orientation, orientation_after, polar_moment, polar_moment_after
using LinearAlgebra: diag
include("shared/gg_model.jl")
include("shared/geometry.jl")

const DESCRIPTORS = (
    (minor_length, minor_length_after), (eccentricity, eccentricity_after),
    (orientation, orientation_after), (polar_moment, polar_moment_after),
)

"""Cell 1's trackers for ownership `σ` on lattice `lat`."""
cell_of(σ, lat) = merge(init_moments(σ, lat, 1), (; volume = Int32[count(==(1), σ)]))

"""Brute force: Σ |x − x̄|² over cell `c`'s sites, in Cartesian coordinates (unwrapped
around its first site)."""
function brute_polar(σ, lat::Lattice{N}, c) where {N}
    sites = [coordinates(lat, i) for i in 1:nsites(lat) if σ[i] == c]
    ref = first(sites)
    X = [collect(CorePotts.embed(lat, ref .+ min_image(lat, x, ref))) for x in sites]
    μ = sum(X) / length(X)
    return sum(sum(abs2, x - μ) for x in X)
end

# the lattices of the after-copy checks: cells straddling periodic seams in 2D square,
# hexagonal (Cartesian embedding) and 3D
function seam_cases()
    return (
        (
            Lattice((24, 20)),
            circshift(
                (s = zeros(Int32, 24, 20); s[1:9, 1:4] .= 1; s[3:5, 5:7] .= 1; s),
                (-3, -2)
            ),
        ),
        (
            Lattice((24, 24); geometry = Hexagonal()),
            (s = zeros(Int32, 24, 24); s[5:12, 6:9] .= 1; s[9:10, 10:12] .= 1; s),
        ),
        (
            Lattice((12, 12, 12)),
            circshift(
                (s = zeros(Int32, 12, 12, 12); s[1:6, 1:3, 1:2] .= 1; s[2, 4, 1] = 1; s),
                (-2, -1, -1)
            ),
        ),
    )
end

include("shared/export_all.jl")
end

@testitem "moment descriptors: closed forms of a rectangle and a box" setup = [
    CP_moments,
] tags = [:corepotts, :geometry] begin
    @testset "moment descriptors: closed forms of a rectangle and a box" begin
        # a w × h rectangle: covariance ((w² − 1)/12, 0, (h² − 1)/12)
        lat = Lattice((60, 60))
        σ = zeros(Int32, 60, 60)
        σ[11:30, 21:25] .= 1                                       # 20 × 5, along x
        cell = cell_of(σ, lat)
        cx, cy = (20^2 - 1) / 12, (5^2 - 1) / 12
        @test minor_length(Float64, cell, lat, 1) ≈ 4sqrt(cy)
        @test eccentricity(Float64, cell, lat, 1) ≈ sqrt(1 - cy / cx)
        @test orientation(Float64, cell, lat, 1) == 0
        @test polar_moment(Float64, cell, lat, 1) ≈ 100 * (cx + cy)
        # the same rectangle along y: the angle is +π/2 exactly (the range is (−π/2, π/2])
        cell2 = cell_of(permutedims(σ), lat)
        @test orientation(Float64, cell2, lat, 1) == π / 2
        @test orientation(Float32, cell2, lat, 1) == Float32(π) / 2
        @test minor_length(Float64, cell2, lat, 1) ≈ 4sqrt(cy)
        @test polar_moment(Float64, cell2, lat, 1) ≈ 100 * (cx + cy)
        # a diagonal staircase, x = y + {0, 1}: atan(2var(y), var(u))/2 with var(u) = 1/4,
        # by the sign of the off-diagonal moment
        d = zeros(Int32, 60, 60)
        foreach(k -> (d[10 + k, 10 + k] = 1; d[11 + k, 10 + k] = 1), 0:14)
        vy = (15^2 - 1) / 12
        @test orientation(Float64, cell_of(d, lat), lat, 1) ≈ atan(2vy, 0.25) / 2
        @test orientation(Float64, cell_of(reverse(d; dims = 2), lat), lat, 1) ≈
            -atan(2vy, 0.25) / 2
        # negative control: the angle sees the axis, so a turned rectangle is not at 0
        @test abs(orientation(Float64, cell_of(d, lat), lat, 1)) > 0.7
        # a square: round to second order; eccentricity 0 and the undefined axis reads 0
        q = zeros(Int32, 60, 60)
        q[5:10, 5:10] .= 1
        @test eccentricity(Float64, cell_of(q, lat), lat, 1) == 0
        @test orientation(Float64, cell_of(q, lat), lat, 1) == 0
        @test minor_length(Float64, cell_of(q, lat), lat, 1) ≈ 4sqrt(35 / 12)
        # one site, and an empty cell: all zero
        one = zeros(Int32, 60, 60)
        one[7, 9] = 1
        empty = merge(init_moments(zeros(Int32, 60, 60), lat, 1), (; volume = Int32[0]))
        for (f, _) in DESCRIPTORS
            @test f(Float64, cell_of(one, lat), lat, 1) == 0
            @test f(Float64, empty, lat, 1) == 0
        end
        # a 12 × 6 × 3 box straddling every periodic seam: the smallest axis
        l3 = Lattice((30, 30, 30))
        σ3 = zeros(Int32, 30, 30, 30)
        σ3[1:12, 1:6, 1:3] .= 1
        σ3 = circshift(σ3, (-4, -2, -1))
        c3 = cell_of(σ3, l3)
        λ = ((12, 6, 3) .^ 2 .- 1) ./ 12
        @test minor_length(Float64, c3, l3, 1) ≈ 2sqrt(5λ[3])
        @test eccentricity(Float64, c3, l3, 1) ≈ sqrt(1 - λ[3] / λ[1])
        @test polar_moment(Float64, c3, l3, 1) ≈ 216 * sum(λ)
        # 3D has no single angle: no method
        @test_throws MethodError orientation(Float64, c3, l3, 1)
    end
end

@testitem "moment descriptors: cell_shape and a brute-force sum (square, hex, 3D)" setup = [
    CP_moments,
] tags = [:corepotts, :geometry] begin
    @testset "moment descriptors: cell_shape and a brute-force sum (square, hex, 3D)" begin
        for (lat, σ) in seam_cases()
            cell = cell_of(σ, lat)
            s = cell_shape(cell, lat, 1)
            @test minor_length(Float64, cell, lat, 1) ≈ s.minor_length
            @test eccentricity(Float64, cell, lat, 1) ≈ s.eccentricity
            ndims(σ) == 2 && @test orientation(Float64, cell, lat, 1) ≈ s.orientation
            # the polar moment against Σ |x − x̄|² from the sites themselves (not the
            # trackers), in the hexagonal embedding where it applies
            @test polar_moment(Float64, cell, lat, 1) ≈ brute_polar(σ, lat, 1)
            # the polar moment is the trace of the brute-force covariance times V
            _, C = brute_geometry(σ, lat, 1)
            lat.geometry isa Hexagonal ||
                @test polar_moment(Float64, cell, lat, 1) ≈ count(==(1), σ) * sum(diag(C))
            # Float32 stays Float32 and agrees
            for (f, _) in DESCRIPTORS
                ndims(σ) == 3 && f === orientation && continue
                v32 = f(Float32, cell, lat, 1)
                @test v32 isa Float32
                @test v32 ≈ f(Float64, cell, lat, 1) rtol = 1.0e-5
            end
        end
        # negative control: the hexagonal embedding changes the polar moment of the same σ
        _, σ = seam_cases()[2]
        sq = Lattice((24, 24))
        hx = Lattice((24, 24); geometry = Hexagonal())
        @test !isapprox(
            polar_moment(Float64, cell_of(σ, sq), sq, 1),
            polar_moment(Float64, cell_of(σ, hx), hx, 1); rtol = 1.0e-3
        )
    end
end

@testitem "moment descriptors: after-copy values equal the committed ones" setup = [
    CP_moments,
] tags = [:corepotts, :geometry] begin
    @testset "moment descriptors: after-copy values equal the committed ones" begin
        # every add/remove of a boundary site of cells straddling periodic seams
        for (lat, σ) in seam_cases()
            N = ndims(σ)
            V = count(==(1), σ)
            base = cell_of(σ, lat)
            moved = 0
            for i in CartesianIndices(σ)
                x = Tuple(i)
                s = σ[i] == 1 ? -1 : 1
                s == 1 && !any(
                    o -> (y = mod1.(x .+ o, size(σ)); σ[y...] == 1),
                    [ntuple(k -> k == d ? e : 0, N) for d in 1:N for e in (-1, 1)]
                ) && continue
                σ2 = copy(σ)
                σ2[i] = s == 1 ? 1 : 0
                after = merge(init_moments(σ2, lat, 1), (; volume = Int32[V + s]))
                for (f, f_after) in DESCRIPTORS
                    N == 3 && f === orientation && continue
                    @test f_after(Float64, base, lat, 1, x, s) ≈
                        f(Float64, after, lat, 1) atol = 1.0e-9
                end
                # the polar moment is exact: an integer numerator over the volume
                @test polar_moment_after(Float64, base, lat, 1, x, s) * (V + s) ≈
                    round(polar_moment(Float64, after, lat, 1) * (V + s)) atol = 1.0e-6
                moved += 1
            end
            @test moved > 20
        end
        # the commit path: trackers moved by `commit_moments!` read the same after-values
        lat = Lattice((20, 20); geometry = Hexagonal())
        σ = zeros(Int32, 20, 20)
        σ[4:9, 5:7] .= 1
        st = initial_state(σ, [1]; cell = init_moments(σ, lat, 1))
        x = (10, 6)
        before = map(((_, g),) -> g(Float64, st.cell, lat, 1, x, 1), DESCRIPTORS)
        t = CorePotts.linear_index(lat, x)
        prop = Proposal(t, t - 1, x, 1, Int32(0), Int32(1))
        st.ownership[prop.target] = 1
        st.cell.volume[1] += 1
        commit_moments!(st.cell, lat, prop)
        @test all(
            isapprox.(before, map(((f, _),) -> f(Float64, st.cell, lat, 1), DESCRIPTORS))
        )
        # a copy that empties a one-site cell: zero
        one = zeros(Int32, 8, 8)
        one[3, 3] = 1
        l8 = Lattice((8, 8))
        for (_, g) in DESCRIPTORS
            @test g(Float64, cell_of(one, l8), l8, 1, (3, 3), -1) == 0
        end
        # a first site: zero (it becomes the anchor)
        empty = merge(init_moments(zeros(Int32, 8, 8), l8, 1), (; volume = Int32[0]))
        for (_, g) in DESCRIPTORS
            @test g(Float64, empty, l8, 1, (3, 3), 1) == 0
        end
    end
end
