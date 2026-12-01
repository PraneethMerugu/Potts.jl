---
name: merks-quasisteady-needs-ecm
description: a MERKS run whose cells eat every medium site has no steady field state; the QuasiSteady tests must keep ecm > 0, so pin V0 to the box
metadata:
  type: project
---

`MerksVasculogenesis`'s field is `∂c/∂t = Dc Δc + σc·cell − δc·c·ecm`: the chemoattractant decays only on
medium sites. When the CPM consumes every medium site the decay is gone and the steady problem
`0 = r(c)` is both singular and inconsistent (a positive source everywhere, zero flux at the walls: no
solution exists), so `QuasiSteady` reports `ConvergenceFailure` with cause 0x10. A transient stepper
(`BackwardEuler`, `CrankNicolson`, `BDF2`) does not: its time-step term anchors the system.

The model's default `V₀ = 100` on a 12 × 12 closed box (144 sites) with 2 cells is therefore over-full:
the cells grow to 72 sites each and the ECM vanishes. Measured 2026-11-13 on `lp/int2` (`0e550762`,
diagnosis `~/lpwork/int2-gate/diag-gpu49{,b,c}.j*`):

- default config, 20 MCS, QuasiSteady(): 6/7 `CheckerboardCPM` and 6/7 `SequentialCPM` CPU seeds fail
  (`ecm = 0`, `c` blows up to 1e5+); only a seed that jams with 1 ECM site left passes
  (`StalledSuccess`). ROCm and CPU agree.
- seed 0 window trace: ecm 124 → 2 over 17 windows with `rn/bn ≈ 1e-5` (every budget hit benign, the
  solve did reduce), then ecm = 0 at MCS 18 and `rn/bn = 351`. The failure is the emptied mask, not solver
  precision.
- `:V₀ => 9.0` (the port's `MERKS_PORT_P` value) on the same 12 × 12 box, or a 24 × 24 box at the
  default `V₀ = 100`: 7/7 seeds pass on CPU and on ROCm, `ecm ≥ 119` throughout, `c ≈ 0.1–0.8`.

**Why:** a green MERKS steady test depends on the CPM trajectory stopping short of the last ECM site, so it
flips with any numerical shift (KernelAbstractions/Julia version, a kernel change). Green logs of
2026-11-06/08 passed with all 20 windows at the PCG budget.

**How to apply:** every small-lattice MERKS configuration with a steady (`QuasiSteady`) or `init = :steady`
field must leave medium sites for all MCS: pass `:V₀ => 9.0` for the 12 × 12 fixtures, or use a lattice at
least ~3× the cells' total target area.

**User ruling (2026-11-13):** pass `:V₀ => 9.0` in `test/gpu.jl:49` (Option 1), log it in
`docs/design/DECISIONS.md` (`D-276`), leave `test/fields_implicit.jl:264` (`F3-08` `BackwardEuler`) untouched
for now, and run a full pre-push gate re-run on `lp/int2` before pushing to `origin/monorepo`.
