---
name: push-on-review
description: "Standing user OK (2026-10-14) to push to origin/monorepo as items land, once the adversarial review passes; no per-push question"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 00b71228-ec8f-4fd3-92d7-7f364902f36b
  modified: 2026-10-14T19:18:35.825Z
---

User, 2026-10-14: "u can push everything as it comes if the review is succesful".

**Why:** batching approvals slowed the loop; the review gate (AUTONOMY §7.3.3) is the quality bar.

**How to apply:**
- Push merges and doc batches to origin/monorepo without AskUserQuestion once the adversarial reviewer has APPROVEd (and the PC suites and the A/B, where required, are green).
- Still respect [[ci-push-cadence]]: no push during an A/B quiet window (D-242), and batch where possible.
- Does NOT cover main, releases (immutable), deploys or publishing: those still need an explicit OK at the time.
- Frozen-test edits still need explicit user OK.
