---
name: fully-featured-pde
description: "LatticePDE/LatticeFields goal is a fully featured, polished PDE library; replace missing-feature refusals with features (2026-10-18)"
metadata:
  node_type: memory
  type: project
  originSessionId: 1658c65b-460b-4672-9c9e-fdd63dddd310
  modified: 2026-10-18T14:53:18.978Z
---

User, 2026-10-18: "how many refusals should we replace with actual features. rmr we want this to be fully featured pde library thats polished."

Policy agreed: keep a refusal only if the input is invalid or ambiguous (K-invalid), numerically unsafe (K-unsafe, and the message must name the safe route), or a hardware limit (K-hw, e.g. Float64 on Metal). Every missing-feature or privileged-path refusal becomes a feature reachable from both front ends.

The refusal inventory is at research/field-compiler/audit/2026-10-18-refusal-inventory.md. It feeds the F1–F4+ build series, which come before C10 docs and the C11 model transition. The earlier audit is research/field-compiler/audit/2026-10-18-usability-privileged-paths.md (V1–V13: implicit/steady solves reachable from neither front end, two post-symbolic pipelines, silent @bcs drop, unset LatticePDE inputs silently zero).

Related: [[no-privileged-paths]], [[generic-number-types]], [[models-to-lattice-pde]].

**Field solvers (user, 2026-10-18: "all of these honestly"):**
- `ExplicitEuler` (automatic substeps; `substeps = n` is a minimum);
- the implicit family, sharing one linear-solve core (multigrid, PCG or Chebyshev chosen with `linsolve = :auto`, plus `solver_T`):
  - `BackwardEuler`;
  - `CrankNicolson`, with a damped start of a few Backward Euler steps against ringing on kind-gated sources;
  - `BDF2`, started with one Backward Euler step and restarted on a parameter change;
- `QuasiSteady`, a steady solve each MCS (`init = :steady` uses the same solve once).

All of them are spelled the same in `@equations` and in a plain `PDESystem`. `field_report` shows the solver and counts used. The SciML `:ode` path stays as an opt-in, with a sparse Jacobian (F4).

**Rulings Q1–Q10 (user, 2026-10-18, "go with your recommendations"):** substeps = n is a minimum everywhere; one default ExplicitEuler for both front ends; F2 may re-pin field fingerprints in one oracle-checked list-A batch; Coarse levels are built in F3 if Jiang 2005 uses a coarser field grid; IMEX, FEM and Potts Duals come after the paper; refuse @bcs and mixed rate+map systems in F1, then lower @bcs in F2. Full text: HANDOFF §6, 2026-10-18.

**SciML adversarial round (user approved all recommendations, 2026-10-18):**
- Owned steppers stay for production; they also export SciML-ready operators (sparse Jacobian/JVP, MG/PCG via LinearSolve); OrdinaryDiffEq is a test oracle only.
- `discretize` returns standard SciML problems (F4).
- Renames: Potts `parameters` → `declared_parameters`, RK4 unexported.
- MethodOfLines-style solution shape.
- The upstream issue batch #5/#6/#9/#10/#13 is filed by the user, not me.

Report: research/field-compiler/audit/2026-10-18-sciml-adversarial.md.

**F2 rulings (user, 2026-10-19):** p6_0c list-A edit approved (ExplicitEuler default); computed parameters follow MTK's rule in both front ends (read-only, re-derived; amends D-112 — superseded the earlier D-112-everywhere choice after the MTK fact was corrected); Flux/Robin @boundary in F2 with @bcs; one per-substep clock; SciML `integ.ps[x] = v` for parameter writes (`integ[param] = v` errors). Design: research/field-compiler/f2/F2-design.md.
2026-10-20: list-A edits p6_0ak/an/ao/ap approved for F2-15; D-F2-1 amends D-115/116/117 (confirmed); `Model(; k2 = 3.0)` allowed as a fixed-value route.
