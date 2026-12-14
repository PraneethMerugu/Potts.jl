# [Known issues](@id known-issues)

These issues are open in this release. Each entry gives the symptom, who is affected, what
to do about it, and the issue that tracks the fix.

## `interfaces(k, k)` on a device with `CheckerboardCPM`

- **Symptom.** The energy change of a copy is relatively exact only to about 10 % of the
  `interfaces` term's own change, and to about 1 % of the total change on a 256² tiling of
  18-site cells. The term itself is correct.
- **Who is affected.** Models with an `interfaces` term, solved with `CheckerboardCPM` on a
  GPU at the default `region`. `SequentialCPM` and `CheckerboardCPM` on one CPU thread
  are exact.
- **Workaround.** Solve with `CheckerboardCPM(; region = 3)`. The energy change is then
  exact to Float32 rounding, at about 10 times the device time on that lattice.
- **Issue.** [#242](https://github.com/PraneethMerugu/Potts.jl/issues/242).

## A copy-dependent read beside a population fold is not refused

- **Symptom.** A contact or site term that reads a quantity that changes with the copy,
  such as `volume[owner]`, is refused when the model is built. The same read multiplied by
  a population fold, such as `mean(volume for c in cells)`, is not refused, and the energy
  change of a copy is then not exact.
- **Who is affected.** Models with a contact or site term that multiplies such a read by a
  population fold.
- **Workaround.** Do not write such a term. Without the fold, the model is refused with a
  message that names the read and where it may appear ("`volume` changes with the copy;
  it can only appear in cell terms, …").
- **Issue.** [#297](https://github.com/PraneethMerugu/Potts.jl/issues/297).

## Contact and site terms that read a cell's shape are not exact

- **Symptom.** A `contacts` or `sites` term that reads a shape descriptor
  (`eccentricity`, `orientation`, `major_length`, `minor_length`, `polar_moment`) builds and
  runs, but the energy change of a copy is not exact. A copy changes the shape of the whole
  cell. That changes the term at every contact and site of the cell, but the energy change
  evaluates a contact term only on the pairs at the target site and a site term only at the
  target site.
- **Who is affected.** Models with a `contacts` or `sites` term that reads a shape
  descriptor. No model in PottsModels does.
- **Workaround.** Read the descriptor in a cell, `interfaces`, link or angle term. These use
  the value after the copy. Or read the value from the previous MCS with `lag` (see
  [Energy](@ref manual-energy)).
- **Issue.** [#TBD].

## Threaded `CheckerboardCPM` on the CPU allocates in each step

- **Symptom.** With more than one Julia thread, a warm `step!` of `CheckerboardCPM` on the
  CPU allocates about 100 KB when the lattice spans several workgroups. The results are not
  affected.
- **Who is affected.** Long multithreaded CPU runs with `CheckerboardCPM`, which spend some
  time in garbage collection. One thread allocates nothing.
- **Cause.** The CPU backend of KernelAbstractions starts tasks for each launch that spans
  several workgroups.
- **Workaround.** None needed for correct results.
- **Issue.** [#240](https://github.com/PraneethMerugu/Potts.jl/issues/240).
