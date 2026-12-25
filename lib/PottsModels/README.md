# PottsModels

> **Development disclosure:** Substantial portions of this codebase, tests, and
> documentation were developed with generative-AI assistance and remain subject to
> maintainer review.

PottsModels holds published cellular Potts models as ordinary `@potts_model` constructors,
with their initial states, analysis functions (`PottsModels.Analysis`) and reproductions of
the papers' figures.

```julia
using PottsDynamics, PottsModels

σ0, k0 = graner_glazier_state()                      # a 64-cell aggregate of two kinds
gg = GranerGlazier(; name = :gg, lattice = size(σ0)) # Graner & Glazier (1992) cell sorting
prob = PottsProblem(gg, [ownership => σ0, kind => k0], (0, 200); seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 2)
```

Documentation: the "Paper models" section of the PottsDynamics.jl docs
([stable](https://praneethmerugu.github.io/PottsDynamics.jl/stable/),
[dev](https://praneethmerugu.github.io/PottsDynamics.jl/dev/)), one page per model, starting at
[Paper models: status](https://praneethmerugu.github.io/PottsDynamics.jl/dev/status/).
