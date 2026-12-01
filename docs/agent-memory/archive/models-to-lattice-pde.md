---
name: models-to-lattice-pde
description: User 2026-10-16: move our models (PottsModels paper models, reproductions) onto the new LatticePDE/LatticeFields library as soon as it matures
metadata:
  type: project
---
User, 2026-10-16: "we can transition our models to our new library as soon as it matures".

**Maturity bar (my reading, provisional):** C8–C10 land on feat/lattice-pde with their gates (PG-3, PG-11 ROCm first MCS, PG-12, PG-13, CPU/ROCm A/Bs clean, frozen failures = expected set).

**Transition (a C11 series on the same branch):** port each paper model in [[paper-model-list]] to native LatticePDE use: PDESystem fields, the solver each paper states (e.g. implicit MG for Jiang 2005), one model per commit with its fidelity tests. Fortuna 3D must match or beat 14 ms/step. Branch FULL runs are calibration only; paper FULL runs stay on merged main (v3 §11.4). Frozen-test edits go to list A for the user's OK.

**Why:** the library exists to serve the models; C8 only re-lowers the old `@equations` surface.
Related: [[field-compiler-cutover]], [[field-compiler-autonomous-grant]], [[paper-over-code]].
