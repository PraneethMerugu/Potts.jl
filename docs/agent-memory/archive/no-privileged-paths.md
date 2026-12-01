---
name: no-privileged-paths
description: "Field compiler must be one symbolic compiler with no privileged paths; reviewers must dig into user pain points, not just correctness (2026-10-18)"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 1658c65b-460b-4672-9c9e-fdd63dddd310
  modified: 2026-10-18T06:58:28.658Z
---

User, 2026-10-18 (after I showed LatticePDE's `problem = :linear` stub and PDESystem boilerplate): "we should have reviewers really dig into the pain points of our library. we also should be a symbolic compiler that doesnt hold priviliged paths."

**Why:** Potts' `@equations` route reached solvers (field_solver, implicit MG) that standalone LatticePDE could not; a capability reachable only through one front end is a privileged path. Correctness-only reviews missed this and the ergonomics cost.

**How to apply:**
- Every capability (steady/implicit solvers, per-field methods, masks, hex, number types, composition) must be reachable from the public symbolic API of each front end (`@potts_model` `@equations` and plain MTK `PDESystem` → LatticePDE) via the same lowering; front ends are thin spellings over one compiler. Audit for internal-only hooks, special-cased model paths, and features only one front end can reach.
- Reviews get a usability lane: write real user code against the public API (on the PC), record friction, boilerplate, confusing knobs, error-message quality and doc gaps — not only code reading.
- Extends [[models-open-mechanism-families]] (no model-named paths in core) and [[generic-number-types]].
