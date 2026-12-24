# [Plotting and videos](@id manual-plotting)

PottsDynamics.jl draws its results with [Makie](https://docs.makie.org). Load a Makie backend with
PottsDynamics: CairoMakie for files and notebooks, GLMakie for interactive windows.

| Function | Draws |
|---|---|
| `pottsplot(sol)` | the cells of a saved state on the lattice |
| `pottsboundaries(sol)` | only the cell outlines |
| `fieldplot(sol, :c)` | a field |
| `contactmap(sol)` | the boundary length between every two kinds |
| `plot(sol; idxs = :name)` | a time series of an observed quantity |

Each function makes a figure and returns `fig, ax, plt`. The form with `!`, such as
`pottsplot!(ax, sol)`, adds the plot to an axis that you made.

`index = i` selects the saved state; the default is the last one. Besides a solution,
`pottsplot` takes the frames of a run on disk (`PottsFrames`), an integrator (its current
state) and a problem (its initial state). `pottsplot(prob, u)` draws any state `u` of the
problem.

## Cells

`color` sets what the color of a site shows:

- `:kind` (the default), `:cell` or `:cluster`: one color per kind, cell or cluster.
- The name of a quantity of the model, such as `:volume` or a field `:c`: its value.
- A vector with one value per cell, or an array with one value per site.
- `nothing`: no color, to draw the outlines over another plot.

The other attributes include `boundaries` (cell outlines; `boundaries = false` draws none),
`links` (the links of a relationship), `medium_color`, `obstacle_color` and `colormap`. For
kinds, `colormap` can be a list of pairs: `colormap = [:dark => :navy, :light => :orange]`.
The docstring of [`pottsplot`](@ref) lists them all.

`pottsplot(sol)` makes an axis with `aspect = DataAspect()`, so a square lattice gives a
square plot. An axis that you make yourself needs `aspect = DataAspect()` too.

```@example plotting
using PottsDynamics, CairoMakie
using PottsDynamics.Layouts
using PottsDynamics.Fields
CairoMakie.activate!(type = "png") # hide

@variables c(..) = 0.0 isdark(..)::Bool [input = true]
C = c(t, x, y)
dye = PDESystem([Differential(t)(C) ~ 0.2 * laplacian(C) + 0.05 * isdark(t, x, y) - 0.01 * C], [],
    lattice_domain(t, (x, y), (40, 40)), [t, x, y], [C, isdark(t, x, y)], []; name = :dye)

@potts_model Mix begin
    @kinds medium dark light
    @parameters J[kind, kind] = [0 16 16; 16 2 11; 16 11 14]
    @lattice Lattice((40, 40); neighborhood = Moore(1))
    @energy begin
        Volume(dark, light; target = 25.0, strength = 1.0)
        contacts => J[kind, neighbor_kind]
    end
    @fields dye (isdark => kind == dark)
    @observed begin
        dark_length ~ mean(surface for c in cells(dark))
        light_length ~ mean(surface for c in cells(light))
    end
    @sweep Metropolis(; temperature = 10.0)
end
@named mix = Mix()
op = layout(Tiling((5, 5); region = (11:30, 11:30), kinds = [:dark, :light]), mix)
sol = solve(PottsProblem(mix, op, (0, 300); field_solver = ExplicitEuler(substeps = 2), seed = 1),
    SequentialCPM(); saveat = 10)

fig = Figure(size = (900, 300))
for (i, color) in enumerate((:kind, :cell, :c))
    ax = Axis(fig[1, i]; title = string(color), aspect = DataAspect())
    hidedecorations!(ax)
    pottsplot!(ax, sol; color)
end
fig
```

Makie's `axislegend` adds a legend with the names of the kinds:

```@example plotting
fig, ax, plt = pottsplot(sol; figure = (; size = (360, 360)))
axislegend(ax)
fig
```

## A field with a color bar

`pottsplot(sol; color = :c)` colors every site by the field and draws the cell outlines over
it. Makie's `Colorbar` takes the plot, and `save` writes the figure to a file:

```@example plotting
fig, ax, plt = pottsplot(sol; color = :c)
Colorbar(fig[1, 2], plt; label = "c")
save("plotting_field.png", fig)
fig
```

`fieldplot(sol, :c)` draws the field without the cells. It also takes the solution of a
field that is solved without a Potts model
([Getting started](@ref fields-getting-started)).

The color range covers every saved state of the solution, so two pictures of one run
compare. Set `colorrange` to choose another range.

Makie's `heatmap`, `contour`, `contourf` and `surface` also take a solution and a field, with
the same `index` and `slice`. They need a 2D field on a square lattice, or a `slice` of a 3D
one. This figure has contour lines and cell outlines over a heatmap:

```@example plotting
fig, ax, plt = heatmap(sol, :c; colormap = :grays, axis = (; aspect = DataAspect()))
contour!(ax, sol, :c; levels = 5, color = :green)
pottsboundaries!(ax, sol; color = :orange)
fig
```

The automatic color range of these four covers only the grid drawn. For a video, set
`colorrange`.

A field array such as `sol[:c][end]` is indexed `[x, y]` (`[x, y, z]` in 3D). The first
index runs along the horizontal axis, so the array needs no transpose in `heatmap`.

## Contacts between kinds

`contactmap(sol)` draws the boundary length between every two kinds, with the kind names on
the axes. With `normalize = true` it gives fractions of the total boundary length:

```@example plotting
fig, ax, plt = contactmap(sol; normalize = true)
Colorbar(fig[1, 2], plt; label = "fraction of the boundary length")
fig
```

## Time series

`plot(sol; idxs = :name)` draws a quantity that has one value per saved state, such as an
[`@observed`](@ref manual-observables) sum over the cells. `idxs` also takes a list:

```@example plotting
fig, ax, plt = plot(sol; idxs = [:dark_length, :light_length])
axislegend(ax)
fig
```

A quantity with one value per cell or per site is an error here. Fold it to one value with
`@observed`, or draw it with `pottsplot(sol; color = :name)`. `plot(sol)` without `idxs` is
an error too.

## [Videos](@id manual-plotting-videos)

A video is Makie's `record` over the saved states. `plt.index = i` draws state `i`. Save
every `k` MCS with `saveat` to control the length:

```@example plotting
fig, ax, plt = pottsplot(sol; index = 1, figure = (; size = (300, 300)))
record(fig, "plotting_mix.mp4", eachindex(sol.t); framerate = 10) do i
    plt.index = i
    ax.title = "MCS $(sol.t[i])"
end
nothing # hide
```

```@raw html
<video src="../plotting_mix.mp4" controls loop muted playsinline width="300"></video>
```

For several panels, give each plot the same `Observable` as `index`, and change it in
`record`. In a GLMakie window, a slider changes the saved state:

```julia
using GLMakie
fig, ax, plt = pottsplot(sol)
slider = Slider(fig[2, 1]; range = eachindex(sol.t))
on(i -> plt.index = i, slider.value)
fig
```

## 3D

`pottsplot(sol)` draws a 3D run as voxels. `slice` draws one plane of it as a 2D plot, with
outlines and every `color` of a 2D plot. For a 3D solution `sol`:

```julia
pottsplot(sol)                                  # every cell, as voxels
pottsplot(sol; slice = :z => 32)                # the plane z = 32
pottsplot(sol; slice = :z => 32, color = :c)    # a field in that plane
```

`fieldplot(sol, :c)` draws a 3D field as a volume. CairoMakie does not draw volumes: load
GLMakie, or give a `slice`.
