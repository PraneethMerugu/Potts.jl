# v0.5 research notes

Notes, probe reports and issue drafts from the v0.5 work. The dated files are kept as they
were written. Paths under `/tmp` and line numbers in them refer to that date and are not
maintained. `DECISIONS.md` and the merged PRs hold the rulings that followed.

## Notes and probe reports

| File | What it is | Followed by |
|---|---|---|
| `akeeb-defaults-design-2026-12-13.md` | Design note for the Akeeb random defaults | D-397, #296, #125 |
| `ka010-dsl-forms-2026-12-16.md` | Two undocumented DSL forms on the KernelAbstractions 0.10 CPU backend | D-403, #316 |
| `ka010-allocation-findings-2026-12-16.md` | Source of the 112 B in a zero-allocation test | D-403, D-404, #317 |
| `ka010-check-bounds-findings-2026-12-16.md` | The check-bounds failure and the 128 B flake | D-403, #316 |
| `ka010-ci-findings-2026-12-16.md` | Triage of CI run 49735923211 of the port branch | D-403, #316 |
| `ka010-tier2-kinetics-harness-2026-12-16.md` | The D-370 tier 2 harness ported to KernelAbstractions 0.10. Its status line, "written, not run", is from before the run | The results are in the text of #316 |
| `ensemble-audit-2026-12-22.md` | Read-only audit of ensembles before the probe | D-407, D-408 |
| `ensemble-gpu-probe-2026-12-22.md` | CPU and ROCm ensemble probe | D-407, D-408, #329, #330 |
| `ensemble-gpu-probe-tables-2026-12-22.md` | Full tables of that probe | same |
| `ensemble-replica-slice-2026-12-22.md` | Strided batched replicas on ROCm | D-408, #330 |
| `ensemble-hw-queue-cap-2026-12-22.md` | `GPU_MAX_HW_QUEUES` and the cap of 8 trajectories | D-407, #329 |
| `ttfx-probe-2026-12-23.md` | Compile and load times before #334 | #266, #334 |
| `coming-from-audit.md` | Source lines for every grade in `docs/src/coming_from.md`, at pinned revisions | #255, #358 |
| `walkthrough-2-2026-12-25.md` | Friction log of the second walkthrough, the v0.5 release gate, at `a73a35cc4`, with the passing recheck at `790e17052` | D-393, #256, #374 |

## Issue drafts

The nine drafts that the maintainer approved on 2026-12-16, as approved. The issues were
opened on 2026-12-23 with line numbers and statuses brought up to `bcc1fc15c`, so the issue
is the current text.

| Draft | Issue |
|---|---|
| `issue-drafts/created-cell-defaults.md` | #335 |
| `issue-drafts/bounds-as-stored.md` | #336 |
| `issue-drafts/authoring-12-4.md` | #337 |
| `issue-drafts/ka09-cpu-comments.md` | #338 |
| `issue-drafts/sitewalk-deepcopy.md` | #339 |
| `issue-drafts/lifecycle-cost-spin.md` | #340 |
| `issue-drafts/test-helpers-ka-ki.md` | #341 |
| `issue-drafts/lf-workgroups-ka996.md` | #342 |
| `issue-drafts/rocm-frame-copy-hostcall.md` | #343 |
