# KernelAbstractions, Checkerboard & Lifecycle Kernels

Core numerical kernel architecture in `lib/CorePotts` and `lib/LatticeFields`.

## 1. Lockless Checkerboard (`D-271`, `D-370`, `W0.2`)

- **CPU & GPU unified lockless (`D-370`, merged 2026-12-01):** The claiming checkerboard (`D-246`), `_phase_conflict!` scan, inline cutoff (`W0.2`), component schedule (`lp/cb-components`, `D-368`), single-task path, and cluster-root/`other_cells` claims (`W0.6`) are deleted. Every CPU and GPU phase runs as one KernelAbstractions launch (`256`-block workgroups on GPU; `D-343`).
- **Serial deferral (`W0.2`):** Coloring phases still defer out-of-footprint operations to `serial_pass!` in per-block segments (`W0.6` serial segments kept).
- **Open `D-370` follow-ups:**
  1. Done in #316: the Tier-2 kinetics rerun on the CPU under KA 0.10 (PoCL). No port comparison failed; `act` MSD at 8 threads was undecided.
  2. Done in #316 (`D-403`): `LatticeFields`' host loops run on KA's thread team (`ThreadTeams`), and Polyester is removed. `HOST_GRAIN` stays as the size below which a launch is a plain loop. The remaining host twins are #119 (0.6).
  3. Device Tier-2 kinetics checks for cluster totals (`compartments`) and cell-scope folds (rods passed 14/14 on ROCm).
- **Live reads, no read layer (`D-370`, `D-389`):** Copy-time reads of other cells (angle terms, link energies, D-330 drive reads, referents, cluster totals) are live on CPU and GPU. RL1/RL2 retired by `D-389` (#174); `CPMFunction.reads` is deleted; `read_cell` is a plain load. Do not rebuild priority rounds (`lp/rl1`, `D-363`). The per-pair contact store (`RL3`, `G6b`) is built without RL1 (`D-383`).
- **`GlobalBoard` (INTERNALS §1.5):** windowed `Global` decides in-phase (pass and true-split are exact; want-of-window refusals counted in `stats.connectivity_deferred`, shrinking to 0 as the window covers the cell); without a window the attempt is replayed in `serial_pass!` against the end-of-phase state.

## 2. Lifecycle Pipeline (`D-351`, `D-352`, `W1.1`–`W1.10`)

- **Single staged pipeline (`W1.8`, merged 2026-12-01):** `lifecycle_planner.jl` and `fused_lifecycle_max_*` are deleted (`D-351`, `D-352`). Every lifecycle event runs through `lifecycle_pipeline.jl` (reduce-then-scan allocation, two-pass site walk, 9+ launches per busy round, paired 32-bit sums everywhere `D-364`, 1-count quiet-round readback `D-365`).
- **`@convert_sites` (`D-356`, `D-366`):** Speculative slots, decide-then-allocate, simultaneous chains/cycles in one round, `Int64` birth serials. Still excludes pieces and cluster surfaces on `@convert_sites`; exact-write `@convert_sites` (`Rational`) uses `convert.jl`.
- **Clusters & Transitions (`D-348`, `D-357`, `D-361`):** Clusters divide whole (walked prefix ends at cluster boundary) and re-root in-round. Transition rules launch on pre-round state (`D-361`), and kind-scoped component state stays dormant across `@transition` (`D-348`).
- **Remaining lifecycle waves:**
  - `W1.9`: merged (#145): device division log (`P6.13`, `D-350`, `D-373`).
  - `W1.10`: Unified `_LaunchArgs` identity check across sweep, field, and lifecycle via `LatticeFields.Exec`.
  - `W2.1` (`G1b`): merged (#169, `D-376`): `@remove … sites => ref` into a cell, with chains of up to 16 links.
  - `W2.2` (`G1c`): merged (#182, `D-377`): `@create` from non-event owners.
  - `W2.3` (`G11b`): merged (#182, `D-377`): `RandomSide` (default), `CanonicalSide`, and a plane drawn from a set.
  - Open perf follow-ups: 3D pass-1 VGPR spills (~192 VGPRs / ~1600 spills) and busy-round pieces labeling (1–4× walk cost).

## 3. Connectivity, Proposals & Geometry (`D-189`, `D-358`, `D-253`, `P6.0cd`)

- **Connectivity (`D-189`, `D-191`, `D-201`):** `Local()` (CC3D rule, default) is irreversible and causes 3D surface locking / volume overshoot and 2D `:full` checkerboard freezing—recommend `Simple()` or `Global()` for 3D models (`local-connectivity-3d-bias`). Shell quantities reject periodic axes of length 1 (`D-201`).
- **Proposal laws (`D-358`, `W0.4`):** `UnlikeNeighbor`, `MetropolisHastings`, and `attempts = k` merged (`skip_interior` needs no `n/n′` factor).
- **64-bit / large lattice limits (`D-253`, `P6.0cd`):** `site_index_type` widens site lists/mask counters/`@convert_sites` scratch/flood stacks to `Int64` above `2³¹ - 1` sites (Metal refuses > `2³¹` varying masks/`@convert_sites` due to no `Int64` atomics). Lockless `_block_lid` / `Int32` block ids (`checkerboard.jl:109,120`) and cell ids/volumes remain `Int32` (unaudited for 110 GB `P6.0cd` target).

## 4. Codegen & Kernel Rules (`INTERNALS §5`, `D-046`, `D-316`)

- **No `@generated`, no heterogeneous tuple recursion** (`D-316` grants an explicit exception for callback/group tuples only). Models vary only via `RuntimeGeneratedFunctions` (`drop_expr`'d).
- **Pass-through specialization:** Every function-typed argument must be `::F where {F}`. Closures to `ntuple` must never reassign captured variables (avoids 150 KB/MCS boxing).
- **No `throw` inside kernels** (set status word); **`@inline` only on leaf primitives** (`P6.0ce` recorded exception on generated site-function wrapper stays on hold); **no `@inbounds`** without an adjacent bounds proof; **no `Float64`** in device code or device structs (`D-007`).
- **Warm step = 0 allocations** (`AllocCheck` clean; in `CorePotts` CPU QA, KA scheduler frames ending in `multiple call sites @ unknown` without `CorePotts` frames are filtered per `Wave T2`).
