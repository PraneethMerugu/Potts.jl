# Roadmap (machine-checkable)

## v0.5: the first registered release (live plan)

The live plan for v0.5 is D-393 with the GitHub milestones 10 to 14. GitHub holds the current
state; the table is a snapshot. D-393 also sets the feature freeze: a new feature needs a
maintainer ruling and one DECISIONS line. There are no dates. Each phase ends on its exit
criterion, and #256 is the release checklist.

| D-393 phase | Milestone | State on 2026-12-24 |
|---|---|---|
| 1. Friction audit | none | Done. |
| 2. API and developer experience | 10 | Renames, export split and Makie extensions merged (D-394 to D-397, D-410). Open: #125, the Akeeb migration. |
| 3. Correctness | 11 | Open: #242, a documented known issue in v0.5. D-397 moves its fix to 0.6, or to the Zajac model if that comes first. |
| 4. Docs and tutorials | 12 | Open: #124, #238, #253, #254, #255, #347. |
| 5. Performance | 13 | Kernel fusion merged (D-406). Open: #266. |
| 6. Release | 14 | Open: #256 and #346 (docs hosting). |

v0.5 registers five packages: LatticeFields, CorePotts, LatticePDE, PottsDynamics and
PottsModels (D-410, D-411). The paper models come after v0.5, in the milestone "Paper models
(toward 1.0)". Their plan is the section of that name below. Later work is in the milestones
0.6, v0.7 and Backlog.

## Scope sources

Feature scope per milestone is extended by `research/legacy-spec-adjudication.md` §3 (the "Milestone" column) and AUTHORING.md §12 (Morpheus/CompuCell3D, D-032):

| AUTHORING §12 | Milestone |
|---|---|
| 12.1 energies/acceptance, 12.9 semantics | M2.1 |
| hexagonal geometry, irregular domains | M2.1b |
| 12.4 shape descriptors | M2.2 |
| 12.3 reductions, neighbor-cell iteration | M2.7 |
| 12.5 fields | M2.4 |
| 12.2 motility | M2.5 |
| 12.7 lifecycle | M2.8 |
| 12.6 kind-scoped dynamics, components | M4.1 |
| 12.8 initialization, PIFF, MorpheusML importer, steering | M2.1 (layouts), M4.4 (importers), M5.2a (steering) |

Each milestone: id, depends-on, deliverable, acceptance (commands that must exit 0 or
numbers that must hold). Tick with `[x] <commit> <date>` when merged.

## Paper models (toward 1.0)

This is the plan for the remaining paper models. It is not the v0.5 plan: D-393 moved this
work to the milestone "Paper models (toward 1.0)". It was checked on 2026-11-27 against
`monorepo` at e25bdf59, the branches named below, the code and DECISIONS. Rows known to be
completed since then were updated on 2026-12-24; the others were not rechecked. The phase sections
further down are history. Where they differ from this plan, this plan is current.

### How to read this plan

Each item states its place on one ladder: designed, ruled, building `<branch>@<hash>`,
review OK, A/B passed, merged `<hash>`. "Not started" means designed or ruled with no branch.

Each item carries a stamp: "verified 2026-11-27, read" means checked by reading code, git or
documents; "run" means checked by a run.

ROADMAP holds state. DECISIONS holds the reasons, and the design notes hold the method. A
fact lives in one of them, and the others point to it.

An item is sized to one branch, one review and at most one A/B. Sizes are estimates in build
cycles (one build and its review rounds) and A/B windows. The lifecycle pipeline is the one
named exception (D-349): several reviews on one branch, one A/B.

The gap ids G1-G12 come from the model-gap audit of 2026-11-22 (`~/lpwork/models-gap/audit.md`
§2 on the PC), checked again against the code. G1 is split into G1a-G1d (D-349).

### Definition of shipped

A paper model is shipped when all of these hold:

- the model source in `lib/PottsModels/src/`, with tests that check correctness by oracles and
  properties (D-048, D-275);
- reproduction tests `lib/PottsModels/test/reproductions/<nn>_<model>_*tests.jl`;
- a FULL record in `lib/PottsModels/reproductions/data/<nn>/` with its commit and Manifest, and
  videos in a release (D-146, D-156);
- a Literate reproduction page `lib/PottsModels/reproductions/<nn>_<model>.jl` with a deviation
  table (D-154), and a model page `docs/models/<model>.jl`;
- one model path that runs under `SequentialCPM` and `CheckerboardCPM` (D-332).

A model may ship provisional (D-155). Shipped or provisional today: 01 Merks, 04 foam, 09 cell
sorting, 10 Akeeb and 15 OpenVT (reproduction pages in `lib/PottsModels/reproductions/`).

### Model outcomes

| Model | Spec | State (verified 2026-11-27, read) | Needs | Wave |
|---|---|---|---|---|
| Fortuna 2020 (14a) | 14 | Model, protocol and FULL runner merged with C11 (6dfca14a, D-327, D-328). The model page `docs/models/fortuna.jl` exists and includes the polarization study. No FULL record in `reproductions/data/14/` (runner scripts only) and no reproduction page. | W6.1, after every planned feature (D-353) | after 5 |
| Thomas 2022 (14b) | 14 | Merged as options of the 14a model (635c525a, D-331). No FULL record. | W6.1, after every planned feature (D-353) | after 5 |
| Dal-Castel 2025 (14c) | 14 | Not started (P6.7b). | G7 (W0.3); `var` from G11a (W0.5), or two sums; `@terminate` from G1d, or a callback | 0 |
| Bauer 2009 | 05 | Not started (P6.9). `Global`, `pieces` and `largest_piece` done (P6.9a). Fibers and skeleton analysis done (f3b22176). | the pipeline (W1); G1a; G1c (`@create`, D-345); G1b (a site retired into a collective); G2 only if the §8b screen picks per-cell uptake | 2 |
| Jiang 2005 | 06 | Not started (P6.11). Fields, coarse grids, implicit steps, fractional sweeps and Boolean components exist. | the pipeline (W1); G1a (`@transition`); G1b (`@retire … sites => ref`) | 2 |
| Bauer 2007 | 07 | Not started (P6.8). `Rod`, `Fibers`, the shape form of `InsertUntil` and jittered `Tiling` done (f3b22176). | the pipeline (W1); G1a; G3 (W0.4, `UnlikeNeighbor`); G11a (the tip as an `argmax`); G11b; G2 only for per-cell uptake | 2 |
| Jafari Nivlouei 2021 (item 11) | 11a | Not started (P6.10). Pair tables (F5), Boolean components, periodic fields and `pieces` exist. Andasari 2012 only as an ODE conformance test. Reverse engineering done 2026-11-27; assumptions adopted (D-346). | G1a; the existing count trackers for the contact fractions (no G6, D-346) | 2 |
| Zajac 2000/2003 | 12 | Not started as a model (P6.7). A reconstruction. Its mechanisms are merged: `interfaces(k, k)` (G4b, #224, #231, #239, D-386) and `neighbors` with `common_surface_area` (G6, #234, D-392). | the model build; #242 for exact energy changes on a device at the default `region` | 5 |
| Starruß 2007 | 13 | Not started as a model (P6.6). Its mechanisms are merged: ordered relationships, angle terms and drive reads (4c9f8264, D-329, D-330), rods, chains and the cluster graph (f3b22176). Angle terms run on every algorithm: the D-329 refusal was removed in 1d0951196 (D-363), and `CheckerboardCPM` reads other cells live on the CPU and the device (D-370). | the model build only | 4 |

FBCA (08a, 08b) left this table on 2026-12-09: it is deferred until after the paper
(D-387, #202). See "Deferred until after the paper" below.

**One model path (D-332).** Starruß and Zajac do not ship on `SequentialCPM` alone (user
ruling 2026-11-24). Starruß's angle terms and drive reads already run on the lockless
`CheckerboardCPM`, CPU and device (D-370). Zajac's per-pair contact store (RL3, G6b) is
done (D-383). RL1 and RL2 are retired by D-389 (#174).

### Feature gaps

The gaps and the items that carry them. State lives in the items below.

| Gap | What it is | Models | Carried by | Item |
|---|---|---|---|---|
| G1a | `@transition` (cell state kept; component state dormant, D-348) and `@retire` to the medium | 05, 06, 07, 08, 11a | P6.4c, P6.9 (R8) | W1' |
| G1b | `@retire … sites => ref` into a collective, retirement chains by pointer doubling (chains of up to 16 links), collective target updates in cell order (D-332 P1, P2), the moment pre-stage (D-344) | 05, 06 | P6.4c, P6.9 (R8) | W2.1 |
| G1c | `@create` at a site set, from owners not in an event (D-345) | 05 | P6.4c, P6.9 (R8) | W2.2 |
| G1d | `@discrete_events` and `@terminate` as MTK `SymbolicDiscreteCallback`s (D-162); E4 | 14c (`@terminate` only; a callback works) | P6.4c, P6.E4 | off path |
| G2 | Per-cell operators in the `operators` phase; `uptake` and `secrete` helpers. The FBA operator and the random-order write-back are deferred with FBCA (D-387, #202) | 05 and 07 only for per-cell uptake. The audit also lists 06 and 11a, but its per-model tables show no need. | P6.8 (R15) | W3.1, on demand |
| G3 | Proposal laws: `UnlikeNeighbor`, Hastings acceptance, `attempts = k` (E2) | 07 (the law); 08 (`k = 4`) | P6.4b (R10), P6.E2 | W0.4 |
| G4a | The moment tensor in energies and drives (`orientation`, `eccentricity`, `minor_length`, the polar moment), exact per copy. **Done** (W5.3a, PR #193, D-381) | 12 | P6.7 (R7) | W5.3a |
| G4b | A contact-geometry energy over the interfaces of both cells (`interfaces(k, k)`); the mean contact point is the provisional default, with a per-link reference in the tests only (D-386) | 12 | P6.7 (R11b) | W5.3d (#173), merged 2026-12-10 (#224, #231, #239) |
| G5 | Ordered relationships: `prev`, `next`, `rank`, three-member angle terms, linked-centroid reads in drives | 13 | P6.6 | closed (4c9f8264, D-329, D-330); runs on the lockless `CheckerboardCPM`, CPU and device (1d0951196, D-363, D-370) |
| G6 | `neighbors(c)` with the interface length, merged as `common_surface_area(a, b)` for reads between sweeps (#234, D-392); its lag is not verified | 12 (observables); the Andasari conformance test. Not 11a (D-346). | P6.7 (R11a), P6.4a | W5.3, merged 2026-12-10 |
| G7 | `Pre(x, k)` on cell variables, and windowed means | 14c | P6.7b (R12) | W0.3 |
| G8 | Copy-time writes into neighbor sites (an `@on_copy` neighbor-target form), the sequential and checkerboard forms in one item; the Eq 6 averaging as an aux-field map (verified with existing vocabulary, D-378) | 08b (deferred, #202) | P6.12 | W3.2, merged (PR #192) |
| G9 | Layouts: fibers, rods and chains with links, the shape form of `InsertUntil` to a density, jittered `Tiling` | 05, 07, 13 | P6.4d, P6.6, P6.8 | closed: f3b22176 2026-11-22 (`Bar`, `Rod`, `Fibers`, `Chains`, `InsertUntil(shape; density, occupied, collective)`, `Tiling(; jitter)`). A staggered `Tiling` (P6.4d) is off path; no model here needs it. |
| G10 | Analysis: skeleton branches and loops, percolation, a cluster graph on a pair predicate, sprout length and thickness, lineage trees | 05, 07, 08, 13 | P6.4d, P6.9 (R16) | closed: f3b22176 2026-11-22 (`skeleton_counts`, `percolates`, `pair_graph`, `sprout_length`, `sprout_thickness`, `lineage`, `clone_sizes` in `PottsModels.Analysis`). The device division log is W1.9 (`lineage(sol)`, D-373). |
| G11a | Small folds: `argmax`, `only`, `var` | 07, 14c | P6.4a | W0.5 |
| G11b | Division parts: a plane drawn from a set, a division side (`RandomSide`, `CanonicalSide`) and a `daughter` index (model-specs README §2.4) | 07, 08 | P6.4a, model-specs README §2.4 | W2.3 |
| G12 | SBML import or a Catalyst extension | the Andasari conformance test only (optional) | none | verify the existing SBMLToolkit/Catalyst route (U6, #178), as D-030 names both (D-388). Off the critical path. The license limit of #178's preflight still applies: the Catalyst extension was dropped on 2026-10-17 (`research/field-compiler/build/HANDOFF-backup.md:51,104`, in the ecosystem tree), and D-256 keeps AGPL packages out of every `Project.toml` |

### Wave 0: independent of the lifecycle pipeline

**W0.1 FULL runner cost estimate.**
- What: fix the cost estimate of `lib/PottsModels/reproductions/data/14/run_full.jl` to
  include the recorder and memory-bandwidth contention. It gives 19.4 h for 14a, 4-5 times
  too low (D-347).
- State: merged 38d9468e (2026-11-27). The qtier stage measures a load factor (a recorded
  run on every thread, all busy) and the FULL stage prints the expected time and a
  list-scheduling upper bound; launch the qtier stage with the FULL stage's `--threads`. A
  24-thread probe on 2026-11-27 gave 14a 3.8 days (at most 4.5) and 14b 2.1 (at most 2.7).
- Unlocks: honest machine-time plans for W6.1 and later FULL runs. Done when: the estimate
  is within the measured range on the PC (`~/lpwork/full-14/`, outside the repo).
- Size: under 1 build cycle, no A/B. Risk: low.

**W0.2 One path: remove the checkerboard inline cutoff.**
- What: remove `inline_max_blocks` (`lib/CorePotts/src/checkerboard.jl:482`, default at
  `:438`): one threaded launch, and coloring phases always defer to `serial_pass!`
  (`checkerboard.jl:248`). It fixes a correctness divergence: with deferred copies (`Global()`
  without a window, cell-scope `pieces` or `largest_piece`) the inline and threaded paths
  decide differently, so results depend on the lattice size and the thread count. The
  docstrings (`checkerboard.jl:46`, `algorithms.jl:192`) and DECISIONS disagree on
  reproducibility. The divergence was found by reading the code, not by a run.
- State: ruled 2026-11-23 (`~/lpwork/one-path-audit/README.md`) and D-343. Done on branch
  `lp/cb-one-path` (2026-11-27): the cutoff is removed, and a run confirmed the divergence
  before the fix. The regression test and both docstrings are in; the CPU A/B is pueue task
  1866. Phases launch in fixed workgroups of 256 blocks (D-343 amendment; multi-thread
  timing pueue 1871). The `threads` keyword is removed (user ruling 2026-11-27). ROCm A/B
  pueue 1873: cost accepted by the user. Merged into `monorepo` 2026-11-27 (local).
  Exception: cluster-total and cross-cell models stay reproducible only on one
  Julia thread (D-354; since D-370 every CPU run on more than one thread).
- Unlocks: new models with deferred copies do not inherit the divergence.
- Done when: a regression test (L = 800 with `region = 2`, `Global()` without a window, 1
  against 4 threads, `window = 2` as the control), both docstrings fixed, an A/B.
- Size: 1 build cycle, 1 A/B. Risk: CPU results change for deferred-copy models.

**W0.3 G7: `Pre(x, k)` on cell variables and windowed means.**
- State: merged 2026-11-27 (c7d7ea99, review fixes a4f59c78). Cell lags read their ring, or the
  current value for a cell made since the last push (a birth stamp per ring); a daughter
  starts fresh history and the mother keeps hers (D-355). `window_mean(x, n)` includes the
  current MCS. A lag may sit inside a fold over cells.
- Unlocks: 14c (with `var` and a `@terminate` callback). Needs: nothing; lags and windowed
  means run between sweeps, so copies never read them mid-phase.
- Done when: lags and windowed means tested against a host oracle; the refusal removed.
- Size: 1 build cycle; an A/B only if the generated code of existing models changes.
  Risk: history buffer layout on the device.

**W0.4 G3 with E2: proposal laws.**
- What: `UnlikeNeighbor`, Hastings acceptance and `attempts = k` (E2). The checkerboard notes
  of P6.4b predate D-271; Hastings with `skip_interior` is D-332 Q5.
- State: merged into `monorepo` 2026-11-28 (local; CPU A/B pass, D-358): `UnlikeNeighbor`,
  `MetropolisHastings` (algorithm-only) and `attempts = k`, on `SequentialCPM`,
  `skip_interior` and `CheckerboardCPM` (CPU and ROCm). The Hastings ratio is checked
  against the exact Boltzmann law, with plain Metropolis as the negative control.
  `skip_interior` needs no n/n′ factor (D-358 corrects §5.10). Open: a `source`
  predicate; the foam reproduction still uses the uniform law.
- Unlocks: Bauer 2007 (the law), FBCA (`attempts = 4`), Graner-Glazier in the paper's MCS.
- Done when: the D-332 Hastings ratio checked against a detailed-balance oracle; E2's
  acceptance lines.
- Size: 1 build cycle, 1 A/B. Risk: Q5 (the global boundary-site count under
  `skip_interior`).

**W0.5 G11a: small folds `argmax`, `only`, `var`.**
- State: merged into `monorepo` 2026-11-27 (7f841a0f, local). `only` and an empty `argmax`
  set a status bit and end the run with Failure; existing generated code is unchanged. A
  ROCm miscompile of a guarded keep-first loop (`cnt == 0 || isless(...)`) is avoided by a
  branch-free step; minimal reproducer `~/lpwork/small-folds/rocm_min.jl` (not filed;
  retest after the KA 0.10 / AMDGPU upgrade).
- Unlocks: Bauer 2007 (the tip), 14c (`var`). Done when: each fold checked against a host
  fold. Size: under 1 build cycle, no A/B. Risk: low.

**W0.6 Cluster roots in the CPU checkerboard's conflict scan.**
- What: D-354's narrow cluster-root rule, built into the conflict scan of the time. A
  compile-time flag is set when a copy-time expression reads cluster
  aggregates (`clusters(k)` energies, or any copy-time expression that names
  `cluster_volume` or `cluster_surface`, such as a cell-scope `@sweep` temperature) or
  when the commit adds non-integer floats to them. With the flag on,
  `_phase_conflict!` also claims the cluster root of each cell a block's copies can change
  (a second stamp array). The serial list keeps one segment per block, so the serial pass
  runs in (block, draw) order without a sort.
- Why: with the inline cutoff removed (W0.2), two blocks of one phase can read and add to
  one cluster's totals at once, so a copy can read a cluster total that another block is
  changing (W0.2 review, 2026-11-27). The claim makes every read of a cluster total exact.
  User approved building it 2026-11-27.
- Needs: W0.2 merged.
- Done when: the `_phase_conflict!` unit test defers the expected items with the flag on
  (their phases run inline); a negative control with the flag off differs; models without
  the flag keep their A/B numbers; no cross-thread-count test (D-359). The device stays
  lockless (D-354).
- Size: 1 build cycle, 1 A/B on cluster models only, 1 A/B for the per-block segments.
  Risk: more deferred copies for large clusters.
- State: merged into `monorepo` at 925f38a7 (2026-11-28, local; CPU and ROCm A/B pass; CPU A/B rerun on the final commit, pueue 1907: pass, 0.980 to 1.002). The flag is
  `Footprint(; cluster_roots)`, set from the compiler's cluster facts; the root stamps are
  CPU only. The unit test checks hand-built and 200 random layouts; with the flag off, a
  split cluster runs no phase inline. Recorded evidence, not a test: a 1024² compartment
  run at 4 threads matched the 1-thread state in 10 of 10 runs with the flag on and in 0
  of 10 with it off. Generated code of unflagged models is unchanged. CPU A/B of the claim,
  pueue 1877: pass (compartments checkerboard 1.0019, Fortuna checkerboard 1.0006). The
  per-block segments await their A/B. Details in the D-343 amendment of 2026-11-28.
  Superseded by D-370 (2026-11-30): the scan, the flag and the root stamps are deleted, and
  cluster totals are read live on the CPU as on the device. The serial segments stay.

**W0.7 CPU checkerboard: no gain from threads.**
- What: find what is serial per phase on the CPU checkerboard, then fix it. 2D
  Graner–Glazier 576² (5184 blocks per phase, 21 workgroups) runs at 34-35 ns/site at 1, 4
  and 8 threads (pueue 1871, D-343), so the per-phase work outside the launch dominates.
  Candidates: the host `_phase_conflict!` scan and the cost of each launch (task spawns and
  the barrier).
- State: found 2026-11-27 (W0.2 review). Cause found 2026-11-28 (profile in
  `~/lpwork/rl1/NOTES.md`): in 2D Graner–Glazier 288² to 1152² every phase has a cell
  shared by two work items, so `_phase_conflict!` runs every phase inline on one thread.
  The scan (0.3 µs per phase) and the launch are not the cost. Priority rounds (`lp/rl1`)
  were parked (D-363). Read sets joined the shared-cell check (D-363, merged b4a6bce7, 2026-11-29).
  A component schedule (conflict groups run as parallel chains, design note
  `research/cb-scaling/design-note.md`) was built exact on `lp/cb-components` and parked
  on 2026-11-29 (user ruling): Graner–Glazier 1152² went from 33.6 to 20.0 ns/site at 8
  threads, but Fortuna ran 1.75× and Merks 2008 2× slower at 4 threads, because their
  large cells join each phase into one group. Its exact side gains (single-task path,
  frozen sites, null filter, copy-zone claim; D-368) merged 8c748c7d on 2026-11-29:
  Fortuna 39.2 to 29.8 and Wortel Act 26.9 to 14.2 ns/site at 4 threads.
  Thread scaling comes next from the CPU lockless path, after a tier-2 kinetics check.
  Tier 2 passed on the probe (`~/lpwork/lockless-cpu/README.md`, 2026-11-30), and the
  user ruled the CPU lockless at every thread count (D-370, branch `lp/lockless-cpu`,
  2026-11-30): the scan, the inline phases, the one-task path and the cluster-root and
  `other_cells` claims of W0.6 and D-368 are deleted, and every CPU phase is one launch.
  Quick check on Graner–Glazier 576²: 8.2 against 32.3 ns per site and MCS at 8 threads,
  6 % slower at 1 thread. Integrated with `lp/lc-pipeline` (`3c7869741`) and `lp/lc-compile`
  (`3f011aadf`) on `lp/w18-integrated` and merged into `monorepo` (2026-12-01; `74c2cbab5`).
- Follow-ups (D-370):
  - Done in #316: tier 2 rerun on the CPU under KernelAbstractions 0.10's PoCL backend. No
    comparison of the port against KA 0.9 or against one thread failed. The mean squared
    displacement of the case `act` at 8 threads was undecided (0.955 [0.935, 0.975] against
    one thread).
  - Done in #316 (D-403): Polyester is removed. LatticeFields' host loops run on the thread
    team that KernelAbstractions uses.
  - A device tier 2 for models whose copy step reads other cells, since a device exposes 41-73 % of
    decisions to a conflicting commit in the same launch. Done for the rods model on
    ROCm (2026-11-30, D-370): pass on all 14 observables. Still open: cluster totals
    (compartments) and folds over the cells on a device.
- Done when: a per-phase profile at 1 and 4 threads names the cost; after the fix, 576² and
  larger runs faster at 4 threads than at 1, measured in the ab lane.
- Size: 1 measurement, then 1 build cycle and 1 A/B. Risk: low; re-measure after
  KernelAbstractions 0.10, whose CPU backend changes the launch cost.

### Wave 1: the lifecycle pipeline

Branch `lp/lc-pipeline`, building @8eca3ddc (2026-11-26), 80 commits ahead of `monorepo`
(merged `monorepo` at b7ff47e3). Design: `research/lifecycle/design.md` and
`assembly-plan.md` in the ecosystem tree. Rulings: D-351, D-352. It replaces the one
KernelAbstractions planner (c92882dc, D-332). Every G1 rule and P6.13 is built inside it.

Done so far on the branch (verified 2026-11-27, read): allocation by reduce-then-scan and the
two-pass site walk with boxes as primitives with oracles (design §6 steps 2-3); the end-to-end
slice for division, removal and transition (`_pipeline_slice`,
`lib/CorePotts/src/lifecycle_pipeline.jl:68`; review fixes 32212398); nine launches per round
(2f23f828); stage arguments that follow the integrator, which fixes the planner after a device
`deepcopy` (ba3e4d74); the identity check of converted-once arguments (b0043e46,
`launch_args.jl`); the pipeline only on backends with 64-bit atomics (15523e40). The
`deepcopy` fault stays on the old planner, found 2026-11-26: it keeps the state's cell
columns (`cols`, `links`) from `init`, and GPUArrays copies a device array at each reference,
so after a `deepcopy` of a device integrator the copy's planner holds the original's columns.
It goes when the old planner is removed (W1.8).

Status 2026-11-29: the pipeline is the only lifecycle path (16290cc9; `_pipeline_slice` is
gone) and the old planner is removed on `lp/lc-pipeline` (`lifecycle_planner.jl` deleted,
with the `fused_lifecycle_max_sites`/`fused_lifecycle_max_cells` keywords and
`benchmark/launch_cost.jl`), so the `deepcopy` fault above went with it. A `@convert` pass
with an exact write type (`Rational`, ...) still runs the older pass in `convert.jl`.

The slice still excludes: pieces, Euler, `@convert` (`_CV_FROM`), custom
`rebuild!` and frozen predicates, weighted relations, backends without 64-bit atomics,
models without `:m1`, non-Int32 ownership, lattices of `typemax(Int32)` sites or more,
non-integer surface and contact, and asymmetric relations.
(Status 2026-11-29: every exclusion is lifted: W1.4, W1.7, the paired words on every
backend 6315149d, wide lattices 34ee4a91, `@convert` with pieces, cluster surfaces and
weighted counts 19cee6c5.)

| Item | What | Size, risk |
|---|---|---|
| W1.1 | Record targets with an add-or-set fold, and a deterministic many-into-one fold (many events into one target in a round, as in Jiang). Integer targets may use atomics (`parallel-mechanisms.md:104-105`); float or generic targets need an ordered per-target reduction. This conflicts with the Euler note "two conversions sharing a `to` set the status" (`assembly-plan.md` §2.4); resolve it here. Merged into `lp/lc-pipeline` at ee7dde6d (2026-11-27, review OK): the Euler note is withdrawn; an add target changed by a walked event in the same round makes the round invalid, so the producer must prevent it (`assembly-plan.md` §2.1). Follow-up: the 3D pass-1 kernel spills heavily on ROCm (192 VGPRs, about 1600 VGPR spills, with or without targets); a lighter pass 1 is open. | 1 build cycle. Risk: the ordered reduction's cost. |
| W1.2 | Walk trackers: site sums and minima as declared trackers, weighted surface, Euler, site minimum (D-352 ruling 14). Merged into `lp/lc-pipeline` at 54a3f471 (2026-11-27, review OK). | 1 build cycle. Risk: pass-1 cost bar (D-351 ruling 13). |
| W1.3 | Clusters: the gated re-rooting pass and the cluster surface (D-352 ruling 14). Also: a rule index with separate division and transition fields, which lifts the refusal of `@transition` with `@divide clusters(…)`; and the set-target hazard for cluster members (the target hook runs before the walked prefix is known, `assembly-plan.md` §2.1). Merged into `lp/lc-pipeline` at e6cf86c0 (2026-11-28, review OK; D-357: a cluster divides whole or waits whole, so the walked prefix ends at a cluster boundary; the root takes the first daughter, members follow in id order). | 1 build cycle. Risk: the no-O(C) exception's cost. |
| W1.4 | Pieces with declared trackers. Merged into `lp/lc-pipeline` at eb872383 (2026-11-28, review OK): pieces are labeled in the walk after pass 2 (4 launches); declared `SiteSum`/`SiteMin` replace `rebuild!`; the custom `remake_frozen` hook is removed (D-360). Open: the labeling costs 1-4× the rest of the walk on busy rounds (hook by atomic min, no find before union; a faster labeling is a performance item); `@convert` still refuses pieces. | 1 build cycle. |
| W1.5 | `@convert` as a per-site rule with speculative slots (D-351 ruling 2, D-352 ruling 14). Merged into `lp/lc-pipeline` at 3a4e2575 (2026-11-27, review OK; D-356: decide then allocate, chains and cycles in one round, Int64 serials; both paths give slots in `from`-id order). Open: the Metal form (W1.6); confirm the pass for the device `@convert` fixtures and `ownership_delta_tests.jl`, then drop the planner's pass (W1.8); leftover phase IDs in comments and item names (`src/codegen.jl`, `src/compile.jl`, `src/lower.jl`, `src/problem.jl`, `test/cell_refs_tests.jl`, `test/ref_helpers_tests.jl`). | 1 build cycle. Risk: Fortuna's results; its FULL runs come after every planned feature (W6.1). |
| W1.6 | The Metal paired 32-bit form for every stage (D-342). Unverified on Metal; tested here with `_FORCE_PAIRED[]`. | 1 build cycle. Risk: no Mac. |
| W1.7 | Lift the remaining exclusions listed above. Merged into `lp/lc-pipeline` at 82f618b2 (2026-11-28, review OK after two rounds): Euler columns (signed or float), any ownership integer type in the walk, weighted and float surfaces and counts, optional cluster columns of any number type; cluster totals and transition rules read the pre-round state (D-361: a rules launch after pass 2, before the labeling and the fold); `generation` and `birth` of another cell allowed in transition values. Still on the planner: Metal, `typemax(Int32)` sites or more, `_FLOAT_ATOMICS` (status 2026-11-29: lifted by 6315149d and 34ee4a91, and the planner is removed; `_FLOAT_ATOMICS` stays a negative control of the pipelines and the exact-write `@convert` pass). Open: `@convert` still excludes pieces and cluster surfaces; no test of a model with both a transition rule and pieces (14 launches per busy round). | 1 build cycle. |
| W1.8 | Done and merged into `monorepo` (2026-12-01): `lp/lc-pipeline` (`3c7869741`), `lp/lc-compile` (`3f011aadf`), and `lp/lockless-cpu` (`74c2cbab5`) integrated on `lp/w18-integrated`. Verified targeted CPU+ROCm suites; Stage 1 CPU + ROCm A/B (`divisions_100.rocm` 0.8980, `openvt_reference_100.rocm` 0.9635, `akeeb_99x60.rocm` 0.9748, `compartments_100.rocm` 0.9992, `wortel_act_100.rocm` 0.9993, `openvt_monolayer_100.rocm` 1.0411, `fortuna_80.rocm` 1.1066); GPU-first / `_kind_bit` `v5` rulings applied (KA 0.10 conditions logged above). Stage 2 A/B, full gate, and final review skipped by user permission (2026-12-01). | Done (2026-12-01). |
| W1.9 | P6.13 division log (D-350, D-373) on the pipeline. Merged 2026-12-02 (`36ca2af3b`, #145; issue #96): a device log of `(kind, mcs, parent, daughter)` records at the serials' block offset, drained at the host read points; `division_log(sol \| integ)`, `PottsSolution.divisions`, `lineage(sol)`; checkpoint format 3 carries the records. Open: the paired A/B (`benchmark/ab.jl`, after review) and the event-heavy case's drain count; a model-level log declaration (follow-up to D-373 Q1). | 1 build cycle, 1 A/B. |
| W1.10 | Share the converted-once launch arguments (`_LaunchArgs`, `lib/CorePotts/src/launch_args.jl`) and their identity check through `LatticeFields.Exec`, so the sweep, field and lifecycle launches use one form. Proposed 2026-11-26. | 1 build cycle, 1 A/B. |

Unlocks: G1a-G1c, P6.13, every lifecycle model. Done (2026-12-01): W1.8 integrated and merged into
`monorepo` with the old planner removed (Stage 2 A/B, full gate, and final review skipped by
user permission).

**W1' G1a front end: `@transition` and `@retire` to the medium.**
- State: merged into `lp/lc-pipeline` at 6c1cd981 (2026-11-27, review OK; branch `lp/g1a-front`).
  `@transition`, `@retire` and their public functions; kind names as targets; a transition
  value may not read at another cell a column another transition sets, a reference through a
  reference, or a tracker. Refused: transitions with `@divide clusters(…)` (lifted in W1.3);
  `rand(Bernoulli(p))` (use `rand() < p`).
- Needs: a branch off `lp/lc-pipeline`; merges after W1.8. Unlocks: Jiang (with G1b), Bauer
  2009 and 2007, FBCA, item 11.
- Done when: both rules in the DSL with oracle tests on CPU and ROCm; component state across a
  transition per D-348.
- Size: 1-2 build cycles, 1 A/B. Risk: the MTK front end for kind-scoped components.

### Wave 2: lifecycle rules for Jiang, Bauer 2009 and Bauer 2007

| Item | What | Needs | Unlocks | Size, risk |
|---|---|---|---|---|
| W2.1 G1b | `@retire … sites => ref`, chains (four pointer-doubling steps, or one lane per chain of up to 16 links), longer chains and cycles to the medium and counted; collective targets in cell order (P2); the moment pre-stage (D-344) | W1.1, W1' | Jiang 2005 | 1-2 build cycles, 1 A/B. Risk: the ordered target reduction. Merged 6c46edbc2 (#169, D-376): one lane per chain, a held second round for D-344 (user confirmed). |
| W2.2 G1c | `@create` from owners not in an event, its own round after retire and divide (D-345); producer entries in the scan; donor deltas | W1.8, W1' | Bauer 2009 | 1-2 build cycles, 1 A/B. Risk: donor volume bookkeeping. Merged 2026-12-07 (`e9f34fe01`, #182): `@create … at = Sphere(center, r)`, a serial stage after the last round; busy owners keep their sites, and so do frozen sites by default (`frozen = :skip`; `:overwrite` takes them). |
| W2.3 G11b | Division plane from a set, `RandomSide`, `CanonicalSide`, a `daughter` index. | W1.8 | Bauer 2007, FBCA | 1 build cycle. Merged 2026-12-07 (`e9f34fe01`, #182): `along = rand(set)` or a tuple of cell-scope expressions, one plane and one side per domain; `side = RandomSide()` is the default (CompuCell3D, AUTHORING §12.7). |
| W2.4 | State-oriented division planes. **Done** (W2.4, PR #196, D-384): `along = normal(v)` of a cell vector and a plane and a side per `@divide` rule (by kind, or `CorePotts.RuledPlane` by rule). Both follow-ups are merged: zero and NaN normals (D-385, #205) and cluster planes that read model-scope variables (#201, #289). | W2.3 | AUTHORING §12.7 | 1 build cycle. |
| Models | Jiang 2005 (06), Bauer 2009 (05), Bauer 2007 (07), item 11 (11a): each a model branch with its page, tests and FULL record | their gaps; item 11 needs only G1a and the count trackers (D-346) | shipped models | 2-3 build cycles each. Risk: calibration of unstated parameters. |

Item 11's UNRESOLVED points are simulation screens at build time (D-346), each documented in
the deviation table: how interior cells survive ITG-off apoptosis (two readings), the Wnt
form, the derivation of T_RTK, the J neighbor order (4 or 5), and the effective D and
substeps. Findings: `~/lpwork/item11-re/README.md` on the PC; summary at the top of spec 11.

### Wave 3: per-cell operators and neighbor-site writes

FBCA, the FBA operator and the random-order write-back are deferred until after the paper
(D-387, #202). W3.1 keeps its per-cell part and no longer holds W6.1.

| Item | What | Needs | Size, risk |
|---|---|---|---|
| W3.1 G2 (#106) | Per-cell operators in the `operators` phase (empty today, `docs/src/manual/sweep.md:59`; no per-cell operator or `uptake` in `src/` or CorePotts); `uptake`, `secrete`. Built on demand, when Bauer 2009 (05) or Bauer 2007 (07) needs per-cell uptake (D-387). | none | To be re-estimated for the narrower scope (with FBA it was 2 build cycles, 1 A/B). |
| W3.2 G8 | Copy-time writes into neighbor sites, sequential and checkerboard forms in one item. The parallel form widens `region` by the write radius (`parallel-mechanisms.md:726`). | none (the full 08b loop is deferred with FBCA, #202) | 1-2 build cycles, 1 A/B. Merged in PR #192 (`D-378`): one relation at `target`; spacing `r + w` with `reach` `read >= write`; tier 2 minimal case passes (`CheckerboardCPM()` and `parts = 2` within 20%, half-shift control fails); CPU A/B passes (0.9911–1.0056, margin ≤ 1.0314), ROCm A/B 12/13 pass (`graner_glazier_72.rocm` UNREADABLE 1.0368 within bimodal control range [0.9690, 1.0581], fastest medians 76.26 vs 76.66). The full 08b loop is deferred with FBCA (#202). |

### Waves 4 and 5: Starruß and Zajac

`CheckerboardCPM` reads other cells live on the CPU and the device (D-370): angle terms,
link energies, cluster totals and D-330 drive reads included. RL0 (the read-layer design,
f5597dea) is history; RL1 and RL2 are retired by D-389 (#174). INTERNALS §1.5 states the
live reads and the `GlobalBoard` connectivity semantics (window convergence, the deferred
decision of a search without a window); §1.6 places the sweep in the MCS.

| Item | What | Needs | Unlocks | Size, risk |
|---|---|---|---|---|
| RL3 | The per-pair contact store. **Done** (W5.3c G6b, PR #194, D-383): built on the lockless checkerboard without RL1. | none (was RL1) | G4b, G6 | 1-2 build cycles, 1 A/B. |
| W5.3 G4 + G6 | Moment-tensor terms (**done**, W5.3a G4a, PR #193, D-381; CPU gate and ROCm `GPU` gate at merge, no A/B: existing models' sweep code unchanged); interface energies (**done**, G4b, W5.3d #173, #224, #231, #239: the mean contact point is the provisional default, with a per-link reference in the tests only, D-386; open on a device: #242); `neighbors(c)` and `common_surface_area(a, b)` (**done**, #234, D-392) | RL3; exact pair trackers (R11b) | Zajac | 2 build cycles, 1 A/B. |
| Models | Starruß 2007 (13), on `SequentialCPM` and the lockless `CheckerboardCPM` (D-370); Zajac (12) after W5.3 | as listed | shipped models | 2-3 build cycles each. |

The MCS times quoted earlier for a device launch-cost estimate (WortelAct 603 µs, OpenVT 737 µs, Fortuna
3284 µs, `research/lifecycle/boxes.md` §6) were measured before the sweep-arguments and
minimum-image merges and are stale (2026-11-27). The host floor of an empty launch is about
1.8 µs on ROCm.

### Wave 6: the Fortuna FULL runs

After every feature item of Waves 0-5 has merged (D-353; RL1 and RL2 are retired,
D-389), except W3.1, which is built on demand (D-387). Model builds of other paper
models and the items off the critical path do not hold it.

| Item | What | Size, risk |
|---|---|---|
| W6.1 | Fortuna 14a and 14b: FULL runs and reproduction page, only after every feature item of Waves 0-5 has merged, at that commit, with commit and Manifest recorded (D-347, D-353). Stage 1 on 2026-11-27 at e25bdf59, informational and redone then: the tier check passed with c = 0.1, all 13 checks (mean displacement 20.56 against bound 20, a thin margin); a 14b trial ran end to end. Cost projected from a per-attempt time measured with 24 runs at once (CPUs 0-11, 16-27), not an observed run: 14a 3.2-4.2 days, 14b 1.8-2.3 days; SMT adds nothing; peak memory about 18 GiB with no saveat. Evidence and wrappers: `~/lpwork/full-14/` on the PC, outside the repo. Done when: the FULL record with commit and Manifest in `reproductions/data/14/`, videos in a release, `reproductions/14_fortuna.jl` and its tests pass. | 1 build cycle for the page, plus about 5-6.5 days of machine time. Risk: machine time against A/B windows and gates. |

### Off the critical path

| Item | State | Notes |
|---|---|---|
| G1d `@discrete_events`, `@terminate`, E4 (P6.4c, D-162; #123) | designed; D-332 Q1 ruled 2026-12-09 (D-387) | Kept in the plan (D-349); models use callbacks meanwhile (`CallbackSet(edge_guard, stop_at_cells)`). Q1: the stop is exact to the MCS by default; on a device the host reads the terminate flag once per MCS, only for models that declare `@terminate`. An optional keyword (working name `check_every = k`) checks every k MCS; the run stops at the first checked MCS after the condition holds. |
| U3 stochastic intracellular components (#175) | ruled 2026-12-09, not started (D-388) | Fixed-step Euler-Maruyama, Milstein and tau-leaping in the batched cell kernel on the counter RNG. JumpProcesses serves as the symbolic front end and the CPU test oracle, not the runtime; the item needs its own bounded Poisson sampler (research notes on #175). |
| U6 SBMLToolkit/Catalyst route (#178) | ruled 2026-12-09, not started (D-388) | Verify the existing route, as D-030 names both packages (G12). The license limit of #178's preflight applies: D-256 keeps AGPL packages out of every `Project.toml`; the plan picks one of the options on #178. |
| KernelAbstractions 0.10 | **Done**: merged 2026-12-18 (`7f1714d48`, #316, D-403), with the #240 close-out (`990cce42a`, #317, D-404). W1.8 conditions 3 to 5 are 0.6 work (D-403). `lp/ka010` was only the guide. | History, written before the merge. Status of `lp/ka010` (2026-11-27, second review 32494667): KA 0.10.9, KernelInterface 0.4.7, AMDGPU 2.13.0 (no ROCmDeviceLibs_jll), Metal 1.12.1; JumpProcesses from a pinned commit. `Exec.launch_argument_bytes` (D-335) is redone on `KernelInterface.argconvert`. Host time per sweep launch on ROCm 1.8-2.6 µs, against 5.5-6.3 µs on `monorepo`. Two PoCL bugs are marked broken in tests (KernelAbstractions.jl#996, pocl#2418, fix in pocl#2419; SPIR-V `OpPtrEqual`, llvm-project#246540, KernelAbstractions.jl#997). ROCm full GPU gate green; ROCm A/B run after the one-CPU harness fix (0d6981e4; D-341 on `lp/ka010`). Merge held only for a JumpProcesses release that allows KA 0.10 (temporary `[sources]` pin to JumpProcesses PR #684); JumpProcesses 10.2.1 now allows it. Regressions accepted (user ruling 2026-11-27; the A/B envelope of 2026-12-14, wortel ≤ 1.16× and graner ≤ 1.08×, is in D-403): wortel +13 ns/site (the early `LoopFullUnrollPass` of GPUCompiler 2.23+ unrolls a generated gather loop; `@unroll 1` on it, `lp/ka010-unroll`@3c47676f, was dropped; no upstream issue exists for it) and graner +5-6 ns/site (cause unknown). JuliaGPU/GPUToolbox.jl#47, JuliaLang/julia#65310 and a comment on JuliaGPU/CUDA.jl#3060 are not about these regressions: they report the ~7 ms stall of `cooperative_wait` and `Base.Event` in a process with one CPU, the one-CPU A/B harness problem (D-341). Its merge closes the device libraries 7.0 item (the ROCmDeviceLibs_jll hold of D-295; KA 0.10 rulings 2026-11-24, D-338) and fulfils D-256 item 4 (the KA 0.10 bump as its own change). At the merge, `lp/ka010` predates the checkerboard's fixed workgroup (D-343, `BLOCK_GROUP`): try `nothing` (the workgroup size KernelAbstractions picks per kernel) on every backend in place of the constant, and time the small 2D gate cases at 1, 4 and 8 PoCL threads against the constant; keep whichever is faster as the one form. **Conditions logged 2026-11-30 (W1.8):** (1) treat PoCL as a multi-lane device (`M > 1`, `_scan_lanes(backend, tile) = tile`, open workgroup + probe) in `AllocationScan`/`SiteWalk`, not `M == 1` (PR 1: the CPU runs these barrier kernels with exactly 2 lanes and refuses 1, KernelAbstractions.jl#996; D-403; probe-sized CPU lanes wait for 0.6 with conditions 3-5); (2) drop the `M == 1` static `::CPU` form (`_lane_kernel`/`_lane_size`) only once PoCL replaces KA's `CPU()` or KA 0.10's `CPU()` stops heap-allocating open-workgroup launches and `@private` memory in `_walk_boxes!` (if `CPU()` stays supported and still allocates, keep `Val(1)` for `::CPU` rather than weakening allocation tests; PR 1's 2 CPU lanes leave `Val(1)` unused on the CPU, so the CPU zero-warm-allocation rows of `benchmark/gate.jl` for the lifecycle cases are this condition's check, pending); (3) re-benchmark `_kind_bit` `v5` vs throw-free forms on KA 0.10 + AMDGPU/PoCL, and target packing/reducing `gpu_block_kernel!` arguments to relieve the 128-SGPR limit rather than relying on LLVM's noreturn-branch split. |
| One path: KernelAbstractions on the CPU everywhere (#119, 0.6) | partly done in #316 (D-403), the rest unblocked | Done: Polyester is removed, and on the CPU the checkerboard's serial pass and re-centering are KA launches. Left: the `::CPU` methods of `_device_copy!` and `_device_fill!`, `_lcc_quiet(::CPU, …)`, the two cell-reduce run lengths and the two mask clamps (#119 has the list; a fused host clamp was slower in #319 and needs a new decision). The ruling, as written on 2026-11-23: One CPU executor: delete the host twins (the serial pass and recenter in `checkerboard.jl`, the `::CPU` methods of `_device_copy!`, `_device_fill!` and `_quiet`), one cell-reduce run length (`_CR_RUN_HOST`, `_CR_RUN_DEVICE`, `lib/CorePotts/src/spatial.jl:352-353`), replace the LatticeFields host executor (`HOST_GRAIN`, `lib/LatticeFields/src/exec.jl:30`) and its Polyester `@batch` loops (whose spinning workers hold the threads the checkerboard's KA tasks need; D-370). One mask clamp: fused into the mask launch on every backend, one KA kernel for the rest (today fused on a device, `_clamp_device!` or `_clamp_host!` otherwise, `lib/LatticeFields/src/problems/group.jl:1657`, ruled 2026-11-29). After KA 0.10 (user ruling 2026-11-24 on the KA 0.10 migration audit), whose CPU backend runs on PoCL (D-338), subject to the `M == 1` allocation check above. A/B. |
| One path: two-word site pick | ruled 2026-11-23, not started | Delete `PICK_ONE_WORD_MAX` (`lib/CorePotts/src/rng.jl:231`). A/B. |
| One path: integer minimum image in the compiler | found 2026-11-26, not started | `_minimum_image_axis` (`src/lower.jl:560`, called at `:251`) keeps the sign on ties, unlike `min_image`'s `+n/2`. Use one form; check the generated code on ties. |
| One path: later rulings | waiting for rulings | The emit index strategy, `_hoistable`, `solver_type = :auto` (`~/lpwork/one-path-audit/README.md`). |
| One path: one implicit solver path | ruled 2026-11-29, starts after the lifecycle pipeline merges | The matrix-free `JacobianOperator` is the default `jac_prototype` on every backend (today only on a device; the host forms a dense Jacobian, `lib/LatticeFields/src/problems/sparsity.jl:600`); `sparse` and `jac` stay explicit host-only choices, with the refusal no longer called a hardware limit. One CG loop on device scalars for any operator and preconditioner, which compiles to the fused program for a lattice operator with a multigrid preconditioner (today the fused `FieldSolver` CG and `Krylov.cg` differ in stop test, start and `maxiters`, `lib/LatticeFields/src/solvers/linearsolve.jl`, D-290); a non-symmetric cycle is refused. Check `LatticeGMRES` for the same split. A/B. |
| Sweep on Metal: buffer residency | unverified (D-339) | Verify on a Mac with `MTL_SHADER_VALIDATION=1`. The Metal residency hook is withdrawn (user ruling 2026-11-26; D-340, which exists only on `lp/ka010`): if residency fails, the fix must be backend-neutral. |
| Device libraries 7.0 doubles | closed 2026-12-18 (D-403) | AMDGPU 2.13 does not use ROCmDeviceLibs_jll, so the `~6.2.1` hold of D-295 ended with the KA 0.10 merge. History in the field-compiler row below. |
| P6.0cd lockless 32-bit index audit | open | See P6.0cd below. |
| Primitive library for plugin parity (#221) | planned 2026-12-09, not started | General, live, lockless primitives from which most CompuCell3D, Morpheus, Artistoo, Chaste and Tissue Forge plugins can be written as DSL. Coverage of 140 surveyed plugin rows: 75% today, 84% with #210 and lifecycle support, 95% with every primitive that fits. Order (maintainer, 2026-12-09): #172 and the §12 one-liners (#216) first; then lifecycle trackers #213, #214, #215; then #175 and the membrane field #217; then I/O #218 and small primitives #219; #210 when a model needs it. Not to build: swap and CA moves, copy-time link creation (#220). |
| Local-moment primitives (#210; gate #211) | reviewed 2026-12-09, not started | Per-site integer counts of ownership over a radius-R ball (P1), a stored `boundary` statistic (P2), and site energies on them such as interface curvature and bending (P3). No paper model needs them. Every primitive must be live and lockless and run on `SequentialCPM` and `CheckerboardCPM`, CPU and device, from one source (D-389). The bar is exact in the D-370 sense, not strict per-copy exactness (maintainer, 2026-12-09). P3 waits on #211's go/no-go. Per-cell sums (P4) need fixed-point integer accumulation to avoid drift; pair-resolved sums (P5) need a definition at triple junctions. Lifecycle support is unresolved for all of them. |
| Ergonomics E3, E5-E10 | open; E7 partial | E3 (`capacity`), E5 plot shortcuts, E6 time to first run, E7 error messages, E8 getting started, E9 `coming_from.md`, E10 docs polish. Rows under "Ergonomics" below. Docs-only rows (E6, E9, E10) need no A/B. |
| P6.4a, P6.4d (staggered `Tiling`) | partial | Rows below. No remaining paper model needs a staggered `Tiling`. |
| After the paper; `DivKGrad(:harmonic)` twin; upstream issues | open | Rows under "Field compiler" below. |

### Deferred until after the paper

Maintainer rulings of 2026-12-09 (D-387, D-388). These items hold nothing in this plan.

| Item | State | Notes |
|---|---|---|
| FBCA 08a and 08b (spec 08, P6.12) | deferred (#202) | Left the paper's model list (D-387). The features it used from this plan (G1a, G3, G8, G11b) are built or planned for other models; the FBA part of G2 is the row below. |
| FBA part of G2: the FBA operator and the random-order write-back (08b p.287) | deferred (#202) | A dynamic-FBA library in its own repository (AbstractFBCModels/SBMLFBCModels I/O, one persistent HiGHS model per instance, a fixed-step stepper first), coupled through a Potts package extension. D-332 Q2 (host FBA on device runs) and the cell priority rounds go with it. |
| U5 membrane-restricted fields (#177) | deferred (D-388) | No paper model in the plan needs it. |
| U8 stochastic field noise (#179) | deferred (D-388) | No paper model in the plan needs it. The noise scale is σ·sqrt(dt/hᵈ) (correction on #179). |
| Batched device ensembles v2 (`v0.7`): `CellReduce`, explicit `FieldPhase`, `ConvertPass` / active `LifecyclePhase`, device observables (`GE8`), native batched setup & early-exit masking | deferred (milestone v0.7, #350; user ruling 2026-12-23) | Builds on `D-408` (`#330`). `CellReduce` is small and localized (`spatial.jl`, `ensembles.jl`); explicit `FieldPhase` (`ExplicitEuler` / `ExplicitMap` in `LatticeFields` + `fields.jl`) is medium; `ConvertPass` and active `LifecyclePhase` require intrusive changes to multi-stage `AllocationScan` / `SiteWalk` / pipeline caches and wait unless small-lattice OpenVT / Akeeb GPU ensembles need scaling beyond 8 HIP queues (`D-407`). `HostPhase` stays on `EnsembleThreads()`. |

### Machine time

A/Bs run one at a time in the `ab` lane on a quiet machine. The three windows this section
used to expect are finished: KA 0.10 (#316), W0.2 (the inline cutoff) and W1.8 (the pipeline).

The Fortuna FULL runs (W6.1) come after every planned feature (D-353). They run in their own pueue
group `full14` on cores 0-11 and 16-27, for about 5-6.5 days in total. No full gates run
during them (OOM risk next to the 55G gate slice). They pause around each A/B, and both
stages resume.

### Parked branches

- `lp/lc-eff`@f96b6e62 (2026-11-23): the CPU runs the lifecycle's KernelAbstractions kernels.
  D-333 exists only on this branch. 24 commits, many marked WIP.
- `lp/lc-event`@1064a9a3 (2026-11-24, contains `lp/lc-eff`): event-sized stages, per-cell
  boxes, delta trackers, probed launch sizes, longest-prefix overflow. D-337 exists only here.

Both were parked by user ruling 2026-11-24 (D-351). They are now superseded: the lifecycle
pipeline merged on 2026-12-01 (W1.8) and replaced the planner that both branches change.

### Decision queue

- D-332 Q1 is ruled and Q2 is deferred with #202 (D-387); Q3 is closed by D-389 (#174)
  and Q5 by D-354.
- Rebalancing uneven walk item ranges (design §7 ruling 11, open).

## Phase 1 — Skeleton

- [x] 7b0a81b 2026-09-29 **M1.1** workspace skeleton — root `Project.toml` `[workspace]`, `lib/{CorePotts,LocalMath,MakiePotts,PottsModels}`, `[sources]`, `.gitignore` Manifest, `CLAUDE.md` (rules from INTERNALS §5), JuliaFormatter config.
  Accept: `julia --project -e 'using Pkg; Pkg.instantiate(); Pkg.precompile()'` succeeds from a clean clone.
- [x] 7b0a81b 2026-09-29 **M1.2** LocalMath import (git subtree, history preserved) → `lib/LocalMath`; tests pass unchanged.
  Accept: `GROUP=LocalMath julia --project test/runtests.jl`.
- [x] **M1.3** (bd713f5) MakiePotts import → `lib/MakiePotts`; compiles (recipes may be stubbed against a temporary frame type until M2.10).
- [x] 7b0a81b b5bd201 2026-09-29 (`PottsParameters` moves to M3 with the compiler; native `exp` per D-029) **M1.4** CorePotts seed from FusedCPM: `CPMFunction`, `CPMProblem`, `PottsParameters`, `CPMState`, Philox4x32 (D-005), owned `exp` (D-006), `SequentialCPM`, `CheckerboardCPM` with footprint-derived stride (D-008), `PottsIntegrator <: DEIntegrator`, `PottsSolution`, status word.
  Accept: FusedCPM tests ported and green; `GROUP=Core`; JET `@test_opt init/step!` clean; AllocCheck warm `step!` = 0.
- [x] b5bd201 2026-09-29 (preflight so far covers footprint vs relation radius; extend per feature) **M1.4b** verification harness: exact transition-matrix oracle for tiny lattices (independent of production code; scheduler state lifted), TV-distance comparison; preflight rejection of unsupported algorithm × backend × feature combinations.
- [~] fe8a507 2026-09-29 (local parts done: benchmark suite, `reference/` env, Reference group; CI/Downgrade/docs deferred — GitHub is local-only per AUTONOMY §4) **M1.5** CI matrix (Core, QA, Reference), Downgrade job, docs build, AirspeedVelocity suite with Graner–Glazier; `reference/` environment (D-021) with the legacy models runnable.
  Accept: CI green on `monorepo`; `benchmark/` produces the table from `FusedCPM/README.md` numbers ± noise.

## Phase 2 — CorePotts engine (each with brute-force ΔH + seed determinism + statistical CPU/Metal parity)

- [x] 0864882 2026-09-29 (per-axis spacing moved to M2.2/M2.4 with its consumers; `Shell` is `NeighborOrder`) **M2.1** N-dimensional lattice with per-axis boundaries/spacing and neighborhoods of any order (`Moore(k)`, `VonNeumann(k)`, `Ball`, `Shell`, `Stencil`, weighted); contact + volume + surface energies; surface tracker; generic cell/site energy functions. Accept: oracle tests; Graner–Glazier reference parity (KS over 16 seeds).
- [x] 2026-09-29 (irregular domains; hexagonal geometry — MakiePotts hexagon glyphs pending) **M2.1b** hexagonal 2D geometry; irregular domains from masks/images/expressions (domain edge is a copy and field boundary).
- [x] 6e525c1 2026-09-29 (lattice units; spacing with M2.4) **M2.2** moments tracker (centroid, elongation, periodic-safe geometry); site sums and minima trackers; structured owner sums.
- [x] 6fd6998 2026-09-29 (phases are KA kernels per D-033) **M2.3** site/cell/medium/model state; history ring buffers; synchronous phase updates ~~via LocalMath stages~~ as generated KA kernels; accepted-copy affects; `ClearOnOwnershipChange`.
- [x] 8f0ac2d 2026-09-29 (Merks parity moves to M2.5: it needs chemotaxis) **M2.4** fields: explicit-rate discrete Euler stages, diffusion stencils, sub-stepping; `field_value`, gradient, laplacian primitives. Accept: Merks reference parity.
- [x] 785ef32 2026-09-29 (Merks + Wortel parity pass) **M2.5** drives: chemotaxis, Act with owner-filtered gathers and geometric-mean fold, generic `ProposalDrive`/`ProposalModifier`; authored draws inside updates and rates (stream assignment). Accept: Wortel reference parity.
- [x] 785ef32 2026-09-29 (RetireAtZero id reclamation lands with lifecycle M2.8) **M2.6** constraints: local connectivity, extinction policies, `ProposalConstraint`.
- [x] 48a43bc 2026-09-29 (contact graph is host-side; its device build is in M2.11) **M2.7** spatial queries and Cartesian ownership domains (fixed owners, immutable sites, per-face boundaries): neighbor counts, weighted contact measures, boundary-site queries, sums/means, predicate filters, interface queries.
- [x] 1c84438 2026-09-29 (D-035; seeding via host API and relationship consequences with M2.9) **M2.8** lifecycle: trigger/plan/apply; divide (principal major/minor, random plane, specified normal, external), remove, retire, create, transition; state rules; placement; conflicts; inadmissibility policies; capacity growth. Accept: OpenVT reference parity; ported CorePotts lifecycle scientific tests; invariants.
- [x] 69b0cfd 2026-09-29 (padded adjacency instead of CSR; directed/anchor links and link age via payloads) **M2.9** relationships: CSR store, energies, create/remove/retune, lifecycle interaction.
- [x] **M2.10** (bd713f5) checkpoint/continuation; `PottsSavedState` accessors; MakiePotts wired to real solutions. Accept: state round-trip exact; MakiePotts tests.
- [x] **M2.11** (f67f82c) Metal: all of the above in the GPU group; statistical parity with CPU. Accept: `GROUP=GPU` locally green.

- [x] **M2.10a** (cf898ab) compartments: compartment cells grouped under a parent; internal vs external contact energies; coordinated division.

## Phase 3 — Potts symbolic front end (spec: AUTHORING.md)

- [x] (units done; namespacing `compose` declined, D-039) **M3.1** `PottsSystem`, `@potts_model` sections and plain constructors, scoped `@variables`, `@kinds`, kind-indexed parameters, `Lattice`/relations of any order in N-D, source locations, composition (`compose/extend/flatten/@named`), units.
- [ ] (partial) **M3.2** `mtkcompile`: global-H → ΔH derivation with simplification and loop fusion (AUTHORING §4), generated `total_energy` self-check, validation, footprint analysis, CSE, scheduling; `CompiledPottsSystem`.
  Accept: `ΔH == H(after) − H(before)` on random flips for every model in `lib/PottsModels`.
- [x] 2026-09-29 (EnsembleProblem, callbacks, parity from lib/PottsModels sources; `eval_module` unnecessary: generated code interpolates function objects, user-registered functions tested) **M3.3** codegen → `CPMFunction`; `PottsProblem(sys, op, tspan)`; `PottsParameters`; SII; `remake`; `EnsembleProblem`; callbacks; `expression = Val(true)`; `eval_module`.
  Accept: every Phase 2 oracle test re-run through symbolic authoring; `remake` zero compile; Graner/Wortel/Merks/OpenVT from `lib/PottsModels` sources.
- [x] 2026-09-29 **M3.4** component imports (`@components`, D-038) and structural replacement (extend replaces updates/equations/observed by target), scoped quantities, vector quantities and vector parameters, symbolic setters, history lags `Pre(x, k)`, per-cell site reductions `integral(x)`, compound assignments with single-writer checks, diagnostics with statement + source line + remedy. (One-block declaration: the `@potts_model` block is the one declaration; plain constructors exist.)

## Phase 4 — Coupling and models

- [ ] (partial, D-038: MTK components as batched cell ODEs, Euler/RK4, CPU+Metal; model-scope ODEs and components; host adaptive/stiff integration via `Adaptive(alg)` done; DAE pending. 2026-11-16: fields are now MTK `PDESystem`s compiled by LatticePDE (D-256, D-317). The PDE discretizer stays swappable by the model author's choice; LatticePDE is ours, and a MethodOfLines backend is an option, not a replacement (D-286); the Metal part cannot run here, no Mac compute since 2026-10-20) **M4.1** `ODEComponent`/`DAEComponent` init-once integrators; batched per-cell ODEs; scheduling phases; `MethodOfLinesComponent`; Metal via `EnsembleGPUKernel`.
  Accept: Akeeb MTK-bridge targets bytewise vs discrete clock (as in `SCDPotts/research`).
- [ ] (started 2026-09-29: package + Graner–Glazier, Wortel Act, Merks, OpenVT with reference parity; Akeeb invasion ported, statistical parity vs SCDPotts pending. 2026-11-16: Akeeb is reproduced against the authors' 13,310-run data instead (P6.2b, D-142, D-143), which replaces the SCDPotts parity check (D-286); reproduction pages exist for 01, 09, 10 and 15 (`lib/PottsModels/reproductions/`); no TTFX table found in the docs) **M4.2** `lib/PottsModels`: Wortel, Merks, OpenVT, Graner–Glazier, Wortel-Act 150², Akeeb leader/follower; tutorials; tested in CI. The published-model subset (Graner–Glazier/Osborne sorting, Merks 2006/2008, Akeeb) follows `research/model-specs/README.md` (unified features G1–G21, per-model decisions §4) and ships one reproduction tutorial each per `research/model-specs/TUTORIAL_TEMPLATE.md`.
  Accept (D-048): per model, brute-force ΔH, independent drive/effect checks, invariants
  and mechanism tests with negative controls; TTFX table in docs.

- [ ] (2026-11-16: Jiang 1999 foam ships provisional, P6.4r; OpenVT monolayer, Step 3b. 2026-11-24: Fortuna 14a merged with C11, 6dfca14a, and 14b as its options, 635c525a; neither has a FULL record or a page yet; the other models are not started, see "Paper models (toward 1.0)") **M4.3** extended model library per `research/legacy-spec-adjudication.md` §3 "Models" (Mombach 3D, Shirinifard CNV, Wang 2025, OpenVT categories, Jiang 2005, Bauer 2007/2009, Zajac, Jafari Nivlouei, Starruß, Fortuna, Jiang 1999 foam, FBCA via COBREXA, hard-model set). Each: ordinary tests per D-048, plus the paper's qualitative results as mechanism tests.
  The 12 published models (Merks, Jiang 1999 foam, Bauer 2009, Jiang 2005, Bauer 2007, FBCA, sorting, Akeeb, item 11 = Jafari Nivlouei 2021, Zajac, Starruß, Fortuna/Thomas/Dal-Castel) are specified in `research/model-specs/` and built in the order of its README §6; each ships a reproduction tutorial per `research/model-specs/TUTORIAL_TEMPLATE.md` with ensemble validation against pre-registered tolerances.

- [ ] (PIFF done 2026-09-29; MorpheusML pending) **M4.4** importers: PIFF (import/export) and MorpheusML (EzXML.jl → Symbolics); run the importable part of the Morpheus model repository as a regression corpus.

## Phase 5 — Slim, docs, cut-over

- [x] ~~**M5.1** LocalMath slimming (INTERNALS §3); TTFX benchmark for 1/4/8/32-stage programs.~~ Withdrawn by D-040: `lib/LocalMath` removed from the monorepo.
- [ ] (partial, 2026-11-16: Documenter site with manual and API pages; docs CI with doctests, D-281 H3, 1109c3c0; `POTTS_DOCS_PUBLISHED=true` renders the reproductions 01, 04, 09, 10 and 15, `docs/make.jl:7`; the other published models wait on their reproductions) **M5.2** docs site (Learn / Published models / API per package). "Published models" renders the Literate reproduction tutorials `lib/PottsModels/reproductions/<nn>_<model>.jl` (structure: `research/model-specs/TUTORIAL_TEMPLATE.md`), one per published model.
- [ ] **M5.2a** MakiePotts: vector/arrow channels, relationship overlays, lineage, tensor ellipses, true-3D volume, WGLMakie, DataInspector, rerun controller.
- [ ] (partial: the repository cut-over to `PraneethMerugu/Potts.jl` was done 2026-10-01 under D-095, and the legacy repositories are archived; registration comes with v0.5, before the paper (D-393, which replaces D-286 here; #256); the `PottsStudies` repo: no evidence found) **M5.3** cut-over per AUTONOMY.md §5; registration; archive legacy repos; `PottsStudies` repo for SCD material.

## Phase 6 — Model families (D-051, D-053; run by the agent protocol, AUTONOMY §7)

Scope and order: `research/model-specs/README.md` §6 (the build sequence) and
`research/feature-roadmap-review.md` §3–§4 (R-features, composability). Each item lists
its dependencies, its write set, its acceptance and, where one applies, its **gate**: an
open maintainer or author question that parks the item until it is answered.

Every item's acceptance also includes the standing checks:
- all suites green (AUTONOMY §7.4);
- the performance gate passes;
- reviewer APPROVE;
- every new primitive is used by a sibling, and a new published model adds its sibling
  and gate case;
- no frozen file edited.

"Frozen:" names the files the coordinator commits first.

**Pins and frozen files are gone (2026-11-12, D-274, D-275).** Every pin and the `frozen.toml` mechanism were deleted, not replaced. Where an open row below asks for a pin, digest, re-pin, re-freeze or frozen snapshot, that part is obsolete as written. The row notes the conflict; the maintainer decides the new acceptance.

**Gates and compute (D-155–D-157, 2026-10-06).**
- A "Gate:" below never parks an item. Under an open author question the model ships provisional, with a labelled default in its deviations table (D-154).
- Heavy compute runs on the PC (D-157). Metal verification is deferred to P6.0bi.
- Any change that brings major MTK friction or a major slowdown stops for the maintainer (D-156).

**Acceptance for model reproductions.** The file
`lib/PottsModels/test/reproductions/<nn>_<model>.jl` tests the spec's V-targets.
- The CI-sized subset runs in the suite; ensembles run under `REPRO=full`.
- Each quantitative target is an ensemble mean within the spec's tolerance.
- Each qualitative target has a negative control.
- A tutorial `lib/PottsModels/reproductions/<nn>_<model>.jl` (Literate,
  `TUTORIAL_TEMPLATE.md`) builds with its deviations table.

### Step 0 — composition fixes and infrastructure

**Frozen (maintainer, 2026-10-04, D-134).** No new P6.0 rows. In flight and finishing: P6.0c2, P6.0u, P6.0ax. Then P6.0g, then P6.0o; after those two, the paper reproductions (Step 1 on) start. Fingerprint corner cases go to P6.0z or are dropped as best-effort (P6.0az folded into P6.0z). Deferred until after the reproductions start, not blocking them: P6.0ac, P6.0ba, P6.0v4, P6.0v5; P6.0ae is settled inside the Merks reproduction (Step 3). P6.0z runs after P6.0o and does not block Step 1.

- [x] (merge, 2026-09-30; gate CPU ≤ 1.013, Metal A/B = base) **P6.0a** division kinds per rule domain: cell division and cluster division in one
  model (lift `compile.jl` mutual exclusion).
  - Write set: `src/compile.jl`, `src/codegen.jl`, `lib/CorePotts/src/lifecycle.jl`.
  - Accept: a model with both kinds runs both; ΔH self-check; a sibling.
- [x] (merge, 2026-09-30; D-058) **P6.0b** several named relationships per model, each with its own link store and
  claim set. Depends: none. Accept: two relationships with different laws, checked by the
  springs oracle on each; checkerboard equals sequential statistically.
- [x] (merge, 2026-10-04; D-127) **P6.0b2** P6.0b review follow-ups:
  - An extension that re-declares a base edge variable while adding its own single
    relationship re-binds it to the new relationship, which gives a confusing error. Keep
    the base's binding, or improve the message.
  - Edge-variable values in the operating point (`:rest => 9.0`) are accepted but ignored.
    Honour them in `_initial_state` or reject them. This predates P6.0b.
- [x] (merge, 2026-09-30; A/B akeeb 0.993) **P6.0b3** Find the ≈ 3 % Metal cost that P6.0b added to akeeb_99x60, a model with
  no relationships (A/B 1.031, consistent). The no-reads path is meant to be free. Accept:
  A/B ≤ 1.01 against 5258ab9.
- [x] (merge, 2026-09-30) **P6.0b4** a permanent Metal (Float32) test of a model with reads in
  `lib/CorePotts/test/gpu.jl` (the P6.0b3 reviewer used a scratch version,
  `/tmp/rv-p6-0b3-metal.jl`).
- [x] (merge, 2026-10-01; D-078) **P6.0c** (D-075) solver placement. `field_solver` (required when the model has a
  field), `ode_solver` and a symbolic-keyed `solvers = [V => …]` map become **`PottsProblem`
  construction keywords**. They are compiled at the existing codegen point and removed from
  `@sweep`; there are no algorithm fields. `Adaptive(alg; abstol, reltol)` stays as the
  bundle, and `ExplicitEuler(; substeps, lower)` keeps `lower`. `track` moved to P6.3a
  (D-078); the `remake` re-layout for `track` lands there.
  - Accept: a stiff component (`Adaptive(Rodas5P())`) beside an explicit field in one
    model; conformance against each solver alone.
  - Accept: every `PottsProblem(MerksVasculogenesis(…), …)` call passes
    `field_solver = ExplicitEuler(substeps = 2, lower = 0.0)` explicitly
    (`benchmark/gate.jl:29`, `mechanisms.jl:324-348`, the tutorials). The Merks mechanism
    tests and the `merks_100` gate case are unchanged in result, and a bare call is a
    construction error.
  - Accept: the D-016 fingerprint hashes a **canonical string of the solver spec**, not the
    host objects (the `Adaptive` objects are not in the code strings). A checkpoint from
    before the change, or from a differently discretised problem, fails the check.
  - Accept: `remake(prob; field_solver/ode_solver/solvers/track = …)` goes through a
    Potts-side rebuild hook. CorePotts `remake` accepts only fixed keywords
    (`problem.jl:72-73`) today.
    - The hook rebuilds `f` and keeps `u0`, `p` and the RNG key.
    - Changing `track` re-lays out the state.
    - Measure and document the cost: full codegen plus JIT, in seconds, with identical
      specs reusing the compiled RGF specialisations.
    - Test that `remake(prob; p/u0/seed)` never regenerates.
  - Accept: CorePotts' ensemble `__solve(::AbstractEnsembleProblem, ::AbstractPottsAlgorithm)`
    (Threads on CPU, Serial otherwise) forwards `backend` explicitly to the three-argument
    call, and `detect_ambiguities` stays clean (verified at the pinned versions in
    `/tmp/apirev/ens3.jl`).
- [x] (merge, 2026-10-01; D-081) **P6.0d** frozen-kind mask recomputed on lifecycle events. Accept: a kind that
  becomes frozen after a transition stops moving; the negative control moves.
- [x] (merge, 2026-09-30; D-061) **P6.0e** contact energies read site values (`x`, `x′`). Accept: brute-force ΔH on a
  contact term that reads a site field.
- [x] (merge, 2026-09-30; D-070; gate CPU ≤ 1.037, Metal A/B 0.96–1.02) **P6.0f** `Every(n)` per lifecycle rule. Accept: two rules at different cadences fire
  at their counts.
- [x] **P6.0g** kind classes. `@kinds` groups; `kind[x] ∈ group` in every gate; `cells(group)`.
  Accept: a Bauer-style model where the matrix is a cell kind uses class gates; the
  denylist and DSL snapshots are updated with the reviewer's justification.
- [x] (merge, 2026-09-30; docs build ≈ 2 min) **P6.0h** Literate + Documenter "Published models" pipeline; `TUTORIAL_TEMPLATE.md`
  rendered for Graner–Glazier as the pilot. Accept: `julia --project=docs docs/make.jl`
  builds offline.
- [x] (merge, 2026-09-30; D-064) **P6.0j** ExplicitImports checks for Potts, CorePotts and MakiePotts, as the
  CLAUDE.md code rules require. Only PottsModels is checked today (found during P6.1a).
  - Accept: `check_no_implicit_imports`, `check_all_explicit_imports_are_public` (with a
    reviewed allowlist), `check_no_stale_explicit_imports` and
    `check_all_qualified_accesses_via_owners` pass in each package's QA.
  - Negative control: a deliberate implicit import fails the check.
- [x] (merge, 2026-09-30; D-077) **P6.0k** MTK discrete-component spike (D-065 Q9, unparked 2026-09-30). A per-cell
  MTK clocked component (`Shift`, a Boolean update rule) lowered into the per-cell phases.
  - Accept: a 3-node Boolean network per cell matches a hand-written truth-table
    reference, under both algorithms and on Metal.
  - Accept: zero warm allocations.
  - Every part of MTK's discrete support that is not usable yet is recorded in DECISIONS
    with its workaround.
- [x] (merge, 2026-10-01; D-084) **P6.0k2** P6.0k round-3 follow-ups (D-077):
  - F1: `Pre(grn.x)[j]` and `Pre(grn.x[j])` on a discrete node fail with "cannot index" (`lower.jl:236-241`). Support them, since they equal `x[j]` inside a tick, or give a clear message.
  - F4: `_compile_discrete`'s catch still relabels internal Potts `MethodError`/`BoundsError` as "ModelingToolkit cannot compile" (`components.jl:258-263`).
  - F6: the generated code has a cosmetic `_nonzero(_nonzero(…))`.
  - F7 (MTK-native review, `/tmp/mtknative-review.md` r8): `@components` silently ignores a component System's `initialization_eqs`, `discrete_events`, `continuous_events`, `jumps` and bindings that touch a coupled parameter. For example, `z ~ 5y` is ignored and gives `c₊z_c = 0.0`. Reject each with an ArgumentError that names it.
    - Accept: one negative test per case.
    - Accept: generated code and fingerprints for existing models are byte-identical.
    - Accept: build time and first MCS are unchanged within noise.
- [x] (merge, 2026-10-01; D-086) **P6.0n** Cell ODEs that read another cell's ODE state (P6.0k review N3). As found by the P6.0n test author: `y[j]` on a variable of the same solver group does not compile today (`cannot index __y1`, `_substitute_locals`), and only unhoisted population folds (those reading `time`) are Gauss–Seidel and order-dependent. Use the P6.0k scratch rule. Accept: a two-cell ODE coupling that is order-independent on both algorithms and on Metal.
- [x] **P6.0o** (D-075 §0.1, maintainer-approved 2026-09-30; MTK-native review, `research/mtk-native-review.md`) `PottsSystem <: ModelingToolkitBase.AbstractSystem`. Land it before P6.4a. MTK's `getproperty(::AbstractSystem)` takes over field access, so the ≈281 internal `sys.<field>` reads must change.
  - Accept: `PottsSystem` mirrors the `System` field names read by the MTK accessors it supports. It has an all-fields constructor taking `checks`, sets `namespacing`, and defines Potts-owned `complete`, `extend` and `show`.
  - Accept: every internal `sys.<field>` read uses `getfield` or an accessor. `sys.x` returns the namespaced symbolic, as in MTK.
  - Accept: `equations`, `unknowns`, `parameters`, `observed`, `nameof`, `getmetadata` and `setmetadata` each return a documented value or throw a clear error, never a silently partial view.
  - Accept: `compose` (D-039), `ODEProblem`/`JumpProblem`, and `extend` with a plain `System` throw clear errors.
  - Accept: Aqua (ambiguities, piracy), JET and ExplicitImports are clean.
  - Accept: every PottsModels model and test fixture generates byte-identical code with the same fingerprint.
  - Latency: `@potts_model` construction, `mtkcompile` and `PottsProblem` build time each within +5 % of the pre-change baseline on the five gate models.
  - Latency: fresh-process time to first MCS (`benchmark/graner.jl`, D-047 target under 15 s) within +5 %.
  - Latency: the warm-MCS gate is unchanged.
- [x] (merge, 2026-10-04; D-130) **P6.0c2** P6.0c round-3 follow-ups (D-078):
  - Document the after-MCS phase order in AUTHORING §6 and INTERNALS §1.6: updates, then field steps, then cell ODEs, then model ODEs, then discrete ticks, then links.
  - `_canonical_value` prints only the type below depth 8, so two `Adaptive` solvers that differ deeper would share a group and a fingerprint. Error at the cap, or group by `isequal` within equal strings.
  - `_check_internal_suffix` misses component unknowns (`comp₊x__ode`), `:vector` option names and observed names.
  - Closure canonical strings embed the closure type name (`#12#13`). This is conservative, but makes fingerprints session-dependent for closure-carrying kwargs.
  - Add a script that compares fingerprints across a `git archive` copy (as the coordinator did at merge).
- [x] (merge, 2026-10-01; D-079) **P6.0l** Links to a copy-killed cell (found by the P6.5a0 review, confirmed). When a
  linked cell loses its last site through copies, its centroid is 0/0. `link_delta` is then
  NaN, `accept` rejects every copy touching the partner so it freezes silently, and
  `total_energy` is NaN. Links are dropped only on `EVENT_REMOVE` (`lifecycle.jl:358`).
  - Accept: a regression test where two linked cells lose one partner through copies; the
    survivor keeps moving, with finite ΔH and a finite total H.
  - Accept: the link is dropped at a named boundary, per the D-066 liveness decision, or
    skipped while the partner has zero volume.
- [x] (merge, 2026-09-30; D-067) **P6.0i2** author-letter pre-send checks (D-065): fetch the openly available sources,
  settle the HOLD questions, and list what could not be obtained for the maintainer.
- [x] **P6.0i** author question batch 1, drafted for the maintainer to send (model-specs
  README §5). Accept: the drafts exist in `research/author-questions/`; this is not a
  send.
- [x] (merge, 2026-10-03; D-118) **P6.0p** D-016 gap: the fingerprint ignores the discrete tick cadence (found by the P6.0k2 test author). The P6.0k fixture with `Clock(2.0)` fingerprints the same as with `ShiftIndex(t, 0)`, so a checkpoint loads into a problem with a different schedule. Hash the resolved cadence (every/offset of each `_Gated` phase, or the clock spec).
  - Accept: two problems that differ only in a clock's period or phase have different fingerprints, and a checkpoint of one fails to load into the other with an `ArgumentError`.
  - Accept: fingerprints of models without clocked components are unchanged.
- [x] (merge, 2026-10-03; D-119; already fixed by D-103/D-104, regression guard added) **P6.0q** An unhoisted population fold that reads `time` inside a cell ODE fails to compile for Metal (`InvalidIRError`, `jl_new_opaque_closure_jlcall`), with or without the P6.0n fix. Found by the P6.0n test author. A fold that reads `mcs` is hoisted and runs on Metal.
  - Accept: the P6.0n fold fixture runs on Metal and matches the CPU in Float32.
- [x] (merge, 2026-10-01; D-083, maintainer) **P6.0r** D-066 item 4 (from the P6.0l review).
  - `total_energy` sums cell and cluster terms over alive cells only, and the killing copy's ΔH removes the dying cell's edges; no edge credit (D-083).
  - The self-check helpers get the same credit: `selfcheck` in `lib/PottsModels/test/runtests.jl:7-25`, `test/symbolic.jl:141` and `test/audit.jl:473`.
  - Add a Metal test in which the partner is killed during the run (`lib/CorePotts/test/gpu.jl:264-293` only has a partner that is dead from the start).
  - Accept: for every copy, including a killing copy, ΔH equals the H difference on a linked model.
- [x] **P6.0s** Fair machine lock (tooling; found 2026-10-01). (merge, 2026-10-01; D-090)
  - `benchmark/ab.jl` takes `tools/exclusive.sh` per process and re-takes it at once, so a waiter polling every 20 s starved for the whole A/B (a P6.0n Metal suite waited about 40 minutes).
  - Fix: `ab.jl` holds one lock for all its rounds (its per-run calls skip the lock when the holder is the parent), or the lock becomes a ticket queue.
  - Accept: a waiter queued before an A/B starts runs before the A/B's second round.
- [x] (merge, 2026-10-04; D-120) **P6.0t** Integral refresh waste (from the P6.0m3 review; low priority).
  - `src/codegen.jl` refreshes every integral that is not dirty after the sweep at the start of the after block once any after reader exists, including integrals read only by the before block or the temperature (fresh from `end_mcs`). `end_mcs` also refreshes observed-only integrals, which observed queries recompute anyway.
  - Fix: filter the start-of-after refresh to integrals read after the sweep; give observed-only integrals no slot or refresh.
  - Accept: probe `PWaste` (`/tmp/p60m3/rv1/`) emits 1 `CellReduce` at the start of the after block and none for the observed integral; fingerprints of models without such integrals unchanged.
- [x] (merge, 2026-10-04; D-133) **P6.0u** Remaining `@components` gaps (from the P6.0k2 review; small).
  - MTK `tstops` and `assertions` are accepted and ignored; reject them like F7's fields.
  - Binding rejections that do not name the component (`2k` does not reduce…, unknown symbol `k2`, "no initial value" for `y(t) = 2z`) should name it.
  - Hand-written (non-`@potts_model`) `@extend` bases: an untranslated `x′` error from inside the base is labelled with the outer model's description (P6.0e2 review; wrap the base call in its own catch, about 3 lines).
  - `init`'s `frozen_varies` warning cannot be silenced by a system that deliberately keeps a mask static (P6.0d review N1): skip it when `frozen_varies` is defined outside CorePotts.
  - The temperature's `integral(Pre)` error lacks its "in @sweep" location (P6.0m3 review nit).
- [x] (merge, 2026-10-01; D-085; audit `research/gpu-host-transfer-audit.md`) **P6.0v** GPU host-transfer audit and instrumentation (user, 2026-10-01). Goal: every synchronize, device↔host copy or host-side work during a Metal MCS is either unavoidable or removed.
  - **Audit** `docs/design/research/gpu-host-transfer-audit.md`: every `synchronize`, `Array(…)`, `_snapshot`, `_readback`, host↔device `copyto!`, and every host loop over sites or cells that runs during `step!` on a non-CPU backend, in CorePotts, Potts and the generated code. Per entry: when it fires (every MCS / event MCS / setup), how much it moves (O(1), O(events), O(cells), O(cells × quantities), O(sites)), whether it is necessary, and the device-side replacement. Measure before assuming (Akeeb: 185 ns/site Metal vs 47 CPU).
  - **Codegen quality on Metal** (same document): kernel launches per MCS and phases that could be fused; Float64 leaking into Float32 kernels; dynamic dispatch, allocations or boxed values in device code; redundant per-MCS passes over all sites (e.g. P6.0t).
  - **Known starting points** (verify; not complete):
    1. Lifecycle on an event MCS (`lib/CorePotts/src/lifecycle.jl:274-403`): host-planned divisions copy down `events`, `volume`, `cluster`; every cell column is copied down, edited and copied back (`_copy_columns!`); `generation` round-trips; `σ` and all trackers come down for `rebuild_trackers!` (host O(sites) recompute); `volume` comes down again to count empty daughters.
    2. P6.0d's `refresh_frozen!` copies the whole state to rebuild a Bool mask, even for a domain-only mask. **Handled in P6.0d round 2** (device kernel for the standard rule, host hook only as fallback, skip when no kind is frozen).
    3. `_AdaptiveODE` (`src/codegen.jl:591-599`) copies the whole state and `p` to the host every MCS it runs; it needs only the ODE columns.
    4. `HostPhase` (`relationships.jl:222-229`) copies the whole state down and every cell column back up; copy only the columns it reads and writes.
    5. The lifecycle trigger readback (`lifecycle.jl:281-282`): confirm it is the only synchronize on a quiet MCS.
  - **Instrumentation:** route every device→host and host→device transfer and every synchronize in the step path through one helper that counts transfers and bytes in `integ.stats` (as `stats.launches` counts launches).
  - The implementation is split into P6.0v1–P6.0v4; the audit assigns each entry to one of them, files it as its own row, or justifies it as unavoidable.
  - Accept: the audit document with every entry classified; the transfer counters exist and count exactly on a fixture with known transfers (CPU: always zero); on Metal, a quiet MCS of every gate model reports its current transfers (recorded in the audit as the baseline).
- [x] (merge, 2026-10-02; D-096) **P6.0v1** Lifecycle on the device (after P6.0v and P6.0v7). Per D-089 (user): the whole lifecycle, including event planning, runs on the device with no host decision and no trigger read-back; re-freeze `p6_0v_transfer_counters.jl` target (b) to 0 / 0 / 0 B. Daughter column copies run as a device kernel; trackers update on the device (or incrementally from the partition kernel's changes); no host O(sites) or O(cells × quantities) work on an event MCS.
  - Accept: on Metal, total host traffic on an event MCS is O(events): bytes independent of lattice size and of the number of cell quantities, on a division fixture scaled in both; Akeeb Metal improves measurably in `ab.jl` against the pre-change base; results unchanged up to floating-point differences ordinary tests allow (D-048).
- [x] **P6.0v2** (merge, 2026-10-01; D-092) ODE and `HostPhase` column-only copies (after P6.0v). `_AdaptiveODE` and `HostPhase` move only the columns they read and write, or run on the device.
  - Accept: per-MCS bytes of an adaptive-ODE fixture and a `HostPhase` fixture scale with the columns used, not with all cell quantities; results unchanged up to floating-point tolerance.
- [x] (merge, 2026-10-04; D-128) **P6.0v2b** (from the P6.0v2 review) Audit R4: a custom-rule `refresh_frozen!` snapshots the whole state to the host; copy only the leaves `remake_frozen` reads, or run the standard rule on the device. Accept: per-refresh bytes independent of unused cell quantities on Metal.
- [x] (merge, 2026-10-02; D-101) **P6.0v3** Launch fusion and Metal codegen fixes from the audit (after P6.0v): fuse the phases the audit lists, remove Float64 leaks, boxed values and redundant per-site passes (absorbs P6.0t if not done first). Also from the P6.0v2 review: an MCS with two adaptive-ODE phases syncs twice although the second sync waits on an idle queue (merge consecutive host phases, or skip a sync when nothing was enqueued since the last one).
  - Accept: launches per MCS reduced as listed in the audit, per gate model; no gate case regresses.
- [x] **P6.0v7** (merge, 2026-10-01; D-090) (top priority within P6.0v, before v1–v3; from the P6.0v audit and review) `benchmark/gate.jl` and `benchmark/ab_one.jl` time Metal `step!` to GPU completion (`synchronize`), then rebaseline Metal once. Today Graner–Glazier and Wortel Metal numbers measure only host enqueue time, so Metal A/B verdicts on them say nothing about GPU cost.
  - Accept: a Metal gate case's time includes a synchronize; baseline.toml's Metal rows re-measured under one lock; CPU rows unchanged.
- [ ] (blocked: Metal-only measurement and decision; no Mac compute since 2026-10-20) **P6.0v4** Shared-storage host-visible scalars (from the P6.0v audit): values the host reads at saves and checkpoints (status word, lifecycle stats, P6.0d counts) live in shared-storage buffers instead of a private-storage copy (≈ 200 µs → 0.3 µs per read here), still counted as transfers. Decide with ab.jl after P6.0v7.
- [ ] **P6.0v5** (optional backlog) Device adaptive ODE solves and a device `@link` contact graph (audit A5, H5).
- **P6.0v3 also includes P6.0v8** (from the audit): every device→device copy in the step path goes through a `_device_copy!` KA kernel (Metal.jl's `copyto!` waits on the GPU twice per copy; Merks makes 6 per MCS, probe 306 → 60 ns/site), and a Metal test wraps `Metal.synchronize` to assert that the GPU waits in a quiet MCS equal the counted syncs (Merks: 0).
- **P6.0v overall accept** (checked when P6.0v1–v3 are merged; the last of them freezes it): quiet MCS has zero host transfers and zero GPU waits (counted or implicit) on Metal, on every gate model, lifecycle models included (D-089); event MCS traffic is O(events); no gate case regresses on CPU or Metal; CPU paths unchanged in performance, zero allocations where zero today.
- [x] (merge, 2026-10-02; D-103) **P6.0x** A `gather` inside a cell-ODE rate allocates on every warm step (544–1408 B per MCS, e.g. `sum(volume[owner[n]] for n in Moore(1)(42))`), on base too (found by the P6.0n implementer). The ODE's `rhs` closure is heap-allocated and dispatched dynamically.
  - Accept: zero warm allocations for a cell ODE whose rate contains a gather, on both algorithms; fingerprints of models without one unchanged.
- [x] **P6.0w** (merge, 2026-10-01; D-093) Sub-stream seeds through a stable mixer (from the P6.2a2 review; small).
  - StableRNG (Lehmer) streams for seeds `s` and `s + 1` differ by a draw-wise constant shift. New code derives sub-stream seeds as `seed + k` (e.g. `akeeb_state`'s clocks use `StableRNG(seed + 1)`, the leader stream of `seed + 1`).
  - Fix: one internal helper (splitmix64 of `(seed, stream)`) used wherever a sub-stream seed is derived; changing `akeeb_state`'s clock seed changes its state, so revalidate the frozen `papers.jl` band as in P6.2a2.
  - Accept: consecutive top-level seeds give uncorrelated first draws of each sub-stream.
- [x] (merge, 2026-10-02; D-102) **P6.0y** Explicit-Euler field substeps sit exactly on the stability edge (found by the docs author, 2026-10-01). `CorePotts.stable_substeps(D, dt, h) = ceil(dt·D·Σ2/h²)` (`fields.jl:145`, used by `ExplicitEuler()` with `substeps = nothing`, `codegen.jl:962`) ignores reaction/decay terms and has no margin, so `D = 0.5` with decay blows up. Include the linear reaction rate (|∂f/∂u| bound, e.g. decay) and a safety factor in the count.
  - Accept: a diffusion–decay fixture at the old edge stays bounded and matches the analytic decay of a Fourier mode; Merks' substep count change (if any) re-checked against its papers.jl gates (D-048); fingerprints of models with explicit `substeps` unchanged.
- [x] (merge, 2026-10-02; D-099) **P6.0aa** `connectivity(k; rule = :arc_or_pair)` exempts a two-cell ring even when medium is on it, so multicell `WortelAct(connected = true)` runs accept copies that split cells (topology audit §6.4; TST `ConnectivityPreservedP` needs no medium on the ring, ca.cpp:1218). Add a copy-scope `ring_medium` (out-of-domain sites are not medium) and use `ring_arcs ≤ 1 || (ring_cells == 2 && ring_medium == 0)`; fix AUTHORING §4 and the WortelAct tutorial claim. No frozen gate uses `connected = true`.
  - Accept: a three-site junction fixture (cell–cell–medium) where the old rule splits a cell and the new one refuses; single-cell runs unchanged.
- [x] (merge, 2026-10-03; D-111) **P6.0ab** Small API defects found by the docs authors (2026-10-01): a kind table computed from parameters raises a `MethodError`, and `observe` does not accept a `Symbol` on a solution. Reproduce each from the docs-lab notes, fix, and add a test for each.
- [x] **P6.0ac** AUTHORING §12.9 wording: proposals draw a uniform mobile target, then a uniform source offset (topology audit §1); add Morpheus `boundaryLengthScaling` and CC3D's hex `surfaceMF` to the pair-counting notes. (done 2026-10-09)
- [x] (merge, 2026-10-02; D-100) **P6.0ad** `Barker(; offset)` silently drops the offset: `_acceptance` (`src/problem.jl:194`) returns `CorePotts.Barker()` and `sweep_spec` accepts an offset for `:barker` without error (found by the docs author, 2026-10-01). Either carry the offset into Barker (`1/(1 + e^{(ΔH − δ)/T})`) or reject it at model build with a clear error.
  - Accept: a test that a Barker offset either changes acceptance as specified or raises at build.
- [x] (with P6.3g, D-196) **P6.0ae** `:arc_or_pair` at a closed edge: TST counts its frame (σ = −1) as a distinct cell on the ring, ours treats out-of-domain sites as neither medium nor a cell (D-099 review). Decide with the Merks 2008 / Act ports whether to count out-of-domain sites as a cell in `ring_cells` (re-freezing `p6_0aa_arc_or_pair_medium.jl`'s edge testset) or keep and document the difference; also make the `ring_*` sentinel independent of σ's eltype. **Ruled (D-189, ruling 5):** closed edges count as a cell inside `ArcOrPair()` only; the raw folds keep "out of domain is nothing"; lands with P6.3g.
- [x] (merge, 2026-10-03; D-108) **P6.0af** P6.0v3 follow-ups (review notes, D-101): a CorePotts test for a device lifecycle whose later stage fails after the fused `before` ran (`before_ran = true` handover; checked by injection only); `generated_code` should show the fused lifecycle; audit X4 typed literals in generated code (changes fingerprints, so batch it with another fingerprint change).
- [x] (merge, 2026-10-03; D-104, D-105) **P6.0ag** (high: a Metal compile failure) Every fixed-step ODE system is expanded in place, not called through the per-cell `rhs` closure (D-103 review). Today any non-inlined rate without a gather — a Hill gene circuit, an `ifelse` chain, a long sum, a model ODE with population folds — allocates 128–640 B per MCS on the CPU and does not compile on Metal (`jl_new_opaque_closure_jlcall`). Fix: `_ode_expand(odes) = true` (or drop the closure), re-record the fingerprints `p6_0x_gather_ode_alloc.jl` pins under a new decision (D-060 style).
  - Accept: zero warm bytes and Metal compilation, bitwise equal to the CPU Float32 run, for the Hill, `ifelse`, long-sum and model-fold shapes (`/tmp/p60x_rev/` has them); values bitwise unchanged on the CPU; a non-frozen gather-ODE case in `test/gpu.jl`.
- [x] (merge, 2026-10-03; D-107) **P6.0ah** Canonical term order in generated code (D-105): Symbolics orders sum/product terms by build-dependent hashes, so a rate's floating-point result can change by a few ulp after a package rebuild of identical source (seen in `p6_0ag_ode_expand_all.jl`'s model-scope shapes). Sort commutative operands in `lower`/codegen as `_commutative_order!` does for fingerprints; then restore item 3's bitwise comparison (re-freeze under a new decision).
  - Accept: the generated code of a multi-term rate with Potts operators (`population`, `gather`, `at`) is identical across two fresh package builds and across repeated builds in one session, and its results bitwise equal (the D-105 review harness in `/tmp/p60ag_rev/` compares 188 models); fingerprints change at most once.
- [x] (merge, 2026-10-03; D-110) **P6.0ai** `integral(expr)` whose `expr` contains a population fold that reads neither the cell nor the site re-evaluates the fold at every site, once per tracker: O(sites × cells) per MCS (400², 1600 cells: 971 ms vs 6.3 ms with the fold factored out; D-107 review). Hoist such folds out of the integrand (a model-scope slot, as `_hoist_populations` does elsewhere) and name the tracker after the hoisted operand.
  - Accept: the factored and unfactored forms give equal results (within rounding) and cost within 1.2× of each other at 200², 400 cells; names stay canonical (p6_0ah salts).
- [x] (merge, 2026-10-03; D-109) **P6.0aj** Concurrent model builds are not deterministic: `_GATHER_COUNT` (`src/vocabulary.jl`) is one global `Ref`, incremented without atomics and reset by any non-nested build (`src/macro.jl`), so 16 models built under `Threads.@threads` get different bound-variable names (and could reuse one within a model). Make the counter per build (task-local or carried in the macro's build state).
  - Accept: models built concurrently on 4 threads have the same generated code and fingerprints as built serially.
- [x] (merge, 2026-10-03; D-112) **P6.0ak** A computed parameter (scalar `V = 2A` or a kind table from parameters) is re-derived from its expression by every `remake` and integrator setter that does not set it, so an explicit value is lost at the next change of an unrelated parameter (P6.0ab review; e.g. a `J_LF` scan whose ensemble `prob_func` remakes another parameter). Re-derive a parameter only when one of its expression's inputs is in the change (or it was never set explicitly), keeping explicit values otherwise; update the parameters page.
  - Accept: `remake(remake(prob; p = [:J => M]); p = [:λ => 3])` keeps `M`; changing an input re-derives; same for `integ.ps` setters and the operating point; scalars and tables alike.
- [x] (merge, 2026-10-03; D-113) **P6.0al** One name in two categories: `@extend` merges by name only within each category, so a base parameter `x` and an extension variable `x(cell)` coexist; `observe(sol, :x)`/`getu` return the variable, `Potts.lookup(sys, :x)` the parameter (P6.0ab review). Reject a name declared in two categories at build (next to `_check_primed_names`), with a clear error.
- [x] (merge, 2026-10-03; D-114) **P6.0am** `@extend λ = base = Base(); @parameters λ = 3.0` builds, but the extension's `λ` default is the base's symbolic `λ`, not 3.0, so `PottsProblem` throws "parameter `λ` = `λ` does not reduce to numbers" (found by the P6.0al test author). Likely the constructor's keyword-override check (`λ === nothing ? default : λ`) sees the local that `@extend` rebound. Fix so a redeclared parameter's own default wins over the bound base name.
  - Accept: the extension's default is 3.0 at build and in `PottsProblem`; a constructor keyword `λ = 5` still overrides; a base-bound name not redeclared keeps the base's value.
- [x] (merge, 2026-10-03; D-115) **P6.0an** `remake(prob; p = (p₁ = 3.0,))` with a NamedTuple silently replaces `prob.p` with a one-field NamedTuple (falls back to CorePotts' default `remake_parameters`; P6.0ak review). Accept a NamedTuple like a `Dict`/pairs, or reject it with a clear error; test both.
- [x] (merge, 2026-10-03; D-117) **P6.0ao** Computed parameter defaults that call functions (`sqrt(a₀) + π`, `ifelse(a₀ > 1, …)`) or read a kind-table entry (`w = V₀[2] + 1`) fail at build with "does not reduce to numbers" (P6.0ak review). Evaluate them numerically (substitute, then evaluate registered/Base functions and indexing), keeping the parameter type; the input graph of D-112 must see through them.
- [x] (merge, 2026-10-03; D-116) **P6.0ap** Parameter-setter loose ends (P6.0ak review): a `setp` list mixing states and parameters throws a `MethodError` (raise an `ArgumentError` pointing to `setu`/`setsym`); `SII.setsym(integ, [names…])` is applied one name at a time (batch it like `setp`); `SII.remake_buffer(prob, prob.p, [:x], [v])` overflows the stack; `setp` on a hand-written CorePotts problem raises `MethodError` (`symbolic_container(::Nothing)`). A test for each.
- [x] (merge, 2026-10-04; D-121) **P6.0aq** The acceptance law's parameters (`Metropolis(; offset)`, `Barker(; offset)`) are solver data outside the generated code and are not fingerprinted: `offset = 0` and `offset = 2` fingerprint alike, so a checkpoint loads across them (P6.0p review). Hash non-default acceptance parameters (pins unchanged) or document why not.
- [x] (merge, 2026-10-04; D-122) **P6.0ar** `@relations proposal` and `@relations contact` neighbourhoods are not fingerprinted (P6.0aq test author): `Moore(1)` and the default collide, so a checkpoint loads across copy neighbourhoods and across contact neighbourhoods although the contact one changes the energy. Hash them; this moves the WortelAct/OpenVT/Merks pins (they set `proposal = Moore(1)`), so re-pin the affected frozen fingerprints under the decision (or hash only when different from the lattice default and show the pins hold).
- [x] (merge, 2026-10-04; D-123) **P6.0as** `@sweep` validation and combine hashing (P6.0aq review): `sweep_spec` accepts a non-finite `offset` (NaN makes acceptance meaningless) — reject it; a user closure as the temperature `combine` is fingerprinted through its printed, compiler-generated name, which may differ between sessions — hash a stable identity or document that closures make checkpoints session-bound.
- [x] (merge, 2026-10-04; D-124) **P6.0at** Named relations (`@relations far = Ball(2.0)` read by `contacts(far)` or a fold `far(site)`) and inline gather relations (`Moore(1)(42)` vs `Moore(2)(42)`) are not fingerprinted (P6.0ar test author): models differing only in them collide. They have no default, so hashing them moves every pin of a fixture that uses one (e.g. the p6_0x XPlain/XPair pins) — decide whether they are already reflected in the generated code (then close as no-gap) or hash them and re-pin under the decision.
- [x] (merge, 2026-10-04; D-125) **P6.0au** `integral(...)` inside `@drive` and constraint expressions is accepted (`_check_geometry` rejects it only in energies) but `_integrals_folds` never collects it, so it has no column (P6.0t review). Either collect and refresh it like other readers or reject it at build with a clear error; test both a drive and a constraint.
- [x] (merge, 2026-10-04; D-126) **P6.0av** `@sweep mcs_duration` is not validated (P6.0as test author): NaN, Inf, zero or negative durations are accepted and silently break the `Adaptive` ODE step and cadences. Reject non-finite and non-positive values at `sweep_spec` with an `ArgumentError` naming `mcs_duration`.
  - Accept: each invalid `mcs_duration` is an `ArgumentError` naming it when the model is built; valid values behave and fingerprint as before.
- [x] (merge, 2026-10-04; D-129) **P6.0aw** `@on_copy` right-hand sides that read an `integral` run during the sweep and see the value from the last boundary (P6.0au follow-up, D-125). Reject at build like drives (same message and workaround), or document that they read the start-of-MCS value; test both a site and a cell `@on_copy`.
- [x] **P6.0ax** An inline gather in a `@divide when` (`count(owner[n] == id for n in Ball(2.0)(40)) > 100`) fails at build with `KeyError: key Ball(2.0, false) not found` (P6.0at review): gather numbering (`src/compile.jl` ~362) scans `all_exprs`, which leaves out division `when`/rules and `@link when`. A named fold there works. Include them in the scan; test a gather in a division `when` and a link `when`, and that it is fingerprinted (D-124).
- [x] (merge, 2026-10-04; D-131) **P6.0ay** P6.0t's frozen cost check ("observed-only integrals cost nothing per MCS", `to <= 1.1 * tl`, `p6_0t_integral_refresh.jl` ~425) fails under parallel agent load (1.854 vs 1.545 ms at the P6.0au merge; again in the P6.0av implementer's run, load average 11–13) and passes alone each time. Make it load-robust under a new decision (e.g. more interleaved rounds with the minimum ratio of paired rounds, or a structural check that observed-only integrals emit no per-MCS `CellReduce`, which P6.0t's accept already names), re-freezing the file. Priority: a failure there aborts the acceptance include chain, so every later frozen file goes unrun in that suite run (P6.0aw implementer); at minimum the cost check must not stop the chain.
- [x] bbd7db01 2026-11-13 (F4-E15: the lattice neighborhood's weights enter the fingerprint, `src/problem.jl`; negative control replayed in `test/fingerprint_properties_tests.jl`, D-282; landed with the field-compiler integration, D-322) **P6.0az** A closure-weighted lattice neighbourhood is not fingerprinted by value and not session-bound (P6.0c2 review; pre-existing, D-122 path): `@lattice Lattice((12, 12); neighborhood = Weighted(Moore(1), o -> $W))` with `@energy contacts => 1.0 * weight` gives the same fingerprint for W = 2.0 and 3.0 in two fresh processes, so a checkpoint loads across different dynamics. Cause: `src/problem.jl` (~165–176) skips the contact relation equal to its default (`sys.lattice.neighborhood`), and `_fingerprint_seed` prints only the closure type; `_session_bound` checks only the solver string. Always hash the resolved lattice neighbourhood (offsets, weights), or apply the D-130 session token when the seed contains `var"#`; decide which, re-pin if needed.
- [x] (merge 2026-10-09; D-208) **P6.0ba** CheckerboardCPM's preflight refuses a relation that reaches beyond the copy footprint even when only an MCS-boundary rule reads it (P6.0ax test author; pre-existing, named and inline alike): a named `far = Ball(2.0)` read only in a division `when` fails with "declares Footprint(read = 1) but … reach distance 2". A relation read only at the boundary (lifecycle, link rules, boundary updates, observed) needs no copy footprint; restrict the preflight reach to relations read in the copy step. Test a boundary-only Ball(2.0) under Checkerboard, and that a copy-step read still raises.
- [x] (merge 2026-10-07, D-171; CPU and ROCm acceptance: candidate/base 0.990–1.004 CPU and 0.991–1.017 ROCm; same-commit controls within 1.01 % CPU and 2.26 % ROCm; the Metal ±3 % accept moves to P6.0bi) **P6.0bb** Make `benchmark/ab.jl` reliable. P6.2b measured 5–16% offsets between two checkouts of the same commit on `akeeb_99x60` Metal: a false 1.16, and a 1.24 reading that was mostly this artefact. P6.3a's Merks 1.098 was probably the same artefact.
  - Interleave base and candidate in one process when only the workload or the parameters change (see the P6.2b interleaved μ A/B).
  - Otherwise, rotate which checkout runs first and add a same-commit control (base vs base) whose ratio bounds what can be read from the A/B.
  - Accept: a same-commit A/B reads within ±3% on all five Metal cases.
  - **Expanded (D-157).** The backend is an argument of `gate.jl` and `ab.jl`. `baseline.toml` is keyed by machine and backend, and absolute baselines are informational.
  - `ab.jl` seeds the type cache equally on both sides, runs a same-commit control, and interleaves base and candidate by default. On the PC it pins to one logical CPU on reserved cores 12–15.
  - Accept on the PC: a pinned same-commit control within ±1% on every CPU and ROCm case. A pinned Akeeb pair read 1.001 / 1.001 on 2026-10-06.
- [x] (closed 2026-10-08, D-182: symptom gone, nothing recompiles) **P6.0bc** Cache compiled `HostKernel`s per model and backend (P6.3b review, D-145). The Metal OpenVT A/B read 1.07–1.115 until both sides' global Tuple type cache was seeded equally; then it read 0.996, against 1.001 for the same-commit control. Kernel compilation interns per-model Tuple types, so the steady-state speed depends on how many unrelated types a session has created.
  - Look up compiled kernels by (generated-function ids, backend, workgroup) instead of recompiling them per integrator.
  - Accept: the unseeded and seeded Metal OpenVT A/B agree within ±2%, and a second `init` on the same problem compiles no kernel.
- [x] (merge, 2026-10-07; D-157) **P6.0bg** (D-157) A backend-neutral device harness for Metal and ROCm.
  - One shared helper, `test/shared/devices.jl`: `POTTS_GPU ∈ {metal, rocm}`, `device_backend()`, `device_sync()`, `device_name()` and a uniform skip.
  - Every test project includes it. The frozen acceptance files are re-frozen to use it (23 `Main.Metal.MetalBackend()` sites); the change is mechanical and no assertion changes. `GROUP=GPU` reads the backend from the environment.
  - Check the Metal.jl workaround in `lifecycle_planner.jl` (~853) on ROCm. (Status
    2026-11-29: moot; `lifecycle_planner.jl` is removed on `lp/lc-pipeline`.)
  - Add a ROCm check that no device kernel's LLVM IR contains `double` (extends D-047), so Metal-breaking code is caught without a Mac.
  - Accept: the full GPU group passes under `POTTS_GPU=rocm` on the PC, and the double-IR check fails on a deliberate Float64 literal (negative control).
- [x] (2026-10-07; first green run 37582486493 at fd9a519c, after D-158) **P6.0bh** (D-157; approved by the maintainer) The repository's first workflow: on pushes to `monorepo`, run the CPU suites and the GPU group under `POTTS_GPU=rocm` on the self-hosted runner ("rocm,amd").
  - Jobs pin to `taskset -c 0-11,16-27`.
  - Accept: a push runs green, and a deliberately broken commit on a scratch branch runs red.
- [ ] (blocked: no Mac compute since 2026-10-20. The digest check below is obsolete: device runs are no longer bitwise equal to the CPU, D-271, and the digests are deleted, D-275) **P6.0bi** (D-157) Metal verification batch, after all paper models are done, on the maintainer's Mac Studio.
  - The Metal suites, the Metal gate rows (new baselines for the new machine), and a seeded Metal A/B of every gate case against the last Metal-verified commit (ebb0f823; its OpenVT pair was skipped).
  - Confirm p6_0v3's Metal Merks digest equals the CPU Float32 digest re-pinned under D-153 (`0x2aba158700292a8c, 0x6529835b3477095c`), and run the Float32 Merks2006/2008 device paths.
- [ ] (partial, 2026-11-16: device ensembles run their trajectories at once, one queue per task, about 2.6× the serial rate on ROCm, D-273, 6cdddae6; runners for the 2026-11-04 GPU speed work in fa956a6a and c9d8ecba; no K0–K3 table against 24-thread `EnsembleThreads` found. 2026-12-23: batched replicas are done for models whose whole MCS fuses, `EnsembleBatched`, #330, D-406 to D-408; the rest is v0.7, #350) **P6.0bj** (GE0, `research/gpu-ensembles.md` §9; approved by the maintainer) Measure first, on the PC, before any GPU-ensemble code is built.
  - K0: `EnsembleThreads` with a ROCm backend, with no new code.
  - K1: a minimal batched-checkerboard prototype (replicas as an extra array dimension, one launch per colour).
  - K2: S-a, one replica per work-item, for tiny lattices.
  - K3: a CPU-only census of S-b's mean conflict-free commit window on OpenVT growth.
  - Accept: a table of measured ns/site·MCS per case, naming machine and backend, against 24-thread `EnsembleThreads` (pinned, D-157). GE1/2/4–8 then need a maintainer ruling.
  - (2026-11-04, user, from the P6.0bl validation: "lets do all those fixes") Go ahead with the checkerboard GPU speed work, measured first: (1) a breakdown of small-problem GPU cost on the PC (compile, per MCS, launch overhead, FP64 vs FP32, HIP graph replay); (2) Float32 for the RPE 3D model on the device; (3) launch-overhead reduction by graph replay of an MCS (or GE6 if replay does not pay); (4) GE1 + GE2 batched checkerboard ensembles, with lifecycle. GE1/GE2/GE6 are ruled in; their acceptance gates in `research/gpu-ensembles.md` §9 stand. A device `SequentialCPM` would amend D-009; moving a frozen reproduction to checkerboard means a deviation row and re-run targets. S-b and device stop conditions fall under D-156's stop-and-ask rule.
- [x] superseded by D-271 (the lockless `CheckerboardCPM` has no `skip_interior`, `lib/CorePotts/src/algorithms.jl:181`; D-271 makes `CheckerboardCPM(; skip_interior = true)` a `MethodError`; `SequentialCPM(; skip_interior)` stays, P6.0bk2) **P6.0bk** (GE3; approved by the maintainer) An exact null-region skip in both algorithms, CPU first: proposals whose whole neighbourhood is medium are skipped without changing the trajectory. (Relation to P6.4b1, D-177: P6.0bk keeps the trajectory itself; `BoundarySiteCPM` skips every interior pick, not only medium ones, and matches `SequentialCPM` only in distribution. If P6.4b1 lands first, check whether P6.0bk is still worth doing.) **Folded (D-198):** this is `CheckerboardCPM(; skip_interior = true)`, done together with P6.0bk2.
- [x] (merge 2026-10-09; D-207) **P6.0bk2** (D-198; after the foam FULL record lands) Remove `BoundarySiteCPM` with no alias, and add `SequentialCPM(; skip_interior = true)` with the same code path. Re-freeze 04, 15 and any other frozen tests that name BoundarySiteCPM, through a test author. Code-identity check: same RNG draws, σ and SMOKE verdicts. Add one line to each affected record README. Then `CheckerboardCPM(; skip_interior = true)` (P6.0bk).
  - Accept: bit-identical trajectories with and without the skip on every gate case and one OpenVT growth case. Requires the per-attempt counter-RNG keying to stay unchanged; check this first.
  - Report the pinned speedup on the PC, naming machine and backend.
- [x] b3f16f49 2026-11-05 (D-271: the lockless block checkerboard replaces the claiming one; results in `docs/design/research/checkerboard-kinetics.md`) **P6.0bl** (P6.3d review) Are CheckerboardCPM's kinetics statistically equivalent to SequentialCPM's? On every Merks model they differ measurably. Eight seeds at 400 MCS: `MerksVasculogenesis` 100² H is +4140 ± 790 under checkerboard; Merks2008 sprout compactness is 0.821 (sequential) vs 0.869 (checkerboard).
  - Quantify it across the gate models.
  - Decide whether it is expected (the colouring order, proposal law) and document it, or whether it is a defect.
  - This matters for P6.0bj: GPU ensembles are checkerboard-only, and frozen reproductions use SequentialCPM.
  - (2026-11-03, user) Close the gap with small kernel changes, not exactness: plan, variants and pre-registered criteria in `research/checkerboard-kinetics.md`. Phase 1, the closeness harness `benchmark/kinetics.jl` with its three controls; Phase 2, the variants (counters, `colors = :replacement`, `retries`, `cap`, `stride`), each with its correctness tests; Phase 3, the variant matrix on the PC; Phase 4, defaults in a DECISIONS entry. Branch `feat/cb-kinetics`.
- [x] (merge 2026-10-07, D-161) **P6.0bd** (D-154, D-156) Deviations tables in the four-column form: our value, the paper's value, suspected cause, author-question status.
  - Apply it to the frozen 09 and 10 pages and the tutorial template, re-freezing under D-154.
  - Retire the 09 V-OS1–V-OS5 rows (Graner–Glazier only, D-156).
  - Label every timing with its machine (spec 10 is done).
- [x] (2026-10-07; D-159, `research/mtk-native-plan.md`) **P6.0be** (D-156) Design: what it takes for Potts.jl to be ModelingToolkit-native as a whole. The maintainer's aim is the full claim; `research/mtk-native-investigation.md` §1 found it unachievable as of 2026-10.
  - Re-check the three blockers (the sweep as an MTK object, ragged growing per-cell state, lattice quantities) against current MTK.
  - Price each route in build time, latency and gate cost.
  - Propose the strongest claim the paper can defend, plus the work items.
  - **Stop and report** if a route needs major MTK friction or a major slowdown (D-156).
  - Output: `research/mtk-native-plan.md`. The maintainer decides.
- [x] (merge 2026-10-07, D-161) **P6.0bf** (D-156) No cell outlines anywhere.
  - Remove `boundaries = true` and `pottsboundaries` from `docs/paper_runs/*.jl` (GG, Akeeb, Merks, OpenVT), the docs tutorials, and the frozen 09 page (~line 427; re-freeze under D-156).
  - Re-render the paper-run videos and the 09 FULL video on the PC. Replace the release asset `09_cell_sorting_full-2026-10-05_replicate1.mp4`, and link it from the 09 page.
- [x] (merge 2026-10-07, D-160) **P6.0bm** (D-159; plan §6) A public `hamiltonian(sys)` and a typed metadata payload describing the sweep. Small. Runs first in the chain bm → bp → bn → bo, because these items edit the same files.
- [x] (merge 2026-10-07, D-164) **P6.0bp** (D-159, re-scoped by D-162) A public `Potts.updates(sys)` returning every update statement as written: phase (`:before_mcs`/`:after_mcs`/`:on_copy`), scope (`:cell`/`:site`/`:model`/`:edge`), cadence (`Every(n)`) and its `Equation` in MTK `Pre` form. It works on the plain, `complete`, `extend` and `mtkcompile` forms (the compiled form reads the authored model, as in D-160). Small.
  - Events as MTK callbacks move to P6.4c (D-162).
- [x] **P6.0bn** (D-159; plan §6) The model's own cell and model ODEs go through `mtkcompile` before Potts lowers them. Medium; about +0.2 s cold, to be absorbed by the precompile workload.
- [x] (merge 2026-10-08, D-170) **P6.0bo** (D-159; plan §6) Initialization equations that touch one cell go through MTK's `InitializationProblem`. Medium; ≈ +9 s cold before a precompile workload, ≈ 0.1 s after (D-170: the workload is a merge condition).
  - All four items (bm, bp, bn, bo) pass the standard +5% performance gate and the paired latency check. Stop and ask on major MTK friction or a major slowdown (D-156).
- [x] (drafts done 2026-10-07, `research/upstream-drafts/`; filing is the maintainer's) **P6.0br** (D-159) Upstream drafts, written locally for the maintainer to file:
  - the O(n²) dense mass-matrix bug;
  - the unknown-size parameter failure at `ODEProblem`;
  - an indirect-indexing comment on MTK #5078;
  - a scaling comment on #5139.
  Nobody here posts them.
- [x] (merge 2026-10-07, D-169) **P6.0bv** (D-164) `mtkcompile` of an edge-scope `@after_mcs` fails with an opaque `KeyError: :edge`. Support edge-scope MCS updates, or refuse them with a clear `ArgumentError` naming the construct; then extend the P6.0bp test to the compiled form. Small–Medium (D-169: supported, `distance` and the edge environment made available to edge updates).
- [x] (merge 2026-10-07, D-172) **P6.0by** (D-172; from the P6.15e review, AUDIT A-80) MakiePotts per-cell colours: hash the identity key well so neighbouring ids get clearly different colours; regenerate the OpenVT docs figures and the F5 per-cell videos. Small.
- [ ] **P6.0bz** (from P6.0bb, D-171) Find the per-checkout timing offset. Two checkouts of one commit differ by up to 1.0 % CPU and 2.3 % ROCm (Merks 100², Wortel) after pinning and seeding; is it the per-path precompile cache or the code layout? Shrinking it tightens the A/B margin. Low priority.
- [x] (merge 2026-10-09; D-209) **P6.0ca** (D-209) Refuse σ-dependent gathers in `cells(…)`/`edges(…)` energies at `mtkcompile` (they were missing from ΔH); clear contact-scope refusal; ΔH oracle tests; re-freeze the P6.0at and P6.0ba fixtures that used the form; correct AUTHORING §4 on the self-check. Optional later: exact local ΔH for the self-comparing form.
- [x] 0e9a071e 2026-10-13 **P6.0cb** Status page: record 04 marks its negative controls `kind = control` with PASS meaning "behaved as required" (C-V1, C-V9, C-V12, C-V16), while 01/01b controls must FAIL; `docs/status/render.jl` counts 04's as ordinary PASS rows. Give records one control convention (e.g. a `required` column) and count controls as "N of M as required".
- [x] **P6.0bw** (from P6.0bb) ROCm synchronize cost in library code. AMDGPU's default `synchronize` spins briefly, then waits on a HIP host callback through Julia's event loop. A benchmarked Graner–Glazier MCS read about 20, 47 or 2500 ns/site depending on which path it took; spinning on `hipStreamQuery` reads a stable 13.7.
  - Measure what every `KernelAbstractions.synchronize` inside `step!` costs on ROCm: host passes, lifecycle readbacks, saves.
  - If it is material, add a backend-neutral wait helper. It must be safe for hostcall kernels: a GC safepoint, a yield and a timeout.
  - Gate it with the paired A/B on ROCm.
- [x] (merge 2026-10-07, D-167) **P6.0bx** (from the P6.0bb review) The frozen `p6_0s_v7_tooling.jl` L2 check fails on Linux. It asserts that no `/tmp/` path appears in the sandboxed `exclusive.sh`, but `mktempdir` lives under `/tmp`; base 9efdf924 fails the same way.
  - CI never runs `benchmark/test`, which is why CI is green.
  - Fix through a test-author re-freeze, and add a CI step that runs `benchmark/test` with `TMPDIR=$RUNNER_TEMP`.
- [x] **P6.0bs** (D-159; after bm–bo) A frozen test that checks every MTK claim the paper makes, plus the paper and docs wording (plan §5).
- [ ] (superseded in substance by the v0.5 name and export audit, D-394 to D-397; the extra items below that the audit did not cover are not verified) **P6.0z** API surface audit and correction. This is the last item of step 0: it starts only when every other P6.0 row is merged, so it audits the API those rows leave behind (D-075 breaking batch, P6.0o `AbstractSystem`, P6.0k2/P6.0c2/P6.0m3/P6.0n fixes). Include from `research/initial-state-review.md`: `Any()` cannot be a Potts name (shadows `Base.Any`: layout `into`, D-075 Q5 `clamp = Any()`), and `Box` in `@create … at = Box(lo, hi)` clashes with Makie's `Box`. Also folds in the fingerprint corner cases (D-134): P6.0az; fix if cheap, else document as best-effort. Also (D-136, maintainer): consolidate the fingerprint tests into one frozen suite `lib/PottsModels/test/acceptance/fingerprint.jl` — the fingerprint testsets of p6_0p, p6_0aq, p6_0ar, p6_0as, p6_0at, p6_0ah, p6_0c2 and the pin blocks of p6_0t, p6_0x, p6_0au, p6_0aw, p6_0av, p6_0u, p6_0ag, p6_0ax, p6_0g; every distinctness, checkpoint-refusal and cross-session check kept; each published model and fixture pinned exactly once; touched files re-frozen under D-136. Also (P6.0ax review, D-134): gather bound-variable names, population variables and `rand()` addresses share one build counter (`_next_number!`, src/vocabulary.jl), so an `@observed` fold written before other statements shifts later names and `rand()` addresses — the fingerprint changes and, under a fixed seed, the trajectory changes (adding a diagnostic changes results). Give `rand()` addresses and bound names per-statement or canonical numbering at `mtkcompile`; re-pin under D-136. Priority before reproductions that add observables to seeded runs. Also (P6.0o review): a component's algebraic observed queried as `dc₊z` gets "namespaced by another system" — say it is substituted and suggest `@observed`; `s.λ` on a `CompiledPottsSystem` is a FieldError; `Potts.parameters` vs `ModelingToolkitBase.parameters` differ for component models.
  - **Status 2026-11-16 (partial; not started as an audit).**
    - P6.0az is closed by F4-E15 (bbd7db01).
    - Public names have docstrings, and QA checks `Docs.undocumented_names` (D-281 H2).
    - Fingerprint tests are property tests in `test/fingerprint_properties_tests.jl` (D-282). The D-136 "one frozen fingerprint suite", every "re-pin under D-136" and the "frozen public-API snapshot" accept below are obsolete as written (D-274, D-275).
    - `research/api-surface-audit.md` does not exist. `_next_number!` still exists (`src/draws.jl:6`); whether the build-counter ordering issue remains is not checked.
  - **Scope.** Every exported and `public` name of Potts, CorePotts, MakiePotts and PottsModels: types, functions, macros, DSL vocabulary, keyword arguments and their defaults, and error messages a user sees.
  - **Audit.** An adversarial review writes `research/api-surface-audit.md`, one table row per name: what it is, who uses it, and the finding. It checks:
    - naming consistency, e.g. the `CPM*` names left after `PottsProblem` (`CPMAlgorithm`, `CPMFunction`, `CPMState`, `SequentialCPM`, `CheckerboardCPM`), and SciML/MTK conventions (D-075);
    - keyword names and defaults that are consistent across constructors, `solve`, `remake` and layouts;
    - names that should not be public (internal helpers reachable through exports or the ExplicitImports allowlists);
    - public names missing a docstring, and docstrings that are stale after D-075/D-076/D-077/D-078;
    - leftovers: names no code path, test or tutorial uses;
    - the `POTTS_NONPUBLIC_QUALIFIED` and other ExplicitImports allowlists, each entry justified or removed.
  - **Correction.**
    - Non-breaking fixes land directly: docstrings, `public` markers, error messages, allowlist trimming.
    - Breaking ones (renames, removals, keyword changes) are collected into ONE proposal for the maintainer to ratify as a single DECISIONS entry, as D-075 was. They land with no aliases (D-028), with PottsModels, tests, benchmarks and tutorials updated in the same change.
  - Accept: the audit document exists and every finding is resolved, ratified for later, or rejected with a reason.
  - Accept: every exported or `public` name has a docstring (`Docs.undocumented_names`), and Aqua and ExplicitImports are clean. Surface changes are reviewed in the diff; there is no API snapshot test (D-286, replacing the frozen snapshot).
  - Accept: Documenter `checkdocs = :exports` passes with no missing docstrings, and Aqua and ExplicitImports are clean, with allowlists no larger than before.
  - Accept: the gate is unchanged, and generated code and fingerprints are unchanged except where a ratified rename touches them.

### Step 1 — Sorting (GG + Osborne CP), pilot reproduction

- [x] (merge, 2026-09-30; D-056, D-057) **P6.1a** R2 first slice: `Tiling`, `Scatter`, `Frame`, with an overlay algebra;
  the output is an SII operating point. Accept: layouts round-trip through `PottsProblem`;
  3D and hex tilings.
- [x] (merge, 2026-09-30) **P6.1a3** P6.1a review nits:
  - on periodic axes, clamp the grown box side to `min(s + gap, n)` in the Scattered area
    bound (it now rejects feasible requests when gap ≥ n − s);
  - warm the 300² split-timing test;
  - optionally, dense per-cell buffers in the split bucketing.
- [x] (merge, 2026-09-30) **P6.1a4** `_warn_split` allocates its `Int32` visited array lazily, only when a cell
  needs a flood fill (it is 32 MB at 200³ today).
- [x] (merge, 2026-09-30) **P6.1a2** `Frame` on a masked lattice paints the domain boundary (P6.1a review).
  Today a frame on a lattice with a domain always throws.
- [x] (merge, 2026-10-05; D-138) **P6.1a5** Move `VoronoiBall` (added to PottsModels in P6.1b2) into `src/layouts.jl` as
  - Initial-state vocabulary (`research/initial-state-review.md` §2, §4): shapes and points scoped to 09/11 (`Sphere`, `RandomPoints`, `Voronoi(points; region, lloyd)`, `Center()`); the GeometryBasics decision (Q1: reuse only round shapes and `Point`, closed membership; index boxes stay ranges); `Voronoi` replaces `VoronoiBall` only if it reproduces its σ or D-063's area statistics (Q3); shape layers clip to the domain and report `clipped` (Q5, D-057 amendment).
  a core layout, next to the planned `Spheres`. It needs a DSL and export review, and moves
  the StableRNGs dependency to Potts only.
- [x] **P6.1a6** (merge, 2026-10-01; D-091) Layout protocol of D-075 (amends D-057): `paint!(op::LayoutState, l, lat)`, the layout report, `Tiling(partial)` and `splits`. From `research/initial-state-review.md` §4 (coordinator-adopted 2026-10-01; peer research from the user's "using morpheus as a heavy heavy inspiration"). Land before P6.0z.
  - The public extension method becomes `paint!(op::LayoutState, l, lat)`; every layer is rewritten in the same change (`Tiling`, `Scattered`, `Frame`, `InsertUntil`, `Overlay`, PottsModels' `VoronoiBall`). Public accessors `new_cell!`, `assign!`, `owner`, `kindof`, `ncells`, `record!`, plus lattice queries so no layer reads `LatticeSpec` fields. `paint!(σ, kinds, …)` and `layout_tally` are removed, no alias (D-028).
  - `layout(l, x; report = true) -> (op, report)`: one row per leaf layer in paint order (`requested`, `painted`, `dropped`, `misses`, `counted`, `splits`).
  - `Tiling(…; partial = :skip | :clip)`: `:clip` keeps boxes cut by region ∩ lattice; the docstring states the CC3D difference (CC3D clips at the lattice only).
  - `splits = :warn | :allow` on every layer; a cell is exempt from the split warning only if every layer that cut it allows splits.
  - `SciMLBase.remake(::AbstractLayout; kw...)` re-runs the keyword constructor (it throws today).
  - `akeeb_layout = overlay(Tiling(…; partial = :clip), InsertUntil(…; splits = :allow))`; `_AkeebSlab` and the `NullLogger` in `akeeb_state` are deleted; the width check stays.
  - Accept: Akeeb σ, kinds and painted/misses/counted byte-identical to today at 500×300 and 99×60, both seedings, ≥ 4 seeds (reproducer `/tmp/initstate-review/p1_akeeb_clip.jl`); `akeeb_state` emits no log record while an unrelated `@warn` inside a layer still surfaces; the custom test layer uses no `LatticeSpec` field; `remake(Scattered(…); seed = 2)` and `remake(InsertUntil(…); misses = :retry)` work and validate; re-freeze (D-060 style, assertions unchanged, API calls only) of `acceptance/p6_2a_akeeb_analysis.jl` and `acceptance/p6_2a2_akeeb_inventory.jl`; gate and fingerprints unchanged; Aqua, JET, ExplicitImports clean.
  - Not in this row: `into`, `shortfall`, `set_column!`, `add_link!`, shapes.
- [x] **P6.1a7** (merge, 2026-10-01; D-094) `Scattered` overlap test against an occupancy mask (after P6.1a6; same file). Today O(placed) per draw (`layouts.jl:179`): 3.5 s for 4·10⁴ squares at 3000².
  - Accept: σ identical to the pre-change version over a seed grid, closed and periodic (the dilation wraps), 2D, 3D and hex; 10⁴ cubes of 5³ at 200³ under 50 ms (≈ 480 ms today, `/tmp/initstate-review/p3_scattered_cost.jl`).
- [x] (merge, 2026-10-01; D-088) **P6.0e2** Using `m′` for a cell variable `m` gives a bare UndefVarError. Emit a Potts
  error ("primes exist only for site/field variables"). Also check programmatically built
  `PottsSystem`s for declarations named `x′`.
- [x] (merge, 2026-10-05; D-139) **P6.1b** R16 analysis in the docs: boundary-length decomposition, annealed-copy
  measurement (D-051 item 6: in Potts.jl's docs unless a composable package is merited).
- [x] (merge, 2026-09-30) **P6.0a2** capacity-limited mixed-division test in `lib/CorePotts/test/compartments.jl` (P6.0a review nit 2).
- [x] (merge, 2026-09-30; D-059, D-060, D-063) **P6.1b2** follow-ups from the P6.0h review:
  - `graner_glazier_state` gains a paper-size single-aggregate generator (≈ 1000 cells),
    so the FULL run can test the size-driven targets.
  - `papers.jl` anneals each regime with that run's own J and T. The frozen file is edited
    under a DECISIONS entry. The reviewer measured a bias of 0.005–0.01 toward the effect.
  - The public-names guardrail (`guardrails.jl`) is extended to `lib/PottsModels/reproductions/`.
- [x] (merge, 2026-09-30) **P6.0h2** P6.0h review nits for the 09 tutorial:
  - "consistent with the medium share" instead of "which passes";
  - a caveat on the time-dependence and uncertainty of `PAPER_MEDIUM`;
  - a plateau criterion that also checks the slope over the last decade;
  - hide the diagnosis helper code (`#hide`).
- [x] (merge + freeze, 2026-09-30; D-072) **P6.1c** reproduction 09 (V-target audit done 2026-09-30: freeze from spec 09 §9.1 only; the tutorial prose was ratified with 8 changes). Reproduction 09. Frozen: `reproductions/09_cell_sorting.jl` from 09 §5.
  **Gate:** S1 provenance flag.

- [x] (run 2026-10-05, 8eb9d210; every binding row passes except V-PRE3 (b)) **P6.1d** Run reproduction 09 in FULL on an idle machine: `POTTS_FULL_REPRODUCTION=true`, 1000 cells
  per replicate, about 25–40 CPU-min each. Record the verdict table in PROGRESS and send it to the spec
  owner. There is no code change: the page is frozen (D-072).
- [x] (run 2026-10-05, 0eb1ea72; every binding row passes except V-PRE5 "one dark cluster @ 10⁴", 0.815 vs ≥ 0.90; sent to the spec owner) **P6.1f** (D-144; spec 09 §9.4, peer spec-owner ruling) Rerun reproduction 09 in FULL on an idle machine with the
  amended page: `MARGIN = 60` (347²) and the isolation-guard row. It costs about 2× P6.1d. It replaces P6.1d as the record for
  every row; P6.1d stays on record as a FAIL of V-PRE3 (b) caused by periodic-image contact. Record the table in PROGRESS,
  send it to the spec owner, and report it in the phase report as a pre-registered failure explained after the run.
- [x] (run 2026-10-06, 192 runs on the PC; D-151 outcome: stays a reported deviation) **P6.1g** (D-151; spec 09 §9.5) Late-stage coarsening in reproduction 09 is an open deviation: V-PRE5's one-cluster clause fails in P6.1f, and both published runs coarsen faster than almost all of our 22 replicates after 10³.
  - First, cheaply: the distribution of the time to a single dark cluster over ≥ 20 replicates, against the paper's ≈ 5000.
  - Then test the candidate causes: T against the effective line tension, the cell-size difference (V-GG6), and the aggregate size and spread.
  - The targets are unchanged. It is reported in the phase report as a science question (AUTONOMY §7.5), and the author question is in README §5.
  - **Bounded pass (D-156, running on the PC).** ≥ 20 more replicates, then one scan per candidate cause; if none explains the gap, a fresh seed set. After that it stays a reported deviation. The question goes to Glazier through the PI sheet.
- [x] (merge 2026-10-07, D-166; T = 80 is a deviation: cells disappear too slowly) **P6.1h** (D-151 outcome) Put V-PRE7, the sorting temperature regimes (spec 09 §8.5), on the 09 page, as an independent check of our temperature scale. P6.1g found that late coarsening is strongly T-sensitive.
  - It needs a re-freeze of the page and test under a new D-entry; it can share the re-freeze with P6.0bd/P6.0bf.
  - Runs at FULL on the PC.
- [x] (merge, 2026-09-30; D-076) **P6.0m** Confirmed small defects, found in the API-synthesis review and verified by
  script:
  - `Chemotaxis` forces `new != 0` (`src/vocabulary.jl:636`), so a retraction drive reads 0.
  - `connectivity(k)` accepts 0 components: a copy into an isolated fragment or into a
    cell's last pixel is allowed. Fix it to match CC3D's `!= 1` rule (D-074, maintainer), and
    revalidate the frozen Akeeb tests.
  - `a` and `b` are not reserved: a parameter `b` is shadowed by the edge endpoint inside
    edge terms.
  - `integral` reads the previous MCS's site values when they are written in the same
    `@after_mcs`. Document the ordering, or fix it.
- [x] (merge, 2026-10-01; D-080) **P6.0m3** `s ~ integral(Pre(w))` in `@after_mcs` fails with `FieldError: no field
  integral_…` (pre-existing on 8b14051; found by the P6.0m reviewer, `/tmp/p60m/rv1/probe_pre.jl`).
  The start-of-after integral refresh also runs before the Pre-snapshot `CopyPhase`.
  - Accept: an integral of a `Pre` operand reads the block-start values over the σ the block sees (post-sweep in `@after_mcs`; the frozen test's definition).
  - Accept: a regression test covering both orders.
- [x] (merge, 2026-09-30) **P6.0m2** (D-075, breaking batch part 1) `CPMProblem → PottsProblem`, supertype
  unchanged, no alias; `SciMLBase.isdiscrete(::AbstractPottsAlgorithm) = true`. Every
  package, test, benchmark and tutorial is updated in the same change. Accept: all suites
  pass, the gate is unchanged, and no `CPMProblem` remains outside DECISIONS and PROGRESS.
- [x] (merge, 2026-10-01; D-082) **P6.2a2** Refactor `akeeb_state` onto `InsertUntil` (`misses = :count`, `fraction = 1//4`)
  and expose the counted inventory (spec 10 V-A1(a)). This changes the RNG stream from
  MersenneTwister to StableRNG, so the frozen `papers.jl` band must be revalidated.
  StableRNG only (D-075): the `clock`/`cue` expression defaults move to P6.4a.

- [x] (merge, 2026-10-03; D-106) **P6.1e** `graner_glazier_aggregate`'s default 10-site margin lets a long sorting run join the aggregate to its periodic image (seen in the 10⁴-MCS paper run, which uses `margin = 60`). Raise the default margin (≥ 60) or make the default lattice closed, and re-check the frozen sorting reproductions that call it.

### Step 2 — Akeeb

- [x] (merge, 2026-09-30; D-073) **P6.2a** R2 `InsertUntil` (general "repeat until ratio" placement; refactor P6.2c's
  seeding onto it, with a counted-miss option); R16 code-definition metrics (per-column
  areas, the `find_peaks` port per D-069, BFS clusters).
- [x] (merge, 2026-09-30; D-068, D-071) **P6.2c** Akeeb seeding per D-068 (MD-1).
  - Default: emulate the authors' ghost leaders; keyword variant: retry.
  - Re-baseline the frozen `papers.jl` Akeeb testset (ensemble band; μ = 24) and the gate's Akeeb case.
- [x] (merge, 2026-10-05; D-142, D-143) **P6.2b** (V-target audit done 2026-09-30: freeze from spec 10 §5.3, with 12 READY rows and 3 PARKED; SciPy 1.7 `find_peaks` finger detection is exact against stored outputs; do not reuse `akeeb_metrics.jl`). Reproduction 10 against the authors' 13,310-run data (10 §5).
  Frozen: `reproductions/10_akeeb.jl`. **Gate:** A5 default μ (D-050: μ = 24, pending
  confirmation).

- [x] (merge 2026-10-07, D-163) **P6.2d** (D-156) Akeeb FULL extras.
  - Un-park V-A6 with the area-equality classifier.
  - Run the V-A7 full-sweep |r|, and V-A3–A5 at FULL, on the PC, with D-146 records.
  - V-A8/A9 go on the PI sheet.

### Step 3 — Merks 2006 + 2008

- [x] (merge 2026-10-07, D-167) **P6.2e** (D-163) The page-10 FULL-record test recomputes V-A6's R3 (phenotype counts from the committed `sweep.tsv` against A's classified counts) and V-A7's six |r| values, instead of reading the PASS strings. Small; test-author re-freeze.
- [x] (merge, 2026-10-05; D-140) **P6.3a** R4 topology values dispatched on geometry; the soft E₀ drive; `Global()`
  placeholder. Accept: the soft-connectivity sibling; hex and 3D ring tests.
  - D-075: `track = (:ΔH,)` → `stats.accepted_ΔH` (01 F9); `nothing` when off, and the
    A/B is unchanged.
  - Accept: sequential `track` needs a CorePotts hook, so the generated accumulator sees
    `dH` inside `sequential_mcs!`. This changes the CPMFunction signature.
  - Accept: on the checkerboard (§2.13), propose writes ΔH, and likewise `count`, to
    **per-colour scratch**. Commit adds it to the lattice-indexed accumulator only if the
    copy won, so earlier sub-cycles are never zeroed.
  - Accept: the per-MCS reduction into a host `Float64` is a device sync. Either reduce
    only at save points, or state and measure the per-MCS sync on Metal.
- [x] (merge, 2026-10-06; D-145) **P6.3b** R5 `@boundary` per face with a masked clamp every substep; field phase
  placement and an explicit phase order. The phase order **is** `@schedule`, with the
  `step!` restructuring of api-synthesis §2.12; D-035 is amended (D-075) in the same change.
  - Accept: the gate is unchanged on CPU, and the Metal A/B is ≤ 1.01 for the five gate
    models.
  - Accept: the absorbing frame keeps c = 0 on the ring after every substep.
  - Accept: PDE-before-sweep ordering is observable in a two-phase test.
- [x] (merge, 2026-10-05; D-141) **P6.3c** R2 `Eden` + splits.
  - Initial-state vocabulary (`research/initial-state-review.md` §2, §4): `Eden`, a host-routine `Splits` (not the lifecycle routine), `RandomPoints(replace = true)`, and `shortfall` with its first `:allow` consumer.
- [x] (merge, 2026-10-06; D-153) **P6.3d** Merks split into `Merks2006` and `Merks2008` per D-050 M1–M11: the frame,
  - Initial-state vocabulary (`research/initial-state-review.md` §2, §4): port `merks_state` to `Scattered(282, (7,7); region, kinds = [:endothelial], seed, gap = 1)` (same algorithm, draw-for-draw identical under a shared RNG) — **user-approved 2026-10-01 (D-087)**; it changes the gate's Merks initial state, so re-check the gate and the `mechanisms.jl` seeds.
  15 FTCS substeps, relaxation and `mode = :extension_retraction`. Frozen:
  `reproductions/01_merks.jl` (V-E1…, V-C1…). **Gate:** M1–M7 sign-off (approved, D-050);
  L 50 vs 60 remains an author question.

  - **Maintainer rulings (D-156).**
    - The ring rule at a closed edge matches TST: out-of-domain sites count as a cell in `ring_cells` (P6.0ae).
    - Digitise 01b Figs 5, 7–10, 12 and 13 and target them through the continuous-χ superset (M7), with inferred parameters flagged.
    - Show both clocks: relaxation-end time is the primary axis, with a note giving the code-MCS offset.
- [x] (merge, 2026-10-06; D-153, folded into P6.3d) **P6.3e** The 2008 contact-inhibited variant uses 20 neighbours (`NeighborOrder(4)`) for contacts and copies, as the authors' parameter files do; `contact_inhibited = true` keeps `Moore(1)` today (topology audit §6.1). Folds into P6.3d's 2008 set; a `Frame` border must then be 2 sites thick (TST border contacts reach through the √5 stencil). No frozen gate uses `contact_inhibited = true`.

### Step 3b — OpenVT monolayer benchmark (parallel track; D-147, spec 15)

**Closed (2026-12-02, D-372, issue #143).** The submission is not pursued. The packager,
`OPENVT_PACKAGE_BULK`, the reproduction page, `reproductions/data/15/` and the frozen 15
tests are removed; the items below are history and their files are at commit `42937965f`.
The models (P6.15b, P6.15c), the analysis port (P6.15d) and a statistical
`CheckerboardCPM`/`SequentialCPM` test stay.

Goal (user, 2026-10-05): put Potts.jl in the OpenVT monolayer lineup.
- Follow the manuscript wherever possible.
- Recreate every simulation figure and meet every submission requirement.
- Include the 1D-chain mechanical calibration.
- Publish all results as offline files in the docs.

Full runs are offline (D-146).

- [ ] (FULL record and page merged 2026-10-08, D-184; V-C12 re-defined to the MCS-0 reference 2026-10-09, D-200: 37/37 pass; 01b figure targets and video clock overlays open; the attempts row is now required by D-200 item 2, superseding "drop the Attempts per MCS row". 2026-11-16: the 01b figure targets are merged, 24215292 2026-10-09 (D-202), with a FULL record, 4fa7f520 (27/29 rows, 7/7 controls); no commit found for the video clock overlays; the "re-freeze" mechanism is gone, D-275) **P6.3f** (D-153–D-156; after P6.3d merges) Update reproduction 01's page and test through a test author (the re-freeze step is gone, D-275).
  - Remove the cell outlines (page lines ~179, 203, 234).
  - Add the four-column deviations table, seeded from D-153 Applied's rows. Drop the wrong "Attempts per MCS" row (CorePotts already matches TST's interior-site count) and fix §2 Units.
  - Make the relaxation-end time the primary axis, with the code-MCS offset noted.
  - Add digitised 01b Figs 5, 7–10, 12 and 13 as targets through the M7 continuous-χ superset, with inferred parameters flagged. The model side is ready: `χcc`, `merks2008_sprout_layout(; divisions = 8)` on 502², and `track = (:ΔH,)`.
  - Run the FULL tier on the PC, with D-146 records; the FULL run decides V-C3's low plateau.
- [x] (merge, 2026-10-09; D-193, D-195, D-196) **P6.3g** (D-189) Connectivity vocabulary, surface (research/connectivity-vocabulary.md §8, §14; rulings §13.1).
  - **Rule values.** `Local(; gain = true, adjacency = :face)`, `ArcOrPair()`, `Simple(; adjacency)` (2D square and hex, 3D cubic) and `connected(c; rule)`.
  - **Helper.** `connectivity(…; rule, penalty)`: the veto form in `@constraint`, the penalty form in `@drive`; misuse is a build error.
  - **Folds.** The `shell` relation, the `pieces` fold (renamed from `components` with no alias; `p6_3a` and every reference are renamed in the same change) and the `distinct` fold. The old names other than `components` stay as aliases.
  - **Docs.** One docs page with the mapping table (provenance lives there, not in the names).
  - **Ruling 10.** `Local()` refuses a full shell of the losing cell, as CC3D does.
  - *Accept:* the enumeration oracles (§12) pass, including gain and both adjacencies; aliases lower byte-identically; each build error is tested.
  - **Re-freezes.** Every re-freeze forced by rulings 3, 6 and 10 goes through a test author: the legacy `MerksVasculogenesis` `rule = :local` and the full-shell pins.
  - **Akeeb.** Its frozen record test plus an A/B shows no change.
  - **FULL records.** Any FULL record whose dynamics change is re-run on the PC and reported under D-154.
- [x] (merge, 2026-10-09; A/B passed with mb13/mb14) **P6.3h** (D-189; after P6.3g) Shell kernels.
- [ ] (no re-render commit found on `origin/monorepo`) **P6.3g-v** (D-196) Re-render the default-build model-page video `paper_runs/merks_vasculogenesis` under the new `Local()` rule (legacy MerksVasculogenesis dynamics changed); on the PC.
  - One shell read per generated function, a 2D run-count kernel for `Local()`, and a table-driven 3D flood fill with no div/rem in the loop.
  - *Accept:* oracles unchanged; A/B ≤ 1.00 within the controls' spread (D-171); zero warm allocations; Metal and ROCm equal the CPU.
- [x] (folded into P6.3g, D-193; merged 2026-10-09) **P6.3i** (D-189) Gain-side and hole negative controls (§12) on `Moore(1)` and `NeighborOrder(2)` proposals.
- [x] (merge, 2026-10-09; D-192, D-194; a67f16da) **P6.3j** (D-189, ruling 12) Cell-scope Euler-characteristic tracker (holes, and 3D tunnels) as an observable or energy.
  - Exact local χ updates per copy from the 2×2 (2D) and 2×2×2 (3D) configurations.
  - Design note first.
  - *Accept:* enumeration oracles on small lattices; an A/B showing zero cost for models that do not use it.
- [x] (2026-10-08; D-191) **P6.3k** (D-189, ruling 11) Check the CC3D 4.3.1 source (connectivity plugins; Akeeb's Penalty 1e5 against the current source's soft 64) before any "exactly CC3D" claim.
- [x] (merge, 2026-10-09; D-191) **P6.2f** (D-191) Page 10 (Akeeb) text from the CC3D source check: one sentence that the 2D XMLs ran with Penalty 1e5 (honoured in 4.3.1/4.6.0, a veto at T = 10) while CC3D ≥ 4.7.0 returns a hard-coded 64; a deviations row for the (0,0,0) off-lattice ring read at the closed bottom edge (we read off-lattice as nothing; suspected small, bottom-wall cells only, unmeasured). Through a test author if page 10's frozen test pins the deviations rows.
- [x] (2026-10-05; D-147) **P6.15a** Spec 15 (`research/model-specs/15_openvt_monolayer.md`).
  - Written by the peer session "Potts.jl models and publications".
  - Verified as v3 against M, G at 54f375f and TSTgh at 7ae1636. The verification log is in the spec.
- [x] (merge, 2026-10-05; D-148; FULL record 2026-10-05, every V6–V8 row passes) **P6.15b** F2 and Table S5 mechanical calibration (spec 15 §4.2, P1–P12; gap G10).
  - The test author freezes V6–V8 and a P11 unit test: the 11-bead free-end spring–dashpot reference matches `relaxation_exact.csv` to 1e-6.
  - Implement the fixture: strips on a 5-row periodic lattice (one `Tiling` per region plus `overlay`), the A* switch at t = 0, unwrapped centroids, the 90% crossing and the MSE.
  - FULL run: 100 seeds × λ ∈ {1, 2, 3, 5}, for the 11- and 21-chains. It sets T_Potts, which every other row uses.
- [x] (merge, 2026-10-06; D-150) **P6.15c** Model update to Table S1 (spec 15 §5) with a D-entry: replace the 2024 defaults or keep them as a documented variant. Close these gaps:
  - G1: per-cell free-surface fraction f_i over Moore(1), exact and incremental, as a general contact fold, not model-named.
  - G2: a per-daughter normal draw of X, redrawn while ≤ 0, on the counter RNG, with a deterministic X ≡ 2 mode. Start it in parallel with P6.15b.
  - G5: a disc start.
  - G6: a domain guard.
  - G11: stops at 1000 and 10⁴ cells and the O2 snapshot writer. Use the existing `DiscreteCallback` plus `terminate!` (G7).
- [x] (merge, 2026-10-05; D-149) **P6.15d** Analysis port (G8; can run in parallel with P6.15b):
  - a concaveman port and a `metrics.cpp` port, with the inhibition fractions of M's Category 3 analysis (spec item A3);
  - the O1–O6 writers.
  - Accept: byte-identical `metrics.csv` on the consortium parameter-plane set, against a `-ffp-contract=off` reference build (spec 15 D11). No `fma`, `muladd` or `@fastmath` in the geometry kernels.
- [x] (merge 2026-10-07, D-168; V4 fails V4.2, V4.3, V4.5 as D-154 deviations; consortium TST_5T and Morpheus_5T pass 7/7 under the frozen rules) **P6.15e** F5: 100 runs of 1000 cells, case (b). Target V4, with a negative control.
- [x] (merge 2026-10-08, D-173; all rows pass, controls fail; V1 warning for P6.15g) **P6.15f** F3 (deterministic case (f) and stochastic case (b)) and F8 (V5), overlaid on the consortium data.
- [x] (merge, 2026-10-08; D-174, D-178 amendment: FULL sweeps record af1d4c19, 160 runs, 15 of 18 pass; V1, V2.1.1x, V3b FAIL under D-154, C13/Q20 leading candidate) **P6.15g** Profile throughput first (G9; `BoundarySite` is P6.4b), then the sweeps for F6, T1 and F7 (spec 15 §4.3). Targets V1, V2, V2b, V3 and V3b; runs past 20× are capped.
- [x] **P6.15h** F1 (the Potts.jl panel and banner) and F4 (the free-surface schematic, with a unit test that G1 equals the drawn count).
- [x] **P6.15i** Docs page "OpenVT monolayer benchmark":
  - every figure in M's layout;
  - a differences table, which is spec 15 §1.1 plus the deviations;
  - offline data and provenance under `reproductions/data/15/`, with videos as release assets (D-146).
- [x] **P6.15j** The submission package in the consortium layout (`implementations/Potts.jl`, `results/Potts.jl`), prepared locally. Submitting it to the consortium is the maintainer's call.
  - (D-204) Complete the submission package: O1 recorder + PC re-run of cases a, b, e, f (stop MCS and N must match runs.tsv); O2 for (b); A3 shares from O1; MIT line; pending items become required; re-freeze the package test; build outside git; no upload to G until the maintainer says so.
- [x] (merge 2026-10-10; D-211, D-212) **P6.15k** (D-211) Follow the 9 Oct 2026 manuscript draft.
  - R3: relabel the metrics figure Fig 8 → Fig 9 (page 15, package README).
  - R5: test the Fig 7/8 label quantity (concave-hull C/C_circle?) on G's CC3D Fig 7 colonies against 1.68/2.14/2.89, on the PC; adopt only if it matches, else Q24 on our open question list.
  - R1: Fig 7 colony grid, Potts row 5×/10×/20× from the sweeps record (O5); render only.
  - R4: Fig 5 row re-rendered on the shared distance bins (0, 18.6, 37.2, 55.8, 74.4, 93).
  - R2: new Fig 8 β grid; five runs to 10⁴ cells at β = 0.625/0.9375/0.9875/1.007/1.0212 with an O5 writer, on the PC.
  - Package (D-204): R1, R2 and R4 become required figures; re-freeze the package test through a test author.
- [x] e2e527ba 2026-10-10 (D-217; bulk files moved to a full release, bfcaa874) **P6.15l** (D-213; tests frozen D-217) Email-ready OpenVT package: `split = :email` → core.zip (≤ 20 MB) + bulk/ (one zip per case for a public pre-release, < 2 GB each) + EMAIL.md cover note; size assertions in the package test. Also the Q25 wording (M over TST; no open question). D-215: G conformance (O1 `g`, header `R`, O2 0…99 zipped, O5 both parameters, descriptive O1 zips with seed dirs, Table 1 in core, O2 + O1 manifest on the bulk side, README/EMAIL notes).

### Step 4 — Foam

- [x] **P6.0cc** (D-009 gap, found by the P6.15m GPU probe) `solve(prob; backend = ROCBackend())` without an algorithm gives a bare `MethodError` for `init(::PottsProblem; backend)`; only `init(prob, alg)` exists (`lib/CorePotts/src/problem.jl:279`). Add the promised ArgumentError naming `CheckerboardCPM` on non-CPU backends, with a test. Done 2026-10-13: `init/solve(prob; backend)` without an algorithm run `SequentialCPM()` on the CPU and throw the D-009 ArgumentError naming `CheckerboardCPM` on any other backend (test in `lib/CorePotts/test/sciml.jl`).
- [ ] **P6.0cd** (maintainer, 2026-10-13) 64-bit-safe indexing for a record-size single-GPU run. The goal: max out the PC's unified memory (128 GB; about 110 GB reachable by the GPU through a small BIOS carve-out plus a raised GTT limit) for the largest CPM run on one GPU. Today three 32-bit limits stop far short of that:
  - the checkerboard claim priority packs the color-site index into a `UInt32` (`lib/CorePotts/src/checkerboard.jl:200`, it throws above 2^24 sites per color class), which caps the lattice at s^N × 2^24 sites (s = 3: 12,288² in 2D, 768³ in 3D) (fixed by D-246, below);
  - (D-237, merged) `draw` takes a 64-bit entity: a nonzero high word is folded into the key (`k0 ⊻ hi·W1`); `cell_entity` is 64-bit; `SequentialCPM` refuses > 2^32 mobile sites at init. Draws below 2^32 are bit-identical; A/B clean on CPU and ROCm.
  - (D-246, merged) The checkerboard claim word: above 2^24 sites per color, priorities are a keyed bijection `fmix32(j ⊻ k)` of the color index (k per MCS and color), unique without index bits. Up to 2^32 − 1 sites per color, refused beyond. The 2^24 regime is bit-identical. The new ceiling is 2^32 − 1 sites per color (s = 3: about 3.9e10 sites in 2D and 1.2e11 in 3D, more than the PC's memory holds).
  - (D-247, merged) The sequential and boundary-site target picks use two words above 2^24 sites (`bounded64`, bias ≤ n/2^64; the boundary sweep's second word is draw j's local index 1). The 2^24 regime is bit-identical. D-237's refusal is narrowed: plain all-mobile lattices are unlimited. `skip_interior` and frozen masks were refused above 2^31 − 1 sites, because their site lists were `Int32`.
  - (D-253, branch fix/site-list-width) The boundary list, the mobile-site list and the mask-refresh counters (host and device) take `Int64` above 2^31 − 1 sites (`site_index_type`, chosen once per array); smaller lattices keep `Int32` and their compiled code. The D-247 refusal is removed.
  - Remaining: whole-cell connectivity lists color sites as `Int32` (≤ 2^31 − 1 per color, refused beyond). The two unguarded paths the D-253 review found are widened by the D-253 amendment (branch fix/site-index-paths): conversion `#cv_first` and flags, and the flood stacks, take `site_index_type`; Metal refuses `@convert` above 2^31 − 1 sites.
  - Fix: a 64-bit claim word (priority bits plus site id) or a two-word claim, behind an A/B on the PC for the common case; the entity spread over two counter words (Philox has the room), so draws for entities below 2^32 are unchanged; refuse, never wrap, anything still out of range.
  - Accept: brute-force ΔH and seed-determinism tests unchanged; a test that builds a lattice past each old limit (CPU, small `nsteps`) or, where memory forbids, checks the index math on synthetic ids; A/B on the PC shows no slowdown on 04 and 15 at their usual sizes.
  - **Status 2026-11-16.** D-253 and its amendment are merged (232544f0, 2026-10-15). D-271 removed the claiming checkerboard and its D-246 claim word, so the "64-bit claim word" fix above no longer applies. The lockless checkerboard has its own 32-bit fields (`_block_lid`, `lib/CorePotts/src/checkerboard.jl:109`; `Int32` block ids, :120). They are not yet audited against this goal.
  - Not a prerequisite of P6.0z. Cheaper before cut-over, since the counter layout is part of the checkpoint fingerprint. The record run itself (lean 3D sorting, `Int32` σ, CI runner paused by explicit ask, literature check of prior "largest" claims, stated as N sites and M cells on one named device, not as a speed comparison) is a separate later item.
- [x] 9a518313 2026-10-11 (re-recorded for the lockless checkerboard 2026-11-05: record 164fe8e8, page 620bfa5c, D-271) **P6.15m** (D-214; D-225: docs only, not in the submission) "Potts.jl (checkerboard)" as a second OpenVT entry, from `CheckerboardCPM` with the same model, parameters and clock.
  - [x] m1 (frozen, D-216). Characterisation tests (test author): GPU checkerboard vs CPU sequential F3–F8 and O1 summaries over seeds, cases (b) and (f) first. Each difference beyond the seed spread is a deviation row with a cause; an unexplained one is investigated as a bug.
  - [x] superseded by D-225 (the submission keeps one entry; PottsModels has no checkerboard token and no `entries` keyword, D-226) m2. Generator and package: framework token as a parameter (`Potts.jl`, `Potts.jl (checkerboard)`; `Potts.jl_checkerboard`, D-215), its own seed ranges, results folder and provenance algorithm field.
  - [x] 9a518313 2026-10-11 (record 12db8acb to 3d57e7f3, calibrated at the production color count, D-224, D-227; lockless re-record 164fe8e8, 2026-11-05) m3. Full runs on the PC's GPU (ROCm; required by D-214), with a record under `data/15/`, including its own F2/S5 chain calibration (T(λ = 2); cycle 5T if it differs significantly from 156 MCS, else 775).
  - [x] 9a518313 2026-10-11 (re-scoped to page 15 by D-225 and D-226, cee9f2fe; Q27 withdrawn by D-225; page redone for the lockless record, 620bfa5c and 72b5209a, 2026-11-05) m4. Figures, page 15 and the package carry both entries; colour Q27; deviations table for the checkerboard entry.
  - [~] m5. (cancelled, D-225) (D-223) Checkerboard β/γ sweeps on the GPU at the entry's own T and α, for the inclusion gate (Fig 6 / Table 1); then a gate report (Fig 3, Fig 6/Table 1, Fig 9 vs the consortium spread) for the maintainer's call.
  - [x] m-doc. (merged e7ec82b5) (D-223) CheckerboardCPM docs note: one checkerboard MCS ≠ one sequential MCS (≈ 27 % of accepted copies commit at 4 colours); time-dependent parameters need the algorithm's own T or more colours; cite the D-220 ablations. ΔH brute-force evidence kept in citable form in the record.
- [x] **P6.15n** (D-229) OpenVT F1: reframe the Potts.jl closeup to about 70 % tissue (rim top edge to right edge), no outer margin, thin grey frame; rebuild `core.zip` and publish it (done: the 12 Oct release is immutable, so the new core went into `openvt-monolayer-submission-2026-10-12b` on a961e5a8).
- [x] **P6.ci** (D-232) CI speed: device-only GPU step (same ROCm kernel set), PottsModels in 3 shards, suites in parallel on disjoint core pairs; ~90 → ~30 min per push, no test removed.
- [x] (merge, 2026-10-08; D-188) **P6.4a1** (D-186; foam stream 1) Copy-scope `direction`: the source→target lattice offset, minimum-image on periodic axes, readable in energies, so γ(y_i, t)·(x_i − x_j) can be written. Also `Metropolis(tie)` if the foam T → 0⁺ protocol needs it.
- [x] **P6.4b2** (D-186; foam stream 2) Foam analysis functions in PottsModels (spec 04 §2.8): φ, neighbour lists and n, per-MCS T1 detection (A-15 counting unit), ρ(n), μ2(n), μ2(a), Eq. 9 spectra, N̄, yield strain. Merged 482e163a (D-187; power_spectrum on FFTW). For P6.4r: drop empty ids before topology_distribution; consider a log-binned spectral fit if α lands at the band edges.
- [x] ed25ee94 2026-10-09 (test D-190, page d43383a9, first FULL record 22b70946; provisional under D-154 with the F1 gate open, see P6.4e; later screens D-230, D-236) **P6.4r** (D-186; foam streams 3–5) Reproduction 04 (Jiang et al. 1999): frozen test from spec §5.2 V1–V20; the no-shear page; FULL shear runs once P6.4a1 lands.
- [ ] (partial: `direction` done in P6.4a1, D-188; an `at_init` phase exists. 2026-11-24: `mcs` is read in the copy scope, `docs/src/manual/drive.md:18`; at T ≤ 0 a tie is accepted with probability ½, `lib/CorePotts/src/algorithms.jl:11`; 2026-12-24: the small folds are merged, W0.5; copy-scope `time` is merged, #285; random cell defaults and `position` site defaults are merged, #296. Left: the Akeeb migration, #125, D-397) **P6.4a** R1: copy-scope `direction`, `time`, `mcs`; `Metropolis(tie)`.
  - D-075: **R17** initialization, as the `at_init` host phase: `A(cell) = volume`,
    `remake(u0 = sol[end])`, and `at_init` re-run on `remake(p = …)`.
  - D-075: the small folds (`argmax`/`only`/`var`, `init`/`default`, `Pre(neighbors(c))`)
    and the §2.6 energy ban.
  - D-075: Akeeb `cue`/`clock` become expression defaults from `Potts.init.<var>`
    streams. They get their own `papers.jl` re-baseline.
- [x] **P6.4b1** (D-177; user ruling 2026-10-08; priority: P6.15g waits on it) `BoundarySiteCPM`: a separate sweep algorithm that draws only boundary sites and accounts the skipped interior (null) picks exactly, so it is statistically identical to `SequentialCPM`. `SequentialCPM` is unchanged. CPU first; incremental boundary set under copies, divisions and deaths.
- [x] (merged 2026-11-28 as W0.4, D-358; no `UniformNeighbor` type: a plain relation is the uniform law; a `source` predicate is open) **P6.4b** R10: `ProposalLaw` (`UniformNeighbor`, `UnlikeNeighbor`, ~~`BoundarySite`~~ dropped by D-198);
  all-site attempt counting; fractional attempts per MCS at zero cost when unused (D-051
  item 2). Hastings acceptance (D-052).
  - Accept: the enumeration oracle for `MetropolisHastings()`.
  - Accept: the performance gate is unchanged for the default law.
  - D-075: the checkerboard thinning form (stream `CorePotts.thinning`); a sub-cycle index
    in `draw`/`_color_order!` for `attempts > 1`, bit-identical at 1; `@sweep
    MetropolisHastings` is an error.
  - (2026-11-16) The checkerboard items above name the colored, claiming checkerboard. D-271 replaced it with the lockless block scheme, and `_color_order!` no longer exists, so they need restating before work starts.
- [ ] (partial 2026-11-24: the one KernelAbstractions planner is merged, c92882dc 2026-11-22, and the host planner deleted. Partial evidence for the §3 acceptance bar: the merge message records a CPU A/B with candidate/base 0.998–1.006 against a pass margin of 1.040; the rest of the bar is not verified. The lifecycle efficiency branches `lp/lc-eff`, D-333, and `lp/lc-event`, D-337, are parked by user ruling 2026-11-24: not merged and not held for an A/B. No symbolic `@retire`, `@create`, `@transition`, `@discrete_events` or `@terminate` yet; gap G1) **P6.4c** R3: `@retire`, `@transition`, `rand(dist)`, `hazard`, `@discrete_events` →
  SciMLBase callbacks, `@terminate`.
  - (D-332; first in the parallel-first build order) One KernelAbstractions lifecycle planner on the CPU backend and the device replaces the host and device planners; every rule, `@create` and `@convert` included, is built once in it. Retire into a collective, create at a site set and state kept across a transition run on the device. The host planner is deleted only after the acceptance bar of `research/parallel-mechanisms.md` §3: the five host behaviors, transfer counters (a quiet device MCS at 0 syncs and 0 transfers), D-029 statistics and a CPU A/B. The new rules follow the user rulings P1–P3 of §3 (2026-11-22): the event precedence table with bounded resolution of retirement chains and cycles, collectives with target updates in cell order, and a staged form that always launches with no host fallback.
  - (D-162) `@discrete_events` (model scope, `t`/`mcs` conditions) and `@terminate` are stored as MTK `SymbolicDiscreteCallback`s from the start, so `ModelingToolkitBase.discrete_events(sys)` lists them. Per-cell, per-site, per-copy and structural rules are never listed as callbacks.
- [x] (2026-12-12, #125, D-396 freeze exception: `Tiling(size; stagger = (s, 0), partial = :wrap)` paints the brick wall, 2D only, and `sheared_foam_state` uses it; `widths` deferred to 0.6. Earlier, 2026-11-24: T1 counts and topology moments landed with the foam analysis, P6.4b2, 482e163a (`t1_events`, `topology_distribution`)) **P6.4d** R2 `BrickWall`; R16 T1 counts, topology moments.
  - Initial-state vocabulary (`research/initial-state-review.md` §2, §4): `Tiling(stagger, widths, partial = :wrap)` in place of `BrickWall` (04 is periodic in x); amends D-075 §3.3, **user-approved 2026-10-01 (D-087)**; confirm 04's layout reproduces exactly; the docs show a brick-wall recipe.
- [x] (2026-10-09; D-210: no κ_b fits, pinning cliff; stopped for F1) **P6.4r-kb** (D-203) Pre-registered κ_b scan on the ordered foam (test author freezes the protocol; PC free cores); decision rule (d); then re-freeze + re-run of 200 bulk jobs, or stop and go to the F1 gate.
- [x] (first FULL record merged 2026-10-09, provisional: 18/42 rows, 4/4 controls; κ_b scan under D-203 open) **P6.4e** reproduction 04. **Gate:** F1 (the shear form, γ₀); ships as provisional.

### Ergonomics (D-199; after the 2026-10-09 meeting, alongside foam and P6.3g/P6.9a)

API changes here follow D-254: no back-compatibility shims before the paper, so a change is a plain rename or removal with every caller updated in the same change (D-286). There are no frozen verdicts (D-275). Priority: E1, E3, E7 and E8 first, then E2 and E4, then the rest.

- [x] 4b91393a 2026-11-23 (D-334: entry lines `J[k₁, k₂] = v`, symmetric by default, `kind_names`; `sol[:kind]` still returns numbers and a categorical is documented through CategoricalArrays; `Pairs` removed) **P6.E1** Named kind tables and symbolic kinds.
  - Write `J[dark, light] = 11`, symmetric unless declared otherwise, alongside the positional matrix.
  - Results can be read as kind symbols or as a categorical (`sol[:kind]` today returns integers in `@kinds` order, with the medium first).
  - Build errors for a table of the wrong size and for a forgotten medium.
- [ ] (merged 2026-11-28 as W0.4, D-358; only the Getting started simplification is left: integer `attempts = k`, k attempts per site in one sweep with the other phases once per MCS; splitting an MCS into passes stays `repeat(n, sweep(fraction = 1//n))`; getting_started not yet simplified) **P6.E2** `attempts = k` (D-051 item 2), pulled forward from P6.4b: run in the paper's MCS (Graner–Glazier `attempts = 16`), then simplify getting_started's "3200 of our MCS are 200 of the paper's".
- [ ] (the v0.5 part is done, #282, #122: the lifecycle and `@convert_sites` deferral warnings say "Raise `capacity` to at least N", N the slots in use plus the new cells the round asked for, and `with_capacity` names the smallest capacity; growing the capacity during a run moved to 0.6, #276, D-396) **P6.E3** `capacity`.
  - Size it automatically, or let it grow, for growing populations (the OpenVT minimal run needs `capacity = 256` today).
  - At minimum, on overflow, say "raise capacity to ≥ N" with N.
- [ ] (open 2026-11-24; part of G1) **P6.E4** `@terminate` / a `stop =` keyword (P6.4c) for cell count, edge reached and time, replacing the `CallbackSet(edge_guard, stop_at_cells)` boilerplate.
- [ ] (open 2026-11-24: no `pottsplot(sol, i)` method found in `lib/MakiePotts/src`) **P6.E5** Plot shortcuts: `pottsplot(sol, i)` and `pottsplot(sol)`, alongside `pottsplot(renderframe(…))`.
- [ ] (open 2026-11-24: getting_started still says "about a minute", `docs/src/getting_started.md:162`; not measured) **P6.E6** Time to first run for a fresh user-written model.
  - Measure it on the PC. getting_started says "about a minute".
  - Update the sentence.
  - If it is still about 60 s, scope precompile or workload changes for un-shipped models.
- [ ] (partial 2026-11-24: typed errors and plain messages landed in conformance batch B5, D-292, and D-334 covers a table of the wrong size, a forgotten medium and an unknown kind name; the beginner-mistake list and its test are not done) **P6.E7** Error-message audit.
  - Write the ~10 most common beginner mistakes:
    - a wrong kind name;
    - a J of the wrong size;
    - a forgotten medium;
    - a misspelt section;
    - Float64 on Metal;
    - capacity overflow;
    - an unknown copy-scope name;
    - a parameter not in `@parameters`;
    - `remake` with a wrong key;
    - a missing `@named`.
  - Record what each prints.
  - Fix every unclear message so it names the offending item and suggests the fix.
  - Add the cases to a (non-frozen) test.
- [ ] (open 2026-11-24: `mixed_contacts` is still hand-written, `docs/src/getting_started.md:254`) **P6.E8** Getting started around built-in observables.
  - Replace the hand-written `mixed_contacts` loop.
  - `count_contacts` is symbolic-only, so either declare it as an `@observed` in the model or add a public helper for use after a run (decide in the item).
  - Show an "everyday observables" set: contact fractions, cluster counts, MSD/displacement, volumes by kind.
- [ ] (open 2026-11-24: the Connectivity rows carry no D-191 note, `docs/src/coming_from.md:32`, `:90`) **P6.E9** `coming_from.md`.
  - Add the lab's common CC3D patterns that are still missing (mitosis steppable and others).
  - Add the D-191 note to the Connectivity row: Penalty honoured in 4.3.1–4.6.0, a hard-coded 64 from 4.7.0, the hard form as the T → 0 limit.
- [ ] (open 2026-11-24: the home page has one video, `docs/src/index.md:93`; no CC3D speed FAQ and no "Start here" path found) **P6.E10** Docs polish.
  - A home page led by a strip of 4–6 videos (before the MTK term table).
  - Physical units (h, µm) next to MCS results on the paper pages.
  - A FAQ "how fast vs CC3D" with our own labelled numbers only, no head-to-head claim (D-154).
  - A "Start here" reading path through the manual.

### Step 5 — Fortuna (14a/14b), 3D

- [x] (merge, 2026-09-30; D-066) **P6.5a0** Liveness survey (D-065 Q6): CompuCell3D, Morpheus and Artistoo death,
  id reuse and exclusion semantics. The output is `research/liveness-survey.md` and a
  decision amending D-035/D-037, with performance deviations recorded.
- [x] (merge, 2026-10-14; D-231) **P6.5a** R6: cell references (`sibling`, `members`, `root`, `partner`, `x[ref]`);
  liveness per D-066 (alive ⇔ volume > 0; `birth` serial; `CellRef` references cleared
  at allocation boundaries; exact self-check credits); claim widening, with checkerboard validated
  statistically against sequential (D-065 Q7).
- [x] (merge, 2026-10-14; D-233) **P6.5b** R8: the shared ownership-delta routine (priority remove > convert >
  transition > divide > create); `@convert` (block form with `Fresh`, `created`,
  `budget`, each one a named `@schedule` phase costed per D-035 as amended by D-075);
  ownership hooks apply `clear_on_ownership_change`, and `@on_copy` never fires from the
  lifecycle (D-075 clarify). Fixes A-17.
- [x] **P6.5a2** (merge, 2026-10-15; D-243) (D-231 follow-ups; alongside P6.5c; E7 before P6.5d) E2 named pairs; E6 docs for cell references; E7 helpers `centroid(c, k)`, `minimum_image`, `cluster_integral` (api-synthesis §6.4; spelled `integral(x; over = cluster)` by the D-243 amendment), with their own tests.
- [x] **P6.5a3** (merge, 2026-10-14) (maintainer, 2026-10-14: "lets do the birth skip") Skip the per-round `birth` serial pass when the compiled model never reads `birth`. Decided at compile time from symbol use: `sibling` (lowest-birth rule), `birth[…]`, ordering reads, analysis hooks. Kept whenever anything reads it. Contract: trajectories bitwise unchanged with and without the skip (birth is a serial, not an RNG input, D-066), on CPU and on the device; negative control: a `birth`-reading model keeps the pass. A/B (D-242): CPU and ROCm on the dividing models. Target: win back most of P6.5a's 2.5–3 % CPU cost.
- [x] **P6.5c** (merge, 2026-10-14) (brief: `research/p6-5c-brief.md`, 2026-10-14) (A) `Interior(shape)` strict membership, `Fill(kind; region)`, `Objects`, `Group`, with the Fortuna geometry's exact site counts; (B) R5 predicate-sourced PDE source: tests (device included) and docs, no new syntax; (C) R16 MSD and the Fürth fit in `PottsModels.Analysis` (host only; no A/B under D-242). Also fix `AUTHORING.md` §planned layers (`Spheres`, `Plane`), which contradicts D-087.
  - Initial-state vocabulary (`research/initial-state-review.md` §2, §4): `Fill`, `Objects(Sphere…)` and `Group` (with `set_column!`) in place of `Plane`/`Spheres`; amends D-075 §3.3, **user-approved 2026-10-01 (D-087)**; the docs show `Plane`/`Spheres` recipes.
- [ ] (2026-11-24: the old note is out of date. 14a is merged with C11, 6dfca14a (D-327, D-328): the model, the protocol and the FULL runner `reproductions/data/14/run_full.jl`. 14b is merged as options of the same model, 635c525a (D-331). Open: no FULL record in `reproductions/data/14/`, no reproduction page `reproductions/14_*.jl`, and 14c (P6.7b, gap G7). The model page `docs/models/fortuna.jl` exists and includes the polarization study. The branches `feat/p6-5d1` (11 commits of 2026-10-15) and `test/p6-5d1` were superseded by C11 and are deleted (user, 2026-11-24); D-251, once reserved for it, is not used in DECISIONS) **P6.5d** reproduction 14a/14b (and 14c, D-156). C4 resolved from the CC3D source (D-155); no gate.

### Steps 6–12

These are listed so that dependencies are visible. They are expanded into items when step 5
merges (phase-end checkpoint).

**Status 2026-11-24.** Step 5 is not closed: 14a and 14b are merged without FULL records,
and 14c is open. The models below are no longer waiting for step 5. Each starts when its
gaps close, in the waves of "Paper models (toward 1.0)" at the top.
A first line in each item gives its state.

- **P6.6** myxobacteria (Starruß):
  - (2026-11-24) Merged: ordered chains, `prev`/`next`/`rank`/`linked` and `angles(rel)`
    energies, 4c9f8264 (D-329); drive reads of referenced centroids, 4c9f8264 (D-330);
    `Chain`-style layouts as `Chains` and `Rod(; link)`, f3b22176. Not built: the model. Angle
    terms run on the lockless `CheckerboardCPM`, CPU and device (1d0951196, D-363, D-370).
    The model does not ship on `SequentialCPM` alone (user ruling 2026-11-24). `directed =
    true` is not built (D-329). The Y1, Y2 gates ship provisional (D-155).
  - Initial-state vocabulary (`research/initial-state-review.md` §2, §4): `Chain` with `add_link!`.
  - R9 3-body terms and ordered chains;
  - R7 unwrapped centroids and cluster moments;
  - related centroids with declared footprints;
  - R2 `Chains`;
  - D-075: `ordered = true`, `prev`/`next`/`rank`/`linked`, `angles(rel)` energies. Gate: Y1, Y2.
  - (D-332, D-370) Angle terms on `CheckerboardCPM` (CPU and device) on the one model path, with live reads of the linked cells; tier 2 of §7 for live reads (`research/parallel-mechanisms.md`; tiers 0 and 1 are retired, D-389) at the region the model's sweep picks.
- **P6.7** Zajac:
  - (2026-11-24) Not started. Gaps G4 and G6. The per-pair contact store (RL3, G6b) is
    done (D-383).
    No release on `SequentialCPM` alone (user ruling 2026-11-24).
  - R7 tensor ΔH;
  - R11a `neighbors`/`contact`;
  - R11b exact pair trackers (D-051 item 3);
  - D-075: `interfaces(k, k)` sequential-exact first; the checkerboard form behind an A/B
    (D-332: no D-051 item 5 exception; one model path; moments from integer running sums and
    the per-pair contact store, read live under `CheckerboardCPM`, D-370);
    `count = true`;
  - the 12a Eq 7 unit test. Labeled as a reconstruction.
- **P6.7b** the 14c chemotaxis variant: R12 `Pre(x, k)` on cell variables. (2026-11-24: not
  started; gap G7.)
- **P6.8** Bauer 2007:
  - (2026-11-24) Merged: `Rod`, `InsertUntil(shape; occupied, collective)` and `Fibers`,
    f3b22176. Steady starts exist (`init = :steady`, the field solvers of F3). Open: G1
    (`@transition`), G3 (`UnlikeNeighbor`) and G11 (tip identity); G2 only for per-cell
    uptake. `CellOperator` already names a LatticeFields type
    (`lib/LatticeFields/src/ir/types.jl:742`), so the per-cell operator needs another name.
  - Initial-state vocabulary (`research/initial-state-review.md` §2, §4): `Rod` and `InsertUntil(shape; occupied, collective)`.
  - R3 symbolic `@transition` with scope that survives it;
  - R14 steady init (SteadyStateDiffEq / NonlinearSolve);
  - R15 `CellOperator` and `uptake` (once per MCS, D-065 Q8); on the device, one work item
    or workgroup per cell (D-332);
  - R10 `UnlikeNeighbor`;
  - R2 `Fibres`;
  - D-075: `uptake` is one host round trip per MCS on Metal (D-035 as amended); superseded by
    D-332: per-cell operators run on the device, and only FBA solves stay on the host;
    `solvers = [V => …]` for the steady/implicit field.
  - B2 resolved (D-235): 0.554 µm/px, 300 × 192 square lattice, Moore-8 proposals. Keep the PDE step per MCS and per-site vs per-cell uptake configurable: the 05/07 §8b screen picks between them (2007 Fig 4c rules out a 1 h-per-MCS PDE with real D and λ). Also a fixed tip identity and a matrix/fluid underlay (Fig 7B, 7C).
- [x] (merge, 2026-10-09; D-197, D-201; PC A/B pending) **P6.9a** (D-189 rulings 4, 8, 9; split from P6.9 on 2026-10-09) `Global(; window, adjacency)` as a rule value ("does not increase" pieces for both cells, evaluated after acceptance, bitwise equal to pre-acceptance); window and conservative-rejection counter; cell-scope `pieces` and `largest_piece` with exact after-values in energies; the D-075 device BFS. Test author first.
- **P6.9** Bauer 2009 (2026-11-24: R4 done in P6.9a; R16 branch and loop detection done,
  `skeleton_counts`, f3b22176; `@create` open, G1): (amended by D-189: `Global(; window, adjacency)` as a rule value with "does not increase" semantics for both cells, evaluated after acceptance; cell-scope `pieces` and `largest_piece`, ruling 9)
  - R4 `Global()` on both algorithms, with the D-075 device BFS (api-synthesis §8.1 Q6):
    - a deferred kernel over the compacted list of local-test failures, with an
      `MVector` stack and an AllocCheck proof on the CPU path;
    - the deferred kernel also raises the claims, so commit runs unchanged;
    - `window` on `components`/`Global()`, and a conservative-rejection counter;
    - state the extra launches: 4 per MCS in 2D;
    - a late-state benchmark via `benchmark/ab.jl`;
    - record `exp(−α/T)` for 05 and 11. Where it fails, widen `W` or fall back to
      sequential (superseded by D-332: one model path, no sequential fallback; local-test
      failures defer to the serial list; cluster-aggregate reads are live under
      `CheckerboardCPM`, D-370);
  - R8 `@create`;
  - R16 branch and loop detection. B2 resolved (D-235); the §8b screens (about 45 min, 2D) run on the PC once P6.8 and P6.9 exist.
- **P6.10** Jafari Nivlouei:
  - (2026-11-24) Item 11 of the paper list (ruling of 2026-11-22). R13 tables exist as pair
    tables (F5, D-301). Boolean networks as discrete components and periodic fields exist.
    Open: G1, and G6 for the weighted contact fractions. `directed = true` is not built
    (D-329). `links(c, rel)` (D-075) does not exist in `src/`. Whether the model needs
    them is not verified. The
    N1–N3 gate ships provisional (D-155).
    (2026-11-27) Superseded in part: item 11 needs only G1a and the existing count trackers,
    not G6 (D-346); see the paper-models plan, wave 2.
  - R13 tables;
  - Boolean networks as MTK discrete (clocked, `Shift`) components lowered into the
    per-cell phases (D-065 Q9: no Potts helper; record MTK gaps and workarounds);
  - two periodic PDEs with EC clamps;
  - D-075: `directed = true`, `links(c, rel)`, integer-indexed tables;
  - the Andasari ODE conformance test. Gate: N1–N3.
- **P6.11** Jiang 2005:
  - (2026-11-24) 3D, fractional sweeps (`repeat`), `Coarse(k)` grids and implicit field
    solvers exist. Open: G1 (`@transition`, `@retire … sites => ref`).
  - 3D;
  - fractional attempts;
  - coarse field grids (D-051 item 4);
  - R14 implicit transient (a provisional choice: the paper does not state its solver);
  - `@retire … sites => ref`;
  - D-075: `Coarse(k; clamp = All())` default, with T10 run under `Any()` and `All()`. J3: Rb → E2F as drawn (D-234; a confirm-question, no longer a gate). Screens S1–S6 of 06 §8b (about 90 CPU-h) run on the PC after the build.
- **P6.12** FBCA (X5 settled by D-067: published `mmc1.xls`, flagged):
  - (2026-12-09) Deferred until after the paper, with the FBA operator (D-387, #202). The
    rows below are history.
  - (2026-11-24) Not started. Gaps G1, G2, G8, G3 and G11. The lineage helper exists
    (`lineage`, `clone_sizes`, f3b22176).
  - R15 FBA `CellOperator` (COBREXA/JuMP extension, warm start);
  - the Eq 6 averaging operator;
  - division plane by draw;
  - (done in PR #192, D-378; device tier 2 not run) copy-time field writes: the `@on_copy` neighbour-target form, sequential first with the
    08b conservation test, and the checkerboard form (`region` widened by the write radius,
    D-332) in the same item, with tier 0–2 checks and an A/B. The item is not done until
    both land. Gate: X5.
  - (D-332) random-order FBA with write-back runs in priority rounds over cells (asymmetric
    read/write conflict test, LPs started per cell), equal to the sequential result for the
    same permutation; FBA solves stay on the host.
- **P6.13** division log (user ruling 2026-11-22: the full log, not a parent column): an
  append-only device buffer of `(mcs, parent serial, daughter serial)` records written by the
  lifecycle planner at the serials' block offset (`next + k`, no extra atomic), drained only
  at existing host reads (saves, run end, near-full), overflow counted in the statistics and
  flagged in the status word; `lineage(sol)` reads it, no `mother` variable or dense saves.
  Checkpoints and `remake` carry the log offset. Designed to extend to removals,
  transitions, `@convert` and discrete events. Precondition: a lifecycle-kernel efficiency
  pass (ROCm profile of quiet and event MCS: launches, syncs, kernel time per stage vs the
  sweep), with budgets set before the log lands and checked after; quiet MCS stays at 0
  syncs and 0 transfers.
  (2026-11-24) Not started. The efficiency pass is the branches `lp/lc-eff` (D-333) and
  `lp/lc-event` (D-337), parked by user ruling 2026-11-24: not merged, not held for an
  A/B. `lineage(records)` in `PottsModels.Analysis` (f3b22176) reads host records, not
  this log.
  (2026-11-27) Superseded: the efficiency pass is now the lifecycle pipeline, and the log is
  item W1.9 of the paper-models plan (D-350, D-351).

## Field compiler: LatticeFields and LatticePDE (D-256 onward)

Fields moved from `CorePotts.FieldStep` (explicit Euler only) to two new MIT packages: `lib/LatticeFields` (numerics) and `lib/LatticePDE` (the ModelingToolkitBase discretizer). Design of record: `research/field-compiler/v3-design.md` in the ecosystem tree. The series was built on local branches from 2026-10-16. It landed on `monorepo` as one integration (D-322), pushed as `9fdd6231..05dbab6b` on 2026-11-13 (`PottsWorktrees/lattice-pde/HANDOFF.md`). Each row gives its own commits and that landing date. A range gives the first and last commit of a series; the F4 series interleave.

- [x] d34053f8..d0619260 2026-11-13 **C0–C9** The cutover (D-256, D-257).
  - Full ModelingToolkit removed, MTKBase only (C1, 6c73b928). `LatticeFields.Exec` on KernelAbstractions 0.9.43 (C2, a24a637a).
  - LatticePDE vocabulary and MTK-native symbols (C2b, C3). The W-lite container (C4, 16305c5b; D-259).
  - IR, compile and schedule (C5). The discretizer (C6). Explicit stepping and the field solvers (C7a, C7b).
  - The switch, with the old field path deleted (C8, 7ea484e4). Components through `Potts.compose` (C9, d0619260).
- [x] f8478d90 2026-11-13 **F1** No silent wrong results in the field stack (from the 2026-10-18 refusal inventory: 307 refusal sites, 14 silent wrong results).
- [x] 4a6054ee..acb772e5 2026-11-13 **F2** One field pipeline: a shared group layer and `lower_group`, `ExplicitEuler()` as the default solver (D-311), number types per role, `@bcs` lowered, computed parameters read-only (D-312), component parameter bindings (D-310).
- [x] 3b182de9..9f42d948 2026-11-13 **F3** Field solvers and grids: `BackwardEuler`, `CrankNicolson`, `BDF2`, `QuasiSteady` and the coupled steady solve (D-315); `Coarse(k)` grids; the hexagonal Laplacian; field derivatives; deterministic integer cell sums (F3-23); cross-grid operators.
- [x] e6a57296..89078581 2026-11-13 **F4** SciML problems and composition (F4-00 to F4-14): `discretize` returns SciML problems; `FieldIntegrator <: DEIntegrator`; callbacks and ensembles; sparse Jacobians; LatticeMG and LatticePCG in SciML linear solves; `PDESystem` components; `field_report`; precompile workloads (D-316). F4-16, the full Galerkin coarse hierarchy, is dropped (D-321).
- [x] 31383432..3ab716c0 2026-11-13 **F4-B1..B6** One field front end, the MTK `PDESystem` (D-317, D-318). `Potts.couple` and `@fields` (B2, cd1389d1). Docs, models and tests respelled (B4, B5; D-319). Front end A's field surface deleted (B6, 3ab716c0; D-320). B3 is folded into B4 (`research/field-compiler/f4/F4-design.md` §11). Error-message follow-ups F4-E1 to F4-E17.
- [x] 7d101740, f2f14a38..ac1f41c9 2026-11-13 **F4-15, F4-15b** A coarse grid folds every fine read by the block mean (D-323). A coarse mask blends, so a node blocked in part holds its free part (D-324).
- [x] 5e972579 2026-11-13 **Integration** onto `monorepo` after D-271 to D-273 (D-322). Pins that both sides had re-pinned were removed for the TS series.

Open and deferred:
- [x] D-286 2026-11-16 **Confirm the provisional entries.** D-256 to D-270 and the C8/C9 re-freeze entries still say "provisional, awaiting confirmation". The maintainer's OK of 2026-10-17 and 2026-10-19 is recorded only in the git-ignored `PottsWorktrees/lattice-pde/HANDOFF.md` §1. C10 was to write it into DECISIONS. Also give numbers to the placeholder ids (D-C*, D-F2-*, D-F3-*, D-F4-*, D-INT-1 (now D-322)).
- [x] 4944e171, e3fbf0db 2026-11-21 **C10** Field-compiler docs: the Fields (LatticePDE) docs section, field plotting and live recipe attributes (D-302), then the convergence page from committed data, numbered decision ids and amended-by notes (D-325). The old local branch `lp/c10` is deleted.
- [x] 4c6b0157 2026-11-21 **F5** The feature batch: pair tables, `sign`, `mod`, `rem` and `clamp` in field terms, and per-field periodicity (D-301).
- [x] 7f1714d48 2026-12-18 (#316, D-403; the rest of this row is history) **KernelAbstractions 0.10.** One commit with its own A/B once the upstream packages are registered (D-256 item 4). Do it as soon as it is possible (maintainer, 2026-11-22): with AMDGPU 2.9+, it also fixes the device libraries 7.0 doubles, so KA, AMDGPU and ROCmDeviceLibs_jll stay at their current versions until then. Status 2026-11-22 (General registry): KernelAbstractions 0.10.8 and AMDGPU 2.11+ (KA 0.10, no ROCmDeviceLibs_jll) are registered; Metal.jl, up to 1.11, still requires KA 0.9, so the move waits for a Metal release on KA 0.10. The compat is `0.9.42` today (`Project.toml:49`). The port must also redo `Exec.launch_argument_bytes` (`lib/LatticeFields/src/exec.jl`, D-335): it sizes a device launch from the KernelAbstractions 0.9 internals `argconvert`, `launch_config` and `mkcontext`. Status 2026-11-24: the PC's copy of the General registry (2026-11-23) has Metal.jl 1.12.1, which requires KernelAbstractions 0.10, so the Metal blocker above looks gone; whether the whole environment resolves is not verified. Its order against "KernelAbstractions on the CPU everywhere" is pending the KernelAbstractions 0.10 migration audit (2026-11-24). Once D-333 (`lp/lc-eff`) merges, the port also covers the PoCL CPU backend for the lifecycle kernels and the lifecycle allocation test. (2026-11-27) Superseded: `lp/lc-eff` is parked, and the current state is the KernelAbstractions 0.10 row under "Off the critical path" in the paper-models plan.
- [ ] **After the paper.** LBM in its own package (D-256 item 6). FEM, IMEX, split stepping of mixed rate and map systems, and Duals for field and ODE parameters in Potts (rulings Q4, Q8, Q9, Q10 of 2026-10-18, HANDOFF). A two-ring hexagonal Galerkin coarse operator (D-321).
- [ ] **`DivKGrad(:harmonic)` fine-reading blending twin** (deferred, `_migration/HANDOFF-coordinator-2026-11-12-b.md:69`). The note says the twin needs front end A, which D-320 deleted. Its route needs a new decision.
- [ ] **Upstream issues.** Drafted, not filed (D-257 item 9, `research/field-compiler/build/upstream-issues.md`). The Symbolics `∈ Set` hazard is filed as Symbolics.jl#2126 (D-318).

## Test suite: the TS series (D-274 to D-284)

Goal (maintainer, 2026-11-11 and 2026-11-12): a fast test harness at SciML quality whose tests show correctness, with no pins. Plan: `research/test-suite/TS-plan-v2.md` in the ecosystem tree. Baseline: `TS0-audit.md`. Close-out: `TS3-final-audit.md`.

- [x] (research note, no code change; measured on the local commit 4fadd476 of `lp/f4-w3`, not on `origin`) **TS0** Audit of the old suite: wall time per group, coverage per source line and the pin inventory.
- [x] d8a7ba5a..35b61d3a 2026-11-14 **TS1** The ReTestItems harness: the Potts suite (TS1a, d8a7ba5a), the library suites and a PottsModels isolation wrapper (TS1b, ef4aa970), and host setup compiled once with closure-free generated code (TS1c, 0171b9d0; D-280).
- [x] 1b799c66..8746a507 2026-11-13 **TS2 pins** Every pin and the frozen mechanism deleted, not replaced (D-274, D-275). Landed with the D-322 push.
- [x] 3ffc8b61..eaefe6a1 2026-11-14 **TS-H** SciML harness conventions (D-281): a declarative `test_groups.toml` (H1), public docstrings checked (H2), docs CI with doctests (H3), non-gating coverage (H4), a Julia 1.12 lane with the LTS out of range (H6). Also LatticeFields under `--check-bounds=yes` (H7, c27a385e).
- [x] d4c82779 2026-11-14 **T2** Property, oracle and determinism suites where pins were; a Philox4x32-10 known-answer test; nightly cross-build determinism (D-282).
- [x] e7c1e649 2026-11-15 **T3a** Convergence orders, SciML conformance, generic number types, Welch TOST statistics, `GROUP=GPU`, a `[Multithreaded]` group, one QA helper for six packages, and Runic in CI (D-283).
- [x] c581ff06 2026-11-15 **T3b** Compile hygiene, test files of at most 700 lines, warn-only wall-time budgets, typed refusal assertions and the final audit (D-284). Line coverage is 95.2 % over five packages. `GROUP=Potts` takes 28 min 17 s, against 71.5 min at TS0.

## Next phase

- [x] 1db3d3bf 2026-11-20 **Asynchronous frame writer** A `PottsProblem` callback that writes state frames to segment files while the run continues (D-300). Writing every 10 MCS at 2016² on ROCm costs 7.2 % over `save_everystep = false`, and a killed run loses at most `checkpoint` + 2 frames.
- [x] f8a0d07d, 3a1c54e1, 4109d2ab, abf0fcd2 2026-11-21 **Docstring batch** SciMLStyle template docstrings on every exported and public name, in three waves, and the public-surface rule: a public name nothing outside its package uses is unmarked (D-326).

- [x] 2180d8e9..6dfca14a, 5ac79fe5 (merge 2ad635c3) 2026-11-22 **C11** (approved 2026-11-16, D-286; starts after F5 and C10) Move the paper models onto LatticePDE. Result: Fortuna respelled on LatticePDE with whole-field oracles (merge 6dfca14a, D-327, D-328); a field oracle for `MerksVasculogenesis` (5ac79fe5); Fortuna at R = 15, φ_l = 0.05 on the PC: whole MCS 24.3 ms on 1 thread and 17.7 ms on 8, field step 3.04 / 0.90 ms; the maintainer accepted it against the provisional 14 ms bar (2026-11-22). Models not built yet take LatticePDE natively when built. Port each published model to native LatticePDE use: `PDESystem` fields and the solver its paper states. One model per commit, each with fidelity tests.
  - Scope (maintainer, 2026-11-21): Merks is already native (D-319); C11 respells Fortuna (only on the old branch `feat/p6-5d1`) with whole-field oracle tests, adds a Merks field oracle, and times Fortuna. Models not built yet (Bauer 2009 and 2007, Jiang 2005, FBCA, Jafari Nivlouei 2021 as item 11, ruled 2026-11-22) are built natively when their turn comes. Audit: `~/lpwork/c11/audit.md` on the PC.
  - Accept: Fortuna 3D matches or beats 14 ms/step, measured provisionally as a whole MCS on the PC, one thread, R = 15, φ_l = 0.05 (the original meaning of the 14 ms); also report 8 threads and the field step alone. The maintainer may adjust the bar.
- [x] 4c9f8264 2026-11-22 **Ordered relationships and angle terms** Chains with `prev`, `next`, `rank` and `linked`, `angles(rel)` energies with an exact three-member ΔH, and drive reads of referenced centroids (D-329, D-330). Angle terms ran only on `SequentialCPM` until 1d0951196 (D-363); they now run on the lockless `CheckerboardCPM` (D-370).
- [x] 635c525a 2026-11-22 **Fortuna 14b** The Thomas 2022 polarization study as options of `FortunaMigration` (D-331).
- [x] 2beb0f5e, e8efe10c 2026-11-22 **Parallel-first design** D-332 (2beb0f5e), amended before any code (merge e8efe10c): one model path, read policies, one lifecycle planner, tiered kinetic checks. Design record `research/parallel-mechanisms.md`.
- [x] c92882dc 2026-11-22 **One lifecycle planner** One KernelAbstractions lifecycle planner for every backend and algorithm; the host planner is deleted (D-332).
- [x] f3b22176 2026-11-22 **Layouts and analysis** `Bar`, `Rod`, `Fibers`, `Chains`, the shape form of `InsertUntil` and jittered `Tiling`; morphology and lineage analysis in `PottsModels.Analysis`. Closes gaps G9 and G10.
- [x] 4b91393a 2026-11-23 **Named kind tables** (P6.E1, D-334).
- [x] 29e5a661..c3775e89 2026-11-23 **One test runner** for every package, chosen by environment variables (D-336). It reached `monorepo` as a fast-forward, so it has no merge commit of its own.
- [x] b1f8924b 2026-11-24 **Field fusion** Field kernels fuse whenever legal; the fusion cost model is deleted (D-335). The first of the four one-path removals.
- [ ] **Lifecycle: one path** (D-333, branch `lp/lc-eff`) Superseded by the lifecycle pipeline (D-351, W1.8). See "Parked branches" in the paper-models plan.
- [ ] **Lifecycle: event-sized stages** (D-337, branch `lp/lc-event`) Superseded by the lifecycle pipeline (D-351, W1.8). See "Parked branches" in the paper-models plan. The multi-workgroup plan scans are closed as superseded by the pipeline (D-349).
- [x] 2026-11-27 **One path: checkerboard inline cutoff** (ruling 2026-11-23, D-343) Done as W0.2 of the paper-models plan: `inline_max_blocks` is removed.
- [ ] **One path: KernelAbstractions on the CPU everywhere** (ruling 2026-11-23) See "Off the critical path" in the paper-models plan.
- [x] 450a8189 2026-11-26 **Minimum image without a 64-bit division** (ruling 2026-11-25) The periodic minimum image in `lib/CorePotts/src/geometry.jl` used a 64-bit `fld` on every accepted copy. Wrapping without a division (lattice offsets have \|δ\| < n, closed axes return at once) made the base device sweep kernel 11% faster at kernel level (Fortuna, rocprofv3; `research/lifecycle/boxes.md` §6.2 in the ecosystem tree). Prototype on `lp/lc-boxes` (ee96aaf3, 9aa75153). ROCm A/B: merks_100 and merks2006 −19 to −20%, akeeb −9%, openvt_reference −7%, others within controls; CPU unchanged.
- [x] 8655cdb2 2026-11-26 **Sweep launch arguments converted once** (ruling 2026-11-25) Measured 2026-11-25, before this merge (stale since): the ROCm sweep was bound by host launch time (GPU busy about 45% on Fortuna); each state array cost about 2.3 µs of host time per block launch (64 per MCS on Fortuna), and three unused arrays cost +20–22% with unchanged device time (`boxes.md` §6.2). Cause, found on `lp/lc-pipeline` (6a958a4f, d33fd09c): KernelAbstractions converts every argument NamedTuple at every launch, even in device form; converting once into a pass-through type cut lifecycle launches 2-7× to about 4-6 µs host. The sweep now converts its launch arguments once at setup, as `allocation_args` does for the lifecycle scan. ROCm A/B: openvt_monolayer −35%, graner_glazier −23%, others −4…+2%; CPU within −4…+2%. Static ndrange (about 2 µs per launch, warm only; recompiles per lattice size and capacity) not adopted. Metal unverified (D-339). Landed before the lifecycle A/B.
- [ ] **One path: two-word site pick** (ruling 2026-11-23) See "Off the critical path" in the paper-models plan.
- [ ] **One path: later rulings** See "Off the critical path" in the paper-models plan.
- [x] (closed 2026-12-18 by the KA 0.10 port, #316, D-403: AMDGPU 2.13 does not use ROCmDeviceLibs_jll; the rest of this row is history) **Device libraries 7.0 put doubles in Potts kernels.** The cause is a ROCm Device Libraries bug, not Potts code: in rocm-7.0.0 to rocm-7.2.0, `ocml/src/builtins.h` defines `BUILTIN_FREXP_EXP_F32` with the double `__builtin_frexp` (6.2.1 used `__builtin_amdgcn_frexp_expf`; the amd-staging branch has the fix, `__builtin_frexpf`, in no release yet). Every Float32 ocml function that reaches it (`log1p`, `pow`/`pown`, `hypot`, `asinh`, `acosh`, `atanh`, `ilogb`, `logb`, `gamma`) widens to double; results stay exact, only speed suffers. With the integer-power fix of 2026-11-19, the device IR scan fails on 6 kernels (the two `log1p` acceptance models). A Potts-side `log1p` alone would hide the rest, so the hold of ROCmDeviceLibs_jll at `~6.2.1` (user ruling 2026-11-19) stays until a ROCm release ships the fix or the AMDGPU 2.9+ port (with KernelAbstractions 0.10), which drops ROCmDeviceLibs_jll. Evidence and a plain-KernelAbstractions reproducer: `~/lpwork/devlibs7/` on the PC.
