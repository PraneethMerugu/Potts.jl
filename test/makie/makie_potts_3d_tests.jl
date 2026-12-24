# `pottsplot` of a 3D lattice (D-410): voxels in an `Axis3`, and `slice = :z => k` as a 2D
# plot in an `Axis`. The voxels are read back as positions and colors and compared with
# `ownership` and `cell_kinds`; the planes are read from the pixels.

@testitem "pottsplot 3D: voxels at the sites of the cells" setup = [MakieSetup] tags = [
    :makie,
] begin
    using .MakieSetup
    sol = block()
    n = length(sol.t)
    # the drawn voxels: site => color (Makie puts voxel (i, j, k) in the middle of its box)
    function voxels_of(plt)
        v = only(plots_of(Makie.Voxels, plt))
        site(p) = CartesianIndex(round.(Int, Tuple(p) .+ 0.5)...)
        sites = site.(Makie.voxel_positions(v))
        return Dict(zip(sites, Makie.voxel_colors(v)))
    end
    occupied(σ) = Set(findall(>(0), σ))
    # a site is hidden when its six neighbors are cells
    function exposed(σ)
        axes_of = CartesianIndex.(((1, 0, 0), (0, 1, 0), (0, 0, 1)))
        hidden(I) = all(axes_of) do d
            all(J -> checkbounds(Bool, σ, J) && σ[J] > 0, (I - d, I + d))
        end
        return Set(I for I in occupied(σ) if !hidden(I))
    end
    fig, ax, plt = pottsplot(sol; colormap = KINDS, index = 1)
    # an `Axis3` clips its plots to its limits, and the limits are set at display: only
    # then is it known that nothing shows the inside
    image(fig)
    @test ax isa Axis3 && ax.aspect[] === :data
    @test plt isa Makie.Plot{pottsplot}
    for i in 1:n
        plt.index = i
        u = sol.u[i]
        σ, k = ownership(u), cell_kinds(u)
        drawn = voxels_of(plt)
        # every exposed voxel is drawn, and no medium
        @test exposed(σ) ⊆ keys(drawn) ⊆ occupied(σ)
        @test all(same_color(c, (DARK, LIGHT)[k[σ[I]]]) for (I, c) in drawn)
        # control: another save
        τ = ownership(sol.u[mod1(i + 1, n)])
        @test !(exposed(τ) ⊆ keys(drawn) ⊆ occupied(τ))
    end
    # the hidden voxels are left out when nothing can show them, and only then
    σ = ownership(sol.u[n])
    @test length(exposed(σ)) < length(occupied(σ))
    @test length(voxels_of(plt)) < length(occupied(σ))
    glass_fig, _, glass = pottsplot(sol; colormap = KINDS, alpha = 0.5)
    image(glass_fig)
    @test Set(keys(voxels_of(glass))) == occupied(σ)
    # so the picture is the same as with all the voxels (`alpha` just below 1 keeps them)
    solid, full = map((1.0, 0.9999)) do alpha
        image(first(pottsplot(sol; colormap = KINDS, alpha)))
    end
    @test all(same_color.(solid, full; tol = 3 / 255))
    @test !all(c -> same_color(c, :white), solid)
    # `alpha` is live
    plt.alpha = 0.5
    @test Set(keys(voxels_of(plt))) == occupied(σ)
    plt.alpha = 1.0
    @test Set(keys(voxels_of(plt))) != occupied(σ)
    # limits that cut through the cells show the inside, so no voxel is left out
    cut_fig, cut_ax, cut = pottsplot(sol; colormap = KINDS)
    limits!(cut_ax, 0, 4, 0, 9, 0, 8)
    image(cut_fig)
    @test Set(keys(voxels_of(cut))) == occupied(σ)
    # the sites are at the same coordinates as in 2D: `[0, dims]`
    box = Makie.data_limits(plt)
    @test all(isapprox.(Makie.minimum(box), 0; atol = 1.0e-4))
    @test all(isapprox.(Makie.maximum(box), (10, 9, 8); atol = 1.0e-4))
end

@testitem "pottsplot 3D: colors, sources and the free camera" setup = [
    MakieSetup,
] tags = [:makie] begin
    using .MakieSetup
    sol = block()
    u = sol.u[end]
    σ = ownership(u)
    frames = PottsFrames(KeptFrames(sol); prob = sol.prob)
    integ = init(sol.prob, SequentialCPM())
    for source in ((sol,), (frames,), (integ,), (sol.prob,), (sol.prob, u), (u,))
        fig, ax, plt = pottsplot(source...)
        @test ax isa Axis3 && length(plots_of(Makie.Voxels, plt)) == 1
        @test image(fig) isa Matrix
    end
    # `(color, site)` of the drawn voxels: one color per cell, and different cells differ.
    # (Voxel ids are `UInt8`, so the exact colors of D-172 are checked in 2D.)
    function colors_by_cell(plt)
        v = only(plots_of(Makie.Voxels, plt))
        out = Dict{Int, Set{Any}}()
        for (p, c) in zip(Makie.voxel_positions(v), Makie.voxel_colors(v))
            id = σ[round.(Int, Tuple(p) .+ 0.5)...]
            push!(get!(out, id, Set{Any}()), rgb(c))
        end
        return out
    end
    by_cell = colors_by_cell(pottsplot(sol; color = :cell).plot)
    @test sort!(collect(keys(by_cell))) == [1, 2]
    @test all(c -> length(c) == 1, values(by_cell)) && by_cell[1] != by_cell[2]
    # a value per cell on a black-to-white scale
    by_value = colors_by_cell(
        pottsplot(sol; color = [1.0, 3.0], colormap = GRAY, colorrange = (0, 4)).plot
    )
    for (id, v) in ((1, 1.0), (2, 3.0))
        @test same_color(only(by_value[id]), gray(v, (0, 4)); tol = 4 / 255)
    end
    fig, _, plt = pottsplot(sol; color = :volume)
    @test all(
        Tuple(Colorbar(fig[1, 2], plt).limits[]) .≈ extrema(reduce(vcat, sol[:volume]))
    )
    # the free camera on request
    _, ax, plt = pottsplot(sol; axis = (; type = LScene))
    @test ax isa LScene && length(plots_of(Makie.Voxels, plt)) == 1
    # the legend names the kinds
    _, ax, _ = pottsplot(sol)
    leg = Legend(Figure()[1, 1], ax)
    labels = [string(to_value(e.label)) for (_, g) in leg.entrygroups[] for e in g]
    @test labels == ["dark", "light"]
end

# Makie holds a voxel plot's colors in a palette of at most 255. A plot with more colors
# draws each cell in a color near its own.
@testitem "pottsplot 3D: more than 255 colors" setup = [MakieSetup] tags = [
    :makie,
] begin
    using .MakieSetup
    # 400 cells of one site each
    dims, n = (10, 10, 4), 400
    σ = reshape(collect(Int32, 1:n), dims)
    u = initial_state(σ, ones(Int32, n))
    # `(cell, color)` of the drawn voxels
    function drawn(color)
        v = only(plots_of(Makie.Voxels, pottsplot(u; color).plot))
        cells = [σ[round.(Int, Tuple(p) .+ 0.5)...] for p in Makie.voxel_positions(v)]
        return collect(zip(cells, Makie.RGBAf.(Makie.voxel_colors(v))))
    end
    gap(a, b) = maximum(abs(getfield(a, f) - getfield(b, f)) for f in (:r, :g, :b, :alpha))
    # opaque colors that differ in every digit, and colors that stay distinct when each
    # channel is rounded to quarters: only 5³ ⋅ 4 = 500 of those exist
    spread = [Makie.RGBf(mod.(c .* (0.8192, 0.671, 0.5497), 1)...) for c in 1:n]
    quarters = vec(
        [Makie.RGBAf(r / 4, g / 4, b / 4, a / 4) for a in 1:4, r in 0:4, g in 0:4, b in 0:4]
    )[1:n]
    for colors in (spread, quarters)
        @test allunique(colors)
        own = Makie.RGBAf.(colors)
        voxels = drawn(colors)
        # the surface of the block at least
        @test length(voxels) >= n - 8 * 8 * 2
        palette = unique(last.(voxels))
        @test 50 < length(palette) <= 255
        @test all(((c, color),) -> gap(color, own[c]) <= 1 / 6 + 1.0e-3, voxels)
        # control: the colors of the next cells do not match
        @test !all(((c, color),) -> gap(color, own[mod1(c + 1, n)]) <= 1 / 6, voxels)
    end
    # a faint color stays visible: its alpha does not round to 0
    faint = [Makie.RGBAf(c.r, c.g, c.b, 0.05) for c in quarters]
    faint[1:2:end] .= quarters[1:2:end]
    @test length(drawn(faint)) == n
    @test all(((_, color),) -> color.alpha > 0, drawn(faint))
end

@testitem "pottsplot 3D: slice draws a plane in 2D" setup = [MakieSetup] tags = [
    :makie,
] begin
    using .MakieSetup
    sol = block()
    n = length(sol.t)
    u = sol.u[n]
    size3 = size(ownership(u))
    style = (; colormap = KINDS, medium_color = MEDIUM)
    # the plane of an array: the two other axes keep their order
    plane(A, axis, k) = collect(selectdim(A, findfirst(==(axis), (:x, :y, :z)), k))
    @test allunique(size3)
    for (d, axis) in enumerate((:x, :y, :z))
        dims = Tuple(size3[e] for e in 1:3 if e != d)
        for k in (1, 4, size3[d])            # both ends too
            fig, _, _ = site_figure(sol; dims, slice = axis => k, style...)
            @test same_colors(site_colors(fig, dims), plane(kind_oracle(u), axis, k))
        end
    end
    # the plane has cells, and the oracle of another plane does not match
    dims = size3[1:2]
    fig, _, plt = site_figure(sol; dims, slice = :z => 4, style...)
    @test any(>(0), plane(ownership(u), :z, 4))
    @test !same_colors(site_colors(fig, dims), plane(kind_oracle(u), :z, size3[3]))
    # the slice and the save are live
    plt.slice = :z => 3
    @test same_colors(site_colors(fig, dims), plane(kind_oracle(u), :z, 3))
    plt.index = 1
    @test same_colors(site_colors(fig, dims), plane(kind_oracle(sol.u[1]), :z, 3))
    # a site quantity: `heat` names its site, so an exchange of axes shows
    heat = sol[:heat, n]
    for (d, axis) in enumerate((:x, :y, :z))
        dims = Tuple(size3[e] for e in 1:3 if e != d)
        fig, _, _ = site_figure(
            sol; dims, slice = axis => 2, color = :heat, colormap = GRAY,
            colorrange = (0, 1100)
        )
        @test same_colors(
            site_colors(fig, dims), gray.(plane(heat, axis, 2), Ref((0, 1100)))
        )
    end
    # it makes a 2D axis, and draws no voxels
    _, ax, plt = pottsplot(sol; slice = :z => 4)
    @test ax isa Axis && ax.aspect[] isa Makie.DataAspect
    @test isempty(plots_of(Makie.Voxels, plt))
    # outlines alone need a slice in 3D
    @test_throws ArgumentError pottsboundaries(sol)
    _, ax, plt = pottsboundaries(sol; slice = :z => 4, color = Makie.RGBf(1, 0, 1))
    @test ax isa Axis && !isempty(segments_of(plt, Makie.RGBf(1, 0, 1)))
    # a slice that does not fit the lattice
    for slice in (:z => 0, :z => size3[3] + 1, :w => 1)
        @test_throws ArgumentError pottsplot(sol; slice)
    end
    @test_throws ArgumentError pottsplot(sheet(); slice = :z => 1)
end

@testitem "DataInspector: the tooltip of a voxel" setup = [MakieSetup] tags = [
    :makie,
] begin
    using .MakieSetup
    sol = block()
    σ = ownership(sol.u[end])
    fig, ax, plt = pottsplot(sol)
    image(fig)
    inspector = DataInspector(fig; enabled = false)
    v = only(plots_of(Makie.Voxels, plt))
    ids = v.chunk_u8[]
    for (id, name) in ((1, "dark"), (2, "light"))
        # a backend picks a voxel by its linear index
        i = findfirst(I -> σ[I] == id && ids[I] != 0, CartesianIndices(σ))
        # Makie has no tooltip for voxels: the recipe's own method makes it
        @test Makie.show_data_recursion(inspector, v, LinearIndices(σ)[i])
        text = string(inspector.plot.text[])
        @test occursin("cell $id ($name)", text)
        @test occursin("volume $(count(==(id), σ))", text)
        @test occursin("site ($(join(Tuple(i), ", ")))", text)
    end
end
