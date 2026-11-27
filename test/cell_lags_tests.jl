# Lags of cell variables, `Pre(x, k)`, and windowed means, `window_mean(x, n)`, against a
# host oracle that reads only the saved states: the value of `x` at the MCS boundary `k`
# MCS back, or, for a cell made during the run (a division or `@convert`, possibly in a
# slot a dead cell left), its value at its first boundary.

@testsetup module CellLagSetup
using Potts, Test
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))

# Dividing cells and a cell that dies (its slot is reused by a daughter). `u` is a fresh
# draw per cell and MCS, so every lag is a different value.
@potts_model LagDivide begin
    @structural_parameters begin
        K = 3
        N = 5
    end
    @kinds medium A doomed
    @variables begin
        u(cell) = 0.25
        lag(cell) = -1.0
        wm(cell) = -1.0
        n(model) = 0.0
        nwm(model) = -1.0
    end
    @lattice Lattice((32, 32); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(A) => (volume - 30)^2
        cells(doomed) => 50.0 * volume^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @after_mcs begin
        u ~ rand()
        lag ~ Pre(u, K)
        wm ~ window_mean(u, N)
        n ~ Pre(n) + 1
        nwm ~ window_mean(n, N)
    end
    @divide cells(A) when = (volume >= 24) && (rand() < 0.1), along = RandomPlane()
    @sweep Metropolis(; temperature = 4.0)
end

function lag_divide_problem(; T = Float64, K = 3, N = 5, tspan = (0, 30))
    σ = zeros(Int32, 32, 32)
    σ[4:8, 4:8] .= 1
    σ[20, 20] = 2
    σ[14:18, 20:24] .= 3
    σ[22:26, 6:10] .= 4
    return PottsProblem(
        LagDivide(; name = :ld, K, N),
        [ownership => σ, kind => [:A, :doomed, :A, :A]], tspan; T, capacity = 32, seed = 3
    )
end

# A cytoplasm cell whose `sub` sites convert into a new lamellipodium at MCS 3
@potts_model LagConvert begin
    @kinds medium cytoplasm lamellipodium
    @variables begin
        sub(site) = 0.0
        u(cell) = 0.25
        lag(cell) = -1.0
        wm(cell) = -1.0
    end
    @lattice Lattice((24, 24); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells => (volume - 36)^2
        contacts => 8.0 * (kind != neighbor_kind)
    end
    @after_mcs begin
        u ~ rand()
        lag ~ Pre(u, 2)
        wm ~ window_mean(u, 4)
    end
    @convert protrusion clusters(cytoplasm) begin
        to = sibling(lamellipodium)
        at = sub > 0.5
        p = ifelse(mcs == 3, 1.0, 0.0)
    end
    @sweep Metropolis(; temperature = 0.5)
end

function lag_convert_problem(; T = Float64)
    σ = zeros(Int32, 24, 24)
    σ[5:10, 5:10] .= 1
    sub = zeros(24, 24)
    sub[8, 6:9] .= 1.0
    return PottsProblem(
        LagConvert(; name = :lc),
        [ownership => σ, kind => [:cytoplasm], cluster => [1], :sub => sub], (0, 8);
        T, capacity = 4, seed = 1
    )
end

host(a) = Array(a)

# The saved index (0 = the initial state) of the first boundary of the cell in slot `c` at
# saved index `m`: the earliest index from which the slot holds the same generation, alive
function birth_index(us, c, m)
    g = host(us[m + 1].cell.generation)[c]
    b = m
    while b > 0 && host(us[b].cell.generation)[c] == g && host(us[b].cell.volume)[c] > 0
        b -= 1
    end
    return b
end

# `Pre(x, k)` of cell `c` read during the MCS that ends at saved index `m`
function oracle_lag(us, x, c, m, k)
    j = max(m - k, birth_index(us, c, m))
    return host(getfield(us[j + 1].cell, x))[c]
end

# `window_mean(x, n)` of cell `c` written in the MCS that ends at saved index `m`
function oracle_mean(us, x, c, m, n)
    now = host(getfield(us[m + 1].cell, x))[c]
    return (now + sum(oracle_lag(us, x, c, m, k) for k in 1:(n - 1); init = zero(now))) / n
end

# Every (expected, got) pair of the lag and the mean columns: each live cell, each saved
# index after the cell's first boundary. `dk` shifts the oracle's lag (negative control).
function lag_pairs(sol, x, lagcol, meancol, k, n; dk = 0)
    us = sol.u
    lags, means = Tuple{Float64, Float64}[], Tuple{Float64, Float64}[]
    for m in 1:(length(us) - 1)
        vol = host(us[m + 1].cell.volume)
        for c in findall(>(0), vol)
            birth_index(us, c, m) < m || continue
            push!(
                lags, (
                    oracle_lag(us, x, c, m, k + dk),
                    host(getfield(us[m + 1].cell, lagcol))[c],
                )
            )
            push!(
                means, (
                    oracle_mean(us, x, c, m, n + dk),
                    host(getfield(us[m + 1].cell, meancol))[c],
                )
            )
        end
    end
    return lags, means
end

agree(pairs; rtol) = all(((e, g),) -> isapprox(e, g; rtol, atol = rtol), pairs)

# How the cells were made: divisions, the cells whose slot held a dead cell before, and
# the number of (cell, MCS) pairs whose lag reaches back past the cell's first boundary
function lag_coverage(sol, k)
    us = sol.u
    reused, early = 0, 0
    for m in 1:(length(us) - 1)
        for c in findall(>(0), host(us[m + 1].cell.volume))
            b = birth_index(us, c, m)
            b > 0 && m == b + 1 && host(us[b + 1].cell.generation)[c] > 1 &&
                (reused += 1)
            b > 0 && b < m < b + k && (early += 1)
        end
    end
    return (; divisions = sol.stats.lifecycle.divisions, reused, early)
end

# A model that lags or averages something without a history (cases 1–3), averages in
# @observed (4) or over a window of 0 (5)
@potts_model LagRefused begin
    @structural_parameters case = 1
    @kinds medium A
    @variables begin
        u(cell) = 0.0
        r(cell)::CellRef
        q(cell) = 0.0
    end
    @lattice Lattice((8, 8))
    if case == 1
        @after_mcs q ~ Pre(volume, 2)
    elseif case == 2
        @after_mcs q ~ window_mean(integral(1.0), 3)
    elseif case == 3
        @after_mcs q ~ Pre(r, 2)
    elseif case == 4
        @observed w(cell) ~ window_mean(u, 3)
    else
        @after_mcs q ~ window_mean(u, 0)
    end
    @sweep Metropolis(; temperature = 1.0)
end
function lag_refusal(case)
    try
        mtkcompile(LagRefused(; name = :r, case))
        return nothing
    catch e
        return e isa LoadError ? e.error : e
    end
end

include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "cell lags and windowed means against a host oracle" setup = [
    CellLagSetup,
] tags = [:potts, :symbolic] begin
    @testset "$(nameof(typeof(alg)))" for alg in (SequentialCPM(), CheckerboardCPM())
        sol = solve(lag_divide_problem(), alg; saveat = 1)
        cov = lag_coverage(sol, 3)
        # the run makes cells, reuses a dead cell's slot, and reads lags of young cells
        @test cov.divisions >= 3 && cov.reused >= 1 && cov.early >= 3
        lags, means = lag_pairs(sol, :u, :lag, :wm, 3, 5)
        @test length(lags) > 100
        @test agree(lags; rtol = 1.0e-12) && agree(means; rtol = 1.0e-12)
        # negative controls: the oracle one MCS off disagrees
        for dk in (-1, 1)
            l, w = lag_pairs(sol, :u, :lag, :wm, 3, 5; dk)
            @test !agree(l; rtol = 1.0e-6) && !agree(w; rtol = 1.0e-6)
        end
        # a model variable's mean: n = m after m MCS, the initial 0 before the run
        for (m, u) in enumerate(sol.u[2:end])
            @test u.model.nwm[1] ≈ sum(max(m - k, 0) for k in 0:4) / 5
        end
    end
end

@testitem "cell lags of cells made by @convert" setup = [CellLagSetup] tags = [
    :potts, :symbolic,
] begin
    sol = solve(lag_convert_problem(), SequentialCPM(); saveat = 1)
    @test count(>(0), sol.u[end].cell.volume) == 2
    lags, means = lag_pairs(sol, :u, :lag, :wm, 2, 4)
    @test agree(lags; rtol = 1.0e-12) && agree(means; rtol = 1.0e-12)
    l, _ = lag_pairs(sol, :u, :lag, :wm, 2, 4; dk = 1)
    @test !agree(l; rtol = 1.0e-6)
end

@testitem "cell lags: depth, Float32 and refusals" setup = [CellLagSetup] tags = [
    :potts, :symbolic,
] begin
    # one ring per lagged variable, as deep as its largest lag (here n - 1), at capacity
    p = lag_divide_problem(; K = 2, N = 7)
    @test size(p.u0.history.u) == (32, 6) && size(p.u0.history.n) == (1, 6)
    # Float32 on the CPU, against the same oracle
    sol = solve(lag_divide_problem(; T = Float32), CheckerboardCPM(); saveat = 1)
    @test eltype(sol.u[end].history.u) == Float32
    lags, means = lag_pairs(sol, :u, :lag, :wm, 3, 5)
    @test agree(lags; rtol = 1.0e-6) && agree(means; rtol = 1.0e-5)
    # quantities without a history, a window of 0, and the mean in @observed
    for (case, token) in
        ((1, "has none"), (2, "integral"), (3, "reference"), (4, "@observed"))
        e = lag_refusal(case)
        @test e isa Potts.PottsCompileError && occursin(token, sprint(showerror, e))
    end
    @test lag_refusal(5) isa ArgumentError
end

@testitem "cell lags and windowed means on the device (Float32)" setup = [
    CellLagSetup,
] tags = [:potts, :gpu, :device] begin
    backend = PottsDevices.device_backend()
    sol = solve(
        lag_divide_problem(; T = Float32), CheckerboardCPM(); backend, saveat = 1
    )
    cov = lag_coverage(sol, 3)
    @test cov.divisions >= 3 && cov.early >= 3
    lags, means = lag_pairs(sol, :u, :lag, :wm, 3, 5)
    @test agree(lags; rtol = 1.0e-6) && agree(means; rtol = 1.0e-5)
    l, w = lag_pairs(sol, :u, :lag, :wm, 3, 5; dk = 1)
    @test !agree(l; rtol = 1.0e-4) && !agree(w; rtol = 1.0e-4)
    sol = solve(lag_convert_problem(; T = Float32), CheckerboardCPM(); backend, saveat = 1)
    lags, means = lag_pairs(sol, :u, :lag, :wm, 2, 4)
    @test agree(lags; rtol = 1.0e-6) && agree(means; rtol = 1.0e-5)
end
