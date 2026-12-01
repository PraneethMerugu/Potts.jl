---
name: checkerboard-cell-snapshot
description: The checkerboard's accept path read live cell totals across threads; fixed by a per-phase snapshot of every cell column (lp/det1, 2026-11-12)
type: project
---

`CheckerboardCPM` published "threaded CPU phases depend on the timing of the work items"; it does
not any more (worktree `lp-det1`, branch `lp/det1`, off `9adc2be7`).

The defect: the block spacing separates *sites* (`(k - 1)·b + 1` between the active sub-regions of
two blocks in a phase), never *cells*. A cell wider than that spacing holds two active sites of one
phase, so a copy in block A read `st.cell.volume[c]` while a copy in block B added its commit to the
same `volume[c]`; `@energy cells => …` then drew on whichever interleaving the threads produced.
Symptom: `lib/PottsModels/test/acceptance/p6_0ai_integral_fold_hoist.jl` (200 × 200, cells of
10 × 10, `parts = 8` → sub-regions of 1 site, active sites 8 apart, so within one cell) fails its
`σ` equality precondition at `-t 4` (19–21 of 40 000 sites) and passes at `-t 1`.

The fix: every column of `st.cell` is copied into the cache's `snap` once per phase (`_snap!`), and
the phase's decisions (`constraint`, `delta_H`, `temperature`, `bias`, the `track` hook, the
connectivity vetoes) read a `CPMState` with that snapshot as its `cell` (`_accept_state`); the
ownership write and `commit!` stay on the live state. Per **phase**, not per MCS: a phase is the
unit whose work items run concurrently, and per-phase keeps the tiny-lattice exact oracles valid
(one work item per phase ⇒ the snapshot is refreshed after every commit). Device backends keep the
live reads (user ruling 2026-11-04).
