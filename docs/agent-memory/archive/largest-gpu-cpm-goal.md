---
name: largest-gpu-cpm-goal
description: "Future goal — max out the ROCm PC's RAM to claim the largest CPM simulation on a single GPU"
metadata:
  node_type: memory
  type: project
  originSessionId: 6bf3ed39-037e-432e-a452-b9b3585d63ce
  modified: 2026-10-13T20:00:39.730Z
---

User goal (stated 2026-10-13, no date set): at some point, max out the RAM on the ROCm PC ([[full-run-pc]]) for the largest CPM simulation run on a GPU.

Facts checked 2026-10-13: the box is 128 GB unified memory. BIOS carve-out is 64 GiB VRAM; the OS sees 62 GB; GTT defaults to ~31 GiB. Kernel 7.0, ROCm 7.2.1.

Index limits (ROADMAP P6.0cd), all merged by 2026-10-15: RNG wraps D-237; checkerboard claim word D-246 (cap 2^32 − 1 sites per colour); sequential two-word pick D-247 (CPU only; GPU checkerboard draws no sites); site lists, mask counters, @convert scratch and flood stacks widen to Int64 above 2^31 − 1 sites via `site_index_type` D-253 (origin 7d214d0b). Metal has no Int64 atomics: it refuses >2^31 sites with a varying mask or @convert. Still Int32: cell ids/volumes, device-lifecycle moment scratch (guarded), connectivity colour lists (refused >2^31 − 1 per colour). At ~4.5 B/site, ~110 GB holds ≈25e9 sites (≈2,900³).

**Why:** headline capability claim for Potts.jl.
**How to apply:** don't design new site-indexed paths that assume UInt32 site counts. The run needs a CI-runner pause (explicit ask each time) and a BIOS/kernel memory reconfiguration. Check the "largest" claim against the literature before stating it. Keep it as a size record, not a speed comparison (see [[paper-model-list]] no-speed-comparison policy).
