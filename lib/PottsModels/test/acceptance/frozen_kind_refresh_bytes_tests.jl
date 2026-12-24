# Acceptance: the frozen-kind refresh moves no state to the host.
# A model with frozen kinds (`CorePotts.frozen_kinds`) recomputes its mask by the standard
# rule, one kernel on the integrator's backend. `refresh_frozen!` then reads back only its
# three counts, whatever the state holds.
# Decisions: D-081 (the mask follows the state), D-085 (counters), D-089, D-360 (the
# standard rule and static masks are the only forms of the mask).
#
# Accept: per-refresh bytes independent of unused cell quantities on a device.
#
# Fixtures: 32 cell slots, so every Float32/Int32 column is 128 B; a 16 × 16 Closed
# lattice; cells 1, 2, 3 are fixed 4 × 4 squares (T = 0 and a volume constraint at V0 = 16
# reject every copy, so σ never changes and every mask is hand-checkable). Kind 2 is the
# frozen kind, held by cell 2. Each fixture comes as a twin pair that differs only by
# quantities the rule does not read: extra cell columns z1 (Float), z2 (Int32), z3 (a
# 3 × 32 matrix), a model quantity q and a site field h. Each run takes one warm MCS, then
# three direct `refresh_frozen!(integ)` calls: unchanged state, `kind` rewritten in the
# live state (cell 3 takes the frozen kind from cell 2), unchanged again.
#  1. Results (CPU, always). The masks and `integ.nmobile` equal the hand-built
#     expectation and `frozen_sites`, for both algorithms and both twins; nothing is
#     counted (every counter stays 0).
#  2. Twin invariance (device). The counter triple (syncs, transfers, transfer_bytes) is
#     the same at every refresh and identical between the twins.
#  3. Bound (device). Per-refresh bytes ≤ SLACK = 16 B (the three Int32 counts, 12 B);
#     every unused column is ≥ 128 B, so none fits in it.

@testsetup module FrozenKindRefreshBytesSetup
include(joinpath(@__DIR__, "..", "shared", "common.jl"))
using PottsDynamics: CorePotts
const ON_DEVICE = PottsDevices.on_device()
const SLACK = 16
const NCELL = 32
const DIMS = (16, 16)
counts(s) = (s.syncs, s.transfers, s.transfer_bytes)
# the three fixed cells (rows, cols) and the expected masks, by hand
const SQUARES = ((3:6, 3:6), (10:13, 3:6), (3:6, 10:13))
function expected(cells)
    m = falses(DIMS)
    for c in cells
        r, q = SQUARES[c]
        m[r, q] .= true
    end
    return Array{Bool}(m)
end
struct Standard end
CorePotts.frozen_kinds(::Standard) = (Int32(2),)
# the kinds before and after the rewrite: cell 2, then cell 3, holds the frozen kind 2
kinds_with(c) = (k = ones(Int32, NCELL); k[c] = 2; k)
function problem(; wide = false, T = Float64)
    σ = zeros(Int32, DIMS)
    for (c, (r, q)) in enumerate(SQUARES)
        σ[r, q] .= Int32(c)
    end
    n = NCELL
    cell = (;)
    model = (;)
    site = (;)
    if wide
        cell = (; z1 = fill(T(2), n), z2 = fill(Int32(7), n), z3 = ones(T, 3, n))
        model = (; q = T[5])
        site = (; h = fill(T(0.5), DIMS))
    end
    u0 = CorePotts.initial_state(σ, kinds_with(2); cell, model, site)
    function dH(st, p, prop, ctx)
        return CorePotts.volume_delta(st.cell.volume, prop, (v, c) -> p.λ * (v - p.V0)^2)
    end
    f = CorePotts.CPMFunction(dH; temperature = (st, p, prop, ctx) -> p.T, sys = Standard())
    p = (; λ = T(100), V0 = T(16), T = T(0))
    lat = CorePotts.Lattice(DIMS; boundary = CorePotts.Closed())
    return CorePotts.PottsProblem(f, u0, lat, (0, 4), p)
end
"""Per-refresh counter triples and masks: one warm MCS, then three direct refreshes
(unchanged; `kind` rewritten in the live state; unchanged again)."""
function bytes_refreshes(alg; backend = CPU(), wide = false, T = Float64)
    prob = problem(; wide, T)
    integ = init(prob, alg; backend, save_start = false, save_end = false)
    step!(integ)
    deltas = NTuple{3, Int}[]
    masks = Matrix{Bool}[]
    nmobile = Int[]
    for i in 1:3
        # a user write to the live state (not an integrator transfer)
        i == 2 && copyto!(integ.state.cell.kind, kinds_with(3))
        c0 = counts(integ.stats)
        r = refresh_frozen!(integ)
        push!(deltas, counts(integ.stats) .- c0)
        @assert r === integ
        push!(masks, Array{Bool}(Array(integ.ctx.mobility.frozen)))
        push!(nmobile, integ.nmobile)
    end
    return (; deltas, masks, nmobile, integ, prob)
end
include(joinpath(@__DIR__, "..", "shared", "export_visible.jl"))
end

@testitem "frozen kind refresh bytes: fixtures differ only by quantities the rule does \
    not read" setup = [FrozenKindRefreshBytesSetup] tags = [
    :pottsmodels, :acceptance,
] begin
    @testset "frozen kind refresh bytes: fixtures differ only by quantities the rule does \
        not read" begin
        a, b = problem(), problem(; wide = true)
        @test issubset(keys(a.u0.cell), keys(b.u0.cell)) &&
            length(keys(b.u0.cell)) == length(keys(a.u0.cell)) + 3
        @test haskey(b.u0.model, :q) && haskey(b.u0.site, :h) && !haskey(a.u0.site, :h)
        # slack < any unused column
        @test all(c -> sizeof(getfield(b.u0.cell, c)) >= 8 * SLACK, (:z1, :z2, :z3))
        @test a.u0.ownership == b.u0.ownership && a.u0.cell.kind == b.u0.cell.kind
        # the rule builds the problem's mask: cell 2's 16 sites
        @test a.frozen == b.frozen == expected((2,))
    end
end

@testitem "frozen kind refresh bytes: masks on the CPU (hand-checked)" setup = [
    FrozenKindRefreshBytesSetup,
] tags = [:pottsmodels, :acceptance] begin
    @testset "frozen kind refresh bytes: masks on the CPU (hand-checked)" begin
        m2, m3 = expected((2,)), expected((3,))
        N = prod(DIMS)
        for alg in (SequentialCPM(), CheckerboardCPM()), wide in (false, true)
            r = bytes_refreshes(alg; wide)
            @test r.masks == [m2, m3, m3]
            @test r.nmobile == [N - 16, N - 16, N - 16]
            @test r.masks[end] == frozen_sites(r.prob, r.integ.state)
            # nothing counted on the CPU
            @test all(==((0, 0, 0)), r.deltas)
            # σ fixed (T = 0)
            @test r.integ.state.ownership == r.prob.u0.ownership
            @test r.integ.stats.refreshes == 3
        end
    end
end

@testitem "frozen kind refresh bytes: refresh on the device (twin-invariant)" setup = [
    FrozenKindRefreshBytesSetup,
] tags = [:pottsmodels, :acceptance, :device] begin
    @testset "frozen kind refresh bytes: refresh on the device (twin-invariant)" begin
        if ON_DEVICE
            backend = PottsDevices.device_backend()
            alg = CheckerboardCPM()
            nar = bytes_refreshes(alg; backend, T = Float32)
            wid = bytes_refreshes(alg; backend, T = Float32, wide = true)
            @info "frozen kind refresh bytes (syncs, transfers, bytes)" narrow =
                nar.deltas wide = wid.deltas
            @test all(==(first(nar.deltas)), nar.deltas)
            @test wid.deltas == nar.deltas
            # the counts only (12 B)
            @test all(d -> d[3] <= SLACK, nar.deltas)
            @test nar.masks == wid.masks == [expected((2,)), expected((3,)), expected((3,))]
            @test nar.nmobile == [prod(DIMS) - 16 for _ in 1:3]
        else
            @test_skip "device (POTTS_GPU=metal|rocm)"
        end
    end
end
