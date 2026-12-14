# Proposal laws (D-358): the unlike-neighbor proposal, the Metropolis-Hastings acceptance
# and `attempts` copy attempts per site. The oracles are exact laws: the finite-time law of
# the stated dynamics (oracle_core.jl, and a lumped chain on a complete graph) and the
# Boltzmann law that a Hastings chain must reach. Plain Metropolis with a neighbor-copy
# proposal is the negative control: it must miss the Boltzmann law by a clear margin.

@testsetup module CP_laws
using Test, CorePotts, StaticArrays, Statistics, Random, LinearAlgebra
using CorePotts: contact_delta, volume_delta
using SciMLBase: SciMLBase, ReturnCode, remake
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "devices.jl"))
include("shared/gg_model.jl")
include("oracle_core.jl")

const LAW_R = 40_000
const LAW_VN = [(1, 0), (-1, 0), (0, 1), (0, -1)]
const LAW_MOORE = [(a, b) for a in -1:1 for b in -1:1 if (a, b) != (0, 0)]
const LAW_JK = [0.0 6 8; 6 2 10; 8 10 3]                 # medium, kind 1, kind 2
const LAW_P = (; J = SMatrix{3, 3}(LAW_JK), λ = 1.0, V0 = 2.0, T = 4.0)

"""Counts of `key(u)` over the end states `u` of `R` separately seeded solves."""
function sample(key, ::Type{K}, prob, alg; R = LAW_R, kw...) where {K}
    counts = Dict{K, Int}()
    for seed in 1:R
        u = solve(remake(prob; seed), alg; save_start = false, kw...).u[end]
        k = key(u)
        counts[k] = get(counts, k, 0) + 1
    end
    return counts
end
ownership_key(u) = vec(Int8.(Array(u.ownership)))

"""A copy may not take the last site of a cell (no cell vanishes)."""
keep_cells(st, p, prop, ctx) = prop.old == 0 || st.cell.volume[prop.old] > 1

# The complete graph: on a 3×3 periodic lattice, Moore(1) links each site to the 8 others.
# With 3 cells and no medium, the volume vector V is then a Markov chain of its own (the
# sites are exchangeable): 28 states (Σ V = 9, V ≥ 1). H(V) = Σ_{c<d} J_cd V_c V_d +
# λ Σ (V_c - V0)², and the Boltzmann law of V is multinomial(9; V) · exp(-H(V)/T).
const CG_JK = [0.0 1 1; 1 1 2; 1 2 1]
const CG_KINDS = (1, 2, 1)
const CG_P = (; J = SMatrix{3, 3}(CG_JK), λ = 1.0, V0 = 3.0, T = 4.0)
const CG_STATES = [(a, b, 9 - a - b) for a in 1:7 for b in 1:(8 - a)]
const CG_INDEX = Dict(V => i for (i, V) in enumerate(CG_STATES))
const CG_SIGMA0 = Int32[1 1 2; 1 2 2; 3 3 3]
cg_J(c, d) = CG_JK[CG_KINDS[c] + 1, CG_KINDS[d] + 1]
function cg_H(V)
    h = sum(cg_J(c, d) * V[c] * V[d] for c in 1:3 for d in (c + 1):3)
    return h + CG_P.λ * sum(v -> (v - CG_P.V0)^2, V)
end
function cg_boltzmann()
    w = [exp(-cg_H(V) / CG_P.T) / prod(factorial, V) for V in CG_STATES]
    return Dict(zip(CG_STATES, w ./ sum(w)))
end

"""
One attempt of the lumped chain: the target uniform over the 9 sites, the source uniform
over its 8 neighbors (`:uniform`) or over its neighbors in other cells (`:unlike`), then the
constraint and the acceptance (with the Hastings ratio when `hastings`).
"""
function cg_attempt(law, hastings)
    n = length(CG_STATES)
    P = zeros(n, n)
    for (i, V) in enumerate(CG_STATES), a in 1:3, b in 1:3
        (a == b || V[a] == 1) && continue
        q = V[a] / 9 * (law === :uniform ? V[b] / 8 : V[b] / (9 - V[a]))
        V′ = ntuple(c -> V[c] - (c == a) + (c == b), 3)
        na, nb = V[a] - 1, V[b]                       # neighbors of the target in a, b
        R = law === :uniform ? na / nb : na * (8 - na) / (nb * (8 - nb))
        x = exp(-(cg_H(V′) - cg_H(V)) / CG_P.T)
        P[i, CG_INDEX[V′]] += q * min(1, hastings ? R * x : x)
    end
    for i in 1:n
        P[i, i] = 1 - sum(P[i, :])
    end
    return P
end
function cg_stationary(P)
    n = size(P, 1)
    π = [P' - I; ones(1, n)] \ [zeros(n); 1]
    return Dict(zip(CG_STATES, π))
end
"""The law of V after `steps` attempts from the initial state."""
function cg_law(P, steps)
    d = zeros(1, length(CG_STATES))
    d[CG_INDEX[(3, 3, 3)]] = 1
    d = d * P^steps
    return Dict(zip(CG_STATES, vec(d)))
end
cg_key(u) = (v = Array(u.cell.volume); (Int(v[1]), Int(v[2]), Int(v[3])))
function cg_problem(tspan; p = CG_P)
    f = CPMFunction(gg_delta_H; temperature = gg_temperature, constraint = keep_cells)
    return PottsProblem(
        f, initial_state(CG_SIGMA0, collect(CG_KINDS)),
        Lattice((3, 3); boundary = Periodic()), tspan, p;
        proposal = UnlikeNeighbor(Moore(1)), contact = Moore(1)
    )
end

# The 4×4 periodic VonNeumann(1) torus with 2 cells (no medium) and the targets
# V0 = (12, 4): its Boltzmann law is exact by enumeration of the 2^16 states. The
# statistic is the joint law of (V1, |B|), B the sites with a neighbor in the other cell:
# the sites that `skip_interior` samples.
const VN_L = 4
const VN_P = (; J12 = 1.0, λ = 0.5, V0 = SVector(12.0, 4.0), T = 2.0)
vn_lin(x, y) = mod1(x, VN_L) + (mod1(y, VN_L) - 1) * VN_L
const VN_NB = [
    [vn_lin(mod1(i, VN_L) + o[1], cld(i, VN_L) + o[2]) for o in LAW_VN] for i in 1:(VN_L^2)
]
vn_boundary(σ) = count(i -> any(j -> σ[j] != σ[i], VN_NB[i]), eachindex(σ))
function vn_H(σ)
    bonds = sum(σ[i] != σ[j] for i in eachindex(σ) for j in VN_NB[i]) / 2
    V1 = count(==(1), σ)
    return VN_P.J12 * bonds + VN_P.λ * ((V1 - VN_P.V0[1])^2 + (16 - V1 - VN_P.V0[2])^2)
end
function vn_boltzmann()
    out = Dict{Tuple{Int, Int}, Float64}()
    σ = zeros(Int, 16)
    for c in 1:(2^16 - 2)                      # both cells present
        for i in 1:16
            σ[i] = ((c >> (i - 1)) & 1) + 1
        end
        k = (count(==(1), σ), vn_boundary(σ))
        out[k] = get(out, k, 0.0) + exp(-vn_H(σ) / VN_P.T)
    end
    Z = sum(values(out))
    return Dict(k => w / Z for (k, w) in out)
end
function vn_delta_H(st, p, prop, ctx)
    E(v, c) = p.λ * (v - p.V0[c])^2
    return contact_delta(st.ownership, ctx, prop, (a, b) -> p.J12) +
        volume_delta(st.cell.volume, prop, E)
end
vn_key(u) = (σ = Array(u.ownership); (count(==(1), σ), vn_boundary(vec(σ))))
function vn_problem(tspan; proposal = UnlikeNeighbor(VonNeumann(1)))
    σ0 = Int32[i in (6, 7, 10, 11) ? 2 : 1 for i in 1:16]
    f = CPMFunction(
        vn_delta_H; temperature = (st, p, prop, ctx) -> p.T, constraint = keep_cells
    )
    return PottsProblem(
        f, initial_state(reshape(σ0, VN_L, VN_L), [1, 1]),
        Lattice((VN_L, VN_L); boundary = Periodic()), tspan, VN_P;
        proposal, contact = VonNeumann(1)
    )
end

include("shared/export_all.jl")
end

@testitem "MetropolisHastings and UnlikeNeighbor: values and errors" setup = [
    CP_laws,
] tags = [
    :corepotts,
] begin
    law = MetropolisHastings()
    acc(dH, T, u, R) = CorePotts.accept(law, dH, T, u, R)
    # T > 0: u < R · exp(-ΔH/T)
    @test acc(1.0, 2.0, 0.5, 1.0) == (0.5 < exp(-0.5))
    @test acc(1.0, 2.0, 0.7, 2.0) && !acc(1.0, 2.0, 0.7, 1.0)
    @test !acc(-5.0, 2.0, 0.0, 0.0)                       # R = 0 refuses every copy
    # T = 0: downhill when R > 0, a tie with probability min(R, 1)/2, uphill never
    @test acc(-1.0, 0.0, 0.99, 0.1) && !acc(-1.0, 0.0, 0.0, 0.0)
    @test acc(0.0, 0.0, 0.2, 0.5) && !acc(0.0, 0.0, 0.3, 0.5)
    # a tie with R > 1 is accepted with probability ½, not R/2
    @test acc(0.0, 0.0, 0.4, 4.0) && !acc(0.0, 0.0, 0.9, 4.0)
    @test !acc(1.0, 0.0, 0.0, 10.0)
    # with R = 1 it is Metropolis
    for dH in (-1.0, 0.0, 0.5), u in (0.1, 0.6)
        @test acc(dH, 1.0, u, 1.0) == CorePotts.accept(Metropolis(), dH, 1.0, u)
    end
    @test MetropolisHastings(; offset = 2.0).offset == 2.0
    @test UnlikeNeighbor(Moore(1)).relation == Moore(1)
    @test_throws ArgumentError UnlikeNeighbor(3)
    @test_throws ArgumentError CPMFunction(
        gg_delta_H; temperature = gg_temperature, attempts = 0
    )
    s = sprint(show, SequentialCPM(; proposal = UnlikeNeighbor(Moore(1))))
    @test occursin("proposal = UnlikeNeighbor(", s)
end

@testitem "proposal laws: exact kinetics on Closed 3x2 and Periodic 3x3" setup = [
    CP_laws,
] tags = [
    :corepotts, :oracle,
] begin
    # the stated dynamics, attempt by attempt, against the exact transition oracle
    σ0 = Int8[1, 1, 0, 2, 2, 0]
    lat = Lattice((3, 2); boundary = Closed())
    prob = PottsProblem(
        GG, initial_state(reshape(Int32.(σ0), 3, 2), [1, 2]), lat, (0, 2), LAW_P;
        proposal = UnlikeNeighbor(VonNeumann(1)), contact = Moore(1)
    )
    l = init(prob, CheckerboardCPM()).cache.layout
    @test CorePotts.nblocks(l) == 1 && CorePotts.boxsize(l) == 1 && l.k^2 == 64
    for hastings in (false, true)
        tiny = Oracle.Tiny(
            (3, 2), LAW_VN, LAW_MOORE, [1, 2], LAW_JK, 1.0, 2.0, 4.0, false, 0.0,
            :unlike, hastings
        )
        acceptance = hastings ? MetropolisHastings() : Metropolis()
        for (alg, step) in (
                (SequentialCPM(; acceptance), Oracle.sequential_mcs),
                (SequentialCPM(; acceptance, skip_interior = true), Oracle.sequential_mcs),
                (CheckerboardCPM(; acceptance), (m, d) -> Oracle.block_mcs(m, d, 64)),
            )
            ex = Oracle.exact(tiny, σ0, 2, step)
            counts = sample(ownership_key, Vector{Int8}, prob, alg)
            d, noise = Oracle.tv(ex, counts, LAW_R)
            z = Oracle.chi2_z(ex, counts, LAW_R)
            @info "unlike-law kinetics, Closed 3x2" alg tv = d expected_tv = noise z
            @test z < 4.5
            @test d < 2noise
        end
    end

    # multi-site sub-regions of the checkerboard
    p_σ0 = Int8[1, 1, 0, 2, 2, 0, 0, 0, 0]
    p_tiny = Oracle.Tiny(
        (3, 3), LAW_VN, LAW_VN, [1, 2], LAW_JK, 1.0, 2.0, 4.0, true, 0.0, :unlike, true
    )
    p_prob = PottsProblem(
        GG, initial_state(reshape(Int32.(p_σ0), 3, 3), [1, 2]),
        Lattice((3, 3); boundary = Periodic()), (0, 1), LAW_P;
        proposal = UnlikeNeighbor(VonNeumann(1)), contact = VonNeumann(1)
    )
    cb = CheckerboardCPM(; acceptance = MetropolisHastings())
    k = init(p_prob, cb).cache.layout.k
    ex = Oracle.exact(p_tiny, p_σ0, 1, (m, d) -> Oracle.layout_mcs(m, d, k))
    counts = sample(ownership_key, Vector{Int8}, p_prob, cb)
    d, noise = Oracle.tv(ex, counts, LAW_R)
    @test Oracle.chi2_z(ex, counts, LAW_R) < 4.5
    @test d < 2noise
end

@testitem "proposal laws: exact kinetics with a frozen site on Closed 3x3" setup = [
    CP_laws,
] tags = [
    :corepotts, :oracle,
] begin
    # The frozen center (cell 2) is never a target, a source or an unlike neighbor: it
    # changes the neighbor counts m, n_a and n_b of the ratio at four of the eight targets
    σ0 = Int8[1, 1, 0, 2, 2, 0, 0, 0, 0]
    frozen = falses(3, 3)
    frozen[2, 2] = true
    prob = PottsProblem(
        GG, initial_state(reshape(Int32.(σ0), 3, 3), [1, 2]),
        Lattice((3, 3); boundary = Closed()), (0, 1), LAW_P;
        proposal = UnlikeNeighbor(VonNeumann(1)), contact = Moore(1), frozen
    )
    l = init(prob, CheckerboardCPM()).cache.layout
    @test CorePotts.nblocks(l) == 1 && CorePotts.boxsize(l) == 1
    P = l.k^2
    for hastings in (false, true)
        tiny = Oracle.Tiny(
            (3, 3), LAW_VN, LAW_MOORE, [1, 2], LAW_JK, 1.0, 2.0, 4.0, false, 0.0,
            :unlike, hastings, [5]
        )
        acceptance = hastings ? MetropolisHastings() : Metropolis()
        for (alg, step) in (
                (SequentialCPM(; acceptance), Oracle.sequential_mcs),
                (SequentialCPM(; acceptance, skip_interior = true), Oracle.sequential_mcs),
                (CheckerboardCPM(; acceptance), (m, d) -> Oracle.block_mcs(m, d, P)),
            )
            ex = Oracle.exact(tiny, σ0, 1, step)
            counts = sample(ownership_key, Vector{Int8}, prob, alg)
            @test all(σ -> σ[5] == 2, keys(counts))
            d, noise = Oracle.tv(ex, counts, LAW_R)
            z = Oracle.chi2_z(ex, counts, LAW_R)
            @info "unlike-law kinetics, frozen site, Closed 3x3" alg tv = d expected_tv =
                noise z
            @test z < 4.5
            @test d < 2noise
        end
    end
end

@testitem "proposal laws: the Hastings chains reach the Boltzmann law (complete \
    graph)" setup = [
    CP_laws,
] tags = [
    :corepotts, :oracle,
] begin
    boltz = cg_boltzmann()
    # the oracle itself: the Hastings chains keep the Boltzmann law, plain Metropolis
    # does not
    tvd(a, b) = sum(abs(a[k] - b[k]) for k in keys(a)) / 2
    for law in (:unlike, :uniform)
        @test tvd(cg_stationary(cg_attempt(law, true)), boltz) < 1.0e-10
        @test tvd(cg_stationary(cg_attempt(law, false)), boltz) > 0.1
    end

    prob = cg_problem((0, 30))
    mh = MetropolisHastings()
    for (alg, label) in (
            (SequentialCPM(; acceptance = mh), "Sequential, unlike"),
            (SequentialCPM(; acceptance = mh, proposal = Moore(1)), "Sequential, uniform"),
            (CheckerboardCPM(; acceptance = mh, parts = 2), "Checkerboard, unlike"),
            (
                CheckerboardCPM(; acceptance = mh, parts = 2, proposal = Moore(1)),
                "Checkerboard, uniform",
            ),
        )
        counts = sample(cg_key, NTuple{3, Int}, prob, alg)
        d, noise = Oracle.tv(boltz, counts, LAW_R)
        z = Oracle.chi2_z(boltz, counts, LAW_R)
        @info "Metropolis-Hastings against Boltzmann" label tv = d expected_tv = noise z
        @test z < 4.5
        @test d < 2noise
    end
end

@testitem "proposal laws: plain Metropolis misses the Boltzmann law (negative \
    control)" setup = [
    CP_laws,
] tags = [
    :corepotts, :oracle,
] begin
    boltz = cg_boltzmann()
    prob = cg_problem((0, 30))
    for law in (:unlike, :uniform)
        alg = SequentialCPM(; proposal = law === :unlike ? nothing : Moore(1))
        counts = sample(cg_key, NTuple{3, Int}, prob, alg)
        own = cg_stationary(cg_attempt(law, false))
        d, noise = Oracle.tv(boltz, counts, LAW_R)
        z = Oracle.chi2_z(boltz, counts, LAW_R)
        @info "plain Metropolis against Boltzmann" law tv = d expected_tv = noise z
        @test z > 4.5
        @test d > 10noise
        # the same runs do follow their own (non-Boltzmann) stationary law
        @test Oracle.chi2_z(own, counts, LAW_R) < 4.5
    end
end

@testitem "proposal laws: skip_interior with Hastings reaches the Boltzmann law \
    (torus)" setup = [
    CP_laws,
] tags = [
    :corepotts, :oracle,
] begin
    # no proposal-count correction under skip_interior: its skipped picks are counted
    # (D-358)
    boltz = vn_boltzmann()
    prob = vn_problem((0, 50))
    mh = MetropolisHastings()
    for (alg, label) in (
            (
                SequentialCPM(; acceptance = mh, skip_interior = true),
                "skip_interior, unlike",
            ),
            (
                SequentialCPM(;
                    acceptance = mh, skip_interior = true, proposal = VonNeumann(1)
                ),
                "skip_interior, uniform",
            ),
            (SequentialCPM(; acceptance = mh), "Sequential, unlike"),
            (CheckerboardCPM(; acceptance = mh), "Checkerboard, unlike"),
        )
        counts = sample(vn_key, Tuple{Int, Int}, prob, alg)
        d, noise = Oracle.tv(boltz, counts, LAW_R)
        z = Oracle.chi2_z(boltz, counts, LAW_R)
        @info "torus against Boltzmann" label tv = d expected_tv = noise z
        @test z < 4.5
        @test d < 2noise
    end
    # negative control
    counts = sample(vn_key, Tuple{Int, Int}, prob, SequentialCPM(; skip_interior = true))
    @test Oracle.chi2_z(boltz, counts, LAW_R) > 4.5
end

@testitem "attempts: k copy attempts per site per MCS" setup = [CP_laws] tags = [
    :corepotts, :oracle,
] begin
    # counted: stats.attempts = k · N per MCS, on every sweep
    lat = Lattice((12, 12))
    σ, kinds = blocks((12, 12), 3)
    for k in (1, 3)
        f = CPMFunction(gg_delta_H; temperature = gg_temperature, attempts = k)
        prob = PottsProblem(f, initial_state(σ, kinds), lat, (0, 5), gg_params())
        for alg in (
                SequentialCPM(), SequentialCPM(; skip_interior = true),
                SequentialCPM(; proposal = UnlikeNeighbor(VonNeumann(1))),
                CheckerboardCPM(),
            )
            @test solve(prob, alg).stats.attempts == 5 * k * nsites(lat)
        end
        @test length(init(prob, CheckerboardCPM(; parts = 2)).cache.order) == 4k
    end

    # exact: one MCS of `attempts = 2` is the law of two MCS (complete graph, lumped chain)
    P = cg_attempt(:unlike, true)
    two = cg_law(P, 18)
    @test sum(abs(two[V] - cg_law(P, 9)[V]) for V in keys(two)) / 2 > 0.05
    mh = SequentialCPM(; acceptance = MetropolisHastings())
    f2 = CPMFunction(
        gg_delta_H; temperature = gg_temperature, constraint = keep_cells, attempts = 2
    )
    for (prob, label) in (
            (remake(cg_problem((0, 1)); f = f2), "attempts = 2, 1 MCS"),
            (cg_problem((0, 2)), "attempts = 1, 2 MCS"),
        )
        counts = sample(cg_key, NTuple{3, Int}, prob, mh)
        z = Oracle.chi2_z(two, counts, LAW_R)
        @info "attempts against the exact law of 18 attempts" label z
        @test z < 4.5
    end
    # power: one MCS of attempts = 1 is rejected
    counts = sample(cg_key, NTuple{3, Int}, cg_problem((0, 1)), mh)
    @test Oracle.chi2_z(two, counts, LAW_R) > 4.5

    # the checkerboard: one MCS of attempts = 2 is two MCS of its phases
    p_σ0 = Int8[1, 1, 0, 2, 2, 0, 0, 0, 0]
    tiny = Oracle.Tiny((3, 3), LAW_VN, LAW_VN, [1, 2], LAW_JK, 1.0, 2.0, 4.0, true, 0.0)
    fk = CPMFunction(gg_delta_H; temperature = gg_temperature, attempts = 2)
    p_prob = PottsProblem(
        fk, initial_state(reshape(Int32.(p_σ0), 3, 3), [1, 2]),
        Lattice((3, 3); boundary = Periodic()), (0, 1), LAW_P;
        proposal = VonNeumann(1), contact = VonNeumann(1)
    )
    cb = CheckerboardCPM(; parts = 2)
    ex = Oracle.exact(tiny, p_σ0, 2, (m, d) -> Oracle.layout_mcs(m, d, 2))
    counts = sample(ownership_key, Vector{Int8}, p_prob, cb)
    d, noise = Oracle.tv(ex, counts, LAW_R)
    @test Oracle.chi2_z(ex, counts, LAW_R) < 4.5
    @test d < 2noise
end

@testitem "device: Hastings checkerboard reaches the Boltzmann law" setup = [
    CP_laws,
] tags = [
    :corepotts, :gpu, :device, :gpu_only,
] begin
    # one long device run, sampled every 10 MCS (the samples are near-independent: the
    # chain's second eigenvalue per MCS is below 0.3), against the exact Boltzmann law;
    # plain Metropolis is the negative control
    backend = PottsDevices.device_backend()
    boltz = cg_boltzmann()
    p32 = (; J = SMatrix{3, 3, Float32}(CG_JK), λ = 1.0f0, V0 = 3.0f0, T = 4.0f0)
    n = 4000
    for (acceptance, pass) in ((MetropolisHastings(), true), (Metropolis(), false))
        integ = init(
            cg_problem((0, 10 * (n + 3)); p = p32),
            CheckerboardCPM(; acceptance, parts = 2); backend, save_everystep = false
        )
        counts = Dict{NTuple{3, Int}, Int}()
        step!(integ, 30, true)
        for _ in 1:n
            step!(integ, 10, true)
            k = cg_key(current_state(integ))
            counts[k] = get(counts, k, 0) + 1
        end
        z = Oracle.chi2_z(boltz, counts, n)
        @info "device against Boltzmann" acceptance z
        @test (z < 4.5) == pass
    end
end
