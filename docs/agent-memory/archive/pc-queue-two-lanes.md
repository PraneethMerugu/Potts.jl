---
name: pc-queue-two-lanes
description: PC branch checks go through pueue (D-248): lane S suites on CI cores, lane A exclusive A/Bs; BIOS carve-out change not approved
metadata:
  type: project
---
Since 2026-10-14 (D-248, user-approved), PC branch checks are queued with pueue: `~/potts-queue/item.sh` (group `suites`, runs on 0-11/16-27, preempted by CI) and `ab.sh` (group `ab`, drains suites first). The scripts live in the repo at `tools/pc/`. The switch-over from PID chains happens after q7, and the coordinator queues the items.

**Why:** the PC sat at load 1.0 while items waited; suites ran on the 4-core benchmark slice.
**How to apply:** queue with `pueue add -g suites ...` / `-g ab --after`. pueue needs the fixed socket in ~/.config/pueue/pueue.yml (ssh has no XDG_RUNTIME_DIR). The BIOS VRAM carve-out shrink was NOT approved (2026-10-14); ask again only with a reboot plan. Related: [[full-run-pc]], [[ci-push-cadence]].

**Known bug (2026-10-15):** the deployed `ab.sh` keeps lane S paused while any A/B is Queued, even one waiting on a suites task, which deadlocks the queue. Fix 74044185 (branch fix/ab-sh-release) is not deployed: replacing the PC copy was refused by the permission check and awaits the user's OK. Until then, run `pueue start --group suites` by hand after such an A/B.
