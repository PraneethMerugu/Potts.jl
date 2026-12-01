---
name: Wave T3b completion
description: Wave T3b (`lp/t3b @ 561a7624`) passed full Uncovered Gate 1 (`1789`), Covered Gate 1 (`1790`, 95.2% total coverage), and Gate 2 (`1791`), wrote `TS3-final-audit.md`, and awaits user OK for D-284 + merge/push to `monorepo`.
type: project
---

Wave T3b (`lp/t3b` at `561a7624`, branched from pushed `monorepo` `3af02433`) completed all 6 locked rulings (`1A`-`6A`) and passed all CI verification gates:

- **1A (`@potts_model` consolidation):** Non-frozen `@potts_model` definitions reduced `624 -> 515` (`@structural_parameters` increased `18 -> 98`) using parametric helpers without `eval`/`quote`.
- **2A (file & setup splits):** Non-frozen non-setup test files `> 700` lines reduced to `0` across `test/` and `lib/*/test/`; domain-split `@testsetup`s expanded to `160` (`1178` non-frozen `@testitem`s).
- **3A (CI timings & telemetry):** Added warn-only per-group budgets in `.github/ci/parallel.sh` and split slow mega-items (`fields_implicit_tests.jl`, `implicit_tests.jl`, `numbers_tests.jl`, `groups_tests.jl`).
- **4A (diagnosis+remedy refusals):** Non-frozen bare `@test_throws Exception` reduced to `0` (frozen `PottsModels` retains `10`); `TS2-3` refusals assert diagnosis+remedy messages.
- **5A (AST/code-string removal):** Non-frozen `string(generated_code(...))` / `trigger_code` checks reduced to `0` (`4` `grep` hits are strictly `MacroTools.striplines`/`remove_linenums!` helpers; frozen `PottsModels` retains `7`).
- **6A (audit & gates):** Audited in `/home/praneeth/PottsEcosystem/research/test-suite/TS3-final-audit.md` (`0` modified frozen files).
  - Uncovered Gate 1 (`pueue 1789`): `exit 0`, wall `2318.16 s` (`Potts` `28 min 17 s`, `GPU` `38 min 38 s`, `PottsModels-1..3` `21m19s`/`18m38s`/`20m02s`, `LatticeFields+LatticePDE+CorePotts+MakiePotts+Multithreaded` `31m15s`: `LatticeFields` `4m25s`, `LatticePDE` `20m03s`, `CorePotts` `4m14s`, `MakiePotts` `1m10s`, `Multithreaded` `1m23s`).
  - Covered Gate 1 (`pueue 1790`): `exit 0`, wall `2862.38 s`; coverage summary (`cov_summary.md`): `Total 95.2%` (`24158/25376` across `118/133` files: `Potts 91.9%`, `CorePotts 96.8%`, `LatticeFields 96.8%`, `LatticePDE 98.2%`, `MakiePotts 94.6%`).
  - Gate 2 (`pueue 1791`): `fail=0` (`coverage_summary_clean`, `gitrunic_check` `rc1=0 rc2=0`, `manifest_diff`, `benchmark/test/*.jl`, `LatticeFields_cbounds_yes` `1701/1701`, `PottsModels_gpu` `25302 Pass / 13 Broken / 25315 Total`, `docs_make`).
