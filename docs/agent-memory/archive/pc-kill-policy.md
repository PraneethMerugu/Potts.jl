---
name: pc-kill-policy
description: "PC runs: timeout -s KILL + 24G scoped memory cap is the rule; agents do not kill processes by PID (user ruling 2026-10-19)"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 1658c65b-460b-4672-9c9e-fdd63dddd310
  modified: 2026-10-19T17:54:28.122Z
---

User, 2026-10-19: "keep the timeout and memory cap as the rule". The question was whether agents could kill their own stuck PC runs by PID.

The rule:
- Every Julia run on the PC goes through the lp-pc scoped shim, `julia-scoped.sh`. The shim runs Julia under a systemd scope with MemoryMax 24G (`POTTS_MEMMAX`).
- Every run is wrapped in `timeout -s KILL <secs>`.
- Agents do not kill processes, whether by PID, `pkill` or `kill`.

**Why:** a killed A/B once left a window open and blocked the PC for about 4.5 h. Agent kills by PID were also denied by the permission classifier. Bounded runs make kills unnecessary.

**How to apply:**
- Put this rule in every builder and reviewer prompt that runs on the PC.
- If a run has no bound and is hung, report it to the user instead of killing it.

See [[killed-ab-stale-window]], [[wait-by-pid]], [[no-mac-compute]].
