# The part of the plotting contract that needs no Makie (D-410): the plot functions are
# stubs whose `MethodError` names a backend, a solution has what SciML's plot recipes read,
# and a problem without a model has no kind names and no field to draw. The recipes have
# their own tests, in the items that load Makie.

@testsetup module CP_plotting
using Test, CorePotts, StaticArrays, Random
using SciMLBase: SciMLBase
include("shared/gg_model.jl")

function plotting_problem(; geometry = Square(), kw...)
    σ, kinds = blocks((12, 10), 4)
    return PottsProblem(
        GG, initial_state(σ, kinds), Lattice((12, 10); geometry), (0, 4), gg_params();
        kw...
    )
end
# written frames kept in memory
struct KeptFrames
    t::Vector{Int}
    u::Vector{Any}
end
CorePotts.frame_times(k::KeptFrames) = k.t
CorePotts.read_frame(k::KeptFrames, i) = k.u[i]
include("shared/export_all.jl")
end

@testitem "plot functions without Makie: the error names a backend" setup = [
    CP_plotting,
] tags = [:corepotts, :sciml] begin
    message(f) = try
        f()
        ""
    catch e
        e isa MethodError || rethrow()
        sprint(showerror, e)
    end
    for f in (
            pottsplot, pottsplot!, pottsboundaries, pottsboundaries!, contactmap,
            contactmap!,
        )
        @test Base.isexported(CorePotts, nameof(f))
        # no fallback method: the recipe's own method would overwrite it
        @test isempty(methods(f))
        @test occursin("CairoMakie", message(() -> f(1)))
        @test occursin("CairoMakie", message(() -> f(1; index = 2)))
    end
    # another function's `MethodError` has no hint
    @test !occursin("CairoMakie", message(() -> sin("a")))
    @test !occursin("CairoMakie", message(() -> sum([1]; no_such_keyword = 1)))
end

@testitem "a solution has what SciML's plot recipes read" setup = [CP_plotting] tags = [
    :corepotts, :sciml,
] begin
    using .CP_plotting: plotting_problem, SciMLBase
    sol = solve(plotting_problem(), SequentialCPM(); saveat = 2)
    @test sol.tslocation === 0
    # the states at several times are a plain vector, as before
    @test sol([0, 4]) isa Vector && sol([0, 4]) == [sol[1], sol[3]]
    # `plot(sol)` without `idxs`
    @test_throws "pottsplot" SciMLBase.plottable_indices(sol.u[1])
    @test_throws ArgumentError SciMLBase.plottable_indices(sol.u[1])
end

@testitem "a run without a model has no kind names and no fields" setup = [
    CP_plotting,
] tags = [:corepotts, :sciml] begin
    using .CP_plotting: plotting_problem, KeptFrames
    using CorePotts.LatticeFields: field_frame
    prob = plotting_problem()
    sol = solve(prob, SequentialCPM(); saveat = 2)
    integ = init(prob, SequentialCPM())
    frames = PottsFrames(KeptFrames(sol.t, sol.u); prob)
    unnamed = PottsFrames(KeptFrames(sol.t, sol.u))
    for x in (prob, sol, integ, frames, unnamed, sol.u[1])
        @test CorePotts._kind_names(x) === nothing
    end
    for x in (sol, integ, frames)
        @test_throws ArgumentError field_frame(x, :c)
    end
    @test_throws "prob" field_frame(unnamed, :c)
    @test_throws "current state" field_frame(integ, :c, 1)
    @test_throws "1:3" field_frame(sol, :c, 4)
end
