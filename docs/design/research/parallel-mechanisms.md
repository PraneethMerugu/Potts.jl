# Parallel-first design for the remaining model mechanisms

Status: design record, 2026-11-22, revised the same day after the design review
(`~/lpwork/d332-review/review.md`). Decision: D-332. User rulings of 2026-11-22. Section 5,
the read layer, was restated on 2026-11-27 under D-343; its rulings of the same day are
D-354. Roadmap item RL0 restated it again on 2026-11-28 against the code at 9ba2ff7f.

**Retired by D-389 (2026-12-09, #174).** `CheckerboardCPM` reads other cells live on the
CPU and on a device (D-370), and the priority-round read layer (RL1, RL2) will not be
built. Section 5 is kept as the record of that design, except 5.7 (running sums, which
exist), 5.9 (the per-pair contact store, RL3) and 5.10 (Hastings with `skip_interior`),
which stay live. Section 9's read-layer step and Q3 of section 10 are retired with it.
Section 7 (kinetic checks in tiers) stays live.

Maintainer rulings of 2026-12-09: the FBA parts (sections 4 and 6) are deferred with
FBCA (D-387, #202), D-332 Q1 is ruled (section 10), and the Zajac mean contact point is
the provisional default (section 6, D-386).

## 1. Scope and rule

Six paper models (Bauer 2009, Jiang 2005, Bauer 2007, FBCA, Jafari Nivlouei, Zajac) and the
Dal-Castel variant of Fortuna still need general mechanisms. The gap audit
(`~/lpwork/models-gap/audit.md`) lists them. This note fixes how each mechanism runs in
parallel before it is built.

The rule (user, 2026-11-22):
- **One model path.** Every model has one generated code path, and that path runs under
  every algorithm. No mechanism is refused on any algorithm.
- Every mechanism runs on `SequentialCPM` (CPU only, as today) and on `CheckerboardCPM`, on
  the CPU and on a device.
- How a copy reads other cells' state is decided by the algorithm, not by the model.
  `CheckerboardCPM` reads them live on every backend (D-370, D-389).
- Lifecycle rules and per-cell operators run on the device.

This reverses the earlier rulings of 2026-11-22 that allowed sequential-only forms for the
Zajac tensor energy, the FBCA neighbor-site writes and the Starruß angle terms. D-329's
refusal of non-sequential algorithms for angle terms was removed in 1d0951196 (D-363);
angle terms run on the lockless `CheckerboardCPM`, CPU and device (D-370).

## 2. What exists today

| Mechanism | Where | What it gives |
|---|---|---|
| Lifecycle planner | `lib/CorePotts/src/lifecycle_planner.jl`, D-089, D-332 | one KernelAbstractions planner for every backend and algorithm. CPU: staged form; a quiet MCS runs only the trigger kernel; statistics fold at each event round. Device: fused or staged form; a quiet MCS has 0 syncs and 0 transfers. `PLAN_WG` is fitted to the backend by halving. Host hooks run as a stage after the planner |
| Footprint spacing | `lib/CorePotts/src/checkerboard.jl:461-466`, `docs/src/manual/algorithms.md` | the spacing between active sub-regions covers every copy-time read of sites; a wider read widens `region` |
| Cell stamps (CPU) | `_phase_conflict!`, `checkerboard.jl:387-437` | one stamp per cell over a lattice box of radius `need` around each work item's sub-region; a phase whose work items share a cell runs inline in block order, which is exact. It is a serial host loop. On a device it returns false. Branch `lp/cb-cluster-roots` (not merged) also stamps cluster roots (5.1). Removed by D-370 (every CPU phase is one launch with live reads); RL1, which was to replace it (5.5), is retired (D-389) |
| One launch per phase | `BLOCK_GROUP`, `checkerboard.jl:445`, `568`; D-343 | every other phase is one launch in workgroups of 256 blocks on every backend. No `threads` keyword and no inline cutoff (W0.2, merged in 399d56c3) |
| Serial list | `_push_serial!`, `serial_pass!`, `serial_kernel!`, `checkerboard.jl:137-144`, `247-271` | a copy that needs a whole-cell connectivity decision is deferred and decided after the phase, on the CPU by the host and on a device by one work item, in list order. It is allocated only for models with whole-cell connectivity |
| Lockless device cells | `checkerboard.jl:25-29`, D-271 | on a device, cell totals change by atomic adds and copies read them live; no cell guarantee |
| Paired 32-bit sums | `_paired` in `lib/CorePotts/src/spatial.jl` | a 64-bit integer sum as two 32-bit words where the backend has no 64-bit atomics (Metal) |
| Reference, link and cluster reads | D-271 (claim machinery removed), D-065 Q7, D-330 | nothing protects cells reached through references, links or cluster roots (table in 5.1). On the CPU only the box stamps above help; on a device nothing does. The D-330 drive reads on `CheckerboardCPM` are live and unprotected on both backends. `CheckerboardCPM` has no `reads` keyword (`lib/CorePotts/src/algorithms.jl:246-268`) |
| Exact finite-time oracle | `lib/CorePotts/test/oracle_core.jl` | the exact distribution of states after m MCS of each algorithm on a tiny lattice, compared by total-variation distance; it models in-order block execution |
| Kinetics harness | `benchmark/kinetics.jl`, `research/checkerboard-kinetics.md` §3–§4 | ratio to `SequentialCPM` with bootstrap intervals; equivalence margins 5 % (kinetic) and 2 % (static); positive, clock and negative controls |

## 3. One lifecycle planner

One KernelAbstractions planner replaces the two planners. It runs on the CPU backend and on
a device, for every algorithm, `SequentialCPM` included. `@transition`, `@retire`,
`@create`, `@convert`, `@discrete_events` and `@terminate` are built once, in this planner.

- **New device work.**
  - **Retire into a collective.** A partition kernel moves the cell's sites to the
    collective. An atomic add updates the collective's volume (an integer), and the rule's
    own update statement updates its target (see "Collective and target" below).
  - **Create at a site set.** The planner allocates the id (the same prefix scan as for
    daughters). The partition kernel assigns the sites. `@create` and `@convert` (D-066,
    `convert.jl`, today a host routine plus kernels) move into the planner.
  - **State across a transition.** Cell variables and per-cell component state stay at the
    cell's index; only the kind column changes. Kind-indexed parameters are read through
    the new kind from the next copy.
  - **Discrete events.** The trigger kernel sets device flags. The update kernel applies
    them.
- `@terminate` needs a host decision. The device writes a flag. Q1 is ruled (D-387,
  section 10): by default the host reads the flag once per MCS, only for models that
  declare `@terminate`, so the stop is exact to the MCS; an optional keyword (working name
  `check_every = k`) reads it every k MCS.
- Lifecycle rules run between sweeps, so they do not change what a copy reads. They need no
  checkerboard work.

**Event precedence in one lifecycle round (user ruling, 2026-11-22).** Every trigger
reads the state before the round. The events then apply in the order retire and remove,
convert, transition, divide, create, then model-scope discrete events, then the terminate
check. Reason: it extends the existing priority list (remove > convert > transition > divide
> create, `research/feature-roadmap-review.md`) and keeps A-17, and no outcome depends on
cell index.

| A cell or site set has, in one round | Outcome |
|---|---|
| retire (or remove) and divide | the cell retires; the division is dropped |
| retire (or remove) and transition | the cell retires; the transition is dropped |
| transition and divide | the transition applies first; both halves carry the new kind (A-17, as today) |
| retire `sites => ref`, and `ref` also retires | the sites go with `ref` to `ref`'s destination |
| retire `sites => ref`, and `ref` divides | the sites join `ref` first; `ref` then divides |
| `@create` at sites that a retiring cell owns | the create applies after the retire; it takes the sites that are medium after the retire |
| `@create` at sites that a dividing cell owns | those sites belong to a daughter, so the create skips them; skipped sites are counted, and a create with no site left is dropped and counted |
| a discrete event and any cell event | cell triggers read the state before the round; model-scope affects apply after the cell events |
| `@terminate` | checked after the whole round; the round's events stay applied, then the run stops |

**Retirement chains and cycles.** A retire `sites => ref` whose `ref` also retires forms a
chain; a retires into b while b retires into a forms a cycle. The planner resolves every
destination by pointer doubling: each step sets dest[c] = dest[dest[c]] for every cell whose
destination also retires, reading the previous step's array (double buffered). Four steps
resolve every chain of up to 16 links. A cell whose destination still retires after the
four steps is in a cycle or in a chain longer than 16 links. Its sites go to the medium, and
the event is counted in the lifecycle statistics. The resolution takes a fixed number of
steps, is deterministic and does not depend on cell index or launch order.

**Collective and target (user ruling, 2026-11-22).** A collective is an ordinary
cell: one id, its own kind, declared `collective = true` so that it may have several pieces
without a split warning (api-synthesis §2). Its target is a cell variable of that cell (for
example `V_target`), not a parameter. A retire into the collective always adds the retired
volume to the collective's volume tracker. The target changes only through the rule's own
update statement (`V_target[core] += volume`). Reason: this is the Jiang 2005 sketch of
api-synthesis §5.2, and no hidden rule changes a target.
- **Order-independent target updates.** The planner applies the rule's target updates in
  cell order (increasing id of the retiring cell), not by float atomic add. Generic number
  types (Duals, mixed precision) then work, and results are deterministic. An integer target
  may use atomic adds, because integer addition does not depend on order.

**Acceptance.** The host planner is deleted only after all of the following hold.

**Status (2026-11-22).** Items 1 to 3 hold; the host planner is deleted (commit
5f3b82b2). Item 4, the CPU A/B, is pending.

1. **Five host behaviors.**
   - Host hooks (cell-scope `pieces` with a lifecycle) run as an explicit host stage after
     the planner, not as a second planner. `Lifecycle.rebuild!` was one; declared `SiteSum`
     and `SiteMin` trackers replaced it. A custom `remake_frozen` was another; D-360
     removed it.
   - No silent handover. **User ruling, 2026-11-22:** a staged form that always
     launches, with `PLAN_WG` adapted to the backend's workgroup limit (more stages where
     needed), and no host fallback. Reason: it keeps one planner, as ruled, and the limits
     are known at `init`, so a test can cover the smallest workgroup.
   - The `SequentialCPM` mobile-site list is rebuilt when the event flag is set. On the CPU
     the flag is in host memory, so the read is free.
   - Moment scratch is Int64 where `_atomic64(backend)` holds, as `mcnt` already is, so
     large cells do not hit the Int32 deferral of `_scratch_ok`. The Int32 form stays only
     where a backend lacks 64-bit atomics.
   - A CPU quiet MCS exits after the trigger kernel, without the fixed kernel sequence.
2. **Transfer counters.** A quiet device MCS stays at 0 syncs and 0 transfers. The CPU
   counts of D-035 (1 sync and 4 B per checked MCS) change; the tests that check them are
   updated with the measured values.
3. **Statistics.** Device and CPU statistics match (D-029). CPU code that reads
   `stats.lifecycle` mid-run goes through the fold of the Int32 counters (D-089).
4. **CPU A/B.** Quiet and event MCS on Akeeb, Merks and OpenVT, the unified planner against
   the host planner, on the quiet PC.

## 4. Per-cell operators on the device

- **Layout.** One work item (small cells) or one workgroup (large cells) per cell. An
  owner-sorted site index, rebuilt once per MCS by a segmented compaction (O(N)), gives
  each cell its site list.
- **Conservative uptake and secretion.** Each cell sums its demand over its sites. An
  atomic per-cell total caps it. A second pass spreads the result over the sites. A
  conservation test runs on both backends.
- **Random-order operators with write-back** (FBCA impermeable case): deferred with FBCA
  (D-387, #202). See section 6, "Random-order operators".
- **FBA: deferred (D-387, #202).** FBA solves move to a separate dynamic-FBA library,
  coupled through a Potts package extension; COBREXA or AbstractFBCModels is used for model
  I/O only. Q2 (host FBA on device runs) is deferred with it. The survey on #202 found no
  maintained GPU LP solver that supports ROCm; every one found is CUDA-only. The earlier
  plan: the LP solver (JuMP with a COBREXA model) runs on the CPU, and a device run costs
  one read of the per-cell bounds and one write of the per-cell fluxes per MCS.

## 5. Copy-time reads: the read layer

**Retired by D-389 (#174), except 5.7, 5.9 and 5.10.** The text below is the design record
of RL1 and RL2. It is not a plan.

This section is the build specification of the read layer for RL1 (CPU) and RL2 (device).
It restates D-332 as amended by D-343 and D-354. The read layer has one policy, `:exact`,
and no keyword or type parameter selects it (D-354). `:snapshot` and `:live` are deferred
(5.13). Line numbers refer to `monorepo` at 9ba2ff7f unless a branch is named. The reasons
for each ruling are in DECISIONS; this section gives the method.

### 5.1 What protects a copy today

A checkerboard work item makes its attempts one after another in its active sub-region
(`block_stay!`, `lib/CorePotts/src/checkerboard.jl:205-224`). Each attempt computes ΔH
against the live state and commits at once (`block_attempt!`, `checkerboard.jl:148-202`).
Four mechanisms keep concurrent items apart.

- **Spacing.** Active sub-regions of one phase are at least `need` + 1 sites apart. Here
  `need` = max(r + w, 1). w is the footprint's write distance. r is the largest of the
  footprint's read distance, the proposal radius, the `Global` window and
  `_copy_step_reach`, which covers the contact radius and the relations the copy step reads
  (`checkerboard.jl:461-463`, `lib/CorePotts/src/problem.jl:1395-1400`). With a per-pair
  contact store (5.9), `_copy_step_reach` also covers the radius of the store's relation.
  No item reads or writes a site that another item writes.
- **Cell stamps, CPU only.** Before each phase, `_phase_conflict!`
  (`checkerboard.jl:387-437`) stamps every cell that owns a site in the box of radius
  `need` around each item's sub-region. It is a serial host loop. A phase in which two
  items stamp one cell runs inline: one item after another in block order, with whole-cell
  searches decided in place (`checkerboard.jl:558-566`). On a device it returns false
  (`checkerboard.jl:391`).
- **One launch per coloring phase.** Every other phase is one KernelAbstractions launch over
  its blocks, in workgroups of `BLOCK_GROUP` = 256 blocks on every backend
  (`checkerboard.jl:445`, `568`; D-343). `CheckerboardCPM` has no `threads` keyword, and a
  threaded ensemble nests each trajectory's workgroups in its task (D-343). The launch
  defers whole-cell searches to the serial list. After the launch the host decides them on
  the CPU, and one work item does on a device (`checkerboard.jl:569-575`). The list is in
  the order of its atomic increments (`_push_serial!`, `checkerboard.jl:137-144`), and
  `serial_pass!` runs it in that order (`checkerboard.jl:247-259`).
- **Lockless sums.** Commit hooks add to cell totals by atomic adds when the context has
  `lockless = true` (`lib/CorePotts/src/problem.jl:1197`; `oncopy_cell!`,
  `lib/CorePotts/src/model.jl:524-535`; `commit_moments!`,
  `lib/CorePotts/src/geometry.jl:225-265`). On a device, items that share a cell read its
  totals while the other item commits (D-271). The per-pair contact store (5.9) writes its
  rows the same way, on the CPU and on a device: a compare-and-swap inserts a slot, and
  atomic adds change the counts and sums.

So on the CPU a phase is exact for the state of the cells in each item's box. A CPU run is
reproducible from its seed at any thread count, except for the models of the table below
(D-343). Reads of cells outside the box are not protected on either backend:

| Copy-time read | Code | At 9ba2ff7f |
|---|---|---|
| Centroids of link partners in a relationship energy | `link_frame` and `link_at` in generated ΔH (`src/codegen.jl:586-613`); `link_delta`, `link_frame` and `link_at` in `lib/CorePotts/src/relationships.jl` (`413-429`, `471-486`, `511-534`) | runs on `CheckerboardCPM`; a partner outside the box can change during the attempt |
| Centroids of chain neighbors two links away (angle terms, D-329) | `angle_at` (`lib/CorePotts/src/chains.jl:286`), generated at `src/codegen.jl:614-643` | refused on every algorithm except `SequentialCPM` (`check_algorithm`, `src/problem.jl:41-53`) |
| D-330 drive reads: `centroid(c, k)` and `separation(a, b)` of cells named by `CellRef` fields or `prev` and `next` | lowered at `src/lower.jl:218-245`, read by `_ref_centroid_axis` and `_separation_axis` (`src/lower.jl:660-671`) | live and unprotected on both backends |
| Cluster aggregates (`cluster_volume`, `cluster_surface`) at the cluster root | read by cluster terms in ΔH (`_cluster_delta_code`, `src/codegen.jl:746-784`, through `_cluster_env`, `codegen.jl:124-136`) and by cell-scope terms of `old` and `new` (`_cell_env`, `codegen.jl:99-115`); written by `commit_cluster_volume!` and `commit_cluster_surface!` (`lib/CorePotts/src/compartments.jl:233-239`, `378-384`) | the root is not stamped. At more than one thread, two items with members of one cluster can run together, and a run can differ between thread counts (measured, D-343) |

D-332 listed cluster roots only as reads; the commit also writes them (5.2, D-354).

**Built on branch `lp/cb-cluster-roots`, not merged** (ecc81a0c, ROADMAP W0.6). The commit
builds D-354's narrow cluster-root rule into today's scan, ahead of the read layer.
- `Footprint` (`lib/CorePotts/src/model.jl`) gains `cluster_roots::Bool`, default false.
  The Potts compiler sets it in a new `_copy_footprint` (`src/problem.jl`). It scans the
  generated copy-step code for a read of `cluster_volume` or `cluster_surface`. That covers
  cluster terms, cell-scope reads and the float adds to a `cluster_surface` column. A model
  that only makes the Int32 adds of `commit_cluster_volume!` keeps the flag off.
- With the flag on, `_phase_conflict!` also stamps `cluster_of(c)` for every cell c that
  owns a site of the copy zone (5.2). The zone test is a Chebyshev offset of at most
  `radius(proposal)` from a sub-region site. The root stamps are a second array, indexed
  by root. Two items with one root make the phase run inline.
- On the CPU the host sorts the serial list by (block, draw index) before the serial pass
  (`_sort_serial!`, an insertion sort). The device list stays unsorted.
- The compartment model then gives equal states at 1 and 4 threads, and the thread-count
  test's `@test_skip` becomes a `@test`. The gate gains `compartments_100` and
  `fortuna_80`.

RL1 folds this work in rather than building it again (5.5).

### 5.2 Read sets

The read layer protects cell state that one item's copy reads and a concurrent item's
commit changes. For each work item and phase it uses two sets of cells.

- **W, the write set.** Every cell that a commit of this item can change. It is the set of
  cells that own a site in the box of radius `need` around the item's sub-region, as
  `_phase_conflict!` scans it today. The box holds the copy's two cells and the third cells
  whose contact counts a commit changes (`commit_contact_count!`,
  `lib/CorePotts/src/contact_counts.jl:136-160`). W also holds cluster roots when the
  model's `cluster_roots` flag is set (the rule below).
- **The copy zone.** The sites of the item's sub-region and the sites within the proposal
  radius of it. A copy's `old` owns its target site, which is in the sub-region, and its
  `new` owns its source site, which is within the proposal radius of the target. So the
  copy's two cells are always among the cells that own a site in the copy zone, the
  copy-zone cells. The zone lies inside the box. Other items do not change its owners, and
  the item's own copies only copy cells that already own a site in it.
- **R, the extra read set.** The cells outside W whose state a copy-time term of this item
  reads. R is the union, over the copy-zone cells, of each cell's read set (D-354). A cell's
  read set holds the cells that a term reads when that cell is the copy's `old` or `new`.
  D-332 took the union over every cell of W; the copy zone gives a smaller R and is sound,
  because only copy-zone cells are ever `old` or `new`.

**Cluster-root rule (D-354, amends D-332).** The cluster root of a copy-zone cell joins W
only if a copy-time term reads it or the commit adds non-integer floats to it. Reads come
from cluster terms and from cell-scope reads of `cluster_volume` or `cluster_surface` of
`old` or `new` (5.1). Float adds come from `commit_cluster_surface!` on a float
`cluster_surface` column (`lib/CorePotts/src/compartments.jl:378-384`). Roots of the other
box cells never join W, because a commit writes only the roots of the copy's two cells.
Integer adds to a root, such as the Int32 adds of `commit_cluster_volume!`
(`compartments.jl:233-239`), commute. So they need no protection when nothing reads the
root at copy time. Fortuna writes cluster roots but never reads them at copy time, and its
adds are Int32, so it gets no extra conflicts.

The rule is applied per model, through the `cluster_roots` flag of 5.1. With the flag on,
the root of every copy-zone cell joins W. A cell outside any cluster is its own root
(`cluster_of`, `compartments.jl:35`), so its root adds no cell to W. With the flag off, no
root joins W. The flag stays per model, not per kind (D-359, 10).

A cell's state needs protection when both conditions hold:

1. A commit can change it. That means the running sums (5.7) and the cell columns that
   `@on_copy` writes.
2. Another item's copy-time term reads it, or two commits add floats to it. The second
   case matters because the order of float adds changes the last bits.

State that no copy changes needs no protection:
- Kinds, link topology, `prev`, `next`, `rank`, cluster membership and `CellRef` values
  change only between sweeps (D-329) or through the reference-write rule below.
- Lag rings change only at MCS boundaries (D-355). The moment pre-stage of D-344 runs in
  the lifecycle, between sweeps.
- Integrals, `integral(x; over = cluster)` included, cannot be read at copy time. The
  compiler refuses them in energies (`_check_energy_geometry`, `src/compile.jl:2311`), and
  in drives, constraints and `@on_copy` updates (`_check_copy_integral`,
  `src/compile.jl:2269`).

The read set of a cell c comes from the copy-time terms (energies, drives, constraints,
`@on_copy` updates):

| Source of the read | Cells added to c's read set |
|---|---|
| A term that reads only `old` and `new` (volume, surface, moments, contact counts, pieces) | none |
| A relationship energy (`link_delta`) | every link partner of c, in every relationship whose energy reads partner state |
| An angle term | `prev(c)`, `next(c)`, `prev(prev(c))` and `next(next(c))`: two links from c, from the six pivots of D-329 |
| A D-330 drive read | the referents of the `CellRef` fields and of `prev` and `next` that the drive names |
| A cluster aggregate read at copy time | none in R: the cluster root of c joins W by the cluster-root rule |
| `neighbors(c)`, `contact(c, n)` at copy time (RL3, W5.3) | the contact neighbors of c, from the per-pair contact store (5.9) |

A model has **no extra read sets** when every row but the first is empty for it and its
`cluster_roots` flag is off. Then R is empty, and W is the same set of cells that
`_phase_conflict!` stamps today.

**Derivation by the compiler.** RL1 adds a field `reads` to `CPMFunction`
(`lib/CorePotts/src/model.jl:342-356`). It also passes `reads` through `device_functions`
(`model.jl:447-452`) into `DeviceFunctions` (`model.jl:429`), because the mark kernel calls
it inside the launch. Its form is `reads(st, p, c, ctx, visit)`. It is called for every
copy-zone cell c, and it calls `visit(d)` for every cell d in c's read set. Cluster roots
are not visited: the mark kernel adds them to W from the `cluster_roots` flag (5.5). A model
without extra read sets gets `reads = nothing`, a type-level constant, so its mark kernel
scans only the box.

The Potts compiler emits `reads` from the same sources that generate the copy-time code:
- the edge energies of each relationship (`_edge_energies`, used at
  `src/codegen.jl:586`), whose link store gives the partners;
- the angle energies (`_angle_energies`, `src/codegen.jl:239`, used at `614`), whose link
  store gives `prev` and `next` and their `prev` and `next`;
- the referent expressions of D-330 drive reads (`src/lower.jl:233-244`). Every
  cell-naming expression in copy scope (a `CellRef` field of `old` or `new`, `prev`,
  `next`, a link slot) becomes one visit.

A completeness check runs after code generation. It scans the generated copy-step code
(`fns.copy_step`, `src/problem.jl:642`), as `_ctx_reads!` (`src/problem.jl:741`) and the
branch's `_copy_footprint` do. Every call of `link_frame`, `angle_at`,
`_ref_centroid_axis` or `_separation_axis` must have a source in `reads`. Otherwise the
compiler throws an internal error naming the term. A hand-written `CPMFunction` that reads
other cells must supply `reads` itself. Without it, its runs are not exact.

**Rules that keep the sets sound** (D-332, unchanged):
- **Reference writes.** In a model with extra read sets, a copy-time write to a reference
  may target only `old`, `new`, `id` or 0. Any other value is a typed `PottsCompileError`.
  No model writes references at copy time today.
- **Model-level state.** A copy-time term may read model-level state only if no copy writes
  it. The compiler refuses other models with a typed error. No such path exists today.
- **Depth.** `rank` walks a chain without bound, but rank does not change inside a sweep,
  so it needs no read set.

### 5.3 What `:exact` guarantees

`:exact` gives four guarantees on `CheckerboardCPM`. They hold on the CPU from RL1 and on a
device from RL2.

1. **Exact energy changes.** Every committed ΔH equals the change of the energy that the
   copy makes, at the moment it commits.
2. **A sequential order.** A phase gives the same state as running its work items one at a
   time in a pseudo-random order: the key order of 5.4. Each item makes all the attempts of
   its stay before the next item starts.
3. **Independent of thread count, by design.** The result does not depend on the thread
   count, the workgroup size or the timing of the items. On the CPU it is equal bit for
   bit, float columns included. This follows from the design and is not tested; the docs
   promise the same result only on the same machine, thread count and device (D-359).
4. **Reproducible from the seed.** The key order and every draw come from the counter RNG.

The third guarantee is stronger than the docstring's today. It says a float column summed by
concurrent commits can differ in its last bits with the thread count
(`lib/CorePotts/src/algorithms.jl:182-184`). On the CPU at 9ba2ff7f this happens only
through cells outside the box, such as a float `cluster_surface` at a root (D-343). Under
`:exact` no two concurrent items write one cell of their W sets, because those are
disjoint. A cluster root outside W can receive concurrent adds, but only integer adds,
which commute (5.2). So no float sum receives concurrent adds. The same argument holds on a
device after RL2. Device runs are then reproducible on the same device, where D-332
expected "apart from float atomics". They are not equal to CPU runs, because device float
math differs. Tier 0 checks the CPU case (5.11).

The guarantees have three limits.

- **Deferred copies.** A copy whose decision needs a whole-cell search is deferred to the
  serial pass after the phase (`_push_serial!`, `checkerboard.jl:137-144`;
  `serial_pass!`, `checkerboard.jl:247-259`). Its item continues without the outcome. So
  the reference for a phase with deferred copies is its items in key order, then its
  deferred copies in key order: by the key of their item, then by attempt (5.5). It is not
  a plain sequential run. Each deferred copy is still decided exactly, with nothing in
  flight.
- **Not `SequentialCPM`.** The checkerboard proposes inside sub-regions, so its kinetics
  differ from `SequentialCPM`. Tier 2 measures the difference (5.11).
- **Not today's trajectories.** The key order replaces today's block order (5.12).

`:exact` is called exact in docs and in the paper only after tier 2 passes on a minimal
case (D-332).

### 5.4 Priority rounds

Priority rounds run the items of a phase so that every pair of conflicting items runs in
key order. This subsection keeps the D-332 design. New are the cluster-root rule and the
copy-zone R of 5.2, the check order and the full-mark comparison below, and the sorted
serial pass of 5.5 (D-354).

- **Conflict.** Items i and j conflict if W of one meets W ∪ R of the other. Read-read
  overlap is not a conflict.
- **Keys.** Each item gets a unique key per phase: a bijective keyed mix of its block index
  (a small Feistel network, with cycle-walking to the block count). The mix key comes from
  the counter RNG on its own stream, keyed by MCS and phase number. Bijectivity rules out
  ties. The phase offsets already use such a stream (`STREAM_COLOR_ORDER`,
  `checkerboard.jl:544`, `lib/CorePotts/src/rng.jl:119`); the keys get a new one beside it.
- **Rounds.** Repeat until no item remains:
  1. **Mark** (one launch). Each remaining item rebuilds W and R from the current state. It
     writes its mark (the round token and its key, below) by atomic min into two per-cell
     words: `amin` for every cell of W ∪ R, and `wmin` for every cell of W.
  2. **Check and run** (one launch). An item first checks `amin` over all of W: it must
     equal the item's mark on every cell. Only then does the item build R from the current
     state and check `wmin` on every cell of R: it must be the item's mark or larger. Both
     comparisons use the full mark, token and key, not the key bits alone. A stale mark of
     an earlier round with a smaller key would otherwise block the item in every later
     round, a livelock. If both checks pass, no remaining conflicting item has a smaller
     key. The item makes its attempts and is marked done.
- **Cluster roots in the marks.** A root is a cell id, so it takes its marks in the same
  two arrays as the box cells. The branch's second stamp array (5.1) is not kept. One array
  is sound. It adds a conflict only when a root claimed by one item lies in another item's
  box outside that item's copy zone.
- **Progress.** Items of one round are pairwise free of conflicts. The remaining item with
  the smallest key always runs, so every round makes progress. W and R are rebuilt each
  round, because an earlier item can change a later item's R.
- **Why check and run share one launch.** While item j checks, other items of the launch
  may already run. Item j's check is still sound:
  - W_j comes from the owners of the sites in j's box and, with the flag, their roots. A
    running item i changes ownership only in its own sub-region, which lies outside j's
    box, because the spacing is at least `need` + 1. Item i may also write site state at
    its source sites (`source_write`, `src/compile.jl:1102`), but such writes change no
    owner. Cluster membership does not change inside a sweep. So W_j at check time is W_j
    at mark time.
  - R_j comes from the read sets of j's copy-zone cells, which are cells of W_j. A running
    item i changes a read set only for cells of W_i. A cell in W_i ∩ W_j carries the mark
    of only one of the two items in `amin`, so at most one of them passes its W check. If
    j passes, no running item changes R_j, and the R that j builds after its W check is
    the R that it marked. This is why j checks W before it builds R.
  - An R cell that j did not mark would hold a stale mark from an earlier round, which is
    larger than every fresh mark, so it passes the `wmin` check. This is sound, because R
    changes only through a W conflict, which the W check has already ruled out.
- **Marks and token.** A mark is the round token in the high bits and the key in the low
  bits. The token is one global counter that decreases by one every round, across phases
  and MCS. Fresh marks are then always smaller than stale marks, so the atomic min needs no
  reset launch. The token starts at 2^t − 2, with t its width. When the counter reaches 0,
  one `fill!` sets both arrays to `typemax` of the mark type, which is larger than every
  mark, and the token starts again. A token that restarted each phase would be unsound:
  stale small tokens would win the atomic min.
- **Mark width.** Marks are 64-bit (32-bit token, 32-bit key) where the backend has 64-bit
  atomics (CPU, ROCm, CUDA). They allow up to 2^32 items per phase and take 2 × cell
  capacity × 8 B. On Metal they are 32-bit, with token width
  t = 32 − ceil(log2(items per phase)) and a `fill!` every 2^t − 1 rounds. `init` throws a
  typed error only when neither fits.
- **Atomic min.** The repository uses no atomic min yet. Atomix's `modify!` with `min`
  maps to LLVM's `atomicrmw umin` for unsigned integers through UnsafeAtomics (read in the
  package source, not run). RL1 tests it on the CPU first; RL2 tests it on each device.
- **Draws.** Attempts draw by (block, phase number, attempt), never by round or position
  (`draw(key, mcs, blk, STREAM_BLOCK, lid)`, `checkerboard.jl:153`, with `_block_lid` at
  `checkerboard.jl:127`). An item runs once per phase, so no draw is used twice. Today's
  draws already have this form.
- **Classification is order-free.** Which items run in which round does not depend on the
  order of the atomic mins. A host brute-force classification therefore equals the kernel's.

### 5.5 The CPU form (RL1)

D-343 is in place at 9ba2ff7f (merge 399d56c3). Every coloring phase is one launch in
workgroups of `BLOCK_GROUP` blocks, with no cost threshold. The inline cutoff
`inline_max_blocks`, the `threads` keyword and the threaded-ensemble rule
`IN_THREADED_ENSEMBLE` are gone. Every coloring phase defers its whole-cell copies. One
second form remains: a shared-cell phase runs inline in block order and decides its
whole-cell copies in place (`checkerboard.jl:558-566`). RL1 removes it. Every phase then
runs as priority rounds, for every model, on the CPU.

**The launch path RL1 changes.** All lines are in `lib/CorePotts/src/checkerboard.jl`
unless another file is named.

1. **`checkerboard_mcs!` (538-590).** The phase body (552-576) becomes a loop. It draws
   the phase's mix key. It then repeats a mark launch and a check-and-run launch until the
   remaining count is 0. Both launches use `ndrange = prod(l.nblocks)` and
   `workgroupsize = BLOCK_GROUP`, as line 568 does today. A done item returns at once.
   Then, if the model defers copies, the host sorts the serial list and runs the serial
   pass. On the CPU a KernelAbstractions launch has finished when it returns, so reading
   the count costs no sync. The host serial pass at line 571 already relies on this. The
   returned launch count, which feeds `stats.launches` (`problem.jl:1705`), becomes 2 per
   round.
2. **Deleted.** `_phase_conflict!` (387-437), `_claim_columns` (382-385), the cache field
   `claim` (297-298) and the inline loop (558-566). The branch's root stamps go with them.
3. **The kernels.** A new `mark_kernel!` does the box scan of today's `_phase_conflict!`
   (its loop at 407-431) per item, in parallel. It adds the roots of the copy-zone cells
   when the flag is set and calls `reads` for each copy-zone cell. `block_kernel!`
   (240-243) becomes the check-and-run kernel: it checks `amin` over W and then `wmin`
   over R (5.4). Then it runs `block_stay!(…, Val(false))`, marks the item done and
   decrements the remaining count. The `Val(true)` path of `block_attempt!` (148-202)
   stays only for the serial pass.
4. **The cache.** `CheckerboardCache` (290-312) and its constructor (456-525) gain `amin`
   and `wmin`, one word per cell slot. They are sized as `_claim_columns` sizes its stamps
   today, `length(cell.volume)`. They also gain a done flag per block, the remaining count
   and the global round token. These are run-constant launch arguments. They join
   `_sweep_launch` (316-321) and are converted once (`_launch_args`,
   `lib/CorePotts/src/launch_args.jl:24`). The round token and the mix key are round values
   (`_with_round`, `launch_args.jl:27`).
5. **The serial pass.** RL1 takes `_sort_serial!` from the branch and changes its sort key
   from (block, draw index) to (key of the block in this phase, draw index). The draw index
   `lid` orders the attempts of one item, because its high bits hold the phase number and
   its low bits the attempt (`_block_lid`, line 127). The host sorts on the CPU. A device
   sorts inside `serial_kernel!` from RL2.
6. **New.** The key mixer and its RNG stream (5.4). Two statistics: the rounds per phase
   and the number of phases with at least one conflict, as diagnostics for the region
   sweep.
7. **The model function.** `CPMFunction` gains `reads` (5.2).
8. **The angle-term refusal.** RL1 deletes `check_algorithm` for angle terms
   (`src/problem.jl:41-53`) on every backend (5.6).

**The device until RL2.** RL1 keeps today's device phase: one launch, no marks
(`cache.host` is false), and an unsorted serial list. This is RL-Q7 (D-354). RL2 replaces
it with the rounds above.

**The cluster-root claim (W0.6).** RL1 keeps the branch's `Footprint.cluster_roots`, its
compiler pass `_copy_footprint` and its copy-zone test, and moves the root claim into the
mark kernel. RL1 starts after W0.6 merges. If it has not merged, RL1 takes these pieces from
`lp/cb-cluster-roots` instead of building them again.

**Whole-cell searches stay deferred.** A round could decide whole-cell searches in place on
the CPU. Concurrent items search disjoint cells, so the search would be protected. But each
concurrent search needs its own stack (`FloodScratch`,
`lib/CorePotts/src/pieces.jl:176-181`, holds one), and a device work item cannot hold a
stack of lattice size. One path therefore keeps the deferral on both backends. Today's
in-place decisions of shared-cell phases become deferred copies under RL1.

**Serial-pass order.** At 9ba2ff7f deferred copies are listed by atomic increments
(`_push_serial!`), so the list order depends on timing in a threaded launch. Deferred
copies of different items need not commute, because later rounds can change the read sets.
For example, items i and j defer copies in round 1. Item k conflicts with both, runs in
round 2, and gives a cell x of W_j a new contact neighbor y in W_i. j's deferred copy then
reads y, which i's deferred copy writes, so their order changes the result. The branch's
sort by (block, draw index) fixes the order for today's block-order reference. Under RL1 the
reference is key order, so the sort key becomes (key, draw index). The phase then equals
its reference of 5.3, its items in key order and then its deferred copies in key order,
independent of timing. The list holds at most the phase's deferred copies. Tier 0 checks
the result with the thread-count test (5.11).

**Cost.** No CPU measurement of the round form exists. The following is an estimate from
reading the code.
- A phase with no conflict needs one round: 2 launches where today has 1. The box scan runs
  twice, in parallel; today it runs once, in a serial host loop. ROADMAP W0.7 names that
  host loop as a candidate for the missing thread gain at 576².
- A phase with conflicts runs today inline, on one thread. Under rounds it runs in
  parallel, at 2 launches per round. Whether that is faster depends on the round count and
  the KernelAbstractions launch cost on the CPU. Neither is measured.
- The 2026-11-22 probe (`~/lpwork/d332-review/review.md`; 2D Voronoi tiling, 256²,
  `parts = 8`, `need = 2`, one seed) gave 19 to 46 rounds at `region = 1` for R over
  contact neighbors. Same-cell conflicts alone give a smaller conflict graph, so fewer
  rounds are expected. This is an inference, not a measurement.
- D-343 accepted a residual cost of 1.2 to 2.2 times the base on the small 2D gate grids
  (the launch and the conflict scan). The second launch per phase adds to it. D-343 asks
  for a re-check after the KernelAbstractions 0.10 upgrade.

**The A/B (RL1).** RL1 against its parent, CPU only, in the `ab` lane on a quiet machine.
Measure ns per site of a warm MCS, as D-343 did.
- The CPU checkerboard cases of the gate (`benchmark/gate.jl:118-181`): Graner–Glazier 72²,
  Wortel Act 100, Merks 100, OpenVT monolayer 100, Akeeb 99×60, OpenVT reference 100,
  Merks 2006 100 and Merks 2008 202. Add the branch's cluster cases `compartments_100` and
  `fortuna_80`.
- The thread-scaling set of D-343 (pueue 1871) at 1, 4 and 8 threads: the cases above plus
  Graner–Glazier 40³ and 2D 576².
- For each case, the rounds per phase and the share of phases with a conflict.
- Models with extra read sets have no base: angle terms are refused before RL1, and link
  energies and drive reads run unprotected. RL1 reports their cost and round counts, and
  their `region` comes from the sweep of 5.11.
- No ROCm A/B. RL1 does not change the device path, and a model without extra read sets
  compiles to the same generated code (5.8).

### 5.6 The device form (RL2) and D-332 Q3

The device runs the same rounds kernels in one form, rounds only (D-354). Every round
rebuilds W and R, and the host reads the remaining count after every round (r = 1). A
device read-back is a sync, so the host learns at once when a phase has no remaining items.

At 64 phases and 3 rounds per phase this is about 400 launches per MCS (64 × 3 × 2 = 384,
plus the serial passes and the re-centering) and about 192 syncs per MCS, one per round.
These counts come from D-332's estimate of the round count, not from measurements. RL2
measures the round counts and the sync cost in its A/B.

**Launch cost.** The following is arithmetic from measured host times per sweep launch on
ROCm (`docs/design/ROADMAP.md`, the KernelAbstractions 0.10 row):
- On `monorepo` today, a launch takes 5.5-6.3 µs. At about 400 launches per MCS, launches
  alone take about 2.2-2.5 ms of host time per MCS.
- On KernelAbstractions 0.10 (`lp/ka010`, not merged), a launch takes 1.8-2.6 µs, which
  gives about 0.7-1.0 ms per MCS.

Today's device sweep launches 64 phase kernels per MCS at the default `parts`, plus the
serial passes and the re-centering. The sync cost is not measured. The workgroup size of
the round launches is the one of the phase launch. D-343 fixed it at `BLOCK_GROUP` and
accepted its ROCm cost. The KernelAbstractions 0.10 merge compares it with the backend's
own choice and keeps one form for every backend.

**A possible later optimization.** A round budget would cut the syncs: the host enqueues a
fixed number of rounds per phase with no read-back, and a key-order tail runs the items
left over. It is a second execution form with a cost-driven split, the kind of form that
D-343 withdrew on the CPU under the one-path ruling. It is not planned. It would need its
own measurements and the user's approval (D-354).

**The device until RL2 (D-354).** Until RL2 lands, the device keeps today's lockless path
(D-271) and refuses no term. Angle terms, link energies, D-330 drive reads and cluster
terms run there close-to-exact, in D-332's class of documented deviations: they read the
running sums of other cells live, without rounds, as the volume and surface reads of cells
wider than the spacing already do (D-271). The read error has two parts:
- A read misses the copies that concurrent items of the same phase commit to the read
  cell. Each such copy changes the cell's volume by one site and moves its centroid by at
  most about r/N sites, with r the cell's radius and N its volume. A cluster root's sums
  change by one copy's share in the same way.
- A read that falls between two adds of one commit is torn, for example N updated and Σx
  not yet. Its error is of the same order.

The `CheckerboardCPM` docstring lists these four reads as lockless on devices, with this
error. Before a model claims device results, tier 2 on a device measures the effect against
`SequentialCPM`, and the model's deviation table records the ratios.

Lockless is the best choice that keeps one path. Every model already runs it on devices,
so accepting these terms adds no code path and no launch. RL1 deletes the angle-term method
of `check_algorithm` (`src/problem.jl:41-53`) on every backend, so nothing needs the
backend there. The other candidate, marking W and R without rounds, would cost a mark launch
per phase and change no read, unless the marks skipped or ordered items. That would be a
second scheduler beside RL2's rounds. RL2 then measures the rounds on the device against
this path, and D-332 Q3, the device default, is decided by that measurement (D-343).

### 5.7 Running sums

Every shared cell quantity that a copy-time term reads is a running sum that a commit adds
to, with two exceptions. Bool `@on_copy` columns and reference writes overwrite the value
(`oncopy_cell!`, `lib/CorePotts/src/model.jl:524-535`). They are safe under `:exact`,
because they write only cells of the item's W, and W is exclusive: no concurrent item reads
or writes a cell of another item's W. Derived values (centroid, axis, angle) are computed
on read from the sums, and nothing derived is stored. This is the existing tracker design.
RL1 adds no new running sum.

| Running sum | Type | Commit |
|---|---|---|
| volume | Int32 | `commit_volume!`, atomic (`lib/CorePotts/src/model.jl:556-561`) |
| surface | per tracker | `commit_surface!`, atomic, `old` and `new` only (`model.jl:721-726`) |
| first and second moments Σx, Σx², Σxy, … | Int64, relative to the cell's anchor (`geometry.jl:128-129`) | atomic adds under `lockless` (`geometry.jl:225-265`); anchors re-center once per MCS (`recenter_kernel!`, `checkerboard.jl:274-279`) |
| contact counts by kind mask | Int32 | `commit_contact_count!`, atomic, third cells included (`contact_counts.jl:136-160`) |
| cluster volume and surface | per tracker | `commit_cluster_volume!` and `commit_cluster_surface!`, atomic, at the root (`compartments.jl:233-239`, `378-384`) |
| numeric `@on_copy` columns that hold a sum of the written cell (D-391, amended 2026-12-10) | the column's type | every write of the column that reads the written cell adds `v − pre` atomically under `lockless` (`oncopy_cell!`, `model.jl`); writes that do not read the written cell, columns with no sum, and every `CellRef` write are plain stores, last writer wins (#208, #236) |
| per-pair contact counts | Int32 | RL3 (5.9) |

Under `:exact` no two concurrent items write one cell, apart from integer adds to a cluster
root outside W (5.2), which commute. So most adds would not need to be atomic. They stay
atomic, from one KernelAbstractions and Atomix source, because the serial pass and the
device path before RL2 share the commit code. RL1 audits that every column a copy-time term
reads of another cell appears in this table. The audit also covers copy-time writes to
shared float state, such as model-level accumulators. Concurrent float adds there would
break guarantee 3 of 5.3, so each such write needs a fix before RL1 claims that guarantee.
The covariance for the moment tensor (Zajac, W5.3) is formed in integers before the
conversion to float, as D-332 states.

### 5.8 The accessor

Generated code reads the state of a cell other than `old` and `new` through one accessor,
`CorePotts.read_cell(ctx, column, c)`. Under `:exact` it is a plain load,
`@inbounds column[c]`, because no concurrent item writes a cell of W ∪ R. The accessor has
two uses.

- **One place for the policy.** A deferred policy (5.13) changes the accessor, not the
  model code.
- **A coverage check.** In a test context, the accessor logs (item, cell) for each read.
  The host checks that every logged cell is in the item's W ∪ R from a brute-force
  computation. This makes the completeness of `reads` testable (5.11).

The compiler routes every other-cell read in copy scope through the accessor:
`_ref_centroid_axis` and `_separation_axis` (`src/lower.jl:660-671`), `link_frame` and
`link_at` (`lib/CorePotts/src/relationships.jl:471-486`, `511-534`), `angle_at`
(`lib/CorePotts/src/chains.jl:286`) and the reads at a cluster root. Those have two paths:
cluster terms (`_cluster_delta_code`, `src/codegen.jl:746-784`, through `_cluster_env`,
`codegen.jl:124-136`) and the cell-scope reads of `cluster_volume` and `cluster_surface`
(`_cell_env`, `codegen.jl:99-115`). Reads of `old` and `new` stay plain loads. A model
without extra read sets has no accessor call, so its generated code does not change. An
A/B against the parent commit shows it, as D-332 requires.

`CheckerboardCPM` gets no `reads` keyword, and the accessor has no policy type parameter:
there is one exact path (D-354). Both come only with the first deferred policy, if one is
built.

### 5.9 Per-pair contact store (RL3)

Contact read sets, `neighbors(c)` and `contact(c, n)` need each cell's neighbor list. Before
RL3 only per-cell counts by kind mask existed (`lib/CorePotts/src/contact_counts.jl`). RL3
builds the store; RL1 does not need it.

**Amendment (W5.3c G6b, #111).** RL3 no longer depends on RL1: the store is built on the
lockless checkerboard (`lib/CorePotts/src/contact_pairs.jl`). The overflow rule below
replaces the plan's "typed error at the next sync". A decision is recorded at merge.

- Each cell has a fixed maximum degree of (neighbor id, contact count) slots. Overflow
  records the cell in the status word `PAIR_STATUS`. At the next host read point the
  integrator fails the run with `ReturnCode.Failure` and a warning that names `degree`.
  It does not throw. A run that already has a code (for example `Unstable`) keeps it.
  `rebuild_trackers!` clears the status word.
- A commit adds the count changes for the target's neighbor cells, which are in W. Counts
  change by atomic add.
- A slot is found or inserted in a fixed probe order. The writer scans for its neighbor's
  id and, at an empty slot, tries a compare-and-swap of the id. After a failed
  compare-and-swap it compares the winner's id with its own: if equal it uses that slot,
  else it probes on. Without this check two lockless writers would insert duplicate slots.
- A slot whose count reaches 0 keeps its id until a compaction between sweeps, so slot
  reuse never races with an insert.
- The store is allocated only for models whose terms read contact neighbors.
- Compaction runs between sweeps: on the checkerboard in the per-cell re-centering kernel,
  on `SequentialCPM` in a host loop after the sweep.
- Reads of the store's columns in the copy step are `unordered` atomic loads on the
  lockless checkerboard and plain loads on `SequentialCPM`; the commit keeps `monotonic`
  loads, the compare-and-swap and atomic adds. An `unordered` load never gives a torn
  word or `undef`, but it does not keep the per-location order of a `monotonic` load, and
  on ROCm it can hit a stale L0 line from earlier in the phase. GPUCompiler makes it a
  plain load for SPIR-V (the CPU checkerboard on PoCL) and Metal. That is the risk class
  of the plain tracker reads below (D-370, #200). A read can see
  a slot of count 0, a count and sums from different moments, and slots in insert order.
  `pair_point` reads the count once and gives the zero offset for a count of 0, so a ΔH
  stays finite.
- `pair_point` reads the cell's `volume` and `m1` with plain loads (#200). Every copy-step
  read of the cell trackers is a plain load: `centroid`, `centroid_shift`, `read_cell`
  (5.8) and the volume term of a ΔH. The ΔH that calls `pair_point` reads the same columns
  plainly, so atomic loads in `pair_point` alone would not remove the race of the copy
  step. A change belongs to all tracker reads at once. The result stays finite with the
  plain loads: the volume is loaded once and checked before it divides, and `m1` enters
  only the numerator. For the copy's `old` and `new` the volume is at least 1 during the
  copy, because no other item writes the target or its source (5.1). "Loaded once" holds
  in practice, not under LLVM's formal memory model, where a racing plain load is
  undefined and may be repeated. `_centroid` makes the same assumption.
- The checkerboard spacing covers the radius of the store's relation (5.1).
- A model with a `Lifecycle` or a `ConvertPass` cannot keep a store yet: neither rebuilds
  it, so `init` refuses the combination.
- `init`, and `reinit!` with a new state, check the store of `u0` against its σ, once, on
  the host: they rebuild the store from σ and compare each row's filled slots as a set,
  since a run keeps them in insert order. A stale store, or a status word that records a
  full row, is refused with an `ArgumentError` that names `rebuild_trackers!` (#200). The
  error also names the store's limit: with contact-point sums, a cell that reached half the
  length of a periodic axis no longer has valid sums. A model without a store runs no
  check.
- The check costs about one `SequentialCPM` MCS per call: one pass over the sites and the
  store's relation, through a `Dict` (1.1 × a Graner–Glazier `SequentialCPM` MCS on 256²
  and 64³, warm-session timing). It runs for each `init`, so for each trajectory of an
  ensemble, and a state on a device is first copied to the host (σ, the store's columns
  and the anchors).

### 5.10 `skip_interior` and the Hastings ratio (D-332 Q5, settled by D-354)

`skip_interior` exists today only on `SequentialCPM` (`_skips_interior`,
`lib/CorePotts/src/algorithms.jl:292-294`), and the one-path rulings keep it as a feature.
Its `BoundaryCache` keeps the boundary set B and its size n exactly after every copy
(`lib/CorePotts/src/boundary_site.jl:13-19`, struct at `23-37`). The user ruled on
2026-11-27 that Hastings-corrected proposals with `skip_interior` are allowed on every
algorithm, the checkerboard included (D-354, amends D-332).

- **`SequentialCPM`.** Targets are uniform over B. The forward probability has the factor
  1/n and the reverse 1/n′, so the ratio gains n/n′. n′ − n follows from the sites whose
  `unlike` count the copy changes, which lie in the footprint. **Corrected by D-358: no
  n/n′ factor.** The skipped picks are counted, so per MCS the chain is the all-site chain,
  and the D-332 ratio is exact; with n/n′ the exact stationary law misses Boltzmann (total
  variation 0.06 on a 4 × 4 torus).
- **`CheckerboardCPM`.** The target stays uniform over the sites of the item's sub-region,
  and `skip_interior` rejects a target with no unlike neighbor at once, without a ΔH. A
  copy and its reverse have the same target site, so the target's probability, one over
  the sub-region's site count, is the same in both directions and cancels. The D-332 ratio
  (n_a/u′)/(n_b/u) then holds unchanged (section 6).

No checkerboard copy reads a global boundary count. The read layer could not protect one:
every copy may write it, and 5.2 refuses a copy-time read of model-level state that copies
write. If W0.4 instead redraws interior targets on the checkerboard, the targets are
uniform over the boundary sites of the sub-region. The ratio then gains the local factor
n_s/n_s′, the counts before and after the copy. Both depend only on sites in the item's
box, which no concurrent item changes. W0.4 builds the law on both algorithms.

### 5.11 Checks RL1 must pass

The tiers are those of section 7. RL1 must pass the following. Test files are in
`lib/CorePotts/test/` unless another path is named.

**Tier 0, at every gate (seconds):**
- **Per-copy exactness.** A brute-force ΔH at commit equals the committed ΔH on threaded
  checkerboard runs. The existing reconciliations of `accepted_energy_change` with
  H(u) − H(u0) in the item "checkerboard" (`checkerboard_passes_tests.jl:92`, `270`, `348`)
  keep passing. RL1 adds the same check for a link energy, an angle term, a D-330 drive
  read and a cluster term. Trackers equal recounts, and conservation holds.
- **Key order.** A test-only executor runs each phase's items one at a time in key order.
  The round kernel gives an identical state and identical ΔH sums. This executor lives in
  the tests; it is not a second production path.
- **Order invariance.** Running the items of each round inline in block order, in reverse
  and in K random orders gives identical states. The fixture lays a link, a chain, a drive
  referent and a cluster across a block seam, so two items read each other's cells. With
  `reads` disabled and the cluster flag off, the states differ deterministically. This is
  the negative control.
- **Classification.** A host brute-force computation of W, R and the per-round selection
  equals the kernel's, exactly.
- **Thread count.** The item "checkerboard: a CPU run is the same at 1 and 4 threads"
  (`checkerboard_passes_tests.jl:435-477`) runs a 1-thread and a 4-thread process. Its
  fixture is Graner–Glazier at L = 800 with `region = 2`: 2500 blocks per phase, ten
  workgroups, with an exact `Global` veto, a window-2 veto and no veto
  (`checkerboard_passes_tests.jl:20-59`). It hashes ownership and volume only. RL1 adds a
  float column to the hash. It keeps the branch's cluster case (`cluster_run`, a `@test`
  there), and it adds a fixture with extra read sets (a link, a chain with an angle term and
  a drive referent).
- **Read coverage.** The accessor's log (5.8) holds only cells of W ∪ R.
- **Key mix (D-354).** For n ≤ 4 items the mixer works on a 2-bit domain, where a round
  function maps one bit to one bit. The test enumerates the whole round-function space,
  4^r choices for r rounds, with cycle-walking for n = 3, and gives the exact law of the
  key order under uniform round keys. It reports which of the n! orders the small-domain
  Feistel network reaches. A frequency test checks that seeds map uniformly to round keys.
  Both fit every gate. There is no enumeration of 2^32 seeds.
- **Atomic min.** A CPU test of the unsigned atomic min on the mark type (5.4).
- **Allocation and QA.** Warm checkerboard steps still allocate nothing in CorePotts code
  (`drives_tests.jl:311-320`). The AllocCheck list in `qa_tests.jl:88-98` names
  `_phase_conflict!`. RL1 replaces it with the mark and check helpers.

**Tier 1, at every gate (seconds to minutes):** the exact finite-time oracle
(`oracle_core.jl`) follows the key order instead of block order (`layout_mcs`,
`oracle_core.jl:101-107`, models block order today). The items that use it,
"Multi-block CheckerboardCPM 4x2 and mutant" and "Multi-site box CheckerboardCPM 3x2"
(`oracle_tests.jl:141`, `195`), switch to the key order. The oracle is extended to the terms
that RL1 makes exact on the checkerboard: link energies, angle terms, D-330 drive reads and
cluster terms. Each term needs an independent oracle implementation. The oracle takes the
law of the key order on tiny block counts from the key-mix enumeration of tier 0, each of
the 4^r round-function choices with weight 4^−r. The frequency test supports that weight.

**Tier 2, once, with the A/B (about 1 core-hour per mechanism, the D-332 estimate):** the
kinetics harness (`benchmark/kinetics.jl`, `research/checkerboard-kinetics.md` §3-§4). It
runs a minimal case per mechanism: the angle term, a D-330 drive read, a link energy and a
cluster term. The margins are those of `checkerboard-kinetics.md` §4 (5 % kinetic, 2 %
static). Also, |parallel − sequential| must be at most 20 % of the term's own effect,
measured as `SequentialCPM` with and without the term. A negative control with a known bias
(the term read many phases stale) must fail. The scheduler change for models without extra
read sets gets no trajectory comparison with RL1's parent (D-359); the ordinary tests and
tier 2 cover it.

Each model with extra read sets gets its `region` from a measured sweep of round count ×
launch cost against kinetics. Tier 2 runs at that region, and the model's docs record it.
Models without extra read sets keep today's default region.

### 5.12 What changes in CPU results

D-343 accepts that `:exact` changes CPU results. This is what changes.

- **Phases with a shared cell.** Today they run inline in block order and decide their
  whole-cell copies in place. Under `:exact` conflicting items run in key order, and the
  whole-cell copies are deferred (5.5). Every run that has such a phase gets a different
  trajectory from the same seed. With the default 2D layout, a measured tiling of
  10 × 10 cells ran every phase inline and one of 5 × 5 cells ran none
  (`algorithms.jl:200-203`).
- **Phases with no shared cell and no extra read sets.** One round runs every item. The
  state is the same as at RL1's parent, path by path, if the phase has at most one deferred
  copy. With two or more, the serial pass now runs them in key order instead of the
  parent's order (5.5).
- **Models with extra read sets.** Items that read each other's cells no longer run
  together, so their ΔH becomes exact. This covers link energies, D-330 drive reads and
  cluster terms.
- **Angle terms.** They run on the CPU checkerboard. RL1 deletes D-329's refusal
  (`src/problem.jl:41-53`) on every backend; a device runs them close-to-exact until RL2
  (5.6).
- **Float columns.** They no longer differ in their last bits with the thread count (5.3).

The fixed block order of today's inline phases may bias motion along the block axes, like
a typewriter sweep. The key order removes that possible bias. This is an inference from the
design, not a measured effect.

Docs to update in RL1:
- the `CheckerboardCPM` docstring (`algorithms.jl:166-244`). It must say that on a device,
  until RL2, angle terms, link energies, D-330 drive reads and cluster terms read lockless,
  with the read error of 5.6;
- the header of `checkerboard.jl` (lines 31-56) and the comment above `_phase_conflict!`
  (lines 359-381);
- the `TrackEnergyChange` docstring (`model.jl:370-395`);
- `docs/src/manual/algorithms.md`;
- the `Footprint` docstring for `cluster_roots`, which names `_phase_conflict!` on the
  branch.

### 5.13 Deferred policies: `:snapshot` and `:live`

D-343 defers both. Each is built only when a measurement needs it. D-332 holds their
designs.
- `:snapshot` copies the read state at the start of each phase, with a lag of one phase.
- `:live` makes live reads consistent with a per-cell version word. The word packs an epoch
  and an in-flight writer count, and needs a device-wide fence.

Neither is exact. Either may enter a model only after its tier 2 passes, with its measured
ratios in the model's deviation table. The per-MCS lagged director stays a model change,
not a read policy.

### 5.14 Settled (2026-11-27, user rulings)

The user ruled on the questions of this restatement on 2026-11-27. D-354 records the
rulings. The 2026-11-28 restatement (RL0) changes none of them; it applies them to the code
at 9ba2ff7f.

- **RL-Q1. No `reads` keyword.** `CheckerboardCPM` has one exact path, and the accessor has
  no policy type parameter (5.8). A keyword and the parameter come only with a deferred
  policy, if one is built.
- **RL-Q2. Cluster roots: the narrow rule (amends D-332).** A cluster root joins W only if
  a copy-time term reads it or the commit adds non-integer floats to it. Only the roots of
  the copy-zone cells count, not those of every box cell (5.2). Fortuna writes roots but
  never reads them at copy time, and its Int32 adds commute, so it gets no extra
  conflicts. Built ahead of the read layer on `lp/cb-cluster-roots` (5.1).
- **RL-Q3. R from the copy zone, in RL1.** W stays the box. R covers only the read sets of
  the copy-zone cells (5.2). RL1 builds this form first; there is no box form to switch
  from.
- **RL-Q4. The key-mix law by enumeration.** For n ≤ 4 the tests enumerate the mixer's
  round-function space (4^r choices). A tier 0 frequency test checks that seeds map
  uniformly to round keys, and a test reports which of the n! orders the small-domain
  Feistel network reaches. All of it fits every gate. There is no 2^32 seed enumeration
  (5.11).
- **RL-Q5. Rounds only.** The device form rebuilds W and R every round, and the host reads
  the remaining count after every round (5.6). A round budget is at most a later
  optimization, with its own measurements and the user's approval.
- **RL-Q6. Tier 2 scope for the scheduler change, as drafted.** A new statistic counts the
  phases with at least one conflict. The harness cases of `checkerboard-kinetics.md` whose
  runs have such phases are rerun against RL1's parent, the commit after the checkerboard
  one-path change (W0.2). A case without such phases and without extra read sets gives the
  same trajectories as that parent, as 5.12 qualifies it for deferred copies. One equality
  run confirms it, as a one-time check, not a pin (D-275). Cluster-term models go in the
  group with extra read sets. *Amended by D-359 (2026-11-28): no equality run. Determinism
  holds by design and is not tested.*
- **RL-Q7. The device until RL2.** The device keeps the lockless path and refuses no term.
  Angle terms, link energies, D-330 drive reads and cluster terms run there close-to-exact,
  with their read error stated (5.6). Nothing is refused per backend.
- **RL-Q8. Hastings with `skip_interior` everywhere.** Hastings-corrected proposals with
  `skip_interior` are allowed on `CheckerboardCPM` too, not only on `SequentialCPM`. The
  checkerboard's uniform target within a sub-region keeps the D-332 ratio valid (5.10).

## 6. Per-mechanism parallel forms

All forms below run on the one model path. "Exact" means exact under `SequentialCPM` and
under `:exact`. `:exact` holds on the CPU from RL1 and on a device from RL2. Until RL2 a
device runs the rows marked "exact under `:exact`" close-to-exact, with the read error of
5.6 (D-354).

| Mechanism | Models | Parallel form | Exact? |
|---|---|---|---|
| Lifecycle rules | Bauer 2007 and 2009, Jiang 2005, FBCA, Jafari Nivlouei, Dal-Castel | between sweeps, the one planner (section 3) | exact |
| Per-cell operators, uptake | Bauer per-cell uptake if chosen (W3.1, on demand); FBCA deferred (#202) | between sweeps, one item or workgroup per cell (section 4) | exact |
| Proposal laws: `UnlikeNeighbor`, Hastings acceptance, `attempts = k` | Bauer 2007, FBCA | local reads; the Hastings ratio below | exact |
| Neighbor loops `neighbors(c)`, `contact(c, n)` | Zajac observables (W5.3); not Jafari Nivlouei, whose contact fractions are count trackers read before the sweep (D-346) | the per-pair contact store (5.9); read sets over contact neighbors for any copy-time use | exact |
| Lags and windowed means on cell variables | Dal-Castel | between sweeps | exact |
| Small folds (`argmax`, `var`), division plane by draw | Bauer 2007, FBCA, Dal-Castel | between sweeps | exact |
| Ordered chains: angle terms and propulsion | Starruß | read sets over `prev`, `next` and their `prev` and `next` (two links from each changed cell, from the six pivots of D-329) | exact under `:exact` |
| Moment tensor in energies, contact geometry per pair | Zajac | moments from running sums; contact energy re-evaluated over the boundary links of both cells (see below); read sets over both cells and their contact neighbors | exact under `:exact` |
| Copy-time writes to neighbor sites | FBCA 08b | `region` widened by the write radius, so writes of two items never overlap and need no atomics | exact; conservation exact |
| Random-order operators with write-back | FBCA 08b, deferred (D-387, #202) | see below | exact |
| Layouts, analysis helpers | Bauer 2007 and 2009, Starruß, FBCA | setup and post-processing | not affected |

**Hastings ratio.** The site-then-unlike-neighbor law picks the target t uniformly over all
sites and the source uniformly over the unlike neighbors of t. Let t belong to a, the copy
give t to b, u(t) and u′(t) be the unlike-neighbor counts before and after, and n_a(t) and
n_b(t) the numbers of neighbors of t that a and b own. The forward probability is
∝ n_b(t)/u(t), the reverse ∝ n_a(t)/u′(t), and the ratio is (n_a/u′)/(n_b/u). Everything
lies within the footprint. A target with u(t) = 0 is rejected. With `skip_interior`,
the ratio is unchanged on every algorithm (5.10, D-354; D-358 drops the n/n′ factor once
planned for `SequentialCPM`).

**Random-order operators.** Deferred with FBCA (D-387, #202). The plan carried in #202 is
an exact sequential random-order pass first, with the cell rounds below added only if a
measurement shows that the FBA pass dominates. The design below is kept for that work.
The paper solves each cell's FBA in a random order and writes
the result back to the field before the next solve. Cells i and j conflict if the write site
set of one meets the read or write site set of the other. Read-read overlap is not a
conflict. The schedule is the priority rule of 5.4 applied to cells:
1. draw a random priority per cell (the permutation);
2. in each round, run every remaining cell with no remaining conflicting cell of smaller
   priority;
3. repeat until no cell remains.

Every cell sees the field it would see in the sequential order, so the result equals the
sequential result for the same permutation, path by path. The site sets come from the
owner-sorted site index (section 4). On the host the rounds are threaded LP solves.
Preconditions:
- site sets, retirements and divisions do not change during the pass;
- per-cell draws are keyed by cell, not by position in the permutation;
- each LP is cold-started or warm-started from its own cell's previous solution, never from
  a per-thread state, which would make the result depend on the schedule.

O(number of cells) rounds is the worst case. On a conflict graph of bounded degree with
random priorities the count should grow slowly; this is checked before any number is quoted,
and tier 2 reports the round count.

**Zajac contact cost.** The provisional default (D-386, 2026-12-09; 12 spec, P-Z9) takes
r sin θ at the mean contact point of each cell pair. Per-pair link counts and summed
positions give O(1) per pair, and the ΔH costs O(contact neighbors of the two cells). The
paper averages the coordinates per segment of contact (12b pp.252-253), and the mean point
is the only per-segment reading these sums give. The per-link reading averages r sin θ over
the links of each pair. Because of the absolute value in r sin θ, that average must be
recomputed link by link when a cell's axis turns, so it costs O(boundary links of the two
cells) and needs a boundary list or a whole-cell traversal. It is a test reference only, on
`SequentialCPM`. Which reading the authors used stays open (question Q-Z6). Both costs are
exact. The builder defines
the axis of a near-isotropic cell and checks the Float32 conditioning of the eigenvectors
(D-065 Q10).

## 7. Kinetic checks in tiers

*Amended by D-389 (2026-12-09, #174).* Tiers 0 and 1, and the "When" of tier 2, were
written for `:exact`: per-copy exactness of threaded checkerboard phases, read sets, the
key order of conflicting items, rounds and the W and R classification. They are retired
with the read layer. The ordinary per-copy tests stay (brute-force ΔH on `SequentialCPM`,
trackers equal to recounts, conservation; D-048), but they are not a tier. Tier 2 stays,
restated for live reads:

- **Tier 2 for live reads.** For each mechanism whose copy step reads other cells, a
  minimal case at the region the model uses runs on `CheckerboardCPM` and on
  `SequentialCPM`. It measures the term's own effect: `SequentialCPM` with and without the
  term. The checkerboard passes only if |checkerboard − sequential| ≤ 20 % of that effect
  and every observable is within the margins of `checkerboard-kinetics.md` §4 (5 % for
  kinetic observables, 2 % for static ones). Seeds start at 8 and are added until the
  positive control resolves (half-width at most half the margin), up to a cap. A negative
  control with a known bias, the term read many phases stale, must fail. It runs once per
  mechanism and backend, when the mechanism is built.

The table and the notes below are the record of the original tiers.

| Tier | Check | Cost | When |
|---|---|---|---|
| 0 | *Retired (D-389).* per-copy exactness on both algorithms: brute-force ΔH at commit on `SequentialCPM` and on checkerboard phases (threaded under `:exact`), trackers equal recounts, conservation. Key order and order invariance (below), with the read sets disabled as the negative control. Thread-count equality. The key-mix enumeration and frequency test. One device run | seconds | every gate |
| 1 | *Retired (D-389).* the exact finite-time oracle extended to each new copy-time term, for both algorithms, on a tiny lattice; it follows the key order of conflicting items | seconds to minutes | every gate |
| 2 | the kinetics harness on a minimal case per mechanism (the smallest lattice where the term matters), at the region the model uses; seeds start at 8 and are added until the positive control resolves (half-width at most half the margin), up to a cap; the margins below | about 1 core-hour per mechanism | once per mechanism and backend (restated above; the original "when `:exact` lands on a backend, with an A/B" is retired, D-389) |
| 3 | full-model kinetics | full-run cost | only for checkerboard claims in the paper |

The list that RL1 must pass is in 5.11 (retired with RL1, D-389).

- **Tier 0 order invariance (retired, D-389).** A test hook runs the items of each round inline on the CPU in
  block order, in reverse, and in K random orders. The states and the ΔH sums must be
  identical; `:exact` makes them so, because draws are keyed by block. The fixture lays a
  link, a chain, a drive referent and a cluster across a block seam (from RL3 also a contact
  pair), so two items read each other's cells. With the read sets disabled and the cluster
  flag off, the states differ deterministically. A threaded race test alone
  can pass by luck, because conflicting neighbors mostly sit in one thread's slab.
- **Tier 0 classification (retired, D-389).** A host brute-force computation of W, R and the per-round
  selection must equal the kernel's, exactly, on the CPU (RL1) and on a device (RL2).
- **Tier 1 (retired, D-389).** The oracle models the key order of conflicting items, which is cheap on tiny
  lattices (a few blocks give a few orders). It takes the order law from tier 0 (5.11). It
  is weak for terms over several cells: angle terms need at least 3 cells, the state space
  is (cells + 1)^sites, and moments of 2- and 3-site cells are degenerate. Tier 0 and tier
  2 carry those terms.
- **Tier 2 margins.** A 5 % margin on a whole observable can hide half of a term's effect
  when the term moves the observable by 10 %. So each mechanism also measures the term's own
  effect: `SequentialCPM` with and without the term. The parallel form passes only if
  |parallel − sequential| ≤ 20 % of that effect, as well as the margins of
  `checkerboard-kinetics.md` §4. A negative control with a known bias (the term read many
  phases stale) must fail.
- Tiny lattices cannot show cell-scale effects, such as a Zajac axis turning over a large
  cell. Tier 2 covers those.
- The oracle re-derives every term from its specification and does not call production code
  except `solve`. Each new term therefore needs an independent oracle implementation.

## 8. Scope of "exact"

*Amended by D-389: there is no `:exact` policy. `SequentialCPM` is exact, and so is a
`CheckerboardCPM` phase whose copies run in order (on the CPU: one Julia thread, or one
workgroup; D-370). The bullets below are the retired design.*

- Only `SequentialCPM` and `CheckerboardCPM` under `:exact` are called exact. `:exact` is
  called exact in docs and in the paper only after its tier 2 passes on a minimal case.
- The guarantees and their limits are in 5.3. "Exact" means every committed ΔH is exact and
  a phase equals its reference: its items in key order, then its deferred whole-cell
  copies in key order. The checkerboard kinetics still differ from `SequentialCPM`, and
  tier 2 measures them.
- On the CPU, `:exact` applies from RL1. On a device it applies from RL2. Until then the
  device keeps the lockless path of D-271, which is inexact for cells wider than the spacing
  and for every read outside the box. It refuses no term: angle terms, link energies, D-330
  drive reads and cluster terms run there close-to-exact, with the read error of 5.6.

## 9. Build order

1. The one lifecycle planner (section 3). Layouts and analysis helpers alongside.
2. Lags and small folds, when a model needs them.
3. The 14c chemotaxis variant.
4. (Retired by D-389, #174; RL3 is done, D-383.) The read layer. W0.2, the one CPU launch path, is merged (399d56c3, D-343). W0.6, the
   cluster-root claim, is built on `lp/cb-cluster-roots` and not merged (5.1). RL0 is this
   restatement. Then RL1 (read sets, the accessor, CPU `:exact` for every model, tiers
   0-2, an A/B), then RL2 (device `:exact`, D-332 Q3) and RL3 (the per-pair contact
   store). RL1 folds in W0.6 (5.5) and deletes D-329's refusal on every backend (5.6).

## 10. Open questions

Closed by D-389 (2026-12-09, #174):
- **Q3. The device default.** The device keeps the lockless path with live reads
  (D-370). RL2 is retired, so there is no device `:exact` to measure.

Ruled by the maintainer on 2026-12-09 (D-387):
- **Q1. Device `@terminate` cadence.** The stop is exact to the MCS by default: on a
  device the host reads the terminate flag once per MCS, only for models that declare
  `@terminate`. An optional keyword (working name `check_every = k`) checks every k MCS;
  the run then stops at the first checked MCS after the condition holds, with that MCS's
  state. The docs state this.
- **Q2. Host FBA for device FBCA runs.** Deferred with FBCA and the FBA operator (#202).

Settled by the user on 2026-11-28 (D-359):
- **Q6. The scope of the cluster-root flag.** One flag per model: one cluster term of one
  kind puts the root of every copy-zone cell in W (5.2). It is sound and adds conflicts
  only. The narrower per-kind form is not built.
- **Q7. Deferred copies in the RL-Q6 equality run.** Dropped with the equality run.

Settled by the user on 2026-11-22 (section 3):
- **P1.** The event precedence table, with bounded resolution of retirement chains and
  cycles (amended by D-344 and D-345).
- **P2.** What a collective and its target are, with target updates in cell order.
- **P3.** A staged planner form that always launches, with no host fallback.

Settled on 2026-11-27:
- **Q4.** Closed by D-346: Jafari Nivlouei's contact fractions are count trackers read
  before the sweep, with no neighbor loop at copy time.
- **The CPU read layer.** D-343: one path on the CPU, `:exact` the default for every model,
  `:snapshot` and `:live` deferred.
- **The read-layer questions RL-Q1 to RL-Q8.** D-354, listed in 5.14.
- **Q5.** Closed by D-354: Hastings acceptance with `skip_interior` is allowed on every
  algorithm (5.10). W0.4 builds it.
