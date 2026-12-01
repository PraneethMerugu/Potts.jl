---
name: faithfulness-not-policing
description: "For OpenVT (and other benchmarks), don't raise questions about how other frameworks run their benchmarks; our job is faithfulness to the manuscript"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 39c27b1c-fa1e-4cb8-9f30-8e5af32171d9
  modified: 2026-10-10T06:20:56.495Z
---

Don't raise questions, notes or heads-ups about other frameworks' implementations or how they conduct their benchmarks: compiler dependence, their parameter departures, their code choices. Ask the consortium or authors only about what the manuscript itself leaves unclear for *our* faithful reproduction. Record other frameworks' departures as neutral facts at most.

**Why:** user ruling 2026-10-10, dropping Q28 (metrics.cpp compiler dependence): "we have no control over how the other frameworks conduct their benchmarks, but we can be sure that weve done a good job so far being faithful to the manuscript. thats all i need. q28 is pointless". The same day the user closed Q25 (division trigger / TST departures) with "paper holds provenance over the tst implementation".

**How to apply:** before filing a consortium or author question, check that the answer changes *our* reproduction of the manuscript. If it only concerns another framework, don't file it. At most, state our own provenance neutrally.

Related: [[paper-over-code]], [[openvt-monolayer-benchmark]]
