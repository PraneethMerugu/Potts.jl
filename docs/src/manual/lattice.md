# [Lattices and neighborhoods: `@lattice`, `@neighborhoods`](@id manual-lattice)

## The lattice

`@lattice Lattice(dims; boundary, neighborhood, spacing, domain, geometry)` declares the
grid:

| Keyword | Values | Default |
|---|---|---|
| `dims` | `(nx, ny)` or `(nx, ny, nz)`; 1D, 2D and 3D work | — |
| `boundary` | `Periodic()` or `Closed()`, one for all axes or a tuple per axis | `Periodic()` |
| `neighborhood` | the contact (and surface) neighborhood, see below | `Moore(1)` |
| `spacing` | site size per axis, used by `position` and the field Laplacian | 1 |
| `domain` | a `Bool` array, or a function `x -> condition`, restricting the lattice | whole box |
| `geometry` | `Square()` (cubic in 3D) or `Hexagonal()` (2D) | `Square()` |

`neighborhood` and `spacing` are keywords of `@lattice` only. The exported `Lattice`
constructor, which builds a CorePotts lattice outside a model, takes `boundary`, `domain`
and `geometry`. There, the neighborhood and the spacing are the `contact` and `spacing`
keywords of the CorePotts `PottsProblem`.

A closed boundary has no copies across it; fields have zero flux there. Sites outside a
`domain` belong to no cell and act as a closed boundary for copies and fields.

```@example lattice
using Potts, MakiePotts, CairoMakie
using Potts.Layouts
CairoMakie.activate!(type = "png") # hide

@potts_model InADisk begin
    @kinds medium cell
    @lattice Lattice((50, 50); boundary = Closed(), neighborhood = Moore(1),
        domain = x -> (x[1] - 25.5)^2 + (x[2] - 25.5)^2 <= 23^2)
    @energy begin
        Volume(cell; target = 25.0, strength = 1.0)
        contacts => 6.0 * (kind != neighbor_kind)
    end
    @sweep Metropolis(; temperature = 8.0)
end
@named disk = InADisk()
op = layout(Tiling((5, 5); region = (11:40, 11:40), spacing = 1, kinds = [:cell]), disk)
sol = solve(PottsProblem(disk, op, (0, 200); seed = 1), SequentialCPM(); save_everystep = false)
fig = Figure(size = (320, 320))
ax = Axis(fig[1, 1]; aspect = DataAspect())
hidedecorations!(ax)
pottsplot!(ax, renderframe(sol))
fig
```

The gray region outside the disk is outside the domain.

### Hexagonal lattices

`geometry = Hexagonal()` makes a 2D hexagonal lattice. Sites are stored on the usual array
in axial coordinates. `Hex(k)` is the ball of hex distance `k` (6, 18, 36 neighbors);
`Moore(k)` and `VonNeumann(k)` mean `Hex(k)` on this geometry. The 12 *second-nearest*
neighbors of a hexagonal site (in Euclidean distance shells) are `NeighborOrder(2)`, not
`Hex(2)`, which has 18. Centroids and distances are Cartesian. On a hexagonal lattice,
`laplacian(c)` is the six-neighbor Laplacian `2/(3h²) Σ (cₙ − c)`. A missing neighbor reads the
site itself (zero flux). The face conditions of a `PDESystem` are an error there.

```@example lattice
@potts_model HexSorting begin
    @kinds medium dark light
    @parameters J[kind, kind] = [0 16 16; 16 2 11; 16 11 14]
    @lattice Lattice((30, 30); geometry = Hexagonal(), neighborhood = Hex(2))
    @neighborhoods proposal = Hex(1)
    @energy begin
        cells(dark, light) => 4 * (volume - 19)^2
        contacts => J[kind, neighbor_kind]
    end
    @sweep Metropolis(; temperature = 8.0)
end
@named hexsort = HexSorting()
op = layout(Tiling((4, 4); region = (5:26, 5:26), kinds = [:dark, :light]), hexsort)
sol = solve(PottsProblem(hexsort, op, (0, 200); seed = 1), SequentialCPM(); save_everystep = false)
@assert count(>(0), unique(ownership(sol.u[end]))) == 25 # hide
fig = Figure(size = (320, 320))
ax = Axis(fig[1, 1]; aspect = DataAspect())
hidedecorations!(ax)
pottsplot!(ax, renderframe(sol); boundaries = false)
fig
```

The plot shows the axial array. The plot draws no cell outlines, because outlines follow the
axial index grid and would show the cells as sheared staircases. The dark cells gather in
the middle and the light cells surround them. With `Hex(2)` contacts, each site has 18
contact neighbors, so the contact energy is large. With a volume strength of 1, the cells
shrink and disappear. A strength of 4 keeps them.

## Neighborhoods

A **neighborhood** is a set of offsets:

| Neighborhood | Offsets | 2D count | 3D count |
|---|---|---|---|
| `VonNeumann(k)` | Manhattan distance ≤ k | 4 (k = 1) | 6 |
| `Moore(k)` | Chebyshev distance ≤ k | 8 (k = 1), 24 (k = 2) | 26 |
| `NeighborOrder(k)` | the first `k` distance shells (CompuCell3D) | 4, 8, 12, 20, … | 6, 18, 26, … |
| `EuclideanBall(r)` | Euclidean distance ≤ r | | |
| `Hex(k)` | hex distance ≤ k (hexagonal lattices) | 6, 18, 36 | |
| `Stencil([(1, 0), (-1, 0), …])` | explicit offsets | | |

`include_self = true` adds the zero offset, for folds over a site and its neighbors (the
Act model's geometric mean).

## Neighborhood roles: `@neighborhoods`

A model uses neighborhoods in three roles:

- **contact**: the pairs of `contacts` energy terms and the bonds counted by `surface`; set
  by `@lattice … neighborhood = …`.
- **proposal**: where a copy comes from: a random neighbor of the target site in this
  neighborhood. The default is the first shell (`VonNeumann(1)`: 4 in 2D, 6 in 3D).
  `proposal = UnlikeNeighbor(Moore(1))` draws among the neighbors in other cells only
  (see [Proposal laws](@ref manual-algorithms-proposal-laws)).
- **named neighborhoods**, used by `contacts(name)` terms and by folds such as
  `sum(c[n] for n in name(site))`.

```@example lattice
@potts_model Roles begin
    @kinds medium cell
    @lattice Lattice((40, 40); neighborhood = Moore(1))
    @neighborhoods begin
        proposal = Moore(1)           # copy from any of the 8 neighbors
        far = EuclideanBall(3.0)               # a named neighborhood
    end
    @energy begin
        Volume(cell; target = 25.0, strength = 1.0)
        contacts => 6.0 * (kind != neighbor_kind)
        contacts(far) => 0.2 * (kind != neighbor_kind)
    end
    @sweep Metropolis(; temperature = 8.0)
end
@named roles = Roles()
prob = PottsProblem(roles, layout(Tiling((5, 5); region = (11:30, 11:30), kinds = [:cell]), roles), (0, 50))
solve(prob, SequentialCPM(); save_everystep = false).retcode
```

The algorithm can also override the proposal neighborhood per solve:
`SequentialCPM(; proposal = Moore(1))`. Widening the contact neighborhood never widens the
proposals.
