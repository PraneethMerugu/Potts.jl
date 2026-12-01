# [Roadmap](@id roadmap)

!!! warning "Not yet available"
    Everything on this page is **planned, not implemented**. The syntax shown is a design
    sketch and may change. None of it works in the current version; the rest of the
    documentation describes only what works today.

## Lifecycle rules

Today `@retire` gives a removed cell's sites to the medium, and `@transition` changes a
cell's kind (see [Lifecycle](@ref manual-lifecycle)). Planned:

```julia
# NOT YET AVAILABLE
@retire cells(tumor) when = volume < 2, sites => neighbors   # sites to the neighbors
@transition cells(follower) => leader when = rand(Bernoulli(p))  # a Bernoulli draw
@create medium when = rand() < p, kind = tumor        # seed new cells
@terminate when = count(true for c in cells(tumor)) == 0
```

Division options planned: `side = RandomSide()` / `CanonicalSide()`, a plane from cell
state (`along = normal(orientation)`), and a `daughter` index in state rules.

## Energies and acceptance

- Contact and surface energies per unit boundary length: `contacts(; per_length = true)`.
- Library terms for adhesion molecules (`Homophilic`, `Heterophilic`), `Aspherity`,
  `ExternalPotential` in CompuCell3D's exact form, `Haptotaxis`.
- Shape descriptors beyond `major_length`: `minor_length`, `elongation`, `orientation`,
  `eccentricity` as built-ins.

## Motility

Vector-valued copy-scope names (`δcentroid[c]`, `normal`, `velocity[c]`) and library terms
`DirectedMotion`, `PersistentMotion`. Today persistent motion is written with the scalar
`displacement(c, k)` and `centroid(k)` (see [Drives](@ref manual-drive)).

## Neighbor cells

```julia
# NOT YET AVAILABLE
@observed signal(cell) ~ sum(delta[n] * contact(c, n) for n in neighbors(c)) / surface
```

Iteration over the cells touching a cell, weighted by the shared interface length, for
juxtacrine signaling and contact-dependent rules.

## Fields

- Secretion and uptake helpers (`secrete`, `uptake`, at rims, contacts or centroids).
- Noise in cell and field equations (`@brownians`).

## Intracellular models

Stochastic per-cell components (`JumpSystem`).

## Initial states and I/O

- More layouts: a staggered (brick-wall) tiling, and layouts from an image or a mask.
- A MorpheusML importer, and live parameter steering in MakiePotts.
