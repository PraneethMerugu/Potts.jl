# The published models reproduce their papers' results (paper-fidelity round, AUDIT §11).
# Each testset names the paper and the figure or section; negative controls are the paper's
# own contrasting regimes. Sizes are cut to keep the group quick; the paper's time unit may
# differ (see each model's docstring).

@testsetup module PapersSetup
include(joinpath(@__DIR__, "shared", "common.jl"))
include(joinpath(@__DIR__, "akeeb_metrics.jl"))
using Statistics: mean, cor, var, cov
using LinearAlgebra: Symmetric, eigen, dot
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "Graner & Glazier (1992, 1993): sorting regimes" setup = [PapersSetup] tags = [
    :pottsmodels, :core,
] begin
    @testset "Graner & Glazier (1992, 1993): sorting regimes" begin
        σ0, k = graner_glazier_state()
        J0 = [0 16 16; 16 2 11; 16 11 14]
        function sim(pars, nmcs; seed = 1, kw...)
            return solve(
                PottsProblem(
                    GranerGlazier(; name = :gg), [ownership => σ0, kind => k, pars...],
                    (0, nmcs); seed
                ), SequentialCPM(; proposal = Moore(1)); kw...
            )
        end
        function sim_many(pars, nmcs, seeds; kw...)
            prob = PottsProblem(
                GranerGlazier(; name = :gg), [ownership => σ0, kind => k, pars...],
                (0, nmcs)
            )
            return solve(
                EnsembleProblem(
                    prob; prob_func = (q, ctx) -> remake(q; seed = seeds[ctx.sim_id])
                ),
                SequentialCPM(; proposal = Moore(1));
                trajectories = length(seeds), kw...
            ).u
        end
        # boundary classes over periodic Moore bonds, each pair once
        function bonds(σ)
            n = Dict(:dd => 0, :ll => 0, :dl => 0, :dM => 0, :lM => 0)
            nx, ny = size(σ)
            for y in 1:ny, x in 1:nx, (dx, dy) in ((1, 0), (0, 1), (1, 1), (1, -1))
                a = σ[x, y]
                b = σ[mod1(x + dx, nx), mod1(y + dy, ny)]
                a == b && continue
                a == 0 && ((a, b) = (b, a))
                key = if b == 0
                    k[a] == 1 ? :dM : :lM
                elseif k[a] == k[b]
                    k[a] == 1 ? :dd : :ll
                else
                    :dl
                end
                n[key] += 1
            end
            return n
        end
        # PRE p.2133: fractions of all mismatched bonds, medium included; measured on a copy
        # annealed for 2 paper MCS (32 here) at T = 0 under the run's own Hamiltonian
        # (`pars`, PRE §II D2; D-059), the simulation itself untouched (p.2134)
        function anneal(σ, pars = []; seed = 1)
            return solve(
                PottsProblem(
                    GranerGlazier(; name = :gg),
                    [ownership => copy(σ), kind => k, pars..., :T => 0.0], (0, 32); seed
                ), SequentialCPM(); saveat = 32
            ).u[end].ownership
        end
        function medium_fraction(σ, key, pars = [])
            n = bonds(anneal(σ, pars))
            return n[key] / sum(values(n))
        end
        hetero(σ, pars = []) = (n = bonds(anneal(σ, pars)); n[:dl] / sum(values(n)))
        # mean distance to the aggregate centroid, dark / light
        function radius_ratio(σ)
            sites = findall(!=(0), σ)
            c = (mean(i[1] for i in sites), mean(i[2] for i in sites))
            r(kk) = mean(hypot(i[1] - c[1], i[2] - c[2]) for i in sites if k[σ[i]] == kk)
            return r(1) / r(2)
        end

        # light cells engulf the dark ones: dark–medium boundary below 0.003 by 10³ paper
        # MCS (PRE Fig. 13b; PRL Fig. 2b)
        for sol in sim_many([], 16_000, 1:3; save_start = false)
            σ = sol.u[end].ownership
            @test medium_fraction(σ, :dM) < 0.003 && radius_ratio(σ) < 0.75
        end
        # partial sorting (PRE §III E: J_ll = 11, J_dl = 14, T = 5) never forms the
        # monolayer: dark cells keep a share of the surface (≈ 5%, against ≤ 1% under
        # engulfment)
        partial = [:J => [0 16 16; 16 2 14; 16 14 11], :T => 5.0]
        @test all(
            sol -> medium_fraction(sol.u[end].ownership, :dM, partial) > 0.03,
            sim_many(partial, 10_000, 1:3; save_start = false)
        )
        # checkerboard when heterotypic bonds are cheapest (PRE §III A, Fig. 8b): about half
        # of all boundaries (medium included) are heterotypic, twice the sorting run's share
        checker = [:J => [0 12 12; 12 8 6; 12 6 10]]
        @test all(
            sol -> hetero(sol.u[end].ownership, checker) > 0.45,
            sim_many(checker, 1000, 1:3; save_start = false)
        )
        # sorting is logarithmic in time (PRL Fig. 2a): heterotypic fraction linear in ln t
        # over 4–512 paper MCS (our 64-cell aggregate levels off near 0.18 after that; the
        # paper's 1000 cells keep sorting to 10⁴)
        ts = 16 .* [4, 8, 16, 32, 64, 128, 256, 512]
        H = zeros(length(ts))
        for sol in sim_many([], ts[end], 1:4; saveat = ts, save_start = false)
            H .+= [hetero(sol.u[findfirst(==(t), sol.t)].ownership) for t in ts] ./ 4
        end
        x = log.(ts)
        @test cor(x, H)^2 > 0.95 && cov(x, H) / var(x) < -0.02
        # … and frozen at T = 0 (PRE §III B4)
        sol = sim([:T => 0.0], 1000; saveat = [100, 1000])
        @test abs(hetero(sol.u[end].ownership) - hetero(sol.u[1].ownership)) < 0.02
        # the area constraint's strength decides survival (PRE §III B5, Table III, Fig. 16,
        # T = 5): by 800 paper MCS λ = 0.1 loses every cell, λ = 0.2 every light cell, λ =
        # 0.5 at most a few light cells. Survival classes only; our 64-cell aggregate is not
        # timed like the paper's
        nd, nl = count(==(1), k), count(==(2), k)
        function alive(σ)
            v = [count(==(c), σ) for c in eachindex(k)]
            return (count(>(0), v[k .== 1]), count(>(0), v[k .== 2]))
        end
        a1, a2, a5 = [
            alive(sim([:λ => λ, :T => 5.0], 12_800).u[end].ownership)
                for λ in (0.1, 0.2, 0.5)
        ]
        @test a1 == (0, 0) && a2 == (nd, 0)
        @test a5[1] == nd && nl - 4 <= a5[2] <= nl
        # light cells are slightly smaller (PRL p. 2014); not with symmetric self-adhesion
        function Δarea(σ)
            v = [count(==(c), σ) for c in eachindex(k)]
            return mean(v[k .== 1]) - mean(v[k .== 2])
        end
        @test Δarea(sim([], 1000).u[end].ownership) > 1
        @test abs(Δarea(sim([:J => [0 16 16; 16 8 11; 16 11 8]], 1000).u[end].ownership)) <
            0.5
        # expensive light–medium bonds reverse the layers: dark cells outside (PRE §III D,
        # Fig. 20)
        reversed = [:J => [0 16 30; 16 2 11; 30 11 14]]
        rev = map(sim_many(reversed, 4000, 1:3; save_start = false)) do sol
            σ = sol.u[end].ownership
            (medium_fraction(σ, :lM, reversed), radius_ratio(σ))
        end
        @test all(r -> r[1] < 0.005 && r[2] > 1.15, rev) && mean(last, rev) > 1.3
    end
end

@testitem "Niculescu et al. (2015), Wortel et al. (2021): Act migration" setup = [
    PapersSetup,
] tags = [
    :pottsmodels, :core,
] begin
    @testset "Niculescu et al. (2015), Wortel et al. (2021): Act migration" begin
        G = 100
        base = [
            :λ => 50.0, :V₀ => 500.0, :λₛ => 2.0, :S₀ => 340.0,
            :T => 20.0, :J => [0.0 20.0; 20.0 100.0],
        ]
        function circ(σ, d)
            θ = [2π * (i[d] - 1) / G for i in findall(==(1), σ)]
            return mod(atan(mean(sin.(θ)), mean(cos.(θ))) * G / 2π, G)
        end
        mi(a) = a - G * round(a / G)
        function sim_ens(pars, nmcs, seeds)
            s = zeros(Int32, G, G)
            s[39:61, 39:61] .= 1                      # a 23² cell (area 529)
            prob = PottsProblem(
                WortelAct(; name = :w, lattice = (G, G)),
                vcat([ownership => s, kind => [:cell]], base, pars), (0, nmcs)
            )
            return solve(
                EnsembleProblem(
                    prob; prob_func = (q, ctx) -> remake(q; seed = seeds[ctx.sim_id])
                ),
                SequentialCPM(; proposal = Moore(1));
                trajectories = length(seeds), saveat = 0:5:nmcs
            ).u
        end
        # steps every 5 MCS
        function track(sol; burn = 20)
            cs = [(circ(u.ownership, 1), circ(u.ownership, 2)) for u in sol.u]
            st = [
                (mi(cs[j + 1][1] - cs[j][1]), mi(cs[j + 1][2] - cs[j][2]))
                    for j in 1:(length(cs) - 1)
            ][(burn + 1):end]
            u = [hypot(s...) > 0 ? s ./ hypot(s...) : (0.0, 0.0) for s in st]
            speed = mean(hypot(s...) for s in st) / 5
            # lag 40 MCS
            persistence = mean(dot(u[j], u[j + 8]) for j in 1:(length(u) - 8))
            return speed, persistence, hypot(sum(first, st), sum(last, st))
        end
        # speed and persistence rise together with λ_act (UCSP; Wortel 2021 Fig. 2B, C)
        runs = [
            (λ, track(sol))
                for λ in (100.0, 200.0, 400.0)
                for sol in sim_ens([:λ_act => λ, :max_act => 20.0], 1500, 1:4)
        ]
        m(λ, i) = mean(r[2][i] for r in runs if r[1] == λ)
        @test m(100.0, 1) < m(200.0, 1) < m(400.0, 1)
        @test m(100.0, 2) < m(200.0, 2) < m(400.0, 2)
        ranks(v) = invperm(sortperm(v))
        @test cor(ranks([r[2][1] for r in runs]), ranks([r[2][2] for r in runs])) > 0.7
        # without Act there is no persistence; weak Act leaves the cell stationary
        # (Niculescu Fig. 4B)
        @test abs(
            mean(
                track(sol)[2]
                    for sol in sim_ens([:λ_act => 0.0, :max_act => 20.0], 1500, 1:4)
            )
        ) < 0.1
        @test all(
            sol -> track(sol)[3] < 10,
            sim_ens([:λ_act => 10.0, :max_act => 20.0], 1500, 1:4)
        )
        # amoeboid (max_act 20) moves along its long axis; keratocyte-like (max_act 80) is
        # wider than long in the direction of motion (Niculescu Figs. 4A, 5C)
        function cell_shape(σ)
            c = (circ(σ, 1), circ(σ, 2))
            ps = [(mi(i[1] - 1 - c[1]), mi(i[2] - 1 - c[2])) for i in findall(==(1), σ)]
            M = [
                mean(p[1]^2 for p in ps) mean(p[1] * p[2] for p in ps);
                mean(p[1] * p[2] for p in ps) mean(p[2]^2 for p in ps)
            ]
            e = eigen(Symmetric(M))
            return c, e.vectors[:, 2], sqrt(e.values[2] / max(e.values[1], 1.0e-9))
        end
        function orientation(sol; lag = 4, burn = 20)                       # lag 20 MCS
            sh = [cell_shape(u.ownership) for u in sol.u]
            angs = Float64[]
            elong = Float64[]
            for j in burn:lag:(length(sh) - lag)
                d = (
                    mi(sh[j + lag][1][1] - sh[j][1][1]),
                    mi(sh[j + lag][1][2] - sh[j][1][2]),
                )
                hypot(d...) < 1 && continue
                push!(
                    angs,
                    acosd(clamp(abs(dot(sh[j][2], collect(d))) / hypot(d...), 0, 1))
                )
                push!(elong, sh[j][3])
            end
            return mean(angs), mean(elong)
        end
        amoeboid = orientation.(sim_ens([:λ_act => 200.0, :max_act => 20.0], 2000, 1:4))
        keratocyte = orientation.(sim_ens([:λ_act => 200.0, :max_act => 80.0], 2000, 1:4))
        @test mean(first, amoeboid) < 40 && mean(first, keratocyte) > 50
        @test mean(last, keratocyte) > mean(last, amoeboid)
    end
end

@testitem "Akeeb, Marcus & Jiang (2026): leader/follower invasion" setup = [
    PapersSetup,
] tags = [
    :pottsmodels, :core,
] begin
    @testset "Akeeb, Marcus & Jiang (2026): leader/follower invasion" begin
        function sim_batch(;
                μ = 24.0, jlf = 2.0, pp = 0.5, nmcs = 150,
                seeds = 1:4, W = 99, H = 90, capacity = 1000
            )
            o0 = akeeb_state(; lattice = (W, H), seed = 1)
            base = PottsProblem(
                AkeebInvasion(; name = :a, lattice = (W, H)),
                [o0; :μ => μ; :pp => pp; :J => akeeb_contacts(jlf)], (0, nmcs); capacity
            )
            ens = EnsembleProblem(
                base;
                prob_func = (q, ctx) -> begin
                    seed_i = seeds[ctx.sim_id]
                    return remake(
                        q; u0 = akeeb_state(; lattice = (W, H), seed = seed_i),
                        seed = seed_i
                    )
                end,
                output_func = (sol, ctx) -> begin
                    u = sol.u[end]
                    nc = something(findlast(>(0), sol.prob.u0.cell.volume), 0)
                    return (
                        merge(
                            akeeb_metrics(u.ownership, u.cell.kind .== 1, nc),
                            core_singles(u.ownership)
                        ),
                        false,
                    )
                end
            )
            return solve(
                ens, SequentialCPM(; proposal = VonNeumann(1));
                trajectories = length(seeds), save_start = false
            ).u
        end
        # motility grades the invasion (the strongest correlate of invasive area in the
        # paper)
        by_mu = [sim_batch(; μ, seeds = 1:3) for μ in (0.0, 15.0, 30.0)]
        for i in 1:3
            @test by_mu[1][i].leader_mean_y < by_mu[2][i].leader_mean_y <
                by_mu[3][i].leader_mean_y
        end
        # leader–follower adhesion decides collective vs single-cell escape
        s(jlf) = sim_batch(; jlf, seeds = 1:4)
        strong, mid, weak = s(-5.0), s(2.0), s(5.0)
        @test all(m -> m.singles == 0 && m.detached == 0, strong)
        # the paper's ordering: strong 0 < mid, and mid > 0 < weak. The old `>= 2` floor sat
        # about 0.4 SD below the mid mean at μ = 24; with four seeds P(all zero) ≈ 2e-4
        # (D-071)
        @test mean(m -> m.singles, weak) > mean(m -> m.singles, mid) > 0
        # the published sample (500x300, J_LF = 2, mu = 24, 700 MCS): 578 divisions in the
        # paper. Ensemble (D-397, seeds 1:200, clocks from the model's default): mean 588.3,
        # between-seed SD sigma = 17.5 (docs/design/research/v05/akeeb-clock-tost; before,
        # D-068's 585.0 and 16.4). With n = 4 seeds (SE = 8.75) and z_crit = 3.5 (two-sided
        # alpha = 4.65e-4, keeping family-wise alpha <= 1e-3), the band [557.7, 618.9] holds
        # the paper's 578 and gives power >= 0.9 against a shift
        # delta >= (3.5 + 1.2816) * 8.75 = 41.8 divisions.
        n_full = 4
        se_div = 17.5 / sqrt(n_full)
        band = (588.3 - 3.5 * se_div, 588.3 + 3.5 * se_div)
        @test band[1] <= 578 <= band[2]
        full_runs = sim_batch(;
            μ = 24.0, W = 500, H = 300, nmcs = 700, capacity = 4000, seeds = 1:n_full
        )
        @test band[1] <= mean(r -> r.divisions, full_runs) <= band[2]
        @test all(r -> 150 <= r.singles <= 300, full_runs)
        # a leader leads
        @test all(r -> r.leader_front == r.outer_front, full_runs)
    end
end
