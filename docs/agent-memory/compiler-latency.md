# Compiler, Latency & Test-Harness Architecture

Compilation, runtime overhead, `ReTestItems`, and QA rules across Julia `1.13+`.

## 1. Julia 1.13+ & Compilation Hygiene (`D-277`–`D-284`)

- **Julia release channel (`1.13+`):** Workspace targets `julia = "1.12 - 1.13"` on the `release` juliaup channel (`1.13.3+`). Minor bumps invalidate `~/.julia` caches; never interleave Julia versions in one run.
- **Julia 1.13 semantics gotchas:**
  - `JuliaSyntax` 1.13 replaced `K"MacroName"` with `macro_name` around `Identifier`; resolve kinds at runtime (`_js_kind`, `D-277`).
  - Top-level `if/else` in Julia 1.13 fails to shadow `Base.skip` (`D-279`); wrap module/file stubs in `let` and avoid `skip` as a variable name.
- **Host setup & closure elimination (`D-280`):** Use `Base.@nospecializeinfer` on host setup/compile paths where appropriate, and keep generated code closure-free (`drop_expr` on all RGFs).
- **Model compile hygiene (`Wave T3b`, `TS2-8`):** Consolidate shared test-model families using `@structural_parameters`, runtime `remake`/solver kwargs, and plain helper builders. **Strictly no `eval`/`quote` model factories**; keep minimal syntax/compile-error test models literal.

## 2. Kernel Launch & Fusion (`D-101`, `D-315`, `D-335`, `field-ir-experiments`)

- **Fusion rule (`D-335`):** `LatticeFields` fuses stencil kernels whenever fusion is legal; the tuned fusion cost model is deleted. Optimal fusion cap on gfx1151 is `≤ 32` DRAM streams (`K ≤ 16` in 2D, `K ≤ 8` in 3D); `64` streams drop η from ~0.83 to 0.63.
- **Quiet MCS zero host wait (`D-101`, `D-179`, `D-365`):** Quiet MCSes do zero device syncs and zero host transfers (`CorePotts._device_wait` spins without allocating on ROCm, `D-179`). Coupled steady groups may wait once per dot product (`D-315`).
- **Measured floor on ROCm (gfx1151):** ~`3.5–6.3 µs` per launch on KA 0.9; **`1.8–2.6 µs`** on KA 0.10.0 / `lp/ka010`.

## 3. ReTestItems & Test-Suite Discipline (`D-281`–`D-298`, `D-336`)

- **One test runner (`D-336`):** `test/runner/PottsTestRunner.jl` drives all packages via `GROUP`, `POTTS_GPU`, `POTTS_TEST_WORKERS`, `POTTS_TEST_NAME` / `ARGS[1]`, and warm REPL `test/runner/session.jl`.
- **Serialization boundary (`retestitems-worker-payload`):** `ReTestItems` serializes `test_end_expr` and `@testitem` payloads into worker `Main` processes. Never interpolate coordinator-module functions into `test_end_expr` (causes `ECONNRESET`); keep literal code only.
- **`Main` namespace isolation (`D-278`, `D-283`):** Each `@testitem` runs in an isolated module; put item-local `@potts_model` definitions inside `@testitem` or `@testsetup`. Shared helpers across setups live in process-wide singletons (`Main.PottsDevices`, `Main.PottsStats`, `D-283`) to avoid cross-setup binding collisions.
- **File & setup size (`Wave T3b`):** Keep non-frozen `*_tests.jl` files `≤ 700` lines (split cohesively) and split `@testsetup`s by domain so workers don't compile unused models.
- **Statistical checks (`Wave T3a`, `H5`):** Use two-sample Welch TOST (`α ≤ 1e-3`, `power = 0.9`) with empirical variance sizing for non-frozen statistical tests; `[Multithreaded]` stays in isolated `-t 4` subprocesses (`TS1-4`).
- **CI checks (`D-298`, CI plan PR 3):** Runic formatting (`.github/ci/runic`); the CPU suites on GitHub-hosted runners (`pr-tests.yml` on PRs, the affected jobs; `ci-cpu.yml` on `main`, all 21 jobs with coverage), including `ExplicitImports`, `JET` (where configured), extension-piracy/export/compat checks and `--check-bounds=yes` on `LatticeFields` and `CorePotts` (weekly on `PottsDynamics`); the ROCm GPU group in `ci.yml` on `rocm-pc`; and `determinism-nightly.yml` (`tools/fingerprint_compare.jl`).
- **Workspace Manifest trap (`potts-workflow-pitfalls`):** One gitignored root `Manifest.toml`. After merging any dependency change (even stdlibs), run `julia --project=test -e 'using Pkg; Pkg.resolve()'` in main and in `ab-base` before suites/A/Bs. Use `JULIA_PKG_GC_AUTO=false` for any scratch env so Pkg GC doesn't strip `~/.julia`.
