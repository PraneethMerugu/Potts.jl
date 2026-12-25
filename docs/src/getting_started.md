# [Your first cellular Potts model](@id getting-started)

Mix two kinds of cells and they sort themselves. The cells that stick together most gather in
the middle, and the others surround them:

```@raw html
<video src="../assets/paper_runs/graner_glazier.mp4" controls autoplay loop muted playsinline width="420"></video>
```

This run has 1000 cells ([how it was made](@ref model-graner-glazier)). On this page you build a
small version of it, with 64 cells, then watch it, measure it and change it. You need no
knowledge of Julia or of SciML.

!!! details "New to Julia? Five minutes of syntax"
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

## The idea

The tissue lives on a lattice. Every **site** (a pixel in 2D, a voxel in 3D) belongs to one
**cell** or to the **medium** around the cells. A cell is the set of sites that hold its cell
number, so its shape can change. Each cell also has a **kind** (also called a type), here dark
or light.

An **energy** scores every state of the lattice:

```math
H = \sum_{\text{cells}} \lambda (V - V_0)^2 + \sum_{\text{contacts}} J
```

The first sum holds each cell near its **target volume** ``V_0``. The second charges ``J`` for
every pair of neighboring sites in different cells, so a low ``J`` means strong adhesion.

The simulation repeats one small move. It picks a random site and proposes to **copy** the cell
number of a random neighbor into it. A copy that does not raise ``H`` is always accepted. One that
raises it by ``\Delta H`` is accepted with probability ``e^{-\Delta H / T}``, so the
**temperature** ``T`` sets how much the cell membranes fluctuate. One **Monte Carlo step** (MCS)
is as many copy attempts as there are sites.

You write ``H``. PottsDynamics.jl derives ``\Delta H`` and generates the simulation code.

## Before you start

Install [Julia](https://julialang.org/downloads/) 1.12 or 1.13. Make a folder for your work, and start
Julia in it with `julia --project=.` ([how projects work](@ref faq)). Then add the packages. This
compiles for several minutes, once:

```julia
using Pkg
Pkg.add(["PottsDynamics", "PottsModels", "CairoMakie"])
```

## Step 1: write the model

```@example start
using PottsDynamics    # the modeling language and the solvers
using PottsModels      # published models and their initial states
using CairoMakie       # figures and videos
CairoMakie.activate!(type = "png") # hide

@potts_model CellSorting begin
    @kinds medium dark light           # the medium always comes first
    @parameters begin
        λ = 1.0                        # strength of the volume term
        V₀ = 40.0                      # target volume, in sites
        T = 10.0                       # temperature
        J[medium, medium] = 0          # contact energies, the same in both orders
        J[medium, dark] = 16
        J[medium, light] = 16
        J[dark, dark] = 2              # the cheapest contact: dark cells stick together most
        J[dark, light] = 11
        J[light, light] = 14
    end
    @lattice Lattice((72, 72); boundary = Periodic(), neighborhood = Moore(1))  # 8 neighbors
    @neighborhoods proposal = Moore(1) # copy from any of the 8 (default: the 4 nearest)
    @energy begin
        cells(dark, light) => λ * (volume - V₀)^2   # sum over the cells
        contacts => J[kind, neighbor_kind]          # sum over the contacts
    end
    @sweep Metropolis(; temperature = T)            # the acceptance rule
end

@named sorting = CellSorting()
```

The `@energy` section is the formula above, one `domain => expression` per sum. `kind` and
`neighbor_kind` are the kinds on the two sides of a contact.

`@potts_model` defines a function, and calling it builds the model. Keywords change the
defaults: `CellSorting(; name = :hot, T = 20.0)`. You can also write `J` as one matrix, in the
order of `@kinds`: `J[kind, kind] = [0 16 16; 16 2 11; 16 11 14]`.

!!! tip "This model ships with PottsModels"
    `@named sorting = GranerGlazier()` gives the same model. Its
    [paper page](@ref model-graner-glazier) compares it with the paper.

## Step 2: choose the start

The paper starts from a round aggregate. This one has 64 cells, each dark or light at random:

```@example start
σ0, kinds0 = graner_glazier_state()   # the cell number of every site, the kind of every cell
size(σ0), length(kinds0)              # in kinds0, 1 = dark and 2 = light
```

To build other starts from simple shapes, see [the layouts guide](@ref tutorial-layouts).

## Step 3: build and solve

A `PottsProblem` combines the model, the start and the time span in MCS. `solve` runs it:

```@example start
prob = PottsProblem(sorting, [ownership => σ0, kind => kinds0], (0, 3200); seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 50)
```

- `seed = 1` fixes the random numbers: the same seed gives the same run.
- `SequentialCPM()` is the classic algorithm, one copy attempt after another.
- `saveat = 50` saves the state every 50 MCS. `sol.t` holds the saved times and `sol.u` the saved
  states.

The first model of a Julia session compiles for [about a minute](@ref performance-session).
Later runs start in well under a second, so keep the session open.

## Step 4: watch it

Draw the first saved state with `pottsplot`. Then let Makie's `record` step through the others:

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

The dark cells (blue) gather into a growing cluster, and the light cells (green) cover them.

!!! note "Our MCS and the paper's"
    Graner and Glazier count 16 copy attempts per site as one MCS. So our 3200 MCS are 200 of
    theirs. The video at the top of this page runs to 10⁴ of theirs.

For one picture, leave out `index` to draw the last saved state. `axislegend` adds the names of
the kinds, and `save` writes the figure to a file:

```@example start
fig, ax, plt = pottsplot(sol; figure = (; size = (420, 420)))
axislegend(ax)
save("sorting.png", fig)
fig
```

## Step 5: measure it

Read any quantity of the model from the solution by name. You get ordinary Julia arrays:

```@example start
volumes = sol[:volume]             # the volume of every cell, at each saved time
kinds = sol[:kind][end]            # the kind of every cell, at the last saved time
volumes[end][1:8], kind_names(sol, kinds[1:8])
```

So any Julia code can analyze them. Here is the mean volume of the dark cells at the end:

```@example start
using Statistics: mean
mean(volumes[end][kind_names(sol, kinds) .== :dark])
```

To see the sorting as a number, count the contacts between dark and light cells.
`PottsDynamics.boundary_lengths(prob, u)` counts the pairs of neighboring sites in different
cells of a state `u`, for every pair of kinds:

```@example start
mixed_contacts(u) = PottsDynamics.boundary_lengths(prob, u)[(:dark, :light)]
fig = Figure(size = (600, 300))
ax = Axis(fig[1, 1]; xlabel = "MCS", ylabel = "dark–light contacts")
lines!(ax, sol.t, mixed_contacts.(sol.u); label = "J(dark, light) = 11 (paper)")
fig
```

The count falls as the cells sort. The energy ``H`` falls too:

```@example start
total_energy(prob, sol.u[1]), total_energy(prob, sol.u[end])
```

These measurements cover most everyday questions:

| To measure | Use |
|:---|:---|
| the volume or kind of every cell | `sol[:volume]`, `sol[:kind]` |
| the contacts between kinds | `PottsDynamics.boundary_lengths(prob, u)`, or `contactmap(sol)` to plot them |
| the energy | `total_energy(prob, u)` |
| a sum, mean or count over cells | [`@observed`](@ref manual-observables) in the model, then `sol[:name]` or `plot(sol; idxs = :name)` |
| clusters of touching cells | `cell_graph` and `contact_components` of `PottsModels.Analysis` ([Observables](@ref manual-observables)) |
| how far cells move | `centroids`, `unwrap_track` and `mean_squared_displacement` of `PottsModels.Analysis` ([Analysis](@ref manual-analysis)) |
| anything else | `ownership(u)`, the array of cell numbers, and `cell_kinds(u)`, the kind of each cell |

## Step 6: change a parameter

`remake` changes a parameter without recompiling. Lower the dark–light energy from 11 to 8, the
mean of the dark–dark (2) and light–light (14) energies. A dark–light boundary then costs no
more than the boundaries it replaces:

```@example start
J_neutral = [0 16 16; 16 2 8; 16 8 14]      # paper: J(dark, light) = 11; here: 8
prob_neutral = remake(prob; p = [:J => J_neutral])
sol_neutral = solve(prob_neutral, SequentialCPM(); saveat = 50)
lines!(ax, sol_neutral.t, mixed_contacts.(sol_neutral.u); label = "J(dark, light) = 8")
axislegend(ax; position = :rt)
fig
```

The sorting is much weaker. Some light cells still move outwards, because the two kinds have
different energies against the medium.

## Step 7: run an ensemble

One run gives one random outcome. An `EnsembleProblem` runs many replicates, each with its own
random numbers. `output_func` keeps only what you need from each one:

```@example start
keep(sol, i) = (mixed_contacts(sol.u[end]), false)   # false: do not run it again
ensemble = EnsembleProblem(prob; output_func = keep)
results = solve(ensemble, SequentialCPM(); trajectories = 4, save_everystep = false)
results.u
```

The replicates share all the threads that Julia was started with (`julia --threads=auto`).
Replicate `i` is reproducible on its own, as `remake(prob; replica = i)`.

## Next

You have built, run, measured and changed a model.
[Tutorial 1](@ref tutorial-energies) looks at the energy in more detail: how each term shapes a cell,
and which contact energies make cells sort, mix or scatter.
