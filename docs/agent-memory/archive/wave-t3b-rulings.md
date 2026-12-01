---
name: wave-t3b-rulings
description: User rulings from /grill-me on Wave T3B (TS2-8 without eval factories, >700-line & monolithic setup splits, uncovered baseline + per-group warn telemetry, SciML two-tier @test_throws, TS-H 4.4 + drop src grep in wlite, TS3-final-audit.md)
type: decision
---

User rulings locked via `/grill-me on Wave T3B` (2026-11-15, on `monorepo` `3af02433`):

- **1 A (`TS2-8` compile hygiene)**: Consolidate shared multi-variant `@potts_model` families using `@structural_parameters`, runtime `remake`/solver kwargs, and plain helper builders (targeting ~150-250 fewer generated model types across `fields_testsetup.jl`, `couple_testsetup.jl`, `implicit_testsetup.jl`, `solvers_tests.jl`, `initialization_tests.jl`, `audit_tests.jl`, `symbolic_tests.jl`). Strictly **no** `eval`/`quote` model factories; keep minimal syntax/compile-error models literal.
- **2 A (File & setup splits, `TS-H §4.8`)**: Split non-frozen `*_tests.jl` files `> 700` lines into cohesive ~250-550 line single-topic files (`symbolic_tests.jl`, `fields_tests.jl`, `implicit_tests.jl`, `silent_tests.jl`, `solvers_tests.jl`, `layouts_tests.jl`, `test/gpu_tests.jl`, `CorePotts/test/gpu_tests.jl`, `audit_tests.jl`, `wlite_tests.jl`, `mtk_native_tests.jl`), and also split monolithic `@testsetup` files (`fields_testsetup.jl`, `couple_testsetup.jl`) by domain so `ReTestItems` workers avoid compiling unused models.
- **3 A (`TS3-2` uncovered baseline & warn-only telemetry)**:
  1. Run one uncovered baseline (`POTTS_CI_COVERAGE=0`) of `.github/ci/parallel.sh` on `3af02433` first.
  2. Upgrade `.github/ci/parallel.sh` to time and report each group individually (`LatticeFields`, `LatticePDE`, `CorePotts`, `MakiePotts`, `Multithreaded`, `Potts`, `PottsModels-1..3`, `GPU`) with GitHub Actions `::warning::` notices against `<= 30 / 20 / 20 / 5 min` targets (warn-only, never fail CI).
  3. Split heavyweight mega-items (`R2-M1`, `device lifecycle planner on the CPU backend`, `generated Graner-Glazier against the exact oracle`, `F4-02`, `TS1-1`) across workers without weakening coverage or tolerances.
- **4 A (`TS2-3` SciML two-tier refusal audit & `@test_throws`)**:
  - Eliminate all `15` bare `@test_throws Exception` catch-alls.
  - Audit user-reachable boundary `throw`/`error`/`@assert` paths across `Potts`, `CorePotts`, `LatticeFields`, `LatticePDE`, and `MakiePotts` `src/` for `diagnosis + remedy` messages (minimal targeted fixes only where user-facing errors lack diagnosis/remedy); add tests for untested public refusals; upgrade diagnostic `@test_throws` calls to verify specific exception type and `@test_throws ["diagnosis", "remedy"]` substrings (matching `ModelingToolkitBase`), while leaving clean typed structural contracts (`DimensionMismatch`, `BoundsError`, single-reason `ArgumentError`) free of brittle wording assertions (matching `SciMLBase`/`OrdinaryDiffEqCore`).
- **5 A (`TS-H §4.4` codegen & `wlite` `src/` grep)**: Replace the `7` non-frozen `string(generated_code(...))` / `remove_linenums!` checks with compiled/metadata properties (`@inferred`, `@allocated == 0`, `lc.rules`, `fingerprint`) or structural stripped-`Expr` equality where compiler lowering equivalence is tested (`mtk_native_tests.jl`, `p60ah_tie_code`), AND replace the `src/` regex grep in `test/wlite_tests.jl` with a runtime behavioral negative control (`PottsSystem` carrying user names `inner`, `part`, `fields` proving `Potts.getfield` isolation without `readdir(src)`).
- **6 A (`TS3-4` final audit)**: Write `research/test-suite/TS3-final-audit.md` scoring all 8 `TS-plan` criteria across all 6 packages (before/after `TS0 -> T3b` metrics + remaining untouched frozen `PottsModels` items), verify full uncovered + covered Gate 1 & Gate 2, and record `D-284` upon merge OK.
