# A sibling of the 08b nutrient shift (FBCA, Fortuna et al. 2022 p.287; ROADMAP W3.2 G8),
# built from public primitives only: when a copy lands on a site, the site's nutrient goes
# in equal parts to the empty sites around it, an `@on_copy` neighbor write. Here on a
# hexagonal lattice over the target's shell and on a cubic lattice over `Moore(1)`, where
# the 2D square tests do not reach. The shift conserves the total on `SequentialCPM` and
# `CheckerboardCPM`, and the model passes the ΔH self-check.

@testsetup module NeighborWriteSiblingSetup
include(joinpath(@__DIR__, "shared", "common.jl"))
include(joinpath(@__DIR__, "shared", "selfcheck.jl"))
using StableRNGs: StableRNG

@potts_model HexNutrientShift begin
    @kinds medium cell
    @parameters begin
        λ = 2.0
        V₀ = 14.0
        T = 6.0
        J[kind, kind] = [0 8; 8 2]
    end
    @variables O2(site) = 0.0
    @lattice Lattice((30, 30); geometry = Hexagonal(), neighborhood = Hex(1))
    @energy begin
        cells(cell) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @on_copy begin
        (
            O2[n] += O2[target] / max(count(owner[m] == 0 for m in shell(target)), 1)
                for n in shell(target) if owner[n] == 0
        )
        O2[target] ~ ifelse(count(owner[m] == 0 for m in shell(target)) > 0, 0.0, O2[target])
    end
    @sweep Metropolis(; temperature = T)
end

@potts_model CubeNutrientShift begin
    @kinds medium cell
    @parameters begin
        λ = 2.0
        V₀ = 30.0
        T = 8.0
        J[kind, kind] = [0 8; 8 2]
    end
    @variables O2(site) = 0.0
    @lattice Lattice((16, 16, 16); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(cell) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @on_copy begin
        (
            O2[n] += O2[target] / max(count(owner[m] == 0 for m in Moore(1)(target)), 1)
                for n in Moore(1)(target) if owner[n] == 0
        )
        O2[target] ~ ifelse(
            count(owner[m] == 0 for m in Moore(1)(target)) > 0, 0.0, O2[target]
        )
    end
    @sweep Metropolis(; temperature = T)
end

function nws_state(dims, side, rng)
    σ = zeros(Int32, dims)
    id = 0
    for c in CartesianIndices(ntuple(d -> 3:(side + 4):(dims[d] - side - 1), length(dims)))
        id += 1
        σ[ntuple(d -> c[d]:(c[d] + side - 1), length(dims))...] .= id
    end
    return [ownership => σ, kind => fill(:cell, id), :O2 => rand(rng, dims...)]
end

include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "neighbor-write sibling: hexagonal and cubic nutrient shifts" setup = [
    NeighborWriteSiblingSetup,
] tags = [:pottsmodels, :core] begin
    @testset "nutrient shift: $name, $alg" for (name, model, dims, side) in (
                ("hexagonal", HexNutrientShift, (30, 30), 3),
                ("cubic", CubeNutrientShift, (16, 16, 16), 3),
            ),
            alg in (SequentialCPM(), CheckerboardCPM())

        sys = mtkcompile(model(; name = :s))
        prob = PottsProblem(sys, nws_state(dims, side, StableRNG(1)), (0, 20))
        # one write radius: the shell or `Moore(1)` around the target
        @test prob.f.footprint.write == 1
        @test selfcheck(prob) < 1.0e-9
        sol = solve(prob, alg)
        u0, u = sol.u[1], sol.u[end]
        @test sol.stats.accepted > 100
        @test sum(u.site.O2) ≈ sum(u0.site.O2) rtol = 1.0e-12
        @test u.site.O2 != u0.site.O2
    end
end
