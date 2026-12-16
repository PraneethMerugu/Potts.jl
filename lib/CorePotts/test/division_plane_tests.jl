# The division side (G11b): `SidedPlane` with `RandomSide()` gives the daughter the side of
# the plane that a fair coin picks (keyed by the seed, the MCS, the cell id and generation),
# with `CanonicalSide()` the side the normal points to. A site on the plane stays with the
# parent, also when rounding puts it a few eps off the plane (`_daughter_side`). A
# `RuledPlane` (W2.4) gives each rule of a lifecycle its own plane and side, with the coin
# of `SidedPlane` (`random_side`).

@testsetup module CP_division_plane
using Test, CorePotts
using CorePotts: EVENT_NONE, EVENT_DIVIDE
using CorePotts: RNGKey, draw, stream_id, cell_entity, _plane, _daughter_side, random_side,
    RuledPlane, ruled_event
include("shared/gg_model.jl")
include("shared/lifecycle.jl")
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "devices.jl"))

"""The normal `e₁` of an `N`-dimensional lattice in float type `T` (no `Float64` on a
device)."""
struct AxisNormal{T, N} end
function (::AxisNormal{T, N})(st, p, ctx, key, mcs, c) where {T, N}
    return ntuple(q -> q == 1 ? one(T) : zero(T), Val(N))
end

"""The unit normal `e_K` of an `N`-dimensional lattice in float type `T`: plain data, as
kernel code takes (D-403)."""
struct UnitNormal{T, N, K} end
function (::UnitNormal{T, N, K})(st, p, ctx, key, mcs, c) where {T, N, K}
    return ntuple(q -> q == K ? one(T) : zero(T), Val(N))
end

"""
`n` cubes of edge 5 (squares in 2D) on a lattice of size `dims`, cell `c` numbered `c`,
spaced 6 apart along the first axes.
"""
function dp_blocks(dims, n)
    σ = zeros(Int32, dims)
    per = (dims[1] - 2) ÷ 6
    for c in 1:n
        i0, j0 = 2 + 6 * ((c - 1) % per), 2 + 6 * ((c - 1) ÷ per)
        rest = ntuple(_ -> 2:6, length(dims) - 2)
        σ[i0:(i0 + 4), j0:(j0 + 4), rest...] .= c
    end
    return σ
end

"""The normal `e₁` (rule 1, the side it points to) or `e₂` (rule 2, a random side) of an
`N`-dimensional lattice in float type `T`: a `RuledPlane` function."""
struct TwoRulePlane{T, N} end
function (::TwoRulePlane{T, N})(st, p, ctx, key, mcs, c, rule) where {T, N}
    e₁ = ntuple(q -> q == 1 ? one(T) : zero(T), Val(N))
    e₂ = ntuple(q -> q == 2 ? one(T) : zero(T), Val(N))
    return rule == 1 ? e₁ : random_side(e₂, st, key, mcs, c)
end
"""Every cell divides at MCS 0, an odd cell by rule 1 and an even cell by rule 2."""
function two_rule_trigger(st, p, ctx, key, mcs, c)
    mcs == 0 || return EVENT_NONE
    return ruled_event(EVENT_DIVIDE, isodd(c) ? Int32(1) : Int32(2))
end

"""Every cell of `σ` divides once, at MCS 0, along `normal`; the final state. A ruled
run (`rules = true`) passes its `trigger`."""
function dp_run(
        σ, n, normal; seed = 1, T = Float64, backend = CPU(), alg = SequentialCPM(),
        trigger = divide_at(0), rules = false
    )
    lat = Lattice(size(σ))
    st = lc_state(σ, fill(Int32(1), n), lat; capacity = 2n)
    f = CPMFunction(
        gg_delta_H; commit! = gg_commit!, temperature = gg_temperature,
        constraint = frozen_dynamics, lifecycle = Lifecycle(trigger; normal, rules)
    )
    prob = PottsProblem(f, st, lat, (0, 1), gg_params(T); seed)
    return solve(prob, alg; backend).u[end]
end

"""
Per parent `c` of `σ` (before), whether its daughter took the side of `e₁` against the
normal (`true`) or along it (`false`), from the daughter's sites; and the volumes.
"""
function dp_sides(σ, u, n)
    own = Array(u.ownership)
    flipped = Bool[]
    for d in (n + 1):(2n)
        is = findall(==(Int32(d)), own)
        c = σ[first(is)]
        x0 = sum(i -> i[1], findall(==(c), σ)) / count(==(c), σ)
        push!(flipped, sum(i -> i[1], is) / length(is) < x0)
    end
    return flipped, Array(u.cell.volume)
end

"""Per daughter `n + 1:2n` of `u` (from `σ`, before): its parent and the mean offset of its
sites from the parent's centroid along each axis."""
function dp_offsets(σ, u, n)
    own = Array(u.ownership)
    return map((n + 1):(2n)) do d
        is = findall(==(Int32(d)), own)
        c = Int(σ[first(is)])
        js = findall(==(c), σ)
        o = ntuple(
            k -> sum(i -> i[k], is) / length(is) - sum(i -> i[k], js) / length(js),
            ndims(σ)
        )
        (c, o)
    end
end

include("shared/export_all.jl")
end

@testitem "division side: SidedPlane, the coin and the tie rule" setup = [
    CP_division_plane,
] tags = [:corepotts, :lifecycle] begin
    @testset "SidedPlane" begin
        n = AxisNormal{Float64, 2}()
        @test_throws ArgumentError SidedPlane(n, :random)
        @test_throws "RandomSide" SidedPlane(n, 1)
        s = SidedPlane(RandomPlane(), RandomSide())
        @test _plane(s, Float32) isa SidedPlane{RandomPlane{Float32}, RandomSide}
        st = (; cell = (; generation = Int32[0, 3]))
        key = RNGKey(5)
        @test SidedPlane(n, CanonicalSide())(st, nothing, nothing, key, 2, Int32(1)) ===
            (1.0, 0.0)
        # the coin is the low bit of the first word of the cell's own stream
        sp = SidedPlane(n, RandomSide())
        flips = map(Iterators.product(0:99, Int32(1):Int32(2))) do (mcs, c)
            w = draw(
                key, mcs, cell_entity(c, st.cell.generation[c]),
                stream_id("CorePotts.division_side")
            )
            v = sp(st, nothing, nothing, key, mcs, c)
            @test v == (isodd(w[1]) ? (-1.0, -0.0) : (1.0, 0.0))
            v[1] < 0
        end
        # a fair coin: 200 flips, 100 ± 5σ
        @test 65 <= count(flips) <= 135
        @test flips == map(
            ((mcs, c),) -> sp(st, nothing, nothing, key, mcs, c)[1] < 0,
            Iterators.product(0:99, Int32(1):Int32(2))
        )
    end

    @testset "a site on the plane stays, whatever the rounding" begin
        lat = Lattice((20, 20))
        # cos(π/4) and sin(π/4) differ in the last bit: (1, -1) is off the plane by ~1e-16
        n = (cos(π / 4), sin(π / 4))
        @test n[1] * 1 + n[2] * -1 > 0
        @test !_daughter_side(lat, (1, -1), (0.0, 0.0), n, 0.0)
        @test !_daughter_side(lat, (-1, 1), (0.0, 0.0), n, 0.0)
        @test !_daughter_side(lat, (1, -1), (0.0, 0.0), map(-, n), 0.0)
        @test _daughter_side(lat, (1, 0), (0.0, 0.0), n, 0.0)
        @test !_daughter_side(lat, (-1, 0), (0.0, 0.0), n, 0.0)
        # cos(π/2) ≈ 6e-17: a component's rounding is relative to the largest one
        @test !_daughter_side(lat, (2, 0), (0.0, 0.0), (cos(π / 2), 1.0), 0.0)
        @test _daughter_side(lat, (2, 1), (0.0, 0.0), (cos(π / 2), 1.0), 0.0)
        n32 = map(Float32, n)
        @test !_daughter_side(lat, (3, -3), (0.0f0, 0.0f0), n32, 0.0f0)
        @test _daughter_side(lat, (1, 0), (0.0f0, 0.0f0), n32, 0.0f0)
        # a cluster's bias: the plane through the cluster centroid
        @test !_daughter_side(lat, (2, 0), (0.0, 0.0), (1.0, 0.0), -2.0)
        @test _daughter_side(lat, (3, 0), (0.0, 0.0), (1.0, 0.0), -2.0)
    end
end

@testitem "division side: CanonicalSide and RandomSide on the lattice" setup = [
    CP_division_plane,
] tags = [:corepotts, :lifecycle] begin
    @testset "$(length(dims))D, $(nameof(typeof(alg)))" for dims in ((40, 40), (26, 26, 8)),
            alg in (SequentialCPM(), CheckerboardCPM())

        N = length(dims)
        n = N == 2 ? 36 : 16
        σ = dp_blocks(dims, n)
        normal = AxisNormal{Float64, N}()
        # the middle layer is on the plane and stays with the parent: 15 and 10 sites
        # (75 and 50 in 3D)
        v1, v2 = N == 2 ? (15, 10) : (75, 50)
        u = dp_run(σ, n, normal)
        flipped, vol = dp_sides(σ, u, n)
        @test vol[1:n] == fill(v1, n) && vol[(n + 1):(2n)] == fill(v2, n)
        @test !any(flipped)
        u = dp_run(σ, n, SidedPlane(normal, CanonicalSide()))
        @test dp_sides(σ, u, n) == (flipped, vol)
        # RandomSide: the same split, on a side drawn per division
        flips = Bool[]
        for seed in 1:4
            u = dp_run(σ, n, SidedPlane(normal, RandomSide()); seed)
            f, vol = dp_sides(σ, u, n)
            @test vol[1:n] == fill(v1, n) && vol[(n + 1):(2n)] == fill(v2, n)
            append!(flips, f)
            @test Array(dp_run(σ, n, SidedPlane(normal, RandomSide()); seed).ownership) ==
                Array(u.ownership)
        end
        # 4n fair coins (144 in 2D, 64 in 3D): within 5σ of a half
        m = length(flips)
        @test abs(count(flips) - m / 2) <= 5 * sqrt(m) / 2
        @test any(flips) && !all(flips)
    end
end

@testitem "division side: RandomSide on the device equals the CPU" setup = [
    CP_division_plane,
] tags = [:corepotts, :lifecycle, :gpu, :device, :gpu_only] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        σ = dp_blocks((40, 40), 36)
        normal = SidedPlane(AxisNormal{Float32, 2}(), RandomSide())
        for seed in (1, 2)
            alg = CheckerboardCPM()
            gpu = dp_run(σ, 36, normal; seed, T = Float32, backend, alg)
            cpu = dp_run(σ, 36, SidedPlane(AxisNormal{Float64, 2}(), RandomSide()); seed)
            @test Array(gpu.ownership) == Array(cpu.ownership)
            @test any(first(dp_sides(σ, gpu, 36)))
        end
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end

@testitem "division plane: RuledPlane, a plane and a side per rule" setup = [
    CP_division_plane,
] tags = [:corepotts, :lifecycle] begin
    @testset "random_side is the coin of SidedPlane" begin
        st = (; cell = (; generation = Int32[0, 3, 7]))
        key = RNGKey(9)
        f = AxisNormal{Float64, 3}()
        sp = SidedPlane(f, RandomSide())
        for mcs in 0:49, c in Int32(1):Int32(3)
            n = f(st, nothing, nothing, key, mcs, c)
            @test random_side(n, st, key, mcs, c) === sp(st, nothing, nothing, key, mcs, c)
        end
    end
    @testset "a RuledPlane needs rule-carrying events" begin
        rp = RuledPlane(TwoRulePlane{Float64, 2}())
        @test_throws ArgumentError Lifecycle(divide_at(0); normal = rp)
        @test_throws "rules = true" Lifecycle(divide_at(0); cluster_normal = rp)
        @test Lifecycle(two_rule_trigger; normal = rp, rules = true).normal === rp
        # SidedPlane would call it without the rule
        for side in (RandomSide(), CanonicalSide())
            @test_throws ArgumentError SidedPlane(rp, side)
            @test_throws "RuledPlane" SidedPlane(rp, side)
        end
    end
    @testset "$(length(dims))D, $(nameof(typeof(alg)))" for dims in ((40, 40), (26, 26, 8)),
            alg in (SequentialCPM(), CheckerboardCPM())

        N = length(dims)
        n = N == 2 ? 36 : 16
        σ = dp_blocks(dims, n)
        v1, v2 = N == 2 ? (15, 10) : (75, 50)
        normal = RuledPlane(TwoRulePlane{Float64, N}())
        flips = Bool[]
        for seed in 1:4
            u = dp_run(σ, n, normal; seed, alg, trigger = two_rule_trigger, rules = true)
            @test Array(u.cell.volume)[1:(2n)] == [fill(v1, n); fill(v2, n)]
            offs = dp_offsets(σ, u, n)
            # rule 1 (odd cells): the side of e₁; rule 2 (even cells): either side of e₂
            for (c, o) in offs
                k = isodd(c) ? 1 : 2
                @test abs(o[k]) > 0.5 && all(q -> q == k || abs(o[q]) < 1.0e-12, 1:N)
                isodd(c) && @test o[1] > 0
            end
            # oracle: rule 2's coin is the coin of `SidedPlane(e₂, RandomSide())`
            e₂ = UnitNormal{Float64, N, 2}()
            w = dp_offsets(σ, dp_run(σ, n, SidedPlane(e₂, RandomSide()); seed, alg), n)
            even = [(c, o[2] < 0) for (c, o) in offs if iseven(c)]
            @test even == [(c, o[2] < 0) for (c, o) in w if iseven(c)]
            append!(flips, last.(even))
            kw = (; trigger = two_rule_trigger, rules = true)
            @test Array(dp_run(σ, n, normal; seed, alg, kw...).ownership) ==
                Array(u.ownership)
        end
        @test any(flips) && !all(flips)
    end
end

@testitem "division plane: RuledPlane equals the serial references" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle] begin
    using CorePotts: RuledPlane, random_side
    # rule 1: across the long axis; rule 2: along it, on a random side
    plane(st, p, ctx, key, mcs, c, rule) = rule == 1 ?
        AlongMinorAxis{Float64}()(st, p, ctx, key, mcs, c) :
        random_side(AlongMajorAxis{Float64}()(st, p, ctx, key, mcs, c), st, key, mcs, c)
    rng = Xoshiro(171)
    cases = (
        (Lattice((36, 36)), 24, 6, (0.05, 0.2, 0.05, 0.05)),
        (Lattice((12, 12, 10)), 16, 3, (0.05, 0.25, 0.05, 0.05)),
    )
    for (lat, n, spare, r) in cases
        prob = pl_problem(rng, lat; n, spare, r, rich = true, normal = RuledPlane(plane))
        res = pl_compare(prob, 16)
        @test res.same && res.recount && res.stats == res.rstats
        @test res.stats.divisions > 0
    end
end

@testitem "division plane: a cluster's RuledPlane takes its root's rule" setup = [
    CP_lifecycle_clusters,
] tags = [:corepotts, :lifecycle] begin
    using CorePotts: RuledPlane, random_side
    # the rule is 1 or 2 by the kind (`cl_trigger`), so a member of another kind than its
    # root that took its own rule would split on the other plane than the reference's
    plane(st, p, ctx, key, mcs, c, rule) = rule == 1 ?
        AlongMinorAxis{Float64}()(st, p, ctx, key, mcs, c) :
        random_side(AlongMajorAxis{Float64}()(st, p, ctx, key, mcs, c), st, key, mcs, c)
    rng = Xoshiro(1171)
    r = (0.03, 0.05, 0.03, 0.05, 0.25, 0.1)
    cases = ((Lattice((40, 40)), 30, 8, 10), (Lattice((14, 14, 12)), 18, 5, 6))
    for (lat, n, ncl, spare) in cases
        prob = cl_problem(
            rng, lat; n, ncl, spare, r, normal = RuledPlane(plane),
            cluster_normal = RuledPlane(plane)
        )
        res = cl_compare(prob, 12)
        @test res.same && res.recount && res.stats == res.rstats
        @test res.stats.divisions > 0 && res.cover.clusters > 0
    end
end

@testitem "division plane: RuledPlane on the device equals the CPU" setup = [
    CP_division_plane,
] tags = [:corepotts, :lifecycle, :gpu, :device, :gpu_only] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        σ = dp_blocks((40, 40), 36)
        kw = (; trigger = two_rule_trigger, rules = true)
        for seed in (1, 2)
            gpu = dp_run(
                σ, 36, RuledPlane(TwoRulePlane{Float32, 2}()); seed, T = Float32,
                backend, alg = CheckerboardCPM(), kw...
            )
            cpu = dp_run(σ, 36, RuledPlane(TwoRulePlane{Float64, 2}()); seed, kw...)
            @test Array(gpu.ownership) == Array(cpu.ownership)
            @test Array(gpu.cell.volume) == Array(cpu.cell.volume)
        end
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end

@testitem "division plane: _lc_normal, the zero test and the exact rescaling" setup = [
    CP_division_plane,
] tags = [:corepotts, :lifecycle] begin
    using CorePotts: _lc_normal, _NORMAL_OK, _NORMAL_ZERO, _NORMAL_BAD
    @testset "$T" for T in (Float64, Float32)
        # zero means every component exactly zero (also -0); NaN or ±Inf is bad
        @test last(_lc_normal(T, (zero(T), -zero(T)))) == _NORMAL_ZERO
        for bad in (T(NaN), T(Inf), -T(Inf))
            @test last(_lc_normal(T, (one(T), bad))) == _NORMAL_BAD
            @test last(_lc_normal(T, (zero(T), bad))) == _NORMAL_BAD
        end
        # any nonzero normal, however small, is kept, scaled by a power of two to a
        # largest component in [1/2, 1)
        for x in (floatmin(T), nextfloat(zero(T)), T(1.0e-20), T(3), floatmax(T))
            v, code = _lc_normal(T, (x, -x / 4))
            @test code == _NORMAL_OK
            @test 0.5 <= maximum(abs, v) < 1
            @test v[2] == -v[1] / 4 || x == nextfloat(zero(T))
        end
        # a normal of another type converts first (an integer tuple, a literal plane)
        @test _lc_normal(T, (2, 0)) == ((T(0.5), zero(T)), _NORMAL_OK)
    end
    # the rescaling is exact: every side decision of a normal-range normal is unchanged
    lat = Lattice((12, 12))
    c = (5.3, 4.7)
    for n in ((0.3, 0.7), (1.0e-20, 3.0e-20), (7.0e15, -2.0e15))
        v = first(_lc_normal(Float64, n))
        @test all(
            _daughter_side(lat, (i, j), c, v, 0.0) == _daughter_side(lat, (i, j), c, n, 0.0)
                for i in 0:11, j in 0:11
        )
    end
    # negative control (Float32, a device's type): an unscaled subnormal normal loses the
    # half-site offsets to underflow (0.5 × 2^-149 rounds to 0), so the sites at offset
    # 0.5 from the centroid stay; scaled, it splits as the unit normal does
    tiny = (nextfloat(0.0f0), 0.0f0)
    ctr = (2.5f0, 2.0f0)
    unit = (1.0f0, 0.0f0)
    sites = [(i, j) for i in 0:5, j in 0:4]
    want = [_daughter_side(lat, x, ctr, unit, 0.0f0) for x in sites]
    @test [_daughter_side(lat, x, ctr, tiny, 0.0f0) for x in sites] != want
    scaled = first(_lc_normal(Float32, tiny))
    @test [_daughter_side(lat, x, ctr, scaled, 0.0f0) for x in sites] == want
end

@testitem "division plane: a zero normal skips, a NaN normal throws (Lifecycle)" setup = [
    CP_division_plane,
] tags = [:corepotts, :lifecycle] begin
    """`e₁` for odd cells; for even cells `bad` (both components)."""
    struct HalfZero{T, N}
        bad::T
    end
    function (h::HalfZero{T, N})(st, p, ctx, key, mcs, c) where {T, N}
        isodd(c) && return ntuple(q -> q == 1 ? one(T) : zero(T), Val(N))
        return ntuple(_ -> h.bad, Val(N))
    end
    n = 8
    σ = dp_blocks((26, 26), n)
    lat = Lattice(size(σ))
    function run(bad, alg, T)
        st = lc_state(σ, fill(Int32(1), n), lat; capacity = 2n)
        f = CPMFunction(
            gg_delta_H; commit! = gg_commit!, temperature = gg_temperature,
            constraint = frozen_dynamics,
            lifecycle = Lifecycle(divide_at(0); normal = HalfZero{T, 2}(T(bad)))
        )
        prob = PottsProblem(f, st, lat, (0, 1), gg_params(Float64); seed = 1)
        return solve(prob, alg)
    end
    @testset "$(nameof(typeof(alg))) ($T)" for alg in (
                SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
            ), T in (Float64, Float32)

        sol = @test_logs (:warn, r"zero vector") run(0, alg, T)
        s = sol.stats.lifecycle
        @test s.zero_normal_skips == n ÷ 2 && s.divisions == n ÷ 2
        @test s.empty_daughters == 0
        vol = Array(sol.u[end].cell.volume)
        # the even cells keep their 25 sites and take no slot
        @test vol[2:2:n] == fill(25, n ÷ 2)
        @test findall(>(0), vol) == 1:(n + n ÷ 2)
        # control: a nonzero normal divides every cell
        @test run(1, alg, T).stats.lifecycle.divisions == n
        @test_throws CorePotts.DivisionNormalError run(NaN, alg, T)
        @test_throws CorePotts.DivisionNormalError run(Inf, alg, T)
    end
end
