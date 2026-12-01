---
name: d278-rocm-fcop-and-lockless-cellsums
description: F3-17 gpu_fc_op/fcomp_op isolation from Main fc_op collision and ROCm F3-23 r1 alignment with D-271 lockless checkerboard
metadata:
  type: project
---

Two integration mismatches surfaced in `test/gpu.jl:667..786` on ROCm during `lp/int2` gating (`2026-11-13`):

1. **`fc_op` `Main` namespace collision (`F3-17` / `review r1 N1`):** under `test/shared/device_only.jl`, `test/potts.jl` includes `fields_coarse.jl:94` (`(16, 12)`, `[:A, :B]`) before `fields_components.jl:79` (`(12, 10)`, `[:A]`), overwriting `Main.fc_op` before `test/gpu.jl` ran `FcMix` (`F3-17` / `review r1 N1`). On `--warn-overwrite=yes`, that second definition also triggered a method-overwrite warning.
   - **Fix (`D-278`, commit `12432c45`):** rename `fc_op` -> `fcomp_op` at all 9 uses in `test/fields_components.jl`, and define private `gpu_fc_op() = [ownership => fc_sigma(), kind => [:A, :B]]` in `test/gpu.jl` for `F3-17` and `review r1 N1` so `test/gpu.jl` is order-independent.

2. **`F3-23 r1` vs `D-271` lockless checkerboard on ROCm:** `F3-23` originally tested against a claiming GPU checkerboard (`D-246`). After `monorepo` switched GPU `CheckerboardCPM` to lockless (`D-271`), per-copy `commit_surface!` adds `Float32` deltas atomically across concurrent GPU blocks (`cell.surface` varies across runs in low bits, while `recompute_surface` from `σ` matches to `rtol = 1e-5`), and ROCm `σ` diverges from CPU `σ` across runs and backends.
   - **Ruling & Fix (`D-278`, option 1, commit `12432c45`):** keep all CPU unconditional bitwise determinism assertions untouched in `test/cell_sums.jl` (`-t 1, 4, 8`), keep `CsWSurf` and `CsWComp` staged lifecycle tracker checks in `test/gpu.jl` unconditional against `recompute_surface` / `recompute_cluster_surface` (`rtol = 1e-5`, checking `divisions > 100`), test `@test hh == h` between CPU lifecycle paths, keep `_FLOAT_ATOMICS` negative controls, and make cross-run / cross-backend bitwise sum assertions conditional on `σ` equality (logging differing `σ` with `@info`). Zero `src/` edits and zero pin edits.
