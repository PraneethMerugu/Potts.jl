---
name: performance-over-exactness
description: "User principle for the Potts rewrite — adopt the best high-level features, drop guarantees that cost performance (e.g. exact trajectory playback)"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 2bb31e3e-64c9-4d17-9136-d38cfb9c1c89
  modified: 2026-09-29T08:39:34.733Z
---

When porting features from the legacy Potts stack, or from other CPM tools, take the best *high-level* features and disregard over-zealous guarantees that hurt performance. The user named exact trajectory playback as the example.

**Why:** the user wants the most performant, stable base. The legacy stack's cost came largely from exactness machinery: bitwise replay, receipts, canonical ordering, transactions.

**How to apply:**
- Keep determinism only where it is free (a counter RNG gives same seed + same backend → same run).
- Do not add bitwise CPU/GPU parity, bitwise checkpoint continuation, canonical reductions on hot paths, or owned math functions for parity.
- Validate statistically instead.
- Recorded as D-029 in the plan's DECISIONS.md.
- GPU: the user wants top-notch codegen/Metal performance (2026-10-01). Any synchronize, host↔device copy or host-side work during a Metal MCS must be unavoidable or removed; event-MCS traffic O(events), quiet MCS zero transfers (ROADMAP P6.0v). Review new GPU code paths for host round-trips before merging.
- Related: [[potts-rewrite-plan]]
