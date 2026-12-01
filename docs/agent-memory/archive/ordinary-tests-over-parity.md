---
name: ordinary-tests-over-parity
description: "Maintainer wants robust ordinary tests, not parity against the legacy Potts codebase (D-048)"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 2bb31e3e-64c9-4d17-9136-d38cfb9c1c89
  modified: 2026-09-30T02:35:46.362Z
---

Don't build or extend statistical parity harnesses against the legacy codebase (legacy Potts/PottsModels/SCDPotts). Verify models with ordinary tests instead:
- spec-level independent recomputation (drives, constraints, effects);
- exact oracles on tiny lattices;
- invariants;
- mechanism tests with negative controls.

**Why:** the maintainer said so on 2026-09-29 ("we dont need a parity harness to the previous codebase, just really robust ordinary testing"). The legacy fixtures were 8×8 toys where mechanisms barely acted, so parity was weak evidence anyway. `reference/` was removed (D-048).

**How to apply:**
- New models (M4.3) get the paper's qualitative results as mechanism tests, not comparisons against a legacy run.
- Scientific disputes go to the brute-force oracle first, then the paper.
- Legacy-parity-motivated semantics were settled paper-first in D-049 (F-1…F-6, approved 2026-09-29); new fidelity gaps go to the maintainer as F-style decisions in AUDIT §11.

Related: [[potts-rewrite-plan]], [[performance-over-exactness]]
