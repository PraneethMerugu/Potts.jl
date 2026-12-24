# The OpenVT chain calibration API (D-148, D-372): `spring_dashpot_width`, `OpenVTChain`,
# `openvt_chain`, `openvt_release`, and the chain helpers of `Analysis` (`centroids` with
# periodic axes, `chain_centroids`, `chain_width`, `crossing_time`, `relaxation_mse`).
#
# Oracles:
#   - `spring_dashpot_width` (an eigenmode expansion) against the matrix exponential of the
#     affine bead system ẋ = rate·(M x + c), for free and pinned ends and several n; plus
#     the reference values of the OpenVT spec (§4.2.2: w(t) of the free 11-bead chain to 4
#     printed decimals, w(1) = 9, pinned w(1) ≈ 7.17).
#   - The initial chains against chains painted by hand (Morpheus placement and ids).
#   - Periodic centroids against hand-derived values and translation covariance; the chain
#     width with a naive-centroid negative control.
#   - `crossing_time` and `relaxation_mse` on synthetic curves with known answers.
#   - SMOKE: the 11-chain at λ = 2 relaxes from w ≈ 5 toward w ≈ 10 after the release;
#     negative control: without the release it stays compressed.
#
# The consortium-data checks of the former reproduction 15 (relaxation_exact.csv and the
# λ = 2 curves of other frameworks) and its FULL tier were removed by D-372.

@testsetup module OpenVTChainSetup
include(joinpath(@__DIR__, "shared", "common.jl"))
using LinearAlgebra: LinearAlgebra
const CHAIN_A = PottsModels.Analysis
const RATE = 18.2816647214633                 # k/η per T (spec 15 §4.2.2)
const REF_W = (0.1 => 6.0789, 0.5 => 7.9022, 1.0 => 9.0, 2.0 => 9.7726, 5.0 => 9.9973)
const REF_PINNED = 7.17                       # x₀ pinned, w(1)
const CHAIN_CD = 10                           # a cell diameter, in sites
const BURNIN = 100                            # MCS at A_c = 25 before the release
const REF_T = collect(0:0.1:5)                # the reference time points, in T
const T_LAMBDA2 = 155                         # T(λ = 2) in MCS (Table S5)
const ALG = SequentialCPM(; proposal = Moore(1))

# The width x_{n−1} − x_0 of n beads at x_i(0) = i/2 under ẋ = rate·(M x + c), from the
# matrix exponential of the augmented (n + 1) × (n + 1) system. Free ends: a bead feels
# only the springs it has; pinned: bead 0 does not move.
function expm_width(t, n; rate = RATE, pinned = false)
    E = zeros(n + 1, n + 1)
    for i in 1:n
        if i > 1                    # the spring to the left: −(x_i − x_{i−1} − 1)
            E[i, i] -= 1
            E[i, i - 1] += 1
            E[i, n + 1] += 1
        end
        if i < n                    # the spring to the right: x_{i+1} − x_i − 1
            E[i, i] -= 1
            E[i, i + 1] += 1
            E[i, n + 1] -= 1
        end
    end
    pinned && (E[1, :] .= 0)
    z = LinearAlgebra.exp(rate * t * E) * [collect(0:(n - 1)) ./ 2; 1.0]
    return z[n] - z[1]
end
# The expected initial chain, painted by hand
function expected_chain(n)
    L = n == 11 ? 150 : 250
    σ = zeros(Int32, L, 5)
    kinds = Symbol[]
    x0 = n == 11 ? 49 : 99                     # the first compressed column
    if n == 21
        for i in 1:5
            σ[(x0 - 50 + 10(i - 1)) .+ (0:9), :] .= length(kinds) + 1
            push!(kinds, :relaxed)
        end
    end
    for i in 1:11
        σ[(x0 + 5(i - 1)) .+ (0:4), :] .= length(kinds) + 1
        push!(kinds, :compressed)
    end
    if n == 21
        for i in 1:5
            σ[(x0 + 55 + 10(i - 1)) .+ (0:9), :] .= length(kinds) + 1
            push!(kinds, :relaxed)
        end
    end
    return σ, kinds
end
state_σ(st) = Array(only(p.second for p in st if p.first === ownership))
state_kinds(st) = collect(only(p.second for p in st if p.first === kind))
# Runs of the 11-chain at λ, one per seed, `tmax` MCS after the release: the time axis
# t = 0:tmax (MCS after the release), the widths (time × run) and the compressed cells' mean
# area at t = 0 and t = tmax
function chain_runs(λ, seeds; tmax, release = true)
    prob = PottsProblem(
        OpenVTChain(; name = :chain11, λ = Float64(λ)), openvt_chain(11),
        (0, BURNIN + tmax); seed = 0
    )
    saves = BURNIN:(BURNIN + tmax)
    ens = EnsembleProblem(
        prob;
        prob_func = (q, ctx) -> remake(q; seed = seeds[ctx.sim_id]),
        output_func = (sol, ctx) -> begin
            w = Float64[CHAIN_A.chain_width(u.ownership; CD = CHAIN_CD) for u in sol.u]
            ar = Float64[
                mean(count(==(c), u.ownership) for c in 1:11)
                    for u in (sol.u[1], sol.u[end])
            ]
            return ((w, ar), false)
        end
    )
    res = solve(
        ens, ALG; trajectories = length(seeds), saveat = saves, save_start = false,
        callback = release ? openvt_release(BURNIN) : nothing
    ).u
    W = reduce(hcat, first.(res))
    area = reduce(hcat, last.(res))
    return (; t = collect(0:tmax), W, area)
end
# the mean of the replicate-mean curve over the MCS window `r`
window(t, wbar, r) = mean(wbar[k] for k in eachindex(t) if t[k] in r)
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "openvt chain: spring_dashpot_width against the matrix exponential" setup = [
    OpenVTChainSetup,
] tags = [:pottsmodels, :core] begin
    @testset "openvt chain: spring_dashpot_width against the matrix exponential" begin
        ts = (0.0, 0.05, 0.3, 1.0, 2.5, 5.0)
        for n in (2, 3, 11, 21), pinned in (false, true), t in ts
            @test spring_dashpot_width(t; n, rate = RATE, pinned) ≈
                expm_width(t, n; pinned) atol = 1.0e-9
        end
        # another rate, and the oracle's own control: pinning changes the answer
        @test spring_dashpot_width(0.4; n = 7, rate = 3.0) ≈
            expm_width(0.4, 7; rate = 3.0) atol = 1.0e-9
        @test abs(expm_width(1.0, 11; pinned = true) - expm_width(1.0, 11)) > 1
        @test_throws ArgumentError spring_dashpot_width(1.0; n = 1)
    end
end

@testitem "openvt chain: spring_dashpot_width reference values (spec 15 §4.2.2)" setup = [
    OpenVTChainSetup,
] tags = [:pottsmodels, :core] begin
    @testset "openvt chain: spring_dashpot_width reference values (spec 15 §4.2.2)" begin
        @test abs(spring_dashpot_width(0.0; rate = RATE) - 5) <= 1.0e-12
        for (t, w) in REF_W
            @test abs(spring_dashpot_width(t; rate = RATE) - w) <= 5.0e-5
        end
        # k/η is the root of w(1) = 9, and it is the default
        @test abs(spring_dashpot_width(1.0; rate = RATE) - 9) <= 1.0e-7
        @test spring_dashpot_width(1.0) == spring_dashpot_width(1.0; rate = RATE)
        @test spring_dashpot_width(1.0; rate = RATE, n = 11) ==
            spring_dashpot_width(1.0; rate = RATE)
        # relaxed length n − 1 = 10 CD, approached monotonically from below
        ws = [spring_dashpot_width(t; rate = RATE) for t in 0:0.05:5]
        @test all(diff(ws) .> 0) && ws[end] < 10
        @test abs(spring_dashpot_width(20.0; rate = RATE) - 10) < 1.0e-6
        # one end pinned
        wp = spring_dashpot_width(1.0; rate = RATE, pinned = true)
        @test abs(wp - REF_PINNED) <= 5.0e-3
        @test abs(wp - 9) > 1
    end
end

@testitem "openvt chain: OpenVTChain (Table S1, periodic strip, Moore(1))" setup = [
    OpenVTChainSetup,
] tags = [:pottsmodels, :core] begin
    @testset "openvt chain: OpenVTChain (Table S1, periodic strip, Moore(1))" begin
        for (n, L) in ((11, 150), (21, 250))
            sys = OpenVTChain(; name = Symbol(:chain_m, n), lattice = (L, 5))
            lat = PottsDynamics.lattice(sys)
            @test lat.dims == (L, 5)
            @test PottsDynamics.isperiodic(lat, 1) && PottsDynamics.isperiodic(lat, 2)
            prob = PottsProblem(sys, openvt_chain(n), (0, 1); seed = 1)
            par(x) = getp(prob, x)(prob)
            @test (par(:λ), par(:T), par(:A), par(:A_c)) == (2.0, 20.0, 50.0, 25.0)
            # kinds medium, compressed, relaxed: J_cc = 20, J_cm = 10 (Table S1)
            @test par(:J) == [0.0 10.0 10.0; 10.0 20.0 20.0; 10.0 20.0 20.0]
        end
        for λ in (1, 2, 3, 5)
            sys = OpenVTChain(; name = Symbol(:chain_l, λ), λ = Float64(λ))
            prob = PottsProblem(sys, openvt_chain(11), (0, 1); seed = 1)
            @test getp(prob, :λ)(prob) == λ
        end
        @test PottsDynamics.lattice(OpenVTChain(; name = :default)).dims == (150, 5)
    end
end

@testitem "openvt chain: initial chains (Morpheus placement and ids)" setup = [
    OpenVTChainSetup,
] tags = [:pottsmodels, :core] begin
    @testset "openvt chain: initial chains (Morpheus placement and ids)" begin
        for n in (11, 21)
            st = openvt_chain(n)
            σ, kinds = state_σ(st), state_kinds(st)
            eσ, ek = expected_chain(n)
            @test σ == eσ
            @test kinds == ek
            # an independent statement of the columns (1-based)
            cols(c) = unique(i[1] for i in findall(==(c), σ))
            if n == 11
                @test cols(1) == 49:53 && cols(11) == 99:103
            else
                @test cols(1) == 49:58 && cols(5) == 89:98 && cols(6) == 99:103 &&
                    cols(16) == 149:153 && cols(17) == 154:163 && cols(21) == 194:203
            end
            # every cell spans the strip; compressed 25 sites, relaxed 50
            @test all(c -> all(any(==(c), view(σ, :, y)) for y in 1:5), 1:n)
            @test all(c -> count(==(c), σ) == (kinds[c] === :compressed ? 25 : 50), 1:n)
            @test CHAIN_A.chain_width(σ) == (n == 11 ? 5.0 : 14.5)
            xs = CHAIN_A.chain_centroids(σ)
            @test issorted(xs)
            n == 21 && @test CHAIN_A.chain_width(σ, 6:16) == 5.0
        end
        @test_throws ArgumentError openvt_chain(12)
    end
end

@testitem "openvt chain: the release switches A_c at the end of MCS `at`" setup = [
    OpenVTChainSetup,
] tags = [:pottsmodels, :core] begin
    @testset "openvt chain: the release switches A_c at the end of MCS `at`" begin
        prob = PottsProblem(
            OpenVTChain(; name = :rel), openvt_chain(11), (0, 102); seed = 7
        )
        integ = init(
            prob, ALG; callback = openvt_release(BURNIN), saveat = [99, 100, 101],
            save_start = false
        )
        while integ.t < 99
            step!(integ)
        end
        @test integ.t == 99 && integ.ps[:A_c] == 25.0
        σ99 = copy(current_state(integ).ownership)
        step!(integ)
        @test integ.t == 100 && integ.ps[:A_c] == 50.0 && integ.ps[:A] == 50.0
        # the callback changes the parameter only: the t = 0 state is the burn-in's end
        σ100 = copy(current_state(integ).ownership)
        step!(integ)
        @test integ.ps[:A_c] == 50.0
        @test integ.saved_t == [99, 100, 101]
        @test integ.saved_u[1].ownership == σ99 && integ.saved_u[2].ownership == σ100
        # a different release time moves the switch
        integ2 = init(prob, ALG; callback = openvt_release(3))
        step!(integ2)
        step!(integ2)
        @test integ2.ps[:A_c] == 25.0
        step!(integ2)
        @test integ2.t == 3 && integ2.ps[:A_c] == 50.0
        # without the callback A_c stays 25
        integ3 = init(prob, ALG)
        for _ in 1:5
            step!(integ3)
        end
        @test integ3.ps[:A_c] == 25.0
    end
end

@testitem "openvt chain: Analysis.centroids with periodic axes" setup = [
    OpenVTChainSetup,
] tags = [:pottsmodels, :core] begin
    @testset "openvt chain: Analysis.centroids with periodic axes" begin
        σ = zeros(Int, 10, 4)
        σ[[9, 10, 1, 2], 1:4] .= 1          # straddles the x seam
        σ[4:5, [4, 1]] .= 2                 # straddles the y seam
        σ[6:7, 2:3] .= 3                    # interior
        σ[3, 2] = 5                         # id 4 owns no site
        c = CHAIN_A.centroids(σ; periodic = (true, true))
        @test c[1][1] == 10.5               # sites 9, 10, 11, 12 ≡ 9, 10, 1, 2
        @test c[2] == (4.5, 4.5)            # rows 4, 5 ≡ 4, 1
        @test c[3] == (6.5, 2.5)
        @test all(isnan, c[4])
        @test c[5] == (3.0, 2.0)
        cx = CHAIN_A.centroids(σ; periodic = (true, false))
        @test cx[1] == (10.5, 2.5) && cx[2] == (4.5, 2.5) && cx[3] == (6.5, 2.5)
        # the default (and periodic = false) keep the plain mean of indices
        c0 = CHAIN_A.centroids(σ)
        @test c0[1] == (5.5, 2.5) && c0[2] == (4.5, 2.5)
        @test isequal(CHAIN_A.centroids(σ; periodic = (false, false)), c0)
        # the scalar form applies to every axis
        @test isequal(CHAIN_A.centroids(σ; periodic = true), c)
        # wrapped into [1, n + 1): a cell at x ∈ {10, 1} is at 10.5, not 0.5
        τ = zeros(Int, 10, 1)
        τ[[10, 1]] .= 1
        @test CHAIN_A.centroids(τ; periodic = (true, false))[1] == (10.5, 1.0)
        # translation covariance on the periodic axis
        for s in 0:9
            cs = CHAIN_A.centroids(circshift(σ, (s, 0)); periodic = (true, true))
            @test all(mod(cs[k][1] - c[k][1] - s, 10) == 0 for k in (1, 2, 3, 5))
        end
    end
end

@testitem "openvt chain: chain_centroids and chain_width across the periodic seam" setup = [
    OpenVTChainSetup,
] tags = [:pottsmodels, :core] begin
    @testset "openvt chain: chain_centroids and chain_width across the periodic seam" begin
        σA = zeros(Int, 30, 5)
        σA[5:9, :] .= 1
        σA[10:14, :] .= 2
        σA[15:24, :] .= 3
        xa = CHAIN_A.chain_centroids(σA)
        @test xa == [7.0, 12.0, 19.5]
        @test CHAIN_A.chain_width(σA) == 1.25
        @test CHAIN_A.chain_width(σA; CD = 1) == 12.5
        @test CHAIN_A.chain_width(σA, 1:2) == 0.5
        # the chain shifted by 20 crosses the seam: cell 2 straddles it, cell 3 is past it
        σB = circshift(σA, (20, 0))
        @test σB[30, 1] == 2 && σB[1, 1] == 2 && σB[10, 1] == 3
        @test CHAIN_A.chain_centroids(σB) == [27.0, 32.0, 39.5]
        @test CHAIN_A.chain_width(σB) == 1.25
        # negative control: the naive (wrapped) centroids get the width wrong here
        naive = [c[1] for c in CHAIN_A.centroids(σB; periodic = (true, true))]
        @test naive == [27.0, 2.0, 9.5]
        @test (maximum(naive) - minimum(naive)) / 10 == 2.5
        # every shift: same width, the leftmost cell in [1, 31), chain order kept
        for s in 0:29
            xs = CHAIN_A.chain_centroids(circshift(σA, (s, 0)))
            @test xs .- xs[1] == xa .- xa[1]
            @test 1 <= xs[1] < 31
            @test CHAIN_A.chain_width(circshift(σA, (s, 0))) == 1.25
        end
        # the 11-chain anywhere on its strip
        σ11 = state_σ(openvt_chain(11))
        for s in (0, 50, 75, 100, 120, 149)
            @test CHAIN_A.chain_width(circshift(σ11, (s, 0))) == 5.0
        end
        # a stretched chain spanning most of the lattice: the largest gap still marks the
        # ends
        σC = zeros(Int, 40, 2)
        for c in 1:6                       # 4 sites per cell, 2 medium between
            σC[mod1.((6c - 5 + 30):(6c - 2 + 30), 40), :] .= c
        end
        @test CHAIN_A.chain_width(σC; CD = 1) == 30.0
        # refusals: an id that owns no site, an empty cell range
        σD = copy(σA)
        σD[σD .== 2] .= 0
        @test_throws ArgumentError CHAIN_A.chain_centroids(σD)
        @test_throws ArgumentError CHAIN_A.chain_width(σA, 1:0)
    end
end

@testitem "openvt chain: crossing_time and relaxation_mse" setup = [
    OpenVTChainSetup,
] tags = [:pottsmodels, :core] begin
    @testset "openvt chain: crossing_time and relaxation_mse" begin
        t = collect(0:5)
        w = [5.0, 7.0, 8.99, 9.0, 8.5, 9.5]
        # ≥, and the first crossing
        @test CHAIN_A.crossing_time(t, w) == 3
        @test CHAIN_A.crossing_time(t, w, 8.0) == 2
        # returns t, not the index
        @test CHAIN_A.crossing_time(t .+ 100, w) == 103
        @test CHAIN_A.crossing_time(t, fill(8.999, 6)) === nothing
        # the reference sampled every MCS with T = 155 crosses at MCS 155 (w = 9 there up to
        # rounding, so 156 is allowed)
        tt = collect(0:775)
        @test CHAIN_A.crossing_time(tt, [spring_dashpot_width(x / 155) for x in tt]) in
            (155, 156)

        rw = 5 .+ REF_T
        w = 5 .+ tt ./ 155
        @test CHAIN_A.relaxation_mse(tt, w, 155, REF_T, rw) <= 1.0e-24
        # a constant shift d gives MSE d²
        @test abs(CHAIN_A.relaxation_mse(tt, w .+ 0.1, 155, REF_T, rw) - 0.01) <= 1.0e-12
        # T scales time: w sampled at t = 0:1550 with T = 310 is the same curve
        t2 = collect(0:1550)
        @test CHAIN_A.relaxation_mse(t2, 5 .+ t2 ./ 310, 310, REF_T, rw) <= 1.0e-24
        # linear interpolation between coarse samples: s² on knots h = 0.3125 against s² at
        # the reference points; the interpolation error at s ∈ [a, a + h] is
        # (s − a)(a + h − s)
        h = 0.3125
        tk = collect(0:50:800)                     # T = 160, s = t / T = 0:h:5
        wk = (tk ./ 160) .^ 2
        expect = mean(
            ((s - h * fld(s + 1.0e-12, h)) * (h * fld(s + 1.0e-12, h) + h - s))^2
                for s in REF_T
        )
        @test abs(CHAIN_A.relaxation_mse(tk, wk, 160, REF_T, REF_T .^ 2) - expect) <=
            1.0e-12
        @test expect > 1.0e-5                       # the case is not trivial
        # the run must cover 0 … 5 T
        @test_throws ArgumentError CHAIN_A.relaxation_mse(
            collect(0:700), 5 .+ (0:700) ./ 155, 155, REF_T, rw
        )
    end
end

@testitem "openvt chain: the 11-chain relaxes after the release (λ = 2, 4 seeds)" setup = [
    OpenVTChainSetup,
] tags = [:pottsmodels, :core] begin
    @testset "openvt chain: the 11-chain relaxes after the release (λ = 2, 4 seeds)" begin
        seeds = 372_101:372_104
        run = chain_runs(2, seeds; tmax = 5T_LAMBDA2)
        wbar = vec(mean(run.W; dims = 2))
        @test !any(isnan, run.W)
        # t = 0 is the compressed chain: w ≈ 5, area ≈ 25
        @test 4.7 <= wbar[1] <= 5.3
        @test all(a -> 23 <= a <= 27, run.area[1, :])
        # the mean rises monotonically over windows from ≈ 5 toward ≈ 10
        windows = (0:4, 35:45, 75:85, 150:160, 300:320, 700:775)
        wv = [window(run.t, wbar, r) for r in windows]
        @test all(diff(wv) .> 0)
        @test 7.5 <= wv[4] <= 9.8
        @test 9.5 <= wv[end] <= 10.3
        # the cells are relaxed at the end: area near A = 50
        @test all(a -> 45 <= a <= 53, run.area[2, :])
        # every run relaxes, not only the mean
        @test all(j -> run.W[end, j] > 8.5, eachindex(seeds))
        # negative control: no release, no relaxation
        ctl = chain_runs(2, seeds; tmax = T_LAMBDA2, release = false)
        @test window(ctl.t, vec(mean(ctl.W; dims = 2)), 150:155) < 6.0
    end
end
