---
name: field-ir-experiments
description: "2026-10-15 ROCm experiments for a lattice-stencil PDE library (FV/LBM/Q1/MG); numbers, LBM recipe, scripts on PC ~/fieldbench"
metadata:
  node_type: memory
  type: project
  originSessionId: 1658c65b-460b-4672-9c9e-fdd63dddd310
  modified: 2026-10-16T02:53:06.916Z
---

Research chat, 2026-10-15: is a lean lattice-stencil IR library (FV, LBM, lattice-aligned Q1 FEM, multigrid) on KA viable? Measured on the PC's 8060S (gfx1151), KA 0.9.43, AMDGPU 2.8.0. Scripts and logs are in `~/fieldbench` on the PC (bench*.jl, lbm4–9.jl, runlbm.sh, an ab-lane runner using the fixed suites-release rule).

**Results**
- **Ceilings:** a KA copy reaches 233 GB/s (91% of 256), the same as a native `@roc` kernel. Launch cost is 3.5 µs.
- **Current CorePotts `FieldStep`:** 2.5× (2D) to 3.4× (3D) slower than a hand-written stencil. The cause is the per-neighbour `coordinates`/`shift` work plus the publish copy each substep.
- **Hand-written stencils:** 82–91% of peak. Fusing two species gives 1.48×. Halos and Cartesian indexing don't help.
- **Compile latency:** a generated fused RGF kernel takes <2 s cold and 0.2–0.4 s for each further kernel. Fusion should be capped at about 8 fields: 16 fields drop to 69%, 32 to 46%.
- **Multigrid:** a V-cycle at 4096² reaches 79% of model bandwidth. At 256² it is launch-bound.
- **Q1:** a generated kernel with constant element matrices gives 2D 84% of BW (4.1× faster than the version that loads Ke from memory) and 3D 6.4 GDoF/s (6.4×), where it becomes compute-bound.
- **LBM D3Q19 at 256³:** reaches **1215 MLUPS F32 (98.7% of FluidX3D's published 1231)** and **2450 F16 (96%)**, or 2400 with DDF shifting. The access pattern itself caps out around 74–77% of peak.
  - **Recipe:** Esoteric-Pull, run in place. Bounce-back reads the paired slot when the upstream cell is solid (verified bit-exact against an A-B pull). The 1D launch uses wg 32 (F32) or 64 (F16). A 1-byte flag (solid, near-solid, domain-edge) means interior cells skip integer division and the mask word. Use branchless index select, never a branch on the loaded value. DDF shift for F16 cuts error 3×.

**2026-10-16 on KA 0.10.0 + AMDGPU 2.9.1** (logs in `~/fieldbench/r1`, write-up in `research/field-compiler/pass2/R1-experiments.md`):
- gfx1151 works and the scripts run unchanged.
- **Launch cost:** about 2.0 µs, against 3.7–6.7 µs on 0.9.
- **Multigrid V-cycle at 256²:** 170 µs, against 463 µs.
- **Q1 3D:** 22% faster.
- **F16 LBM:** 4–5% slower.
- **Fusion cap is DRAM streams, not field count:** with interleaved stores, ≤32 streamed arrays holds η≈0.83 (K=16 in 2D, K=8 in 3D). 64 streams drop to 0.63. Stores-last spills at K=32.
- **Q1 3D:** needs fma, which halves VGPRs and gains 11–17%.

**Why it matters:** this supports building the field library lean and in stages (FV first). A CorePotts field fix (buffer swap plus cheap index math) could recover most of the 2.5× before the paper. Related: [[performance-over-exactness]], [[full-run-pc]], [[pc-queue-two-lanes]].
