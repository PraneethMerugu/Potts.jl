# PottsDynamics.jl

PottsDynamics.jl simulates **cellular Potts models** (CPMs), also called Glazier–Graner–Hogeweg
models. You write a model as equations: the energy (the Hamiltonian) of a tissue, the
fields and ODEs inside and around cells, and the rules for growth, division and links. The
compiler derives everything else, including the energy change of every copy attempt, and
generates fast code for the CPU or a GPU.

PottsDynamics.jl follows the conventions of [SciML](https://sciml.ai) and
[ModelingToolkit](https://docs.sciml.ai/ModelingToolkit/stable/). If you have used
`ODEProblem` and `solve`, you already know the workflow. What PottsDynamics.jl takes from ModelingToolkit, and
what it does itself, is set out in [Relation to ModelingToolkit](@ref modelingtoolkit).

!!! note
    **Development disclosure:** Substantial portions of this codebase, tests, and
    documentation were developed with generative-AI assistance and remain subject to
    maintainer review.

## The workflow at a glance

| Step | SciML / ModelingToolkit | PottsDynamics.jl |
|---|---|---|
| Write a model | `@mtkmodel`, `System` | [`@potts_model`](@ref) |
| Give initial conditions | `[x => 1.0]` operating point | `[ownership => σ, kind => kinds]`, or a [layout](@ref tutorial-layouts) |
| Build a problem | `ODEProblem(sys, op, tspan)` | `PottsProblem(sys, op, (0, 1000))` |
| Choose a solver | `Tsit5()` | `SequentialCPM()` (CPU) or `CheckerboardCPM()` (CPU or GPU) |
| Solve | `solve(prob, alg)` | `solve(prob, SequentialCPM())` |
| Read results | `sol[x]`, `sol(t)` | `sol[:volume]`, `sol[:c]`, `sol.u[end]` |
| Change parameters | `remake(prob; p = [k => 2.0])` | `remake(prob; p = [:T => 5.0])` (no recompilation) |
| Many runs | `EnsembleProblem` | `EnsembleProblem` (one compiled model, independent random streams) |

Time is counted in **Monte Carlo steps** (MCS): one MCS is one copy attempt per lattice site.

## Installation

PottsDynamics.jl needs [Julia](https://julialang.org/downloads/) 1.12 or 1.13. Make a folder for
your work and start Julia in it from a terminal:

```
julia --project=.
```

`--project=.` makes the folder you are in the project of the Julia session. The packages go
into that project, not into your global environment, so they do not change other work.
Start Julia this way each time you use them. In a session that is already open,
`using Pkg; Pkg.activate("path/to/folder")` does the same. Then run:

```
using Pkg
Pkg.add(["PottsDynamics", "PottsModels", "CairoMakie"])
```

The packages:

- PottsDynamics is the modeling language.
- PottsModels holds the published models that the example below and Getting started use.
- CairoMakie draws the figures. PottsDynamics.jl plots with [Makie](https://docs.makie.org), and
  CairoMakie is the Makie backend for files and notebooks.

The [Fields](@ref fields-getting-started) section uses LatticePDE on its own. For it, also
add its packages: `Pkg.add(["LatticePDE", "ModelingToolkitBase"])`.

`Pkg.add` compiles the packages before it returns. This takes several minutes, so let it
finish. In one measurement, this step took about 10 minutes: Julia 1.13.4, a new Julia
depot, 4 compile tasks, on an AMD Ryzen AI Max+ 395. A slower computer takes longer. It
happens once, and again after an update of the packages. This time dates from when plotting
was a separate package, and has not been measured again. After the install, loading the
packages takes about 10 s in each new session (measured on 2026-12-24). The first problem of
a session also compiles its model ([Getting started](@ref getting-started) gives a time).

PottsDynamics.jl is five packages:

| Package | What it is |
|---|---|
| **PottsDynamics** | The modeling language: `@potts_model`, `PottsProblem`, layouts, components. It re-exports CorePotts. |
| **CorePotts** | The numerical layer: lattices, solvers, solutions, ensembles, callbacks, GPU kernels. |
| **PottsModels** | Published models as ordinary `@potts_model` constructors. |
| **LatticePDE** | Fields: a ModelingToolkit `PDESystem` discretized and solved on a lattice (see [Fields](@ref fields-getting-started)). |
| **LatticeFields** | The field grids, stencils and solvers that LatticePDE and CorePotts use. |

The [plots](@ref manual-plotting) are part of these packages. They need a Makie backend.

## A complete example

Two kinds of cells, dark and light, start mixed in an aggregate. Dark cells stick to each
other more strongly than light cells do, so the aggregate sorts: dark cells gather in the
middle and light cells surround them. This is the model of Graner & Glazier (1992), written
out with the paper's parameters (it is the same model as the shipped constructor
`GranerGlazier`), started from the paper's aggregate of 64 cells:

```@example home
using PottsDynamics, PottsModels, CairoMakie

@potts_model CellSorting begin
    @kinds medium dark light
    @parameters begin
        λ = 1.0                                          # area constraint strength
        V₀ = 40.0                                        # target area
        T = 10.0                                         # temperature
        J[kind, kind] = [0 16 16; 16 2 11; 16 11 14]     # contact energies
    end
    @lattice Lattice((72, 72); boundary = Periodic(), neighborhood = Moore(1))
    @neighborhoods proposal = Moore(1)                       # copy from any of the 8 neighbors
    @energy begin
        cells(dark, light) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @sweep Metropolis(; temperature = T)
end

@named sorting = CellSorting()
σ0, kinds0 = graner_glazier_state()                      # the paper's 64-cell aggregate
prob = PottsProblem(sorting, [ownership => σ0, kind => kinds0], (0, 3200); seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 50)
fig, ax, plt = pottsplot(sol; index = 1, figure = (; size = (420, 420)))
record(fig, "home_sorting.mp4", eachindex(sol.t); framerate = 12) do i
    plt.index = i
end
nothing # hide
```

```@raw html
<video src="home_sorting.mp4" controls autoplay loop muted playsinline width="420"></video>
```

The run covers 3200 MCS. The paper counts 16 copy attempts per site as one MCS, so this is
200 of the paper's MCS (the paper follows sorting to 10⁴). [Getting started](@ref
getting-started) explains every line of this example. The full run of the paper, to 10⁴
of its MCS:

```@example home
Main.paper_run("graner_glazier", "") # hide
```

## Start here

If you are new to cellular Potts models or to Julia, read these pages in order:

1. [Getting started](@ref getting-started): one complete simulation, line by line.
2. [Tutorial 1](@ref tutorial-energies): the energy, adhesion and temperature.
3. [Tutorial 2](@ref tutorial-chemotaxis): chemical fields, chemotaxis and secretion.
4. [Tutorial 3](@ref tutorial-growth): growth, division and death.
5. [Tutorial 9](@ref tutorial-tumor-3d): a 3D tumor that uses all of the above.
6. The [Workshop](@ref workshop): exercises to practice with.

Tutorials 4 to 8 stand alone. Read one when you need it: [layouts](@ref tutorial-layouts),
[cell ODEs](@ref tutorial-cell-odes), [links](@ref tutorial-links),
[parameter scans](@ref tutorial-scans) or [GPUs](@ref tutorial-gpu).

For other starting points:

- **You use CompuCell3D or Morpheus.** See the [translation tables](@ref coming-from).
- **You use ModelingToolkit.** [Relation to ModelingToolkit](@ref modelingtoolkit) says
  which parts of a model are ModelingToolkit systems and which are PottsDynamics' own.
- **You look something up.** The [Manual](@ref manual-models) has one page per part of the
  model language, and the [API](@ref api) lists every exported function.
- **You want a published model.** The [Paper models](@ref paper-status) section has one page
  per paper: it builds the model, shows a video of a full paper-scale run and compares the
  results with the paper. Its first page gives the status of every paper model.

## How fast is it?

The table gives the time of one MCS of four published models, after compilation. The CPU
column is `SequentialCPM` on one thread in `Float64`. The GPU column is `CheckerboardCPM` in
`Float32`, and includes the wait for the GPU after every MCS.

| Model | Lattice | CPU | GPU |
|---|---|---|---|
| `GranerGlazier` | 72 × 72 | 0.07 ms | 0.40 ms |
| `MerksVasculogenesis` (one field, 15 substeps) | 100 × 100 | 0.99 ms | 0.93 ms |
| `Merks2008` (one field, 15 substeps) | 202 × 202 | 4.1 ms | 0.81 ms |
| `FortunaMigration` (R = 10) | 80 × 80 × 21 | 4.4 ms | 1.5 ms |

- **Machine.** AMD Ryzen AI Max+ 395 and its integrated Radeon GPU, Julia 1.13.4.
- **Version.** Commit `7f1714d48` of December 2026. Later commits changed the solvers, and
  the table has not been measured again.
- **What to expect.** On this machine, the CPU is faster for the smallest lattice and the GPU
  for the largest two. Time your own model before you choose.
- **Other frameworks.** The table compares no other framework. The algorithms and the
  definition of one MCS differ, so such a comparison needs a study of its own.

## Citing

A paper describing PottsDynamics.jl is in preparation. Until it is out, please cite the software:

```
@software{potts_jl,
  author = {Merugu, Praneeth},
  title  = {PottsDynamics.jl: cellular Potts models as equations},
  url    = {https://github.com/PraneethMerugu/PottsDynamics.jl},
  year   = {2026}
}
```

Please also cite the papers of the models you use. The cellular Potts model itself is due
to F. Graner and J. A. Glazier, *Phys. Rev. Lett.* **69**, 2013 (1992),
doi:[10.1103/PhysRevLett.69.2013](https://doi.org/10.1103/PhysRevLett.69.2013). Each
published model's docstring and model page give its references.
