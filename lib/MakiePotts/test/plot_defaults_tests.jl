# Plot defaults and argument errors found by the first modeler walkthrough (#265 part B):
# square axes (F4) and a clear error for a state or a solution given in place of a render
# frame (F22).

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

@testitem "plot recipes: a state or a solution names renderframe" setup = [
    MP_makiepotts,
] tags = [
    :makiepotts, :core,
] begin
    fixture = render_fixture()
    state = fixture.state
    solution = CorePotts.solve(fixture.problem, CorePotts.SequentialCPM())
    state3 = render_fixture(dimensions = 3).state
    function message(f)
        try
            f()
        catch error
            return error isa ArgumentError ? sprint(showerror, error) : "other error"
        end
        return "no error"
    end
    for (draw, name) in (
            (pottsplot, "pottsplot"), (pottsboundaries, "pottsboundaries"),
        )
        text = message(() -> draw(state))
        @test occursin("`$name` draws a render frame", text)
        @test occursin("renderframe(u)", text)
        @test occursin("CPMState", text)
        text = message(() -> draw(solution))
        @test occursin("`$name` draws a render frame", text)
        @test occursin("renderframe(sol)", text)
        @test occursin("PottsSolution", text)
    end
    text = message(() -> pottsvolume(state3))
    @test occursin("`pottsvolume` draws a render frame", text)
    @test occursin("renderframe(u)", text)
    # the mutating form and an Observable give the same error
    axis = Makie.Axis(Makie.Figure()[1, 1])
    @test occursin("renderframe(u)", message(() -> pottsplot!(axis, state)))
    observed = Makie.Observable(solution)
    @test occursin("renderframe(sol)", message(() -> pottsplot(observed)))
    # control: a render frame still plots
    @test pottsplot(renderframe(state)).plot isa PottsPlot
    @test pottsplot(renderframe(solution)).plot isa PottsPlot
end
