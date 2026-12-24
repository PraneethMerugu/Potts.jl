# Copy-scope `time` (P6.4a, R1): drives, constraints, on-copy updates and a copy-scope
# temperature read `time = mcs × mcs_duration`, with `mcs` the MCS index (the number of MCS
# since MCS 0, not since the start of `tspan`).

@testsetup module CopyTimeSetup
using PottsDynamics, Test
using PottsDynamics: CorePotts

# `time` read by an on-copy update, a drive and the temperature; with `mcs_duration = 0.5`
# the MCS with index n reads n / 2
@potts_model CopyTime begin
    @kinds medium A
    @parameters w = 0.0
    @variables m(site) = -1.0
    @lattice Lattice((16, 16); boundary = (Periodic(), Closed()))
    @energy begin
        cells(A) => (volume - 20.0)^2
        contacts => 2.0 * (kind != neighbor_kind)
    end
    @drive copy => w * time * direction[1]
    @on_copy m[target] ~ time
    @sweep Metropolis(; temperature = 6.0 + time, mcs_duration = 0.5)
end

# the same model with `time` written out as `0.5 * mcs`
@potts_model CopyTimeByMcs begin
    @kinds medium A
    @parameters w = 0.0
    @variables m(site) = -1.0
    @lattice Lattice((16, 16); boundary = (Periodic(), Closed()))
    @energy begin
        cells(A) => (volume - 20.0)^2
        contacts => 2.0 * (kind != neighbor_kind)
    end
    @drive copy => w * (0.5 * mcs) * direction[1]
    @on_copy m[target] ~ 0.5 * mcs
    @sweep Metropolis(; temperature = 6.0 + 0.5 * mcs, mcs_duration = 0.5)
end

# the same model at a constant temperature (control: the temperature's `time` acts)
@potts_model CopyTimeFlat begin
    @kinds medium A
    @parameters w = 0.0
    @variables m(site) = -1.0
    @lattice Lattice((16, 16); boundary = (Periodic(), Closed()))
    @energy begin
        cells(A) => (volume - 20.0)^2
        contacts => 2.0 * (kind != neighbor_kind)
    end
    @drive copy => w * time * direction[1]
    @on_copy m[target] ~ time
    @sweep Metropolis(; temperature = 6.0, mcs_duration = 0.5)
end

# a constraint on `time`: every copy after MCS 0 is refused
@potts_model CopyTimeGate begin
    @kinds medium A
    @parameters w = 0.0
    @variables m(site) = -1.0
    @lattice Lattice((16, 16); boundary = (Periodic(), Closed()))
    @energy begin
        cells(A) => (volume - 20.0)^2
        contacts => 2.0 * (kind != neighbor_kind)
    end
    @constraint time <= 0.0
    @on_copy m[target] ~ time
    @sweep Metropolis(; temperature = 6.0, mcs_duration = 0.5)
end

# `mcs_duration = 0.1`, not a binary fraction: the Float32 clock is
# `Float32(mcs) * 0.1f0`, rounded once in Float32
@potts_model CopyTimeTenth begin
    @kinds medium A
    @parameters w = 0.0
    @variables m(site) = -1.0
    @lattice Lattice((16, 16); boundary = (Periodic(), Closed()))
    @energy begin
        cells(A) => (volume - 20.0)^2
        contacts => 2.0 * (kind != neighbor_kind)
    end
    @drive copy => w * time * direction[1]
    @on_copy m[target] ~ time
    @sweep Metropolis(; temperature = 6.0, mcs_duration = 0.1)
end

# negative control: `time` in an energy
@potts_model TimeInEnergy begin
    @kinds medium A
    @lattice Lattice((8, 8))
    @energy cells(A) => time * (volume - 4.0)^2
    @sweep Metropolis(; temperature = 1.0, mcs_duration = 0.5)
end

function copy_time_problem(model, n; w = 0.0, tspan = (0, n), kw...)
    σ = zeros(Int32, 16, 16)
    σ[3:7, 3:7] .= 1
    σ[10:14, 9:13] .= 2
    return PottsProblem(
        model(; name = :copy_time), [ownership => σ, kind => [:A, :A], :w => w], tspan;
        seed = 3, kw...
    )
end

# the two solvers, with the same proposal relation
const ALGS = (SequentialCPM(; proposal = Moore(1)), CheckerboardCPM(; proposal = Moore(1)))

# the values that on-copy updates wrote (the field starts at -1)
written(u) = Set(filter(>=(0), u.site.m))

# a copy from `s` to `t` on the problem's initial state
function copy_proposal(prob, t, s)
    lat = prob.lattice
    return CorePotts.Proposal(
        CorePotts.linear_index(lat, t), CorePotts.linear_index(lat, s), t, 1,
        prob.u0.ownership[t...], prob.u0.ownership[s...]
    )
end
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "copy-scope `time` is mcs × mcs_duration (on-copy readback)" setup = [
    CopyTimeSetup,
] tags = [:potts, :symbolic] begin
    for alg in (
            SequentialCPM(; proposal = Moore(1)),
            CheckerboardCPM(; proposal = Moore(1)),
            SequentialCPM(; skip_interior = true, proposal = Moore(1)),
        )
        sol = solve(copy_time_problem(CopyTime, 3), alg; saveat = 1)
        ts = written.(sol.u)
        # before the run: never written
        @test isempty(ts[1])
        # the MCS with index n writes n × 0.5
        @test ts[2] == Set([0.0]) && ts[3] ⊆ Set([0.0, 0.5]) && 0.5 in ts[3]
        @test ts[4] ⊆ Set([0.0, 0.5, 1.0]) && maximum(ts[4]) == 1.0
    end
end

@testitem "copy-scope `time` counts from MCS 0, not from the start of tspan" setup = [
    CopyTimeSetup,
] tags = [:potts, :symbolic] begin
    for alg in ALGS
        # tspan (2, 4): the first MCS has index 2, so it writes 2 × 0.5
        sol = solve(copy_time_problem(CopyTime, 4; tspan = (2, 4)), alg; saveat = 1)
        @test sol.t == [2, 3, 4]
        @test isempty(written(sol.u[1]))
        @test written(sol.u[2]) == Set([1.0])
        @test written(sol.u[3]) ⊆ Set([1.0, 1.5]) && 1.5 in written(sol.u[3])
        # `reinit!` at MCS 3: the next MCS writes 3 × 0.5
        integ = init(copy_time_problem(CopyTime, 4; tspan = (2, 4)), alg)
        step!(integ)
        reinit!(integ; t0 = 3)
        step!(integ)
        @test integ.t == 4
        @test written(current_state(integ)) == Set([1.5])
    end
end

@testitem "copy-scope `time` equals `mcs_duration * mcs` (drive, temperature)" setup = [
    CopyTimeSetup,
] tags = [:potts, :symbolic] begin
    # the drive and the temperature read `time`: the same seed gives the same run as the
    # model that writes `0.5 * mcs`; a `time` bound to `mcs` (a wrong clock) would differ
    for alg in ALGS, w in (0.0, 3.0)
        a = solve(copy_time_problem(CopyTime, 6; w), alg)
        b = solve(copy_time_problem(CopyTimeByMcs, 6; w), alg)
        @test a.u[end].ownership == b.u[end].ownership
        @test a.u[end].site.m == b.u[end].site.m
    end
    for alg in ALGS
        a = solve(copy_time_problem(CopyTime, 6; w = 3.0), alg)
        # the drive acts: without it the run differs
        c = solve(copy_time_problem(CopyTime, 6; w = 0.0), alg)
        @test c.u[end].ownership != a.u[end].ownership
        # the temperature's `time` acts: at a constant temperature the run differs
        f = solve(copy_time_problem(CopyTimeFlat, 6; w = 3.0), alg)
        @test f.u[end].ownership != a.u[end].ownership
    end
end

@testitem "copy-scope `time` in a constraint" setup = [CopyTimeSetup] tags = [
    :potts, :symbolic,
] begin
    # `time <= 0.0`: MCS 0 copies, every later MCS is refused
    for alg in ALGS
        sol = solve(copy_time_problem(CopyTimeGate, 3), alg; saveat = 1)
        @test sol.u[2].ownership != sol.u[1].ownership
        @test sol.u[4].ownership == sol.u[3].ownership == sol.u[2].ownership
        @test written(sol.u[4]) == Set([0.0])
        # control: without the constraint, MCS 1 and 2 copy
        free = solve(copy_time_problem(CopyTimeFlat, 3), alg; saveat = 1)
        @test free.u[4].ownership != free.u[2].ownership
    end
end

@testitem "copy-scope `time` at Float32" setup = [CopyTimeSetup] tags = [
    :potts, :symbolic,
] begin
    using InteractiveUtils: code_llvm
    p32 = copy_time_problem(CopyTimeTenth, 10; w = 3.0, T = Float32)
    @test eltype(p32.u0.site.m) === Float32
    prop = copy_proposal(p32, (8, 5), (7, 5))
    ctx = PottsDynamics._host_ctx(p32)
    @test p32.f.delta_H(p32.u0, p32.p, prop, ctx) isa Float32
    # no double in the LLVM of the ΔH entry point (the Float32 idiom of the contact tests);
    # the bitwise readback below is the check that a Float64 clock constant fails
    io = IOBuffer()
    code_llvm(io, p32.f.delta_H, typeof.((p32.u0, p32.p, prop, ctx)); debuginfo = :none)
    @test !occursin("double", String(take!(io)))
    # the on-copy readback, bitwise: the MCS with index n writes Float32(n) * 0.1f0
    sol = solve(p32, SequentialCPM(; proposal = Moore(1)); saveat = 1)
    for n in 0:9
        t = Float32(n) * 0.1f0
        @test any(x -> x === t, sol.u[n + 2].site.m)
        @test written(sol.u[n + 2]) ⊆ Set(Float32(k) * 0.1f0 for k in 0:n)
    end
end

@testitem "copy-scope `time` is 0 outside a run; energies refuse it" setup = [
    CopyTimeSetup,
] tags = [:potts, :symbolic] begin
    # the host hook: `time` is 0, as `mcs`
    prob = copy_time_problem(CopyTime, 3; w = 3.0)
    prop = copy_proposal(prob, (8, 5), (7, 5))
    @test prob.f.delta_H(prob.u0, prob.p, prop, PottsDynamics._host_ctx(prob)) ==
        energy_change(prob, prob.u0, prop)
    # an energy is a state function: it has no clock
    err = try
        mtkcompile(TimeInEnergy(; name = :bad))
        nothing
    catch e
        e
    end
    @test err isa PottsDynamics.PottsCompileError
    @test occursin("`time`", sprint(showerror, err))
end
