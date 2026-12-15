# Commits that write the target's neighbors (`Footprint(; write)`, D-051 Q7): the
# checkerboard spaces its active sub-regions by the read plus the write distance, so two
# work items never read or write each other's sites. Checked on the layout itself, with the
# negative control of a layout sized without the write, and by a hand-written commit that
# moves site mass from the target to its neighbors: the total stays fixed on
# `SequentialCPM` and `CheckerboardCPM`, on the CPU and on the device.

@testsetup module CP_neighbor_writes
using Test, CorePotts, StaticArrays
using CorePotts: commit_volume!
using SciMLBase: remake
using CorePotts: coordinates, linear_index, shift
include("shared/gg_model.jl")
# PottsDevices: the device of the GPU group (test/shared/devices.jl)
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "devices.jl"))

# The commit: the volumes, then the target's mass in equal parts to its neighbors over
# `ctx.spread` that lie inside the lattice. `p.leak` = 0 conserves the mass; a positive
# leak (the negative control) loses that fraction of every part.
function nw_commit!(st, p, prop, ctx)
    commit_volume!(st, p, prop, ctx)
    m = st.site.m
    x0 = coordinates(ctx.lattice, prop.target)
    n = 0
    for k in 1:length(ctx.spread)
        # bounds: k ≤ the length of the offset table
        ins, _ = shift(ctx.lattice, x0, @inbounds ctx.spread.offsets[k])
        n += ins
    end
    # bounds: the target is a site of the lattice
    share = @inbounds m[prop.target] / n * (1 - p.leak)
    for k in 1:length(ctx.spread)
        # bounds: as above; `shift` returned a site inside the lattice
        ins, y = shift(ctx.lattice, x0, @inbounds ctx.spread.offsets[k])
        ins && (@inbounds m[linear_index(ctx.lattice, y)] += share)
    end
    # bounds: the target is a site of the lattice
    @inbounds m[prop.target] = zero(eltype(m))
    return nothing
end

function nw_problem(;
        dims = (36, 36), spread = Moore(1), T = Float64, leak = 0,
        tspan = (0, 8), write = CorePotts.radius(CorePotts.relation(spread, Lattice(dims)))
    )
    σ, kinds = blocks(dims, 5)
    st = initial_state(σ, kinds; site = (; m = reshape(T.(1:prod(dims)) ./ prod(dims), dims)))
    f = CPMFunction(
        gg_delta_H; commit! = nw_commit!, temperature = gg_temperature,
        footprint = Footprint(; write)
    )
    p = (; gg_params(T)..., V0 = T(25), leak = T(leak))
    return PottsProblem(f, st, Lattice(dims), tspan, p; relations = (; spread))
end

# the Chebyshev distance between the active sub-regions of blocks `a` and `b` in phase
# `ph`, periodic: per axis, the nearest pair of their coordinates
function nw_distance(l, dims, a, b, ph)
    (la, sa), (lb, sb) = CorePotts.block_region(l, a, ph), CorePotts.block_region(l, b, ph)
    return maximum(eachindex(dims)) do d
        L = dims[d]
        minimum(
            min(abs(i - j), L - abs(i - j))
                for i in la[d]:(la[d] + sa[d] - 1), j in lb[d]:(lb[d] + sb[d] - 1)
        )
    end
end
# the smallest distance between the active sub-regions of two blocks, over every phase
function nw_min_distance(dims, b, k)
    l = CorePotts.BlockLayout(dims, b, k)
    n = CorePotts.nblocks(l)
    return minimum(
        nw_distance(l, dims, a, c, ph)
            for ph in 1:(k^length(dims)), a in 1:n, c in 1:n if a < c
    )
end

include("shared/export_all.jl")
end

@testitem "neighbor writes: the layout separates writes from other work items' reads" setup = [
    CP_neighbor_writes,
] tags = [:corepotts, :neighbor_writes] begin
    @testset "neighbor writes: the layout separates writes from reads" begin
        # footprint read r, write w; `reach` gives the effective (r', w') with r' ≥ w'. A
        # write ball (radius w') of one item meets no read ball (radius r') of another, nor
        # its write ball, when their targets are more than r' + w' ≥ 2w' apart
        short = 0
        overlap = 0
        for (dims, k) in (((36, 36), 2), ((37, 23), 3), ((40, 40), 4), ((12, 12, 12), 2)),
                (r, w) in ((1, 1), (2, 1), (1, 2), (2, 2), (1, 3))

            moore = CorePotts.relation(Moore(1), Lattice(dims))
            re, we = CorePotts.reach(Footprint(; read = r, write = w), moore)
            @test (re, we) == (max(r, w), w)
            b = cld(re + we, k - 1)                 # CheckerboardCache's default region
            all(d -> d ÷ (k * b) >= 2, dims) || continue
            dist = nw_min_distance(dims, b, k)
            @test dist >= re + we + 1 && dist >= 2we + 1
            # negative control: the region of the read alone puts writes in other items'
            # reads
            b0 = cld(r, k - 1)
            if all(d -> d ÷ (k * b0) >= 2, dims)
                short += nw_min_distance(dims, b0, k) <= r + w
            end
            # negative control: the region of read + write without the written sites
            # counted as read puts two write balls together when w > r
            b1 = cld(r + w, k - 1)
            if w > r && all(d -> d ÷ (k * b1) >= 2, dims)
                overlap += nw_min_distance(dims, b1, k) <= 2w
            end
        end
        @test short > 0
        @test overlap > 0
    end
end

@testitem "neighbor writes: the checkerboard reach counts the write" setup = [
    CP_neighbor_writes,
] tags = [:corepotts, :neighbor_writes] begin
    @testset "neighbor writes: the checkerboard reach counts the write" begin
        prob = nw_problem()
        @test prob.f.footprint.write == 1
        @test init(prob, CheckerboardCPM(; proposal = Moore(1))).cache.reach == 2
        # a write past the read: the written sites count as read, so 2 + 2
        wide = nw_problem(; spread = VonNeumann(2))
        @test CorePotts.reach(wide.f.footprint, CorePotts.relation(Moore(1), wide.lattice)) ==
            (2, 2)
        @test init(wide, CheckerboardCPM(; proposal = Moore(1))).cache.reach == 4
        @test init(nw_problem(; write = 0), CheckerboardCPM(; proposal = Moore(1))).cache.reach ==
            1
        # parts = 2 needs region ≥ read + write
        @test_throws ArgumentError init(prob, CheckerboardCPM(; parts = 2, region = 1))
        @test init(prob, CheckerboardCPM(; parts = 2, region = 2)).cache.reach == 2
        flat = nw_problem(; write = 0)
        @test init(flat, CheckerboardCPM(; parts = 2, region = 1)).cache.reach == 1
    end
end

@testitem "neighbor writes: a commit that moves mass to the neighbors conserves it" setup = [
    CP_neighbor_writes,
] tags = [:corepotts, :neighbor_writes] begin
    @testset "neighbor writes conserve the mass: $name, $spread" for (name, alg) in (
                ("sequential", SequentialCPM(; proposal = Moore(1))),
                ("checkerboard", CheckerboardCPM(; proposal = Moore(1))),
                ("checkerboard parts = 2", CheckerboardCPM(; proposal = Moore(1), parts = 2)),
            ),
            spread in (Moore(1), VonNeumann(2))

        prob = nw_problem(; spread)
        sol = solve(prob, alg)
        u0, u = sol.u[1], sol.u[end]
        @test sol.stats.accepted > 100
        @test sum(u.site.m) ≈ sum(u0.site.m) rtol = 1.0e-12
        @test u.site.m != u0.site.m                     # mass moved
        @test u.cell.volume == [count(==(c), u.ownership) for c in eachindex(u.cell.volume)]
        # negative control: a leak loses mass
        bad = solve(nw_problem(; spread, leak = 0.1), alg).u[end]
        @test sum(bad.site.m) < 0.99 * sum(u0.site.m)
    end
end

@testitem "neighbor writes on the device (Float32)" setup = [CP_neighbor_writes] tags = [
    :corepotts, :gpu, :device, :gpu_only, :neighbor_writes,
] begin
    backend = PottsDevices.device_backend()
    @testset "neighbor writes on the device (Float32)" begin
        prob = nw_problem(; dims = (128, 128), T = Float32, tspan = (0, 4))
        sol = solve(prob, CheckerboardCPM(; proposal = Moore(1)); backend)
        u0, u = sol.u[1], sol.u[end]
        m0, m = Array(u0.site.m), Array(u.site.m)
        @test eltype(m) === Float32
        @test sol.stats.accepted > 1000
        @test sum(Float64, m) ≈ sum(Float64, m0) rtol = 1.0e-4
        @test m != m0
        @test Array(u.cell.volume) ==
            [count(==(c), Array(u.ownership)) for c in eachindex(Array(u.cell.volume))]
        # negative control: a leak loses mass
        bad = solve(
            nw_problem(; dims = (128, 128), T = Float32, tspan = (0, 4), leak = 0.1),
            CheckerboardCPM(; proposal = Moore(1)); backend
        ).u[end]
        @test sum(Float64, Array(bad.site.m)) < 0.99 * sum(Float64, m0)
    end
end
