# Changelog

All notable changes to PottsDynamics are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html): before 1.0, a minor release can
contain breaking changes, and this file lists them.

The other packages of the repository have their own changelogs:
[CorePotts](lib/CorePotts/CHANGELOG.md), [LatticeFields](lib/LatticeFields/CHANGELOG.md),
[LatticePDE](lib/LatticePDE/CHANGELOG.md) and [PottsModels](lib/PottsModels/CHANGELOG.md).

## [0.5.0] - Unreleased

This is the first version for Julia's General registry. The entries compare it with the
unregistered development versions `0.4.0-DEV` of the package `Potts`. The old names have no
deprecation shims. From this release on, a renamed or removed public name keeps a shim for at
least one minor release. Names marked experimental are exempt.

### Breaking

- The package `Potts` is now `PottsDynamics`, and the repository `Potts.jl` is now
  `PottsDynamics.jl`. The UUID is unchanged. `@potts_model`, `PottsProblem` and the other
  `Potts*` types keep their names (#356).
- A checkpoint saved before the package rename does not load, because the model fingerprint
  includes the package name (#356).
- The package `MakiePotts` is removed. Load a Makie backend, such as CairoMakie, to get
  `pottsplot`, `pottsboundaries`, `contactmap` and `fieldplot` from package extensions.
  `record_potts`, `record_field`, `explore_potts`, `potts_legend`, `potts_theme`,
  `pottsvolume` and the render-frame types have no replacement of the same name. Use
  `Makie.record`, `axislegend` and `Colorbar` with the plot object (#352).
- `using PottsDynamics` no longer brings in 74 low-level CorePotts names. They are public:
  write them qualified, as in `CorePotts.min_image` (#293).
- Model language names (#262, #263, #272):

  | Before | Now |
  |:-- | :-- |
  | `@relations` | `@neighborhoods` |
  | `edges(rel)` | `links(rel)` |
  | `rest(edge)` | `rest(link)` |
  | `@retire` | `@remove` |
  | `@convert` | `@convert_sites` |
  | `Pre(x, k)` | `lag(x, k)` (`Pre(x)` is unchanged) |
  | `AspherityConstraint` | `Aspherity` |
  | `Split()` in a division rule | `Halve()` |
  | the layout layer `Frame` | `Border` |
  | `principal_axis()` in `@divide` | `minor_axis()`, the default plane |

- Names outside the model language:

  | Before | Now |
  |:-- | :-- |
  | `Potts.retire` | `PottsDynamics.remove` (#263) |
  | the `PottsSystem` keyword `retirements` | `removals` (#263) |
  | `sol.stats.lifecycle.retire_unresolved` | `remove_unresolved` (#263) |
  | the `boundary_lengths` keyword `relation` | `neighborhood` (#262) |

- `@divide ... along =` takes named planes only. Write a plane given by its normal vector as
  `normal = v` (#263).
- A division gives the daughter cell a random side of the plane by default. Pass
  `side = CanonicalSide()` for the earlier fixed side (#182).
- Fields are declared as a ModelingToolkit `PDESystem`, with `@fields` or
  `PottsDynamics.couple`. The field lines of `@equations`, `@boundary` and `@bcs` are removed.
- Link and angle terms use the values of the two cells after the copy, and population folds in
  them are taken once per MCS. A link term that is not symmetric in `a` and `b` now means the
  mean of its two orders, or the chain order on a chain. Energies of such models change
  (#305).
- Contact and site terms that read a shape descriptor, such as `eccentricity[owner]`, are
  refused when the model is built (#315).
- Masked conditions under a `discretization` that is not a lattice are refused (#314).
- Initial values in a `Float32` problem are computed in `Float64` from the rounded parameter
  values, then rounded once. The last bits of an initial value can change (#313).
- KernelAbstractions 0.10 is required. The AMDGPU extension requires AMDGPU 2.13 (#316).

### Added

- An Experimental API page in the documentation. It lists every name that can change without
  deprecation, and the docstring of each one says so (#295).
- Lags in energies: `lag(x, k)` and `window_mean(x, n)` in every kind of energy term, and lags
  of `volume`, `surface` and the shape descriptors (#311).
- Random defaults of cell variables, and `position` in the defaults of site variables (#296).
- The `interfaces` energy domain, for the shared interface of two touching cells
  (experimental) (#231, #239).
- `neighbors(c)` folds over the cells that touch a cell, and `common_surface_area(a, b)`
  (experimental) (#234).
- Shape descriptors `minor_length`, `eccentricity`, `orientation` and `polar_moment`
  (experimental) (#193).
- `@on_copy` writes to the neighbors of the target site (#192).
- `per_length` normalization of contact and surface energies (#181).
- `time` in drives, constraints, `@on_copy` and the copy temperature (#285).
- Staggered `Tiling` layouts: `stagger = (s, 0)` and `partial = :wrap` (#286).
- `EnsembleBatched`, from CorePotts: an ensemble on an AMD GPU as one batch (experimental)
  (#330).
- Support for Julia 1.12, beside 1.13 (#351).

### Changed

- A full lifecycle names the `capacity` that the run needs (#282).
- Precompilation covers more of a first session, including the CPU checkerboard, `remake` and
  `EnsembleThreads` (#334).

### Fixed

- A cluster division plane can read model and site variables, as the plane of a single cell
  can (#289).
- The build-time refusals of `@on_copy` also check the index of a write (#281).
- `@on_copy` writes a site variable that is read only beside a lag, as in `w * lag(s, 2)`.
  Before, the write was missing (#351).

[0.5.0]: https://github.com/PraneethMerugu/PottsDynamics.jl/releases/tag/v0.5.0
