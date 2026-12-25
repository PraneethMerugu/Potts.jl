# PottsDynamics.jl

**Cellular Potts models written as equations, compiled for CPUs and GPUs.**

```@raw html
<div class="potts-hero">
  <figure>
    <video src="assets/paper_runs/graner_glazier.mp4" controls autoplay loop muted playsinline
      aria-label="Video: a mixed disk of dark and light cells sorts into domains"></video>
    <figcaption><strong>Cell sorting</strong><br>Graner &amp; Glazier (1992)<br>Frames annealed at <em>T</em> = 0, spaced logarithmically in time</figcaption>
  </figure>
  <figure>
    <video src="assets/paper_runs/merks_vasculogenesis.mp4" controls autoplay loop muted playsinline
      aria-label="Video: scattered cells elongate and connect into a network"></video>
    <figcaption><strong>Vasculogenesis</strong><br>Merks et al. (2006)</figcaption>
  </figure>
  <figure>
    <video src="assets/paper_runs/akeeb_invasion.mp4" controls autoplay loop muted playsinline
      aria-label="Video: red leader cells and green follower cells invade upward from a flat layer"></video>
    <figcaption><strong>Leader–follower invasion</strong><br>Akeeb, Marcus &amp; Jiang (2026)</figcaption>
  </figure>
</div>
```

These are our runs of the published models. The settings and deviations are on each model page:
[cell sorting](@ref model-graner-glazier), [vasculogenesis](@ref model-merks) and
[invasion](@ref model-akeeb).

You write the energy of a tissue, the chemical fields around the cells, the ODEs inside them,
and the rules for growth, division and death. PottsDynamics.jl derives the energy change of
every copy attempt and generates the simulation code. You run it with the
[SciML](https://sciml.ai) workflow: a problem, a solver, a solution.

- **New to cellular Potts models?** Start with [Getting started](@ref getting-started). It
  assumes no Julia.
- **Coming from CompuCell3D or Morpheus?** See [the same model side by side](@ref coming-from),
  then the translation tables.
- **A researcher with a model in mind?** Browse the [published models](@ref models), check them
  against [their papers](@ref paper-status), or open the [Manual](@ref manual-models).

## Quickstart

Install [Julia](https://julialang.org/downloads/) 1.12 or 1.13. Start it in a new folder with
`julia --project=.` ([why](@ref faq)), then add the packages. The first install compiles for several
minutes:

```julia
using Pkg
Pkg.add(["PottsDynamics", "PottsModels", "CairoMakie"])
```

This is the whole cell-sorting model of Graner and Glazier, with their parameters:

```@example home
using PottsDynamics, PottsModels, CairoMakie
CairoMakie.activate!(type = "png") # hide

@potts_model CellSorting begin
    @kinds medium dark light
    @parameters begin
        λ = 1.0; V₀ = 40.0; T = 10.0                   # stiffness, target volume, temperature
        J[kind, kind] = [0 16 16; 16 2 11; 16 11 14]   # contact energies
    end
    @lattice Lattice((72, 72); boundary = Periodic(), neighborhood = Moore(1))
    @neighborhoods proposal = Moore(1)
    @energy begin
        cells(dark, light) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @sweep Metropolis(; temperature = T)
end
nothing # hide
```

Give it 64 mixed cells, run it, and draw the last state:

```@example home
@named sorting = CellSorting()
σ, kinds = graner_glazier_state()    # cell of every site, kind of every cell
prob = PottsProblem(sorting, [ownership => σ, kind => kinds], (0, 3200); seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 50)
fig, ax, plt = pottsplot(sol; figure = (; size = (420, 420)))
fig
```

The dark cells stick together most, so they gather inside the light ones. From here:

| To | Write |
|:---|:---|
| change a parameter without recompiling | `remake(prob; p = [:T => 5.0])` |
| run 100 replicates | `solve(EnsembleProblem(prob), SequentialCPM(); trajectories = 100)` |
| use a GPU | build with `T = Float32`, then `solve(prob, CheckerboardCPM(); backend = ROCBackend())` ([how](@ref tutorial-gpu)) |

## Where to go next

- **Learn.** [Getting started](@ref getting-started), then four tutorials:
  [energies](@ref tutorial-energies), [fields and chemotaxis](@ref tutorial-chemotaxis),
  [growth and death](@ref tutorial-growth) and [a 3D tumor](@ref tutorial-tumor-3d). The
  [Workshop](@ref workshop) has exercises.
- **Do one thing.** Guides for [initial layouts](@ref tutorial-layouts),
  [ODEs in cells](@ref tutorial-cell-odes), [links](@ref tutorial-links),
  [parameter scans](@ref tutorial-scans) and [GPUs](@ref tutorial-gpu).
- **Look something up.** The [Manual](@ref manual-models), the [API](@ref api) and the
  [FAQ](@ref faq).
- **Judge it.** [Performance](@ref performance), [paper reproductions](@ref paper-status),
  [known issues](@ref known-issues) and the
  [relation to ModelingToolkit](@ref modelingtoolkit).

## Citing

A paper describing PottsDynamics.jl is in preparation. Until it is out, please cite the
software, and the papers of the models you use:

```
@software{potts_jl,
  author = {Merugu, Praneeth},
  title  = {PottsDynamics.jl: cellular Potts models as equations},
  url    = {https://github.com/PraneethMerugu/PottsDynamics.jl},
  year   = {2026}
}
```

The cellular Potts model is due to F. Graner and J. A. Glazier, *Phys. Rev. Lett.* **69**, 2013
(1992), doi:[10.1103/PhysRevLett.69.2013](https://doi.org/10.1103/PhysRevLett.69.2013).

## About

Substantial portions of this codebase, its tests and its documentation were developed with
generative-AI assistance and remain subject to maintainer review.
