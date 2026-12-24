# [Layouts](@id manual-layouts)

A layout builds an initial state from layers. [Tutorial 4](@ref tutorial-layouts) walks
through them; this page is the reference. The names on this page come from
`using PottsDynamics.Layouts`.

## Turning layers into an operating point

- `layout(l, sys)` paints `l` on the lattice of model `sys` (its size, boundaries,
  neighborhood, domain and geometry) and returns `[ownership => σ, kind => kinds]`. A
  layout with a `Group` (or a custom layer calling `PottsDynamics.set_column!`) also returns
  `cluster => ids` and any per-cell columns, in that order (see
  [Compartment cells](@ref manual-layouts-groups)), then one `name => [(a, b), …]` per
  relationship that a layer linked (see [Bars, rods, fibers and chains](@ref
  manual-layouts-bands)).
- `layout(l, dims)` paints on a closed square lattice of size `dims` with `Moore(1)`.
- `layout(l, x; report = true)` also returns one row per layer, in paint order, with
  `type`, `requested`, `painted` (cells created), `dropped` (painted over completely),
  `misses` and `counted` (`InsertUntil`; for `Eden` and `Splits`, `misses` is the cells
  requested but not painted), `clipped` (the points of a `Voronoi`, `Eden`, `Fill`,
  `Objects` or `Chains` region lost to closed edges and the domain; 0 for the other built-in
  layers) and
  `splits` (cells this
  layer alone cut into disconnected pieces, and the cells `Splits` left in pieces).
- Cells left without a site are dropped and the rest renumbered in order. `layout` warns
  when a cell ends up in disconnected pieces, unless every layer that cut it has
  `splits = :allow`.

## Built-in layers

| Layer | Paints |
|---|---|
| `Tiling(size; spacing = 0, region, kinds, partial = :skip, jitter = 0, seed, stagger)` | boxes of `size` filling `region` (default: the lattice), `spacing` apart, in column-major order; `kinds` is cycled; `partial = :clip` keeps the part of a box that sticks out of the region; `jitter = j` moves each box by a random offset of at most `j` sites per axis (`2j ≤ spacing`, so boxes never overlap); `stagger = (s, 0)` shifts by `s` along x the rows with an odd grid index, counted from 0 (2D), and `partial = :wrap` wraps the shifted boxes around a periodic axis (see [Brick wall](@ref manual-layouts-brick)) |
| `Scattered(n, size; region, kinds, seed, gap = 1)` | `n` boxes at random positions, at least `gap` sites apart; throws when they cannot be placed |
| `Border(kind; width = 1)` | one cell owning every site within `width` of a closed edge (or of the domain boundary) |
| `InsertUntil(kind; into, number \| fraction, seed, region, misses = :retry)` | one-site cells of `kind` at random sites of cells of the kinds `into`, until `number` are made or `kind` is a `fraction` of all cells; `misses = :count` counts draws that miss |
| `InsertUntil(shape; kinds, density \| number, angles, occupied = :all, collective = false, partial = :reject, seed, region)` | copies of a `Bar`, a `Rod` or a round shape at random anchors and directions, until they cover a `density` of the region's sites or `number` are placed; a copy that covers a blocking cell (`occupied`) is redrawn |
| `Fibers(kind; length, width = 1, angles, density \| number, seed)` | straight bundles of `length` × `width` as one cell, crossing each other and painted over a background |
| `Chains(paths; segments, width, kinds, link)` | one chain of `segments` cells along each polyline, painted over earlier layers; consecutive cells linked in the relationship `link` |
| `Voronoi(points; region, lloyd = 0, kinds)` | one cell per generator, filling the region's medium sites (it never cuts an earlier layer): each site goes to the nearest generator; `lloyd = k` moves the generators to their cells' centroids k times; every cell is one piece |
| `Eden(points; rounds, region, kinds, seed, neighborhood, shortfall = :error)` | a one-site cell at each point (coinciding points merge), grown by `rounds` rounds of synchronous random growth into the medium of the region (TST's `GrowInCells`); it never cuts an earlier layer |
| `Splits(layer, k; shortfall = :error)` | `layer` with each of its cells cut in two across its long axis, `k` times over (TST's `DivideCells`, on the host before the run) |
| `Fill(kind; region)` | one cell owning every in-domain site of `region` (a box, a shape, or the whole lattice), painted over earlier layers: planes, slabs, backgrounds |
| `Objects(shape, points; kinds)` | one cell per copy of a round `shape`, translated to each of `points` (or the shape where it is), painted over earlier layers; within the layer the first copy wins |
| `Group(layers...)` | the layers, painted as by `overlay`, with every cell they create in one cluster (a compartment cell) |
| `overlay(layers...)` | the layers in order, later ones on top |

`Eden` and `Splits` can paint fewer cells than they are asked for: seeds that coincide or
fall on an occupied site are not placed, and a one-site cell cannot be cut. That is a
*shortfall*: `shortfall = :error` (the default) throws, `:warn` warns, and `:allow` paints
what it can. The report row is the same in all three modes.

Box coordinates are lattice indices, so layouts work in 1D, 2D and 3D. On a hexagonal lattice
they are axial and a box is a rhombus. `remake(layer; kw...)` rebuilds a layer with some
keywords changed (`remake(Scattered(…); seed = 2)`). Random layers own their seed, so
adding a layer never changes another layer's draws.

### [Brick wall](@id manual-layouts-brick)

A brick wall is a staggered `Tiling`: every second row of boxes is shifted by half a box
along x, and the shifted boxes wrap around the periodic x axis. This is the start of the
sheared foam of Jiang et al. (1999), `sheared_foam_state` in PottsModels:

```@example layouts_brick
using PottsDynamics, PottsDynamics.Layouts
lat = Lattice((32, 32); boundary = (Periodic(), Closed()))
wall = Tiling((8, 8); stagger = (4, 0), partial = :wrap, kinds = [:bubble])
σ = last(layout(wall, lat)[1])
σ[:, [1, 9]]          # row 0 starts at x = 1, row 1 at x = 5
```

Row `r` (counted from 0 at the region start) covers `y = 8r + 1 … 8(r + 1)`, and the boxes
are numbered along each row. `partial = :wrap` needs a nonzero `stagger`, no `jitter`, a
periodic x axis, a region that covers it, and a lattice width that is a multiple of
`size + spacing`. `stagger = (0, s)` shifts the columns with an odd grid index along y
instead.

## Shapes and points

`region` is a tuple of index ranges (a box) or, for `Fill`, `Voronoi`, `Eden` and `RandomPoints`, a round
shape: `Circle(Point(x, y), r)`, `Sphere(Point(x, y, z), r)` or `HyperSphere`. These are
GeometryBasics' types, the same bindings Makie exports, so `using PottsDynamics, CairoMakie` is
unambiguous.

- Shapes and points are **Cartesian**: the lattice's embedding of the index (the identity on
  a square lattice, `(q + r/2, r√3/2)` on a hexagonal one), so a circle is round on a
  hexagonal lattice too.
- Membership is **closed**: a site belongs to `Circle(c, r)` when its embedded position is
  at distance `≤ r` from `c`, up to rounding (a relative `1e-12`, so a hexagonal disc of
  radius 1 about a site holds the site and all 6 neighbors).
- `Interior(shape)` is the **strict** version: distance `< r`, with the mirrored tolerance,
  so a site at exactly `r` is out. With the center on a site, `Interior(Circle(c, 2.0))` is
  the 3 × 3 block (9 sites) where `Circle(c, 2.0)` has 13. It goes wherever a shape goes.
- A shape **wraps** through a periodic edge and is **clipped** at a closed edge and at the
  domain; the report's `clipped` counts the lost points.

The point patterns are

| Pattern | Points |
|---|---|
| `Center()` | the lattice center, `embed((size .+ 1) ./ 2)` |
| `RandomPoints(n; region, seed)` | `n` distinct in-domain sites of `region`, drawn uniformly with `PottsDynamics.layer_rng(seed)` |
| `RandomPoints(n; region, replace = true, seed)` | `n` sites drawn the same way with replacement: points may coincide, and `n` may exceed the region |
| `[Point(…), Center(), …]` | the given points |

`PottsDynamics.points(pattern, sys)` returns a pattern's points on a lattice. A round aggregate of
`n` compact cells, as in Graner and Glazier's sorting experiment, is

```julia
ball = Circle(Point(50.5, 50.5), 30.0)
layout(Voronoi(RandomPoints(200; region = ball, seed = 1); region = ball, lloyd = 30, kinds = [:dark, :light]), (100, 100))
```

TST's start for de novo vasculogenesis (Merks et al. 2008) draws 360 seeds with replacement
in the interior of a 200² lattice and grows them for 10 rounds. Coinciding seeds merge, so
the layout asks for `shortfall = :allow`; its report row says how many cells it made:

```@example mlayouts
using PottsDynamics
using PottsDynamics.Layouts
denovo = overlay(Border(:border),
    Eden(RandomPoints(360; region = (2:199, 2:199), replace = true, seed = 1);
        rounds = 10, kinds = [:endothelial], seed = 1, shortfall = :allow))
op, report = layout(denovo, (200, 200); report = true)
report[2]
```

The sprout start grows one blob at the center for 50 rounds and divides it 7 times, into
128 cells. A few of the small cells are cut into two pieces, as in TST, so it passes
`splits = :allow`:

```@example mlayouts
sprout = overlay(
    Border(:border),
    Splits(
        Eden(Center(); rounds = 50, kinds = [:endothelial], seed = 1), 7; splits = :allow
    ),
)
op, report = layout(sprout, (200, 200); report = true)
report[2]
```

## [Bars, rods, fibers and chains](@id manual-layouts-bands)

A `Bar(length, width)` is a straight band of sites, and a `Rod(n; length, width, link)` is
`n` bars end to end, one cell each. `InsertUntil(shape; …)` places copies at random until
they cover a site `density` of the region (a fraction of sites, where the host form's
`fraction` counts cells). Each draw picks an anchor site and, for a bar or
a rod, a direction: uniform, or drawn from `angles` (radians in 2D, direction vectors in
3D). The bands are half-open, so an axis-aligned bar of integer size is exactly
`length × width` sites (`length × width × width` in 3D). Copies wrap through periodic edges.

| Keyword | Effect |
|---|---|
| `occupied = :all` | the cells a copy must not cover: `:all`, or a list of kinds (the copy paints over the others; `()` blocks nothing) |
| `collective = false` | one cell per copy; `true` paints every copy into the same cell (a matrix of fibers as one cell), and with `occupied = :all` those copies do not cross |
| `partial = :reject` | redraw a copy that leaves the lattice, the domain or the region; `:clip` cuts it there |

The density stops on the first copy that reaches it, so the result is at least `density`
and less than `density` plus one copy's share. After 10,000 rejected draws in a row the
region is jammed, and `layout` throws.

`Fibers` is the fiber-matrix case with its defaults: one cell, copies cross, clipped at the
edges. A matrix of 2 × 6 fibers at eight angles on 40% of a fluid background is

```@example mlayouts
angles = deg2rad.([0, 30, -30, 45, -45, 60, -60, 90])
ecm = overlay(Fill(:fluid), Fibers(:matrix; length = 6, width = 2, angles, density = 0.4, seed = 1, splits = :allow))
op, report = layout(ecm, (100, 100); report = true)
report[2]
```

`splits = :allow` accepts the pieces of fluid that the fibers enclose.

`Chains(paths; segments, width, kinds, link)` lays one chain along each polyline, a vector
of Cartesian `Point`s. Its sites are those within `width / 2` of the line, cut into
`segments` cells of equal arc length from the first point, so cell 1 is the head. `kinds`
is cycled over the segments from the head: `kinds = [:pinned; fill(:segment, s - 1)]` on
chains of `s` cells pins each head. A rod in `InsertUntil` instead cycles `kinds` over the
copies, so all its segments have one kind. Chains always paint over earlier layers; they
have no `occupied` keyword.

Rods and chains link consecutive cells in the relationship named by `link`. For an ordered
relationship (`@relationship chain(cell, cell) ordered = true`) the head has rank 1. A
link whose cell a later layer empties is dropped, with a warning.

```@example mlayouts
u = [Point(30.0, 10.5), Point(10.0, 10.5), Point(10.0, 22.5), Point(30.0, 22.5)]
op = layout(Chains(u; segments = 12, width = 2, kinds = [:segment], link = :chain), (40, 40))
op[3]
```

## Planes, balls and compartment cells

There is no `Plane` or `Spheres` layer: `Fill` and `Objects` cover both. On a
`(L, L, Lz)` lattice with `L = 120` and `Lz = 31`, the plane `z = Lz` is

```julia
Fill(:lid; region = (1:L, 1:L, Lz:Lz))
```

and balls of radius `r` at a list of centers are copies of one template at the origin:

```julia
Objects(Interior(Sphere(Point(0.0, 0.0, 0.0), r)), centers; kinds = [:cell])
```

`Interior` keeps the code's strict test `|x − c| < r`; write `Sphere(…)` for the closed rule.
A ball tangent to a substrate must be strict: with its center at `z = r + 1` and its `x`
and `y` on a site, the closed ball has one site on the plane `z = 1` (the point straight
below the center, at distance exactly `r`). With `x` or `y` off a site, every site of `z = 1`
is farther than `r`, so the two rules agree on that plane, though they can still differ
elsewhere on the sphere.

### [Compartment cells](@id manual-layouts-groups)

A `Group` puts every cell its layers create into one cluster, for a model with
compartments (a `cluster[owner] == cluster[neighbor_owner]` contact term). `layout` returns
`cluster => ids` beside `ownership` and `kind`, and `PottsProblem` takes it as it is, so no
cluster is written by hand. Fortuna et al.'s nucleus-migration start is a cytoplasm ball
tangent to the substrate, a 6 × 6 × 6 nucleus at its center, and frozen substrate and lid
planes:

```julia
R, L, Lz = 15, 120, 31
c    = (L ÷ 2 + 1, L ÷ 2 + 1, R + 1)              # z = R + 1, so the ball's lowest layer is z = 2
body = Group(Objects(Interior(Sphere(Point(Float64.(c)...), Float64(R))); kinds = [:cytoplasm]),
             Fill(:nucleus; region = map(a -> (a - 3):(a + 2), c)))      # 6³, offsets −3…+2
op   = layout(overlay(body, Fill(:substrate; region = (1:L, 1:L, 1:1)),
                            Fill(:lid; region = (1:L, 1:L, Lz:Lz))), sys)
```

The cytoplasm is cell 1 (13781 sites), the nucleus cell 2 (216) and the planes cells 3 and 4;
`cluster => [1, 1, 3, 4]`. Targets that depend on the kind are cell-variable defaults of the
model (`V_target(cell) = ifelse(kind == nucleus, …, …)`), not layout columns. A small 2D
version:

```@example mlayouts
using PottsDynamics
cell = Group(Objects(Interior(Circle(Point(5.0, 5.0), 3.0)); kinds = [:cyto]), Fill(:nuc; region = (5:6, 5:6)))
op = layout(overlay(cell, Fill(:wall; region = (1:10, 1:1))), (10, 10))
op[3]
```

Many compartment cells are one `Group` per cell: `overlay((Group(…) for c in centers)...)`.
A `Group` is the top-level layout or a member of a top-level `overlay`, never inside another
`Group` or a `Splits`.

!!! note "DomainSets"
    DomainSets (which ModelingToolkit loads) exports its own `Sphere` and `Point`. After
    `using PottsDynamics.Layouts, DomainSets` both names are ambiguous: write `PottsDynamics.Layouts.Sphere`
    and `PottsDynamics.Layouts.Point`, or import the ones you need (`using PottsDynamics.Layouts: Sphere, Point`).

## Writing a layer

Subtype `AbstractLayout` and add one method, `PottsDynamics.paint!(op::PottsDynamics.LayoutState, l, lat)`.
The paint state `op` is used only through:

| Function | Does |
|---|---|
| `PottsDynamics.new_cell!(op, kind)` | allocates a cell of `kind`, returns its number |
| `PottsDynamics.assign!(op, x, id)` | paints a site tuple, or a box of ranges, with cell `id` |
| `PottsDynamics.owner(op, x)` | the owner painted so far at site `x` (0 = medium) |
| `PottsDynamics.kindof(op, id)`, `PottsDynamics.ncells(op)` | a painted cell's kind; the number of cells so far |
| `PottsDynamics.record!(op; requested, painted, misses = 0, counted = painted, clipped = 0)` | the layer's report row |
| `PottsDynamics.set_column!(op, name, id, value)` | a per-cell column: `:cluster` labels (equal labels form one cluster) or a model's cell variable such as `:V_target` (every surviving cell then needs a value) |
| `PottsDynamics.link!(op, name, a, b)` | an initial link from cell `a` to cell `b` in the relationship `name` (in an ordered one, `b` follows `a`) |

The lattice `lat` is read through `size(lat)`, `PottsDynamics.isperiodic(lat, d)`,
`PottsDynamics.indomain(lat, x)` and `PottsDynamics.core_lattice(lat)` (for CorePotts' `shift`, `relation`
and `embed`). A random layer draws from `PottsDynamics.layer_rng(seed)` (and
`PottsDynamics.layer_rng(seed, :name)` for a second, independent stream), which is the same on every
Julia version.

```@example mlayouts
using PottsDynamics

struct Stripe <: AbstractLayout
    rows::UnitRange{Int}
    kind::Symbol
end
function PottsDynamics.paint!(op::PottsDynamics.LayoutState, l::Stripe, lat)
    id = PottsDynamics.new_cell!(op, l.kind)
    PottsDynamics.assign!(op, (l.rows, 1:size(lat)[2]), id)
    PottsDynamics.record!(op; requested = 1, painted = 1)
    return nothing
end

op, report = layout(overlay(Tiling((4, 4); kinds = [:a1]), Stripe(9:12, :b1)), (20, 20); report = true)
report
```
