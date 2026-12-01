---
name: models-open-mechanism-families
description: "Each published model we implement must unlock its whole model/mechanism family via general public primitives, never a model-specific path"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 2bb31e3e-64c9-4d17-9136-d38cfb9c1c89
  modified: 2026-09-30T04:57:11.526Z
---

Implementing a published model is a means, not the end. The point is combinatorial composability: each model is written purely by composing general primitives, so those primitives recombine across models into a plethora of other models with no new code. Example: Merks' length constraint + Akeeb's proliferation + Jiang's metabolism. A model therefore opens up its whole mechanism family, e.g.:
- soft topological constraints;
- shape-anisotropic energies;
- chemotaxis variants;
- per-cell metabolic networks;
- non-local proposal laws.

Models in lib/PottsModels are compositions of non-privileged public primitives only. src/ and lib/CorePotts contain no model- or author-named paths; AUDIT P-15 (`:merks` rule, `extension_only`) is a known violation.

**Why:** the maintainer stated this on 2026-09-30 while reviewing the G1–G21 feature roadmap (model-specs README).

**How to apply:**
- Design each needed capability as the family-general primitive, covering the variants other tools use (CC3D, Morpheus, Artistoo, Chaste, TST), before writing the model.
- When judging a feature, name its mechanism family and the sibling models it makes writable.
- Prefer tests that also build a sibling variant from the same primitives.
- Use as much SciML as possible (maintainer, 2026-09-30). Each primitive should delegate to an existing SciML package or interface where one fits:
  - MTK/Catalyst systems via `@components`;
  - MethodOfLines, LinearSolve, SteadyStateDiffEq for fields;
  - JumpProcesses for hazards;
  - Optimization/JuMP for FBA;
  - SciMLSensitivity for calibration;
  - DiffEqCallbacks, SII and SciMLStructures.
  Heavy dependencies go in package extensions. Only the CPM sweep itself is custom.

Related: [[reproduction-tutorials-goal]], [[paper-model-list]], [[ordinary-tests-over-parity]]
