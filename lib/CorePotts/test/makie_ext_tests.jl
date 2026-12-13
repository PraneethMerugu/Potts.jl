# CorePottsMakieExt (#265 F22, D-396): plain Makie `plot` of a state or a run throws an
# error that names `renderframe` and the MakiePotts recipe of the state's dimension. Makie
# asks `plottype` only for plain `plot`/`plot!`: recipe calls (`lines(sol; idxs)`) still
# reach their own conversion. The MakiePotts suite checks that the suggested calls draw.

@testitem "Makie extension: plain plot of a state or a run names renderframe" setup = [
    CP_frames,
] tags = [:corepotts] begin
    using Makie: Makie
    function message(f)
        try
            f()
        catch error
            return error isa ArgumentError ? sprint(showerror, error) : "other error"
        end
        return "no error"
    end
    prob = frames_problem(; tf = 4)
    state = prob.u0
    solution = solve(prob, SequentialCPM(); saveat = 2)
    σ3, kinds3 = blocks((12, 12, 12), 4)
    prob3 = PottsProblem(
        GG, initial_state(σ3, kinds3), Lattice((12, 12, 12)), (0, 2), gg_params();
        contact = Moore(1), seed = 1
    )
    state3 = prob3.u0
    solution3 = solve(prob3, SequentialCPM())
    empty = solve(
        prob, SequentialCPM(); save_start = false, save_end = false, save_everystep = false
    )
    @test isempty(empty.t)
    mktempdir() do dir
        cb = FrameWritingCallback(FrameFile(joinpath(dir, "2d.jld2")); saveat = 2)
        solve(prob, SequentialCPM(); saveat = 2, callback = cb)
        frames = PottsFrames(joinpath(dir, "2d.jld2"))
        cb3 = FrameWritingCallback(FrameFile(joinpath(dir, "3d.jld2")); saveat = 1)
        solve(prob3, SequentialCPM(); saveat = 1, callback = cb3)
        frames3 = PottsFrames(joinpath(dir, "3d.jld2"))

        # 2D: renderframe, then pottsplot (or plot of the frame), with MakiePotts loaded
        text = message(() -> Makie.plot(state))
        @test occursin("`plot` draws a render frame, not a 2D `CorePotts.CPMState`", text)
        @test occursin(
            "Call `renderframe(u)` first: `pottsplot(renderframe(u))`, or " *
                "`plot(renderframe(u))`", text
        )
        @test occursin("(`using MakiePotts`)", text)
        @test !occursin("pottsvolume", text)
        for run in (solution, frames)
            text = message(() -> Makie.plot(run))
            @test occursin("not a 2D `CorePotts.$(nameof(typeof(run)))`", text)
            @test occursin(
                "Call `renderframe(sol)` first: `pottsplot(renderframe(sol))`", text
            )
            @test occursin("`renderframe(sol; index = i)` the `i`-th", text)
        end
        # 3D: pottsvolume, or a slice
        slice = "RenderRequest(; extent = OrthogonalSlice(3, k))"
        for (given, u) in ((state3, "u"), (solution3, "sol"), (frames3, "sol"))
            text = message(() -> Makie.plot(given))
            @test occursin("not a 3D `CorePotts.$(nameof(typeof(given)))`", text)
            @test occursin(
                "Call `renderframe($u)` first: `pottsvolume(renderframe($u))`", text
            )
            @test occursin("`pottsplot(renderframe($u, $slice))` (the plane z = k)", text)
        end
        # a run with no saved states: nothing to draw
        text = message(() -> Makie.plot(empty))
        @test occursin("not a `CorePotts.PottsSolution` with no saved states", text)
        @test !occursin("renderframe(sol)", text)

        # plottype itself throws, before any keyword handling; the mutating form and an
        # Observable give the same error
        @test occursin("`pottsplot(renderframe(u))`", message(() -> Makie.plottype(state)))
        text = message(() -> Makie.plot(solution; idxs = 1))
        @test occursin("`pottsplot(renderframe(sol))`", text)
        axis = Makie.Axis(Makie.Figure()[1, 1])
        text = message(() -> Makie.plot!(axis, state))
        @test occursin("`pottsplot(renderframe(u))`", text)
        observed = Makie.Observable(solution)
        @test occursin("`pottsplot(renderframe(sol))`", message(() -> Makie.plot(observed)))

        # a recipe call does not ask plottype: `lines(sol; idxs)` still reaches SciMLBase's
        # time-series recipe (which cannot read a CPM run: no `tslocation` field)
        err = try
            Makie.lines(solution; idxs = 1)
        catch error
            error
        end
        @test err isa FieldError
        @test !occursin("renderframe", sprint(showerror, err))
        close(frames)
        close(frames3)
    end
end
