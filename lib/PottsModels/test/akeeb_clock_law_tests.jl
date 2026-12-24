# Akeeb initial clock law (D-397). The model's `clock` default draws each follower's clock
# from the problem's counter RNG: with probability `pp` a value uniform on 0:74, otherwise
# −1 (no division). Leaders get −1. This file checks that law from `u0` alone (no sweeps),
# over seeds 1:40 at the published size 500 × 300 (about 46,800 followers):
#
#   - the clocked fraction of followers: TOST against `pp`, margin 0.01, α = 1e-3 (the
#     standard error is about 0.0023, so the power is above 0.99);
#   - the clock values given a clock: χ² goodness of fit to uniform 0:74, α = 1e-3;
#   - leaders all −1, every clock −1 or an integer in 0:74 (exact);
#   - `pp = 0` and `pp = 1` (exact);
#   - the clocks of neighboring ids are uncorrelated: |r| < 4/√n;
#   - negative control: `pp = 0.45` fails the TOST against 0.5.

@testsetup module AkeebClockLawSetup
include(joinpath(@__DIR__, "shared", "common.jl"))
using Test, PottsDynamics, PottsModels
# no Statistics dependency in this test environment
law_mean(x) = sum(x) / length(x)
function law_cor(a, b)
    ma, mb = law_mean(a), law_mean(b)
    return sum((a .- ma) .* (b .- mb)) / sqrt(sum(abs2, a .- ma) * sum(abs2, b .- mb))
end
# one-sided normal quantile at 1e-3
const LAW_Z = 3.090232306167813
# Wilson–Hilferty upper quantile of χ²_k at tail α (z the normal quantile at α)
law_chi2_bound(k; z = LAW_Z) = k * (1 - 2 / (9k) + z * sqrt(2 / (9k)))^3
"""
TOST of a proportion: `x` successes in `n` against `p0` with margin `δ`. Both one-sided
z statistics must reach `LAW_Z` (α = 1e-3 each).
"""
function law_tost(x, n, p0, δ)
    p = x / n
    se = sqrt(p * (1 - p) / n)
    z = min((p - (p0 - δ)) / se, ((p0 + δ) - p) / se)
    return (; pass = z >= LAW_Z, p, se, z)
end
# kinds and clocks of the live cells of one built problem (cells in id order)
function law_clocks(seed, pp; lattice = (500, 300))
    op = akeeb_state(; lattice, seed)
    kinds = op[2].second
    sys = AkeebInvasion(; name = :akeeb, lattice)
    u = PottsProblem(sys, [op; :pp => pp], (0, 1); seed).u0
    return kinds, Array(u.cell.clock)[eachindex(kinds)]
end
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "Akeeb clock law: fraction, values, leaders, neighbors (D-397)" setup = [
    AkeebClockLawSetup,
] tags = [
    :pottsmodels, :core,
] begin
    @testset "Akeeb clock law: fraction, values, leaders, neighbors (D-397)" begin
        followers = Float64[]              # every follower's clock, seeds 1:40
        pairs_a, pairs_b = Float64[], Float64[]
        for seed in 1:40
            kinds, cl = law_clocks(seed, 0.5)
            @test all(i -> kinds[i] !== :leader || cl[i] == -1.0, eachindex(kinds))
            @test all(c -> c == -1.0 || (isinteger(c) && 0 <= c <= 74), cl)
            f = [cl[i] for i in eachindex(kinds) if kinds[i] === :follower]
            append!(followers, f)
            append!(pairs_a, f[1:(end - 1)])
            append!(pairs_b, f[2:end])
        end
        n = length(followers)
        @test n > 40_000
        clocked = filter(>=(0), followers)
        t = law_tost(length(clocked), n, 0.5, 0.01)
        @test t.pass
        t.pass || @info "Akeeb clock law: clocked fraction" t.p t.se t.z
        h = zeros(Int, 75)
        foreach(c -> h[Int(c) + 1] += 1, clocked)
        e = length(clocked) / 75
        chi = sum(c -> (c - e)^2 / e, h)
        @test chi <= law_chi2_bound(74)
        chi <= law_chi2_bound(74) ||
            @info "Akeeb clock law: χ² over 0:74" chi bound = law_chi2_bound(74)
        # neighboring follower ids: whether clocked, and the clock itself
        r_on = law_cor(pairs_a .>= 0, pairs_b .>= 0)
        r_val = law_cor(pairs_a, pairs_b)
        m = length(pairs_a)
        @test abs(r_on) < 4 / sqrt(m) && abs(r_val) < 4 / sqrt(m)
        # negative control: pp = 0.45 fails the same TOST against 0.5
        x = 0
        nc = 0
        for seed in 1:40
            kinds, cl = law_clocks(seed, 0.45)
            f = [cl[i] for i in eachindex(kinds) if kinds[i] === :follower]
            x += count(>=(0), f)
            nc += length(f)
        end
        @test !law_tost(x, nc, 0.5, 0.01).pass
    end
    @testset "Akeeb clock law: pp = 0 and pp = 1 (exact)" begin
        for seed in 1:4
            kinds, cl = law_clocks(seed, 0.0; lattice = (99, 60))
            @test all(==(-1.0), cl)
            kinds, cl = law_clocks(seed, 1.0; lattice = (99, 60))
            @test all(i -> (kinds[i] === :leader) == (cl[i] == -1.0), eachindex(kinds))
            @test all(c -> c == -1.0 || (isinteger(c) && 0 <= c <= 74), cl)
        end
    end
end
