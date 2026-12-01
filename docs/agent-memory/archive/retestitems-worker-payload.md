---
name: retestitems-worker-payload
description: ReTestItems test_end_expr and item payloads are serialized to worker processes; interpolating a function from the coordinator's module kills the worker with ECONNRESET
type: durable
---

TS1a, 2026-11-12. Every ReTestItems worker run of the Potts suite died at the first item:

- workers print `Starting test worker N`, then the coordinator fails in
  `serialize(w.socket, req)` with `ECONNRESET` or `stream is closed or unusable`, before any test
  runs. In-process runs (`nworkers = 0`) always worked.
- Cause: `test/shared/rti.jl`'s `passlog_expr()` interpolated the module's `_counts` function into
  the `test_end_expr`. ReTestItems serializes that expression into each worker's `Main`, so the
  payload was a reference to `Main.PottsRTI`, which a worker does not have. The worker died while
  deserializing its first item request.
- Fix: the expression must be literal code only (a local function defined inside it, and string
  literals). Commit `a50c82ca` on `lp/ts1a`. Probe with 4 workers then passed (29.6 s, 4 pass-log
  rows).
- Diagnose this shape with a single-worker script: `Workers.Worker()` then two
  `Workers.remote_fetch` calls; the second one fails while the first succeeds.

Related trap, same day: `~/lpwork/tsr1s/memrun.sh` ends with `echo`, so it exits 0 and reports
`exit=0` in its MEM line even when the julia run failed; `~/lpwork/ts1a/rssrun.sh` is the version
that propagates the run's status.
