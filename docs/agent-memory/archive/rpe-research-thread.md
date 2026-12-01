---
name: rpe-research-thread
description: RPE CPM model for future drug simulations (research/rpe-plastic-area, started 2026-10-16); accuracy and defensibility first; ROCm replicate pending the PC
metadata:
  node_type: memory
  type: project
  originSessionId: fcd2b31f-f014-4cac-bbaa-750b489bdc32
  modified: 2026-10-16T21:44:50.583Z
---

Exploratory RPE (retinal pigment epithelium) aging study at `PottsEcosystem/research/rpe-plastic-area/`; README.md there holds every result table. Rounds:
1. Ratchet area memory + random death.
2. Correlated death, failed division, sheet expansion with substrate anchoring.
3. Composite fit to Kim et al. 2021 (IOVS, Dr Jiang coauthor) and Chen et al. 2016.

**Pending (user ruling 2026-10-16):** replicate the findings with CheckerboardCPM on ROCm, but only after the PDE session releases the PC ([[pc-exclusive-pde]]). Run the checkerboard CPU replicates on the Mac first (`ALG=cb`, outputs in `out_cb/`, `out2_cb/`).

**End goal (user, 2026-10-16):** all three of these:
- a Potts.jl paper showcase;
- a biology result with Dr Jiang and the Nickerson lab;
- 3D apical–basal and disease models.

Above all, the user wants a highly accurate, defensible CPM model of RPE for future **drug simulations**. The focus is apical–basal interactions with the ECM (Bruch's membrane, interphotoreceptor matrix) and biologically accurate boundary roughness. Larger checkerboard color counts are fine as needed. Proposed structure: ASME V&V 40-style credibility, tiers 2D → 3D → pathology → PK/PD, and calibrated interface physics (capillary waves) first.

The user is interested in a 3D apical–basal RPE model next: compartments, Bruch's membrane, drusen. It is GPU work.

**Status 2026-10-16:** the round-3 fit is done (checkerboard; models use a prescribed dying schedule and a filtered ratchet for scheme invariance). Zone 5 is under-fitted, and the Kim/Chen nuclei-density conflict is open; see the README.

Related: [[full-run-pc]], [[uq-inference-direction]]

Status 2026-10-16: round 4 best loss 1.64 (NeighborOrder(2)). cw.jl: NeighborOrder(2) anisotropic and
seq/cb-inconsistent; wb2 = Weighted(Ball(2.5),1/|d|) verified isotropic → switch models to wb2 (NB env in sim3).
Flatmount outline spectra only bound junction roughness (pixel floor); a3/a4 mismatch = young packing disorder.
Round 5 (wb2, Mac — before the no-Mac-compute rule was seen): best loss 1.60, flat landscape; AR elongation
misfit is structural. Further runs wait for the PC (PDE session exclusive until it reports done).
Compute (user 2026-10-17): this research thread uses the Mac only, never the PC ("this chat only can use mac"); ROCm replicate is therefore not in scope unless the user changes that.
3D model (2026-10-17, research/rpe-plastic-area/MODEL3D.md): user wants a respectable 3D apical–basal model over parameter fitting. Ladder rungs 0–2 + 4 done on the Mac (wb2, T=8, sequential, body+apical compartments, no connectivity constraint, basal J −3 = complete wetting). Videos in chat-media/rpe/. Next: slow-growth druse, OCT/histology validation sources.
2026-10-18: Keeling 2020 validation (rung 5/5b/5c). Roughness spectrum sets voxel ≤ 0.5 µm. The 0.5 µm "pathology" was the Closed() lattice lid (no contact energy, so cells that reach it gain), reached with only 5 µm of headroom; keep ≥ 10 µm of headroom (ENV HEAD) and watch the lid-contact column. Volume-jump test (δ up to 0.9): no extrusion at 1 or 0.5 µm. 0.5 µm: k⁻¹ long-wave spectrum at 1.5–3× the data, plus a voxel-noise floor. Contact area ~3× Keeling, independent of resolution (a definition issue).
2026-10-20: MODEL OF RECORD = rung6_height.jl option A (one compartment; contact energies set by distance above the BM; PI's height-dependent adhesion idea), 0.25 µm, T 27 (from the measured apical T/γ), J_cb −10.2. Passes spectrum, roughness, hole, druse. Contact area resolved (rung 6c): Keeling's 48 µm² is a section-wise line measure (×2/π bias); with their macro (image_pipeline/keeling_macro.py) the model gives 45–68 µm², a pass. Open: the junction field doesn't track cell height. Details: MODEL3D.md rungs 6–6b.

**2026-10-20 (user):** RPE compute moves to the PC, in its own pueue lane, under `timeout -s KILL` + the 24 GB scoped shim; this replaces the 2026-10-17 Mac-only rule. Resume from `_migration/RESUME-rpe.md`. See [[migration-2026-10-20]].
