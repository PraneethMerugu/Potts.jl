# [Plotting and videos](@id manual-plotting)

MakiePotts draws Potts states with [Makie](https://docs.makie.org). Load it with a Makie
backend: CairoMakie for files and notebooks, GLMakie for interactive windows.

| Function | Does |
|---|---|
| `renderframe(u)` | a picture of a saved state `u` |
| `renderframe(sol; index = i)` | the `i`-th saved state of a solution (default: the last), with its frozen obstacles |
| `renderframes(sol)` | every saved state |
| `pottsplot(frame)`, `pottsplot!(ax, frame)` | draw a frame (a Makie recipe) |
| `record_potts(file, sol)` | a video of every saved state of a solution (or of a vector of frames) |
| `potts_legend(position, plot)` | a legend of the kinds |

The fields of a LatticePDE solution have their own recipe, `fieldplot`, and video,
`record_field`; [Getting started](@ref fields-getting-started) shows both.

`pottsplot` attributes: `encoding` (`KindEncoding()`, the default, colors by kind;
`CellIdentityEncoding()` by cell; `ChannelEncoding(key)` by a channel), `boundaries`
(cell outlines; on by default, `boundaries = false` draws none), `medium_color`,
`obstacle_color`, `colormap`, `category_palette`.

`pottsplot(frame)` makes an axis with `aspect = DataAspect()`, so a square lattice gives a
square plot. An axis that you make yourself needs `aspect = DataAspect()` too.

A state or a solution is not a render frame: `plot(u)`, `plot(sol)` and `pottsplot(sol)`
throw an error that names `renderframe`.

```@example plotting
using Potts, MakiePotts, CairoMakie
using Potts.Layouts
using Potts.Fields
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
    @sweep Metropolis(; temperature = 10.0)
end
@named mix = Mix()
op = layout(Tiling((5, 5); region = (11:30, 11:30), kinds = [:dark, :light]), mix)
sol = solve(PottsProblem(mix, op, (0, 300); field_solver = ExplicitEuler(substeps = 2), seed = 1),
    SequentialCPM(); saveat = 10)

u = sol.u[end]
key = SiteChannelKey(:c, Float64)
frame = renderframe(u; channels = (RenderChannel(key, sol[:c][end]; label = "c"),))
fig = Figure(size = (900, 300))
for (i, enc) in enumerate((KindEncoding(), CellIdentityEncoding(), ChannelEncoding(key)))
    ax = Axis(fig[1, i]; aspect = DataAspect())
    hidedecorations!(ax)
    pottsplot!(ax, frame; encoding = enc)
end
fig
```

## A field with a color bar

A picture of a field with a color bar takes three steps. `save` writes it to a file.

1. Attach the field to the frame as a channel.
2. Color the frame by that channel.
3. Add a Makie `Colorbar` for the plot.

```@example plotting
key = SiteChannelKey(:c, Float64)
frame = renderframe(sol; channels = (RenderChannel(key, sol[:c][end]; label = "c"),))
fig, ax, plt = pottsplot(frame; encoding = ChannelEncoding(key))
Colorbar(fig[1, 2], plt; label = "c")
save("plotting_field.png", fig)
fig
```

`renderframe(sol)` makes the frame of the last saved state, and `sol[:c][end]` is the
field at the same time. `pottsplot` draws the cell outlines over the field.

A field array is indexed `[x, y]` (`[x, y, z]` in 3D), in the same order as the frame. The
first index runs along the horizontal axis, so the array needs no transpose. In 3D, pass
the whole field array: a frame with an `OrthogonalSlice` cuts the channel and the cells
the same way.

## Videos

`record_potts(file, sol; framerate, title, figure, axis, plot, encoding)` writes one frame
per saved state; save every `k` MCS with `saveat` to control the length. `figure`, `axis`
and `plot` are named tuples passed to the Makie figure, axis and `pottsplot`; for example,
`plot = (; boundaries = false)` records without cell outlines. To record a field, pass a
vector of frames with channels, as in [Tutorial 2](@ref tutorial-chemotaxis).

```@example plotting
record_potts("plotting_mix.mp4", sol; framerate = 10, title = "Mix",
    figure = (; size = (300, 300)))
nothing # hide
```

```@raw html
<video src="../plotting_mix.mp4" controls loop muted playsinline width="300"></video>
```

3D states are drawn as 2D slices: `renderframe(u, RenderRequest(; extent = OrthogonalSlice(3, k)))`
is the plane `z = k`.

For a 3D view, use a Makie backend that draws in 3D, such as GLMakie (CairoMakie does not
draw volumes). `MakiePotts.pottsvolume(renderframe(sol))` draws a whole 3D frame
([experimental](@ref experimental-api)). Makie's own `volume` draws the surface of a set of
sites, here the sites of the first cell kind, for a 3D solution `sol`:

```julia
using GLMakie
u = sol.u[end]
σ, k = ownership(u), cell_kinds(u)
mask = Float32[σ[i] != 0 && k[σ[i]] == 1 for i in CartesianIndices(σ)]
volume(mask; algorithm = :iso, isovalue = 0.5, isorange = 0.1)
```
