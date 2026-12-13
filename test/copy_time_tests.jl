# Copy-scope `time` (P6.4a, R1): drives, constraints, on-copy updates and a copy-scope
# temperature read `time = mcs × mcs_duration`, with `mcs` the number of completed MCS.

@testsetup module CopyTimeSetup
using Potts, Test
using Potts: CorePotts

# `time` read by an on-copy update, a drive, a constraint and the temperature; with
# `mcs_duration = 0.5` the n-th MCS reads (n − 1) / 2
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
    @constraint time >= 0.0
    @on_copy m[target] ~ time
    @sweep Metropolis(; temperature = 6.0 + 0.0 * time, mcs_duration = 0.5)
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
    @constraint 0.5 * mcs >= 0.0
    @on_copy m[target] ~ 0.5 * mcs
    @sweep Metropolis(; temperature = 6.0 + 0.0 * (0.5 * mcs), mcs_duration = 0.5)
end

# negative control: `time` in an energy
@potts_model TimeInEnergy begin
    @kinds medium A
    @lattice Lattice((8, 8))
    @energy cells(A) => time * (volume - 4.0)^2
    @sweep Metropolis(; temperature = 1.0, mcs_duration = 0.5)
end

function copy_time_problem(model, n; w = 0.0)
    σ = zeros(Int32, 16, 16)
    σ[3:7, 3:7] .= 1
    σ[10:14, 9:13] .= 2
    return PottsProblem(
        model(; name = :copy_time), [ownership => σ, kind => [:A, :A], :w => w], (0, n);
        seed = 3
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
        ts = [Set(filter(>=(0), u.site.m)) for u in sol.u]
        # before the run: never written
        @test isempty(ts[1])
        # the n-th MCS writes (n − 1) × 0.5
        @test ts[2] == Set([0.0]) && ts[3] ⊆ Set([0.0, 0.5]) && 0.5 in ts[3]
        @test ts[4] ⊆ Set([0.0, 0.5, 1.0]) && maximum(ts[4]) == 1.0
    end
end

@testitem "copy-scope `time` equals `mcs_duration * mcs` in a drive" setup = [
    CopyTimeSetup,
] tags = [:potts, :symbolic] begin
    # a drive that depends on `time`: the same seed gives the same run as the model that
    # writes `0.5 * mcs`; a `time` bound to `mcs` (a wrong clock) would differ
    algs = (SequentialCPM(; proposal = Moore(1)), CheckerboardCPM(; proposal = Moore(1)))
    for alg in algs
        a = solve(copy_time_problem(CopyTime, 6; w = 3.0), alg)
        b = solve(copy_time_problem(CopyTimeByMcs, 6; w = 3.0), alg)
        @test a.u[end].ownership == b.u[end].ownership
        @test a.u[end].site.m == b.u[end].site.m
        # the drive acts: without it the run differs
        c = solve(copy_time_problem(CopyTime, 6; w = 0.0), alg)
        @test c.u[end].ownership != a.u[end].ownership
    end
end

@testitem "copy-scope `time` is 0 outside a run; energies refuse it" setup = [
    CopyTimeSetup,
] tags = [:potts, :symbolic] begin
    # the host hook: `time` is 0, as `mcs`
    prob = copy_time_problem(CopyTime, 3; w = 3.0)
    lat = prob.lattice
    t, s = (8, 5), (7, 5)
    prop = CorePotts.Proposal(
        CorePotts.linear_index(lat, t), CorePotts.linear_index(lat, s), t, 1,
        prob.u0.ownership[t...], prob.u0.ownership[s...]
    )
    @test prob.f.delta_H(prob.u0, prob.p, prop, Potts._host_ctx(prob)) ==
        energy_change(prob, prob.u0, prop)
    # an energy is a state function: it has no clock
    err = try
        mtkcompile(TimeInEnergy(; name = :bad))
        nothing
    catch e
        e
    end
    @test err isa Potts.PottsCompileError
    @test occursin("`time`", sprint(showerror, err))
end
