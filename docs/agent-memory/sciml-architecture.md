# SciML & Symbolic Architecture

Active architectural invariants for `PottsDynamics` (`src/`), `LatticeFields`, `LatticePDE`, `CorePotts`, and `MakiePotts`. Legacy notes are preserved in [archive/](archive/).

## 1. Symbolic Layer & MTK Integration (`D-256`–`D-270`, `D-317`, `D-320`)

- **MTKBase only (no AGPL full MTK, no Catalyst):** `PottsDynamics` wraps `ModelingToolkitBase.System` via the thin W-lite `AbstractSystem` pattern (`D-259`, `D-286`). Full `ModelingToolkit` (AGPL) and the `Catalyst` extension are permanently excluded (`D-256`, 2026-10-17).
- **One field front end (`D-317`, `D-320`):** Fields enter exclusively via MTK `PDESystem`s (`@fields` / `LatticePDE`). Front end A's `@equations` and `@boundary` field syntax is deleted.
- **No privileged paths (`no-privileged-paths`):** Every non-field symbolic capability must be reachable from public APIs via one shared compiler lowering. Model-, paper-, or author-named code in `src/`, `lib/CorePotts/src`, `lib/LatticeFields/src`, `lib/LatticePDE/src`, or `lib/MakiePotts/src` is forbidden (`D-046`, `D-051` guardrails).
- **MTK claim (`D-159`, `D-176`):** PottsDynamics.jl is *"built on ModelingToolkit"* (`hamiltonian(sys)`, `drives(sys)`, `updates(sys)`, `ode_system`, `initialization_system` through `mtkcompile` / `InitializationProblem`), not "fully MTK-native" (`@discrete_events`/`@terminate` → `SymbolicDiscreteCallback` lands in G1d).
- **SciML interfaces first:** Use `SciMLBase` (`PottsProblem`, `PottsIntegrator`, `PottsSolution`, `remake`, `solve`), `LinearSolve` (`D-290`, `D-294`), `SymbolicIndexingInterface`, `Distributions`, and `DynamicQuantities` (extension). `OrdinaryDiffEq` is a test oracle only, not a runtime stepper (`fully-featured-pde`, `D-287`).

## 2. LatticePDE & LatticeFields (`D-266`–`D-270`, `D-301`, `D-323`–`D-325`)

- **Solver family:** `ExplicitEuler` (auto substeps; `substeps = n` is a minimum), `BackwardEuler`, `CrankNicolson` (damped BE start), `BDF2`, `QuasiSteady`, plus opt-in `:ode` (`F4`). Implicit solvers share one linear core (`JacobianOperator`, multigrid, PCG, Chebyshev) via `LinearSolve` (`D-290`, `D-294`).
- **One implicit path (open):** Making matrix-free `JacobianOperator` the default `jac_prototype` on CPU too (matching device) and unifying the CG scalar loop (`D-290`) is an open One-Path item in [ROADMAP.md](../design/ROADMAP.md).
- **Coarse grids & masks (`D-323`, `D-324`):** Coarse grids fold fine reads by block mean (`free ∩ in-domain`; if no in-domain child is free, whole in-domain mean).
- **Refusal policy (`fully-featured-pde`, `D-292`):** Refuse only invalid/ambiguous inputs (`K-invalid`), numerically unsafe configs naming the safe route (`K-unsafe`), or hardware limits (`K-hw`). Never silently drop `@bcs` or zero unset inputs. Refusal tests check typed exceptions + diagnosis/remedy tokens (`D-292`).
- **Generic number types (`D-268`, `D-338`, `D-369`):** Propagate `u0`/`p`/`tspan` element types (`Float32`, `Float64`, `Dual` for ForwardDiff/Turing/UQ). Refusals: no `BigFloat` in kernels (`D-338`, PoCL limitation); no `Rational` cell-sum accumulation (`D-369`; `Dual` exact sums by parts are supported).

## 3. Pre-Paper API & UQ Policy (`D-254`, `D-286`, `uq-inference-direction`)

- **No shims before the paper (`D-254`, `D-286`):** Renames are plain renames—update all callers across `src/`, `lib/`, `test/`, `docs/`, and `reproductions/` in the same commit. Never add `Base.depwarn`, `@deprecate`, forwarding aliases, or test-only fixture shims (`DSL` math symbols `Δ`/`′` stay as aliases inside the DSL only, `D-288`).
- **No model pinning (`D-274`, `D-275`):** Frozen test hashes, `frozen.toml`, `frozen_diff.jl`, and `D-250` `AUTO` are deleted. Verify via spec-level oracles, conservation laws, convergence orders, and negative controls (`D-048`).
- **UQ / inference direction:** Exploit event-addressed Philox4x32 (`RNGAddress`, `D-005`, `D-237`) and symbolic H/ΔH via simulator-side primitives integrated with SciML/Turing packages (research phase).
