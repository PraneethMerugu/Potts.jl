# Lags of cell variables, `lag(x, k)`, and windowed means, `window_mean(x, n)`, against a
# host oracle that reads only the saved states: the value of `x` at the MCS boundary `k`
# MCS back, or, for a cell made during the run (a division or `@convert_sites`, possibly in
# a slot a dead cell left), its value at its first boundary, and its value at birth before
# it (D-399; here equal to its current value, which nothing changes between the birth and
# the read: lag_energies_tests.jl reads a value that does change).

@testsetup module CellLagSetup
using PottsDynamics, Test
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))
isdefined(@__MODULE__, :FieldPDE) || include(joinpath(@__DIR__, "shared", "field_pde.jl"))

# Dividing cells and a cell that dies (its slot is reused by a daughter). `u` is a fresh
# draw per cell and MCS, so every lag is a different value; `e` changes every third MCS.
# With `late`, the updates run after the lifecycle, so a daughter reads its lags in the MCS
# it is made. `u` is drawn before the sweep, so the value a lag reads then is the saved one.
# `f` sums a lag over the cells, `bt` averages a truth value, `w1` is a window of one MCS.
@potts_model LagDivide begin
    @structural_parameters begin
        K = 3
        N = 5
        late = false
    end
    @kinds medium A doomed
    @variables begin
        u(cell) = 0.25
        lu(cell) = -1.0
        wm(cell) = -1.0
        n(model) = 0.0
        nwm(model) = -1.0
        e(cell) = 0.0
        le(cell) = -1.0
        we(cell) = -1.0
        f(model) = -1.0
        bt(cell) = -1.0
        w1(cell) = -1.0
    end
    @lattice Lattice((32, 32); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(A) => (volume - 30)^2
        cells(doomed) => 50.0 * volume^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    if late
        @schedule sweep, lifecycle, after_mcs
    end
    @before_mcs u ~ rand()
    @after_mcs Every(3) e ~ Pre(e) + u
    @after_mcs begin
        le ~ lag(e, 2)
        we ~ window_mean(e, 4)
        lu ~ lag(u, K)
        wm ~ window_mean(u, N)
        n ~ Pre(n) + 1
        nwm ~ window_mean(n, N)
        f ~ sum(lag(u, 2) for c in cells)
        bt ~ window_mean(u > 0.5, 4)
        w1 ~ window_mean(u, 1)
    end
    @divide cells(A) when = (volume >= 24) && (rand() < 0.1), along = RandomPlane()
    @sweep Metropolis(; temperature = 4.0)
end

function lag_divide_problem(; T = Float64, K = 3, N = 5, late = false, tspan = (0, 30))
    σ = zeros(Int32, 32, 32)
    σ[4:8, 4:8] .= 1
    σ[20, 20] = 2
    σ[14:18, 20:24] .= 3
    σ[22:26, 6:10] .= 4
    return PottsProblem(
        LagDivide(; name = :ld, K, N, late),
        [ownership => σ, kind => [:A, :doomed, :A, :A]], tspan; T, capacity = 32, seed = 3
    )
end

# A cytoplasm cell whose `sub` sites convert into a new lamellipodium at MCS 3; with
# `late`, the updates run after the conversion (the new cell's `u` is its default then)
@potts_model LagConvert begin
    @structural_parameters late = false
    @kinds medium cytoplasm lamellipodium
    @variables begin
        sub(site) = 0.0
        u(cell) = 0.25
        lu(cell) = -1.0
        wm(cell) = -1.0
    end
    @lattice Lattice((24, 24); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells => (volume - 36)^2
        contacts => 8.0 * (kind != neighbor_kind)
    end
    if late
        @schedule sweep, protrusion, after_mcs
    end
    @before_mcs u ~ rand()
    @after_mcs begin
        lu ~ lag(u, 2)
        wm ~ window_mean(u, 4)
    end
    @convert_sites protrusion clusters(cytoplasm) begin
        to = sibling(lamellipodium)
        at = sub > 0.5
        p = ifelse(mcs == 3, 1.0, 0.0)
    end
    @sweep Metropolis(; temperature = 0.5)
end

# The same conversion, and a division of the new lamellipodium in the MCS it is made when
# its lag reads its current `v` (5, its default), not the free slot's ring (0)
@potts_model LagTrigger begin
    @kinds medium cytoplasm lamellipodium
    @variables begin
        sub(site) = 0.0
        v(cell) = 5.0
    end
    @lattice Lattice((24, 24); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells => (volume - 36)^2
        contacts => 8.0 * (kind != neighbor_kind)
    end
    @after_mcs v ~ Pre(v) + 1
    @convert_sites protrusion clusters(cytoplasm) begin
        to = sibling(lamellipodium)
        at = sub > 0.5
        p = ifelse(mcs == 3, 1.0, 0.0)
    end
    @divide cells(lamellipodium) when = (mcs == 3) && (lag(v, 2) > 2.5)
    @sweep Metropolis(; temperature = 0.5)
end

function lag_convert_problem(M = LagConvert(; name = :lc); T = Float64)
    σ = zeros(Int32, 24, 24)
    σ[5:10, 5:10] .= 1
    sub = zeros(24, 24)
    sub[8, 6:9] .= 1.0
    return PottsProblem(
        M, [ownership => σ, kind => [:cytoplasm], cluster => [1], :sub => sub], (0, 8);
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

# `lag(x, k)` of cell `c` read during the MCS that ends at saved index `m`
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
# index after the cell's first boundary, and with `born` also the MCS a cell is made in
# (when the updates run after the lifecycle). `dk` shifts the oracle's lag (negative
# control).
function lag_pairs(sol, x, lagcol, meancol, k, n; dk = 0, born = false)
    us = sol.u
    lags, means = Tuple{Float64, Float64}[], Tuple{Float64, Float64}[]
    for m in 1:(length(us) - 1)
        vol = host(us[m + 1].cell.volume)
        for c in findall(>(0), vol)
            (born || birth_index(us, c, m) < m) || continue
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

# The pairs of the fold `f` (one per saved index: the cells the fold saw, the lag's oracle
# `dk` off), of the window `bt` of `u > 0.5` and of the window `w1` of one MCS
# (`bt` checks values only: a Bool window gave the same numbers before its sum started in
# Int; only its type stability changed)
function fold_pairs(sol; dk = 0, born = false)
    us = sol.u
    folds, bools, ones = Tuple{Float64, Float64}[], Tuple{Float64, Float64}[],
        Tuple{Float64, Float64}[]
    for m in 1:(length(us) - 1)
        seen = filter(findall(>(0), host(us[m + 1].cell.volume))) do c
            born || birth_index(us, c, m) < m
        end
        push!(
            folds,
            (sum(oracle_lag(us, :u, c, m, 2 + dk) for c in seen), us[m + 1].model.f[1])
        )
        for c in seen
            bs = (oracle_lag(us, :u, c, m, k) > 0.5 for k in 1:3)
            now = host(us[m + 1].cell.u)[c]
            push!(bools, ((sum(bs) + (now > 0.5)) / 4, host(us[m + 1].cell.bt)[c]))
            push!(ones, (now, host(us[m + 1].cell.w1)[c]))
        end
    end
    return folds, bools, ones
end

agree(pairs; rtol) = all(((e, g),) -> isapprox(e, g; rtol, atol = rtol), pairs)

# How the cells were made: divisions, the cells whose slot held a dead cell before, the
# number of (cell, MCS) pairs whose lag reaches back past the cell's first boundary, and
# the cells made during the run (`born`), and of them those in a reused slot
function lag_coverage(sol, k)
    us = sol.u
    reused, early, born, born_reused = 0, 0, 0, 0
    for m in 1:(length(us) - 1)
        for c in findall(>(0), host(us[m + 1].cell.volume))
            b = birth_index(us, c, m)
            again = b > 0 && host(us[b + 1].cell.generation)[c] > 1
            again && m == b + 1 && (reused += 1)
            b > 0 && b < m < b + k && (early += 1)
            b > 0 && b == m && (born += 1; born_reused += again)
        end
    end
    return (; divisions = sol.stats.lifecycle.divisions, reused, early, born, born_reused)
end

# A model that lags or averages something without a history (cases 2, 3 and 6–9), averages
# in @observed (4 and 12) or over a window of 0 (5), lags variables and parameters (10) and
# a minimum image of them (13), or lags `volume` (1, and 11, a window of one MCS), which has
# a history since D-399
@potts_model LagRefused begin
    @structural_parameters case = 1
    @kinds medium A
    @parameters k0 = 2.0
    @variables begin
        u(cell) = 0.0
        r(cell)::CellRef
        q(cell) = 0.0
        n(model) = 0.0
    end
    @lattice Lattice((8, 8))
    if case == 1
        @after_mcs q ~ lag(volume, 2)
    elseif case == 2
        @after_mcs q ~ window_mean(integral(1.0), 3)
    elseif case == 3
        @after_mcs q ~ lag(r, 2)
    elseif case == 4
        @observed w(cell) ~ window_mean(u, 3)
    elseif case == 5
        @after_mcs q ~ window_mean(u, 0)
    elseif case == 6
        @after_mcs n ~ window_mean(mcs, 3)
    elseif case == 7
        @after_mcs q ~ lag(centroid(1), 2)
    elseif case == 8
        @after_mcs q ~ lag(u[r], 2)
    elseif case == 9
        @after_mcs q ~ lag(id + u, 2)
    elseif case == 11
        @after_mcs q ~ window_mean(volume, 1)
    elseif case == 12
        @observed v(cell) ~ window_mean(u, 1)
    elseif case == 13
        @after_mcs q ~ lag(minimum_image(u - 1.0, 1), 2)
    else
        @after_mcs q ~ lag(k0 * u + n + 1, 2)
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

# A field stored in Float64 whatever the problem's type, and its windowed mean
module LagWidePDE
    using ..FieldPDE
    @variables c(..) [lattice_storage = Float64]
    function wide()
        @parameters Dc = 0.2
        C = c(t, x, y)
        return pdesys(
            [Dt(C) ~ Dc * laplacian(C) - 0.125 * C + 0.01], [c(0, x, y) ~ 0.0], (12, 10),
            [C], [Dc]
        )
    end
end
@potts_model LagWide begin
    @kinds medium A
    @variables wc(site) = 0.0
    @lattice Lattice((12, 10); boundary = Closed())
    @energy cells(A) => (volume - 9.0)^2
    @fields c = LagWidePDE.wide()
    @after_mcs wc ~ window_mean(c, 3)
    @sweep Metropolis(; temperature = 1.0)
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
        lags, means = lag_pairs(sol, :u, :lu, :wm, 3, 5)
        @test length(lags) > 100
        @test agree(lags; rtol = 1.0e-12) && agree(means; rtol = 1.0e-12)
        # negative controls: the oracle one MCS off disagrees
        for dk in (-1, 1)
            l, w = lag_pairs(sol, :u, :lu, :wm, 3, 5; dk)
            @test !agree(l; rtol = 1.0e-6) && !agree(w; rtol = 1.0e-6)
        end
        # a variable written every third MCS: the window still counts MCS
        lags, means = lag_pairs(sol, :e, :le, :we, 2, 4)
        @test agree(lags; rtol = 1.0e-12) && agree(means; rtol = 1.0e-12)
        @test !agree(first(lag_pairs(sol, :e, :le, :we, 2, 4; dk = 1)); rtol = 1.0e-6)
        # a model variable's mean: n = m after m MCS, the initial 0 before the run
        for (m, u) in enumerate(sol.u[2:end])
            @test u.model.nwm[1] ≈ sum(max(m - k, 0) for k in 0:4) / 5
        end
        # a lag in a fold over cells, a window of a truth value and a window of one MCS
        folds, bools, ones = fold_pairs(sol)
        @test agree(folds; rtol = 1.0e-12) && agree(bools; rtol = 1.0e-12)
        @test agree(ones; rtol = 1.0e-12)
        @test !agree(first(fold_pairs(sol; dk = 1)); rtol = 1.0e-6)
        @test any(((e, _),) -> 0 < e < 1, bools)
    end
end

@testitem "cell lags in the MCS a cell is made" setup = [CellLagSetup] tags = [
    :potts, :symbolic,
] begin
    # updates after the lifecycle: a daughter, also in a dead cell's slot, reads its current
    # value, not the slot's old ring
    @testset "$(nameof(typeof(alg)))" for alg in (SequentialCPM(), CheckerboardCPM())
        sol = solve(lag_divide_problem(; late = true), alg; saveat = 1)
        cov = lag_coverage(sol, 3)
        @test cov.born >= 3 && cov.born_reused >= 1
        lags, means = lag_pairs(sol, :u, :lu, :wm, 3, 5; born = true)
        @test agree(lags; rtol = 1.0e-12) && agree(means; rtol = 1.0e-12)
        l, _ = lag_pairs(sol, :u, :lu, :wm, 3, 5; dk = 1, born = true)
        @test !agree(l; rtol = 1.0e-6)
        folds, bools, _ = fold_pairs(sol; born = true)
        @test agree(folds; rtol = 1.0e-12) && agree(bools; rtol = 1.0e-12)
        @test !agree(first(fold_pairs(sol; dk = 1, born = true)); rtol = 1.0e-6)
    end
    # updates after a conversion: the new cell reads its current value
    sol = solve(
        lag_convert_problem(LagConvert(; name = :lc, late = true)), SequentialCPM();
        saveat = 1
    )
    @test lag_coverage(sol, 2).born == 1
    lags, means = lag_pairs(sol, :u, :lu, :wm, 2, 4; born = true)
    @test agree(lags; rtol = 1.0e-12) && agree(means; rtol = 1.0e-12)
    # a division condition reads the lag of a cell converted earlier in the same MCS
    sol = solve(lag_convert_problem(LagTrigger(; name = :lt)), SequentialCPM(); saveat = 1)
    @test count(>(0), sol.u[4].cell.volume) == 1 && count(>(0), sol.u[5].cell.volume) == 3
end

@testitem "cell lags of cells made by @convert_sites" setup = [CellLagSetup] tags = [
    :potts, :symbolic,
] begin
    sol = solve(lag_convert_problem(), SequentialCPM(); saveat = 1)
    @test count(>(0), sol.u[end].cell.volume) == 2
    lags, means = lag_pairs(sol, :u, :lu, :wm, 2, 4)
    @test agree(lags; rtol = 1.0e-12) && agree(means; rtol = 1.0e-12)
    l, _ = lag_pairs(sol, :u, :lu, :wm, 2, 4; dk = 1)
    @test !agree(l; rtol = 1.0e-6)
end

@testitem "cell lags: depth, number types and refusals" setup = [CellLagSetup] tags = [
    :potts, :symbolic,
] begin
    # one ring per lagged variable, as deep as its largest lag (here n - 1), at capacity
    p = lag_divide_problem(; K = 2, N = 7)
    @test size(p.u0.history.u) == (32, 6) && size(p.u0.history.n) == (1, 6)
    # Float32 on the CPU, against the same oracle
    sol = solve(lag_divide_problem(; T = Float32), CheckerboardCPM(); saveat = 1)
    @test eltype(sol.u[end].history.u) == Float32
    lags, means = lag_pairs(sol, :u, :lu, :wm, 3, 5)
    @test agree(lags; rtol = 1.0e-6) && agree(means; rtol = 1.0e-5)
    # a Float64 field in a Float32 problem: the mean is taken in Float64 and rounded once.
    # The field steps after the updates, so they read it as of the previous boundary.
    σ = zeros(Int32, 12, 10)
    σ[4:6, 4:6] .= 1
    p = PottsProblem(
        LagWide(; name = :w), [ownership => σ, kind => [:A]], (0, 6); T = Float32
    )
    sol = solve(p, SequentialCPM(); saveat = 1)
    c(m) = sol.u[max(m, 0) + 1].site.c
    @test eltype(sol.u[end].history.c) == Float64 && maximum(c(5)) > 0.01
    @test all(
        isapprox(
            sol.u[m + 1].site.wc, Float32.((c(m - 1) .+ c(m - 1) .+ c(m - 2)) ./ 3);
            rtol = 1.0e-6
        ) for m in 1:6
    )
    # quantities without a history, a window of 0, and the mean in @observed
    for (case, token) in (
            (2, "integral"), (3, "reference"), (4, "@observed"), (6, "`mcs` has none"),
            (7, "`centroid(…)` has none"), (8, "reference"), (9, "`id` has none"),
            (12, "@observed"),
        )
        e = lag_refusal(case)
        @test e isa PottsDynamics.PottsCompileError && occursin(token, sprint(showerror, e))
    end
    @test lag_refusal(5) isa ArgumentError
    # variables, parameters and constants are fine, and `volume` has a ring (D-399)
    @test lag_refusal(10) === nothing && lag_refusal(13) === nothing
    @test lag_refusal(1) === nothing && lag_refusal(11) === nothing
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
    lags, means = lag_pairs(sol, :u, :lu, :wm, 3, 5)
    @test agree(lags; rtol = 1.0e-6) && agree(means; rtol = 1.0e-5)
    l, w = lag_pairs(sol, :u, :lu, :wm, 3, 5; dk = 1)
    @test !agree(l; rtol = 1.0e-4) && !agree(w; rtol = 1.0e-4)
    folds, bools, ones = fold_pairs(sol)
    @test agree(folds; rtol = 1.0e-5) && agree(bools; rtol = 1.0e-6)
    @test agree(ones; rtol = 1.0e-6) && eltype(sol.u[end].cell.bt) == Float32
    # updates after the lifecycle: reads in the MCS a cell is made
    sol = solve(
        lag_divide_problem(; T = Float32, late = true), CheckerboardCPM(); backend,
        saveat = 1
    )
    @test lag_coverage(sol, 3).born >= 3
    lags, means = lag_pairs(sol, :u, :lu, :wm, 3, 5; born = true)
    @test agree(lags; rtol = 1.0e-6) && agree(means; rtol = 1.0e-5)
    sol = solve(lag_convert_problem(; T = Float32), CheckerboardCPM(); backend, saveat = 1)
    lags, means = lag_pairs(sol, :u, :lu, :wm, 2, 4)
    @test agree(lags; rtol = 1.0e-6) && agree(means; rtol = 1.0e-5)
end

@testitem "lag(x, k): the two-argument `Pre(x, k)` is refused with the new name \
    (D-394)" tags = [:potts, :symbolic] begin
    using PottsDynamics
    function build_err(upd)
        mod = Module(:LagRename)
        Core.eval(mod, :(using PottsDynamics))
        ex = quote
            @potts_model LagRn begin
                @kinds medium A
                @variables begin
                    u(cell) = 0.25
                    v(cell) = 0.0
                end
                @lattice Lattice((12, 12))
                @energy cells => (volume - 9.0)^2
                @after_mcs $upd
                @sweep Metropolis(; temperature = 1.0)
            end
            LagRn(; name = :m)
        end
        return try
            Core.eval(mod, ex)
            "built"
        catch err
            while err isa LoadError
                err = err.error
            end
            sprint(showerror, err)
        end
    end
    @test build_err(:(v ~ lag(u, 2))) == "built"
    @test build_err(:(v ~ window_mean(u, 3))) == "built"
    # one-argument `Pre(x)` (MTK's, the value before the update) stays
    @test build_err(:(v ~ Pre(v) + u)) == "built"
    e = build_err(:(v ~ Pre(u, 2)))
    @test occursin("`lag(u, 2)`", e) && !occursin("MethodError", e) || (println(e); false)
    # a lag names its depth: `lag(u)` and a non-integer depth state the form
    e = build_err(:(v ~ lag(u)))
    @test occursin("`lag(u, k)`", e) && !occursin("MethodError", e) || (println(e); false)
    e = build_err(:(v ~ lag(u, 1.5)))
    @test occursin("integer", e) && !occursin("MethodError", e) || (println(e); false)
    # `lag` is a DSL name: a variable may not take it
    mod = Module(:LagReserved)
    Core.eval(mod, :(using PottsDynamics))
    @test_throws "lag" Core.eval(
        mod, :(
            @potts_model LagVar begin
                @kinds medium A
                @variables lag(cell) = 0.0
                @lattice Lattice((12, 12))
                @energy cells => (volume - 9.0)^2
                @sweep Metropolis(; temperature = 1.0)
            end
        )
    )
end
