# Hexagonal 2D lattices: axial coordinates embedded at (q + r/2, r·√3/2).

@testsetup module CP_hex
using Test, CorePotts, StaticArrays, Statistics, Random
using CorePotts: init_moments, centroid_position
using SciMLBase: SciMLBase, ReturnCode, remake
using CorePotts: RNGKey, draw, uniform, bounded, stream_id, cell_entity, coordinates,
    linear_index, shift
include("shared/gg_model.jl")
include("shared/geometry.jl")
include("shared/lifecycle.jl")
include("shared/export_all.jl")
end

@testitem "hexagonal lattices" setup = [CP_hex] tags = [:corepotts, :hex] begin
    @testset "hexagonal lattices" begin
        L = Lattice((24, 24); geometry = Hexagonal())
        @test length(relation(Hex(1), L)) == 6 && length(relation(Hex(2), L)) == 18 &&
            length(relation(Hex(3), L)) == 36
        @test relation(Moore(1), L) == relation(Hex(1), L) &&
            relation(VonNeumann(2), L) == relation(Hex(2), L)
        @test length(relation(NeighborOrder(1), L)) == 6 &&
            length(relation(NeighborOrder(2), L)) == 12 &&
            length(relation(NeighborOrder(3), L)) == 18
        @test length(relation(EuclideanBall(1.0), L)) == 6 &&
            length(relation(EuclideanBall(sqrt(3)), L)) == 12
        # unit distance
        @test all(
            o -> abs(hypot(embed(L, Float64.(o))...) - 1) < 1.0e-12,
            relation(Hex(1), L).offsets
        )
        @test_throws ArgumentError relation(Hex(1), Lattice((8, 8)))
        @test_throws ArgumentError Lattice((4, 4, 4); geometry = Hexagonal())
        @test L != Lattice((24, 24)) && hash(L) != hash(Lattice((24, 24)))
        # a hexagonal disc: centroid, isotropic shape, even division
        σ = zeros(Int32, 24, 24)
        centre = (12, 12)
        for x in CartesianIndices(σ)
            CorePotts._hexdist(Tuple(x) .- centre) <= 4 && (σ[x] = 1)
        end
        @test count(==(1), σ) == 61                                  # 1 + 6·(1 + 2 + 3 + 4)
        cell = merge((; volume = [count(==(1), σ)]), init_moments(σ, L, 1))
        @test all(centroid_position(Float64, cell, L, 1) .≈ embed(L, (12.0, 12.0)))
        sh = cell_shape(Float64, cell, L, 1)
        # isotropic in the embedding
        @test sh.elongation ≈ 1 atol = 1.0e-12
        sq = zeros(Int32, 24, 24)
        sq[8:16, 10:14] .= 1              # a lattice-coordinate box is a rhombus
        cs = merge((; volume = [count(==(1), sq)]), init_moments(sq, L, 1))
        @test cell_shape(Float64, cs, L, 1).elongation > 1.2
        @test abs(hypot(CorePotts.principal_axis(Float64, cs, L, 1, 2)...) - 1) < 1.0e-12
        # division through the embedded centroid: a Cartesian plane x = const splits the
        # disc evenly
        ellipse = zeros(Int32, 24, 24)
        for x in CartesianIndices(ellipse)
            e = embed(L, Float64.(Tuple(x) .- centre))
            (e[1] / 6)^2 + (e[2] / 3)^2 <= 1 && (ellipse[x] = 1)
        end
        # plane across the long x axis
        u = run_lifecycle(
            ellipse, [1], L,
            Lifecycle(divide_at(0); normal = AlongMinorAxis())
        ).u[end]
        halves = [
            [
                embed(L, Float64.(Tuple(x)))[1]
                    for x in CartesianIndices(u.ownership) if u.ownership[x] == c
            ]
                for c in 1:2
        ]
        onplane = count(
            x -> ellipse[x] == 1 && abs(embed(L, Float64.(Tuple(x) .- centre))[1]) < 1.0e-9,
            CartesianIndices(ellipse)
        )
        # sites on the plane stay with the parent
        @test u.cell.volume[1] - u.cell.volume[2] == onplane
        @test maximum(halves[1]) < minimum(halves[2]) ||
            maximum(halves[2]) < minimum(halves[1])   # separated along x
    end
end
