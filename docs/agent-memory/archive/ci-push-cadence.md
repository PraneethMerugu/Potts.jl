---
name: ci-push-cadence
description: Each push to monorepo restarts a ~30 min CI run (was ~2 h before D-232) on PC cores 0-11/16-27 (cancel-in-progress); batch pushes, hold during benchmark windows and peer PC screens
metadata:
  node_type: memory
  type: project
  originSessionId: 00b71228-ec8f-4fd3-92d7-7f364902f36b
  modified: 2026-10-14T04:36:47.285Z
---

CI runs on the shared ROCm PC. Since D-232 (2026-10-13) a run takes about 30 min: the suites run in parallel on 0-11/16-27 and leave 12-15/28-31 free. Before that it took about 2 h. `cancel-in-progress` is on, so every push cancels the run in progress and starts a new one. On 2026-10-07, frequent merge pushes kept the runner busy all day: almost every run was cancelled, and P6.0bb's quiet-machine benchmarks could never run.

**Why:** the PC is also the benchmark machine. Paired A/Bs need the runner idle (D-157).

**How to apply:**
- Batch merges, so there are a few pushes a day rather than one per merge.
- Pushes touching only `docs/design/**` skip CI (`paths-ignore`, added 2026-10-07).
- Hold pushes while a benchmark agent needs a quiet window, and while a peer session runs PC compute on 0-11/16-27 (agree it with them first). Merges can be committed locally meanwhile; the merge checks run in `~/potts-ci` worktrees, independent of CI.

- **Merge-gate economy (maintainer "yes", 2026-10-14):** one A/B per batch of core items (bisect on failure); scope the A/B to what changed (no device change → CPU only; front-end/analysis only → no A/B; full benchmark set for shared sweep/ownership paths); quiet windows are absolute: no research screens and no pushes during an A/B. The spec chat must check the coordinator's PC queue and ask before launching screens. On 2026-10-13 a spec-chat foam screen drifted A/B controls by 7.9% and forced a rerun.

**D-242 (2026-10-14):**
- **Batch A/Bs:** one per batch of core items, against main; bisect only if the batch fails.
- **Scope:** CPU only when no device code changed; no A/B for front-end-only changes.
- **Quiet windows:** no screens and no pushes while an A/B runs. Tell the spec chat when a window starts and ends.

Related: [[full-run-pc]], [[paper-run-policy]]
