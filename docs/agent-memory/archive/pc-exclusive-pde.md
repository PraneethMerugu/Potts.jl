---
name: pc-exclusive-pde
description: 2026-10-16 ruling gave the PDE session exclusive PC use; superseded 2026-10-20 — PDE and RPE share the PC via separate pueue lanes
metadata:
  type: project
---
2026-10-16: "tell the PDE machinery agent that it can work on the pc exclusively" (coordinator queued nothing, held pushes).
**Superseded 2026-10-20** ([[migration-2026-10-20]]): the whole project runs on the PC; the field-compiler work uses the `suites`/`ab` lanes and RPE gets its own lane. A/Bs still need the machine quiet: pause the other lanes during an A/B window. Pushes still start CI on the PC ([[ci-push-cadence]]).
