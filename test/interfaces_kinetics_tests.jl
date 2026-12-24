# Tier 2 (parallel-mechanisms §7, D-389) for `interfaces(k, k)` (W5.3d, D-386, #173 PR 3):
# CheckerboardCPM against SequentialCPM on a minimal case at the region of the Zajac term.

# The Zajac term on the 36-cell tiling of `symbolic_interfaces_tests.jl` (6 × 3 bricks that
# touch up to 6 cells). The term rewards elongated cells whose shared contacts lie far from
# both long axes, so it raises the mean eccentricity and the cell-cell contact length
# within 20 MCS. Calibration on SequentialCPM, 128 seeds per arm (2026-12-10): mean ε
# 0.836 with the term at α = 1.5 and 0.726 without (effect +0.110), from 0.878 at the
# start; contact links 866 against 762 (effect +104), from 700. The margins are 0.022 on ε
# (20 % of the effect) and 17.3 links (the 2 % static margin, tighter than 20 % of the
# effect). The 95 % half-widths of the arms' differences are 0.0026 and 6.0 to 6.3, under
# half of each margin. Resolution: the term about 10 % weaker (α² × 0.9) still passes
# (links −15), and 20 % weaker fails on the links (−29).
@testitem "interfaces: checkerboard kinetics match sequential (tier 2)" tags = [
    :potts, :interfaces_kinetics,
] begin
    using PottsDynamics, Test
    using PottsDynamics: CorePotts
    using Statistics: mean, var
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
    # per-seed (ε, links) of one arm
    function arm(α, alg, seeds)
        ens = EnsembleProblem(
            remake(prob; p = [:α => [0.0, α]]);
            prob_func = (q, ctx) -> remake(q; seed = seeds[ctx.sim_id]),
            output_func = (sol, ctx) -> (observe(sol.u[end]), false)
        )
        obs = solve(ens, alg; trajectories = length(seeds), save_everystep = false).u
        return first.(obs), Float64.(last.(obs))
    end
    avg(a) = (mean(a[1]), mean(a[2]))
    # the 95 % half-width of the difference of two arms' means
    halfwidth(a, b) = ntuple(
        k -> 1.96 * sqrt(var(a[k]) / length(a[k]) + var(b[k]) / length(b[k])), 2
    )
    seeds(k) = (128k + 1):(128(k + 1))
    @testset "tier 2: eccentricity and contacts, checkerboard against sequential" begin
        seq = arm(1.5, SequentialCPM(), seeds(0))
        off = arm(0.0, SequentialCPM(), seeds(1))
        effect = avg(seq) .- avg(off)
        @info "tier 2: the term's own effect (ε, links)" avg(seq) avg(off) effect
        @test effect[1] > 0.05 && effect[2] > 50
        # 20 % of the effect, and at most 5 % (ε, kinetic) and 2 % (links, static)
        margin = min.(0.2 .* effect, (0.05, 0.02) .* avg(seq))
        within(a) = all(abs.(avg(a) .- avg(seq)) .<= margin)
        # the positive control (SequentialCPM on other seeds) and the checkerboard arms,
        # each resolved: its half-width is at most half the margin
        for (k, alg) in enumerate(
                (SequentialCPM(), CheckerboardCPM(), CheckerboardCPM(; parts = 2))
            )
            a = arm(1.5, alg, seeds(k + 1))
            @info "tier 2: $alg against SequentialCPM" avg(a) .- avg(seq) margin halfwidth(
                a, seq
            )
            @test within(a)
            @test all(halfwidth(a, seq) .<= margin ./ 2)
        end
        # negative control, a known bias: the term at a quarter of its strength (α / 2)
        # misses ε by 2.7 and the links by 4.9 margins
        @test !within(arm(0.75, CheckerboardCPM(), seeds(5)))
    end
end
