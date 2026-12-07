# `CreateCells` (`Lifecycle(…; create)`, D-345, D-332 P1): a stage of its own after the
# events of the MCS; the refusals of the constructors and of the pipeline (D-292)

@testsetup module CP_create
using Test, CorePotts
using CorePotts: CreateCells, centroid_position
include("shared/gg_model.jl")
include("shared/lifecycle.jl")
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "devices.jl"))

# 16 × 16: cell 1 in rows 2:7, cell 2 in rows 9:15 (columns 2:15), the medium elsewhere
function cc_blocks()
    σ = zeros(Int32, 16, 16)
    σ[2:7, 2:15] .= 1
    σ[9:15, 2:15] .= 2
    return σ
end
# the sites within `r` of (8, 8)
cc_ball(r) = [(i - 8)^2 + (j - 8)^2 <= r^2 for i in 1:16, j in 1:16]

cc_none(st, p, ctx, key, mcs, c) = EVENT_NONE
# one rule: a ball of radius `r` (type `T`) at (8, 8) in MCS 1
cc_trigger(r::T) where {T} = (st, p, ctx, key, mcs, j) -> (mcs == 1, (T(8), T(8)), r)
# the new cell's tag: 10 + its rule
function cc_set!(st, p, ctx, key, mcs, d, j)
    st.cell.tag[d] = Int32(10 + j)
    return nothing
end
function cc_create(r)
    return CreateCells(cc_trigger(r); kinds = (2,), set! = cc_set!, commit! = gg_commit!)
end
cc_cells() = (; tag = zeros(Int32, 2))

"""Solve 3 MCSs of `cc_blocks` (kinds 1) with the lifecycle `lc`; `kw` to
`run_lifecycle`."""
function cc_solve(lc; kw...)
    return run_lifecycle(
        cc_blocks(), Int32[1, 1], Lattice((16, 16)), lc; tspan = (0, 3),
        cell = cc_cells(), kw...
    )
end

"""The centroid of the sites of `c` in `σ` (no cell wraps)."""
function cc_centroid(σ, c)
    is = findall(==(Int32(c)), σ)
    return (sum(i -> i[1], is) / length(is), sum(i -> i[2], is) / length(is))
end

include("shared/export_all.jl")
end

@testitem "CreateCells: invalid arguments and states are refused" setup = [
    CP_create,
] tags = [:corepotts, :lifecycle] begin
    tr = cc_trigger(2.5)
    err = @test_throws ArgumentError CreateCells(tr; kinds = (), commit! = gg_commit!)
    @test occursin("at least one kind", err.value.msg)
    err = @test_throws ArgumentError CreateCells(tr; kinds = (0,), commit! = gg_commit!)
    @test occursin("integers ≥ 1", err.value.msg)
    @test CreateCells(tr; kinds = (2, 1), commit! = gg_commit!).kinds === Int32.((2, 1))
    err = @test_throws ArgumentError Lifecycle(cc_none; create = tr)
    @test occursin("`create`", err.value.msg) && occursin("`CreateCells`", err.value.msg)
    err = @test_throws ArgumentError Lifecycle(
        cc_none; create = cc_create(2.5), sums = (SiteSum(:vsum, :v),)
    )
    @test occursin("`sums` or `mins`", err.value.msg)
    # the pipeline: the `pieces` trackers and compartment clusters
    lat = Lattice((16, 16))
    lc = Lifecycle(cc_none; create = cc_create(2.5))
    for (cell, token) in (
            (pieces_columns(cc_blocks(), lat, 2, (:face,)), "`pieces`"),
            ((; cluster = Int32[1, 2]), "compartment clusters"),
        )
        st = lc_state(cc_blocks(), Int32[1, 1], lat; capacity = 4, cell)
        f = CPMFunction(
            gg_delta_H; commit! = gg_commit!, temperature = gg_temperature,
            constraint = frozen_dynamics, lifecycle = lc
        )
        prob = PottsProblem(f, st, lat, (0, 3), gg_params())
        err = @test_throws ArgumentError solve(prob, SequentialCPM())
        @test occursin(token, err.value.msg)
    end
end

@testitem "CreateCells: a ball of the medium and of free cells" setup = [
    CP_create,
] tags = [:corepotts, :lifecycle] begin
    σ = cc_blocks()
    ball = cc_ball(2.5)
    want = copy(σ)
    want[ball] .= 3
    n = [count(ball .& (σ .== c)) for c in 1:2]
    @testset "$(nameof(typeof(alg)))" for alg in (SequentialCPM(), CheckerboardCPM())
        sol = cc_solve(Lifecycle(cc_none; create = cc_create(2.5)); alg)
        u = sol.u[end]
        @test u.ownership == want
        @test u.cell.volume[1:3] == [84 - n[1], 98 - n[2], count(ball)]
        @test u.cell.kind[3] == 2 && u.cell.tag[3] == 11 && u.cell.generation[3] == 1
        for c in 1:3
            @test all(
                isapprox.(
                    centroid_position(Float64, u.cell, Lattice((16, 16)), c),
                    cc_centroid(u.ownership, c); atol = 1.0e-9
                )
            )
        end
        s = sol.stats.lifecycle
        @test (s.creations, s.create_skipped, s.create_empty, s.create_deferred) ==
            (1, 0, 0, 0)
    end
end

@testitem "CreateCells: dividing cells keep their sites; no site, no slot" setup = [
    CP_create,
] tags = [:corepotts, :lifecycle] begin
    σ = cc_blocks()
    ball = cc_ball(2.5)
    free = ball .& (σ .== 0)
    # both cells divide in MCS 1: the new cell takes the medium sites alone, and a slot
    # that no daughter took
    lc = Lifecycle(divide_at(1); create = cc_create(2.5))
    sol = cc_solve(lc; capacity = 6)
    u = sol.u[end]
    @test all(==(Int32(5)), u.ownership[free])
    @test count(==(Int32(5)), u.ownership) == count(free) == u.cell.volume[5]
    s = sol.stats.lifecycle
    @test (s.divisions, s.creations, s.create_skipped) == (2, 1, count(ball) - count(free))
    # a negative radius takes no site: the cell is not born (D-066)
    sol = cc_solve(Lifecycle(cc_none; create = cc_create(-1.0)))
    @test sol.u[end].ownership == σ && sol.u[end].cell.volume[3] == 0
    s = sol.stats.lifecycle
    @test (s.creations, s.create_empty) == (0, 1)
    # no free slot: the creation waits
    sol = cc_solve(Lifecycle(cc_none; create = cc_create(2.5)); capacity = 2)
    @test sol.u[end].ownership == σ
    @test sol.stats.lifecycle.create_deferred == 1
end

@testitem "CreateCells on the device" setup = [
    CP_create,
] tags = [:corepotts, :lifecycle, :gpu, :device, :gpu_only] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        σ = cc_blocks()
        ball = cc_ball(2.5f0)
        want = copy(σ)
        want[ball] .= 3
        sol = cc_solve(
            Lifecycle(cc_none; create = cc_create(2.5f0)); alg = CheckerboardCPM(),
            p = gg_params(Float32), backend
        )
        u = sol.u[end]
        @test Array(u.ownership) == want
        @test Array(u.cell.volume)[3] == count(ball)
        @test Array(u.cell.tag)[3] == 11
        @test sol.stats.lifecycle.creations == 1
    end
end
