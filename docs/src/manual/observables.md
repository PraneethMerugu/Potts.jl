# [Observables: `@observed` and measurements](@id manual-observables)

## Observed quantities

`@observed name ~ expression` defines a derived quantity. It is computed when you ask for
it, from the saved states, so it costs nothing during the run. `name(cell) ~ …` makes the
scope explicit; otherwise it follows from the expression (a cell expression gives one value
per cell, a fold over cells one number).

```@example observables
using PottsDynamics
using PottsDynamics.Layouts

@potts_model Census begin
    @kinds medium dark light
    @parameters J[kind, kind] = [0 16 16; 16 2 11; 16 11 14]
    @lattice Lattice((40, 40); neighborhood = Moore(1))
    @energy begin
        Volume(dark, light; target = 25.0, strength = 1.0)
        contacts => J[kind, neighbor_kind]
    end
    @observed begin
        ndark ~ count(true for c in cells(dark))
        mean_volume ~ mean(volume for c in cells)
        dark_volume ~ sum(volume for c in cells(dark))
        oversized(cell) ~ volume > 25
    end
    @sweep Metropolis(; temperature = 10.0)
end

@named census = Census()
op = layout(Tiling((5, 5); region = (11:30, 11:30), kinds = [:dark, :light]), census)
prob = PottsProblem(census, op, (0, 50); seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 25)
(ndark = sol[:ndark], mean_volume = sol[:mean_volume], dark_volume = sol[:dark_volume],
 oversized = count(sol[:oversized][end]))
```

Observed quantities can use each other, the built-ins and the model's variables and
parameters. `observe(prob, x)` evaluates a quantity on the initial state, and
`observe(sol, x)` on every saved state. `x` can be the quantity itself or its name as a
`Symbol`, such as `observe(sol, :ndark)`.

## Energy

`total_energy(prob, u)` is ``H`` of a state `u` (by default the initial state). It shows how far a run has
relaxed:

```@example observables
total_energy.(Ref(prob), sol.u)
```

## Analysis helpers

`PottsModels.Analysis` has plain Julia functions for saved states. For example, count the clusters of
dark cells that touch each other:

```@example observables
using PottsModels.Analysis: centroids, cell_graph, contact_components
σ = ownership(sol.u[end])
g = cell_graph(σ)
dark = findall(==(1), sol[:kind][end])
length(centroids(σ)), length(contact_components(g, dark))    # cells, dark clusters
```

| To measure | Functions |
|:---|:---|
| cell positions | `centroids(σ)`; `periodic = (true, …)` takes the minimum image on periodic axes |
| contacts between cells | `cell_graph(σ)`, with `contact_components` and `reachable` |
| profiles | `column_tops`, `trapezoid_integral` |
| peaks | `find_peaks`, `peak_prominences`, `peak_widths` |
| chains of cells along a periodic axis | `chain_centroids`, `chain_width`, `crossing_time`, `relaxation_mse` |
| two samples of values per seed | `welch_test`, `welch_test_table` |

The [API](@ref api) lists them all. [Analysis](@ref manual-analysis) covers motion.

Morphology helpers work on masks, such as `σ .> 0` or the sites of one kind:

| Function | Returns |
|:---|:---|
| `skeletonize(mask)` | the skeleton of a 2D mask (Zhang–Suen thinning, then a pass that removes 2 × 2 blocks); its lines end about half a width short of each tip |
| `skeleton_counts(skel; min_length)` | the tips, junctions, branches (tip-to-junction edges of at least `min_length`, measured on the skeleton) and loops (independent cycles) of a skeleton; `skeleton_graph` has the nodes and edges |
| `spanning_cluster(f, σ; axis, adjacency, periodic)`, `percolates` | the sites of the clusters where `f` holds that reach both ends of `axis` |
| `pair_graph(pred, n)` | the graph of a pairwise predicate on items `1:n`; `contact_components` of it are the clusters under its transitive closure |
| `sprout_length(mask; axis, from)`, `width_profile`, `sprout_thickness` | how far a mask reaches past a base slice, and its mean width per slice |
| `lineage(records)`, `clone_sizes` | the lineage forest of `child => parent` birth records, with each cell's founder and depth |
| `lineage(sol)` | the lineage forest of a solution's divisions, from its division log |

A model that divides cells and reads the built-in serial `birth` keeps a division log: one
record `(mcs, parent, daughter)` of `birth` serials per division, written on the device
and read at the host read points. `division_log(sol)` returns the records and
`lineage(sol)` the forest. To keep the serials in a model that does not read `birth`,
declare `@observed bth(cell) ~ birth`. For clone sizes alone, a founder label in a cell
variable is enough, because daughters copy it.

```@example observables
using PottsModels.Analysis: skeletonize, skeleton_counts, percolates
mask = ownership(sol.u[end]) .> 0
skeleton_counts(skeletonize(mask)), percolates(mask; axis = 1)
```
