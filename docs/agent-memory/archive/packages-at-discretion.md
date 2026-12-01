---
name: packages-at-discretion
description: Maintainer allows adding registered Julia packages (and their downloads) without asking
metadata:
  node_type: memory
  type: feedback
  originSessionId: 2bb31e3e-64c9-4d17-9136-d38cfb9c1c89
  modified: 2026-09-30T06:17:46.949Z
---

Adding Julia packages is at my discretion; no need to ask before downloading/adding them (2026-09-30, "u can add packages at discretion"). Recorded in AUTONOMY §4.

**Why:** the download-permission rule was blocking agent-driven items (e.g. Literate.jl for the docs pipeline).
**How to apply:** add with a `[compat]` bound, prefer SciML/JuliaStats, note new deps in PROGRESS; still Julia-only deps. See [[potts-rewrite-plan]].
