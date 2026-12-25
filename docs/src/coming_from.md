# [Coming from CompuCell3D or Morpheus](@id coming-from)

This page translates the parts of a CompuCell3D (CC3D) or Morpheus model into
PottsDynamics.jl, and grades how close each translation is. Most parts have a one-line
counterpart. Features that are not available yet are on the [Roadmap](@ref roadmap).

## The same model, side by side

This is the cell-sorting model of Graner and Glazier (1992) in PottsDynamics.jl:

```julia
@potts_model CellSorting begin
    @kinds medium dark light
    @parameters begin
        λ = 1.0; V₀ = 40.0; T = 10.0
        J[kind, kind] = [0 16 16; 16 2 11; 16 11 14]
    end
    @lattice Lattice((72, 72); boundary = Periodic(), neighborhood = Moore(1))
    @neighborhoods proposal = Moore(1)
    @energy begin
        cells(dark, light) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @sweep Metropolis(; temperature = T)
end
```

And in CC3DML, the XML of CompuCell3D:

```xml
<CompuCell3D>
  <Potts>
    <Dimensions x="72" y="72" z="1"/>
    <Boundary_x>Periodic</Boundary_x>
    <Boundary_y>Periodic</Boundary_y>
    <Temperature>10</Temperature>
    <NeighborOrder>2</NeighborOrder>
  </Potts>
  <Plugin Name="CellType">
    <CellType TypeName="Medium" TypeId="0"/>
    <CellType TypeName="Dark" TypeId="1"/>
    <CellType TypeName="Light" TypeId="2"/>
  </Plugin>
  <Plugin Name="Volume">
    <TargetVolume>40</TargetVolume>
    <LambdaVolume>1</LambdaVolume>
  </Plugin>
  <Plugin Name="Contact">
    <Energy Type1="Medium" Type2="Medium">0</Energy>
    <Energy Type1="Medium" Type2="Dark">16</Energy>
    <Energy Type1="Medium" Type2="Light">16</Energy>
    <Energy Type1="Dark" Type2="Dark">2</Energy>
    <Energy Type1="Dark" Type2="Light">11</Energy>
    <Energy Type1="Light" Type2="Light">14</Energy>
    <NeighborOrder>2</NeighborOrder>
  </Plugin>
</CompuCell3D>
```

!!! details "The closest MorpheusML"
    Two known differences remain. `stepper="random"` draws a source site at a periodic edge twice as
    often as one in the interior. And Morpheus never removes a cell's last site: for the same rule in
    PottsDynamics.jl, add `@constraint no_extinction`.

    ```xml
    <Lattice class="square">
      <Size symbol="size" value="72, 72, 0"/>
      <BoundaryConditions>
        <Condition type="periodic" boundary="x"/>
        <Condition type="periodic" boundary="y"/>
      </BoundaryConditions>
    </Lattice>
    <CellTypes>
      <CellType class="medium" name="medium"/>
      <CellType class="biological" name="dark"><VolumeConstraint target="40" strength="1"/></CellType>
      <CellType class="biological" name="light"><VolumeConstraint target="40" strength="1"/></CellType>
    </CellTypes>
    <CPM>
      <Interaction default="0.0">
        <Contact type1="dark" type2="medium" value="16"/>
        <Contact type1="light" type2="medium" value="16"/>
        <Contact type1="dark" type2="dark" value="2"/>
        <Contact type1="dark" type2="light" value="11"/>
        <Contact type1="light" type2="light" value="14"/>
      </Interaction>
      <MonteCarloSampler stepper="random">
        <MCSDuration value="1"/>
        <Neighborhood><Order>2</Order></Neighborhood>
        <MetropolisKinetics temperature="10"/>
      </MonteCarloSampler>
      <ShapeSurface scaling="none">
        <Neighborhood><Order>2</Order></Neighborhood>
      </ShapeSurface>
    </CPM>
    ```

The listings leave out the initial cells and the run settings. We wrote the two XML versions from the
programs' own cell-sorting examples and the tables below, and have not run them. One setting is ours:
Morpheus's shipped examples use `stepper="edgelist"`, which draws only pairs of unlike neighbors
([copy attempts](@ref coming-from-conventions)).

What changes when you port a model:

- **A plugin becomes a term.** You write the energy as a formula and edit it there. A new term needs no
  plugin, because PottsDynamics.jl derives ``\Delta H`` from the formula.
- **A steppable becomes a rule.** Growth, division and death are lines of the model, such as
  `@divide cells(dark) when = volume >= 80`.
- **A run is a Julia value.** `remake` changes a parameter, `EnsembleProblem` runs replicates, and
  [the same model runs on a GPU](@ref tutorial-gpu).

## How to read the grades

Two readers compared the source code of CC3D 4.10.0 (commit `9720568`) and Morpheus 2.4.1
(commit `1102780`) with PottsDynamics.jl. Every grade is **by inspection**: no run compared the
programs, so no grade claims equal results at run time.

| Grade | Meaning |
|---|---|
| **Exact** | the same formula, sign and factor, in the scope that the row states |
| **Converted** | the same law after the conversion or setting that the row states |
| **Closest** | the nearest form; the row or a note states the difference |
| **None** | no counterpart |

- A row with two grades states the condition of each one.
- Rows about tools (scans, logs, plots) compare the purpose, not an algorithm.
- Random streams differ, so a random rule can only be the same in distribution.

## Defaults that differ

A model file often leaves these settings out. Write them in the port, because the defaults
are not the same.

| Setting | CC3D | Morpheus | PottsDynamics.jl |
|---|---|---|---|
| Boundary | no flux | no flux | `Periodic()`: write `boundary = Closed()` |
| Copy neighborhood | order 1 | required; `optimal` is order 2 (square, cubic) or 1 (hexagonal) | `VonNeumann(1)`, which is order 1 |
| Contact neighborhood | order 1, set in each plugin | `ShapeSurface`; `optimal` is order 4 (square, hexagonal) or 6 (cubic) | `Moore(1)`, which is order 2 in 2D |
| Surface neighborhood | order 1, set in `SurfaceTracker` or `Surface` ([which one](@ref coming-from-cc3d-surface)) | the same as for contacts, but order 1 with `scaling="compat-cc3d"` | the `neighborhood` of `@lattice`. It is also the contact neighborhood, unless `@neighborhoods contact = …` sets another |
| A cell's last site | can be lost | is never lost | can be lost: for Morpheus, add `@constraint no_extinction` |
| Condition of an event or a division | tested at each call | fires when it turns true | `when` fires at every MCS where it holds |

## [Conventions](@id coming-from-conventions)

| Topic | PottsDynamics.jl | CC3D | Morpheus |
|---|---|---|---|
| Neighbor orders | `NeighborOrder(k)`: cumulative distance shells (2D: 4, 8, 12, 20, … neighbors) | Exact | Exact |
| Contact energies | each pair of neighboring sites counts **once** | Exact at the same neighbor order | Converted: see [Energies per boundary length](@ref coming-from-per-length) |
| Copy attempts | a uniform random target site, then a uniform random neighbor as source. This gives each ordered pair of neighbors the same probability | Exact: CC3D draws the source first, with the same result | Closest. `stepper="edgelist"`, which the shipped examples use, draws only pairs of unlike neighbors, and fixes the number of attempts at the start of the MCS. `stepper="random"` draws a source site at a periodic edge twice as often as one in the interior. At closed edges and in a domain, it draws again until the target is a lattice site |
| Monte Carlo step (MCS) | one attempt per **mobile** site. `attempts = n` in `@sweep` makes `n` per site | Converted: `Flip2DimRatio` is `attempts` (integers only). CC3D also counts attempts at frozen sites, which do nothing | Closest. `random` makes one attempt per site of the full lattice, also outside a `Domain`. `edgelist` makes fewer |
| Acceptance | Metropolis; at `T = 0`, ties are accepted with probability ½ | Exact (`Offset`: see the table below) | Exact for `T > 0`. Closest at `T = 0`: Morpheus accepts every tie |
| Temperature per kind | `temperature = Tk[kind]`, combined over the two cells with `combine` (default `min`); the medium never contributes | Exact | None: Morpheus has one global temperature |

## CompuCell3D

| CC3D | PottsDynamics.jl | Grade (by inspection) |
|---|---|---|
| `<Potts>` `Dimensions`, `Boundary_x` | `@lattice Lattice((nx, ny); boundary = (Periodic(), Closed()))`. A missing tag is `Closed()` | Exact on square lattices. Closest on hexagonal ones: CC3D offsets the rows, and PottsDynamics.jl uses axial coordinates, so the domain has another shape |
| `<Potts>` `NeighborOrder` | `@neighborhoods proposal = NeighborOrder(k)`. It sets the copies only, not the contacts | Exact |
| `<Potts>` `Temperature` / `FluctuationAmplitude` | `@sweep Metropolis(; temperature = T)`; per type `temperature = Tk[kind]` ([details](@ref coming-from-temperature)) | Exact |
| `<Potts>` `KBoltzman` | `temperature = k * T` | Converted |
| `<Potts>` `Offset` | `@sweep Metropolis(; temperature = T, offset = δ)` | Exact for `T > 0`. Closest at `T ≤ 0`, where CC3D ignores the offset and PottsDynamics.jl applies it |
| `<Potts>` `Steps` | `PottsProblem(sys, op, (0, steps - 1))` for a Python script, `(0, steps)` for the C++ executable ([details](@ref coming-from-cc3d-order)) | Converted |
| `<Plugin Name="CellType">`, `Freeze` | `@kinds medium A B wall[frozen]` (`a` and `b` are reserved names) | Exact |
| `<Plugin Name="Volume">` `TargetVolume`, `LambdaVolume` | `cells(k) => λ * (volume - V₀)^2`, or per type `V₀[kind]` | Exact |
| `<Plugin Name="Surface">` | `cells(k) => λₛ * (surface - S₀)^2` with `@lattice Lattice(…; neighborhood = NeighborOrder(n))`, `n` from the `SurfaceTracker` plugin or from `Surface` itself, default 1 ([which one](@ref coming-from-cc3d-surface)). If the `Contact` plugin has another order, set that one with `@neighborhoods contact = …` | Exact on square lattices. Converted on 2D hexagonal ones (`0.6204 * surface`) and with `ScaleSurface` (a factor on `surface`) |
| `<Plugin Name="Contact">` `Energy Type1 Type2`, `NeighborOrder` | `contacts => J[kind, neighbor_kind]` with `J[kind, kind]`, and `@lattice Lattice(…; neighborhood = NeighborOrder(n))`, `n` from the **plugin's** `NeighborOrder` (default 1) | Exact |
| `Contact` with `WeightEnergyByDistance` | `contacts => weight * J[kind, neighbor_kind]` with `neighborhood = Weighted(NeighborOrder(n), o -> 1 / sqrt(sum(abs2, o)))` (square lattices). If the model also has a surface term, set the weighted neighborhood with `@neighborhoods contact = …`, and give `@lattice` the order of the surface. `Weighted` is [experimental](@ref experimental-api) | Converted |
| `<Plugin Name="ContactInternal">`, compartments | `contacts => ifelse(cluster[owner] == cluster[neighbor_owner], Jint[kind, neighbor_kind], J[kind, neighbor_kind])`, and `cluster =>` in the operating point. `Jint` is a table over types, as `J` is | Converted, when both plugins have the same `NeighborOrder` |
| `<Plugin Name="Connectivity">` | `@drive connectivity(; rule = Local(), penalty = 64.0)` ([details](@ref coming-from-connectivity)) | Exact on a periodic 2D square lattice. Closest at closed edges |
| `<Plugin Name="ConnectivityGlobal">` | `@constraint connectivity(k; rule = Global())` | Closest: the hole heuristic is not reproduced |
| `<Plugin Name="LengthConstraint">` (2D) | `cells(k) => λL * (major_length - L)^2` | Exact, except for a cell that crosses a periodic edge: CC3D's function takes no minimum image there |
| `<Plugin Name="ExternalPotential">` `Algorithm="CenterOfMassBased"` | `@drive ExternalPotential((λx, λy); kinds = (k,))` | Exact, except for a copy that takes a cell's last site |
| `ExternalPotential` without `Algorithm` (`PixelBased`, the default) | a different law | None |
| `<Plugin Name="Chemotaxis">` | the form depends on `<Algorithm>`, and the default is `merks` ([details](@ref coming-from-cc3d-chemotaxis)) | Exact for `regular`; Converted for `merks` and `reciprocated` |
| `SaturationCoef`, `SaturationLinearCoef` | `response = saturating(s)`, `response = saturating_linear(s)` | Exact |
| `<Plugin Name="FocalPointPlasticity">` | `@relationship fpp(cell, cell) capacity = n`, `links(fpp) => λ * (distance - L)^2`, `@link` / `@unlink` | Closest: the energy of a link is the same. CC3D makes and breaks links during copies, and charges `ActivationEnergy` for a new one; `@link` and `@unlink` run once per MCS |
| `<Steppable Type="DiffusionSolverFE">` | a `PDESystem` with `Dt(c) ~ Dc * laplacian(c) - δ * c + …`, `@fields c = sys (…)`, `field_solver = ExplicitEuler(substeps = n)`. On a 2D hexagonal lattice, `Dc = 1.5 * D` ([details](@ref coming-from-cc3d-fields)) | Converted |
| `SecretionData` (inside cells of a type) | `+ s * src` in the field equation, with the input bound as `src => kind == k`; `s` is per MCS | Converted. Secretion on contact, constant concentration and uptake are not covered |
| `UniformInitializer`, `BlobInitializer` | `Tiling`, `Scattered`, or your own layer (see [layouts](@ref tutorial-layouts)) | Closest: CC3D draws the types at random and keeps boxes that the region cuts. `Tiling` cycles `kinds` and skips those boxes |
| PIF initializer / PIF dumper | `read_piff`, `write_piff` | Converted: `read_piff` numbers the cells again, and refuses `Include Clusters` files and overlapping boxes |
| `MitosisSteppable`, along the major/minor axis | `@divide cells(k) when = …, along = major_axis()` / `minor_axis()` | Exact for the plane, not for the sites on it: they stay with the parent here. In CC3D, one random draw per division gives them all to the parent or all to the child, unless the script sets `set_parent_child_position_flag` |
| `MitosisSteppable`, `divide_cell_random_orientation` | `@divide cells(k) when = …, along = RandomPlane()` | Closest: CC3D's normals are not uniform (in 2D they favor the x axis), and `RandomPlane()` is uniform |
| Python steppable updating `cell.dict` | a cell variable `x(cell)` and `@before_mcs x ~ …` or `@after_mcs x ~ …` ([order](@ref coming-from-cc3d-order)) | Converted: an update writes all cells at once, and a Python loop sees the cells it already changed |
| Python steppable changing `targetVolume` | `V_target(cell)` in the volume term, updated in `@before_mcs` or `@after_mcs` | Converted |
| Steppable `frequency` | `@before_mcs Every(n) …` acts at the same point; `@after_mcs Every(n) …` and `@divide cells(k) Every(n) …` act one MCS later ([order](@ref coming-from-cc3d-order)) | Converted |
| SBML / RoadRunner ODEs per cell | a ModelingToolkit `System` in `@components cells(k) name = sys`, with `ode_solver = Adaptive(alg)` | Closest: another solver. RoadRunner advances at each `timestep()` call, and PottsDynamics.jl advances `mcs_duration` in every MCS |
| `stop_simulation` | `DiscreteCallback(cond, terminate!)` | Converted |
| Parameter scans | `remake` and `EnsembleProblem` | Converted |

### [Order of one MCS in CC3D](@id coming-from-cc3d-order)

A CC3D script calls the Python steppables at MCS 0 before any copy attempt. So a script with
`Steps = N` makes the copies of `N - 1` MCS. The C++ executable makes `N`. A model driven
through `simservice` makes the copies of one MCS in every step, from step 0 on.

In each later MCS, CC3D runs the copies, then the field solvers, then the Python
steppables. PottsDynamics.jl runs `@before_mcs`, the copies, `@after_mcs`, then the fields.

- **`@before_mcs Every(n)`** matches a script's steppable of frequency `n`: at MCS `m`, `m`
  MCS of copies and of field steps are complete. The steppable call after the last MCS has no
  counterpart, because the run ends there.
- **`@after_mcs Every(n)`** has the same period, but runs one MCS of copies later. It reads
  the field from before that MCS's field step.
- **`@schedule fields, after_mcs`** moves the field step before `@after_mcs`. This form is
  [experimental](@ref experimental-api).

### [Chemotaxis in CC3D](@id coming-from-cc3d-chemotaxis)

The default algorithm, `merks`, uses the gaining cell. If that cell does not respond, it uses
the **losing** cell, so a retraction into the medium also has an energy. The default
`when = new != 0` of `Chemotaxis` (see [Drives](@ref manual-drive)) gives a retraction 0. Use
these forms for one type `k` with `Lambda = λ`:

```julia
# <Algorithm>regular</Algorithm>
@drive Chemotaxis(c; strength = λ, kinds = (k,))

# merks (the default): leave out `kinds`, which would drop the retractions
@drive Chemotaxis(c; strength = λ, when = (kind[new] == k) | (kind[old] == k))

# merks with ChemotactTowards="Medium"
@drive Chemotaxis(
    c; strength = λ,
    when = ((kind[new] == k) & (old == 0)) | ((kind[old] == k) & (new == 0))
)
```

- `ChemotactTowards="Medium"` under `regular` is `kinds = (k,), when = old == 0`.
  `ChemotactTowards` can also list other types: test `kind[old]` and `kind[new]` for them.
- If several types respond under `merks`, use a table `χ[kind]` that is 0 for the medium and
  for each type without chemotaxis. This form holds only if no type has `ChemotactTowards`:

  ```julia
  @drive copy => -ifelse(χ[kind[new]] != 0, χ[kind[new]], χ[kind[old]]) *
      (c[target] - c[source])
  ```

- `reciprocated` adds the terms of both cells. If no type has `ChemotactTowards`, this is
  Morpheus's law: see [the two-cell form](@ref coming-from-morpheus-chemotaxis).
- The other formulas (`PowerChemotaxisFormula`, the logarithmic ones) need a drive by hand.

**Several types with `ChemotactTowards`.** CC3D then tests each cell of the copy on its own: a
cell has a term only if the type of the **other** cell is in the list of its own type. If the
gaining cell fails this test, `merks` tries the losing cell. If every responding type lists
only `Medium`, copies between two cells have no term, and one table `χ[kind]` is enough for
`merks`:

```julia
@drive copy => -ifelse((χ[kind[new]] != 0) & (old == 0), χ[kind[new]],
    ifelse(new == 0, χ[kind[old]], 0.0)) * (c[target] - c[source])
```

For any other lists, use a table of two kinds. `χ[k, l]` is the `Lambda` of type `k` if `l` is
in the list of `k`, and 0 if it is not. A type without a list has its `Lambda` in its whole
row. The row of the medium is 0. In this example `A` lists only `Medium`, and `B` has no list:

```julia
@parameters begin
    χ[kind, kind] = 0.0, [symmetric = false]
    χ[A, medium] = 5.0
    χ[B, medium] = 3.0
    χ[B, A] = 3.0
    χ[B, B] = 3.0
end

# merks
@drive copy => -ifelse(χ[kind[new], kind[old]] != 0, χ[kind[new], kind[old]],
    χ[kind[old], kind[new]]) * (c[target] - c[source])

# reciprocated
@drive copy => -(χ[kind[new], kind[old]] + χ[kind[old], kind[new]]) *
    (c[target] - c[source])
```

The forms in this section do not cover chemotaxis data that a script sets per cell from
Python, or the `DisallowChemotaxisBetweenCompartments` attribute of `ChemotaxisByType`.

### [The order of the Surface plugin](@id coming-from-cc3d-surface)

The first of `SurfaceTracker` and `Surface` in the model file sets the neighbor order of the
surface, from its own `<NeighborOrder>` (default 1). CC3D ignores the order in the other one.

### [The Connectivity plugin](@id coming-from-connectivity)

From version 4.7.0 on, the plugin ignores `<Penalty>`. It adds a fixed energy of 64 to each
copy that breaks its rule. It reads no type, so it applies to every cell. `Local()` is its
rule.

- **Versions 4.3.1 to 4.6.0** use the `<Penalty>` of the XML file as `penalty`.
- **The veto** `@constraint connectivity()` is the limit ``T \to 0`` of the penalty form. It
  is not the plugin: at `T = 64`, the penalty lets through a share ``e^{-1}`` of the copies
  that have ``\Delta H = 0`` without it.
- **Closed edges.** At a closed edge, the plugin reads the site (0, 0, 0) in place of each
  missing neighbor. PottsDynamics.jl does not reproduce this.
- **3D.** The plugin stops with an error in 3D. For a 3D model, use `rule = Simple()` or
  `rule = Global()`, not `Local()`.

See [Connectivity](@ref manual-connectivity) for the rules and for other programs.

### [Fields in CC3D](@id coming-from-cc3d-fields)

Both programs take explicit Euler substeps on the nearest neighbors.

- **Substeps.** For one field, CC3D takes `n = max(⌈D / D_max⌉, ⌈δ / δ_max⌉)`. `D_max` is
  0.23 (square), 0.16 (2D hexagonal) or 0.14 (3D cubic), and `δ_max` is 1. `substeps = n` is a
  minimum: PottsDynamics.jl takes more substeps if its own stability bound asks for them.
- **2D hexagonal lattices.** CC3D adds ``D \sum_n (c_n - c)`` over the six neighbors.
  `laplacian(c)` is ``\frac{2}{3h^2} \sum_n (c_n - c)``. With a constant `D` and the default spacing
  ``h = 1``, the same step needs `Dc = 1.5 * D`.

### [Temperature in detail](@id coming-from-temperature)

See [Sweep](@ref manual-sweep) for runnable examples. These translations are Exact, except
where an item says otherwise.

- `FluctuationAmplitudeFunctionName` `Min` / `Max` / `ArithmeticAverage` is
  `combine = min` / `max` / `amean`. Define `amean(a, b) = (a + b) / 2` at the top level:
  `combine` must be a named function or a callable struct, not `(a, b) -> …`. It receives two
  numbers, so `mean` from Statistics does not work (it expects a collection).
- As in CC3D, the medium never contributes: a copy between a cell and the medium uses the
  cell's value.
- With an amplitude per type, a type that the XML file does not list uses the global
  `Temperature`. Write that value in its entry of `Tk`.
- A per-cell `fluctAmpl`, where −1 means "use the type's value", is a cell variable:
  `temperature = ifelse(T_cell >= 0, T_cell, Tk[kind])`.
- `Anneal = n` (Converted) runs `n` more MCS at temperature 0, but only in the C++ executable. The
  Python loop of 4.10.0 never reaches that code, so a script has nothing to port. (We did
  not check the CC3D Player.) To port it, solve again at ``T = 0``, with
  `remake(prob; u0 = sol.u[end], tspan = (steps, steps + n), p = [:T => 0.0])`. A
  [callback](@ref manual-callbacks) that sets `integ.ps[:T] = 0.0` at `t == steps` also works.
  `Anneal` changes the global temperature only, not the values per type.
- The default temperature is 0 in CC3D XML but 10 in PyCoreSpecs. Check which one the model
  relied on.

## Morpheus

| Morpheus | PottsDynamics.jl | Grade (by inspection) |
|---|---|---|
| (built in) a copy never takes a cell's last site | `@constraint no_extinction` | Exact |
| `Lattice class="square"/"hexagonal"/"cubic"`, `Size`, `BoundaryConditions` | `@lattice Lattice(dims; geometry = Hexagonal(), boundary = …)`; `Square()` is the default. A missing condition is `Closed()` | Exact when periodic. Closest with `noflux`, because [walls act as medium](@ref coming-from-morpheus-walls). `constant` conditions: None |
| `ShapeSurface` `Neighborhood Order` (contacts and surface) | `neighborhood = NeighborOrder(k)`; on hexagonal lattices order 2 is `NeighborOrder(2)` (12 neighbors) | Exact, except for the surface with `scaling="compat-cc3d"` ([scaling](@ref coming-from-per-length)) |
| `Domain` (circle, image) | `@lattice Lattice(…; domain = x -> …)` or a `Bool` mask. `x` counts from 1, and Morpheus counts from 0 | Closest: outside the domain also [acts as medium](@ref coming-from-morpheus-walls) |
| `CellType class="biological"` / `"medium"` | `@kinds medium A B`; the medium comes first | Converted |
| `VolumeConstraint target strength` | `cells(k) => strength * (volume - target)^2` | Exact |
| `SurfaceConstraint mode="surface"` | `cells(k) => strength * (surface(; per_length = true) - target)^2` ([scaling](@ref coming-from-per-length)) | Converted. `exponent`: None |
| `SurfaceConstraint mode="aspherity"` | `Aspherity(k; target = α, strength = λ)` | Exact (the length constants agree within 0.05 %). `exponent` and `scaling="compat-cc3d"` are not covered |
| `CPM Interaction Contact type1 type2 value` | `contacts(; per_length = true) => J[kind, neighbor_kind]` ([scaling](@ref coming-from-per-length)). `Interaction negative="true"` changes the sign of `J` | Converted |
| `MetropolisKinetics temperature` | `@sweep Metropolis(; temperature = T)` | Exact for `T > 0`. Closest at `T = 0` (ties, see above) |
| `MetropolisKinetics yield = Y` | `@sweep Metropolis(; temperature = T, offset = -Y)` | Converted for a constant `Y` and `T > 0`. An expression: None |
| `MonteCarloSampler MCSDuration` | `@sweep Metropolis(; …, mcs_duration = Δt)` | Exact |
| `MCS Neighborhood` (copy neighborhood) | `@neighborhoods proposal = NeighborOrder(k)` | Exact |
| `Property` (cell scope) | `@variables x(cell) = x₀` | Converted |
| `Field` with `Diffusion rate` | a `PDESystem` field `c` with `Dt(c) ~ rate * laplacian(c) + …`, coupled by `@fields` | Closest: the same explicit Euler stencil, but another substep rule. Morpheus also solves reactions apart from diffusion |
| `System` with `DiffEqn` (cell scope) | `@equations D(x) ~ …` for a cell variable, or a `System` in `@components`. Name an `ode_solver` (the default is one Euler step per MCS), and multiply the rates by `time-scaling` | Closest: other solvers and steps |
| `Rule` | `@after_mcs x ~ …` | Closest: a `Rule` runs at the time step of its `System`, after the fields. `@after_mcs` runs once per MCS, before the fields |
| `Equation` | `y ~ expr` in `@equations` for a cell or global value, or `@observed` for output only. Both are always current | Converted |
| `Event` with `Condition` | an `ifelse` in an update, with the previous condition stored ([details](@ref coming-from-morpheus-events)), or a `DiscreteCallback` | Converted for one check per MCS. `delay`: None |
| `Chemotaxis field strength` | two drives, one for each cell of the copy ([details](@ref coming-from-morpheus-chemotaxis)) | Converted for the `source-to-target` directions. Other `update-direction` values: None |
| `Chemotaxis` with `saturation` | the same two drives with `response = saturating_linear(s)` | Converted, as above |
| `Protrusion` (Act model) | a site variable with `@on_copy`, `@after_mcs` and a geometric-mean drive (see [Drives](@ref manual-drive)). `WortelAct` is a [different law](@ref coming-from-morpheus-protrusion) | Closest |
| `Haptotaxis` | `@drive Haptotaxis(c; strength = μ, kinds = (k,))` for a site variable or field `c` | Exact |
| `CellDivision Condition, division-plane` | `@divide cells(k) when = …, along = …`. The names are **opposite**: `major` is `minor_axis()`, and `minor` is `major_axis()` ([details](@ref coming-from-morpheus-division)) | Converted in 2D, except for sites on the plane. Closest in 3D |
| `ConnectivityConstraint` | `@constraint connectivity(k; rule = Simple())` ([Connectivity](@ref manual-connectivity)) | Exact on hexagonal lattices. Closest on square and cubic ones: on a square lattice, Morpheus also counts a lone corner site as a piece |
| `FreezeMotion` with `condition` | `@constraint FreezeMotion(k; when = c -> cond)`, `cond` a Boolean (Morpheus tests `condition >= 1`); a static obstacle is a `[frozen]` kind | Exact |
| `HomophilicAdhesion` | `HomophilicAdhesion(m; strength = -s)`, `m` a cell variable, in a contact term ([sign and filter](@ref coming-from-morpheus-adhesion)) | Converted. `equilibriumConstant`: None |
| `HeterophilicAdhesion` | `HeterophilicAdhesion(m₁, m₂; strength = -s)` in a contact term | Converted. `equilibriumConstant`: None |
| `AddonAdhesion` | `AdditiveAdhesion(m; strength = s)` in a contact term | Converted |
| `DirectedMotion update-direction=…` | `@drive DirectedMotion(d; strength = μ, update_direction = …, kinds = (k,))`: `:copy` (default) for `source-to-target-norm`, `:centroid` for `cell-displacement-direction`, `:mass` for `cell-mass-displacement`. Without the attribute, the plugin takes the sampler's `update-direction` (default `source-to-target-norm`), so check that one too | Exact for these three values. `source-to-target`, `surface-normal`, `mode="oriented"`, `protrusion` and `retraction`: None |
| `MechanicalLink` | `@relationship` with `links(r) => (s / 2) * (distance - d₀)^2`, `@link`, `@unlink` | Closest: Morpheus uses a linear force on the centroid shift, not an energy difference. Its `d₀` follows the current volumes, and links form and break at random |
| `InitRectangle`, `InitCircle` (random) | `Scattered(n, (1, 1); gap = 0, region = …, kinds, seed)`: Morpheus places cells of **one site** | Closest: a circle needs your own layer. `InsertUntil` paints into existing cells, so it does not seed an empty lattice |
| `rand_uni(a, b)` in rules | `a + (b - a) * rand()` | Exact in distribution |
| `ParamSweep` | `remake` and `EnsembleProblem` | Converted |
| `Logger`, `Gnuplotter` | `sol[:x]`, `saveat`, and the [plots](@ref manual-plotting): `plot(sol; idxs = :x)`, `pottsplot(sol)` | Converted |

### [Energies per boundary length](@id coming-from-per-length)

Morpheus divides contact counts and surfaces by a constant of the `ShapeSurface`
neighborhood (`BoundaryLengthScaling` in its source): 11.31 for order 4 on a square lattice.
Then a surface is a length, and `J` is an energy per length. `per_length = true` divides by
the same constant.

| `ShapeSurface scaling` | Contacts and surface in PottsDynamics.jl |
|---|---|
| `norm` (default), `magno` | `per_length = true` |
| `size` | divide the count by the number of neighbors |
| `none` | the plain `contacts` and `surface` |
| `compat-cc3d` (alias `classic`) | the plain `contacts` and `surface`. The surface uses order 1, and the contacts use the `ShapeSurface` order `k`: `neighborhood = NeighborOrder(1)` in `@lattice`, and `@neighborhoods contact = NeighborOrder(k)` |

!!! warning "Divide `J` once"
    The energy is wrong by the factor of the constant if you divide `J` by hand and also write
    `contacts(; per_length = true)`. Do one or the other.

### [Chemotaxis in Morpheus](@id coming-from-morpheus-chemotaxis)

`protrusion` and `retraction` are both true by default. So the gaining and the losing cell
each add ``-s\,\Delta c``, and a copy between two cells gets both terms. One `Chemotaxis` drive adds
one term only, also with `when = true`. Write one drive for each cell:

```julia
@drive begin
    Chemotaxis(c; strength = s, when = kind[new] == k)    # the gaining cell: protrusion
    Chemotaxis(c; strength = s, when = kind[old] == k)    # the losing cell: retraction
end
```

- For several kinds, use a table `χ[kind]` that is 0 for the medium. This one drive is the
  same law: `copy => -(χ[kind[new]] + χ[kind[old]]) * (c[target] - c[source])`.
- If `strength` is a cell property `s`, write `s[new]` in the first drive and `s[old]` in the
  second one.
- `protrusion="false"` drops the first drive, and `retraction="false"` the second one.
- `contact-inhibition` keeps only the copies to or from the medium: add
  `& ((new == 0) | (old == 0))` to both conditions.

### [Division planes](@id coming-from-morpheus-division)

Morpheus names the **normal** of the plane. PottsDynamics.jl names the axis that lies **in**
the plane.

| `division-plane` | 2D | 3D |
|---|---|---|
| `major` | `along = minor_axis()` | `along = minor_axis()` |
| `minor` | `along = major_axis()` | no named plane: the normal is the **middle** axis, not the shortest one |
| `random` | `along = RandomPlane()` | `along = RandomPlane()`, which is uniform; Morpheus favors the poles (±z) |
| `oriented` | `normal = v` | `normal = v` |

Both daughters get new cell numbers in Morpheus. In PottsDynamics.jl, the parent keeps its
number. Morpheus shares the sites on the plane between the daughters, and here they stay with
the parent.

### [Events that fire once](@id coming-from-morpheus-events)

`Event` and `CellDivision` have `trigger="on-change"` by default: they fire when the condition
**turns** true. An `ifelse` or a `when` acts at every MCS where the condition holds, which is
`trigger="when-true"`. For `on-change`, store the previous condition:

```julia
@variables begin
    was_big(cell) = 0.0      # the condition at the last check
    fires(cell) = 0.0        # 1 when it turns true
end
@after_mcs begin
    fires ~ ifelse((volume >= 2 * V₀) & (Pre(was_big) < 0.5), 1.0, 0.0)
    was_big ~ ifelse(volume >= 2 * V₀, 1.0, 0.0)
    x ~ ifelse(fires > 0.5, 0.0, Pre(x))                    # an Event with a Rule on x
end
@divide cells(k) when = fires > 0.5, along = minor_axis()   # a CellDivision, "major"
```

The daughters inherit `was_big`, as they inherit the history in Morpheus. So a daughter
divides only after the condition was false for it.

### [Closed edges and domains](@id coming-from-morpheus-walls)

At a `noflux` edge, Morpheus reads the missing neighbors as medium. A cell at the wall pays
its contact energy with the medium there, and the wall counts in its surface. PottsDynamics.jl
and CC3D skip the missing neighbors, so the same cell pays nothing.

To get Morpheus's energies, add a frozen border that costs what the medium costs:

- declare `@kinds medium A wall[frozen]`;
- set `J[A, wall] = J[A, medium]` and `J[medium, wall] = 0`;
- extend the lattice by `w` sites at each closed edge, and place `Border(:wall; width = w)`
  (`using PottsDynamics.Layouts`).

Here `w` is the reach of the contact neighborhood. Fields then also cover the border sites.

### [Protrusion and `WortelAct`](@id coming-from-morpheus-protrusion)

`WortelAct` follows Artistoo, not Morpheus. Both use the geometric mean of the activity, and
the activity decays by 1 per MCS. They differ in three points:

- **Retractions into the medium.** Morpheus gives them 0. `WortelAct` charges them.
- **Copies between two cells.** In Morpheus, the terms of the two cells cancel when their
  `strength` and `maximum` are equal. `WortelAct` keeps one term.
- **Accepted copies.** Morpheus resets the activity of the target and of the source.
  `WortelAct` resets the target only.

### [Adhesion molecules](@id coming-from-morpheus-adhesion)

In PottsDynamics.jl, a positive `strength` makes cells adhere (see
[Energy](@ref manual-energy)).

- **Sign.** The code of Morpheus's `HomophilicAdhesion` and `HeterophilicAdhesion` adds
  `+s · min`, so `strength = s` ports as `strength = -s`. The shipped examples use
  `HomophilicAdhesion` with `strength="-500"` and `"-10"` to adhere. `AddonAdhesion` returns
  `-(m s + m′ s′) / 2`, so its `strength = s` ports as `s`.
- **Pairs.** Morpheus attaches each of the three plugins to one `Contact` pair of types. Here
  they act on every contact. For the pair `A`, `B`, filter the term with `kind` and
  `neighbor_kind`:

  ```julia
  contacts(; per_length = true) => J[kind, neighbor_kind] + ifelse(
      ((kind == A) & (neighbor_kind == B)) | ((kind == B) & (neighbor_kind == A)),
      HomophilicAdhesion(m; strength = -s), 0.0
  )
  ```

- **Strength per cell.** `AddonAdhesion` with a `strength` that differs between cells needs
  the product `m s` as one cell variable, with `strength = 1`. The other two plugins read
  `strength` at one cell of the pair only, which has no counterpart.
