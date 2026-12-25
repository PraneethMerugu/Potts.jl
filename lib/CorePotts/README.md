# CorePotts

> **Development disclosure:** Substantial portions of this codebase, tests, and
> documentation were developed with generative-AI assistance and remain subject to
> maintainer review.

CorePotts is the numerical layer of PottsDynamics.jl: lattices, the cellular Potts state,
`SequentialCPM` and `CheckerboardCPM`, problems, integrators, solutions, ensembles,
callbacks, checkpoints and the GPU kernels. PottsDynamics generates the functions that CorePotts
runs; models are written with PottsDynamics' `@potts_model`. PottsDynamics re-exports CorePotts.

```julia
using Pkg; Pkg.add("CorePotts")   # once: PottsDynamics alone does not make `using CorePotts` work
using CorePotts

u = CPMState(Int32[0 1; 1 2], (kind = Int32[1, 2], volume = [2, 1]))
ownership(u)   # the cell number of each site; 0 is the medium
volumes(u)     # [2, 1]
```

Documentation: the PottsDynamics.jl docs ([stable](https://praneethmerugu.github.io/PottsDynamics.jl/stable/),
[dev](https://praneethmerugu.github.io/PottsDynamics.jl/dev/)), in particular the page
[Problems, solvers and solutions](https://praneethmerugu.github.io/PottsDynamics.jl/dev/manual/problems/)
of the Manual.
