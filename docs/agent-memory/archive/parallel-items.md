---
name: parallel-items
description: "User wants independent ROADMAP items run in parallel by the coordinator, not one at a time"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 2bb31e3e-64c9-4d17-9136-d38cfb9c1c89
  modified: 2026-10-01T04:54:39.217Z
---

When running the AUTONOMY §7 coordinator loop, work independent ROADMAP items in parallel: one worktree each, with parallel test authors, implementers and reviewers. Do not take them one at a time.

**Why:** the user said "if we can do parallel work, lets do parallel work" (2026-10-01) after watching the items go through serially.

**How to apply:**
- Keep the §7 order within each item: frozen test, implementer, review.
- Serialize only what must be serialized:
  - Metal and the gate go through `tools/exclusive.sh`. Never wrap `benchmark/ab.jl` in it, because it takes the lock itself.
  - Merges into `monorepo` happen one at a time.
- Branch new items from the newest code tip, even an approved branch that is not merged yet, so later merges are clean.
- Concurrent CPU load makes Metal A/B noisy, so rerun flagged cases when the machine is quiet.

- Tell every agent: kill only its own PIDs, never `pkill -f <pattern>`. On 2026-10-01 a P6.0d implementer's broad `pkill -f` killed a sibling agent's Metal run (the P6.0r "external SIGTERM"), and the run then hung while holding the exclusive lock.

- Cap concurrency at about three agents that run full suites. On 2026-10-04 five agents each ran Potts + PottsModels + docs at once: load average 60, suites stuck in type inference past a 2 h background limit, and P6.0t's 1.1× timing check flaked repeatedly. Tell agents to run suites one at a time; test authors and reviewers (no full suites) are cheap and don't count.

Related: [[potts-workflow-pitfalls]], [[performance-over-exactness]].
