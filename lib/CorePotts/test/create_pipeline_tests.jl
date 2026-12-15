# `CreateCells` (`Lifecycle(…; create)`, D-345, D-332 P1): a stage of its own after the
# events of the MCS; the refusals of the constructors and of the pipeline (D-292)

@testsetup module CP_create
using Test, CorePotts
using CorePotts: EVENT_NONE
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

"""Solve 3 MCSs of `cc_blocks` (kinds 1) with the lifecycle `lc` and a frozen mask: the
static mask `frozen`, or the sites of the cells of frozen kinds (`sys`, `FrozenKind`)."""
function cc_frozen_solve(
        lc; frozen = nothing, sys = nothing, alg = SequentialCPM(), p = gg_params(),
        backend = CPU()
    )
    lat = Lattice((16, 16))
    st = lc_state(cc_blocks(), Int32[1, 1], lat; capacity = 6, cell = cc_cells())
    f = CPMFunction(
        gg_delta_H; commit! = gg_commit!, temperature = gg_temperature,
        constraint = frozen_dynamics, lifecycle = lc, sys
    )
    return solve(PottsProblem(f, st, lat, (0, 3), p; frozen), alg; backend)
end
function cc_create(r, skip_frozen::Bool)
    return CreateCells(
        cc_trigger(r); kinds = (2,), skip_frozen = (skip_frozen,), set! = cc_set!,
        commit! = gg_commit!
    )
end
# a static mask: row 8 (the medium between the cells) and column 8
function cc_mask()
    m = falses(16, 16)
    m[8, :] .= true
    m[:, 8] .= true
    return m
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
    @test CreateCells(tr; kinds = (2, 1), commit! = gg_commit!).skip_frozen ===
        (true, true)
    for bad in ((true,), (true, 1), (:skip, :skip))
        err = @test_throws ArgumentError CreateCells(
            tr; kinds = (2, 1), skip_frozen = bad, commit! = gg_commit!
        )
        @test occursin("`skip_frozen`", err.value.msg)
    end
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
    # a negative radius takes no site: the cell is not born (D-066), and its slot keeps
    # its kind and generation
    sol = cc_solve(Lifecycle(cc_none; create = cc_create(-1.0)))
    @test sol.u[end].ownership == σ && sol.u[end].cell.volume[3] == 0
    @test sol.u[end].cell.kind[3] == sol.u[1].cell.kind[3]
    @test sol.u[end].cell.generation[3] == sol.u[1].cell.generation[3]
    s = sol.stats.lifecycle
    @test (s.creations, s.create_empty) == (0, 1)
    # no free slot: the creation waits
    sol = cc_solve(Lifecycle(cc_none; create = cc_create(2.5)); capacity = 2)
    @test sol.u[end].ownership == σ
    @test sol.stats.lifecycle.create_deferred == 1
end

@testitem "CreateCells: frozen sites, skipped or overwritten" setup = [
    CP_create,
] tags = [:corepotts, :lifecycle] begin
    σ = cc_blocks()
    ball = cc_ball(2.5)
    mask = cc_mask()
    @testset "$(nameof(typeof(alg)))" for alg in (SequentialCPM(), CheckerboardCPM())
        # a static mask: by default the frozen sites keep their owner and are counted
        sol = cc_frozen_solve(
            Lifecycle(cc_none; create = cc_create(2.5)); frozen = mask, alg
        )
        u = sol.u[end]
        want = copy(σ)
        want[ball .& .!mask] .= 3
        @test u.ownership == want
        @test u.cell.volume[3] == count(ball .& .!mask)
        @test u.cell.volume[1:2] == [count(==(c), want) for c in 1:2]
        s = sol.stats.lifecycle
        @test (s.creations, s.create_skipped) == (1, count(ball .& mask))
        # `skip_frozen = (false,)`: the new cell takes them too
        sol = cc_frozen_solve(
            Lifecycle(cc_none; create = cc_create(2.5, false)); frozen = mask, alg
        )
        want = copy(σ)
        want[ball] .= 3
        @test sol.u[end].ownership == want
        @test (sol.stats.lifecycle.creations, sol.stats.lifecycle.create_skipped) == (1, 0)
        # frozen kinds (kind 1: both cells): the new cell takes the medium only
        sol = cc_frozen_solve(
            Lifecycle(cc_none; create = cc_create(2.5)); sys = FrozenKind(1), alg
        )
        u = sol.u[end]
        want = copy(σ)
        want[ball .& (σ .== 0)] .= 3
        @test u.ownership == want
        @test sol.stats.lifecycle.create_skipped == count(ball .& (σ .!= 0))
        sol = cc_frozen_solve(
            Lifecycle(cc_none; create = cc_create(2.5, false)); sys = FrozenKind(1), alg
        )
        want = copy(σ)
        want[ball] .= 3
        @test sol.u[end].ownership == want
        # every site of the ball frozen and skipped: the cell is not born, its slot is
        # unchanged
        sol = cc_frozen_solve(
            Lifecycle(cc_none; create = cc_create(2.5)); frozen = ball, alg
        )
        u = sol.u[end]
        @test u.ownership == σ && u.cell.volume[3] == 0
        @test u.cell.kind[3] == sol.u[1].cell.kind[3]
        @test u.cell.generation[3] == sol.u[1].cell.generation[3]
        s = sol.stats.lifecycle
        @test (s.creations, s.create_empty, s.create_skipped) == (0, 1, count(ball))
    end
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
        # frozen sites on the device: a static mask and frozen kinds, skipped by default
        mask = cc_mask()
        for (kw, keep) in (
                ((; frozen = mask), mask), ((; sys = FrozenKind(1)), σ .!= 0),
            )
            for skip in (true, false)
                sol = cc_frozen_solve(
                    Lifecycle(cc_none; create = cc_create(2.5f0, skip));
                    alg = CheckerboardCPM(), p = gg_params(Float32), backend, kw...
                )
                want = copy(σ)
                want[skip ? (ball .& .!keep) : ball] .= 3
                @test Array(sol.u[end].ownership) == want
                @test sol.stats.lifecycle.create_skipped ==
                    (skip ? count(ball .& keep) : 0)
            end
        end
    end
end
