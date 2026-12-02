# The OpenVT models as an integration test of the two CPM algorithms (D-029, D-372):
# `CheckerboardCPM` against `SequentialCPM` on the reference monolayer's growth curves and
# on the 11-chain's relaxation time, plus the growing monolayer's division on both. No
# records, no external data: every arm runs here.
#
# The rule "differs beyond the seed spread" (`Analysis.welch_test_table`): per metric, the
# Welch two-sample z of the per-seed values of two arms of independent runs, against the
# two-sided Student-t quantile at ν = n − 1 (n seeds per arm; ν is the lower bound of the
# Welch–Satterthwaite degrees of freedom, so the test is conservative) and α = 1e-3 / K
# for K metrics: a verdict (one table) raises a false alarm with probability ≤ 1e-3. This
# is the convention of `acceptance/boundary_site_proposal_tests.jl`. Agreement is
# statistical only, never bitwise (D-029).
#
# Each comparison has a positive control (SequentialCPM against SequentialCPM on disjoint
# seeds: not flagged) and a negative control (a shifted parameter: flagged). The seed
# counts give the negative controls a power of at least 0.99: measured once (2026-12-02,
# CPU), each negative control's largest |z| is about 3 times the critical value (see the
# constants).

@testsetup module OpenVTAlgorithmsSetup
include(joinpath(@__DIR__, "shared", "common.jl"))
using Statistics: std
const ALG_A = PottsModels.Analysis
const ON_DEVICE = PottsDevices.on_device()

# ── the critical value ──────────────────────────────────────────────────────────────────
# P(|T_ν| > c) as ∫_c^∞ g / ∫_0^∞ g, g(t) = (1 + t²/ν)^(−(ν+1)/2); the tail substituted
# t = c/u onto (0, 1] and both integrals by composite Simpson (n intervals)
function ttail(c, ν; n = 20_000)
    g(t) = (1 + t^2 / ν)^(-(ν + 1) / 2)
    function simpson(f)
        h = 1 / n
        return h / 3 * (
            f(0.0) + f(1.0) + 4sum(f((2i - 1) * h) for i in 1:(n ÷ 2)) +
                2sum(f(2i * h) for i in 1:(n ÷ 2 - 1))
        )
    end
    tail(c) = simpson(u -> u == 0 ? 0.0 : g(c / u) * c / u^2)
    return tail(c) / (simpson(t -> g(t)) + tail(1.0))
end
function tcrit(ν; α)
    lo, hi = 0.0, 1000.0
    for _ in 1:200
        mid = (lo + hi) / 2
        ttail(mid, ν) > α ? (lo = mid) : (hi = mid)
        hi - lo < 1.0e-9 && break
    end
    return (lo + hi) / 2
end
# one verdict: the rows beyond the seed spread, with a family false-alarm budget of 1e-3
function flagged(ref, alt)
    n = min(minimum(length, values(ref)), minimum(length, values(alt)))
    z = tcrit(n - 1; α = 1.0e-3 / length(ref))
    rows = ALG_A.welch_test_table(ref, alt; z)
    return [r.metric for r in rows if r.beyond], rows
end

# ── (a) the reference monolayer's growth curves ─────────────────────────────────────────
# α = 1 site per MCS (a cycle of A₀/α = 50 MCS instead of 775), so one cell grows to about
# 45–100 cells in 350 MCS (log₂ N 5.5–6.6), with a colony radius near 30 sites: it stays
# clear of the edge of the 128² lattice. Per-seed metrics: log₂ N at MCS 150, 250 and 350
# and the mean of volume / A_star over the live cells at MCS 350.
#
# Measured once (2026-12-02, CPU, 24 seeds per arm; K = 4, critical value 4.33):
# SequentialCPM against CheckerboardCPM max |z| 0.64 (0.76 with 96 seeds per arm), the
# positive control 0.57, the negative control α × 1.15 13.3 (log₂ N at MCS 350: 11.3).
# Standard deviations of SequentialCPM: log₂ N 0.30–0.38, volume / A_star 0.024.
const MONO_L = (128, 128)
const MONO_SAVES = [150, 250, 350]
const MONO_N = 24                            # seeds per arm
const MONO_SYS = Ref{Any}(nothing)
function mono_prob(; α = 1.0, T = Float64)
    MONO_SYS[] === nothing && (
        MONO_SYS[] = OpenVTReferenceMonolayer(; name = :alg_monolayer, lattice = MONO_L)
    )
    return PottsProblem(
        MONO_SYS[], [openvt_reference_state(; lattice = MONO_L); :α => α],
        (0, last(MONO_SAVES)); capacity = 512, seed = 1, T
    )
end
function mono_metrics(sol)
    m = Dict{String, Float64}()
    for (t, u) in zip(sol.t, sol.u)
        m["log2N@$(Int(t))"] = log2(count(>(0), Array(u.cell.volume)))
    end
    v, A = Array(sol.u[end].cell.volume), Array(sol.u[end].cell.A_star)
    live = findall(>(0), v)
    m["a_end"] = mean(Float64.(v[live]) ./ Float64.(A[live]))
    return m
end
function by_metric(ms)
    return Dict(k => [Float64(m[k]) for m in ms] for k in keys(first(ms)))
end
# one arm: `alg` on `seeds`; SequentialCPM runs one seed per thread, CheckerboardCPM uses
# the threads itself
function mono_arm(alg, seeds; α = 1.0, T = Float64, kw...)
    prob = mono_prob(; α, T)
    ms = Vector{Dict{String, Float64}}(undef, length(seeds))
    run(j) = (
        ms[j] = mono_metrics(
            solve(
                remake(prob; seed = seeds[j]), alg; saveat = MONO_SAVES,
                save_start = false, kw...
            )
        )
    )
    if alg isa SequentialCPM
        Threads.@threads for j in eachindex(seeds)
            run(j)
        end
    else
        foreach(run, eachindex(seeds))
    end
    return by_metric(ms)
end
mono_seeds(arm) = 372_000 + 1000arm .+ (1:MONO_N)

# ── (b) the 11-chain's relaxation time ──────────────────────────────────────────────────
# OpenVTChain, λ = 2, 100 MCS at A_c = 25, then the release (A_c := A); the per-run
# relaxation time is the first MCS after the release with w₁₁ ≥ 9 CD (Table S5's rule on
# one run; T(λ = 2) ≈ 155 MCS, T(λ = 3) ≈ 110 MCS).
#
# Measured once (2026-12-02, CPU, 24 seeds per arm; K = 1, critical value 3.77):
# SequentialCPM T = 152.6 ± 13.7 MCS (mean ± sd), CheckerboardCPM 155.8 ± 11.3, z = 0.9
# (0.85 with 96 seeds per arm); the positive control 0.7; the negative control λ = 3
# 111.6 ± 6.4, z = −13.3.
const CHAIN_BURNIN = 100
const CHAIN_TMAX = 700
const CHAIN_N = 24                           # seeds per arm
function chain_T(alg, seeds; λ = 2.0)
    prob = PottsProblem(
        OpenVTChain(; name = :alg_chain, λ), openvt_chain(11),
        (0, CHAIN_BURNIN + CHAIN_TMAX); seed = 1
    )
    saves = CHAIN_BURNIN:(CHAIN_BURNIN + CHAIN_TMAX)
    T = Vector{Float64}(undef, length(seeds))
    run(j) = begin
        sol = solve(
            remake(prob; seed = seeds[j]), alg; saveat = saves, save_start = false,
            callback = openvt_release(CHAIN_BURNIN)
        )
        w = [ALG_A.chain_width(Array(u.ownership)) for u in sol.u]
        tc = ALG_A.crossing_time(collect(0:CHAIN_TMAX), w, 9.0)
        T[j] = tc === nothing ? NaN : tc
    end
    if alg isa SequentialCPM
        Threads.@threads for j in eachindex(seeds)
            run(j)
        end
    else
        foreach(run, eachindex(seeds))
    end
    return Dict("T" => T)
end
chain_seeds(arm) = 373_000 + 1000arm .+ (1:CHAIN_N)
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "openvt algorithms: the t critical value" setup = [OpenVTAlgorithmsSetup] tags = [
    :pottsmodels, :core,
] begin
    @testset "openvt algorithms: the t critical value" begin
        # the quadrature against tabulated quantiles, and the normal limit
        @test isapprox(tcrit(9; α = 0.05), 2.262157; atol = 1.0e-5)
        @test isapprox(tcrit(4; α = 0.01), 4.604095; atol = 1.0e-5)
        @test isapprox(tcrit(99; α = 0.001), 3.391529; atol = 1.0e-5)
        @test isapprox(tcrit(10^6; α = 1.0e-5), 4.417173; atol = 1.0e-3)
    end
end

@testitem "openvt algorithms: CheckerboardCPM grows the reference monolayer as \
    SequentialCPM does (CPU)" setup = [OpenVTAlgorithmsSetup] tags = [
    :pottsmodels, :core,
] begin
    @testset "openvt algorithms: CheckerboardCPM grows the reference monolayer as \
        SequentialCPM does (CPU)" begin
        seq = mono_arm(SequentialCPM(), mono_seeds(1))
        cb = mono_arm(CheckerboardCPM(), mono_seeds(2))
        # non-vacuous: the colonies grow to tens of cells, and every metric varies
        @test all(x -> 5 < x < 7.5, seq["log2N@350"])
        @test all(k -> std(seq[k]) > 0, keys(seq))
        bad, rows = flagged(seq, cb)
        isempty(bad) || @info "CheckerboardCPM against SequentialCPM" rows
        @test isempty(bad)
        # positive control: SequentialCPM against itself on disjoint seeds
        @test isempty(first(flagged(seq, mono_arm(SequentialCPM(), mono_seeds(3)))))
        # negative control: α × 1.15 (a 15 % faster cycle) is flagged
        fast = mono_arm(SequentialCPM(), mono_seeds(4); α = 1.15)
        @test !isempty(first(flagged(seq, fast)))
    end
end

@testitem "openvt algorithms: CheckerboardCPM relaxes the 11-chain as SequentialCPM does \
    (CPU)" setup = [OpenVTAlgorithmsSetup] tags = [:pottsmodels, :core] begin
    @testset "openvt algorithms: CheckerboardCPM relaxes the 11-chain as SequentialCPM \
        does (CPU)" begin
        alg = SequentialCPM(; proposal = Moore(1))
        seq = chain_T(alg, chain_seeds(1))
        cb = chain_T(CheckerboardCPM(), chain_seeds(2))
        # every run relaxes within the horizon, near Table S5's T(λ = 2) = 155 MCS
        @test !any(isnan, seq["T"]) && !any(isnan, cb["T"])
        @test 120 <= mean(seq["T"]) <= 190
        bad, rows = flagged(seq, cb)
        isempty(bad) || @info "CheckerboardCPM against SequentialCPM (chain)" rows
        @test isempty(bad)
        # positive control: SequentialCPM against itself on disjoint seeds
        @test isempty(first(flagged(seq, chain_T(alg, chain_seeds(3)))))
        # negative control: λ = 3 relaxes faster (Table S5: T ≈ 110 MCS)
        @test !isempty(first(flagged(seq, chain_T(alg, chain_seeds(4); λ = 3.0))))
    end
end

@testitem "openvt algorithms: OpenVTGrowingMonolayer divides at 2A₀ and resets both \
    daughters" setup = [OpenVTAlgorithmsSetup] tags = [:pottsmodels, :core] begin
    @testset "openvt algorithms: OpenVTGrowingMonolayer divides at 2A₀ and resets both \
        daughters ($(nameof(typeof(alg))))" for alg in (SequentialCPM(), CheckerboardCPM())
        A₀ = 25.0
        for seed in 372_901:372_904
            prob = PottsProblem(
                OpenVTGrowingMonolayer(; name = :alg_growing, lattice = (40, 40)),
                openvt_monolayer_state(; lattice = (40, 40)), (0, 300); seed,
                capacity = 16
            )
            integ = init(prob, alg)
            live() = findall(>(0), Array(integ.state.cell.volume))
            before = 0.0
            while length(live()) < 2 && integ.t < 300
                before = Float64(Array(integ.state.cell.volume)[1])
                step!(integ)
            end
            v = Array(integ.state.cell.volume)
            Vt = Array(integ.state.cell.V_target)
            d = live()
            # one division, not earlier than the threshold: the mother was below 2A₀ at the
            # end of the MCS before, and the daughters share at least 2A₀ sites
            @test length(d) == 2
            @test before < 2A₀
            @test sum(v[d]) >= 2A₀
            # both daughters restart at A₀
            @test all(==(A₀), Vt[d])
            # the next MCS grows both by A₀/τ (no inhibition at β = 0)
            step!(integ)
            @test Array(integ.state.cell.V_target)[d] ≈ fill(A₀ + A₀ / 84, 2)
        end
    end
end

@testitem "openvt algorithms: CheckerboardCPM on the device grows the reference monolayer \
    as SequentialCPM does" setup = [OpenVTAlgorithmsSetup] tags = [
    :pottsmodels, :gpu_only,
] begin
    @testset "openvt algorithms: CheckerboardCPM on the device grows the reference \
        monolayer as SequentialCPM does" begin
        if ON_DEVICE
            backend = PottsDevices.device_backend()
            seq = mono_arm(SequentialCPM(), mono_seeds(1))
            dev = mono_arm(CheckerboardCPM(), mono_seeds(5); T = Float32, backend)
            @test all(k -> std(dev[k]) > 0, keys(dev))
            bad, rows = flagged(seq, dev)
            isempty(bad) || @info "CheckerboardCPM (device) against SequentialCPM" rows
            @test isempty(bad)
            # negative control on the device: α × 1.15 is flagged
            fast = mono_arm(
                CheckerboardCPM(), mono_seeds(6); α = 1.15, T = Float32, backend
            )
            @test !isempty(first(flagged(dev, fast)))
        else
            @test_skip ON_DEVICE
        end
    end
end
