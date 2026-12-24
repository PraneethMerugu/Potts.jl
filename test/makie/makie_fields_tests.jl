# `fieldplot` and `heatmap`, `contour`, `contourf` and `surface(sol, c)` (D-410): the drawn
# grid against `sol[c][i]` for every source, dimension, index and slice; the coordinates of
# the nodes; the color range. Controls: a value that is not a solution, a name that is not a
# field, and a save or a slice that does not exist.

@testsetup module MakieFields
using PottsDynamics, CairoMakie, Test
using PottsDynamics: LatticeFields
using PottsDynamics.LatticePDE: LatticePDE, Coarse, ExplicitEuler, BackwardEuler, Grid, HEX,
    QuasiSteady, LatticeDiscretization, discretize, laplacian, lattice_domain
using PottsDynamics.ModelingToolkitBase: @named, @parameters, @variables, PDESystem,
    t_nounits as t, D_nounits as D
using OrdinaryDiffEqTsit5: Tsit5
using CairoMakie: Makie

# diffusion and decay of a Gaussian spot on a lattice of `dims` sites, in 1D, 2D or 3D
function spot(dims; spacing = 1.0, tspan = (0.0, 2.0), grid = (;))
    @parameters x y z
    @variables c(..)
    xs = (x, y, z)[1:length(dims)]
    mid = dims .* spacing ./ 2
    C = c(t, xs...)
    dom = lattice_domain(t, xs, dims; spacing, tspan)
    ic = [c(0, xs...) ~ exp(-sum((xs .- mid .+ 1) .^ 2) / 4) + 0.01 * xs[1]]
    @named sys = PDESystem(D(C) ~ laplacian(C) - 0.1 * C, ic, dom, [t, xs...], [C], [])
    return discretize(sys, LatticeDiscretization(Grid(dims; grid...))), c, xs
end
owned(prob; dt = 0.1) = solve(prob, ExplicitEuler(); dt, saveat = 0.5)

# a fine field `c` and a field `m` on the grid coarsened by 4, spacing 0.5
function coarse_pair()
    @parameters x y
    @variables c(..) m(..) [lattice_level = Coarse(4)]
    C, M = c(t, x, y), m(t, x, y)
    dom = lattice_domain(t, (x, y), (16, 8); spacing = 0.5, tspan = (0.0, 1.0))
    @named sys = PDESystem(
        [D(C) ~ laplacian(C), D(M) ~ laplacian(M) + C - M],
        [c(0, x, y) ~ x, m(0, x, y) ~ 0.0], dom, [t, x, y], [C, M], []
    )
    prob = discretize(sys, LatticeDiscretization(Grid((16, 8))))
    return solve(prob, BackwardEuler(); dt = 0.5), c, m
end

# a system with no time: its solution is a `FieldSolution` with one save (the solves above
# give a `LatticeSolution`)
function steady_field(; dims = (10, 8))
    @parameters x y
    @variables c(..)
    C = c(x, y)
    dom = lattice_domain((x, y), dims)
    @named sys = PDESystem(0 ~ laplacian(C) - 0.5 * C + x, [], dom, [x, y], [C], [])
    return solve(discretize(sys, LatticeDiscretization(Grid(dims))), QuasiSteady())
end

# a field program solved without a PDESystem: a solution without coordinates
function plain_field(; dims = (10, 8))
    (; IR, Problems) = LatticeFields
    pb = IR.ProgramBuilder(
        IR.Grid(dims); periodic = (true, true), nparams = 1
    )
    u = IR.field!(pb, "u"; buffers = 2, storage = IR.F64)
    kb = IR.kernel(pb)
    v = IR.load(kb, u)
    near = sum(
        IR.load(kb, u; offset) for offset in ((1, 0), (-1, 0), (0, 1), (0, -1))
    )
    IR.store(kb, u, v + IR.runtime(kb, 2) * IR.param(kb, 1) * (near - 4v))
    IR.add!(pb, kb, "diffuse")
    index = Problems.LatticeIndex(;
        variables = [:u => Problems.FieldSlot(1:prod(dims), dims)], parameters = [:D => 1]
    )
    u0 = [sin(3.0 * i) + i / 40 for i in 1:prod(dims)]
    prob = Problems.FieldProblem(
        IR.program(pb), u0, (0.0, 0.2), [0.5]; state = ["u"], kind = :rate, index
    )
    return solve(prob, Problems.ExplicitEuler(; substeps = 1); dt = 0.05, saveat = 0.1)
end

const spot2 = OncePerProcess() do
    prob, c, xs = spot((16, 12))
    return (; sol = owned(prob), ode = solve(prob, Tsit5(); saveat = 0.5), c, xs)
end
const spot3 = OncePerProcess() do
    prob, c, xs = spot((8, 7, 6))
    return (; sol = owned(prob), c, xs)
end

# a source that counts the grids that `fieldplot` reads from it. `saves = false`: a source
# that keeps no saves in memory
struct CountedReads{S}
    source::S
    saves::Bool
    reads::Base.RefValue{Int}
end
CountedReads(source; saves = true) = CountedReads(source, saves, Ref(0))
function LatticeFields.field_frame(c::CountedReads, field, index = nothing)
    c.reads[] += 1
    frame = LatticeFields.field_frame(c.source, field, index)
    return c.saves ? frame : (; frame..., saves = 1:0)
end

include(joinpath(@__DIR__, "..", "shared", "export_visible.jl"))
end

@testitem "fieldplot: 2D fields of every source, at each save" setup = [
    MakieSetup, MakieFields,
] tags = [:makie] begin
    using .MakieSetup: MakieSetup, MakiePDE, KeptFrames, plots_of, sheet
    using .MakieFields: spot2, plain_field, steady_field, LatticeFields, Makie
    using PottsDynamics, CairoMakie
    drawn(plt) = only(plots_of(Heatmap, plt))[3][]
    (; sol, ode, c) = spot2()
    run = sheet()
    frames = PottsFrames(KeptFrames(run); prob = run.prob)
    sources = (
        (sol, c, sol), (sol, :c, sol), (ode, c, ode), (run, :c, run),
        (run, MakiePDE.c, run), (frames, :c, run),
    )
    for (source, key, reference) in sources
        n = length(reference.t)
        @test n > 2
        grids = reference[:c]
        @test allunique(grids)
        fig, ax, plt = fieldplot(source, key)
        @test ax isa Axis && plt isa Makie.Plot{fieldplot}
        @test drawn(plt) ≈ grids[n]                      # the last save by default
        for i in (1, 2, n)
            @test drawn(fieldplot(source, key; index = i).plot) ≈ grids[i]
            plt.index = i
            @test drawn(plt) ≈ grids[i]
            @test !(drawn(plt) ≈ grids[mod1(i + 1, n)])  # control: another save
        end
        k = Observable(2)
        moved = fieldplot!(Axis(fig[1, 2]), source, key; index = k)
        @test drawn(moved) ≈ grids[2]
        k[] = 1
        @test drawn(moved) ≈ grids[1]
        for i in (0, n + 1)
            @test_throws ArgumentError fieldplot(source, key; index = i)
        end
    end
    # a solution without coordinates counts its nodes: node `i` is centered at `i`
    plain = plain_field()
    @test length(plain.t) == 3
    plt = fieldplot(plain, :u; index = 2).plot
    @test drawn(plt) ≈ plain[:u, 2] && !(drawn(plt) ≈ plain[:u, 3])
    box = Makie.data_limits(plt)
    @test all(isapprox.(minimum(box)[1:2], (0.5, 0.5); atol = 1.0e-4))
    @test all(isapprox.(maximum(box)[1:2], (10.5, 8.5); atol = 1.0e-4))
    @test heatmap(plain, :u; index = 2).plot[3][] ≈ plain[:u, 2]
    # a steady solution has one save
    steady = steady_field()
    @test steady isa LatticeFields.Problems.FieldSolution
    @test drawn(fieldplot(steady, :c).plot) ≈ steady[:c][1]
    @test heatmap(steady, :c; index = 1).plot[3][] ≈ steady[:c][1]
    @test_throws ArgumentError fieldplot(steady, :c; index = 2)
    # an integrator draws its current state, and follows it
    integ = init(run.prob, SequentialCPM())
    o = Observable(integ)
    plt = fieldplot(o, :c).plot
    before = copy(drawn(plt))
    step!(integ, 4, true)
    notify(o)
    @test drawn(plt) ≈ current_state(integ).site.c
    @test !(drawn(plt) ≈ before)
    @test_throws ArgumentError fieldplot(integ, :c; index = 1)
end

@testitem "fieldplot: 1D lines, and 3D volumes and planes" setup = [
    MakieSetup, MakieFields,
] tags = [:makie] begin
    using .MakieSetup: plots_of
    using .MakieFields: spot, owned, spot3, spot2, Makie
    using PottsDynamics, CairoMakie
    # 1D: the value over the coordinate
    prob, c, (x,) = spot((20,); spacing = 0.5)
    line = owned(prob; dt = 0.01)
    n = length(line.t)
    _, ax, plt = fieldplot(line, c)
    @test ax isa Axis
    at(plt) = (p = only(plots_of(Lines, plt))[1][]; (first.(p), last.(p)))
    @test at(plt)[1] ≈ collect(line[x]) && at(plt)[2] ≈ line[c][n]
    plt.index = 1
    @test at(plt)[2] ≈ line[c][1] && !(at(plt)[2] ≈ line[c][n])
    # 3D: a volume over the lattice, for the backends that draw volumes
    (; sol, c) = spot3()
    n = length(sol.t)
    volume_of(plt) = only(plots_of(Volume, plt))
    _, _, plt = fieldplot(sol, c)
    @test volume_of(plt)[4][] ≈ sol[c][n]
    @test all(map(d -> all(Tuple(volume_of(plt)[d][]) .≈ (0, (8, 7, 6)[d])), 1:3))
    plt.index = 2
    @test volume_of(plt)[4][] ≈ sol[c][2]
    # a plane of it, as a heatmap in an Axis
    plane(A, axis, k) = collect(selectdim(A, findfirst(==(axis), (:x, :y, :z)), k))
    drawn(plt) = only(plots_of(Heatmap, plt))[3][]
    for (axis, k) in ((:x, 1), (:x, 8), (:y, 3), (:z, 6))
        _, ax, plt = fieldplot(sol, c; slice = axis => k, index = 2)
        @test ax isa Axis && isempty(plots_of(Volume, plt))
        @test drawn(plt) ≈ plane(sol[c][2], axis, k)
        plt.index = 1
        @test drawn(plt) ≈ plane(sol[c][1], axis, k)
        @test !(drawn(plt) ≈ plane(sol[c][2], axis, k))
    end
    plt = fieldplot(sol, c; slice = :z => 2).plot
    plt.slice = :z => 4
    @test drawn(plt) ≈ plane(sol[c][n], :z, 4)
    @test !(drawn(plt) ≈ plane(sol[c][n], :z, 2))
    for slice in (:z => 0, :z => 7, :w => 1)
        @test_throws ArgumentError fieldplot(sol, c; slice)
    end
    @test_throws ArgumentError fieldplot(spot2().sol, :c; slice = :z => 1)
end

@testitem "fieldplot: the axes are lattice coordinates" setup = [
    MakieSetup, MakieFields,
] tags = [:makie] begin
    using .MakieSetup: GRAY, gray, plots_of, sheet, same_color, image
    using .MakieFields: spot, owned, coarse_pair, HEX, Makie
    using PottsDynamics, CairoMakie
    # the outer faces of the drawn grid
    function span(plt)
        box = Makie.data_limits(plt)
        return Tuple(minimum(box))[1:2], Tuple(maximum(box))[1:2]
    end
    near(a, b) = all(all(isapprox.(p, q; atol = 1.0e-4)) for (p, q) in zip(a, b))
    prob, c, (x, y) = spot((16, 12); spacing = 0.5)
    sol = owned(prob; dt = 0.01)
    fig, ax, plt = fieldplot(sol, c)
    @test near(span(plt), ((0, 0), (8, 6)))
    # a new axis keeps the aspect ratio
    @test ax.aspect[] isa Makie.DataAspect
    # the pixel at a node has the node's value: the brightest one is the maximum
    big = Figure(; size = (320, 240), figure_padding = 0)
    ax = Axis(big[1, 1])
    hidedecorations!(ax)
    hidespines!(ax)
    fieldplot!(ax, sol, c; index = 1, colormap = [:black, :white])
    limits!(ax, 0, 8, 0, 6)
    img = image(big)
    brightness = [
        Float64(Makie.RGBf(img[end + 1 - r, q]).r) for q in 10:20:310, r in 10:20:230
    ]
    @test size(brightness) == size(sol[c][1])
    @test argmax(brightness) == argmax(sol[c][1])
    @test argmin(brightness) == argmin(sol[c][1])
    # a node of a coarse field covers its block of sites
    csol, cc, m = coarse_pair()
    for key in (cc, m)
        plt = fieldplot(csol, key).plot
        @test near(span(plt), ((0, 0), (8, 4)))
        @test only(plots_of(Heatmap, plt))[3][] ≈ csol[key][end]
    end
    @test size(csol[m][end]) == (4, 2)
    @test near(span(fieldplot(sheet(), :m).plot), ((0, 0), (16, 12)))
    # a hexagonal field is drawn at the embedded centers, not on a square grid
    hprob, hc, _ = spot((8, 6); grid = (; geometry = HEX))
    hsol = owned(hprob; dt = 0.02)
    grid = hsol[hc][1]
    lims = (0.0, 1.0)
    @test 0 <= minimum(grid) && maximum(grid) <= 1.1
    scale = 40
    fig = Figure(; size = scale .* (11, 6), figure_padding = 0)
    ax = Axis(fig[1, 1])
    hidedecorations!(ax)
    hidespines!(ax)
    fieldplot!(ax, hsol, hc; index = 1, colormap = GRAY, colorrange = lims)
    limits!(ax, 0, 11, 0, 6)
    img = image(fig)
    at((x, y)) = img[end - floor(Int, y * scale), floor(Int, x * scale) + 1]
    embedded(q, r) = (q - 0.5 + (r - 0.5) / 2, sqrt(3) / 2 * (r - 0.5))
    matches(place) = all(
        same_color(at(place(q, r)), gray(grid[q, r], lims); tol = 3 / 255)
            for q in 1:8, r in 1:6
    )
    @test matches(embedded)
    @test !matches((q, r) -> (q - 0.5, r - 0.5))        # control: the sheared picture
end

@testitem "fieldplot: the color range covers the run" setup = [
    MakieSetup, MakieFields,
] tags = [:makie] begin
    using .MakieSetup: KeptFrames, plots_of, sheet, image
    using .MakieFields: spot, owned, spot2, Makie
    using PottsDynamics, CairoMakie
    bar(fig, plt) = Tuple(Float64.(Colorbar(fig[1, 2], plt).limits[]))
    same(a, b) = all(isapprox.(a, b; rtol = 1.0e-5))        # Makie stores Float32
    (; sol, c) = spot2()
    n = length(sol.t)
    whole = extrema(reduce(vcat, vec.(sol[c])))
    @test !same(whole, extrema(sol[c][n]))        # the two rules differ on this run
    fig, _, plt = fieldplot(sol, c)
    @test same(bar(fig, plt), whole)
    plt.index = 1
    @test same(bar(fig, plt), whole)
    # sources that keep no saves in memory use the grid drawn
    run = sheet()
    frames = PottsFrames(KeptFrames(run); prob = run.prob)
    fig, _, plt = fieldplot(frames, :c; index = 2)
    @test same(bar(fig, plt), extrema(run[:c, 2]))
    # a given range and a color scale reach the heatmap
    fig, _, plt = fieldplot(sol, c; colorrange = (0.1, 2), colorscale = log10)
    @test same(bar(fig, plt), (0.1, 2))
    @test only(plots_of(Heatmap, plt)).colorscale[] === log10
    # a uniform field has no width of its own, and still draws
    flat, fc, _ = spot((8, 6); tspan = (0.0, 0.5))
    fsol = owned(remake(flat; u0 = zero(flat.u0)))
    fig, _, plt = fieldplot(fsol, fc)
    lo, hi = bar(fig, plt)
    @test lo < hi && image(fig) isa Matrix
    # an attribute change redraws
    fig, _, plt = fieldplot(sol, c)
    before = image(fig)
    plt.colormap = :magma
    @test image(fig) != before
    # a solution of another size: the grid follows it
    source = Observable{Any}(sol)
    plt = fieldplot(source, :c).plot
    other = owned(first(spot((10, 6))))
    source[] = other
    @test only(plots_of(Heatmap, plt))[3][] ≈ other[:c][end]
    @test size(only(plots_of(Heatmap, plt))[3][]) == (10, 6)
end

@testitem "fieldplot: a change of save reads one grid" setup = [
    MakieSetup, MakieFields,
] tags = [:makie] begin
    using .MakieSetup: plots_of
    using .MakieFields: CountedReads, spot2, spot3, Makie
    using PottsDynamics, CairoMakie
    drawn(plt) = only(plots_of(Heatmap, plt))[3][]
    range_of(plt) = Tuple(only(plots_of(Heatmap, plt)).colorrange[])
    # the grids that `f` reads, with the plot up to date before and after
    function reads(f, plt, source)
        drawn(plt), range_of(plt)
        before = source.reads[]
        f()
        drawn(plt), range_of(plt)
        return source.reads[] - before
    end
    (; sol, c) = spot2()
    n = length(sol.t)
    @test n > 3
    whole = extrema(reduce(vcat, vec.(sol[c])))
    source = CountedReads(sol)
    plt = fieldplot(source, c).plot
    # (Makie computes the range when something asks for it)
    @test all(isapprox.(range_of(plt), whole; rtol = 1.0e-5))
    @test source.reads[] >= n                    # the range covers the saves
    for i in (1, 3, n)
        @test reads(() -> plt.index = i, plt, source) == 1
        @test drawn(plt) ≈ sol[c][i]
        @test all(isapprox.(range_of(plt), whole; rtol = 1.0e-5))
    end
    # a given range reads no other save, and the automatic one reads them all again
    @test reads(() -> plt.colorrange = (0, 2), plt, source) == 0
    @test reads(() -> plt.index = 2, plt, source) == 1
    @test reads(() -> plt.colorrange = Makie.automatic, plt, source) == n
    @test all(isapprox.(range_of(plt), whole; rtol = 1.0e-5))
    # a plane of a 3D field: a change of save reads one grid, a change of plane every save
    cube = spot3()
    source = CountedReads(cube.sol)
    plt = fieldplot(source, cube.c; slice = :z => 2).plot
    @test reads(() -> plt.index = 1, plt, source) == 1
    @test reads(() -> plt.slice = :z => 3, plt, source) == length(cube.sol.t) + 1
    @test drawn(plt) ≈ cube.sol[cube.c][1][:, :, 3]
    # a source with no saves in memory: one grid, and its own range
    source = CountedReads(sol; saves = false)
    o = Observable(source)
    plt = fieldplot(o, c; index = 1).plot
    for i in (2, n)
        @test reads(() -> plt.index = i, plt, source) == 1
        @test all(isapprox.(range_of(plt), extrema(sol[c][i]); rtol = 1.0e-5))
    end
    @test reads(() -> notify(o), plt, source) == 1
end

@testitem "heatmap, contour, contourf and surface of a field" setup = [
    MakieSetup, MakieFields,
] tags = [:makie] begin
    using .MakieSetup: KeptFrames, plots_of, sheet, image
    using .MakieFields: spot2, spot3, Makie
    using PottsDynamics, CairoMakie
    (; sol, ode, c) = spot2()
    run = sheet()
    frames = PottsFrames(KeptFrames(run); prob = run.prob)
    sources = ((sol, c, sol), (ode, :c, ode), (run, :c, run), (frames, :c, run))
    verbs = (
        (heatmap, heatmap!, Heatmap), (contour, contour!, Contour),
        (contourf, contourf!, Contourf), (surface, surface!, Surface),
    )
    @testset "$P of a $(nameof(typeof(source)))" for (draw, draw!, P) in verbs,
            (source, key, reference) in sources

        n = length(reference.t)
        grids = reference[:c]
        fig, ax, plt = draw(source, key; index = 2)
        @test plt isa P && plt[3][] ≈ grids[2]
        # the native plot has a live index too
        plt.index = n
        @test plt[3][] ≈ grids[n]
        @test !(plt[3][] ≈ grids[2])
        # the last save by default, and the form that adds to an axis
        k = Observable(1)
        added = draw!(ax, source, key; index = k)
        @test added isa P && added[3][] ≈ grids[1]
        k[] = 2
        @test added[3][] ≈ grids[2]
        @test draw(source, key).plot[3][] ≈ grids[n]
        @test_throws ArgumentError draw(source, key; index = n + 1)
    end
    integ = init(run.prob, SequentialCPM())
    step!(integ, 2, true)
    @test heatmap(integ, :c).plot[3][] ≈ current_state(integ).site.c
    # a plane of a 3D field
    cube = spot3()
    for (draw, _, P) in verbs
        plt = draw(cube.sol, cube.c; slice = :z => 2, index = 1).plot
        @test plt isa P && plt[3][] ≈ cube.sol[cube.c][1][:, :, 2]
    end
    # the figure of the plan: a log color scale, contours and cells on one axis
    top = maximum(maximum, sol[c])
    k = Observable(2)
    fig, ax, hm = heatmap(
        run, :c; index = k, colormap = :grays, colorscale = log10,
        colorrange = (1.0e-3, maximum(maximum, run[:c]))
    )
    contour!(ax, run, :c; index = k, levels = 5, color = :green)
    pottsplot!(ax, run; index = k, color = nothing)
    first_image = image(fig)
    k[] = 4
    @test image(fig) != first_image && hm[3][] ≈ run[:c, 4]
    @test Colorbar(fig[1, 2], hm) isa Colorbar && top > 0
end

@testitem "field plots refuse what is not a field" setup = [
    MakieSetup, MakieFields,
] tags = [:makie] begin
    using .MakieSetup: plots_of, sheet
    using .MakieFields: spot2, Makie
    using PottsDynamics, CairoMakie
    (; sol, ode, c) = spot2()
    run = sheet()
    for draw in (fieldplot, heatmap)
        @test_throws ArgumentError draw(sol, :nothere)
        for name in (:volume, :dark_volume, :nothere)     # per cell, per save, unknown
            @test_throws ArgumentError draw(run, name)
        end
    end
    @test_throws Exception fieldplot(rand(4, 4), :c)
    # `plot` of a field solution has no time series to draw: the error names `fieldplot`
    for source in (sol, ode)
        @test_throws "fieldplot" plot(source)
        @test_throws ArgumentError plot(source)
        @test_throws "fieldplot" plot(source; idxs = c)
        @test_throws ArgumentError plot(source; idxs = c)
        @test_throws ArgumentError lines(source; idxs = :c)
        # a node number too: the series of one node is a plot of two vectors
        @test_throws "fieldplot" plot(source; idxs = 5)
        node = [u[5] for u in source.u]
        @test lines(source.t, node).plot isa Lines && node ≈ [g[5] for g in source[c]]
    end
    # controls: Makie's own verbs still draw arrays, `sol[c][i]` among them
    @test heatmap(sol[c][end]).plot[3][] ≈ sol[c][end]
    @test heatmap(rand(4, 4)).plot isa Heatmap
end
