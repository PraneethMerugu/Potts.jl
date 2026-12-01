---
name: ts-phase-sciml-harness
description: "User ruling 2026-11-12: TS becomes a phase whose goal is a SciML-quality test harness"
metadata:
  node_type: memory
  type: feedback
  modified: 2026-11-14T17:14:00.000Z
---

The TS work (TS1a/TS1b currently) is to become a phase with one goal: the test harness reaches SciML quality. Told to the coordinator 2026-11-12; landed the same day as **Phase TS-H** in `research/test-suite/TS-plan-v2.md` (deliverables H1–H6, out-of-scope list, sequencing, three-PR split A/B/C). H1 and H5 wait on T1a/T1b going green; H2–H4 and H6 start once the push is out.

Target shape, costed against the tree at 9adc2be7 (2,346 testsets, ~13.5k assert sites, 121 test files with pins):

- **Group table** (declarative, SciML `test_groups.toml` shape): runner, `versions`, `num_threads`, `in_all`, `continue_on_error`; replace the `if GROUP ==` ladder. ~4–6 h, no test edits.
- **api-docs check**: `Docs.undocumented_names` measured — Potts 16, CorePotts 21 (same primitives, overlapping), LatticePDE 5, PottsModels 0, LatticeFields 0. ~26 docstrings + one test item, ~4 h. Manual half already enforced by `docs/make.jl`'s `checkdocs = :exports` (docs gate green).
- **Docs build in CI** (~0.5 h, +8 min; today it is a local gate only).
- **Coverage in CI** on the existing run (`--code-coverage=@` + summarize), not a second run: ~4 h, +10–20 % wall.
- **Declared `-t` per group**: ~2 h; turns P6.0ai from a discovery into a declared lane.
- **Version lane**: `compat` is `julia = "1.12"`, installed channels are 1.12.6 and 1.13.3 (LTS is out of range, `pre` not installed). Second lane costs ~1 day and +35 min/push for `Potts` + `PottsModels` only, +60 min for everything; full matrix ≈ 2 h push-to-green on 12 cores. This is the only item that would have caught the 1.12→1.13 pin drift on the first run.

Not in scope, deliberately:
- OS matrix — impossible, no Mac compute, one Linux/ROCm PC.
- `Downstream` group against released dependents — no tag/released consumer yet; the `CorePotts → LatticeFields → LatticePDE → Potts` chain already is the downstream, and MakiePotts has `downstream_fixture.jl`.
- `SciMLTesting.activate_group_env` — it wants `test/<Group>/Project.toml`; we have one workspace project per package (`[workspace]` + `[sources]` path deps). Borrow the QA aggregator shape only; do not undo the workspace.
- ReTestItems: keep, it is finer isolation than upstream's `SafeTestsets`.

Harness quality does not substitute for content doctrine: pin removal is separate and already ruled ([[pins-deleted-now]]). Order matters: retire pins before declaring `num_threads`, or P6.0ai's 19 sites block every push.

## Phase TS-H PR A landed findings (2026-11-14, `lp/tsh` at `eaefe6a1`, `D-281`)
- **`juliaup` channels**: `+1.12` is not an installed selector on this host (`+1.12.6` and `1.13.3` are); `compat-1.12.yml` selects `+1.12` with fallback to `+1.12.6`.
- **`JuliaFormatter` `2.14.0` audit**: 595/644 `.jl` files differ from `.JuliaFormatter.toml`; do not add a gating repo-wide formatter step in CI (`CONTRIBUTING.md` documents per-file formatting).
- **`docs/make.jl`**: keep `Potts.LatticeFields` out of `modules = [...]` because internal compiler docstrings contain `@ref`s to non-public structs; `Potts.LatticePDE` and `Potts.Fields.{t,x,y,z}` pass `checkdocs = :exports` + `doctest = true`.
- **Coverage (`--code-coverage=@$ROOT`)**: `GROUP=Potts` (`POTTS_TEST_WORKERS=4`) wall went `1131.63s -> 1593.38s` (`+40.8%`), `Total 91.9% (21585/23498)`. Exclude `PottsModels` (>9000 s) and `GPU`, and clean `.cov` in `src`, `ext`, `lib`, and `test`.
- **`test/runtests.jl` world age on 1.13**: `include("shared/device_select.jl")` must stay at top level, not inside `run_gpu_group()`.
- **`H5` (`num_threads` execution)**: wait until after `TS-2` pin removal (`compat-1.12.yml` scoped to `Potts` + `PottsModels`).

Related: [[pins-deleted-now]], [[ordinary-tests-over-parity]], [[ci-push-cadence]], [[julia-release-channel]]
