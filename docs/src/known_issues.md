# [Known issues](@id known-issues)

These issues are open in this release. Each entry gives the symptom, who is affected, what
to do about it, and the issue that tracks the fix.

## `interfaces(k, k)` on a GPU with `CheckerboardCPM`

- **Symptom.** The energy change that the run computes for a copy is not exact. Its error is
  about 10 % of the change of the `interfaces` term. On a 256² tiling of 18-site cells that
  is about 1 % of the total energy change. On a small lattice the error can be larger: up to
  about 11 % of the total change on a 36 × 30 lattice of 36 cells. The term itself is
  correct.
- **Who is affected.** Models with an `interfaces` term, solved with `CheckerboardCPM` on a
  GPU at the default `region`. `SequentialCPM`, and `CheckerboardCPM` on one CPU thread, are
  exact. On the CPU with 4 threads, the relative error on the 256² tiling was about 2e-12.
- **Cause.** Copies about one cell apart run at the same time. Each one reads the shape of
  neighboring cells while the other one changes it.
- **Workaround.** For cells of about 18 sites, solve with `CheckerboardCPM(; region = 3)`.
  The energy change is then exact to `Float32` rounding. On the 256² tiling this takes
  about 10 times the GPU time.
- **Warning.** `init` and `solve` warn once per session about such a run. An explicit
  `region` silences the warning. For the exact energy change of cells of about 18 sites,
  pass `region = 3` with the default `parts`. For larger or elongated cells, choose
  `region` so that `(parts - 1) * region` covers about two cell lengths. To keep the
  default spacing, pass the value that the warning prints (1 for most 2D models).
  `verbose = false` silences the warning too.
- **Issue.** [#242](https://github.com/PraneethMerugu/PottsDynamics.jl/issues/242).
