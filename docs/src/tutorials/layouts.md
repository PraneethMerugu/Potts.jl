# [Initial layouts](@id tutorial-layouts)

Every simulation starts from a state: which cell owns each site, and the kind of each cell. A
**layout** builds that state from simple layers:

```@raw html
<img src="../layouts_gallery.png" width="720" alt="Six layouts: Tiling, Scattered, Border, InsertUntil, Voronoi and Eden">
```

Each section below makes one of these pictures. Read the one you need.

```@example layouts
using PottsDynamics, PottsModels, CairoMakie
using PottsDynamics.Layouts
CairoMakie.activate!(type = "png") # hide
nothing # hide
```

## A model to lay out

The layers name kinds, so we need a model. Its kind `wall` is marked `[frozen]`: cells of that kind
never move, so they act as walls and obstacles.

```@example layouts
@potts_model Tissue begin
    @kinds medium wall[frozen] dark light
    @parameters J[kind, kind] = [0 0 16 16; 0 0 20 20; 16 20 2 11; 16 20 11 14]
    @lattice Lattice((40, 40); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        Volume(dark, light; target = 25.0, strength = 1.0)
        Adhesion(J)
    end
    @sweep Metropolis(; temperature = 10.0)
end
@named tissue = Tissue()

gallery = Pair{String, Any}[] # hide
# draw the state of an operating point (a problem with zero length holds it)
function show_layout(op; title = "")
    fig = Figure(size = (300, 300))
    ax = Axis(fig[1, 1]; title, aspect = DataAspect())
    hidedecorations!(ax)
    pottsplot!(ax, PottsProblem(tissue, op, (0, 0)))
    return fig
end
nothing # hide
```

## Tiling

`Tiling(size; spacing, region, kinds)` fills a region with boxes, `spacing` sites apart, and uses
the kinds in turn:

```@example layouts
tiles = Tiling((5, 5); spacing = 1, region = (5:36, 5:36), kinds = [:dark, :light])
op = layout(tiles, tissue)
push!(gallery, "Tiling" => op) # hide
show_layout(op)
```

`layout(l, sys)` paints the layers on the model's lattice and returns `[ownership => σ, kind =>
kinds]`, which `PottsProblem` takes as it is. `region` has one range per axis and defaults to the
whole lattice. A box that does not fit is skipped, unless you set `partial = :clip`.

## Scattered

`Scattered(n, size; region, kinds, seed, gap)` places `n` boxes at random, at least `gap` sites
apart. The same `seed` gives the same placement:

```@example layouts
seeds = Scattered(12, (4, 4); region = (3:38, 3:38), kinds = [:dark, :light], seed = 1, gap = 2)
push!(gallery, "Scattered" => layout(seeds, tissue)) # hide
show_layout(layout(seeds, tissue))
```

For another draw, use `remake(seeds; seed = 2)`. If the boxes cannot fit, `Scattered` throws an
error.

## Border and overlay

`Border(kind; width = 1)` is one cell along the closed edges of the lattice. `overlay` paints layers
in order, later ones on top:

```@example layouts
op = layout(overlay(Border(:wall), seeds), tissue)
push!(gallery, "Border" => op) # hide
show_layout(op)
```

The cells cannot leave the frozen border or push it. The contact energies decide whether they spread
along it. They stay off when
``J(\text{cell}, \text{wall}) > J(\text{medium}, \text{wall}) + J(\text{cell}, \text{medium})``.
Here that is ``20 > 0 + 16`` ([why](@ref faq)).

## InsertUntil

`InsertUntil(kind; into, number | fraction, seed)` turns random single sites of existing cells into
new one-site cells. It stops at a `number`, or when the new kind is a `fraction` of all cells. The
new cells grow to their target volume once the simulation starts:

```@example layouts
start = overlay(Border(:wall),
    Tiling((5, 5); region = (2:39, 2:39), kinds = [:dark]),
    InsertUntil(:light; into = [:dark], fraction = 1 // 4, seed = 3))
op, report = layout(start, tissue; report = true)
push!(gallery, "InsertUntil" => op) # hide
show_layout(op)
```

An inserted site can split the cell it lands in. `layout` warns when a cell ends up in pieces. To
accept the pieces, set `splits = :allow` on the layer.

## Voronoi aggregates

`Voronoi(points; region, lloyd, kinds)` divides a region into one cell per point: each site goes to
the nearest one. `lloyd = k` moves the points to the centroids of their cells `k` times, which makes
the cells compact and similar in volume. The region here is a disk in Cartesian coordinates:

```@example layouts
disk = Circle(Point(20.5, 20.5), 15.0)
aggregate = Voronoi(RandomPoints(28; region = disk, seed = 1); region = disk, lloyd = 30, kinds = [:dark, :light])
push!(gallery, "Voronoi" => layout(overlay(Border(:wall), aggregate), tissue)) # hide
show_layout(layout(overlay(Border(:wall), aggregate), tissue))
```

This is the kind of round aggregate that Graner and Glazier's cell sorting starts from
([`graner_glazier_aggregate`](@ref)). `Voronoi` fills only medium sites, so it never cuts the border.

## Seed and grow

`Eden(points; rounds, kinds, seed)` puts a one-site cell at each point and grows it at random for
`rounds` rounds. `Splits(layer, k)` cuts every cell of a layer in two, `k` times over. Together they
make one ragged blob of 2⁴ = 16 cells, as the angiogenesis models of Merks et al. start:

```@example layouts
sprout = Splits(Eden(Center(); rounds = 12, kinds = [:dark], seed = 2), 4; splits = :allow)
push!(gallery, "Eden and Splits" => layout(overlay(Border(:wall), sprout), tissue)) # hide
show_layout(layout(overlay(Border(:wall), sprout), tissue))
```

Random points drawn with `replace = true` can coincide and then merge into one cell. `Eden` refuses
to paint fewer cells than it was given points, unless you set `shortfall = :allow` (or `:warn`):

```@example layouts
seeds = RandomPoints(60; region = (2:39, 2:39), replace = true, seed = 4)
op = layout(
    overlay(
        Border(:wall),
        Eden(seeds; rounds = 2, kinds = [:dark, :light], seed = 1, shortfall = :allow),
    ),
    tissue,
)
show_layout(op)
```

## The layout report

`report = true` also returns one row per layer: how many cells it was asked for, how many it painted,
and how many were later painted over. This is the report of the `InsertUntil` section:

```@example layouts
foreach(println, report)
```

## Running from a layout

Pass the layout to `PottsProblem`. The tiled tissue sorts inside its border:

```@example layouts
op = layout(
    overlay(Border(:wall), Tiling((5, 5); region = (5:36, 5:36), kinds = [:dark, :light])),
    tissue,
)
prob = PottsProblem(tissue, op, (0, 1500); seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 25)
fig, ax, plt = pottsplot(sol; index = 1, figure = (; size = (420, 420)))
record(fig, "layouts_border.mp4", eachindex(sol.t); framerate = 12) do i
    plt.index = i
end
nothing # hide
```

```@raw html
<video src="../layouts_border.mp4" controls autoplay loop muted playsinline
       width="420"></video>
```

To set other initial values, append pairs such as `:c => c0` (a field) or `:V₀ => 30.0` (a parameter)
to it: `[op; :c => c0]`.

## Writing the arrays yourself

Any integer matrix of cell numbers works, with one kind per cell number:

```@example layouts
σ = zeros(Int32, 40, 40)
σ[2:39, 1] .= 1; σ[2:39, 40] .= 1        # cell 1: two walls (one cell can have several pieces)
σ[10:15, 10:15] .= 2                     # cell 2
σ[25:30, 20:25] .= 3                     # cell 3
show_layout([ownership => σ, kind => [:wall, :dark, :light]])
```

## Your own layer

A new layer is a type and one method, `PottsDynamics.paint!`. This one paints a disk of one kind:

```@example layouts
struct Disk <: AbstractLayout
    center::Tuple{Int, Int}
    radius::Float64
    kind::Symbol
end

function PottsDynamics.paint!(op::PottsDynamics.LayoutState, d::Disk, lat)
    id = PottsDynamics.new_cell!(op, d.kind)
    for x in CartesianIndices(size(lat))
        sum(abs2, Tuple(x) .- d.center) <= d.radius^2 && PottsDynamics.assign!(op, Tuple(x), id)
    end
    PottsDynamics.record!(op; requested = 1, painted = 1)
    return nothing
end

show_layout(layout(overlay(Tiling((4, 4); kinds = [:dark]), Disk((20, 20), 9.0, :light)), tissue))
```

The disk covers the tiles under it, and tiles left without a site are dropped. The
[Layouts](@ref manual-layouts) page lists every function that a layer can use. They are
[experimental](@ref experimental-api).

```@example layouts
fig = Figure(size = (900, 620)) # hide
for (i, (title, op)) in enumerate(gallery) # hide
    ax = Axis(fig[fldmod1(i, 3)...]; title, aspect = DataAspect()) # hide
    hidedecorations!(ax) # hide
    pottsplot!(ax, PottsProblem(tissue, op, (0, 0))) # hide
end # hide
save("layouts_gallery.png", fig) # hide
nothing # hide
```

## See also

- [Layouts](@ref manual-layouts), the reference: every layer, shape and option, in 2D and 3D.
- [`AkeebInvasion`](@ref model-akeeb), a published model whose start is a clipped `Tiling` and an
  `InsertUntil`.
