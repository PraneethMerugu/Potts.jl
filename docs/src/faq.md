# [FAQ and common errors](@id faq)

## Questions

**How do I set up a project?**
Make a folder for your work and start Julia in it with `julia --project=.`. The packages then go into
that folder's project and do not change your other work. Start Julia this way each time. In an open
session, `using Pkg; Pkg.activate("path/to/folder")` does the same.

**Which packages do I need?**
`Pkg.add(["PottsDynamics", "PottsModels", "CairoMakie"])` covers the tutorials, except for two
optional parts. The ODE solver section of [Cell ODEs](@ref tutorial-cell-odes) adds
`OrdinaryDiffEqTsit5`, and the [GPU tutorial](@ref tutorial-gpu) adds `AMDGPU` or `Metal`. To solve
[fields](@ref fields-getting-started) without cells, also add `LatticePDE` and `ModelingToolkitBase`.

| Package | What it is |
|:---|:---|
| **PottsDynamics** | the modeling language: `@potts_model`, `PottsProblem`, layouts, components |
| **CorePotts** | the solvers, solutions, ensembles, callbacks and GPU kernels; PottsDynamics re-exports it |
| **PottsModels** | published models, ready to run |
| **LatticePDE** | fields: a ModelingToolkit `PDESystem` on a lattice |
| **LatticeFields** | the grids, stencils and field solvers under the other packages |

[Plots](@ref manual-plotting) need a [Makie](https://docs.makie.org) backend. CairoMakie makes files and
works in notebooks, and GLMakie opens windows.

**Why is the first run of a session slow?**
Julia compiles code the first time it runs, and `PottsProblem` generates and compiles code for your model.
The first model of a session takes [about a minute](@ref performance-session). Later problems of the same
model, `remake` and new solves take a fraction of a second. So keep one session open while you work (the
REPL, a notebook, or VS Code). An install or an update also compiles the packages, for several minutes.

**How long is a Monte Carlo step in real time?**
One MCS (Monte Carlo step) is one copy attempt per site. Its biological duration depends on
the model, and calibration fixes it. Fields and ODEs advance by `mcs_duration` per MCS
(default 1). Set `mcs_duration` in `@sweep`.

**Are runs reproducible?**
Yes, on the same machine and thread count: the same problem, `seed` and algorithm give the same run.
The exception is `CheckerboardCPM` on more than one Julia thread or on a GPU, where the outcome depends
on the [timing of the parallel work](@ref manual-algorithms-checkerboard-time).
An ensemble gives every replicate its own reproducible stream (`replica`).
`SequentialCPM` and `CheckerboardCPM` sample the same model with different dynamics, so
their runs differ.

**Why does my cell disappear?**
A cell disappears when it loses its last site. Common causes are:

- a weak volume term (`λ` too small for the contact energies);
- a high temperature;
- a target volume of zero.

To prevent it, add `@constraint no_extinction`.

**Why do my cells stick to the edges of the lattice?**
A closed boundary has no neighbors. So a cell at the edge pays no contact energy there, and
the edge attracts it. Do one of these:

- Use a periodic boundary.
- Start the cells away from the edges.
- Surround the lattice with a `Border` of a frozen kind whose contact energies keep cells
  off it ([layouts](@ref tutorial-layouts)).

A cell that touches the obstacle swaps medium–obstacle contact for cell–obstacle contact, and saves the
same length of cell–medium contact. So it stays off when
``J(\text{cell}, \text{obstacle}) > J(\text{medium}, \text{obstacle}) + J(\text{cell}, \text{medium})``.
For example, set ``J(\text{medium}, \text{obstacle}) = 0`` and set
``J(\text{cell}, \text{obstacle})`` above ``J(\text{cell}, \text{medium})``.

**Why is `sol[:surface]` (or another built-in) an error?**
PottsDynamics tracks only the quantities that the model uses. Do one of these:

- Add a term that uses the quantity. Its strength can be a parameter set to 0.
- Compute the quantity from the saved states.

**How do I read results into a DataFrame or a CSV file?**
`sol[:volume]`, `sol[:kind]` and `sol.t` are plain vectors. Build a table from them with
DataFrames.jl, or write them to a file with DelimitedFiles.

**Can I use units?**
Yes. Declare them as metadata (`λ = 1.0, [unit = u"J"]`) and load DynamicQuantities.
PottsDynamics.jl then checks the model for dimensional consistency when it compiles the model.

## Common errors

| Message (abridged) | Cause and fix |
|:---|:---|
| `model X has no @lattice` / `has no @sweep` | add the section (an `@extend`ed model inherits them) |
| `` `a` is reserved `` | `a` and `b` are the cells of a link; rename the kind or parameter (e.g. `a₀`) |
| `` … has the name of a built-in `` | `volume`, `kind`, `target`, `mcs`, … are built in; choose another name |
| `` primes exist only for site/field variables `` | `neighbor(x)` (or `x′`) is the other side of a contact pair, for site and field variables; for a cell variable write `x[neighbor_owner]` |
| `` `volume` is not available in a drive `` | drives are in the copy scope: write `volume[new]`, `volume[old]` or `volume[owner[target]]` |
| an error naming `rand()` in an energy, drive or constraint | draw the random number in an update and store it in a variable |
| `Scattered: could not place box …` | too many boxes for the region: use fewer, smaller boxes, a smaller `gap` or a larger region |
| `layout: later layers split cell …` (warning) | an overlay cut a cell into pieces; change the layers, or pass `splits = :allow` to the cutting layer |
| `lifecycle: all N cell slots are in use; divisions are deferred` (warning) | build a new `PottsProblem` with a `capacity` above the number in the warning, which [can be too low](@ref manual-lifecycle-capacity); `remake` cannot change it |
| `SequentialCPM runs on the host` | use `CheckerboardCPM()` with a GPU backend |
| a field with huge positive and negative values | the explicit field time step is unstable: increase `substeps` in `ExplicitEuler` |
| `Constructor for type "X" was extended … refers to Makie.X` (warning) | your model's name clashes with a Makie name (`Toggle`, `Axis`, …); rename the model |
