# Tier 2 (parallel-mechanisms §7, D-389) for `interfaces(k, k)` (W5.3d, D-386, #173 PR 3):
# CheckerboardCPM against SequentialCPM on a minimal case at the region of the Zajac term.

# The Zajac term on the 36-cell tiling of `symbolic_interfaces_tests.jl` (6 × 3 bricks that
# touch up to 6 cells). The term rewards elongated cells whose shared contacts lie far from
# both long axes, so it raises the mean eccentricity and the cell-cell contact length
# within 20 MCS (calibration on SequentialCPM, 64 seeds, 2026-12-09: mean ε 0.837 with the
# term at α = 1.5 and 0.736 without, from 0.878 at the start; contact links 867 against
# 759, from 700).
@testitem "interfaces: checkerboard kinetics match sequential (tier 2)" tags = [
    :potts, :interfaces_kinetics,
] begin
    using Potts, Test
    using Potts: CorePotts
    using Statistics: mean
    @potts_model ZajacTier2 begin
        @kinds medium cell
        @parameters begin
            λ = 2.0
            V₀ = 18.0
            J[kind, kind] = [0 8; 8 4]
            α[kind] = [0.0, 1.5]
        end
        @lattice Lattice((36, 30); neighborhood = Moore(1))
        @energy begin
            cells(cell) => λ * (volume - V₀)^2
            contacts => J[kind, neighbor_kind]
            interfaces(cell, cell) => -common_surface_area *
                (α[kind[a]] * eccentricity[a] * axis_distance(a, interface_centroid)) *
                (α[kind[b]] * eccentricity[b] * axis_distance(b, interface_centroid))
        end
        @sweep Metropolis(; temperature = 6.0)
    end
    σ = zeros(Int32, 36, 30)
    n = 0
    for j in 0:7, i in 0:(isodd(j) ? 3 : 4)
        n += 1
        x0, y0 = 4 + (isodd(j) ? 3 : 0) + 6i, 4 + 3j
        σ[x0:(x0 + 5), y0:(y0 + 2)] .= n
    end
    prob = PottsProblem(
        ZajacTier2(; name = :z), [ownership => σ, kind => fill(1, n)], (0, 20)
    )
    ctx = (; lattice = prob.lattice, contact = prob.contact, prob.relations...)
    # (mean eccentricity, cell-cell contact links) after 20 MCS
    function observe(u)
        ε = mean(c -> CorePotts.eccentricity(Float64, u.cell, prob.lattice, c), 1:n)
        return ε, sum(g[1] for (_, _, g) in CorePotts.interface_pairs(Float64, u, ctx))
    end
    function arm(α, alg, seeds)
        obs = map(seeds) do s
            q = remake(prob; p = [:α => [0.0, α]], seed = s)
            observe(solve(q, alg; save_everystep = false).u[end])
        end
        return mean(first, obs), mean(last, obs)
    end
    @testset "tier 2: eccentricity and contacts, checkerboard against sequential" begin
        seq = arm(1.5, SequentialCPM(), 1:64)
        off = arm(0.0, SequentialCPM(), 65:128)
        effect = seq .- off
        # the term's own effect (measured: ε +0.118, links +108)
        @test effect[1] > 0.05 && effect[2] > 50
        within(x) = all(abs.(x .- seq) .<= 0.2 .* effect) &&
            abs(x[1] - seq[1]) <= 0.05 * seq[1] && abs(x[2] - seq[2]) <= 0.02 * seq[2]
        # positive control: SequentialCPM on other seeds
        @test within(arm(1.5, SequentialCPM(), 129:192))
        @test within(arm(1.5, CheckerboardCPM(), 193:256))
        @test within(arm(1.5, CheckerboardCPM(; parts = 2), 257:320))
        # negative control, a known bias: the term at half strength (α / √2) misses the
        # eccentricity by about 30 % of the effect (measured −0.034 against a margin of
        # 0.024)
        @test !within(arm(1.5 / sqrt(2), CheckerboardCPM(), 321:384))
    end
end
