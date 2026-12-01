---
name: keep-loop-running
description: "As coordinator, never end a turn on a status report while ROADMAP items remain; launch the next items immediately"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 00b71228-ec8f-4fd3-92d7-7f364902f36b
  modified: 2026-10-07T14:18:32.428Z
---

When an item finishes (merge, green CI), launch the next independent ROADMAP items in the same turn. Don't stop at "next up is X".

**Why:** on 2026-10-07, after P6.0bh went green, I reported "next up: P6.0bb and P6.0bf" and ended the turn. The maintainer asked "why did we stop?".

**How to apply:**
- Only end a turn when work is running in the background (agents or runs), or when blocked on a decision that is genuinely the maintainer's.
- Even then, say what is running.

Related: [[parallel-items]]
