---
name: paper-model-list
description: Final Potts.jl paper reference-model list agreed with PI (2026-09-29) and chosen source publications
metadata:
  node_type: memory
  type: project
  originSessionId: 39c27b1c-fa1e-4cb8-9f30-8e5af32171d9
  modified: 2026-09-30T01:44:11.237Z
---

User + PI (Yi Jiang lab) chose these reference models for the Potts.jl paper (handwritten list, 2026-09-29). Items 2 (monolayer growth) and 3 (single-cell migration) are deferred; the user handles them.

1. Merks vasculogenesis — Merks et al. 2006 Dev Biol 289:44; 2008 PLoS CB 4:e1000163
4. 2D foam rheology — Jiang, Swart, Saxena, Asipauskas, Glazier 1999 PRE 59:5819
5. ECM topography angiogenesis — Bauer, Jackson, Jiang 2009 PLoS CB 5:e1000445
6. 3D multiscale avascular tumor — Jiang et al. 2005 Biophys J 89:3884
7. Sprouting angiogenesis — Bauer, Jackson, Jiang 2007 Biophys J 92:3105
8. FBA + Potts — Graudenzi, Maspero, Damiani 2020 J Cell Automata 15:75 (FBCA)
9. Cell sorting — Graner & Glazier 1992 PRL; Osborne et al. 2017 PLoS CB (Chaste benchmark; James Osborne, Melbourne)
10. Tumor invasion fingering — Akeeb (Sherif), Marcus, Jiang 2026 PLoS CB 22:e1014747
11. 2D multiscale intra/cell/extra — Andasari et al. 2012 PLoS ONE 7:e33726 (chosen best fit, independent of Jiang lab); alt Boolean: Jafari Nivlouei et al. 2021 PLoS CB 17:e1009081
12. Convergent extension — Zajac, Jones, Glazier 2000 PRL 85:2022; 2003 JTB
13. Myxobacteria — Starruß, Bley, Søgaard-Andersen, Deutsch 2007 J Stat Phys 128:269
14. Cell nucleus — Fortuna et al. 2020 Biophys J 118:2801 (de Almeida + Glazier); follow-ups Thomas 2022, Dal-Castel 2025 Physica A

**Why:** these define the scope of lib/PottsModels and the feature roadmap (ROADMAP M4.3).
**How to apply:** every model must be built only from public API (no model-named paths in core); missing capabilities become general features. Related: [[potts-rewrite-plan]], [[performance-over-exactness]]

**Paper policy (user, 2026-10-06):** all 12 models, no fallback minimum set. Deviations are reported as a table per model (our value, the paper's value, suspected cause, author-question status) on each docs page and in the supplement. No speed comparison against CC3D, Morpheus or Artistoo in the Potts.jl paper; OpenVT's own time-to-10⁴ stays in that submission only. More rulings: [[paper-rulings-2026-10-06]].

**Scope rulings (2026-10-06, maintainer):**
- Item 2 (monolayer growth) is the OpenVT benchmark, and Fortuna covers item 3 (single-cell migration). Neither is deferred any more.
- Fortuna: 14a, 14b (the polarization study P1–P6) and 14c.
- FBCA: reproduce 08a and calibrate 08b. ACRI 2018 is optional.
- Cell sorting: Graner–Glazier only. Osborne/Chaste is out, and its V-OS rows are retired.
- Zajac: a reconstruction with calibrated T and α.
- The extended library (Mombach, Shirinifard, Wang 2025, the hard-model set) comes after the paper.
- Build in ROADMAP order.
