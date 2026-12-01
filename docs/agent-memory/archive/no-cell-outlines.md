---
name: no-cell-outlines
description: Never render CPM cells with outlines, except in OpenVT consortium figures, which follow the paper
metadata:
  type: feedback
---

Never render cells with outlines (boundary strokes) in Potts.jl figures, videos or docs renders.

**Exception (2026-10-08):** the OpenVT consortium figures (F1, F7 and F8 snapshots, and the submission package) "follow the paper". Every framework panel draws thin black cell boundaries, so ours do too.

**Why:** the user said (2026-10-06) "the outlines look broken pretty often", meaning lattice-traced borders look jagged or broken. For OpenVT, matching the consortium lineup wins.
**How to apply:**
- Use fill colour only everywhere else.
- For OpenVT, draw outlines cleanly: pixel-edge boundaries between unlike ids, with no gaps.
- The OpenVT F1 closeups are coloured with coolwarm by cell area, an inference from measuring the CC3D, TST and Artistoo images; Q10 is still open. F7 is coloured growing vs dormant.

Related: [[docs-paper-fidelity]], [[openvt-monolayer-benchmark]]

**Scoped exception (2026-10-08, user, D-185):** OpenVT *consortium* figures (F1 panel and closeup, F7/F8 snapshots, the submission package) follow the other frameworks: coolwarm by cell area, scaled to the panel min–max, plus thin black pixel-edge cell outlines. Everything else keeps per-cell colours and no outlines.
