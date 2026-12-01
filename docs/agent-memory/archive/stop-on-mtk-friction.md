---
name: stop-on-mtk-friction
description: Stop development, report and ask the maintainer whenever MTK causes major friction or a change risks a major slowdown
metadata:
  type: feedback
---

Whenever MTK (ModelingToolkit) integration causes major friction, or a change would bring a major slowdown, stop that line of development, report it, and ask the maintainer before going on. Major friction means blocked designs, workarounds that fight MTK's data model, or large build-cost or latency increases. A major slowdown can be in runtime, construction time or the gate.

**Why:** the maintainer wants the paper to claim Potts.jl is fully MTK-native (2026-10-06, over the investigation's verdict that it isn't achievable now). They want to choose the trade-offs themselves rather than find them after the fact.

**Update 2026-10-07:** the claim is now "built on MTK" (D-159), and the stop rule still applies to P6.0bm–bp.

**How to apply:** this applies to P6.0be (the MTK-native design) and to any item touching the symbolic layer or the codegen path. Put this rule in implementer and reviewer prompts. Treat the gate and the latency script as tripwires: a regression beyond tolerance that traces to MTK work means stop and ask, not absorb. See [[paper-run-policy]], [[performance-over-exactness]].
