# LatticeFields

> **Development disclosure:** Substantial portions of this codebase, tests, and
> documentation were developed with generative-AI assistance and remain subject to
> maintainer review.

LatticeFields is the field compiler under LatticePDE. It lowers lattice field programs to
KernelAbstractions kernels, fuses them into launches, and steps them with explicit and
implicit field solvers, multigrid and Krylov linear solvers, and Newton iterations. Its
names are public but not exported: most users reach it through LatticePDE, which re-exports
the field algorithms and the linear solvers.

```julia
using ModelingToolkitBase, LatticePDE
using ModelingToolkitBase: t_nounits as t, D_nounits as D

@parameters x y Dc = 50.0 k = 1.0
@variables c(..)
dom = lattice_domain(t, (x, y), (64, 64); tspan = (0.0, 2.0))
@named stiff = PDESystem(D(c(t, x, y)) ~ Dc * laplacian(c(t, x, y)) - k * c(t, x, y),
    [c(0, x, y) ~ 1.0], dom, [t, x, y], [c(t, x, y)], [Dc, k])
prob = discretize(stiff, LatticeDiscretization(Grid((64, 64))))

# BackwardEuler and LatticePCG are LatticeFields objects
sol = solve(prob, BackwardEuler(; linsolve = LatticePCG()); dt = 0.5)
```

Documentation: the PottsDynamics.jl docs ([stable](https://praneethmerugu.github.io/PottsDynamics.jl/stable/),
[dev](https://praneethmerugu.github.io/PottsDynamics.jl/dev/)). In the "Fields (LatticePDE)"
section, see the
[Developer reference](https://praneethmerugu.github.io/PottsDynamics.jl/dev/fields/developer/)
page, and
[How it works](https://praneethmerugu.github.io/PottsDynamics.jl/dev/fields/how_it_works/)
for the pipeline.
