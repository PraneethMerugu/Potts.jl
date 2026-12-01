---
name: field-compiler-cutover
description: Field compiler is a direct breaking cutover (reconcile with git after), MTK-native (no own symbolic system), with a full KA 0.10 migration across all libs + Potts.jl
metadata:
  node_type: memory
  type: project
  originSessionId: 1658c65b-460b-4672-9c9e-fdd63dddd310
  modified: 2026-10-16T03:34:34.575Z
---

**User rulings, 2026-10-15:**
- The SciML symbolic field compiler (FV/LBM/lattice-FEM over one stencil IR) is built as a **direct breaking cutover**. It replaces the current field path outright: no staged migration, no compatibility layer, no parallel old path. We reconcile with git afterward.
- **MTK-native:** there is no standalone symbolic representation (no own `LatticeSystem`). Everything is ModelingToolkitBase `System`/`PDESystem`/variables/equations, and our compiler consumes those. Planned within the cutover. See [[stop-on-mtk-friction]].
- Plan a **full KernelAbstractions 0.10 migration** across CorePotts, MakiePotts, PottsModels, the new field packages and Potts.jl. Do not stay on KA 0.9.

**User rulings, 2026-10-16:**
- Model container: **W**, a thin `AbstractSystem` wrapper (the Catalyst pattern). B″ was rejected because the probes showed it silently builds an empty ODE.
- **KA 0.10 is decoupled.** The cutover lands on KA 0.9.43, and the KA 0.10 bump follows as its own commit once upstream clears.
- **LBM leaves the shared IR.** It becomes a thin MTK-native generator on shared primitives. FV and FEM share the IR, and the budget is about 10k lines.
- **Remove full ModelingToolkit (AGPL)** in the cutover: PottsModelingToolkitExt and the test dependency. The repo becomes MTKBase-only.
- **Later on 2026-10-16:** defer the LBM library past the paper (budget about 9.5k). A correct W turned out to need 26 methods plus MTKBase internals, and the user asked to probe a "W-lite" (wrap a flattened inner System) before deciding. **Ruled: W-lite LA**, a subtype of `AbstractSystem` that wraps a flattened, completed inner System: 15 owned methods, no MTKBase internals, plus the 48-method refusal loop (pass3/P3-wlite.md). Design is v3-design.md, **converged after pass 4** (2026-10-16), with an executive summary in research/field-compiler/SUMMARY.md. Implementation starts at C0, which asks the user 9 open decisions (O-2, O-4′, O-5′, V3-1, V3-3–6, O-30).

**KA 0.10 blockers (checked 2026-10-15, pass1/H-ka010-migration.md):** the workspace won't resolve with KA 0.10 yet. JumpProcesses has no compatible version (hard dependency of Potts and MTKBase). LinearSolve has PR #1388 open, RecursiveArrayTools is fixed but not released, Metal 1.11.1 is fixed on main only, and AllocCheck needs LLVM 9 (PR #118). Enzyme can't be installed alongside KA 0.10, so adjoints come from IR/Symbolics with ForwardDiff as the oracle. Re-check these before starting the cutover. Update 2026-10-16 (pass2/R5): every MTKBase release needs JumpProcesses 9.x, so the way out is MTK #5269 (WIP) or a 9.x backport. AllocCheck can be pinned to PR #118. If the gate holds, the paper models Jiang 2005 and Bauer 2007 can't ship.

**Why:** the user wants the production design, not incremental patches. This matches [[no-backcompat-shims]] and [[no-shims-before-paper]].

**How to apply:** design docs and plans must not propose "Stage 0/1/2" or keep-the-old-path options. Re-freezes and fingerprint changes ride along with the cutover as one batch; they still need the user's OK when executed. Design notes live in `research/field-compiler/` (CONTEXT.md, pass1/…). Related: [[field-ir-experiments]].
