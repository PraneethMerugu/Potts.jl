# Proposal laws and `attempts` from the symbolic front end (D-358): `@neighborhoods
# proposal = UnlikeNeighbor(…)`, `@sweep …(; attempts = k)`, the fingerprint, and the
# refusals. The statistical checks of the laws are in
# lib/CorePotts/test/proposal_laws_tests.jl.

@testsetup module LawsSetup
using PottsDynamics, Test
using PottsDynamics.Layouts
using SciMLBase: ReturnCode

@potts_model LawsUnlike begin
    @kinds medium cell
    @lattice Lattice((12, 12); neighborhood = Moore(1))
    @neighborhoods proposal = UnlikeNeighbor(Moore(1))
    @energy begin
        Volume(cell; target = 16.0, strength = 1.0)
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @sweep Metropolis(; temperature = 4.0, attempts = 3)
end

@potts_model LawsUniform begin
    @kinds medium cell
    @lattice Lattice((12, 12); neighborhood = Moore(1))
    @neighborhoods proposal = Moore(1)
    @energy begin
        Volume(cell; target = 16.0, strength = 1.0)
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @sweep Metropolis(; temperature = 4.0, attempts = 3)
end

@potts_model LawsOnce begin
    @kinds medium cell
    @lattice Lattice((12, 12); neighborhood = Moore(1))
    @neighborhoods proposal = Moore(1)
    @energy begin
        Volume(cell; target = 16.0, strength = 1.0)
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @sweep Metropolis(; temperature = 4.0)
end

function laws_problem(model, tf = 5)
    sys = model(; name = :laws)
    u0 = layout(Tiling((2, 2); region = (3:10, 3:10), kinds = [:cell]), sys)
    return PottsProblem(sys, u0, (0, tf))
end

include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "proposal laws and attempts from @potts_model" setup = [LawsSetup] tags = [
    :potts, :solvers,
] begin
    unlike = laws_problem(LawsUnlike)
    uniform = laws_problem(LawsUniform)
    once = laws_problem(LawsOnce)
    @test unlike.proposal == UnlikeNeighbor(Moore(1))
    @test unlike.f.attempts == 3 && once.f.attempts == 1

    # k attempts per mobile site and MCS, on both algorithms, with either acceptance
    for alg in (
            SequentialCPM(), SequentialCPM(; acceptance = MetropolisHastings()),
            SequentialCPM(; acceptance = MetropolisHastings(), skip_interior = true),
            CheckerboardCPM(; acceptance = MetropolisHastings()),
        )
        sol = solve(unlike, alg; save_everystep = false)
        @test sol.retcode == ReturnCode.Success
        @test sol.stats.attempts == 5 * 3 * 144
    end
    @test solve(once, SequentialCPM(); save_everystep = false).stats.attempts == 5 * 144

    # the law and `attempts` are part of the model's fingerprint
    @test unlike.f.fingerprint != uniform.f.fingerprint
    @test uniform.f.fingerprint != once.f.fingerprint
    @test laws_problem(LawsUnlike, 7).f.fingerprint == unlike.f.fingerprint
end

@testitem "@sweep: attempts validated; MetropolisHastings is an algorithm choice" setup = [
    LawsSetup,
] tags = [
    :potts, :solvers,
] begin
    spec(; kw...) = PottsDynamics.sweep_spec(:metropolis; temperature = 1.0, kw...)
    @test spec().attempts == 1
    @test spec(attempts = 4).attempts == 4
    @test spec(attempts = Int32(2)).attempts === 2
    for bad in (0, -1, 1.5, 2.0, true, :a, "2", nothing)
        @test_throws ArgumentError spec(attempts = bad)
        @test_throws ArgumentError PottsDynamics.SweepSpec(
            :metropolis, 1.0, min, 0.0, 1.0, bad
        )
    end
    @test_throws ArgumentError PottsDynamics.sweep_spec(
        :metropolis_hastings; temperature = 1.0
    )
    @test_throws ArgumentError UnlikeNeighbor(:moore)
end
