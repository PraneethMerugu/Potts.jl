# [Your first cellular Potts model](@id getting-started)

This page builds a complete simulation of **cell sorting** from scratch. You will learn:

- what a cellular Potts model is, in four paragraphs;
- how to write a model with `@potts_model`;
- how to build an initial state, a problem and a solution;
- how to plot the result and read cell quantities such as volumes;
- how to change a parameter without recompiling, and how to run an ensemble.

You need no knowledge of Julia or of SciML. If you have never used Julia, read the primer
below first.

!!! tip "Julia in five minutes"
    - Run code in the Julia REPL (type `julia` in a terminal) or in a notebook. Load packages
      with `using PottsDynamics`.
    - `x = 1.0` makes a variable. `[1, 2, 3]` is a vector, and `[1 2; 3 4]` is a 2×2 matrix
      (`;` separates the rows). Indices start at 1: `v[1]` is the first element, and `v[end]`
      is the last.
    - `(60, 60)` is a tuple. `a => b` is a pair. `:dark` is a symbol, a name used as a value.
    - `f(x; k = 2)` calls `f` with the keyword argument `k`. Keywords come after `;`.
    - Functions with a `!` at the end (`solve!`, `step!`) change their argument.
    - Macros start with `@` (`@potts_model`, `@named`). They transform the code you write
      before it runs.
    - Unicode names such as `λ` and `V₀` are ordinary names. To type them in the REPL:
        - `λ`: type `\lambda`, then press Tab.
        - `V₀`: type `V\_0`, then press Tab.
    - `?solve` in the REPL shows the documentation of `solve`.

## What is a cellular Potts model?

A cellular Potts model represents a tissue on a grid of **sites** (pixels in 2D, voxels in
3D). Every site belongs to exactly one **cell**, or to the **medium** (the space around the
cells, cell number 0). A cell is the set of sites with its cell number. So cells have real
shapes, and these shapes change over time.

Each cell has a **kind** (also called a type), such as `dark` or `light`. A model assigns an
**energy** ``H`` to every configuration of the grid. A typical ``H`` has two parts:

- a **contact** term: each pair of neighboring sites that belong to different cells
  costs an energy ``J`` that depends on the two kinds. Low ``J`` means strong adhesion.
- a **volume** term ``\lambda (V - V_0)^2`` that keeps every cell near its **target
  volume** ``V_0``. In 2D, the volume is the number of sites, and papers often call it the area.

The simulation repeatedly picks a random **target site**. It then proposes to **copy** the
cell number of a random neighboring **source site** into the target site. The **Metropolis
rule** decides whether to accept the copy:

- it always accepts a copy that lowers the energy;
- it accepts a copy that raises the energy by ``\Delta H`` with probability ``e^{-\Delta H / T}``.

The **temperature** ``T`` sets how much the cell membranes fluctuate. One **Monte Carlo
step** (MCS) is as many copy attempts as there are sites.

In PottsDynamics.jl you write ``H`` and the copy rules as equations. PottsDynamics.jl derives the **energy
change** of a copy (``\Delta H``) and generates the simulation code.

## Step 1: load the packages

```@example start
using PottsDynamics    # the modeling language and the solvers
using PottsModels      # published models and their initial states
using CairoMakie       # the plots: a Makie backend that draws figures and videos to files
CairoMakie.activate!(type = "png") # hide
```

## Step 2: write the model

A model is a block of **sections**, and each section starts with `@`. Write the cell sorting
model of Graner and Glazier (1992), with the parameters of the paper:

```@example start
@potts_model CellSorting begin
    @kinds medium dark light
    @parameters begin
        λ = 1.0
        V₀ = 40.0
        T = 10.0
        J[medium, medium] = 0
        J[medium, dark] = 16
        J[medium, light] = 16
        J[dark, dark] = 2
        J[dark, light] = 11
        J[light, light] = 14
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

Line by line:

- `@kinds medium dark light` declares the cell kinds. The **first kind is always the
  medium**.
- `@parameters` declares the numbers of the model with their default values:
  - the strength `λ` and the target volume `V₀` of the volume term;
  - the temperature `T`;
  - the contact energies `J`.

  `J` is a table indexed by two kinds, written entry by entry with the kind names.
  `J[dark, light] = 11` is the dark–light energy, and it also sets `J[light, dark]`,
  because a contact table is symmetric. Dark–dark contacts (2) are the cheapest, so dark
  cells stick together most. Contacts with the medium (16) are the most expensive. The
  same table as a matrix, rows and columns in the order of `@kinds`, is
  `J[kind, kind] = [0 16 16; 16 2 11; 16 11 14]`.
- `@lattice` declares a 72×72 lattice. `Periodic()` wraps the edges around.
  `Moore(1)` makes the 8 surrounding sites the neighbors of a site.
- `@neighborhoods proposal = Moore(1)` lets the source site be any of these 8 neighbors, as in
  the paper. The default is the 4 nearest neighbors.
- `@energy` lists the terms of ``H``, each as `domain => expression`:
  - `cells(dark, light) => λ * (volume - V₀)^2` sums over every dark and light cell.
    `volume` is the number of sites of the cell.
  - `contacts => J[kind, neighbor_kind]` sums over every pair of neighboring sites owned by
    different cells. `kind` and `neighbor_kind` are the kinds on the two sides.
- `@sweep Metropolis(; temperature = T)` sets the acceptance rule.

`@potts_model` defines a constructor function, `CellSorting`. Calling it makes the model
object. Give the model a name (here `sorting`) with `@named`:

```@example start
@named sorting = CellSorting()
```

Keywords change the defaults. For example, `CellSorting(; name = :hot, T = 20.0)` is the
same model with a higher temperature.

!!! note "This model ships with PottsDynamics"
    `PottsModels` contains this model as `GranerGlazier`, with its documentation and a
    [paper page](@ref model-graner-glazier) that follows the paper. We write it out here to
    show how to build a model. `@named sorting = GranerGlazier()` gives the same model.

## Step 3: the initial state

The initial state says which cell owns each site and what kind each cell is. The paper
starts from a round aggregate of 64 cells, each dark or light at random. Get it as two
arrays with `graner_glazier_state()`:

```@example start
σ0, kinds0 = graner_glazier_state()
size(σ0), length(kinds0)
```

`σ0` is the 72×72 matrix of cell numbers (0 for the medium). `kinds0` holds the kind of
each cell (1 = dark, 2 = light, in the order of `@kinds` after the medium). The pairs
`ownership => σ0` and `kind => kinds0` form the **operating point**, as in ModelingToolkit.

You can also build initial states from simple pieces with layouts. Their names need one more
line, `using PottsDynamics.Layouts`. The [layouts tutorial](@ref tutorial-layouts) shows how.

## Step 4: build the problem

A `PottsProblem` combines the model, the initial state and the time span (in MCS).

!!! note "Compile time"
    The first model and problem of a session compile code, so they are slow. In a new
    session, steps 2 to 5 of this page took 48 s, after 10 s to load the packages. Later in
    the same session, two other models took 1 to 2 s each. A new problem of the same model,
    a `remake` or a new `solve` took less than 0.3 s. So keep one session open while you
    work.

    The measurement is of 2026-12-24: three new sessions of Julia 1.13.4 with one thread, on
    an AMD Ryzen AI Max+ 395. The three times differ by less than 1 s.

Build the problem:

```@example start
prob = PottsProblem(sorting, [ownership => σ0, kind => kinds0], (0, 3200); seed = 1)
nothing # hide
```

`seed` fixes the random streams: the same seed gives the same run.

!!! note "Time units"
    One of our MCS is one copy attempt per site. Graner and Glazier count 16 copy attempts
    per site as one MCS, so 3200 of our MCS are 200 of the paper's. The paper follows the
    sorting to 10⁴ of its MCS. Here we stop at 200 of its MCS to keep the page fast.

## Step 5: solve

```@example start
sol = solve(prob, SequentialCPM(); saveat = 50)
```

`SequentialCPM()` is the standard algorithm: one copy attempt after another, as in the
original model. `saveat = 50` saves the state every 50 MCS. The solver always saves the
first and last states. `sol.t` holds the saved times, and `sol.u` holds the saved states:

```@example start
sol.t[1:5]
```

## Step 6: watch the run

Turn the saved states into a video:

1. Draw the first saved state with `pottsplot`. It returns the figure, the axis and the plot.
2. Call Makie's `record`. For each saved state `i`, set `plt.index = i` to draw it.

```@example start
fig, ax, plt = pottsplot(sol; index = 1, figure = (; size = (420, 420)))
record(fig, "getting_started_sorting.mp4", eachindex(sol.t); framerate = 12) do i
    plt.index = i
end
nothing # hide
```

```@raw html
<video src="../getting_started_sorting.mp4" controls autoplay loop muted playsinline width="420"></video>
```

The dark cells (blue) gather into a growing cluster. The light cells (green) cover them.

For a single picture, `pottsplot(sol)` draws the last saved state. It outlines the cells
(`boundaries = false` turns the outlines off). Makie's `axislegend` adds a legend with the
names of the kinds, and `save` writes the figure to a file:

```@example start
fig, ax, plt = pottsplot(sol; figure = (; size = (420, 420)))
axislegend(ax)
save("sorting.png", fig)
fig
```

Our run stops at 200 of the paper's MCS. The run below is the same model, run as long as in
the paper (10⁴ of its MCS). We made it offline:

```@example start
Main.paper_run("graner_glazier", "../") # hide
```

## Step 7: read cell quantities

You can read every quantity of the model from the solution by name, as with
ModelingToolkit's symbolic indexing. `sol[:volume]` gives the volume of every cell at each
saved time:

```@example start
volumes = sol[:volume]
volumes[end][1:8]       # the volumes of cells 1 to 8 at the last saved time
```

The kinds work the same way:

```@example start
kinds = sol[:kind][end]
kinds[1:8]              # 1 = dark, 2 = light
```

`kind_names` reads the numbers as kind names:

```@example start
kind_names(sol, kinds[1:8])
```

The results are ordinary Julia arrays, so any Julia code can analyze them. For example,
compute the mean volume of the dark cells at the last saved time:

```@example start
using Statistics: mean
mean(volumes[end][kind_names(sol, kinds) .== :dark])
```

`PottsDynamics.boundary_lengths(prob, u)` measures the contacts in a saved state `u`. It counts
the pairs of neighboring sites that belong to different cells, for every pair of kinds:

```@example start
PottsDynamics.boundary_lengths(prob, sol.u[end])
```

The entry `(:dark, :light)` measures how mixed the aggregate is. Plot it over time:

```@example start
mixed_contacts(u) = PottsDynamics.boundary_lengths(prob, u)[(:dark, :light)]
fig = Figure(size = (600, 300))
ax = Axis(fig[1, 1]; xlabel = "MCS", ylabel = "dark–light contacts")
lines!(ax, sol.t, mixed_contacts.(sol.u); label = "J(dark, light) = 11 (paper)")
fig
```

The count falls as the cells sort. `total_energy` computes ``H`` of any state. ``H`` falls too:

```@example start
total_energy(prob, sol.u[1]), total_energy(prob, sol.u[end])
```

These measurements cover most everyday questions:

| To measure | Use |
|---|---|
| the volume or kind of every cell | `sol[:volume]`, `sol[:kind]` |
| the contacts between kinds | `PottsDynamics.boundary_lengths(prob, u)`, or `contactmap(sol)` to plot them |
| the energy | `total_energy(prob, u)` |
| a sum, mean or count over cells | [`@observed`](@ref manual-observables) in the model, then `sol[:name]` or `plot(sol; idxs = :name)` |
| clusters of touching cells | `cell_graph` and `contact_components` of `PottsModels.Analysis` ([Observables](@ref manual-observables)) |
| how far cells move | `centroids`, `unwrap_track` and `mean_squared_displacement` of `PottsModels.Analysis` ([Analysis](@ref manual-analysis)) |
| anything else | `ownership(u)`, the array of cell numbers, and `cell_kinds(u)`, the kind of each cell |

## Step 8: change a parameter

`remake` changes parameters without recompiling. Here we change one entry of the paper's
table. The dark–light energy goes from 11 to 8, the mean of the dark–dark (2) and
light–light (14) energies. A dark–light boundary then costs no more than like boundaries,
and the sorting is much weaker. Some light cells still move outwards, because the two kinds
have different energies against the medium:

```@example start
J_neutral = [0 16 16; 16 2 8; 16 8 14]      # paper: J(dark, light) = 11; here: 8
prob_neutral = remake(prob; p = [:J => J_neutral])
sol_neutral = solve(prob_neutral, SequentialCPM(); saveat = 50)
lines!(ax, sol_neutral.t, mixed_contacts.(sol_neutral.u); label = "J(dark, light) = 8")
axislegend(ax; position = :rt)
fig
```

## Step 9: an ensemble

A cellular Potts model is random, so one run gives one random outcome. An `EnsembleProblem`
runs many replicates with independent random streams. `output_func` keeps only what you need
from each replicate. Here it keeps the number of mixed contacts at the end:

```@example start
ensemble = EnsembleProblem(prob; output_func = (sol, i) -> (mixed_contacts(sol.u[end]), false))
results = solve(ensemble, SequentialCPM(); trajectories = 4, save_everystep = false)
results.u
```

The replicates use all the threads Julia was started with (`julia --threads=auto`).
Replicate `i` is reproducible on its own. It equals
`solve(remake(prob; replica = i), SequentialCPM(); save_everystep = false)`.

## What you learned

- A model is a `@potts_model` block: kinds, parameters, a lattice, energy terms and a sweep.
- `PottsProblem` compiles the model with an initial state. `solve` runs it.
- `pottsplot` draws a saved state, and Makie's `record` makes a video.
- `sol[:name]` reads any model quantity, and `sol.u` holds the saved states.
- `PottsDynamics.boundary_lengths` measures the contacts between kinds.
- `remake` changes parameters without recompiling.
- `EnsembleProblem` runs replicates.

Next, the [first tutorial](@ref tutorial-energies) looks at the energy in more detail.
