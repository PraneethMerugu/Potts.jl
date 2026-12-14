# Plot defaults and argument errors found by the first modeler walkthrough (#265):
# square axes (F4), cell outlines by default (F5, D-396), and a clear error for a state or
# a solution given in place of a render frame (F22).

@testitem "pottsplot: a new axis keeps the frame's aspect ratio" setup = [
    MP_makiepotts,
] tags = [
    :makiepotts, :core,
] begin
    CairoMakie.activate!(type = "png")
    frame = renderframe(render_fixture().state)      # 5 × 4 sites, unit spacing
    for draw in (pottsplot, Makie.plot)
        figure, axis, _ = draw(frame)
        @test axis.aspect[] isa Makie.DataAspect
        CairoMakie.colorbuffer(figure)
        width, height = Makie.widths(axis.scene.viewport[])
        @test isapprox(width / height, 5 / 4; atol = 0.02)
    end
    # a square lattice gives a square axis
    square = PottsRenderFrame(
        0, fill(RenderOwner(MediumSite, 1), 6, 6), RenderCellMetadata[]
    )
    figure, axis, _ = pottsplot(square)
    CairoMakie.colorbuffer(figure)
    width, height = Makie.widths(axis.scene.viewport[])
    @test isapprox(width, height; atol = 1)
    # an explicit axis aspect still wins
    figure, axis, _ = pottsplot(square; axis = (; aspect = 2))
    @test axis.aspect[] == 2
end

@testitem "pottsplot: cells are outlined by default" setup = [MP_makiepotts] tags = [
    :makiepotts, :core,
] begin
    CairoMakie.activate!(type = "png")
    frame = renderframe(render_fixture().state)
    figure, _, plot = pottsplot(frame)
    @test plot.boundaries[] === true
    outlined = copy(CairoMakie.colorbuffer(figure))
    with_outlines, _, _ = pottsplot(frame; boundaries = true)
    without, _, _ = pottsplot(frame; boundaries = false)
    @test outlined == CairoMakie.colorbuffer(with_outlines)
    # control: turning the outlines off changes the image
    @test outlined != CairoMakie.colorbuffer(without)
end

@testitem "pottsplot: the outlines follow visible and boundaries" setup = [
    MP_makiepotts,
] tags = [
    :makiepotts, :core,
] begin
    # GLMakie and WGLMakie draw each atomic plot by its own `visible`: the outline child
    # must be hidden when the plot is, not only when `boundaries = false`
    frame = renderframe(render_fixture().state)
    _, _, plot = pottsplot(frame)
    outlines = only(filter(child -> child isa PottsBoundaries, plot.plots))
    segments = only(outlines.plots)
    @test outlines.visible[] && segments.visible[]
    plot.visible = false
    @test !outlines.visible[]
    @test !segments.visible[]
    plot.visible = true
    @test outlines.visible[]
    plot.boundaries = false
    @test !outlines.visible[]
    @test !segments.visible[]
    plot.boundaries = true
    @test outlines.visible[] && segments.visible[]
end

# Two user recipes on CorePotts types, as a package or a script would write them. Makie
# asks the two-argument `plottype(P, arg)` for every recipe call; it must keep `P` and not
# reach the extension's throwing `plottype(arg)` (D-396).
@testsetup module MP_user_recipes
using Makie: Makie, @recipe, Point2f, scatter!
import CorePotts
export CellSites, cellsites, cellsites!, FrameTimes, frametimes

@recipe CellSites (state,) begin
    color = :black
end
function Makie.plot!(p::CellSites)
    map!(p, [:state], :sites) do u
        σ = CorePotts.ownership(u)
        return Point2f[Point2f(Tuple(I)) for I in CartesianIndices(σ) if σ[I] > 0]
    end
    scatter!(p, p.sites; color = p.color)
    return p
end

@recipe FrameTimes (frames,) begin
    color = :black
end
function Makie.plot!(p::FrameTimes)
    map!(f -> Point2f[Point2f(i, t) for (i, t) in enumerate(f.t)], p, [:frames], :times)
    scatter!(p, p.times; color = p.color)
    return p
end
end

@testitem "plot recipes: a state or a solution names renderframe" setup = [
    MP_makiepotts, MP_user_recipes,
] tags = [
    :makiepotts, :core,
] begin
    using JLD2: JLD2      # loads the FrameFile writer
    fixture = render_fixture()
    state = fixture.state
    solution = CorePotts.solve(fixture.problem, CorePotts.SequentialCPM())
    fixture3 = render_fixture(dimensions = 3)
    state3 = fixture3.state
    solution3 = CorePotts.solve(fixture3.problem, CorePotts.SequentialCPM())
    empty = CorePotts.solve(
        fixture.problem, CorePotts.SequentialCPM();
        save_start = false, save_end = false, save_everystep = false
    )
    @test isempty(empty.t)
    dir = mktempdir()
    function frames_of(problem, name)
        problem = CorePotts.remake(problem; tspan = (0, 2))
        path = joinpath(dir, name)
        writer = CorePotts.FrameWritingCallback(CorePotts.FrameFile(path); saveat = 1)
        CorePotts.solve(problem, CorePotts.SequentialCPM(); saveat = 1, callback = writer)
        return CorePotts.PottsFrames(path; prob = problem)
    end
    written = frames_of(fixture.problem, "2d.jld2")
    written3 = frames_of(fixture3.problem, "3d.jld2")
    function message(f)
        try
            f()
        catch error
            return error isa ArgumentError ? sprint(showerror, error) : "other error"
        end
        return "no error"
    end
    # a state or a run of the recipe's dimension: call renderframe first
    for (draw, name) in (
            (pottsplot, "pottsplot"), (pottsboundaries, "pottsboundaries"),
        )
        text = message(() -> draw(state))
        @test occursin(
            "`$name` draws a 2D render frame, not a 2D `CorePotts.CPMState`",
            text
        )
        @test occursin("`$name(renderframe(u))`", text)
        for run in (solution, written)
            text = message(() -> draw(run))
            @test occursin("`$name` draws a 2D render frame", text)
            @test occursin("`CorePotts.$(nameof(typeof(run)))`", text)
            @test occursin("`$name(renderframe(sol))`", text)
        end
    end
    for given in (state3, written3)
        text = message(() -> pottsvolume(given))
        @test occursin("`pottsvolume` draws a 3D render frame, not a 3D", text)
        @test occursin("`pottsvolume(renderframe(", text)
    end
    # a 3D state or run in a 2D recipe: draw a slice, or the volume
    slice = "RenderRequest(; extent = OrthogonalSlice(3, k))"
    for (draw, name) in (
            (pottsplot, "pottsplot"), (pottsboundaries, "pottsboundaries"),
        )
        text = message(() -> draw(state3))
        @test occursin(
            "`$name` draws a 2D render frame, not a 3D `CorePotts.CPMState`",
            text
        )
        @test occursin("`$name(renderframe(u, $slice))` (the plane z = k)", text)
        @test occursin("`pottsvolume(renderframe(u))`", text)
        for run in (solution3, written3)
            text = message(() -> draw(run))
            @test occursin("not a 3D `CorePotts.$(nameof(typeof(run)))`", text)
            @test occursin("`$name(renderframe(sol, $slice))`", text)
        end
    end
    # a 2D state or run in the 3D recipe: use pottsplot
    text = message(() -> pottsvolume(state))
    @test occursin(
        "`pottsvolume` draws a 3D render frame, not a 2D `CorePotts.CPMState`",
        text
    )
    @test occursin("`pottsplot(renderframe(u))`", text)
    @test !occursin("pottsvolume(renderframe", text)
    @test occursin("`pottsplot(renderframe(sol))`", message(() -> pottsvolume(written)))
    # a run with no saved states: nothing to draw
    for draw in (pottsplot, pottsvolume)
        text = message(() -> draw(empty))
        @test occursin("not a `CorePotts.PottsSolution` with no saved states", text)
        @test !occursin("renderframe(sol)", text)
    end
    # the mutating form, an Observable and SciMLBase's forwarded keywords (`idxs`, ...)
    # give the same error
    axis = Makie.Axis(Makie.Figure()[1, 1])
    @test occursin("renderframe(u)", message(() -> pottsplot!(axis, state)))
    observed = Makie.Observable(solution)
    @test occursin("renderframe(sol)", message(() -> pottsplot(observed)))
    text = message(() -> pottsplot(solution; idxs = 1))
    @test occursin("`pottsplot(renderframe(sol))`", text)

    # plain `plot` (CorePotts' Makie extension, D-396) says what the recipes say
    @test Base.get_extension(CorePotts, :CorePottsMakieExt) !== nothing
    shared = (
        (state, pottsplot, "not a 2D `CorePotts.CPMState`"),
        (state, pottsplot, "Call `renderframe(u)` first: `pottsplot(renderframe(u))`"),
        (
            solution, pottsplot,
            "Call `renderframe(sol)` first: `pottsplot(renderframe(sol))`",
        ),
        (
            solution, pottsplot,
            "It takes the last saved state, and `renderframe(sol; index = i)` the `i`-th.",
        ),
        (written, pottsplot, "not a 2D `CorePotts.PottsFrames`"),
        (state3, pottsvolume, "Call `renderframe(u)` first: `pottsvolume(renderframe(u))`"),
        (state3, pottsplot, "`pottsplot(renderframe(u, $slice))` (the plane z = k)"),
        (written3, pottsvolume, "not a 3D `CorePotts.PottsFrames`"),
        (empty, pottsplot, "not a `CorePotts.PottsSolution` with no saved states"),
        (empty, pottsplot, "nothing to draw"),
    )
    for (given, recipe, phrase) in shared
        @test occursin(phrase, message(() -> recipe(given)))
        @test occursin(phrase, message(() -> Makie.plot(given)))
    end

    # plain `plot` names MakiePotts, and throws from `plottype` before any keyword or
    # conversion: `plottype` itself, `plot(sol; idxs)`, `plot!` and an Observable
    @test occursin("(`using MakiePotts`)", message(() -> Makie.plot(state)))
    @test occursin("`pottsplot(renderframe(u))`", message(() -> Makie.plottype(state)))
    text = message(() -> Makie.plot(solution; idxs = 1))
    @test occursin("`pottsplot(renderframe(sol))`", text)
    @test occursin("`pottsplot(renderframe(u))`", message(() -> Makie.plot!(axis, state)))
    @test occursin("`pottsplot(renderframe(sol))`", message(() -> Makie.plot(observed)))
    text = message(() -> Makie.plot(solution3))
    @test occursin("Call `renderframe(sol)` first: `pottsvolume(renderframe(sol))`", text)
    text = message(() -> pottsplot(written; idxs = 1))
    @test occursin("`pottsplot(renderframe(sol))`", text)
    # a 1D state: MakiePotts draws 2D and 3D states only
    state1 = CorePotts.initial_state(Int32[1, 1, 0, 2, 2], Int32[1, 1])
    for draw in (pottsplot, Makie.plot)
        text = message(() -> draw(state1))
        @test occursin("not a 1D `CorePotts.CPMState`", text)
        @test occursin("MakiePotts draws 2D and 3D states only.", text)
    end
    # a recipe call does not get the hint: `lines(sol; idxs)` still reaches SciMLBase's
    # time-series recipe (whatever it then does with a CPM run)
    err = try
        Makie.lines(solution; idxs = 1)
        nothing
    catch error
        error
    end
    @test !(err isa ArgumentError && occursin("renderframe", sprint(showerror, err)))
    # and a user's recipe on a state or a run builds and draws
    drawn = cellsites(state)
    @test drawn.plot isa CellSites
    @test size(Makie.colorbuffer(drawn.figure), 1) > 0
    @test cellsites!(Makie.Axis(Makie.Figure()[1, 1]), state) isa CellSites
    drawn = frametimes(written)
    @test drawn.plot isa FrameTimes
    @test size(Makie.colorbuffer(drawn.figure), 1) > 0

    # controls: every suggested call draws
    k = 2
    @test pottsplot(renderframe(state)).plot isa PottsPlot
    @test pottsplot(renderframe(solution)).plot isa PottsPlot
    @test pottsplot(renderframe(written)).plot isa PottsPlot
    @test pottsvolume(renderframe(state3)).plot isa PottsVolume
    @test pottsvolume(renderframe(solution3)).plot isa PottsVolume
    @test pottsvolume(renderframe(written3)).plot isa PottsVolume
    request = RenderRequest(; extent = OrthogonalSlice(3, k))
    @test pottsplot(renderframe(state3, request)).plot isa PottsPlot
    @test pottsboundaries(renderframe(solution3, request)).plot isa PottsBoundaries
    @test Makie.plot(renderframe(state)).plot isa PottsPlot
    @test Makie.plot(renderframe(solution)).plot isa PottsPlot
    @test Makie.plot(renderframe(solution3)).plot isa PottsVolume
    close(written)
    close(written3)
    rm(dir; force = true, recursive = true)
end
