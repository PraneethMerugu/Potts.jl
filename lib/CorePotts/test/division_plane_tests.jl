# The division side (G11b): `SidedPlane` with `RandomSide()` gives the daughter the side of
# the plane that a fair coin picks (keyed by the seed, the MCS, the cell id and generation),
# with `CanonicalSide()` the side the normal points to. A site on the plane stays with the
# parent, also when rounding puts it a few eps off the plane (`_daughter_side`).

@testsetup module CP_division_plane
using Test, CorePotts
using CorePotts: RNGKey, draw, stream_id, cell_entity, _plane, _daughter_side
include("shared/gg_model.jl")
include("shared/lifecycle.jl")
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "devices.jl"))

"""The normal `e₁` of an `N`-dimensional lattice in float type `T` (no `Float64` on a
device)."""
struct AxisNormal{T, N} end
function (::AxisNormal{T, N})(st, p, ctx, key, mcs, c) where {T, N}
    return ntuple(q -> q == 1 ? one(T) : zero(T), Val(N))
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

"""Every cell of `σ` divides once, at MCS 0, along `normal`; the final state."""
function dp_run(σ, n, normal; seed = 1, T = Float64, backend = CPU(), alg = SequentialCPM())
    lat = Lattice(size(σ))
    st = lc_state(σ, fill(Int32(1), n), lat; capacity = 2n)
    f = CPMFunction(
        gg_delta_H; commit! = gg_commit!, temperature = gg_temperature,
        constraint = frozen_dynamics, lifecycle = Lifecycle(divide_at(0); normal)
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
