# [Energy: `@energy`](@id manual-energy)

`@energy` declares the terms of the Hamiltonian ``H``, each as `domain => expression`. PottsDynamics.jl
derives the energy change ``\Delta H`` of every copy from them:

```@example energy
using PottsDynamics
using PottsDynamics.Layouts

@potts_model AllTerms begin
    @kinds medium dark light
    @parameters begin
        λ = 1.0
        V₀ = 25.0
        λₛ = 0.05
        S₀ = 60.0
        λL = 0.5
        J[kind, kind] = [0 16 16; 16 2 11; 16 11 14]
        μ = 0.01
    end
    @variables cue(site) = 0.0
    @lattice Lattice((40, 40); neighborhood = Moore(1))
    @energy begin
        cells(dark, light) => λ * (volume - V₀)^2     # area
        cells(dark) => λₛ * (surface - S₀)^2          # perimeter, dark cells only
        cells(light) => λL * (major_length - 8.0)^2   # elongation of light cells
        # adhesion, modulated by a site cue
        contacts => J[kind, neighbor_kind] + 2.0 * (cue + neighbor(cue)) / 2
        sites => μ * position[1] * (kind == dark)     # an external potential on dark cells
    end
    @sweep Metropolis(; temperature = 10.0)
end

@named allterms = AllTerms()
op = layout(Tiling((5, 5); region = (11:30, 11:30), kinds = [:dark, :light]), allterms)
prob = PottsProblem(allterms, op, (0, 50); seed = 1)
sol = solve(prob, SequentialCPM(); save_everystep = false)
total_energy(prob), total_energy(prob, sol.u[end])
```

The domain fixes what is summed over, and which names the expression may use.

| Domain | Sum over | Names in scope |
|:---|:---|:---|
| `cells(k₁, k₂, …)`, `cells` | every live cell of those kinds (all kinds) | `volume`, `surface`, the shape names, `kind`, `id`, cell variables (`x`, or `x[c]`) |
| `contacts`, `contacts(rel)` | every pair of neighboring sites with different owners, once | `kind`, `neighbor_kind`, `owner`, `neighbor_owner`, `weight`; site variables as `x` and `neighbor(x)`; cell variables as `y[owner]`, `y[neighbor_owner]` |
| `sites` | every lattice site | `kind`, `owner`, `position`, site and field variables |
| `links(rel)` | every link of a relationship | `a`, `b`, `distance`, link variables; `volume[a]`, `surface[a]`, the shape names and cell variables of both cells |
| `angles(rel)` (experimental) | each member of an ordered relationship with both neighbors ([Relationships](@ref manual-relationships)) | `pivot`, `a`, `b`, `angle`, `curvature`, and the same quantities of the three cells |
| `interfaces(k₁, k₂)` (experimental) | every pair of touching cells of those kinds, once (2D) | `a`, `b`, `common_surface_area`, `axis_distance`, the shape names and cell variables ([below](#Pairs-of-touching-cells)) |
| `clusters(k…)` | every compartment cluster whose root cell is of kind `k` | `cluster_volume`, `cluster_surface` |

The **shape names** are `major_length`, `minor_length`, `eccentricity`, `orientation` and `polar_moment`.

- **Each contact pair counts once**, as in CompuCell3D. A contact expression that is not symmetric is
  averaged with its mirror (`kind ↔ neighbor_kind`, `x ↔ neighbor(x)`). A link term is averaged over the
  two orders of `a` and `b` too, but in an ordered relationship `a` is the predecessor.
- **The neighbor's side.** Write `neighbor(x)` for a site or field variable, and `y[neighbor_owner]` for a
  cell variable. `kind′`, `owner′` and `x′` are short for `neighbor_kind`, `neighbor_owner` and
  `neighbor(x)`.

## Library terms

Each library term expands to a term that you can also write by hand, and both generate the
same code.

| Term | Expands to |
|:---|:---|
| `HomophilicAdhesion(m; strength = s)` | `-s * min(m[owner], m[neighbor_owner])` |
| `HeterophilicAdhesion(m₁, m₂; strength = s)` | `-s * (min(m₁[owner], m₂[neighbor_owner]) + min(m₂[owner], m₁[neighbor_owner]))` |
| `AdditiveAdhesion(m; strength = s)` | `-s * (m[owner] + m[neighbor_owner]) / 2` |
| `Aspherity(kinds…; target = α, strength = λ)` | `cells(kinds…) => λ * (surface(; per_length = true) - α * S(volume))^2` |

- `Volume(kinds…; target, strength)`, `Surface(kinds…; target, strength)` and `Adhesion(J)` expand to
  the volume, surface and contact terms at the top of this page.
- The three adhesion molecule terms go inside a contact term, as in the example below. Their arguments
  are cell variables, and a positive `strength` lowers the energy of a contact. They are Morpheus's
  `HomophilicAdhesion`, `HeterophilicAdhesion` (both in full saturation) and `AddonAdhesion`. The signs
  differ: see [Adhesion molecules](@ref coming-from-morpheus-adhesion).
- `AdditiveAdhesion` acts on cell–medium contacts too, where the medium reads `m = 0`. For cell–cell
  contacts only, filter it:
  `ifelse((owner != 0) & (neighbor_owner != 0), AdditiveAdhesion(m; strength = s), 0.0)`.
- `Aspherity` is Morpheus's `SurfaceConstraint` with `mode = "aspherity"`. It is
  a complete term, like `Volume`. `S(V)` is the boundary of a disk of area `V` in 2D
  (`2√(πV)`) or the surface of a ball of volume `V` in 3D (`4π (3V / 4π)^(2/3)`), so
  `target = 1` asks for a round cell. Declare `@lattice` before the term.

```@example energy
@potts_model Cadherins begin
    @kinds medium cell
    @parameters J[kind, kind] = [0 16; 16 14]
    @variables cad(cell) = 1.0
    @lattice Lattice((40, 40); neighborhood = Moore(1))
    @energy begin
        Volume(cell; target = 25.0, strength = 1.0)
        Aspherity(cell; target = 1.1, strength = 0.2)
        contacts => J[kind, neighbor_kind] + HomophilicAdhesion(cad; strength = 6.0)
    end
    @sweep Metropolis(; temperature = 10.0)
end

@named cadherins = Cadherins()
op = layout(Tiling((5, 5); region = (11:30, 11:30), kinds = [:cell]), cadherins)
n = length(op[2].second)                       # the number of cells
cad = [isodd(c) ? 2.0 : 0.2 for c in 1:n]      # high and low expressers sort out
prob = PottsProblem(cadherins, [op; cadherins.cad => cad], (0, 50); seed = 1)
total_energy(prob)
```

## [Lags in energies](@id lag-in-energies)

An energy term can read a past value of its own cells and sites. `lag(x, k)` is the value of `x` at the
end of the MCS `k` before the current one, and `window_mean(x, n)` is the mean over the last `n` MCS:

```julia
@energy begin
    cells => λ * (volume - V₀)^2
    cells => μ * (volume - lag(volume, 1))^2     # resists a fast change of volume
end
```

`x` is a variable, `volume`, `surface` or a shape name: `lag(u[owner], 1)` in a contact term,
`lag(eccentricity[a], 2)` in a link term. A lag is constant during an MCS, so ``\Delta H`` stays exact.

- **New cells.** A cell made during the run reads its value at birth until its first MCS boundary.
- **Continuing from a saved state.** Start at its time:
  `remake(prob; u0 = sol.u[i], tspan = (sol.t[i], t_end))`. With the original `tspan[1]`, the clock is
  reset and the lags can read the values of other MCS.
- **Cost.** Each lagged quantity stores as many past values as its largest lag. `lag(surface, k)` turns on
  surface tracking.

## Compartments

Cells can form **clusters**, for example a nucleus and its cytoplasm. Give each cell a
cluster id in the operating point (`cluster => groups`, equal ids form one cluster). A
cluster is named by its lowest live member, the root. Contact terms can read
`cluster[owner] == cluster[neighbor_owner]`, and `clusters(k) => …` terms read the cluster's total
`cluster_volume` and `cluster_surface`:

```@example energy
@potts_model Compartments begin
    @kinds medium cytoplasm nucleus
    @parameters begin
        J[kind, kind] = [0 16 16; 16 14 30; 16 30 14]
        V₀[kind] = [0.0, 48.0, 16.0]
    end
    @lattice Lattice((30, 30); neighborhood = Moore(1))
    @energy begin
        cells => (volume - V₀[kind])^2
        contacts => ifelse(cluster[owner] == cluster[neighbor_owner], 2.0, J[kind, neighbor_kind])
        clusters(cytoplasm) => (cluster_volume - 64.0)^2
    end
    @sweep Metropolis(; temperature = 10.0)
end

σ = zeros(Int32, 30, 30)
σ[5:12, 5:12] .= 1; σ[7:10, 7:10] .= 3              # cell 1 with nucleus 3
σ[16:23, 16:23] .= 2; σ[18:21, 18:21] .= 4          # cell 2 with nucleus 4
@named comp = Compartments()
prob = PottsProblem(comp, [ownership => σ, kind => [:cytoplasm, :cytoplasm, :nucleus, :nucleus],
                           cluster => [1, 2, 1, 2]], (0, 50))
sol = solve(prob, SequentialCPM(); save_everystep = false)
sol[:cluster_volume][end]
```

`@divide clusters(k) …` divides a whole cluster; see [Lifecycle](@ref manual-lifecycle).

## Pairs of touching cells

`interfaces(k₁, k₂; max_neighbors = 16) => E` is experimental. It sums `E` over each pair of cells that
touch, on 2D lattices:

- `common_surface_area` is the number of neighboring site pairs between the two cells. So
  `interfaces(cell, cell) => common_surface_area * J` equals the cell–cell part of `contacts => J`.
- `axis_distance(a, interface_centroid)` is the distance of the mean contact point from the long axis of
  `a`.
- Reads of a cell are indexed: `eccentricity[a]`, `α[kind[a]]`.
- `interface_links`, a version per link, is a reserved name and not available yet.

This is the contact-geometry term of Zajac et al.:

```julia
interfaces(cell, cell) => -common_surface_area *
    (α[kind[a]] * eccentricity[a] * axis_distance(a, interface_centroid)) *
    (α[kind[b]] * eccentricity[b] * axis_distance(b, interface_centroid))
```

On a GPU, the energy change of this term is not exact by default. See
[Known issues](@ref known-issues) for the size of the error and the setting that avoids it.

## Limits

| Not allowed in an energy | Do this |
|:---|:---|
| `centroid`, `integral`, `rand()` | use a drive with `displacement(c, k)` for motility that depends on the centroid |
| a shape name in a contact or site term, such as `eccentricity[owner]` | read `lag(eccentricity[owner], 1)`, or a fold over the cells |
| in a link or angle term, a cell variable that an `@on_copy` update writes | write it in `@after_mcs` |
| `lag` of another cell (`volume[partner]`, `volume[3]`), of `integral(…)`, `kind` or `centroid(…)` | store the value in a cell variable |
| a fold over a neighborhood that reads what a copy changes: `owner[n]`, `kind[n]`, `volume[owner[n]]` | use a `@drive` to react to the cells around a copy |

- **Folds over a neighborhood**, such as `volume * sum(q[n] for n in far(40))`, may read static site
  variables, parameters, `id`, and the cell's own quantities without an index (`volume`, not
  `volume[id]`). The site that the fold starts from must be static. Folds over `cells` and `sites` have no
  such limit.
- **`window_mean`** includes the current value, so it follows the rules of that value: a contact term
  refuses `window_mean(volume[owner], 2)` as it refuses `volume[owner]`.
- **`interfaces`** needs an unweighted `contact` neighborhood. The model cannot have `@divide`,
  `@transition`, `@create`, `@remove` or `@convert_sites`. A cell that touches more than `max_neighbors`
  cells stops the run with a message that names the keyword.
