# Changelog

All notable changes to PottsModels are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html): before 1.0, a minor release can
contain breaking changes, and this file lists them.

## [0.1.0] - Unreleased

This is the first version for Julia's General registry. The entries compare it with the
unregistered development versions `0.1.0-DEV`. The old names have no deprecation shims.

### Breaking

- PottsModels depends on PottsDynamics 0.5, the new name of the package `Potts` (#356).
- `akeeb_state` has no `pp` keyword. It returns only the cells of the slab. The probability is
  now the model parameter `pp`: give `:pp => 0.3` in the operating point, or use
  `remake(prob; p = [:pp => 0.3])` (#359).
- `AkeebInvasion` draws the initial clocks from the random stream of the problem. The clocks of
  a given seed change, and their distribution does not. Read clocks, rates and the cue from
  `prob.u0` (#359).
- Renamed helpers. A `*_layout` function returns a layout, and a `*_state` function returns an
  operating point (#271):

  | Before | Now |
  |:-- | :-- |
  | `fortuna_layout` | `fortuna_state` |
  | `fortuna_lattice` | `fortuna_dims` |
  | `merks2008_sprout` | `merks2008_sprout_layout` |
  | `merks2008_denovo` | `merks2008_denovo_layout` |
  | `Analysis.components` | `Analysis.contact_components` |

### Added

- Published models as `@potts_model` constructors: `GranerGlazier`, `WortelAct`,
  `MerksVasculogenesis`, `Merks2006`, `Merks2008`, `ShearedFoam`, `AkeebInvasion`,
  `FortunaMigration`, `OpenVTGrowingMonolayer`, `OpenVTReferenceMonolayer` and `OpenVTChain`.
- `PottsModels.Analysis`, the analysis functions of the reproductions.
- Support for Julia 1.12, beside 1.13 (#351).

[0.1.0]: https://github.com/PraneethMerugu/PottsDynamics.jl/releases/tag/PottsModels-v0.1.0
