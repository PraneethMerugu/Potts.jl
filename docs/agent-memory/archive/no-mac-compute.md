---
name: no-mac-compute
description: Since 2026-10-20 everything (edits and Julia runs) happens on the PC itself; the Mac is no longer used
metadata:
  type: feedback
---
History: 2026-10-16 the user moved all Julia runs to the PC ("u shouldnt be using the mac for anything"); the Mac only edited worktrees and `lp-pc` rsynced them to ~/lpwork. 2026-10-20 the project itself moved to the PC under a new Claude account ([[migration-2026-10-20]]).
**How to apply:** edit and run directly on the PC. Keep using the scoped shim + `timeout -s KILL` ([[pc-kill-policy]]) and the pueue lanes ([[pc-queue-two-lanes]]); the suites lane stays at 3 parallel; A/Bs stay exclusive for timing validity. Metal-only tests cannot run here (no Apple GPU); say so when relevant. RPE compute now also runs on the PC in its own lane ([[rpe-research-thread]]).
