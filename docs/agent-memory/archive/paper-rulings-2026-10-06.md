---
name: paper-rulings-2026-10-06
description: Maintainer rulings for the 12-model paper: ship provisional, PI sheet, Tailscale PC for FULL runs, scope per model, full MTK-native claim
metadata:
  type: project
---

Rulings from the user, 2026-10-06 (relayed to the coordinator, who is turning them into D-entries):

- **Unanswered authors:** ship provisional now, with labelled defaults in the per-model deviations table. No hard gates.
- **Author questions:** all go on one sheet for the user and Dr Yi Jiang (PI) to work through (`docs/design/research/author-questions/PI_SHEET.md`, gitignored). Dr Jiang sends every author letter and handles consortium contact; we never contact authors.
- **Compute (amended later on 2026-10-06):** FULL runs and sweeps run on a faster PC over Tailscale (100.107.82.114), launched detached, with outputs copied back to `reproductions/data/NN/`. Commits stay on the Mac via the coordinator. Provenance records the machine. Metal stays on the Mac. Return to the paper's n and lattice; a cut is a deviation only when still needed. The PC's specs and SSH user were not yet filled in, and its host key is not in known_hosts.
- **Unstated parameters:** calibrate to the paper's figures, labelled as calibrated.
- **Scope:**
  - OpenVT is original item 2; Fortuna covers item 3. Fortuna 14a, 14b and 14c are all in.
  - FBCA: 08a, with 08b's parameters calibrated.
  - Sorting: Graner–Glazier only (Osborne variant out).
  - Zajac: a reconstruction.
  - The extended library comes after the paper.
- **Order and release:** build in ROADMAP order. Publish each tutorial as its full run freezes. Blanket yes to uploading reproduction videos as release assets.
- **MTK claim:** "insist full", superseded 2026-10-07 by D-159: the maintainer adopted "built on ModelingToolkit" (mtk-native-plan §5), with items P6.0bm–bp and bs. The paper aims for full MTK-nativeness. P6.0be designs toward it and costs each step, even though mtk-native-investigation §1 judged it out of reach within a year. **Standing rule:** stop development, report and ask whenever MTK causes major friction or a change brings a major slowdown.
- **Per model:**
  - Merks: ring rule matches TST; digitise the 01b figures; both clocks, with relaxation-end primary.
  - Akeeb: V-A6 un-parked; FULL extras run; V-A8/A9 go on the PI sheet.
  - V-PRE5: one bounded pass, then try another seed set.

**Why:** the user wants to shell out the full 12-model plan with no stalls.
**How to apply:** don't re-ask these. Default to provisional plus calibration, and route author contact through the PI sheet. Related: [[paper-model-list]], [[full-run-artifacts]], [[no-cell-outlines]]
