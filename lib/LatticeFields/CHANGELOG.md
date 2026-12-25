# Changelog

All notable changes to LatticeFields are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html): before 1.0, a minor release can
contain breaking changes, and this file lists them.

## [0.1.0] - Unreleased

This is the first version for Julia's General registry. The entries compare it with the
unregistered development versions `0.1.0-DEV`. The old names have no deprecation shims.

### Breaking

- KernelAbstractions 0.10 is required. The GPU extensions require AMDGPU 2.13, CUDA 6.5 or
  Metal 1.12.1. The CUDA and Metal versions are not tested (#316).

### Added

- The field compiler under LatticePDE: field programs lowered to KernelAbstractions kernels,
  fused into launches, and stepped by explicit, implicit and steady solvers.
- Linear solvers for the implicit steps: `LatticePCG`, `LatticeGMRES` and `LatticeMultigrid`.
- `LatticeFieldsMakieExt`, a package extension with the plot `fieldplot`. It loads with a Makie
  backend and replaces the field plots of the package `MakiePotts` (#352).

### Fixed

- The CUDA extension sets a limit for the size of a launch's kernel arguments (#284).

[0.1.0]: https://github.com/PraneethMerugu/PottsDynamics.jl/releases/tag/LatticeFields-v0.1.0
