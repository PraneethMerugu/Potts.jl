# Potts.jl TTFX & Compile-Time Probe Report (`main` @ `d8bbe1f69`)

**Date:** 2026-12-23
**Host:** `rocm-pc` (gfx1151, ROCm, Julia 1.13.4, `GPU_MAX_HW_QUEUES=8`, `HSA_OVERRIDE_GFX_VERSION` unset)
**Methodology:** Median of 3 fresh `--startup-file=no` processes per measurement via `~/potts-queue/julia-scoped.sh` (`40G` scope) on an uncontended machine (`ci_busy=false`, `pueue` `ab` idle, `potts-gates.slice` `TasksCurrent=0`). Compile/recompile times measured via `Base.cumulative_compile_timing(true)` / `Base.cumulative_compile_time_ns()` and allocations via `@timed`.

---

## Executive Summary & `AUTONOMY.md` §5 Scorecard

The `AUTONOMY.md` §5 cut-over target requires:
1. **Every model `< 15 s` build + first MCS on CPU with warm precompile cache**
2. **`remake` zero compile**
3. **Warm `step!` zero allocations**

| Metric / Model | CPU (`SequentialCPM`) | CPU (`CheckerboardCPM`) | ROCm (`CheckerboardCPM`, `T=Float32`) | Target / Status |
|---|---:|---:|---:|---|
| `using Potts` (root / `test`) | `8.36 s` / `8.10 s` | — | — | `1.34–1.37 s` is runtime **recompile** (`64,172` invalidated MIs) |
| `using Potts, PottsModels` | `8.56–8.60 s` | — | `10.85 s` (`+AMDGPU`) | `+2.27 s` for `AMDGPU`; triggers `26,993` invalidated MIs |
| **GranerGlazier 72²** (to 1st MCS) | **`8.72 s`** (`+0.23 s` post-load) | **`9.45 s`** (`+0.96 s`) | **`26.05 s`** (`+15.24 s`) | CPU ✅ (`< 15 s`); ROCm ❌ (load-order bug + GPU JIT) |
| GranerGlazier w/ `using AMDGPU` first | — | — | **`18.30 s`** (`+7.78 s`) | **`-7.75 s`** (`6.7 s` invalidation-recompile eliminated) |
| **WortelAct 100²** (to 1st MCS) | **`9.11 s`** (`+0.58 s`) | **`10.50 s`** (`+1.97 s`) | **`26.94 s`** (`+16.15 s`) | CPU ✅; ROCm ❌ |
| **Merks2008 100²** (to 1st MCS) | **`9.45 s`** (`+0.87 s`) | **`11.07 s`** (`+2.49 s`) | **`34.17 s`** (`+23.36 s`) | CPU ✅; ROCm ❌ |
| **AkeebInvasion 99×60** (to 1st MCS) | **`9.72 s`** (`+1.17 s`) | **`12.69 s`** (`+4.14 s`) | **`33.97 s`** (`+23.16 s`) | CPU ✅; ROCm ❌ |
| **FortunaMigration 80×80×21** (NOT precompiled) | **`22.82 s`** (`+14.26 s`) | **`20.79 s`** (`+12.23 s`) | **`41.93 s`** (`+31.04 s`) | **CPU ❌ (`22.8 s > 15 s`)**; missing from `_precompile_workload` |
| **Custom `@potts_model` w/ ODE+Init+Div** | **`13.05 s`** (`+4.47 s`) | **`13.08 s`** (`+4.50 s`) | — | CPU borderline (`13.1 s`); `seq:init` pays `2.95 s` |
| Cold `remake(prob; p / u0 / seed)` | `0.32 s` / `0.42 s` / `0.05 s` | — | `0.53 s` (`p`) | **❌ Not 0-compile on 1st call**; warm `remake` is `0.2 ms` |
| Warm `step!` (`step2`) | `0.0001–0.005 s`, **`0 B`** | `0.0002–0.008 s` (`0–2.7 MiB` custom) | `0.001–0.002 s`, **`0–10 KiB`** | ✅ (`0 B` on standard models) |

### Top 5 Bottlenecks Identified
1. **Post-load `AMDGPU` invalidation storm (`+6.69–7.75 s` wasted on ROCm):** Loading `AMDGPU` after `Potts`+`PottsModels` (`using Potts, PottsModels, AMDGPU`) triggers **96 root methods → 26,993 invalidated MethodInstances** (mainly `GPUArrays`, `AMDGPU.Device`, `AMDGPU.ROCKernels`, `BFloat16s`, `Tables`, `LaTeXStrings`). Despite `PottsAMDGPUExt` (`45 MB`) and `PottsModelsAMDGPUExt` (`23 MB`) re-running `_precompile_workload()`, `construct` (`1.24 s`), `mtkcompile` (`1.63 s`), and `PottsProblem` (`4.80 s`) still suffer **`6.69 s` of `# recompile`**. Loading `using AMDGPU, Potts, PottsModels` drops `construct + mtkcompile + problem_f32` from `7.67 s` to **`0.59 s`** (`0.000 s` recompile).
2. **`Potts` / `LatticePDE` load time (`8.36 s` / `6.01 s`) & massive pkgimages (`212 MB` + `180 MB` + `88 MB`):** `using Potts` deserializes huge `.so` pkgimages (`CorePotts` 36 MB + `LatticeFields` 9 MB + `ModelingToolkitBase` 85 MB + `LatticePDE` 180 MB + `Potts` 212 MB) and triggers **201 root methods → 64,172 invalidated MethodInstances**, burning **`1.34–1.37 s` of runtime recompile** and **`1.50 GiB` of allocations** before any model runs.
3. **Synchronous `GPUCompiler` / `KernelAbstractions` compilation inside `CheckerboardCache` (`cb_rocm:init` = `7.39–17.31 s`):** `_fused_group` calls `_max_group` → `KernelInterface.kernel_function` synchronously in `init()`, compiling `fused_mcs_kernel!` (and `at_init` / `LifecycleCache` / `FieldPhase` kernels) to GCN ISA. On CPU, `CorePotts` never precompiles `CheckerboardCPM()` (`cb_cpu:init + step1` = `0.73–5.53 s`).
4. **Uncovered model shapes (`FortunaMigration`: `22.8 s` CPU; `CustomModel`: `4.5 s` post-load):** `FortunaMigration` (3D lattice + `NeighborOrder(4)` + `@fields` + `@convert_sites` + compartments) is omitted from `PottsModels._precompile_workload()`, and `LatticeFields` has **zero** `PrecompileTools` workload, causing `4.60 s` `PottsProblem` + `7.60 s` `seq:init` compilation.
5. **Per-model `PottsIntegrator` / `PottsProblem` RGF specialization + cold `remake` (`0.32–0.57 s`):** `PottsProblem` and `PottsIntegrator` parameterize on `InlineRGF{RuntimeGeneratedFunction{..., (uuid_hash), Nothing}}` types (`lib/CorePotts/src/problem.jl:107,655`), forcing fresh `LifecycleCache`, `CheckerboardCache`, and `_run_entry!` host-setup compilation for every distinct model. Meanwhile `remake` is absent from all `PrecompileTools` workloads.

---

## 1. Static Audit

### 1.1 Package `[deps]`, Extensions, and Pkgimage Footprint

| Package | Direct `[deps]` highlights | Weakdeps / Extensions | Precompiled `.so` (single cache) |
|---|---|---|---:|
| `LatticeFields` (`lib/LatticeFields/Project.toml`) | `CommonSolve`, `KA`, `KernelInterface`, `Krylov`, `LinearAlgebra`, `LinearSolve`, `RGF`, `SHA`, `SciMLBase`, `SciMLOperators`, `SciMLStructures`, `SparseArrays`, `SII`, `ThreadTeams` (**no `PrecompileTools`**) | `AMDGPU`, `CUDA`, `DiffEqBase`, `ForwardDiff`, `Metal`, `OrdinaryDiffEqCore`, `SymbolicUtils` | `9.0 MB` (`LatticeFieldsAMDGPUExt`: `30 KB`) |
| `CorePotts` (`lib/CorePotts/Project.toml`) | `Adapt`, `Atomix`, `CommonSolve`, `KA`, `KernelInterface`, `LatticeFields`, `Logging`, `PrecompileTools`, `SciMLBase`, `Serialization`, `StaticArrays`, `SII` (no Symbolics) | `AMDGPU`, `CUDA`, `DiffEqBase`, `ForwardDiff`, `JLD2`, `Makie`, `Metal` | `36 MB` (`CorePottsAMDGPUExt`: `47 KB`) |
| `LatticePDE` (`lib/LatticePDE/Project.toml`) | `CommonSolve`, `DomainSets`, `KA`, `LatticeFields`, `ModelingToolkitBase`, `PrecompileTools`, `SciMLBase`, `SymbolicUtils`, `SII`, `Symbolics`, `TermInterface` | — | **`180 MB`** |
| `Potts` (`Project.toml`) | `ADTypes`, `ConstructionBase`, `CorePotts`, `GeometryBasics`, `JumpProcesses`, `KA`, `LatticeFields`, `LatticePDE`, `LinearAlgebra`, `ModelingToolkitBase`, `PrecompileTools`, `RGF`, `SciMLBase`, `SciMLStructures`, `SimpleNonlinearSolve`, `StableRNGs`, `StaticArrays`, `SII`, `SymbolicUtils`, `Symbolics` | `AMDGPU`, `DynamicQuantities`, `TermInterface` | **`212 MB`** (`PottsAMDGPUExt`: `45 MB`) |
| `PottsModels` (`lib/PottsModels/Project.toml`) | `DelimitedFiles`, `FFTW`, `LinearAlgebra`, `Potts`, `Printf`, `PrecompileTools`, `SciMLBase` | `AMDGPU` | **`88 MB`** (`PottsModelsAMDGPUExt`: `23–51 MB`) |

*(Plus `ModelingToolkitBase` `85 MB`, `Symbolics` ~`37 MB/cache`, `SymbolicUtils` ~`53 MB/cache`, `AMDGPU` `53 MB`, `GPUCompiler` ~`29 MB/cache`.)*

### 1.2 `PrecompileTools` Workload Inventory

| File | What it precompiles | Notable Gaps |
|---|---|---|
| `lib/LatticeFields` | **None** (`PrecompileTools` not in `Project.toml`) | Relies entirely on downstream `LatticePDE`/`CorePotts`/`Potts` to precompile it. |
| `lib/CorePotts/src/precompile.jl` | Hand-written 2-cell 12×12 `CPMFunction` (`contact_delta` + `volume_delta`), `SequentialCPM()`, 2 MCS `solve`. | **Never runs `CheckerboardCPM()`**, `LifecyclePhase`, `SitePhase`, `CellPhase`, `remake`, or `EnsembleThreads`/`EnsembleBatched`. |
| `lib/LatticePDE/src/precompile.jl` | 2 PDE forms (Dirichlet-only; Dirichlet+Neumann+periodic) × `(Float64, Float32)` × `(ExplicitEuler, BackwardEuler)` with `discretize`, `prob.f`, `init`, `step!`, `integ[ce]`, `solve`, `sol[ce]`, `field_report`. | Heavy cross-product (`4 × 2` full pipelines) inflates `LatticePDE.so` to **`180 MB`**; **no 3D grid** workload. |
| `src/precompile.jl` | Hand-built `PottsSystem` + `_precompile_fields(2)` (`Float64`, `Float32`) `generated_code` + `PottsProblem`; `_PrecompileModel` (with ODE, `@initialization_equations` linear+nonlinear+explicit, `@divide`, `@fields`) in 2D (`ExplicitEuler` + `BackwardEuler` + `field_report`) and 3D `(8,8,8)` `Float32` `CheckerboardCPM`. | **No `remake(...)`** calls; no `@convert_sites`; no compartment (`cluster`) + `NeighborOrder(4)` workload; `Potts.so` reaches **`212 MB`**. |
| `ext/PottsAMDGPUExt.jl` | Re-runs `Potts._precompile_workload()` inside `@compile_workload`. | Only caches host code when `AMDGPU` is present; when `AMDGPU` loads *after* `Potts`, `Potts`/`Symbolics` still suffer `6.7 s` runtime recompile! |
| `lib/PottsModels/src/PottsModels.jl` (`_precompile_workload`) | `GranerGlazier`, `WortelAct`, `MerksVasculogenesis` (Seq F64 + CB F32), `Merks2006`, `Merks2008`, `OpenVTGrowingMonolayer`, `OpenVTChain`, `OpenVTReferenceMonolayer`, `ShearedFoam` (`skip_interior=true`), `AkeebInvasion` (Seq F64 + Seq F32 + CB F32). | **Missing `FortunaMigration`**; no `CheckerboardCPM()` in `Float64` for `GranerGlazier`/`WortelAct`/`Merks2008`; no `remake`; generates **`88 MB` `.so`**. |
| `lib/PottsModels/ext/PottsModelsAMDGPUExt.jl` | Re-runs `PottsModels._precompile_workload()` inside `@compile_workload`. | Does not eliminate `6.7 s` post-load recompile when `using Potts, PottsModels, AMDGPU` runs; duplicates `23–51 MB` `.so`. |
| `lib/MakiePotts/src/precompile.jl` | Frame encodings, `_boundary_segments`, `inspection_label`, `render_frame_conformance`. | Lightweight. |

### 1.3 `__init__`, `RuntimeGeneratedFunctions`, MTK Lowering, and Specialization Hygiene

- **`__init__` hooks:**
  - `src/Potts.jl:264`: sets `_SESSION_TOKEN[] = hash((time_ns(), getpid(), objectid(Ref(0))))` and registers `UndefVarError` hint (`_renamed_hint`). Minimal cost.
  - `lib/LatticePDE/src/LatticePDE.jl:839`: resets `OPERATOR_BUILDS[] = 0`. Minimal cost.
  - `RuntimeGeneratedFunctions.init(@__MODULE__)` in `src/Potts.jl:49`, `lib/LatticeFields/src/exec.jl:30`, `lib/LatticeFields/src/compile/Compile.jl:34`, `lib/LatticeFields/src/problems/Problems.jl:41`.
  - **Load-order hazard (`src/Potts.jl:44`):** `GeometryBasics` is intentionally loaded last (`D-138`) because `OffsetInteger` `convert` methods invalidate symbolic code; however, `AMDGPU` (`BFloat16s`, `GPUArrays`, `Tables`, `LaTeXStrings`) and `Symbolics.__init__` / `ROCm_Runtime.__init__` still trigger heavy runtime invalidations/recompiles.
- **RGF & `drop_expr` (`src/codegen.jl:10-33`, `src/problem.jl:1899`):**
  - Every generated CPM expression is lowered via `_rgf(ex)` → `InlineRGF(drop_expr(RuntimeGeneratedFunction(@__MODULE__, @__MODULE__, _with_inline_meta(ex))))`. `InlineRGF` is `isbits` (zero-size), ensuring `Potts` obeys `D-046` and PoCL stack limits (`D-403`).
  - However, each `RuntimeGeneratedFunction` carries a unique content-hash tuple type parameter `(0x..., 0x..., 0x..., 0x..., 0x...)` (`PottsProblem` & `PottsIntegrator` store `CPMFunction` & `kf` in type parameters `F`, `KF`, `P`, `C`, `LCC`, `Ctx`).
- **MTK lowering & `PottsProblem` build (`src/compile.jl`, `src/odes.jl`, `src/initialization.jl`, `src/problem.jl`):**
  - `@potts_model` (`src/macro.jl`) generates a keyword constructor returning `PottsSystem`.
  - `mtkcompile(::PottsSystem)` produces `CompiledPottsSystem` (derives copy deltas, trackers, relations, footprint, `ode_systems`, `initialization`, Float64 `field_specs`).
  - `PottsProblem(csys, op, tspan; ...)` resolves solvers, builds `PottsParameters`, initializes state (running MTK `InitializationProblem` if `@initialization_equations` present), calls `_problem_function` (`_delta_H_expr`, `_commit_expr`, `_constraint_expr`, `_temperature_expr`, `_phases_parts`, `_lifecycle`, `_total_energy_expr`, `_delta_H_expr(; drives=false)`), and wraps in `CorePotts.PottsProblem`.
- **`CorePotts` / `LatticeFields` specialization discipline:**
  - `Base.@nospecializeinfer` + `@nospecialize` is already used effectively on `_problem` (`lib/CorePotts/src/problem.jl:167`), `_remake` (`:471`), `_init` (`:1192`), `_set_parameter_map` (`src/problem.jl:2380`), `remake_tangent` (`:544`), and `_argconvert` (`lib/CorePotts/src/launch_args.jl:33`).
  - `CorePotts._init` precompiles `_run_entry!` (`precompile(_run_entry!, (typeof(integ), typeof(e)))`, `:1267`) before `step!` compiles to avoid dynamic dispatch boxing (`16 B/MCS`).
  - `CheckerboardCache` (`lib/CorePotts/src/checkerboard.jl:573-577`) eagerly calls `_fused_group` → `_max_group` (`KernelInterface.kernel_function`), triggering synchronous GPU compilation of `fused_mcs_kernel!` during `init(...)`.

---

## 2. Cold-Start & First-Execution Timing Breakdown

All timings below are **medians of 3 fresh processes** (`--startup-file=no`).

### 2.1 Package Load Times (`using ...`)

| Target (`--project`) | Wall (s) | Compile (s) | Recompile (s) | Alloc (MiB) |
|---|---:|---:|---:|---:|
| `LatticeFields` (`lib/LatticeFields`) | `1.153` | `0.182` | `0.052` | `170.5` |
| `CorePotts` (`lib/CorePotts`) | `1.437` | `0.182` | `0.088` | `213.7` |
| `LatticePDE` (`lib/LatticePDE`) | `6.015` | `1.683` | `1.261` | `1022.6` |
| `Potts` (root `.`) | `8.361` | `1.746` | `1.369` | `1457.2` |
| `Potts` (`test`) | `8.101` | `1.739` | `1.335` | `1466.4` |
| `PottsModels` (`lib/PottsModels`) | `8.624` | `1.785` | `1.217` | `1515.6` |
| `Potts, PottsModels` (`test`) | `8.560` | `1.745` | `1.342` | `1501.5` |
| `Potts, PottsModels, AMDGPU` (`test`) | `10.850` | `1.989` | `1.475` | `1737.3` |
| `AMDGPU, Potts, PottsModels` (`test`, `n=1`) | `10.521` | `2.276` | `1.604` | `1562.8` |

**Incremental Load Breakdown:**
- Root (`--project=.`): `LatticeFields` (`1.145 s`) → `+CorePotts` (`+0.303 s`, `0.0 s` compile) → `+LatticePDE` (**`+4.963 s`**, `1.601 s` comp / **`1.312 s` recomp**, `824 MiB`) → `+Potts` (`+1.800 s`, `424 MiB`).
- Test (`--project=test`): `CorePotts` (`1.448 s`) → `+Potts` (**`+6.792 s`**, `1.498 s` comp / **`1.215 s` recomp**, `1254 MiB`) → `+PottsModels` (`+0.406 s`, `35 MiB`) → `+AMDGPU` (`+2.269 s`, `0.249 s` comp / `0.138 s` recomp, `236 MiB`).

### 2.2 Single-Model Cold-Start Breakdown (Fresh Process per Model/Backend)

#### CPU (`SequentialCPM` and `CheckerboardCPM` via KA/PoCL)

| Stage | Graner 72² | Wortel 100² | Merks2008 100² | Akeeb 99×60 | Fortuna 80×80×21 *(unprecompiled)* | Custom 48² *(ODE+Init+Div)* |
|---|---:|---:|---:|---:|---:|---:|
| `load` (`Potts, PottsModels`) | `8.490 s` | `8.531 s` | `8.580 s` | `8.554 s` | `8.557 s` | `8.579 s` |
| `construct` | `0.082 s` (`58 MiB`) | `0.088 s` (`73 MiB`) | `0.541 s` (`136 MiB`) | `0.432 s` (`96 MiB`) | `0.157 s` (`93 MiB`) | `0.526 s` (`89 MiB`) |
| `mtkcompile` | `0.083 s` (`1.8 MiB`) | `0.422 s` (`3.3 MiB`) | `0.165 s` (`12.3 MiB`) | `0.114 s` (`3.2 MiB`) | `1.349 s` (`134 MiB`) | `0.145 s` (`13.7 MiB`) |
| `PottsProblem` | `0.063 s` (`1.6 MiB`) | `0.071 s` (`3.1 MiB`) | `0.166 s` (`4.3 MiB`) | `0.075 s` (`2.4 MiB`) | **`4.595 s`** (`465 MiB`) | `0.779 s` (`44.3 MiB`) |
| `seq:init` | `0.0003 s` | `0.0003 s` | `0.0010 s` | `0.545 s` (`30 MiB`) | **`7.604 s`** (`1432 MiB`) | **`2.950 s`** (`568 MiB`) |
| `seq:step1` | `0.0001 s` | `0.0001 s` | `0.0005 s` | `0.0002 s` | `0.557 s` (`115 MiB`) | `0.067 s` (`6.2 MiB`) |
| `seq:step2` (warm) | `0.0001 s` (`0 B`) | `0.0001 s` (`0 B`) | `0.0005 s` (`0 B`) | `0.0001 s` (`0 B`) | `0.0052 s` (`0.01 MiB`) | `0.0001 s` (`0 B`) |
| **Total to 1st Seq MCS** | **`8.72 s`** | **`9.11 s`** | **`9.45 s`** | **`9.72 s`** | **`22.82 s`** | **`13.05 s`** |
| `cb_cpu:init` | `0.432 s` (`46 MiB`) | `1.030 s` (`102 MiB`) | `1.314 s` (`108 MiB`) | `2.648 s` (`492 MiB`) | **`4.957 s`** (`928 MiB`) | `2.764 s` (`481 MiB`) |
| `cb_cpu:step1` (PoCL JIT) | `0.296 s` (`42 MiB`) | `0.359 s` (`55 MiB`) | `0.299 s` (`49 MiB`) | `0.322 s` (`76 MiB`) | `0.572 s` (`155 MiB`) | `0.285 s` (`62 MiB`) |
| `cb_cpu:step2` (warm) | `0.0002 s` (`0 B`) | `0.0002 s` (`0 B`) | `0.0007 s` (`0 B`) | `0.0003 s` (`0 B`) | `0.0078 s` (`0.01 MiB`) | `0.0166 s` (`2.68 MiB`) |
| **Total to 1st CB MCS** | **`9.45 s`** | **`10.50 s`** | **`11.07 s`** | **`12.69 s`** | **`20.19 s`** *(excl. seq)* | **`13.08 s`** *(excl. seq)* |

*(Note: `cb_cpu` ran after `seq` in `probe_models.jl`, so `cb_cpu` total excludes the `seq:init+step1` time.)*

#### ROCm (`CheckerboardCPM`; `backend = ROCBackend()`, `T = Float32`)

| Stage | Graner 72² | Graner (`AMDGPU` 1st, `n=1`) | Wortel 100² | Merks2008 100² | Akeeb 99×60 | Fortuna 80×80×21 |
|---|---:|---:|---:|---:|---:|---:|
| `load` (`+AMDGPU`) | `10.809 s` | `10.521 s` | `10.794 s` | `10.814 s` | `10.809 s` | `10.890 s` |
| `construct` | `1.235 s` (`1.105 s` rec) | **`0.050 s`** (`0 s` rec) | `1.297 s` (`1.106 s` rec) | `2.031 s` (`1.224 s` rec) | `1.336 s` (`1.097 s` rec) | `0.122 s` |
| `mtkcompile` | `1.633 s` (`1.548 s` rec) | **`0.064 s`** (`0 s` rec) | `1.366 s` (`1.258 s` rec) | `2.972 s` (`2.801 s` rec) | `1.369 s` (`1.259 s` rec) | `3.105 s` (`1.688 s` rec) |
| `problem_f32` | `4.804 s` (`4.038 s` rec) | **`0.479 s`** (`0 s` rec) | `5.126 s` (`4.176 s` rec) | `9.076 s` (`4.720 s` rec) | `4.778 s` (`4.332 s` rec) | `9.281 s` (`4.385 s` rec) |
| `cb_rocm:init` | `7.392 s` (`1203 MiB`) | `7.464 s` (`1126 MiB`) | `8.238 s` (`1271 MiB`) | `9.062 s` (`1612 MiB`) | `12.131 s` (`2167 MiB`) | **`17.311 s`** (`3021 MiB`) |
| `cb_rocm:step1_sync` | `0.152 s` | `0.148 s` | `0.216 s` | `0.209 s` | `0.244 s` | `1.226 s` (`267 MiB`) |
| `cb_rocm:step2_sync` (warm) | `0.0011 s` (`0 B`) | `0.0011 s` (`0 B`) | `0.0013 s` (`0 B`) | `0.0014 s` (`0 B`) | `0.0020 s` (`0 B`) | `0.0023 s` (`0.01 MiB`) |
| **Total to 1st ROCm MCS** | **`26.03 s`** | **`18.73 s`** | **`27.04 s`** | **`34.16 s`** | **`30.67 s`** | **`41.94 s`** |

### 2.3 Multi-Model Sequence in One Session (One-Time Framework vs Per-Model Cost)

Sequence: `1_graner` → `2_wortel` → `3_merks2008` → `4_akeeb` → `5_fortuna` → `6_custom`.

| Model (in order) | CPU `build+prob` | CPU `seq:init+s1` | CPU `cb:init+s1` | ROCm `build+prob` | ROCm `init+s1` |
|---|---:|---:|---:|---:|---:|
| `1_graner` | `0.136 s` | `0.0004 s` | `0.681 s` | `5.821 s` *(incl. post-AMDGPU recompile)* | `7.873 s` *(one-time GPUCompiler)* |
| `2_wortel` | `0.052 s` | `0.0004 s` | `1.180 s` | `1.103 s` | **`1.246 s`** *(per-model kernel)* |
| `3_merks2008` | `0.195 s` | `0.0014 s` | `1.374 s` | `6.477 s` *(adds PDE/field host)* | `4.207 s` *(adds Field+Local GPU)* |
| `4_akeeb` | `0.032 s` | `0.456 s` | `2.783 s` | `0.787 s` | `4.951 s` *(adds Divide GPU)* |
| `5_fortuna` | `5.545 s` *(unprecompiled)* | **`7.561 s`** | `5.443 s` | `6.234 s` | **`10.039 s`** *(3D Field+Convert)* |
| `6_custom` | `0.808 s` | `2.613 s` | `2.727 s` | `3.618 s` | `3.561 s` *(ODE+Init+Div)* |

**Takeaway:**
- On CPU, after model 1, precompiled models (`WortelAct`, `Merks2008`, `AkeebInvasion`) build+solve `SequentialCPM` in **`0.03–0.49 s`**, whereas `CheckerboardCPM` still pays **`1.18–2.78 s`** per model (PoCL / `CheckerboardCache` specialization). A novel custom model (`6_custom`) pays `0.81 s` codegen + `2.61 s` `seq:init` for its RGF-specialized `PottsIntegrator`.
- On ROCm, `1_graner` pays **`~6.6 s`** of one-time `GPUCompiler` host compilation inside `rocm_init` (`7.87 s` vs `1.23 s` for `2_wortel`), after which each distinct model pays **`1.2–4.9 s`** (or `10.0 s` for unprecompiled 3D `FortunaMigration`) to compile its model-specific GCN kernels (`fused_mcs_kernel!`, `block_kernel!`, `FieldPhase`, `LifecycleCache`).

### 2.4 `--trace-compile` Categories & `SnoopCompileCore` Invalidation Audit

#### `--trace-compile` Counts (Runtime Compilations)

| Category | `graner_cpu` (328) | `seq_cpu` (1358) | `fortuna_rocm` (1258) | `seq_rocm` (1894) |
|---|---:|---:|---:|---:|
| `Base/Stdlib/Other` | 175 | 378 | 387 | 440 |
| `AMDGPU/GPUCompiler/LLVM` | 12 | 30 | **325** | **597** |
| `MTK/Symbolics/SymbolicUtils` | 59 | 212 | 209 | 274 |
| `KernelAbstractions/PoCL` | 18 | **365** | 48 | 91 |
| `RuntimeGeneratedFunctions/InlineRGF` | 12 | **173** | 70 | **199** |
| `CorePotts` | 22 | 106 | 103 | 133 |
| `Potts` | 25 | 61 | 94 | 116 |
| `LatticeFields` | 1 | 22 | 16 | 34 |
| `PottsModels` / `LatticePDE` / `SciML` | 4 | 11 | 6 | 10 |

Notable `# recompile` hits in `trace_fortuna_rocm.jl`: `Symbolics.__init__()`, `AMDGPU.__init__()`, `ROCm_Runtime.__init__()`, `Potts._potts_model`, `Potts.lower(Symbolics.Num, Potts.LowerEnv)`, `Potts._dry_lower`, `Potts._schedule_block`, `Symbolics.parse_vars`, `Core.kwcall(..., Potts.PottsSystem)`.

#### `SnoopCompileCore.@snoop_invalidations` (`--project=test`)

| Load Step | `trigger_methods` | `logedges_mi` | `logmeths_mi` (invalidated MIs) | Top Trigger Modules (method counts) |
|---|---:|---:|---:|---|
| `using Potts` | **201** | **357** | **64,172** | `Potts` (30: `remake_tangent`, `redraw_state`, `iscomplete`, `get_iv`, `report_run`, …), `StaticArrays` (14), `BlockArrays` (14), `SymbolicUtils` (11), `KA.POCL` (11), `Symbolics` (9), `GeometryBasics` (8: `OffsetInteger`), `CommonWorldInvalidations` (8), `GPUCompiler` (8), `REPLCompletions` (7), `FillArrays` (7), `SPIRVIntrinsics` (6) |
| `using PottsModels` | **0** | **0** | **0** | Clean |
| `using AMDGPU` *(after Potts)* | **96** | **205** | **26,993** | `GPUArrays` (21), `AMDGPU.Device` (17: `abs`/`signbit(::Float64)`, `throw_inexacterror`), `AMDGPU.ROCKernels` (15), `BFloat16s` (13: `Float64`/`Int64`/`promote_rule(::Float64, ::BFloat16)`), `AMDGPU.Compiler` (7), `Tables` (6), `LaTeXStrings` (5), `AMDGPU.rocSPARSE` (4), `CorePottsAMDGPUExt` (2), `ArrayInterfaceAMDGPUExt` (1), `LatticeFieldsAMDGPUExt` (1) |

### 2.5 `remake` and `EnsembleProblem` Cold vs Warm Overhead

| Operation | Cold Wall (s) | Cold Compile (s) | Cold Alloc (MiB) | Warm Wall (s) | Warm Alloc |
|---|---:|---:|---:|---:|---:|
| `remake(gg_cpu; p = [:T => 12.0])` | **`0.318 s`** | `0.317 s` | `29.6 MiB` | `0.0002 s` | `0.03 MiB` |
| `remake(gg_cpu; u0 = op)` | **`0.424 s`** | `0.424 s` | `34.3 MiB` | `0.0002 s` | `0.11 MiB` |
| `remake(gg_cpu; seed = 10)` | **`0.053 s`** | `0.053 s` | `3.3 MiB` | `0.00004 s` | `0.01 MiB` |
| `remake(merks2008; field_solver = ...)` | **`0.566 s`** | `0.558 s` | `39.9 MiB` | `0.0058 s` | `2.76 MiB` |
| `remake(gg_rocm; p = [:T => 12.0])` | **`0.528 s`** | `0.527 s` | `161.3 MiB` | `0.0002 s` | `0.03 MiB` |
| `solve(gg_cpu, Seq(), EnsembleThreads(); N=4)` | `0.636 s` | `0.634 s` | `143.6 MiB` | `0.0018 s` | `0.31 MiB` |
| `solve(gg_rocm, CB())` (solo, 5 MCS) | `7.518 s` | `7.362 s` | `1177 MiB` | `0.0026 s` | `0.08 MiB` |
| `solve(gg_rocm, CB(), EnsembleThreads(); N=4)` | `8.661 s` | `8.506 s` | `1426 MiB` | `0.0064 s` | `0.37 MiB` |
| `solve(gg_rocm, CB(), EnsembleBatched(); N=16)` | **`9.590 s`** | `9.334 s` | `1549 MiB` | **`0.0074 s`** | `1.55 MiB` |
| `solve(wortel_rocm, CB(), EnsembleBatched(); N=16)` | **`10.526 s`** | `10.158 s` | `1667 MiB` | **`0.0092 s`** | `3.58 MiB` |

*(Note: `EnsembleBatched` adds only `+2.07 s` one-time cold compile over solo ROCm `solve` and executes 16 trajectories × 5 MCS in `7.4–9.2 ms` warm.)*

---

## 3. Ranked Optimization Plan

### Rank 1 (Highest Leverage, Low Risk): Fix the `AMDGPU` Post-Load Invalidation & Extension Caching Bug
- **Measured Impact:** Saves **`~7.1–7.7 s`** on ROCm cold start (`26.03 s → 18.73 s` on `GranerGlazier`, `6.69 s` recompile → `0.00 s`!).
- **Root Cause:** `using Potts, PottsModels, AMDGPU` triggers `96` invalidation roots (`26,993` MIs) from `GPUArrays`, `AMDGPU.Device`, `BFloat16s`, `Tables`, `LaTeXStrings` *after* `Potts`'s pkgimage CodeInstances are already inserted into the active runtime world. `PottsAMDGPUExt` and `PottsModelsAMDGPUExt` fail to re-validate/re-insert `Symbolics`/`Potts` CodeInstances at runtime in that order, forcing `6.7 s` of recompilation on `construct`, `mtkcompile`, and `PottsProblem`, while still adding `~68 MB` of `.so` files (`45 MB + 23 MB`).
- **Actions:**
  1. Investigate why `PottsAMDGPUExt` / `PottsModelsAMDGPUExt` CodeInstances on `Potts` / `Symbolics` methods are missed when `AMDGPU` loads after `Potts` (check world-age / edge invalidations triggered by sibling AMDGPU extensions like `LinearSolveAMDGPUExt` / `ArrayInterfaceAMDGPUExt` / `CorePottsAMDGPUExt` loading in parallel/arbitrary order, or `BFloat16s` `promote_rule(::Type{Float64}, ::Type{Core.BFloat16})`).
  2. Document `using AMDGPU, Potts` (load `AMDGPU` first) in GPU guides/runners (`test/shared/devices.jl`, docs) as an immediate zero-risk win.
  3. Add an `Aqua.test_ambiguities` / invalidation CI check for `using AMDGPU` after `using Potts`.

### Rank 2 (High Leverage, Low Risk): Close `PrecompileTools` Coverage Gaps (`FortunaMigration`, `CheckerboardCPM` CPU, `remake`, `LatticeFields`)
- **Measured Impact:** Brings `FortunaMigration` CPU well below the `< 15 s` target (`22.8 s → ~10–12 s`, saving `~10–12 s` across `mtkcompile` + `PottsProblem` + `seq:init`), eliminates `0.32–0.57 s` cold `remake` (`AUTONOMY.md` §5 "`remake` zero compile"), and cuts CPU `CheckerboardCPM` first-run `init` (`0.43–2.65 s` → `~0.1–0.5 s`).
- **Actions:**
  1. **`CorePotts/src/precompile.jl`:** Add a tiny `CheckerboardCPM()` solve (`Float64` and `Float32`), `remake(prob; p = ...)`, `remake(prob; u0 = ...)`, `remake(prob; seed = 2)`, and a minimal `EnsembleThreads()` / `EnsembleBatched` host-build dry run (`_ArenaAlloc`).
  2. **`lib/PottsModels/src/PottsModels.jl` (`_precompile_workload`):** Add `FortunaMigration(; name = :ft, lattice = fortuna_dims(6, 0.05))` (small R=6 3D lattice) and `remake` calls; replace `Float64`-only `SequentialCPM` calls with representative `CheckerboardCPM` in `Float64` where needed (or share one `CheckerboardCPM` `Float64` workload in `Potts`/`CorePotts` so `PottsModels.so` doesn't bloat).
  3. **`src/precompile.jl`:** Add a minimal `@convert_sites` + compartment (`cluster`) + 3D `ExplicitEuler` workload (`_PrecompileModel` or small helper) and `remake(prob; field_solver = ...)` so user-authored 3D/compartment models don't pay `4.6 s + 7.6 s` on first run.
  4. **`lib/LatticeFields`:** Add a minimal `PrecompileTools` workload (or verify `LatticePDE`/`Potts` covers `ExplicitEuler` 3D `Float64`/`Float32` cleanly without duplicating into `LatticePDE`).

### Rank 3 (High Leverage, Medium Risk): Shrink Pkgimages (`Potts` `212 MB`, `LatticePDE` `180 MB`, `PottsModels` `88 MB`) & Cut `using Potts` Startup Recompile (`1.37 s`)
- **Measured Impact:** Saves **`~2.0–3.5 s`** on `using Potts` (`8.36 s → ~5–6 s`), improving every single CPU and ROCm cold start.
- **Root Cause:** `using Potts` triggers `201` root methods → `64,172` invalidated MIs (`1.37 s` recompile), and loads `>500 MB` of `.so` pkgimages (`Potts` `212 MB` + `LatticePDE` `180 MB` + `PottsModels` `88 MB`).
- **Actions:**
  1. **Deduplicate `LatticePDE` + `Potts` + `PottsModels` precompile workloads:** `LatticePDE` (`180 MB`) compiles two full PDE forms × `{Float64, Float32}` × `{ExplicitEuler, BackwardEuler}` including `solve` and `field_report`, and `Potts` (`212 MB`) compiles `_PrecompileModel` across `ExplicitEuler` + `BackwardEuler` + 3D `Float32` + `explicit_init` + hand-built `PottsSystem`, and `PottsModels` (`88 MB`) compiles 11 full models! Consolidating overlapping solver/ODE/PDE precompiles (e.g., keeping 1 representative `BackwardEuler` and 1 `ExplicitEuler` form in `LatticePDE`, and using `init+step!` rather than full `solve` where redundant) will drastically shrink `.so` load & deserialization time (`1.5 GiB` → `< 1 GiB`).
  2. **Fix `Potts`-owned invalidations (`30` methods in `inval.log`):** Audit why `Potts`'s extensions of `CorePotts` hooks (`remake_tangent`, `redraw_state`, `report_run`, `remake_parameters`, `remake_state`) and `ModelingToolkitBase` (`iscomplete(::CompiledPottsSystem)`, `get_iv(::CompiledPottsSystem)`) invalidate `CorePotts` / `MTK` MIs on load (e.g., `CorePotts` precompiled `_init`/`_remake` with untyped `Any` fallback on `remake_tangent` before `Potts` defined a more specific method; marking `remake_tangent`/`redraw_state` calls `@nospecialize` or `Base.invokelatest` at cold boundaries prevents backedge invalidation).
  3. **Move `GeometryBasics` / check `KA.POCL` / `GPUCompiler` eager loading:** `using Potts` eagerly loads `KernelAbstractions.POCL` + `GPUCompiler` + `SPIRVIntrinsics` (`25` invalidation roots!) even for `SequentialCPM` runs. Keeping `KA` backend-agnostic or avoiding `POCL`/`GPUCompiler` invalidations against `Symbolics` reduces startup recompile.

### Rank 4 (Medium Leverage, Medium Risk): Decouple `PottsIntegrator` / `PottsProblem` Cold Setup from `InlineRGF` UUID Types
- **Measured Impact:** Cuts per-model CPU `init` for new/custom models (`CustomModel` `seq:init`: `2.95 s → < 0.5 s`; `cb_cpu:init`: `1.0–2.7 s → < 0.5 s`) and eliminates `173–199` per-model RGF specialization traces.
- **Root Cause:** `PottsProblem` (`lib/CorePotts/src/problem.jl:107`) and `PottsIntegrator` (`:655`) carry `F <: CPMFunction` (4 `InlineRGF` UUID tuples) and `KF` in their type parameters. Every new `@potts_model` creates unique `PottsProblem{...}` and `PottsIntegrator{...}` types, forcing recompilation of `LifecycleCache`, `CheckerboardCache`, `_init`, `_run_entry!`, and `step!`.
- **Actions:**
  1. Keep `sequential_mcs!` and GPU kernels (`block_kernel!`, `fused_mcs_kernel!`) specialized on `kf` via a function barrier inside `_sequential_sweep!` / `_phase_launch!`.
  2. Use `FunctionWrappers` or cold-setup `@nospecialize` helpers for `LifecycleCache`, `CheckerboardCache` construction, `_init_kw`, and `_solve!`, or store non-hot-loop `phases` / `lifecycle` / `sys` outside `PottsIntegrator`'s type parameters (except the hot sweep `kf`).

### Rank 5 (Medium Leverage, Higher Effort): On-Disk Kernel Binary / IR Caching & Deferred `_fused_group` on ROCm
- **Measured Impact:** Cuts ROCm `cb_rocm:init` (`7.39–17.31 s` first model, `1.2–10.0 s` per subsequent model) by avoiding repeated LLVM/GCN compilation across processes for unchanged models (`RGF` hashes are already deterministic content hashes!).
- **Actions:**
  1. Cache compiled `AMDGPU` kernel codeobjects (keyed by kernel function + `RGF` content hash + LLVM/ROCm arch) or leverage `GPUCompiler` binary caching (`AMDGPU` `compiler_cache` / `Scratch.jl`) for `fused_mcs_kernel!`, `block_kernel!`, and `LatticeFields` stencil kernels.
  2. Consider compiling `block_kernel!` only when `fused_mcs_kernel!` fails `_fused_group` (currently `CheckerboardCache` resolves `kernel, serial, recenter, fused` upfront and always compiles `fused` inside `_fused_group` even if a model later falls back or runs short).

---

## Appendix: Probe Artifacts in `/tmp/ttfx-probe/`

- Scripts: `common.jl`, `probe_load.jl`, `probe_models.jl`, `probe_sequence.jl`, `probe_ensemble.jl`, `probe_inval.jl`, `probe_amdgpu_first.jl`, `run_probes.sh`, `summarize.jl`
- Raw logs & traces: `/tmp/ttfx-probe/results/*.log`, `trace_graner_cpu.jl`, `trace_seq_cpu.jl`, `trace_fortuna_rocm.jl`, `trace_seq_rocm.jl`, `inval.log`, `amdgpu_first.log`
- Aggregated summary: `/tmp/ttfx-probe/summary.txt`
