# Changelog

All notable changes to LatticePDE are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html): before 1.0, a minor release can
contain breaking changes, and this file lists them.

## [0.1.0] - Unreleased

This is the first version for Julia's General registry. The entries compare it with the
unregistered development versions `0.1.0-DEV`. The old names have no deprecation shims.

### Breaking

- `HEX` is public and no longer exported: write `LatticePDE.HEX` (#293).
- KernelAbstractions 0.10 is required (#316).

### Added

- `discretize` puts a ModelingToolkit `PDESystem` on a lattice and returns an `ODEProblem` or a
  `DiscreteProblem`.
- The field algorithms `ExplicitEuler`, `ExplicitMap`, `BackwardEuler`, `CrankNicolson`, `BDF2`
  and `QuasiSteady`, and the linear solvers `LatticePCG`, `LatticeGMRES` and
  `LatticeMultigrid`.
- `fieldplot`, re-exported from LatticeFields. Load a Makie backend to use it (#352).
- Support for Julia 1.12, beside 1.13 (#351).

[0.1.0]: https://github.com/PraneethMerugu/PottsDynamics.jl/releases/tag/LatticePDE-v0.1.0
