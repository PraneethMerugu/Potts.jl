# `pottsplot` and `pottsboundaries` in 2D (D-410): the pixels of each site against oracles
# built from `ownership(sol.u[i])`, `cell_kinds(sol.u[i])` and `sol[x, i]`, for every
# source, color, index and attribute. Each accuracy check has a control that must fail: the
# oracle of another save. 3D is in makie_potts_3d_tests.jl.

@testitem "pottsplot: the colors are the kinds of the owners at each save" setup = [
    MakieSetup,
] tags = [:makie] begin
    using .MakieSetup
    sol = sheet()
    n = length(sol.t)
    @test n == 4
    oracle = [kind_oracle(u) for u in sol.u]
    # the saves differ, so a wrong save shows
    @test all(oracle[i] != oracle[j] for i in 1:n for j in 1:n if i != j)
    style = (; colormap = KINDS, medium_color = MEDIUM)
    for i in 1:n
        fig, _, _ = site_figure(sol; dims = (16, 12), index = i, style...)
        drawn = site_colors(fig, (16, 12))
        @test same_colors(drawn, oracle[i])
        # control: the oracle of any other save does not match
        @test !any(same_colors(drawn, oracle[j]) for j in 1:n if j != i)
    end
    # the default is the last save
    fig, _, _ = site_figure(sol; dims = (16, 12), style...)
    @test same_colors(site_colors(fig, (16, 12)), oracle[n])
    # the image has no colors but those of the oracle: no stray outline or margin
    @test all(px -> any(c -> same_color(px, c), (DARK, LIGHT, MEDIUM)), image(fig))
    # a list of colors is in kind order
    fig, _, _ = site_figure(
        sol; dims = (16, 12), colormap = [DARK, LIGHT], medium_color = MEDIUM
    )
    @test same_colors(site_colors(fig, (16, 12)), oracle[n])
    # control of the reader: exchanged colors do not match
    fig, _, _ = site_figure(
        sol; dims = (16, 12), colormap = [:dark => LIGHT, :light => DARK],
        medium_color = MEDIUM
    )
    @test !same_colors(site_colors(fig, (16, 12)), oracle[n])
end

@testitem "pottsplot: every source draws its state" setup = [MakieSetup] tags = [
    :makie,
] begin
    using .MakieSetup
    dims = (16, 12)
    sol = sheet()
    prob = sol.prob
    frames = PottsFrames(KeptFrames(sol); prob)
    integ = init(prob, SequentialCPM())
    step!(integ, 4, true)
    now = deepcopy(current_state(integ))
    style = (; colormap = [DARK, LIGHT], medium_color = MEDIUM)
    draws(u, source...; kw...) = same_colors(
        site_colors(first(site_figure(source...; dims, style..., kw...)), dims),
        kind_oracle(u)
    )
    @test draws(sol.u[end], sol)
    @test draws(sol.u[end], frames)
    @test draws(sol.u[2], frames; index = 2)
    @test draws(now, integ)
    @test draws(prob.u0, prob)
    @test draws(sol.u[2], prob, sol.u[2])
    @test draws(sol.u[2], sol.u[2])
    # controls: the state of another save, and the initial state of the integrator
    @test !draws(sol.u[3], prob, sol.u[2])
    @test !draws(prob.u0, integ)
    # an Observable of a source, and of a state beside its problem
    for (source, next, u, v) in (
            (sol.u[1], sol.u[3], sol.u[1], sol.u[3]),
            (prob, remake(prob; u0 = sol.u[2]), prob.u0, sol.u[2]),
        )
        o = Observable{Any}(source)
        fig, _, _ = site_figure(o; dims, style...)
        @test same_colors(site_colors(fig, dims), kind_oracle(u))
        o[] = next
        @test same_colors(site_colors(fig, dims), kind_oracle(v))
    end
    state = Observable{Any}(sol.u[1])
    fig, _, _ = site_figure(prob, state; dims, style...)
    state[] = sol.u[4]
    @test same_colors(site_colors(fig, dims), kind_oracle(sol.u[4]))
    # a live run: `notify` after a step redraws the current state
    live = init(prob, SequentialCPM())
    o = Observable(live)
    fig, _, _ = site_figure(o; dims, style...)
    @test same_colors(site_colors(fig, dims), kind_oracle(prob.u0))
    step!(live, 4, true)
    notify(o)
    @test same_colors(site_colors(fig, dims), kind_oracle(now))
    @test !same_colors(site_colors(fig, dims), kind_oracle(prob.u0))
    # the plot reads the states and does not write them
    @test ownership(live.prob.u0) == ownership(prob.u0)
end

@testitem "pottsplot: index is a number, an Observable or a live attribute" setup = [
    MakieSetup,
] tags = [:makie] begin
    using .MakieSetup
    dims = (16, 12)
    sol = sheet()
    n = length(sol.t)
    style = (; colormap = KINDS, medium_color = MEDIUM)
    shows(fig, i) = same_colors(site_colors(fig, dims), kind_oracle(sol.u[i]))
    fig, _, plt = site_figure(sol; dims, index = 1, style...)
    @test shows(fig, 1)
    for i in (3, 2, n)
        plt.index = i
        @test shows(fig, i) && !shows(fig, 1)
    end
    k = Observable(2)
    fig, _, _ = site_figure(sol; dims, index = k, style...)
    @test shows(fig, 2)
    k[] = 4
    @test shows(fig, 4) && !shows(fig, 2)
    # not a save: the error is thrown when the plot is made
    frames = PottsFrames(KeptFrames(sol); prob = sol.prob)
    for source in (sol, frames), i in (0, n + 1)
        @test_throws ArgumentError pottsplot(source; index = i)
    end
    # these sources have no saves to number
    for source in (init(sol.prob, SequentialCPM()), sol.prob, sol.u[1])
        @test_throws ArgumentError pottsplot(source; index = 1)
        @test_throws ArgumentError pottsboundaries(source; index = 1)
    end
    empty = solve(
        sol.prob, SequentialCPM(); save_start = false, save_end = false,
        save_everystep = false
    )
    @test isempty(empty.t)
    @test_throws ArgumentError pottsplot(empty)
    # a bad save set later is an error at the next draw, not a wrong picture
    fig, _, plt = site_figure(sol; dims, index = 1, style...)
    @test_throws "$(n + 1)" begin
        plt.index = n + 1
        image(fig)
    end
end

@testitem "pottsplot: color by cell and by cluster" setup = [MakieSetup] tags = [
    :makie,
] begin
    using .MakieSetup
    dims = (16, 8)
    sol = clustered()
    u = sol.prob.u0
    σ = ownership(u)
    drawn(source...; kw...) = site_colors(
        first(site_figure(source...; dims, medium_color = MEDIUM, kw...)), dims
    )
    one_color(A, sites) = all(c -> c == A[first(sites)], A[sites])
    of(ids...) = findall(in(ids), σ)
    cells = drawn(sol.prob; color = :cell)
    @test all(c -> same_color(c, MEDIUM), cells[of(0)])
    @test all(one_color(cells, of(id)) for id in 1:3)
    @test allunique([cells[first(of(id))] for id in 0:3])
    # cells 1 and 2 are one cluster
    clusters = drawn(sol.prob; color = :cluster)
    @test all(c -> same_color(c, MEDIUM), clusters[of(0)])
    @test one_color(clusters, of(1, 2)) && one_color(clusters, of(3))
    @test clusters[first(of(1))] != clusters[first(of(3))]
    # control: they are two cells
    @test !one_color(cells, of(1, 2))
    # a cell keeps its color during a run
    late = drawn(sol; color = :cell)
    τ = ownership(sol.u[end])
    @test τ != σ
    @test all(late[findfirst(==(id), τ)] == cells[first(of(id))] for id in 1:3)
    # a model without clusters
    @test_throws ArgumentError pottsplot(sheet(); color = :cluster)
end

@testitem "pottsplot: color by a quantity of the model" setup = [MakieSetup] tags = [
    :makie,
] begin
    using .MakieSetup
    dims = (16, 12)
    sol = sheet()
    n = length(sol.t)
    lims = (0.0, 40.0)
    style = (; colormap = GRAY, medium_color = MEDIUM)
    drawn(; kw...) = site_colors(first(site_figure(sol; dims, style..., kw...)), dims)
    # one value per cell: the medium keeps its color
    volumes_at = [cell_oracle(sol.u[i], sol[:volume, i], lims) for i in 1:n]
    # one value per site, the medium's sites too
    top = maximum(maximum, sol[:c])
    field_at = [gray.(sol[:c, i], Ref((0.0, top))) for i in 1:n]
    for i in 1:n
        A = drawn(; index = i, color = :volume, colorrange = lims)
        @test same_colors(A, volumes_at[i])
        B = drawn(; index = i, color = :c, colorrange = (0.0, top))
        @test same_colors(B, field_at[i])
        # controls: another save
        j = mod1(i + 1, n)
        @test !same_colors(A, volumes_at[j]) && !same_colors(B, field_at[j])
    end
    # a symbolic variable is the same quantity as its name
    @test drawn(; color = MakiePDE.c, colorrange = (0.0, top)) ==
        drawn(; color = :c, colorrange = (0.0, top))
    # a cell variable
    @test same_colors(
        drawn(; color = :strength, colorrange = (0.0, 4.0)),
        cell_oracle(sol.u[n], sol[:strength, n], (0.0, 4.0))
    )
    # the quantity follows a live index
    fig, _, plt = site_figure(
        sol; dims, style..., index = 1, color = :volume, colorrange = lims
    )
    plt.index = 3
    @test same_colors(site_colors(fig, dims), volumes_at[3])
    # `sol[x, i]` through the problem: written frames, an integrator, a state
    frames = PottsFrames(KeptFrames(sol); prob = sol.prob)
    for source in ((frames,), (sol.prob, sol.u[n]))
        fig, _, _ = site_figure(
            source...; dims, style..., color = :volume, colorrange = lims
        )
        @test same_colors(site_colors(fig, dims), volumes_at[n])
    end
end

@testitem "pottsplot: color by values, by one color and by nothing" setup = [
    MakieSetup,
] tags = [:makie] begin
    using .MakieSetup
    dims = (16, 12)
    sol = sheet()
    u = sol.u[end]
    σ = ownership(u)
    style = (; colormap = GRAY, medium_color = MEDIUM)
    drawn(; kw...) = site_colors(first(site_figure(sol; dims, style..., kw...)), dims)
    # a vector has one value per cell, an array one per site
    @test same_colors(
        drawn(; color = [1.0, 2.0, 4.0], colorrange = (0, 4)),
        cell_oracle(u, [1.0, 2.0, 4.0], (0, 4))
    )
    ramp = [x + 16.0 * (y - 1) for x in 1:16, y in 1:12]
    @test same_colors(
        drawn(; color = ramp, colorrange = (1, 192)), gray.(ramp, Ref((1, 192)))
    )
    # Float32 and integer values
    for T in (Float32, Int)
        @test same_colors(
            drawn(; color = T[1, 2, 4], colorrange = (0, 4)),
            cell_oracle(u, [1.0, 2.0, 4.0], (0, 4))
        )
    end
    # a missing value has the color `nan_color`
    hole = Makie.RGBf(1, 0, 1)
    A = drawn(; color = [1.0, NaN, 4.0], colorrange = (0, 4), nan_color = hole)
    expected = cell_oracle(u, [1.0, 0.0, 4.0], (0, 4))
    expected[σ .== 2] .= hole
    @test any(==(2), σ) && same_colors(A, expected)
    # one color for every cell
    @test same_colors(
        drawn(; color = DARK), map(s -> s == 0 ? MEDIUM : DARK, σ)
    )
    # no site colors: only what is below shows, here the white axis
    @test all(c -> same_color(c, :white), drawn(; color = nothing))
    # a wrong number of values
    @test_throws ArgumentError pottsplot(sol; color = [1.0, 2.0])
    @test_throws ArgumentError pottsplot(sol; color = ones(12, 16))
end

@testitem "pottsplot: a color that is not a quantity of the model is an error" setup = [
    MakieSetup,
] tags = [:makie] begin
    using .MakieSetup
    sol = sheet()
    # a Symbol is never a color name: the message lists the model's quantities
    text = try
        pottsplot(sol; color = :red)
        ""
    catch e
        e isa ArgumentError || rethrow()
        sprint(showerror, e)
    end
    @test occursin("dark_volume", text) && occursin("strength", text)
    # one value per save is not a color of the cells
    @test_throws ArgumentError pottsplot(sol; color = :dark_volume)
    # a state alone knows no model, so no observables and no variables of the model
    @test_throws ArgumentError pottsplot(sol.u[1]; color = :dark_volume)
    @test_throws ArgumentError pottsplot(sol.u[1]; color = :red)
    # an unknown keyword is an error, not a no-op: the old visual test passed one
    @test_throws Makie.InvalidAttributeError pottsplot(
        sol; cell_colors = Dict(1 => :red)
    )
    @test_throws Makie.InvalidAttributeError pottsplot(sol; encoding = 1)
    # controls: the right calls draw
    @test pottsplot(sol; color = :volume) isa Makie.FigureAxisPlot
    @test pottsplot(sol; color = Makie.RGBf(1, 0, 0)) isa Makie.FigureAxisPlot
end

@testitem "pottsplot: the color range covers the run, and Colorbar shows it" setup = [
    MakieSetup,
] tags = [:makie] begin
    using .MakieSetup
    dims = (16, 12)
    sol = sheet()
    n = length(sol.t)
    frames = PottsFrames(KeptFrames(sol); prob = sol.prob)
    bar(fig, plt) = Tuple(Float64.(Colorbar(fig[1, 2], plt).limits[]))
    range_of(i) = extrema(sol[:volume, i])
    whole = extrema(reduce(vcat, sol[:volume]))
    @test whole != range_of(n)          # the two rules differ on this run
    fig, _, plt = pottsplot(sol; color = :volume)
    @test all(bar(fig, plt) .≈ whole)
    plt.index = 1
    @test all(bar(fig, plt) .≈ whole)    # it does not drift in a video
    fig, _, plt = pottsplot(sol; color = :c)
    fields = extrema(reduce(vcat, vec.(sol[:c])))
    @test all(isapprox.(bar(fig, plt), fields; rtol = 1.0e-5))        # Makie: Float32
    # written frames are read one at a time: the range is the frame's
    fig, _, plt = pottsplot(frames; color = :volume, index = n)
    @test all(bar(fig, plt) .≈ range_of(n))
    fig, _, plt = pottsplot(sol.prob, sol.u[n]; color = :volume)
    @test all(bar(fig, plt) .≈ range_of(n))
    # a given range wins, and the bar follows a change of it
    fig, _, plt = pottsplot(sol; color = :volume, colorrange = (0, 50))
    cb = Colorbar(fig[1, 2], plt)
    @test Tuple(cb.limits[]) == (0, 50)
    plt.colorrange = (0, 60)
    @test Tuple(cb.limits[]) == (0, 60)
    # the range is the scale of the pixels too
    fig, _, _ = site_figure(
        sol; dims, color = :volume, colormap = GRAY, medium_color = MEDIUM
    )
    @test same_colors(
        site_colors(fig, dims), cell_oracle(sol.u[n], sol[:volume, n], whole)
    )
end

@testitem "pottsplot: values per cell when the saves have different cells" setup = [
    MakieSetup,
] tags = [:makie] begin
    using .MakieSetup
    # Two cells at save 1 and four at save 2, as after two divisions: the runs of two
    # problems of one type, joined. No copy is accepted, so the cells stay as they are.
    dims = (8, 6)
    parents = zeros(Int32, dims)
    parents[2:3, 2:5] .= 1
    parents[6:7, 2:5] .= 2
    daughters = copy(parents)
    daughters[2:3, 4:5] .= 3
    daughters[6:7, 4:5] .= 4
    still = CorePotts.CPMFunction(
        (st, p, prop, ctx) -> 1.0e6; temperature = (st, p, prop, ctx) -> 1.0
    )
    function trajectory(σ)
        u = initial_state(σ, ones(Int32, maximum(σ)))
        return solved(PottsProblem(still, u, Lattice(dims), (0, 1), (;)); saveat = 1)
    end
    sol = trajectory(daughters)
    sol.u[1] = trajectory(parents).u[1]
    @test [maximum(ownership(u)) for u in sol.u] == [2, 4]
    style = (; dims, colormap = GRAY, medium_color = MEDIUM)
    bar(fig, plt) = Tuple(Float64.(Colorbar(fig[1, 2], plt).limits[]))
    # the values fit the drawn save, and need not fit another one
    fig, _, _ = site_figure(sol; style..., index = 1, color = [1.0, 2.0])
    @test same_colors(site_colors(fig, dims), cell_oracle(sol.u[1], [1.0, 2.0], (1, 2)))
    fig, _, plt = pottsplot(sol; index = 1, color = [1.0, 2.0])
    @test bar(fig, plt) == (1, 2)
    # colors in place of values
    fig, _, _ = site_figure(sol; style..., index = 1, color = [DARK, LIGHT])
    @test same_colors(
        site_colors(fig, dims),
        map(s -> s == 0 ? MEDIUM : (DARK, LIGHT)[s], ownership(sol.u[1]))
    )
    # values for the save with more cells: they fit every save, and the range is that of the
    # values, so it does not change with the save
    values = [1.0, 2.0, 3.0, 5.0]
    fig, _, plt = site_figure(sol; style..., index = 2, color = values)
    for i in (2, 1)
        plt.index = i
        @test same_colors(site_colors(fig, dims), cell_oracle(sol.u[i], values, (1, 5)))
    end
    fig, _, plt = pottsplot(sol; index = 1, color = values)
    @test bar(fig, plt) == (1, 5)
    # control: too few values for the drawn save are an error
    @test_throws ArgumentError pottsplot(sol; index = 2, color = [1.0, 2.0])
    @test_throws ArgumentError pottsplot(sol; color = [DARK, LIGHT])
end

@testitem "pottsplot: a change of an attribute redraws" setup = [MakieSetup] tags = [
    :makie,
] begin
    using .MakieSetup
    dims = (16, 12)
    sol = sheet()
    u = sol.u[end]
    fig, _, plt = site_figure(sol; dims, colormap = KINDS, medium_color = :black)
    before = image(fig)
    plt.medium_color = MEDIUM
    @test image(fig) != before
    @test same_colors(site_colors(fig, dims), kind_oracle(u))
    plt.colormap = [:dark => LIGHT, :light => DARK]
    @test same_colors(site_colors(fig, dims), kind_oracle(u, (LIGHT, DARK)))
    # hidden, the plot leaves the axis empty, its outlines and links too
    plt.boundaries = true
    plt.links = true
    @test image(fig) != before
    plt.visible = false
    @test all(px -> same_color(px, :white), image(fig))
    plt.visible = true
    @test !all(px -> same_color(px, :white), image(fig))
end

@testitem "pottsplot: a new axis keeps the aspect ratio of the lattice" setup = [
    MakieSetup,
] tags = [:makie] begin
    using .MakieSetup
    sol = sheet()               # 16 × 12 sites
    for draw in (pottsplot, pottsboundaries)
        fig, ax, plt = draw(sol)
        @test ax isa Axis && ax.aspect[] isa Makie.DataAspect
        limits!(ax, 0, 16, 0, 12)
        image(fig)
        width, height = Makie.widths(ax.scene.viewport[])
        @test isapprox(width / height, 16 / 12; atol = 0.02)
    end
    # an explicit aspect wins
    _, ax, _ = pottsplot(sol; axis = (; aspect = 2))
    @test ax.aspect[] == 2
    # a figure position and an axis
    fig = Figure()
    ax, plt = pottsplot(fig[1, 2], sol)
    @test ax isa Axis && plt isa Makie.Plot{pottsplot}
    @test pottsplot!(ax, sol) isa Makie.Plot{pottsplot}
    @test pottsplot!(sol) isa Makie.Plot{pottsplot}
    # site `i` covers `[i - 1, i]`: the plot covers `[0, dims]`
    box = Makie.data_limits(plt)
    @test all(isapprox.(Makie.minimum(box)[1:2], (0, 0); atol = 1.0e-6))
    @test all(isapprox.(Makie.maximum(box)[1:2], (16, 12); atol = 1.0e-6))
end

@testitem "outlines: every edge between two owners, and no edge of the lattice" setup = [
    MakieSetup,
] tags = [:makie] begin
    using .MakieSetup
    # the unit edges of segments given as pairs of points: a long segment is many edges
    function unit_edges(points)
        out = Set{NTuple{2, NTuple{2, Int}}}()
        for k in 1:2:length(points)
            a, b = extrema((Tuple(points[k]), Tuple(points[k + 1])))
            a, b = map(p -> round.(Int, p), (a, b))
            d = sign.(b .- a)
            @assert count(!iszero, d) == 1          # along one axis
            while a != b
                push!(out, (a, a .+ d))
                a = a .+ d
            end
        end
        return out
    end
    function edge_oracle(σ)
        out = Set{NTuple{2, NTuple{2, Int}}}()
        nx, ny = size(σ)
        for y in 1:ny, x in 1:nx
            x < nx && σ[x, y] != σ[x + 1, y] && push!(out, ((x, y - 1), (x, y)))
            y < ny && σ[x, y] != σ[x, y + 1] && push!(out, ((x - 1, y), (x, y)))
        end
        return out
    end
    ink = Makie.RGBf(1, 0, 1)
    sol = sheet()
    n = length(sol.t)
    oracle = [edge_oracle(ownership(u)) for u in sol.u]
    @test allunique(oracle)
    _, _, plt = pottsplot(sol; strokecolor = ink, index = 1)
    _, _, alone = pottsboundaries(sol; color = ink, index = 1)
    @test alone isa Makie.Plot{pottsboundaries}
    for p in (plt, alone), i in 1:n
        p.index = i
        edges = unit_edges(segments_of(p, ink))
        @test edges == oracle[i]
        @test edges != oracle[mod1(i + 1, n)]          # control: another save
    end
    # on by default (D-396), and off for a publication figure
    @test plt.boundaries[] === true
    default = image(first(pottsplot(sol)))
    @test default == image(first(pottsplot(sol; boundaries = true)))
    @test default != image(first(pottsplot(sol; boundaries = false)))
    # the flag is live, and the segments are hidden with it, for the backends that draw
    # each child by its own `visible`
    @test !isempty(segments_of(plt, ink))
    plt.boundaries = false
    @test isempty(segments_of(plt, ink))
    plt.boundaries = true
    plt.visible = false
    @test isempty(segments_of(plt, ink))
    # the width
    thick = pottsplot(sol; strokewidth = 5, strokecolor = ink).plot
    widths = [
        s.linewidth[] for s in plots_of(LineSegments, thick) if same_color(s.color[], ink)
    ]
    @test widths == [5]
end

@testitem "links: the segments join the centroids of linked cells" setup = [
    MakieSetup,
] tags = [:makie] begin
    using .MakieSetup
    ink = Makie.RGBf(1, 0, 1)
    sol = sheet()
    # the centroid of a cell that touches no seam, in site coordinates
    function centroid(u, id)
        sites = findall(==(id), ownership(u))
        return ntuple(d -> sum(s[d] - 0.5 for s in sites) / length(sites), 2)
    end
    # the segments of one link: both centroids are ends, and the length is the distance
    function joins(points, a, b)
        ends = [Tuple(p) for p in points]
        near(p, q) = hypot((p .- q)...) < 1.0e-4
        len = sum(hypot((ends[k + 1] .- ends[k])...) for k in 1:2:length(ends); init = 0.0)
        return any(p -> near(p, a), ends) && any(p -> near(p, b), ends) &&
            isapprox(len, hypot((a .- b)...); atol = 1.0e-4)
    end
    for i in (1, 3)
        u = sol.u[i]
        x = [centroid(u, id) for id in 1:3]
        _, _, plt = pottsplot(sol; index = i, links = :bond, linkcolor = ink)
        @test joins(segments_of(plt, ink), x[1], x[2])
        @test !joins(segments_of(plt, ink), x[1], x[3])        # control: the other link
        _, _, plt = pottsplot(sol; index = i, links = :tether, linkcolor = ink)
        @test joins(segments_of(plt, ink), x[1], x[3])
    end
    # `true` draws the links of every relationship
    count_of(links) = length(
        segments_of(pottsplot(sol; index = 1, links, linkcolor = ink).plot, ink)
    )
    @test count_of(true) == count_of(:bond) + count_of(:tether) > 0
    # off by default
    @test count_of(false) == 0
    @test isempty(segments_of(pottsplot(sol; linkcolor = ink).plot, ink))
    # they follow a live index
    _, _, plt = pottsplot(sol; index = 1, links = :bond, linkcolor = ink)
    plt.index = 4
    @test joins(segments_of(plt, ink), centroid(sol.u[4], 1), centroid(sol.u[4], 2))
    @test_throws ArgumentError pottsplot(sol; links = :nothere)
end

@testitem "hexagonal lattice: true hexagons at the embedded centers" setup = [
    MakieSetup,
] tags = [:makie] begin
    using .MakieSetup
    sol = hex()
    prob = sol.prob
    lat = prob.lattice
    u = sol.u[end]
    σ = ownership(u)
    nq, nr = size(σ)
    center(q, r) = CorePotts.embed(lat, (q - 0.5, r - 0.5))
    # the lattice spans 16 × 7 units; `scale` pixels per unit
    scale = 40
    fig = Figure(; size = scale .* (16, 7), figure_padding = 0)
    ax = Axis(fig[1, 1])
    hidedecorations!(ax)
    hidespines!(ax)
    pottsplot!(
        ax, sol; colormap = [DARK], medium_color = MEDIUM, boundaries = false
    )
    limits!(ax, 0, 16, 0, 7)
    img = image(fig)
    function at((x, y))
        col, row = floor(Int, x * scale) + 1, floor(Int, y * scale) + 1
        return Makie.RGBf(img[end + 1 - clamp(row, 1, size(img, 1)), clamp(col, 1, end)])
    end
    kind(q, r) = σ[q, r] == 0 ? MEDIUM : DARK
    sites = [(q, r) for q in 1:nq, r in 1:nr]
    @test all(same_color(at(center(q, r)), kind(q, r)) for (q, r) in sites)
    # near the upper corner of its hexagon (0.577 from the center), the site still has its
    # color: a circle or a square of width 1 ends at 0.5
    corner(q, r) = center(q, r) .+ (0.0, 0.53)
    @test all(same_color(at(corner(q, r)), kind(q, r)) for (q, r) in sites if r < nr)
    # control: the sheared picture, sites at their lattice coordinates, does not match
    @test !all(same_color(at((q - 0.5, r - 0.5)), kind(q, r)) for (q, r) in sites)
    # a quantity and a live index use the same centers
    @test pottsplot(sol; color = :volume, index = 1) isa Makie.FigureAxisPlot
end

@testitem "hexagonal lattice: outlines on the hexagon edges" setup = [
    MakieSetup,
] tags = [:makie] begin
    using .MakieSetup
    ink = Makie.RGBf(1, 0, 1)
    prob = hex().prob
    lat = prob.lattice
    σ = ownership(prob.u0)
    nq, nr = size(σ)
    center(q, r) = CorePotts.embed(lat, (q - 0.5, r - 0.5))
    # an outline is midway between the centers of two neighbors with different owners, and
    # its length is that of a hexagon edge, 1/√3; across the periodic seam there is none
    mids = Set{NTuple{2, Float64}}()
    for q in 1:nq, r in 1:nr, (dq, dr) in ((1, 0), (0, 1), (1, -1))
        (1 <= q + dq <= nq && 1 <= r + dr <= nr) || continue
        σ[q, r] == σ[q + dq, r + dr] && continue
        m = (center(q, r) .+ center(q + dq, r + dr)) ./ 2
        push!(mids, round.(m; digits = 3) .+ 0.0)
    end
    points = [Tuple(p) for p in segments_of(pottsplot(prob; strokecolor = ink).plot, ink)]
    pairs = [(points[k], points[k + 1]) for k in 1:2:length(points)]
    @test Set(round.((a .+ b) ./ 2; digits = 3) .+ 0.0 for (a, b) in pairs) == mids
    @test length(pairs) == length(mids)
    @test all(isapprox(hypot((a .- b)...), 1 / sqrt(3); atol = 1.0e-3) for (a, b) in pairs)
end

@testitem "links: a link across a periodic seam is two half segments" setup = [
    MakieSetup,
] tags = [:makie] begin
    using .MakieSetup
    ink = Makie.RGBf(1, 0, 1)
    prob = hex().prob
    lat = prob.lattice
    # cells 1 and 2 have centroids at q = 1 and q = 11 (site coordinates) of 12, r = 3: the
    # short way is 2 sites across the seam, so each half is 1 long
    a, b = CorePotts.embed(lat, (1.0, 3.0)), CorePotts.embed(lat, (11.0, 3.0))
    a_out, b_out = CorePotts.embed(lat, (0.0, 3.0)), CorePotts.embed(lat, (12.0, 3.0))
    plt = pottsplot(prob; links = true, linkcolor = ink).plot
    points = [Tuple(p) for p in segments_of(plt, ink)]
    @test length(points) == 4
    segments = [Set((points[k], points[k + 1])) for k in 1:2:length(points)]
    joins(s, p, q) = all(x -> any(y -> hypot((x .- y)...) < 1.0e-4, s), (p, q))
    @test count(s -> joins(s, a, a_out), segments) == 1
    @test count(s -> joins(s, b, b_out), segments) == 1
    # control: no segment runs through the lattice
    @test !any(s -> joins(s, a, b), segments)
end

@testitem "obstacles follow the frozen sites of each save" setup = [MakieSetup] tags = [
    :makie,
] begin
    using .MakieSetup
    dims = (30, 30)
    sol = released()
    prob = sol.prob
    n = length(sol.t)
    σ(i) = ownership(sol.u[i])
    # obstacles are the frozen sites of the medium: a frozen cell keeps its cell color
    mask(i) = CorePotts.frozen_sites(prob, sol.u[i]) .& (σ(i) .== 0)
    drawn(source...; kw...) = site_colors(
        first(
            site_figure(
                source...; dims, colormap = [DARK, LIGHT], medium_color = MEDIUM,
                obstacle_color = OBSTACLE, kw...
            )
        ), dims
    )
    function oracle(i, obstacles)
        A = kind_oracle(sol.u[i])
        A[obstacles] .= OBSTACLE
        return A
    end
    @test all(mask(i)[1:2, :] == trues(2, 30) for i in 1:n)
    for i in (1, n)
        @test same_colors(drawn(sol; index = i), oracle(i, mask(i)))
    end
    # cell 2 is frozen at the first save and released at the last
    @test any(CorePotts.frozen_sites(prob, sol.u[1]) .& (σ(1) .== 2))
    # control: the mask of the initial state would draw the sites that cell 2 left
    stale = prob.frozen .& (σ(n) .== 0)
    @test count(stale) > count(mask(n))
    @test !same_colors(drawn(sol; index = n), oracle(n, stale))
    # the other sources with a lattice give the same picture
    last_one = drawn(sol; index = n)
    @test drawn(PottsFrames(KeptFrames(sol); prob)) == last_one
    @test drawn(prob, sol.u[n]) == last_one
    # a state alone knows no obstacles
    @test same_colors(drawn(sol.u[n]), kind_oracle(sol.u[n]))
end

@testitem "a hand-written model: the state's own columns are its quantities" setup = [
    MakieSetup,
] tags = [:makie] begin
    using .MakieSetup
    # a `CPMFunction` whose `sys` names no quantities (a type of the user, or none), beside
    # a compiled model, whose names come from `sys`
    prob = released_problem()
    dims = (30, 30)
    u = prob.u0
    plain = PottsProblem(
        CorePotts.CPMFunction(prob.f.delta_H; temperature = prob.f.temperature), u,
        prob.lattice, prob.tspan, prob.p
    )
    @test plain.f.sys === nothing && prob.f.sys isa ReleasedKind
    lims = (0, 72)
    for p in (prob, plain)
        fig, _, _ = site_figure(
            p; dims, color = :volume, colormap = GRAY, colorrange = lims,
            medium_color = MEDIUM, obstacle_color = MEDIUM
        )
        @test same_colors(
            site_colors(fig, dims), cell_oracle(u, CorePotts.volumes(u), lims)
        )
        @test_throws ArgumentError pottsplot(p; color = :nothere)
        # no names: the kinds have numbers
        _, ax, _ = pottsplot(p)
        labels = [
            string(to_value(e.label)) for (_, g) in axislegend(ax).entrygroups[] for e in g
        ]
        @test "Kind 1" in labels && "Kind 2" in labels
    end
    # the compiled model keeps its names: an observable is not a column of the state
    @test !haskey(sheet().u[1].cell, :dark_volume)
    @test pottsplot(sheet(); color = MakiePDE.c) isa Makie.FigureAxisPlot
end

@testitem "the lattice spacing scales the axes" setup = [MakieSetup] tags = [
    :makie,
] begin
    using .MakieSetup
    prob = released_problem()
    scaled = PottsProblem(
        prob.f, prob.u0, prob.lattice, prob.tspan, prob.p; frozen = prob.frozen,
        spacing = (0.5, 2.0)
    )
    style = (; colormap = [DARK, LIGHT], medium_color = MEDIUM, obstacle_color = MEDIUM)
    fig, _, plt = site_figure(scaled; dims = (30, 30), spacing = (0.5, 2.0), style...)
    @test same_colors(site_colors(fig, (30, 30)), kind_oracle(prob.u0))
    box = Makie.data_limits(plt)
    @test all(isapprox.(Makie.widths(box)[1:2], (15, 60); atol = 1.0e-4))
end

@testitem "axislegend shows the names of the kinds (#309)" setup = [MakieSetup] tags = [
    :makie,
] begin
    using .MakieSetup
    # the label and the colors of each entry of a legend
    entries(leg) = [
        (
            string(to_value(e.label)),
            [
                to_value(v) for el in e.elements for (k, v) in el.attributes
                    if occursin("color", string(k)) && !occursin("colormap", string(k))
            ],
        )
            for (_, group) in leg.entrygroups[] for e in group
    ]
    labels(leg) = first.(entries(leg))
    has_color(cs, c) = any(cs) do x
        x isa Union{Symbol, Makie.Colorant, Tuple} && same_color(x, c)
    end
    sol = sheet()
    fig, ax, _ = pottsplot(sol; colormap = KINDS, medium_color = MEDIUM)
    leg = axislegend(ax)
    @test labels(leg) == ["medium", "dark", "light"]
    for ((_, colors), c) in zip(entries(leg), (MEDIUM, DARK, LIGHT))
        @test has_color(colors, c)
        @test !has_color(colors, OBSTACLE)
    end
    @test image(fig) isa Matrix
    # the outlines and links add no entries
    _, ax, _ = pottsplot(sol; boundaries = true, links = true)
    @test labels(axislegend(ax)) == ["medium", "dark", "light"]
    # a state alone has numbers, not names
    _, ax, _ = pottsplot(sol.u[1])
    @test "Kind 1" in labels(axislegend(ax)) && "Kind 2" in labels(axislegend(ax))
    # names with their problem
    _, ax, _ = pottsplot(sol.prob, sol.u[1])
    @test "dark" in labels(axislegend(ax))
    # a series beside it keeps its own entry
    lines!(ax, 1:3, 1:3; label = "front")
    @test "front" in labels(axislegend(ax))
end

@testitem "DataInspector: the tooltip of a 2D site" setup = [MakieSetup] tags = [
    :makie,
] begin
    using .MakieSetup
    # CairoMakie cannot pick a plot under the mouse, so the item calls what a pick calls
    function tooltip(fig, ax, plt, child, site, point)
        inspector = DataInspector(fig; enabled = false)
        image(fig)
        scene = ax.scene
        px = Makie.project(scene, Makie.Point2f(point)) .+ Makie.origin(scene.viewport[])
        events(fig).mouseposition[] = Tuple(Float64.(px))
        dims = size(ownership(sheet().u[1]))
        i = LinearIndices(dims)[site...]
        @test Makie.show_data_recursion(inspector, child, i)
        return string(inspector.plot.text[])
    end
    sol = sheet()
    n = length(sol.t)
    σ = ownership(sol.u[n])
    fig, ax, plt = pottsplot(sol; color = :c, inspect = (:volume, :strength))
    sites = filter(p -> p isa Union{Heatmap, Makie.Image}, plots_of(Makie.Plot, plt))
    child = last(filter(p -> p.visible[] && p.inspectable[], sites))
    for id in 1:3
        s = Tuple(findfirst(==(id), σ))
        text = tooltip(fig, ax, plt, child, s, s .- 0.5)
        name = cell_kinds(sol.u[n])[id] == 1 ? "dark" : "light"
        @test occursin("cell $id ($name)", text)
        @test occursin("volume $(count(==(id), σ))", text)
        @test occursin("strength", text)
        @test occursin("site ($(s[1]), $(s[2]))", text)
    end
    s = Tuple(findfirst(==(0), σ))
    text = tooltip(fig, ax, plt, child, s, s .- 0.5)
    @test occursin("medium", text) && !occursin("cell", text)
end

@testitem "Makie.record with plt.index draws each save" setup = [MakieSetup] tags = [
    :makie,
] begin
    using .MakieSetup
    # a source of frames that counts its reads
    struct CountedFrames{S}
        source::S
        reads::Vector{Int}
    end
    CorePotts.frame_times(c::CountedFrames) = CorePotts.frame_times(c.source)
    function CorePotts.read_frame(c::CountedFrames, i)
        push!(c.reads, i)
        return CorePotts.read_frame(c.source, i)
    end
    dims = (16, 12)
    sol = sheet()
    style = (; colormap = KINDS, medium_color = MEDIUM)
    mktempdir() do dir
        fig, ax, plt = site_figure(sol; dims, index = 1, style...)
        seen = Matrix{Makie.RGBf}[]
        file = joinpath(dir, "run.gif")
        @test record(fig, file, eachindex(sol.t); framerate = 2) do i
            plt.index = i
            push!(seen, site_colors(fig, dims))
        end == file
        @test all(same_colors.(seen, kind_oracle.(sol.u)))
        @test filesize(file) > 100 && read(file, 3) == b"GIF"
    end
    # written frames are read when they are drawn, not all at the start
    source = CountedFrames(KeptFrames(sol), Int[])
    fig, _, plt = site_figure(
        PottsFrames(source; prob = sol.prob); dims, index = 1, style...
    )
    @test same_colors(site_colors(fig, dims), kind_oracle(sol.u[1]))
    @test Set(source.reads) == Set([1])
    plt.index = 3
    @test same_colors(site_colors(fig, dims), kind_oracle(sol.u[3]))
    @test Set(source.reads) == Set([1, 3])
end

@testitem "a redraw stays under generous allocation ceilings" setup = [
    MakieSetup,
] tags = [:makie] begin
    using .MakieSetup
    # 256 × 256 sites, 256 cells of 16 × 16 sites; the second state has other kinds and
    # shifted cells, so every array of the plot is computed again
    cells = [(x - 1) ÷ 16 + 16 * ((y - 1) ÷ 16) + 1 for x in 1:256, y in 1:256]
    a = initial_state(cells, [mod1(c, 6) for c in 1:256])
    b = initial_state(circshift(cells, (3, 5)), [mod1(c + 1, 6) for c in 1:256])
    # the drawn data of every child, without a backend
    resolve(plt) = foreach(plots_of(Makie.Plot, plt)) do p
        p.converted[]
        haskey(p.attributes, :scaled_color) && p.scaled_color[]
    end
    function redraw_bytes(; kw...)
        state = Observable(a)
        plt = pottsplot(state; kw...).plot
        states = Iterators.Stateful(Iterators.cycle((b, a)))
        draw() = (state[] = popfirst!(states); resolve(plt))
        draw()
        draw()
        return minimum(@allocated(draw()) for _ in 1:3)
    end
    # the ceilings of the encodings and the outlines that these replace (8, 20 and 4 MiB)
    @test redraw_bytes(; color = :kind, boundaries = false) <= 8 * 2^20
    @test redraw_bytes(; color = :cell, boundaries = false) <= 20 * 2^20
    @test redraw_bytes(; color = :kind, boundaries = true) <= (8 + 4) * 2^20
end
