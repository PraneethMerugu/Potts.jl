---
name: killed-ab-stale-window
description: "Killing an A/B left \"window start\" open and blocked all lp-pc runs ~4.5 h (2026-10-17); fixed with pid-checked windows"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 1658c65b-460b-4672-9c9e-fdd63dddd310
  modified: 2026-10-17T23:29:21.737Z
---

On 2026-10-17 I killed pueue A/B task 94 mid-window; ab.sh never wrote "window end", so ~/lpwork/.pc-run.sh waited on a dead window from 14:50 to 19:27 and the user waited for a "second PC run" for hours.

Fixed: ab.sh now writes `pid=$$` on the window-start line and traps TERM/INT/HUP to write "window end (aborted)"; pc-run.sh `ab_window` only honours a start line whose pid is alive (backups `*.bak-1017`).

**Why:** a silent wait in a wrapper looks like a slow suite; the user noticed before I did.
**How to apply:** when a PC run is "slow", first check what it is waiting on (`[pc-run] A/B window open` / stale status lines), not just process ages. Run A/Bs only after review approval so they don't block fix verification. See [[pc-queue-two-lanes]], [[wait-by-pid]].
