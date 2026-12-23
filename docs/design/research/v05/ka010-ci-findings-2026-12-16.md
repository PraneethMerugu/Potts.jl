# CI run 49735923211 (ci-cpu.yml, update_deps, f5d8359da): findings

Job logs: `/tmp/ka010/cilogs/<job id>.log` (the ids are in `/tmp/ka010/failed-jobs.txt`).

- **Passed:** CPU jobs, LatticeFields, LatticePDE 1-3/3, MakiePotts, Multithreaded, Potts 1/5 and 3/5, PottsModels 1/4, 3/4 and 4/4, Summary.
- **Failed, fixed tonight (not yet confirmed by CI):**
  - LatticeFields check-bounds: 2 unexpected passes in the PoCL SPIR-V item. Fixed in 37132bc09.
  - CorePotts 2/2 and check-bounds 2/2: 36 errors each in the CPU region items (a BitVector argument, and 1 lane). Fixed in f18399268.
- **Failed, open (below).** None of these fail on main's CI, so all of them come from the port.

## A. Host objects captured into CPU kernels (PoCL needs bits-type arguments, no host side effects)

On KA 0.9 a CPU kernel was native Julia, so a model function could capture host objects. On
KA 0.10 the CPU kernels compile to SPIR-V, the same as a device. These tests now fail at
kernel compile:

| Job | Item, file:line | What is captured |
|---|---|---|
| CorePotts 1/2 and check-bounds 1/2 | "site sum and minimum trackers", `geometry_tests.jl:220` (CheckerboardCPM) | `commit!` closure `c2!` captures a host `Matrix{SVector{3,Float64}}` (`.w`): "passing non-bitstype argument" |
| CorePotts 1/2 and check-bounds 1/2 | "rule-carrying events…", `lifecycle_tests.jl:248` (SequentialCPM; the lifecycle kernels run on the CPU for every algorithm) | a rule closure does `n[] += 1` on a captured `Ref` (line 245): "unsupported call … setindex!" in `gpu__lc_cells!` |
| CorePotts 1/2 and check-bounds 1/2 | `division_plane_tests.jl:237`, 2D/3D × Sequential/Checkerboard (4 errors) | "Function `julia_setindex__…` uses a boxed constant but could not be inlined": the kernel reaches a boxed (non-const) global, likely a captured or global host object |
| Potts 2/5 | "angle terms: CheckerboardCPM on the CPU commits the exact ΔH", `test/ordered_relationships_tests.jl:625` | the test tracker `BruteForce` holds the whole `PottsProblem` (with `PottsSystem`) and rides in the checkerboard launch arguments |
| Potts 4/5 | "interfaces: CheckerboardCPM on the CPU commits the exact ΔH", `test/symbolic_interfaces_tests.jl:350` | the same pattern (`InterfaceBrute`) |

**This is a user-visible change.**
- On the CPU, a hand-written model function (`commit!`, a lifecycle rule, a tracker) that captures a host array or mutates host state now fails to compile, as it already did on a device.
- For lifecycle rules this applies to `SequentialCPM` too.
- D-403 does not say this yet. It needs a maintainer decision on how to state it: as "CPU kernels now follow the device rules", in D-403 and the docs. Test fixes depend on that ruling:
  - (a) make the captures bits types: pass arrays through the state or the parameters, not closures;
  - or (b) check these exact-ΔH items through a host path.
- Out of scope tonight. Planned for the next builder session.

## B. Zero warm allocation: `test/edge_updates_tests.jl:240` (Potts 5/5)

- "edge updates: zero warm allocations": `@allocated step!(integ)` gives 112 B, not 0. The loop covers `SequentialCPM()` and `CheckerboardCPM()`. Which of the two allocated is not shown.
- This is the D-046 zero-allocation rule.
- A plausible cause, not yet verified: KA 0.10's CPU launch path allocates for a kernel whose type leaves the workgroup size open. PottsModels' `own_allocs.jl` already describes this, and excuses about 400 B per launch, but `test/` uses a raw `@allocated`.
- **To investigate:**
  1. reproduce at 1 thread and at the Potts lane's thread count;
  2. `Profile.Allocs` to attribute the bytes (KA frames or ours);
  3. then fix ours, or route the check through `own_allocated`.

## C. Performance: `lib/PottsModels/test/acceptance/openvt_table_s1_tests.jl:627` (PottsModels 2/4, `-t 4`)

- "openvt table s1 G1: the fold is incremental (cost ≤ 1.5× the `surface` tracker)":
  - CheckerboardCPM: fold/surface min 1.766, median 1.883;
  - SequentialCPM: min 1.106, median 1.108.
- The bound is 1.5. A whole-lattice recomputation measures about 2.7×.
- On KA 0.10 the checkerboard's fold or tracker path costs relatively more at 4 threads on a GitHub runner. It may be the PoCL launch cost per fold launch.
- **To investigate:** the same ratio on this PC at 1 and 4 threads, on main and the branch (an A/B-style pair), before deciding between a regression and runner noise. It may also show up in the A/B (machine-checks step 5) and the threaded timing (step 6).
