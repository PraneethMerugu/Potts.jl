# The part of the plotting contract that needs no Makie (D-410), on a model with fields: the
# grid that `fieldplot` draws, the kind names of the legends, and the reads behind
# `plot(sol; idxs)`. The recipes have their own tests, in the items that load Makie.

@testsetup module PlottingContractSetup
using PottsDynamics, Test
using PottsDynamics: CorePotts
using PottsDynamics.LatticeFields: field_frame
isdefined(@__MODULE__, :FieldPDE) || include(joinpath(@__DIR__, "shared", "field_pde.jl"))

module PlotPDE
    using ..FieldPDE
    @variables c(..) m(..) [lattice_level = Coarse(4)] src(..)::Bool [input = true]
    const X_ = (t, x, y)
    function secreted()
        C, M, S = c(X_...), m(X_...), src(X_...)
        return pdesys(
            [Dt(C) ~ 0.1 * laplacian(C) - 0.2 * C + S, Dt(M) ~ C - M],
            [c(0, x, y) ~ 0.0, m(0, x, y) ~ 0.0], (16, 12), [C, M, S]
        )
    end
end

@potts_model PlotModel begin
    @kinds medium dark light
    @parameters J[kind, kind] = [0 8 8; 8 2 6; 8 6 2]
    @lattice Lattice((16, 12); boundary = Closed(), neighborhood = Moore(1))
    @observed begin
        ndark ~ count(1 for r in cells(dark))
        mean_volume ~ mean(volume for r in cells)
    end
    @energy begin
        cells(dark, light) => (volume - 20.0)^2
        contacts => J[kind, neighbor_kind]
    end
    @fields PlotPDE.secreted() (PlotPDE.src => kind == dark)
    @sweep Metropolis(; temperature = 5.0)
end

function plot_problem()
    σ = zeros(Int32, 16, 12)
    σ[3:6, 3:7] .= 1
    σ[7:10, 3:7] .= 2
    σ[11:14, 3:7] .= 3
    op = [ownership => σ, kind => [:dark, :light, :dark]]
    return PottsProblem(PlotModel(; name = :plot), op, (0, 6); seed = 2)
end
# written frames kept in memory
struct KeptFrames
    t::Vector{Int}
    u::Vector{Any}
end
CorePotts.frame_times(k::KeptFrames) = k.t
CorePotts.read_frame(k::KeptFrames, i) = k.u[i]
end

@testitem "plotting contract: field_frame of a coupled run" setup = [
    PlottingContractSetup,
] tags = [:potts, :plotting] begin
    using PottsDynamics
    using .PlottingContractSetup: plot_problem, KeptFrames, field_frame, PlotPDE
    prob = plot_problem()
    sol = solve(prob, SequentialCPM(); saveat = 2)
    frames = PottsFrames(KeptFrames(sol.t, sol.u); prob)
    n = length(sol.t)
    @test n == 4
    centers = (0.5:1.0:15.5, 0.5:1.0:11.5)
    for i in 1:n
        fr = field_frame(sol, :c, i)
        @test fr.values == sol[:c, i] && fr.t == sol.t[i] && fr.saves == 1:n
        @test fr.centers == centers && !fr.hexagonal
        # written frames read the same grid, and give no range of saves
        fw = field_frame(frames, :c, i)
        @test fw.values == fr.values && fw.t == fr.t && fw.centers == centers
        @test isempty(fw.saves)
    end
    @test field_frame(sol, :c).values == sol[:c, n] != sol[:c, n - 1]
    @test field_frame(sol, PlotPDE.c, 2).values == sol[:c, 2]
    # a coarse field: a node covers 4 × 4 sites
    @test size(field_frame(sol, :m).values) == (4, 3)
    @test field_frame(sol, :m).centers == ([2.0, 6.0, 10.0, 14.0], [2.0, 6.0, 10.0])
    # a site quantity of the sweep is a grid too
    @test field_frame(sol, :owner).values == ownership(sol.u[n])
    # a copy: a write does not reach the solution
    field_frame(sol, :c, 2).values .= -1
    @test all(>=(0), sol[:c, 2])
    # the live state of an integrator
    integ = init(prob, SequentialCPM())
    step!(integ, 4, true)
    fr = field_frame(integ, :c)
    @test fr.values == current_state(integ).site.c && fr.t == 4 && isempty(fr.saves)
    @test any(>(0), fr.values)
    # not fields: one value per cell, one per save, an unknown name
    for x in (sol, frames, integ), name in (:volume, :ndark, :nothere)
        @test_throws ArgumentError field_frame(x, name)
    end
    @test_throws ArgumentError field_frame(sol, :c, n + 1)
    @test_throws ArgumentError field_frame(integ, :c, 1)
end

@testitem "plotting contract: kind names and exports" setup = [
    PlottingContractSetup,
] tags = [:potts, :plotting] begin
    using PottsDynamics
    using .PlottingContractSetup: plot_problem, KeptFrames
    using PottsDynamics: CorePotts, LatticeFields
    prob = plot_problem()
    sol = solve(prob, SequentialCPM(); saveat = 3)
    names = [:medium, :dark, :light]
    frames = PottsFrames(KeptFrames(sol.t, sol.u); prob)
    for x in (prob, sol, init(prob, SequentialCPM()), frames)
        @test CorePotts._kind_names(x) == names
    end
    @test CorePotts._kind_names(sol.u[1]) === nothing
    @test CorePotts._kind_names(PottsFrames(KeptFrames(sol.t, sol.u))) === nothing
    for n in (
            :pottsplot, :pottsplot!, :pottsboundaries, :pottsboundaries!, :contactmap,
            :contactmap!,
        )
        @test Base.isexported(PottsDynamics, n) &&
            getglobal(PottsDynamics, n) === getglobal(CorePotts, n)
    end
    for n in (:fieldplot, :fieldplot!)
        @test Base.isexported(PottsDynamics, n) &&
            getglobal(PottsDynamics, n) === getglobal(LatticeFields, n)
    end
end

@testitem "plotting contract: sol(ts; idxs) of a list of quantities" setup = [
    PlottingContractSetup,
] tags = [:potts, :plotting] begin
    using PottsDynamics
    using .PlottingContractSetup: plot_problem
    sol = solve(plot_problem(), SequentialCPM(); saveat = 2)
    ts = [0, 4, 6]
    at = [1, 3, 4]
    for idxs in ([:ndark, :mean_volume], (:ndark, :mean_volume))
        A = sol(ts; idxs)
        @test nameof(typeof(A)) === :DiffEqArray && A.t == ts
        # quantity `k` at every time, as SciML's plot recipes read it
        @test A[1, :] == sol[:ndark][at] && A[2, :] == sol[:mean_volume][at]
        @test A[1, :] != A[2, :]
    end
    @test sol(ts; idxs = [:mean_volume])[1, :] == sol[:mean_volume][at]
    # one quantity, or none: plain vectors, as before
    @test sol(ts; idxs = :mean_volume) isa Vector{Float64}
    @test sol(ts; idxs = :volume) == sol[:volume][at]
    @test sol(ts) isa Vector && sol(ts) == sol.u[at]
end
