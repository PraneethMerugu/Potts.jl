---
name: openvt-monolayer-benchmark
description: Goal to add Potts.jl to the OpenVT monolayer consortium lineup; follow the manuscript exactly, public docs
metadata:
  type: project
---
Since 2026-10-05 the user wants Potts.jl added to the framework lineup of the OpenVT "growing monolayer with contact inhibition" consortium manuscript. The Jiang lab is on the consortium. Since 2026-10-09 the target draft is the one dated 2026-10-09 (`docs/references/15_OpenVT2026_monolayer-manuscript-draft-2026-10-09.pdf`; it superseded 2026-10-02); the spec is `docs/design/research/model-specs/15_openvt_monolayer.md`.

**Why:** the user wants inclusion in the consortium paper's comparison of frameworks.

**How to apply:**
- Follow the manuscript whenever possible (user's words).
- Recreate every simulation-specific figure: Figs 1, 2 (the 1D-chain mechanical calibration, explicitly requested), 3, 5, 6, 7, 8 (the β grid, new in the 9 Oct draft) and 9 (metrics), Table 1 and Table S5. Also meet every submission requirement: CSVs with x, y, i, n; the run cases; an "Implementation in Potts.jl" section.
- Public is fine. Results and scripts live in the docs as offline files.
- No access to the consortium GitLab, so re-implement the analysis (port concaveman).
- The shipped `OpenVTGrowingMonolayer` follows the older 2024 set; the manuscript's Table S1 supersedes it.

- **Submission route (user, 2026-10-10):** no repository write access is needed. The data must be easy to email to R. Vetter later: a small core zip, with the bulk per-cell data linked from a release. Sending stays a later, explicit step.
- **Precedence (user, 2026-10-10):** the manuscript holds over TST; keep division on actual area. Unresolved figure details (Q15, Q26) go to the consortium only if our own analysis cannot decipher them.

Related: [[paper-over-code]], [[docs-paper-fidelity]], [[paper-model-list]]

- **Submitted (2026-10-12):** the self-contained release `openvt-monolayer-submission-2026-10-12b` (core zip + bulk, directory in the body; the 10 Oct and 12 Oct releases are superseded and immutable). The user emailed Roman Vetter the link plus Q15/Q26. Treat OpenVT as done unless the consortium replies; the user's focus moved to the other models, library cleanup, docs and CI speed.
- **Releases are immutable** on this repo: a changed asset means a new release tag, not `--clobber`.
