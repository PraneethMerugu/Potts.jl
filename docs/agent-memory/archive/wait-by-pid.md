---
name: wait-by-pid
description: Never wait on `pgrep -f <script>` from a shell whose own command line names the script — it matches itself and never exits (cost the user 10 h, 2026-10-17)
metadata:
  type: feedback
---
Wait loops must poll saved PIDs (`kill -0 $pid`) or output files, never `pgrep -f <name>` run inside a shell whose command contains `<name>`: the waiter matches itself and loops forever.

**Why:** 2026-10-17 RPE session: SCALE=2 runs finished at 02:17 but the `until ! pgrep -f best6.jl` waiter never returned; the user waited ~10 h.

**How to apply:** record `$!` to a pids file at launch; wait with `while kill -0 ...`. Also state an expected finish time when handing off a wait.
