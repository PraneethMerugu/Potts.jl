# `plot(sol; idxs)` (D-410): SciMLBase's time-series recipe on a Potts run. The drawn points
# equal `sol.t` and `sol[:name]`. Controls: what is not one value per save (a quantity per
# cell, a field, no `idxs` at all) is an error that says what to call, not one wrong curve.

@testitem "plot(sol; idxs): time series and phase plots" setup = [MakieSetup] tags = [
    :makie,
] begin
    using .MakieSetup
    sol = sheet()
    a, b = Float64.(sol[:dark_volume]), Float64.(sol[:light_volume])
    @test allunique((a, b, Float64.(sol.t))) && !allequal(a)
    # the curves of a plot, each as `(xs, ys)`
    curves(plt, T = Lines) = map(plots_of(T, plt)) do p
        points = p[1][]
        return Float64.(first.(points)), Float64.(last.(points))
    end
    same(curve, xs, ys) = curve[1] ≈ xs && curve[2] ≈ ys
    _, ax, plt = plot(sol; idxs = :dark_volume)
    @test ax isa Axis
    only_curve = only(curves(plt))
    @test same(only_curve, sol.t, a)
    @test !same(only_curve, sol.t, b)                  # control: the other observable
    # two series
    for idxs in ([:dark_volume, :light_volume], [:light_volume, :dark_volume])
        both = curves(plot(sol; idxs).plot)
        @test length(both) == 2
        @test all(same.(both, Ref(sol.t), (sol[idxs[1]], sol[idxs[2]])))
    end
    # one quantity over another
    phase = only(curves(plot(sol; idxs = (:dark_volume, :light_volume)).plot))
    @test same(phase, a, b) && !same(phase, b, a)
    # the plot types of points
    @test same(only(curves(lines(sol; idxs = :dark_volume).plot)), sol.t, a)
    @test same(
        only(curves(scatterlines(sol; idxs = :dark_volume).plot, ScatterLines)), sol.t, a
    )
    @test same(only(curves(scatter(sol; idxs = :dark_volume).plot, Scatter)), sol.t, a)
    # on an axis, with a part of the run
    fig = Figure()
    ax = Axis(fig[1, 1])
    part = only(curves(lines!(ax, sol; idxs = :dark_volume, tspan = (2, 4))))
    @test same(part, sol.t[2:3], a[2:3])
    # the names are the labels of the legend
    fig, ax, _ = plot(sol; idxs = [:dark_volume, :light_volume])
    leg = axislegend(ax)
    labels = [string(to_value(e.label)) for (_, g) in leg.entrygroups[] for e in g]
    @test occursin("dark_volume", labels[1]) && occursin("light_volume", labels[2])
    @test image(fig) isa Matrix
end

@testitem "plot of a run refuses what is not one value per save" setup = [
    MakieSetup,
] tags = [:makie] begin
    using .MakieSetup
    sol = sheet()
    frames = PottsFrames(KeptFrames(sol); prob = sol.prob)
    integ = init(sol.prob, SequentialCPM())
    step!(integ, 2, true)
    # no quantity: the error names the two ways on
    for call in (() -> plot(sol), () -> lines(sol), () -> plot(Observable(sol)))
        @test_throws ArgumentError call()
        @test_throws "idxs" call()
        @test_throws "pottsplot" call()
    end
    # one value per cell, or per site: with 3 cells, one curve would be drawn
    @test length(sol[:volume, 1]) == 3
    for idxs in (
            :volume, :c, :strength, MakiePDE.c, [:volume], [:dark_volume, :volume],
            (:dark_volume, :c),
        )
        @test_throws ArgumentError plot(sol; idxs)
        @test_throws ArgumentError lines(sol; idxs)
    end
    @test_throws Exception plot(sol; idxs = :nothere)
    # a state and written frames have no time series
    for source in (sol.u[1], frames)
        @test_throws ArgumentError plot(source)
        @test_throws "pottsplot" plot(source)
    end
    @test_throws ArgumentError plot(integ; idxs = :dark_volume)
    @test_throws "integ.sol" plot(integ; idxs = :dark_volume)
    # in an axis too
    ax = Axis(Figure()[1, 1])
    @test_throws ArgumentError plot!(ax, sol)
    @test_throws ArgumentError plot!(ax, sol.u[1])
    @test isempty(plots_of(Lines, ax.scene))
    # controls: the calls that the errors name draw
    @test plot(sol; idxs = :dark_volume) isa Makie.FigureAxisPlot
    @test plot(integ.sol; idxs = :dark_volume) isa Makie.FigureAxisPlot
    @test pottsplot(sol) isa Makie.FigureAxisPlot
end

@testitem "a user's own recipe on a state or a run still draws" setup = [
    MakieSetup,
] tags = [:makie] begin
    using .MakieSetup
    # the refusals of `plot` must not reach a recipe that a user writes on our types
    Makie.@recipe CellSites (state,) begin
        color = :black
    end
    function Makie.plot!(p::CellSites)
        map!(p, [:state], :sites) do u
            return [Makie.Point2f(Tuple(I)) for I in findall(>(0), ownership(u))]
        end
        scatter!(p, p.sites; color = p.color)
        return p
    end
    Makie.@recipe FrameTimes (frames,) begin
        color = :black
    end
    function Makie.plot!(p::FrameTimes)
        map!(f -> [Makie.Point2f(i, t) for (i, t) in enumerate(f.t)], p, [:frames], :times)
        scatter!(p, p.times; color = p.color)
        return p
    end
    sol = sheet()
    u = sol.u[end]
    fig, _, plt = cellsites(u)
    @test plt isa CellSites && length(plt.sites[]) == count(>(0), ownership(u))
    @test image(fig) isa Matrix
    @test cellsites!(Axis(Figure()[1, 1]), u) isa CellSites
    fig, _, plt = frametimes(PottsFrames(KeptFrames(sol); prob = sol.prob))
    @test plt isa FrameTimes && image(fig) isa Matrix
end
