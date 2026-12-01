---
name: inline-exception-p60ce
description: "User allows a recorded exception to the \"@inline only on leaf primitives\" rule for the generated site-function wrapper (P6.0ce); path choice still on hold"
metadata:
  node_type: memory
  type: project
  originSessionId: 00b71228-ec8f-4fd3-92d7-7f364902f36b
  modified: 2026-10-15T21:02:40.709Z
---

2026-10-15: the user ruled "Allow, recorded exception": inlining model-sized RGF bodies into the kernel loop via the generated site-function wrapper (P6.0ce) may break CLAUDE.md's "`@inline` only on leaf primitives" rule. Record it as a decision together with the guard test (no `generated_callfunc` call left in a field step's IR).

The call-path choice (public meta+callsite `@inline` vs internal `generated_callfunc`) is still on HOLD by user ("Keep holding"), so P6.0ce does not proceed until they say so.

**How to apply:** don't re-ask the @inline question; when the user releases P6.0ce, write the exception into its decision entry. Related: [[stop-on-mtk-friction]].
