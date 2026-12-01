---
name: conservative-parallel-agents
description: User 2026-10-16 (after two usage-limit stops): be much more conservative with parallel agents — run one builder/reviewer at a time
metadata:
  type: feedback
---
User, 2026-10-16 evening: "lets be much more conservative with parrallel agents" — after the session usage limit stopped 3–4 concurrent agents twice in one day.

**How to apply:** default to one agent at a time (at most two when one is a short review); serialize builder → reviewer → next item; reuse an agent's context via SendMessage rather than spawning fresh ones; do small checks myself instead of delegating. PC job parallelism (pueue suites lane) is separate and stays high per [[no-mac-compute]].
