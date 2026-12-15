# Potts.jl

> **Development disclosure:** Substantial portions of this codebase, tests, and
> documentation were developed with generative-AI assistance and remain subject to
> maintainer review.

[![Code Style: SciML](https://img.shields.io/static/v1?label=code%20style&message=SciML&color=9558b2&labelColor=389826)](https://github.com/SciML/SciMLStyle)
[![ColPrac: Contributor's Guide on Collaborative Practices for Community Packages](https://img.shields.io/badge/ColPrac-Contributor's%20Guide-blueviolet)](https://github.com/SciML/ColPrac)

Cellular Potts models written as equations, in the style of ModelingToolkit, and solved with
SciML-style problems, solvers and solutions, on the CPU or a GPU.

```julia
using Potts, PottsModels, MakiePotts, CairoMakie

σ0, k0 = graner_glazier_state()                      # a 64-cell aggregate of two kinds
gg = GranerGlazier(; name = :gg, lattice = size(σ0)) # Graner & Glazier (1992) cell sorting
prob = PottsProblem(gg, [ownership => σ0, kind => k0], (0, 200); seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 2)
record_potts("cell_sorting.mp4", sol; framerate = 15) # a video of the sorting
```

This repository holds six Julia packages:

| Package | Path | What it is |
|---|---|---|
| **Potts** | `/` | The modeling language: `@potts_model`, `PottsProblem`, layouts, components |
| **CorePotts** | `lib/CorePotts` | The numerical layer: lattices, `SequentialCPM` and `CheckerboardCPM`, solutions, ensembles, callbacks, GPU kernels |
| **PottsModels** | `lib/PottsModels` | Published models as ordinary `@potts_model` constructors, with reproductions |
| **MakiePotts** | `lib/MakiePotts` | Plotting of states and solutions with Makie |
| **LatticePDE** | `lib/LatticePDE` | Fields: a ModelingToolkit `PDESystem` discretized and solved on a lattice |
| **LatticeFields** | `lib/LatticeFields` | The field grids, stencils and solvers that LatticePDE and CorePotts use |

## Install

With Julia 1.12 or 1.13, in a folder for your work:

```bash
julia --project=.   # this folder's project, not the global environment
```

```julia
using Pkg
Pkg.add(["Potts", "PottsModels", "MakiePotts", "CairoMakie"])
Pkg.add(["LatticePDE", "ModelingToolkitBase"])   # for fields with LatticePDE on its own
```

`Pkg.add` compiles the packages for several minutes before it returns. To work on Potts.jl
itself, see [CONTRIBUTING.md](CONTRIBUTING.md).

GPU runs use any KernelAbstractions backend (Metal is tested): load the backend package and
pass `backend = MetalBackend()` to `solve`.

## Documentation

Build the documentation locally:

```bash
julia --project=docs -e 'using Pkg; Pkg.instantiate()'
julia --project=docs docs/make.jl
```

and open `docs/build/index.html`. It covers getting started, tutorials, the modeling
language, and the published models, each built step by step from its public constructor.

## History

This repository replaces the earlier CorePotts.jl, MakiePotts.jl and PottsModels.jl
repositories (now archived) and the previous contents of this one. Their histories stay
reachable: the old `main` is an ancestor of this branch, and every earlier branch is kept as
an `archive/*` or `legacy/*` tag in its repository.
