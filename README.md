# PottsDynamics.jl

> **Development disclosure:** Substantial portions of this codebase, tests, and
> documentation were developed with generative-AI assistance and remain subject to
> maintainer review.

[![Code Style: SciML](https://img.shields.io/static/v1?label=code%20style&message=SciML&color=9558b2&labelColor=389826)](https://github.com/SciML/SciMLStyle)
[![ColPrac: Contributor's Guide on Collaborative Practices for Community Packages](https://img.shields.io/badge/ColPrac-Contributor's%20Guide-blueviolet)](https://github.com/SciML/ColPrac)

Cellular Potts models written as equations, in the style of ModelingToolkit, and solved with
SciML-style problems, solvers and solutions, on the CPU or a GPU.

```julia
using PottsDynamics, PottsModels, CairoMakie

σ0, k0 = graner_glazier_state()                      # a 64-cell aggregate of two kinds
gg = GranerGlazier(; name = :gg, lattice = size(σ0)) # Graner & Glazier (1992) cell sorting
prob = PottsProblem(gg, [ownership => σ0, kind => k0], (0, 200); seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 2)
fig, ax, plt = pottsplot(sol; index = 1)              # the first saved state
record(fig, "cell_sorting.mp4", eachindex(sol.t); framerate = 15) do i
    plt.index = i                                    # a video of the sorting
end
```

This repository holds five Julia packages:

| Package | Path | What it is |
|---|---|---|
| **PottsDynamics** | `/` | The modeling language: `@potts_model`, `PottsProblem`, layouts, components |
| **CorePotts** | `lib/CorePotts` | The numerical layer: lattices, `SequentialCPM` and `CheckerboardCPM`, solutions, ensembles, callbacks, GPU kernels |
| **PottsModels** | `lib/PottsModels` | Published models as ordinary `@potts_model` constructors, with reproductions |
| **LatticePDE** | `lib/LatticePDE` | Fields: a ModelingToolkit `PDESystem` discretized and solved on a lattice |
| **LatticeFields** | `lib/LatticeFields` | The field grids, stencils and solvers that LatticePDE and CorePotts use |

The plots (`pottsplot`, `contactmap`, `fieldplot`) are part of these packages. Load a
[Makie](https://docs.makie.org) backend, such as CairoMakie, to use them.

## Install

With Julia 1.12 or 1.13, in a folder for your work:

```bash
julia --project=.   # this folder's project, not the global environment
```

```julia
using Pkg
Pkg.add(["PottsDynamics", "PottsModels", "CairoMakie"])
Pkg.add(["LatticePDE", "ModelingToolkitBase"])   # for fields with LatticePDE on its own
```

`Pkg.add` compiles the packages for several minutes before it returns. To work on PottsDynamics.jl
itself, see [CONTRIBUTING.md](CONTRIBUTING.md).

GPU runs use a KernelAbstractions backend: load the backend package and pass its backend to
`solve`, for example `backend = ROCBackend()` with AMDGPU.jl. ROCm (AMD GPUs) is tested in CI.
Metal (Apple GPUs) is supported through Metal.jl but not tested in CI.
The [GPU tutorial](https://praneethmerugu.github.io/PottsDynamics.jl/dev/tutorials/gpu/) has the
install step and a first run.

## Documentation

The documentation covers getting started, tutorials, the modeling language, and the published
models, each built step by step from its public constructor. CI hosts it on GitHub Pages:

- [dev](https://praneethmerugu.github.io/PottsDynamics.jl/dev/): the `main` branch;
- [stable](https://praneethmerugu.github.io/PottsDynamics.jl/stable/): the last release, from
  the first registered release on.

To build it locally, run

```bash
julia --project=docs -e 'using Pkg; Pkg.instantiate()'
julia --project=docs docs/make.jl
```

and open `docs/build/index.html`.

## History

This repository replaces the earlier CorePotts.jl, MakiePotts.jl and PottsModels.jl
repositories (now archived) and the previous contents of this one. Their histories stay
reachable: the old `main` is an ancestor of this branch, and every earlier branch is kept as
an `archive/*` or `legacy/*` tag in its repository.
