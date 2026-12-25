# [Energy: `@energy`](@id manual-energy)

`@energy` declares the terms of the Hamiltonian ``H``. Each term is `domain => expression`.
The domain fixes what is summed over and which names the expression may use. PottsDynamics derives
the energy change ``\Delta H`` of every copy from these terms; you never write ``\Delta H``.

| Domain | Sum over | Names in scope |
|---|---|---|
| `cells(k₁, k₂, …)`, `cells` | every live cell of those kinds (all kinds) | `volume`, `surface`, `major_length`, `minor_length`, `eccentricity`, `orientation`, `polar_moment`, `kind`, `id`, cell variables (`x`, or `x[c]`) |
| `contacts`, `contacts(rel)` | every unordered pair of neighboring sites with different owners, once | `kind`, `neighbor_kind`, `owner`, `neighbor_owner`, `weight`; site and field variables as `x` and `neighbor(x)`; cell variables of both sides as `y[owner]`, `y[neighbor_owner]`. Not the moment descriptors, which a copy changes at every contact of the cell: read `lag(eccentricity[owner], 1)` ([Lags in energies](@ref lag-in-energies)) or a population fold over them |
| `sites` | every lattice site | `kind`, `owner`, `position`, site and field variables. Not the moment descriptors, which a copy changes at every site of the cell: read `lag(eccentricity[owner], 1)` ([Lags in energies](@ref lag-in-energies)) or a population fold over them |
| `links(rel)` | every link of a relationship | `a`, `b`, `distance`, link variables; `volume`, `surface`, the moment descriptors of `a` and `b` (`eccentricity[a]`), after the copy for the copy's two cells; cell variables of `a` and `b` that no `@on_copy` update writes (`x[b]`). A term not symmetric in `a` and `b` is the mean of its two orders; on an ordered relationship, `a` is the predecessor |
| `angles(rel)` | each member of an ordered relationship with both neighbors ([Relationships](@ref manual-relationships)) | `pivot`, `a`, `b`, `angle`, `curvature`; `volume`, `surface`, the moment descriptors of the three cells, after the copy for the copy's two cells; their cell variables that no `@on_copy` update writes |
| `interfaces(k₁, k₂)` (experimental) | every pair of touching cells `a`, `b` of those kinds, once (2D) | `a`, `b`, `common_surface_area`, `axis_distance(a, interface_centroid)`, moment descriptors and cell variables of `a` and `b` (`eccentricity[a]`, `x[b]`) |
| `clusters(k…)` | every compartment cluster whose root cell is of kind `k` | `cluster_volume`, `cluster_surface` |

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
        cells(dark, light) => λ * (volume - V₀)^2                  # area
        cells(dark) => λₛ * (surface - S₀)^2                       # perimeter, dark cells only
        cells(light) => λL * (major_length - 8.0)^2                # elongation of light cells
        contacts => J[kind, neighbor_kind] + 2.0 * (cue + neighbor(cue)) / 2        # adhesion, modulated by a site cue
        sites => μ * position[1] * (kind == dark)                  # an external potential on dark cells
    end
    @sweep Metropolis(; temperature = 10.0)
end

@named allterms = AllTerms()
op = layout(Tiling((5, 5); region = (11:30, 11:30), kinds = [:dark, :light]), allterms)
prob = PottsProblem(allterms, op, (0, 50); seed = 1)
total_energy(prob), total_energy(prob, solve(prob, SequentialCPM(); save_everystep = false).u[end])
```

Notes:

- A contact pair is counted once (CompuCell3D's convention). An asymmetric contact
  expression is averaged with its mirror (`kind ↔ neighbor_kind`, `x ↔ neighbor(x)`).
- Inside `@potts_model`, the primed forms `kind′`, `owner′` and `x′` are aliases of
  `neighbor_kind`, `neighbor_owner` and `neighbor(x)`.
- `neighbor(x)` exists only for site and field variables; the neighboring cell's value of a cell
  variable is `y[neighbor_owner]`.
- `centroid`, `integral` and `rand()` are not allowed in energies: their change by a copy
  is not local, or not an energy. Use a drive with `displacement(c, k)` for centroid-based
  motility.
- A fold over a neighborhood inside an energy (`volume * sum(q[n] for n in far(40))`) may read
  only values a copy does not change: static site variables, parameters, constants, `id`,
  and the bare cell quantities (`volume`, cell variables), inside the fold or outside it; in
  contact terms also `owner`, `neighbor_owner`, `kind`, `neighbor_kind`. Its anchor must be static. PottsDynamics
  computes ``\Delta H`` only where the copy acts, so `owner[n]`, `kind[n]`,
  `volume[owner[n]]`, σ at an explicit site (`owner[40]`), an indexed `volume[id]`, or an
  explicit-site read (`act[40]`) of a site variable that `@on_copy` writes is refused at
  `mtkcompile`; read the cell's own quantities bare, and use a `@drive` to react to the
  ownership around the copy. Folds over `cells` and `sites` are not affected.
- `interfaces(k₁, k₂; max_neighbors = 16) => E` sums `E` over each pair of cells that
  touch over the `contact` neighborhood (D-386). `common_surface_area` is the number of
  neighboring site pairs between the two cells, so `interfaces(cell, cell) =>
  common_surface_area * J` equals the cell-cell part of `contacts => J`.
  `axis_distance(a, interface_centroid)` is the distance of the pair's mean contact point
  from the long axis of `a` (the axis of `orientation`), measured from its centroid. Cell
  reads are indexed: `eccentricity[a]`, `α[kind[a]]`. The model keeps a store of
  `max_neighbors` partners per cell; a cell that touches more cells in one MCS fails the
  run with a message that names `max_neighbors`. The Zajac contact-geometry term:

  ```julia
  interfaces(cell, cell) => -common_surface_area *
      (α[kind[a]] * eccentricity[a] * axis_distance(a, interface_centroid)) *
      (α[kind[b]] * eccentricity[b] * axis_distance(b, interface_centroid))
  ```

  2D lattices only. A model with an `interfaces` term cannot have `@divide`,
  `@transition`, `@create`, `@remove` or `@convert_sites` yet, and its `contact`
  neighborhood must be unweighted. `interface_links`
  (experimental) is reserved for a per-link reading.
- The library forms `Volume(kinds…; target, strength)`, `Surface(kinds…; target,
  strength)` and `Adhesion(J)` expand to the terms above. The library terms below do the
  same.

## Library terms

Each library term expands to a term that you can also write by hand, and both generate the
same code.

| Term | Expands to |
|---|---|
| `HomophilicAdhesion(m; strength = s)` | `-s * min(m[owner], m[neighbor_owner])` |
| `HeterophilicAdhesion(m₁, m₂; strength = s)` | `-s * (min(m₁[owner], m₂[neighbor_owner]) + min(m₂[owner], m₁[neighbor_owner]))` |
| `AdditiveAdhesion(m; strength = s)` | `-s * (m[owner] + m[neighbor_owner]) / 2` |
| `Aspherity(kinds…; target = α, strength = λ)` | `cells(kinds…) => λ * (surface(; per_length = true) - α * S(volume))^2` |

- `HomophilicAdhesion`, `HeterophilicAdhesion` and `AdditiveAdhesion` are expressions
  for a contact term, for example
  `contacts => J[kind, neighbor_kind] + HomophilicAdhesion(cad; strength = s)`. Their
  arguments are cell variables (adhesion molecules), and a positive `strength` lowers the
  energy of a contact. They are Morpheus's `HomophilicAdhesion`, `HeterophilicAdhesion`
  (both in full saturation) and `AddonAdhesion`. For an energy per boundary length, as in
  Morpheus, use `contacts(; per_length = true)`. Morpheus's `HomophilicAdhesion` and
  `HeterophilicAdhesion` code adds `+s · min`, so their `strength = s` ports here as
  `strength = -s`. Morpheus's `AddonAdhesion` already returns `-(m s + m′ s′)/2`, so its
  `strength = s` ports as `s`.
- `AdditiveAdhesion` acts on every contact, the cell-medium contacts too: the medium reads
  `m = 0`, so a cell next to the medium gets `-s · m[cell] / 2` per pair. Morpheus attaches
  an `AddonAdhesion` to one `Contact` pair of kinds. For cell-cell contacts only, filter it:
  `contacts => ifelse((owner != 0) & (neighbor_owner != 0), AdditiveAdhesion(m; strength =
  s), 0.0)`, and test `kind` and `neighbor_kind` for one pair of kinds.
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

An energy term can read `lag(x, k)` and `window_mean(x, n)` (D-399). `x` is a variable,
`volume`, `surface` or a moment descriptor of the term's own cells and sites: for example
`lag(volume, 1)` in a cell term, `lag(u[owner], 1)` in a contact term or
`lag(eccentricity[a], 2)` in a link term. The value comes from a ring buffer that changes
only at the MCS boundary. Inside one MCS, every lag that an energy reads is a constant, so
``\Delta H`` stays the exact difference of ``H`` for every term kind.
`window_mean(x, n)` includes the current `x`, which follows the term's own rules: in a
contact or site term, `window_mean(volume[owner], 2)` is refused as `volume[owner]` is.

```julia
@energy begin
    cells => λ * (volume - V₀)^2
    cells => μ * (volume - lag(volume, 1))^2     # resists a fast change of volume
end
```

- A copy does not change a lag. On the after side of a link term, `lag(volume[a], 1)` is
  the value in the ring, not `volume[a]` after the copy.
- A cell made during the run reads its value at birth until its first MCS boundary. So a
  lag stays constant in a sweep that follows a division in the same MCS (`@schedule
  lifecycle, sweep`).
- The state stores the MCS clock that the energies read. `total_energy(prob, u)` and
  `energy_change` on a saved state read the same ring slots as the run did. To continue a
  run from a saved state, start at its time: `remake(prob; u0 = sol.u[i], tspan =
  (sol.t[i], t_end))`. With the original `tspan[1]`, the run resets the clock, and the
  lags can read the ring slots of other MCS until the pushes write them again.
- Each lagged quantity has one ring, as deep as its largest lag, pushed at every MCS
  boundary. The moment descriptors share the rings of `volume` and of the moment sums.
  `lag(surface, k)` turns on surface tracking.
- Not available: a read at a cell other than the term's own (`volume[partner]` with a
  `CellRef` variable `partner`, or `volume[3]`), `integral(…)`, `kind`, `centroid(…)`, and
  lags in drives, constraints, `@on_copy` updates and the copy-scope temperature.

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
