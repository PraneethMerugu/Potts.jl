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

@testitem "plot recipes: a state or a solution names renderframe" setup = [
    MP_makiepotts,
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
    path = tempname() * ".jld2"
    problem = CorePotts.remake(fixture.problem; tspan = (0, 2))
    writer = CorePotts.FrameWritingCallback(CorePotts.FrameFile(path); saveat = 1)
    CorePotts.solve(problem, CorePotts.SequentialCPM(); saveat = 1, callback = writer)
    written = CorePotts.PottsFrames(path; prob = problem)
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
    text = message(() -> pottsvolume(state3))
    @test occursin("`pottsvolume` draws a 3D render frame, not a 3D", text)
    @test occursin("`pottsvolume(renderframe(u))`", text)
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
        text = message(() -> draw(solution3))
        @test occursin("not a 3D `CorePotts.PottsSolution`", text)
        @test occursin("`$name(renderframe(sol, $slice))`", text)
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
    # the mutating form and an Observable give the same error
    axis = Makie.Axis(Makie.Figure()[1, 1])
    @test occursin("renderframe(u)", message(() -> pottsplot!(axis, state)))
    observed = Makie.Observable(solution)
    @test occursin("renderframe(sol)", message(() -> pottsplot(observed)))
    # controls: every suggested call plots
    k = 2
    @test pottsplot(renderframe(state)).plot isa PottsPlot
    @test pottsplot(renderframe(solution)).plot isa PottsPlot
    @test pottsplot(renderframe(written)).plot isa PottsPlot
    @test pottsvolume(renderframe(state3)).plot isa PottsVolume
    @test pottsvolume(renderframe(solution3)).plot isa PottsVolume
    request = RenderRequest(; extent = OrthogonalSlice(3, k))
    @test pottsplot(renderframe(state3, request)).plot isa PottsPlot
    @test pottsboundaries(renderframe(solution3, request)).plot isa PottsBoundaries
    close(written)
    rm(path; force = true, recursive = true)      # FrameFile writes a directory
end

@testitem "plot: a state or a solution goes to a Potts recipe that names renderframe" setup = [
    MP_makiepotts,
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
    path = tempname() * ".jld2"
    problem = CorePotts.remake(fixture.problem; tspan = (0, 2))
    writer = CorePotts.FrameWritingCallback(CorePotts.FrameFile(path); saveat = 1)
    CorePotts.solve(problem, CorePotts.SequentialCPM(); saveat = 1, callback = writer)
    written = CorePotts.PottsFrames(path; prob = problem)
    function message(f)
        try
            f()
        catch error
            return error isa ArgumentError ? sprint(showerror, error) : "other error"
        end
        return "no error"
    end
    # the recipe follows the dimension of the state (of the last saved state for a run);
    # SciMLBase's `Lines` default for a solution does not apply
    @test Makie.plottype(state) === PottsPlot
    @test Makie.plottype(solution) === PottsPlot
    @test Makie.plottype(written) === PottsPlot
    @test Makie.plottype(state3) === PottsVolume
    @test Makie.plottype(solution3) === PottsVolume
    # so plain `plot` gives the recipe's renderframe hint
    text = message(() -> Makie.plot(state))
    @test occursin("`pottsplot` draws a 2D render frame, not a 2D `CorePotts.CPMState`", text)
    @test occursin("`pottsplot(renderframe(u))`", text)
    for run in (solution, written)
        text = message(() -> Makie.plot(run))
        @test occursin("`CorePotts.$(nameof(typeof(run)))`", text)
        @test occursin("`pottsplot(renderframe(sol))`", text)
    end
    @test occursin("`pottsvolume(renderframe(u))`", message(() -> Makie.plot(state3)))
    @test occursin("`pottsvolume(renderframe(sol))`", message(() -> Makie.plot(solution3)))
    axis = Makie.Axis(Makie.Figure()[1, 1])
    @test occursin("`pottsplot(renderframe(u))`", message(() -> Makie.plot!(axis, state)))
    observed = Makie.Observable(solution)
    @test occursin("`pottsplot(renderframe(sol))`", message(() -> Makie.plot(observed)))
    # controls: plain `plot` of the suggested frame draws
    @test Makie.plot(renderframe(state)).plot isa PottsPlot
    @test Makie.plot(renderframe(solution)).plot isa PottsPlot
    @test Makie.plot(renderframe(solution3)).plot isa PottsVolume
    close(written)
    rm(path; force = true, recursive = true)      # FrameFile writes a directory
end
