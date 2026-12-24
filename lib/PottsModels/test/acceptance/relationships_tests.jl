# several named relationships per model, each with its
# own link store and laws (the per-relationship claim set is gone, D-271).

@testsetup module RelationshipsSetup
include(joinpath(@__DIR__, "..", "shared", "common.jl"))
include(joinpath(@__DIR__, "..", "shared", "selfcheck.jl"))
using PottsDynamics: CorePotts
using Statistics: mean
@potts_model TwoSprings begin
    @kinds medium blob
    @parameters begin
        λ = 1.0
        V₀ = 36.0
        T = 10.0
        k₁ = 2.0
        ℓ₁ = 12.0
        k₂ = 2.0
        ℓ₂ = 18.0
        J[kind, kind] = [0 16; 16 2]
    end
    @relationship bond(cell, cell) capacity = 1
    @relationship tether(cell, cell) capacity = 2
    @lattice Lattice((64, 30); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(blob) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
        links(bond) => k₁ * (distance - ℓ₁)^2
        links(tether) => k₂ * (distance - ℓ₂)^2
    end
    @sweep Metropolis(; temperature = T)
end
# three 6×6 blobs in a row, 25 apart: 1–2 bonded (rest 12), 2–3 tethered (rest 18)
function two_springs_problem(tspan = (0, 1000))
    σ = zeros(Int32, 64, 30)
    σ[5:10, 12:17] .= 1
    σ[30:35, 12:17] .= 2
    σ[55:60, 12:17] .= 3
    return PottsProblem(
        TwoSprings(; name = :two), [
            ownership => σ, kind => [:blob, :blob, :blob],
            :bond => [(1, 2)], :tether => [(2, 3)],
        ],
        (tspan[1], tspan[2])
    )
end
dist(prob, u, a, b) = CorePotts.centroid_distance(Float64, u.cell, prob.lattice, a, b)
include(joinpath(@__DIR__, "..", "shared", "export_visible.jl"))
end

@testitem "relationships: two relationships, each with its own store and law" setup = [
    RelationshipsSetup,
] tags = [
    :pottsmodels, :acceptance,
] begin
    @testset "relationships: two relationships, each with its own store and law" begin
        prob = two_springs_problem()
        @test selfcheck(prob) < 1.0e-9
        for alg in (SequentialCPM(), CheckerboardCPM())
            d = map(1:4) do seed
                u = solve(remake(prob; seed), alg).u[end]
                (dist(prob, u, 1, 2), dist(prob, u, 2, 3))
            end
            # bond relaxes to its own rest length
            @test abs(mean(first.(d)) - 12.0) < 2.5
            # tether to its own (a shared store or law would pull both to one length)
            @test abs(mean(last.(d)) - 18.0) < 2.5
        end
    end
end

@testitem "relationships: relationship names are checked" setup = [
    RelationshipsSetup,
] tags = [
    :pottsmodels, :acceptance,
] begin
    @testset "relationships: relationship names are checked" begin
        @test_throws ArgumentError @macroexpand @potts_model DuplicateRelationship begin
            @kinds medium blob
            @relationship bond(cell, cell) capacity = 1
            @relationship bond(cell, cell) capacity = 2
            @lattice Lattice((8, 8); neighborhood = Moore(1))
            @energy links(bond) => distance
            @sweep Metropolis(; temperature = 1.0)
        end
        @test mtkcompile(TwoSprings(; name = :two)) isa PottsDynamics.CompiledPottsSystem
    end
end
