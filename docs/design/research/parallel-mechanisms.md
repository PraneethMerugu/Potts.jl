# Parallel-first design for the remaining model mechanisms

Status: design record, 2026-11-22, revised the same day after the design review
(`~/lpwork/d332-review/review.md`). Decision: D-332. User rulings of 2026-11-22. Section 5,
the read layer, was restated on 2026-11-27 under D-343 (roadmap item RL0). The read layer
has no code yet.

## 1. Scope and rule

Six paper models (Bauer 2009, Jiang 2005, Bauer 2007, FBCA, Jafari Nivlouei, Zajac) and the
Dal-Castel variant of Fortuna still need general mechanisms. The gap audit
(`~/lpwork/models-gap/audit.md`) lists them. This note fixes how each mechanism runs in
parallel before it is built.

The rule (user, 2026-11-22):
- **One model path.** Every model has one generated code path, and that path runs under every
  algorithm. No mechanism is refused on any algorithm.
- Every mechanism runs on `SequentialCPM` (CPU only, as today) and on `CheckerboardCPM`, on
  the CPU and on a device.
- How a copy reads other cells' state is decided by the algorithm, not by the model. The
  read layer has one policy, `:exact`, the default for every model (section 5, D-343).
- Lifecycle rules and per-cell operators run on the device.

This reverses the earlier rulings of 2026-11-22 that allowed sequential-only forms for the
Zajac tensor energy, the FBCA neighbor-site writes and the Starruß angle terms. D-329's
refusal of non-sequential algorithms for angle terms is lifted on the CPU by RL1 and on a
device by RL2 (section 5).

## 2. What exists today

| Mechanism | Where | What it gives |
|---|---|---|
| Lifecycle planner | `lib/CorePotts/src/lifecycle_planner.jl`, D-089, D-332 | one KernelAbstractions planner for every backend and algorithm. CPU: staged form; a quiet MCS runs only the trigger kernel; statistics fold at each event round. Device: fused or staged form; a quiet MCS has 0 syncs and 0 transfers. `PLAN_WG` is fitted to the backend by halving. Host hooks run as a stage after the planner |
| Footprint spacing | `lib/CorePotts/src/checkerboard.jl:485-491`, `docs/src/manual/algorithms.md` | the spacing between active sub-regions covers every copy-time read of sites; a wider read widens `region` |
| Cell stamps (CPU) | `_phase_conflict!`, `checkerboard.jl:390-436` | one stamp per cell over a lattice box of radius `need` around each work item's sub-region; a phase whose work items share a cell runs inline in block order, which is exact; other phases run threaded. It is a serial host loop. On a device it returns false. RL1 replaces it (5.5) |
| Inline cutoff | `inline_max_blocks`, `checkerboard.jl:446`, `482`; `_block_inline`, `checkerboard.jl:456-463` | a CPU phase of at most 512 work items, one thread or a threaded ensemble runs inline. W0.2 removes the cutoff (D-343) |
| Serial list | `_push_serial!`, `serial_pass!`, `serial_kernel!`, `checkerboard.jl:139-145`, `248-272` | a copy that needs a whole-cell connectivity decision is deferred and decided after the phase, on the CPU and on a device (one work item). It is allocated only for models with whole-cell connectivity |
| Lockless device cells | `checkerboard.jl:25-30`, D-271 | on a device, cell totals change by atomic adds and copies read them live; no cell guarantee |
| Paired 32-bit sums | `_paired` in `lib/CorePotts/src/spatial.jl` | a 64-bit integer sum as two 32-bit words where the backend has no 64-bit atomics (Metal) |
| Reference, link and cluster reads | D-271 (claim machinery removed), D-065 Q7, D-330 | nothing protects cells reached through references, links or cluster roots (table in 5.1). On the CPU only the box stamps above help; on a device nothing does. The D-330 drive reads on `CheckerboardCPM` are live and unprotected on both backends. `CheckerboardCPM` has no `reads` keyword (`lib/CorePotts/src/algorithms.jl:243-252`) |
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
- `@terminate` needs a host decision. The device writes a flag. The host reads it at the
  existing sync points (save, end of `solve!`, checkpoint). See open question Q1.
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
   - Host hooks (`Lifecycle.rebuild!`, a custom `remake_frozen`, cell-scope `pieces` with a
     lifecycle) run as an explicit host stage after the planner, not as a second planner.
   - No silent handover. **User ruling, 2026-11-22:** a staged form that always
     launches, with `PLAN_WG` adapted to the backend's workgroup limit (more stages where
     needed), and no host fallback. Reason: it keeps one planner, as ruled, and the limits
     are known at `init`, so a test can cover the smallest workgroup.
   - The `SequentialCPM` mobile-site list is rebuilt when the event flag is set. On the CPU
     the flag is in host memory, so the read is free.
   - Moment scratch is Int64 where `_atomic64(backend)` holds, as `mcnt` already is, so large
     cells do not hit the Int32 deferral of `_scratch_ok`. The Int32 form stays only where a
     backend lacks 64-bit atomics.
   - A CPU quiet MCS exits after the trigger kernel, without the fixed kernel sequence.
2. **Transfer counters.** A quiet device MCS stays at 0 syncs and 0 transfers. The CPU counts
   of D-035 (1 sync and 4 B per checked MCS) change; the tests that check them are updated
   with the measured values.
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
- **Random-order operators with write-back** (FBCA impermeable case): see section 6,
  "Random-order operators".
- **FBA solves stay on the host.** The LP solver (JuMP with a COBREXA model) runs on the
  CPU. On a device run this costs one read of the per-cell bounds and one write of the
  per-cell fluxes per MCS. A batched GPU LP solver is not planned. Whether a maintained
  one supports ROCm is not checked. See open question Q2.

## 5. Copy-time reads: the read layer

This section is the build specification of the read layer for RL1 (CPU) and RL2 (device).
It restates D-332 as amended by D-343 (2026-11-27). The read layer has one policy, `:exact`.
`:snapshot` and `:live` are deferred (5.13). Line numbers refer to `monorepo` at 4acc25f8.

### 5.1 What protects a copy today

A checkerboard work item makes its attempts one after another in its active sub-region
(`block_stay!`, `lib/CorePotts/src/checkerboard.jl:206-225`). Each attempt computes ΔH
against the live state and commits at once (`block_attempt!`, `checkerboard.jl:149-202`).
Three mechanisms keep concurrent items apart.

- **Spacing.** Active sub-regions of one phase are at least `need` + 1 sites apart. Here
  `need` = max(read + write, 1), from the footprint, the proposal and the `Global` window
  (`checkerboard.jl:485-491`). No item reads or writes a site that another item writes.
- **Cell stamps, CPU only.** `_phase_conflict!` (`checkerboard.jl:390-436`) stamps every
  cell found in a box of radius `need` around each item's sub-region. It is a serial host
  loop. A phase in which two items stamp one cell runs inline in block order with
  in-place whole-cell searches (`checkerboard.jl:592-600`). On a device it returns false
  (`checkerboard.jl:394`).
- **Lockless sums.** Commit hooks add to cell totals by atomic adds when the context has
  `lockless = true` (`lib/CorePotts/src/problem.jl:1197`, `model.jl:526-534`,
  `geometry.jl:225-265`). On a device, items that share a cell read its totals while the
  other item commits (D-271).

Reads of cells outside the box are not protected on either backend:

| Copy-time read | Code | Today |
|---|---|---|
| Centroids of link partners in a relationship energy | `link_frame` and `link_at` in generated ΔH (`src/codegen.jl:585-612`), `link_delta` (`lib/CorePotts/src/relationships.jl:418-430`) | runs on `CheckerboardCPM`; a partner outside the box can change during the attempt |
| Centroids of chain neighbors two links away (angle terms, D-329) | `angle_at` (`lib/CorePotts/src/chains.jl:286`), generated at `src/codegen.jl:615-640` | refused on every algorithm except `SequentialCPM` (`src/problem.jl:39-52`) |
| D-330 drive reads: `centroid(c, k)` and `separation(a, b)` of cells named by `CellRef` fields or `prev` and `next` | lowered at `src/lower.jl:216-245`, read by `_ref_centroid_axis` and `_separation_axis` (`src/lower.jl:546-557`) | live and unprotected on both backends |
| Cluster aggregates (`cluster_volume`, `cluster_surface`) at the cluster root | read at `src/codegen.jl:122-134`, written by `commit_cluster_volume!` (`lib/CorePotts/src/compartments.jl:233-238`) | the root is not stamped, so two items with members of one cluster run together; each ΔH misses the other's change to the root's totals |

The last row is a finding of this restatement, by reading the code, not by a run. D-332
listed cluster roots only as reads; the commit also writes them (5.2).

### 5.2 Read sets

The read layer protects cell state that one item's copy reads and a concurrent item's
commit changes. For each work item and phase it uses two sets of cells.

- **W, the write set.** Every cell that a commit of this item can change. It is the set of
  cells that own a site in the box of radius `need` around the item's sub-region, as
  `_phase_conflict!` scans it today. The box holds the copy's two cells and the third cells
  whose contact counts a commit changes (`commit_contact_count!`,
  `lib/CorePotts/src/contact_counts.jl:136-160`). W also holds the cluster roots of those
  cells when the model tracks cluster aggregates, because the commit writes the root.
- **R, the extra read set.** The cells outside W whose state a copy-time term of this item
  reads. R is the union, over the cells of W, of each cell's read set. A cell's read set
  holds the cells that a term reads when that cell is the copy's `old` or `new`.

A cell's state needs protection when both conditions hold:

1. A commit can change it. That means the running sums (5.7) and the cell columns that
   `@on_copy` writes.
2. Another item's copy-time term reads it, or two commits add floats to it. The second
   case matters because the order of float adds changes the last bits.

State that no copy changes needs no protection. Kinds, link topology, `prev`, `next`,
`rank`, cluster membership and `CellRef` values change only between sweeps (D-329) or
through the reference-write rule below.

The read set of a cell c comes from the copy-time terms (energies, drives, constraints,
`@on_copy` updates):

| Source of the read | Cells added to c's read set |
|---|---|
| A term that reads only `old` and `new` (volume, surface, moments, contact counts, pieces) | none |
| A relationship energy (`link_delta`) | every link partner of c, in every relationship whose energy reads partner state |
| An angle term | `prev(c)`, `next(c)`, `prev(prev(c))` and `next(next(c))`: two links from c, from the six pivots of D-329 |
| A D-330 drive read | the referents of the `CellRef` fields and of `prev` and `next` that the drive names |
| A cluster aggregate | the cluster root of c (in W, see above) |
| `neighbors(c)`, `contact(c, n)` at copy time (RL3, W5.3) | the contact neighbors of c, from the per-pair contact store (5.9) |

A model has **no extra read sets** when every row but the first is empty for it. Then
R is empty, and W is the same set of cells that `_phase_conflict!` stamps today.

**Derivation by the compiler.** The compiler derives each cell's read set from the term
expressions. Every cell-naming expression in copy scope (a `CellRef` field of `old` or
`new`, `prev`, `next`, a link slot, a cluster root) becomes one visit in a generated
function. RL1 adds that function to `CPMFunction` (`lib/CorePotts/src/model.jl:342-356`) as
a new field `reads`. Its form is `reads(st, p, c, ctx, visit)`: it calls `visit(d, write)`
for every cell d in c's read set, with `write = true` for cells that a commit changes
(cluster roots). A model without extra read sets gets `reads = nothing`, a type-level
constant, so its mark kernel scans only the box. A hand-written `CPMFunction` that reads
other cells must supply `reads`. Without it, its runs are not exact.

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
3. **Independent of thread count.** The result does not depend on the thread count, the
   workgroup size or the timing of the items. On the CPU it is equal bit for bit, float
   columns included.
4. **Reproducible from the seed.** The key order and every draw come from the counter RNG.

The third guarantee is stronger than today's. Today a float column summed by concurrent
commits can differ in its last bits with the thread count
(`lib/CorePotts/src/algorithms.jl:184-185`). Under `:exact` no two concurrent items write one cell, because their W sets are disjoint.
So no float sum receives concurrent adds. The same argument holds on a device after RL2.
Device runs are then reproducible on the same device, where D-332 expected "apart from
float atomics". They are not equal to CPU runs, because device float math differs. Tier 0
checks the CPU case (5.11).

The guarantees have three limits.

- **Deferred copies.** A copy whose decision needs a whole-cell search is deferred to the
  serial pass after the phase (`_push_serial!`, `checkerboard.jl:139-145`;
  `serial_pass!`, `checkerboard.jl:248-260`). Its item continues without the outcome. So
  a phase with deferred copies equals the key-order run of its items followed by the
  deferred copies; it is not a plain sequential run. Each deferred copy is still decided
  exactly, with nothing in flight.
- **Not `SequentialCPM`.** The checkerboard proposes inside sub-regions, so its kinetics
  differ from `SequentialCPM`. Tier 2 measures the difference (5.11).
- **Not today's trajectories.** The key order replaces today's block order (5.12).

`:exact` is called exact in docs and in the paper only after tier 2 passes on a minimal
case (D-332).

### 5.4 Priority rounds

Priority rounds run the items of a phase so that every pair of conflicting items runs in
key order. This subsection keeps the D-332 design; only the cluster-root rule of 5.2 is new.

- **Conflict.** Items i and j conflict if W of one meets W ∪ R of the other. Read-read
  overlap is not a conflict.
- **Keys.** Each item gets a unique key per phase: a bijective keyed mix of its block index
  (a small Feistel network, with cycle-walking to the block count). The mix key comes from
  the counter RNG on its own stream, keyed by MCS and phase. Bijectivity rules out ties.
  The phase offsets already use such a stream (`STREAM_COLOR_ORDER`,
  `checkerboard.jl:578-579`); the keys get a new one.
- **Rounds.** Repeat until no item remains:
  1. **Mark** (one launch). Each remaining item rebuilds W and R from the current state. It
     writes its key by atomic min into two per-cell words: `amin` for every cell of W ∪ R,
     and `wmin` for every cell of W.
  2. **Check and run** (one launch). An item runs if `amin` equals its key on every cell of
     W and `wmin` is its key or larger on every cell of R. No remaining conflicting item then
     has a smaller key. The item makes its attempts and is marked done.
- **Progress.** Items of one round are pairwise free of conflicts. The remaining item with
  the smallest key always runs, so every round makes progress. W and R are rebuilt each
  round, because an earlier item can change a later item's R.
- **Why check and run share one launch.** While item j checks, other items of the launch
  may already run. Item j's check is still sound:
  - W_j comes from the sites in j's box. A running item i writes only its own sub-region,
    which lies outside j's box, because the spacing is at least `need` + 1.
  - R_j comes from the read sets of the cells of W_j. A running item changes those only for
    cells in W_i. A cell in W_i ∩ W_j is already a conflict, so j does not run this round.
  - A cell that j finds at check time but did not mark fails the check. This is
    conservative: j waits for a later round.
- **Marks and token.** A mark is the round token in the high bits and the key in the low
  bits. The token is one global counter that decreases by one every round, across phases
  and MCS. Fresh marks are then always smaller than stale marks, so the atomic min needs no
  reset launch. When the counter reaches 0, one `fill!` resets both arrays. A token that
  restarted each phase would be unsound: stale small tokens would win the atomic min.
- **Mark width.** Marks are 64-bit (32-bit token, 32-bit key) where the backend has 64-bit
  atomics (CPU, ROCm, CUDA). They allow up to 2^32 items per phase and take 2 × cell
  capacity × 8 B. On Metal they are 32-bit, with token width
  t = 32 − ceil(log2(items per phase)) and a `fill!` every 2^t − 1 rounds. `init` throws a
  typed error only when neither fits.
- **Draws.** Attempts draw by (block, phase number, attempt), never by round or position
  (`draw(key, mcs, blk, STREAM_BLOCK, lid)`, `checkerboard.jl:154`, with `_block_lid` at
  `checkerboard.jl:129`). An item runs once per phase, so no draw is used twice. Today's
  draws already have this form.
- **Classification is order-free.** Which items run in which round does not depend on the
  order of the atomic mins. A host brute-force classification therefore equals the kernel's.

### 5.5 The CPU form (RL1)

D-343 makes the CPU checkerboard one path with no cost threshold. Every phase runs as
priority rounds, for every model. The host loop runs mark and check-and-run launches until
the remaining-item count is 0. On the CPU that count is a host read, so it costs no sync.

RL1 removes these parts of today's code:
- `_phase_conflict!` and its claim stamps (`checkerboard.jl:385-436`): the mark launch
  replaces the serial host scan;
- the inline branch of `checkerboard_mcs!` (`checkerboard.jl:592-600`), which runs a
  conflict phase in block order;
- `cache.inline` as a path choice (`checkerboard.jl:305`, `456-463`). `threads` keeps one
  role: how many tasks a launch uses. `threads = false`, one Julia thread and a threaded
  ensemble run the same rounds in one task. The result is the same (5.3).

**Interaction with W0.2.** W0.2 lands first. It removes `inline_max_blocks`
(`checkerboard.jl:446`, `482`; `algorithms.jl:250`) and makes every coloring phase defer
whole-cell copies to `serial_pass!`. It keeps in-place decisions (`Val(true)`) for
shared-cell phases, which still run inline. RL1 then removes that inline branch. Every
phase runs its items with `Val(false)` in the round kernel and defers whole-cell copies to
`serial_pass!` after the last round, on the CPU and the device alike.

A round could decide whole-cell searches in place on the CPU. Concurrent items search
disjoint cells, so the search would be protected. But each concurrent search needs its own
stack (`FloodScratch`, `lib/CorePotts/src/pieces.jl:171-192`, holds one), and a device
work item cannot hold a stack of lattice size. One path therefore keeps the deferral on both
backends.

**Serial-pass order.** Deferred copies are listed by atomic increments (`_push_serial!`),
so the list order depends on timing in a threaded launch. The result still does not, for
two reasons. The copies of one item keep their order, because one work item pushes them in
program order. Copies of different items in one round commute, because neither item writes
a cell that the other reads or writes. Copies of conflicting items come from different rounds, which are
separate launches, so they are listed in key order. Tier 0 checks this with a thread-count
test (5.11).

**Cost.** No CPU measurement of the round form exists. The following is an estimate from
reading the code.
- A phase with no conflict needs one round, which is 2 launches where today has 1. The box
  scan runs twice, in parallel; today it runs once, on one thread.
- A phase with conflicts runs today inline, on one thread. Under rounds it runs in
  parallel, at 2 launches per round. Whether that is faster depends on the round count and
  the KernelAbstractions launch cost on the CPU. Neither is measured.
- The 2026-11-22 probe (`~/lpwork/d332-review/review.md`; 2D Voronoi tiling, 256²,
  `parts = 8`, `need = 2`, one seed) gave 19 to 46 rounds at `region = 1` for R over
  contact neighbors. Same-cell conflicts alone give a smaller conflict graph, so fewer
  rounds are expected. This is an inference, not a measurement.

RL1 measures the round counts on the reference models and reports them with the A/B.

### 5.6 The device form (RL2) and D-332 Q3

The device runs the same rounds kernels. The open question (D-332 Q3) is how the host
learns that a phase has no remaining items, because a device read-back is a sync.

- **Form A, read-back loop.** The host reads the remaining count every r rounds. At 64
  phases and 3 rounds this is about 400 launches per MCS (64 × 3 × 2 = 384, plus serial
  passes and the re-centering). It needs at least 64 syncs per MCS. These counts are D-332's
  estimates, not measurements.
- **Form B, round budget.** The host enqueues B rounds per phase with no read-back. A launch
  with no remaining items returns at once. The host reads one count per MCS to adapt B.

D-332 does not say what Form B does with items left after B rounds. This restatement adds
a **key-order tail**, one more launch per phase. One work item runs the remaining items one
at a time in key order. It walks the keys 0, 1, … and finds each item through the inverse
of the key mix. When no item remains, the tail returns at once.

The tail keeps the result of Form B equal, path by path, to that of Form A. In both forms
every conflicting pair runs in key order, and nothing else affects the result. B then
changes only the cost, never the result. B is set from the largest round count of the
previous MCS, so no constant is tuned. This needs a user ruling under the one-path rule
(5.14, RL-Q5).

The following cost is an estimate by arithmetic from measured launch costs. The host floor
of an empty launch is about 1.8 µs on ROCm. A sweep launch takes 1.8-2.6 µs on
KernelAbstractions 0.10 (`docs/design/ROADMAP.md`, Waves 4 and 5 and the
KernelAbstractions 0.10 row). At about 400 launches per MCS, launches alone take about
0.7-1.0 ms of host time per MCS. Today's device sweep launches 64 phase kernels per MCS at
the default `parts`, plus the serial passes and the re-centering. The sync cost of Form A
is not measured.

Until RL2 lands, the device keeps today's lockless path (D-271). Angle terms stay refused on
a device, and the D-330 drive reads stay live and unprotected there. The `CheckerboardCPM`
docstring says so.

### 5.7 Running sums

Every shared cell quantity that a copy-time term reads is a running sum that a commit only
adds to. Derived values (centroid, axis, angle) are computed on read from the sums, and
nothing derived is stored. This is the existing tracker design. RL1 adds no new running sum.

| Running sum | Type | Commit |
|---|---|---|
| volume | Int32 | `commit_volume!`, atomic (`lib/CorePotts/src/model.jl:556-560`) |
| surface | per tracker | `commit_surface!`, atomic, `old` and `new` only (`model.jl:721-726`) |
| first and second moments Σx, Σx², Σxy, … | Int64, relative to the cell's anchor (`geometry.jl:128-129`) | atomic adds under `lockless` (`geometry.jl:225-265`); anchors re-center once per MCS (`recenter_kernel!`, `checkerboard.jl:275-280`) |
| contact counts by kind mask | Int32 | `commit_contact_count!`, atomic, third cells included (`contact_counts.jl:136-160`) |
| cluster volume and surface | per tracker | `commit_cluster_volume!`, atomic, at the root (`compartments.jl:233-238`) |
| numeric `@on_copy` columns | the column's type | `oncopy_cell!` adds `v − pre` atomically under `lockless` (`model.jl:526-534`) |
| per-pair contact counts | Int32 | RL3 (5.9) |

Under `:exact` no two concurrent items write one cell, so the adds would not need to be
atomic. They stay atomic, from one KernelAbstractions and Atomix source, because the serial
pass and the device path before RL2 share the commit code. RL1 audits that every column a
copy-time term reads of another cell appears in this table. The covariance for the moment
tensor (Zajac, W5.3) is formed in integers before the conversion to float, as D-332 states.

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
`_ref_centroid_axis` and `_separation_axis` (`src/lower.jl:546-557`), `link_frame` and
`link_at` (`relationships.jl:471-534`), `angle_at` (`chains.jl:286`) and the cluster reads
(`src/codegen.jl:122-134`). Reads of `old` and `new` stay plain loads. A model without
extra read sets has no accessor call, so its generated code does not change. An A/B against
the parent commit shows it, as D-332 requires.

`CheckerboardCPM` gets no `reads` keyword in RL1, and the accessor has no policy type
parameter. Both come with the first deferred policy, if one is built (RL-Q1).

### 5.9 Per-pair contact store (RL3)

Contact read sets, `neighbors(c)` and `contact(c, n)` need each cell's neighbor list. Today
only per-cell counts by kind mask exist (`lib/CorePotts/src/contact_counts.jl`). RL3 builds
the store; RL1 does not need it.

- Each cell has a fixed maximum degree of (neighbor id, contact count) slots. Overflow sets
  the status word, which raises a typed error at the next sync.
- A commit adds the count changes for the target's neighbor cells, which are in W. Counts
  change by atomic add.
- A slot is found or inserted in a fixed probe order. The writer scans for its neighbor's
  id and, at an empty slot, tries a compare-and-swap of the id. After a failed
  compare-and-swap it compares the winner's id with its own: if equal it uses that slot,
  else it probes on. Without this check two lockless writers would insert duplicate slots.
- A slot whose count reaches 0 keeps its id until a compaction between sweeps, so slot
  reuse never races with an insert.
- The store is allocated only for models whose terms read contact neighbors.

### 5.10 `skip_interior` and the Hastings ratio (D-332 Q5)

`skip_interior` exists only on `SequentialCPM` (`algorithms.jl:294-295`), and the one-path
rulings keep it as a feature. Its `BoundaryCache` keeps the boundary set B and its size n
exactly after every copy (`lib/CorePotts/src/boundary_site.jl:13-37`). The checkerboard
has no `skip_interior`, so no checkerboard copy reads a global boundary count.

The read layer cannot protect a global count. Every copy may write it, and the rule of 5.2
refuses a copy-time read of model-level state that copies write. So a Hastings law whose
targets are uniform over B can run only on `SequentialCPM`. There the forward probability
has the factor 1/n and the reverse 1/n′. The ratio gains n/n′, and n′ − n follows from the
sites whose `unlike` count the copy changes, which lie in the footprint. On the
checkerboard the law draws targets uniform over all sites, and the D-332 ratio
(n_a/u′)/(n_b/u) holds unchanged (section 6). W0.4 settles Q5 when it builds the law
(RL-Q8).

### 5.11 Checks RL1 must pass

The tiers are those of section 7. RL1 must pass the following.

**Tier 0, at every gate (seconds):**
- **Per-copy exactness.** A brute-force ΔH at commit equals the committed ΔH on threaded
  checkerboard runs, not only inline ones. Trackers equal recounts, and conservation holds.
- **Key order.** A test-only executor runs each phase's items one at a time in key order.
  The round kernel gives an identical state and identical ΔH sums. This executor lives in
  the tests; it is not a second production path.
- **Order invariance.** Running the items of each round inline in block order, in reverse
  and in K random orders gives identical states. The fixture lays a link, a chain, a drive
  referent and a cluster across a block seam, so two items read each other's cells. With
  `reads` disabled the states differ deterministically. This is the negative control.
- **Classification.** A host brute-force computation of W, R and the per-round selection
  equals the kernel's, exactly.
- **Thread count.** One run with 1 and with 4 threads gives equal states, bit for bit.
  The fixtures include float columns and deferred copies (W0.2's L = 190 `Global()` case).
- **Read coverage.** The accessor's log (5.8) holds only cells of W ∪ R.

**Tier 1, at every gate (seconds to minutes):** the exact finite-time oracle
(`lib/CorePotts/test/oracle_core.jl`) follows the key order instead of block order
(`oracle_core.jl:101-106` models block order today). It is extended to the terms that RL1
makes exact on the checkerboard: link energies, angle terms, D-330 drive reads and cluster
terms. Each term needs an independent oracle implementation. The oracle needs the exact law
of the key order on tiny block counts (RL-Q4).

**Tier 2, once, with the A/B (about 1 core-hour per mechanism, the D-332 estimate):** the
kinetics harness (`benchmark/kinetics.jl`, `research/checkerboard-kinetics.md` §3-§4). It
runs a minimal case per mechanism: the angle term, a D-330 drive read and a link energy.
The margins are those of `checkerboard-kinetics.md` §4 (5 % kinetic, 2 % static). Also,
|parallel − sequential| must be at most 20 % of the term's own effect, measured as
`SequentialCPM` with and without the term. A negative control with a known bias (the term
read many phases stale) must fail. The scheduler change for models without extra read sets
also needs tier 2 (RL-Q6).

Each model with extra read sets gets its `region` from a measured sweep of round count ×
launch cost against kinetics. Tier 2 runs at that region, and the model's docs record it.
Models without extra read sets keep today's default region.

### 5.12 What changes in CPU results

D-343 accepts that `:exact` changes CPU results. This is what changes.

- **Phases with a shared cell.** Today they run inline in block order. Under `:exact`
  conflicting items run in key order. Every run that has such a phase gets a different
  trajectory from the same seed. Today's 2D default layout ran every phase inline for
  10 × 10 cells and none for 5 × 5 cells (`algorithms.jl:197-199`).
- **Phases with no shared cell and no extra read sets.** One round runs every item. The
  state is the same as today's, path by path, apart from the W0.2 change to deferred copies.
- **Models with extra read sets.** Items that read each other's cells no longer run together,
  so their ΔH becomes exact. This covers link energies, D-330 drive reads and cluster terms.
- **Angle terms.** They run on the CPU checkerboard. RL1 lifts D-329's refusal on the CPU
  (`src/problem.jl:39-52`) and keeps it on a device until RL2.
- **Float columns.** They no longer differ in their last bits with the thread count (5.3).

The fixed block order of today's inline phases may bias motion along the block axes, like
a typewriter sweep. The key order removes that possible bias. This is an inference from the
design, not a measured effect.

Docs to update in RL1: the `CheckerboardCPM` docstring (`algorithms.jl:166-242`), the
header of `checkerboard.jl` (lines 32-56), the `TrackEnergyChange` docstring
(`model.jl:370-382`) and `docs/src/manual/algorithms.md`.

### 5.13 Deferred policies: `:snapshot` and `:live`

D-343 defers both. Each is built only when a measurement needs it. D-332 holds their
designs.
- `:snapshot` copies the read state at the start of each phase, with a lag of one phase.
- `:live` makes live reads consistent with a per-cell version word. The word packs an epoch
  and an in-flight writer count, and needs a device-wide fence.

Neither is exact. Either may enter a model only after its tier 2 passes, with its measured
ratios in the model's deviation table. The per-MCS lagged director stays a model change,
not a read policy.

### 5.14 Open questions

Each question has a recommended answer.

- **RL-Q1. A `reads` keyword in RL1?** Recommended: no. `CheckerboardCPM` always runs
  `:exact`, and the accessor has no policy type parameter. Reason: with one policy a
  keyword has one legal value, which the one-path ruling of 2026-11-23 argues against.
  Add the keyword and the parameter with the first deferred policy.
- **RL-Q2. Cluster roots in W.** D-332 lists cluster roots only as reads, but
  `commit_cluster_volume!` writes them. Recommended: put the roots in W for models that read
  cluster aggregates at copy time. Record it as an amendment of D-332. A model whose
  copies only add integers to the root's sums does not need the root in W, because integer
  adds commute. Fortuna, for example, uses clusters only in `@convert` and its observables.
- **RL-Q3. R from the whole box or from the copy zone?** D-332 builds R from every cell of
  the box. A copy's `old` and `new` own sites in the sub-region or within the proposal
  radius of it, a smaller zone. Sites in that zone outside the sub-region do not change
  during the phase, so R from the copy zone is sound and smaller. Recommended: build the
  D-332 box form in RL1. Switch to the copy zone only if the measured round counts of the
  Starruß minimal case make the rounds a cost.
- **RL-Q4. The order law in tier 1.** The keyed mix gives a pseudo-random order, not a
  uniform one over all n! orders. An exact oracle needs the law that the implemented mix
  induces. Recommended: derive the per-phase mix from one 32-bit seed. Tier 1 then
  tabulates the law by enumerating all 2^32 seeds once per test session for the oracle's
  block counts (n ≤ 4, so at most 24 orders). The time of that enumeration is not measured.
  If it is too slow, a tier 0 frequency test of the orders replaces it, and the oracle
  assumes the uniform law.
- **RL-Q5. The device form (D-332 Q3).** Recommended: build Form B with the key-order tail
  (5.6), with B set from the previous MCS's largest round count. Measure it against Form A
  in the RL2 A/B. Both give the same results, so the choice is by cost. Ruling needed: does
  B count as a tuned cutoff under the one-path rule? Recommended answer: no, because B
  never changes a result and no constant is tuned.
- **RL-Q6. Tier 2 scope for the scheduler change.** Recommended: count the phases with at
  least one conflict in a new statistic. Rerun the harness cases of
  `checkerboard-kinetics.md` whose runs have such phases. A case without them and without
  extra read sets gives the same trajectories as the parent commit (5.12). One equality run against the parent commit confirms it; it
  is a one-time check, not a pin (D-275).
- **RL-Q7. The device between RL1 and RL2.** Recommended: keep today's lockless device
  path and the angle-term refusal on devices. The docstring states that D-330 drive reads
  are unprotected on devices until RL2.
- **RL-Q8. Hastings with `skip_interior` (D-332 Q5).** Recommended: the boundary-uniform
  law runs only on `SequentialCPM`, with the exact factor n/n′ from `BoundaryCache`. The
  checkerboard uses the all-sites law and the D-332 ratio. W0.4 confirms it when it builds
  the law.

## 6. Per-mechanism parallel forms

All forms below run on the one model path. "Exact" means exact under `SequentialCPM` and
under `:exact`.

| Mechanism | Models | Parallel form | Exact? |
|---|---|---|---|
| Lifecycle rules | Bauer 2007 and 2009, Jiang 2005, FBCA, Jafari Nivlouei, Dal-Castel | between sweeps, the one planner (section 3) | exact |
| Per-cell operators, uptake | FBCA; Bauer per-cell uptake if chosen | between sweeps, one item or workgroup per cell (section 4) | exact |
| Proposal laws: `UnlikeNeighbor`, Hastings acceptance, `attempts = k` | Bauer 2007, FBCA | local reads; the Hastings ratio below | exact |
| Neighbor loops `neighbors(c)`, `contact(c, n)` | Zajac observables (W5.3); not Jafari Nivlouei, whose contact fractions are count trackers read before the sweep (D-346) | the per-pair contact store (5.9); read sets over contact neighbors for any copy-time use | exact |
| Lags and windowed means on cell variables | Dal-Castel | between sweeps | exact |
| Small folds (`argmax`, `var`), division plane by draw | Bauer 2007, FBCA, Dal-Castel | between sweeps | exact |
| Ordered chains: angle terms and propulsion | Starruß | read sets over `prev`, `next` and their `prev` and `next` (two links from each changed cell, from the six pivots of D-329) | exact under `:exact` |
| Moment tensor in energies, contact geometry per pair | Zajac | moments from running sums; contact energy re-evaluated over the boundary links of both cells (see below); read sets over both cells and their contact neighbors | exact under `:exact` |
| Copy-time writes to neighbor sites | FBCA 08b | `region` widened by the write radius, so writes of two items never overlap and need no atomics | exact; conservation exact |
| Random-order operators with write-back | FBCA 08b | see below | exact |
| Layouts, analysis helpers | Bauer 2007 and 2009, Starruß, FBCA | setup and post-processing | not affected |

**Hastings ratio.** The site-then-unlike-neighbor law picks the target t uniformly over all
sites and the source uniformly over the unlike neighbors of t. Let t belong to a, the copy
give t to b, u(t) and u′(t) be the unlike-neighbor counts before and after, and n_a(t) and
n_b(t) the numbers of neighbors of t that a and b own. The forward probability is
∝ n_b(t)/u(t), the reverse ∝ n_a(t)/u′(t), and the ratio is (n_a/u′)/(n_b/u). Everything
lies within the footprint. A target with u(t) = 0 is rejected. Targets uniform over boundary
sites (`skip_interior`) would add a global normalizer; see 5.10 and RL-Q8.

**Random-order operators.** The paper solves each cell's FBA in a random order and writes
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

**Zajac contact cost.** The spec's working inference (12 spec, P-Z9) averages r sin θ over
the links of each cell pair. Because of the absolute value in r sin θ, that average must
be recomputed link by link when a cell's axis turns. The default exact ΔH therefore costs
O(boundary links of the two cells), which needs a boundary list kept on every copy or a
whole-cell traversal. An alternative takes r sin θ at the mean contact point of each pair.
Per-pair link counts and summed positions then give O(1) per pair, and the ΔH costs
O(contact neighbors of the two cells). That alternative changes the model, so it is used
only if the authors confirm it (question Q-Z6). Both costs are exact. The builder defines
the axis of a near-isotropic cell and checks the Float32 conditioning of the eigenvectors
(D-065 Q10).

## 7. Kinetic checks in tiers

| Tier | Check | Cost | When |
|---|---|---|---|
| 0 | per-copy exactness on both algorithms: brute-force ΔH at commit on `SequentialCPM` and on checkerboard phases (threaded under `:exact`), trackers equal recounts, conservation. Key order and order invariance (below), with the read sets disabled as the negative control. Thread-count equality. One device run | seconds | every gate |
| 1 | the exact finite-time oracle extended to each new copy-time term, for both algorithms, on a tiny lattice; it follows the key order of conflicting items | seconds to minutes | every gate |
| 2 | the kinetics harness on a minimal case per mechanism (the smallest lattice where the term matters), at the region the model uses; seeds start at 8 and are added until the positive control resolves (half-width at most half the margin), up to a cap; the margins below | about 1 core-hour per mechanism | once, when `:exact` lands on a backend, with an A/B |
| 3 | full-model kinetics | full-run cost | only for checkerboard claims in the paper |

The list that RL1 must pass is in 5.11.

- **Tier 0 order invariance.** A test hook runs the items of each round inline on the CPU in
  block order, in reverse, and in K random orders. The states and the ΔH sums must be
  identical; `:exact` makes them so, because draws are keyed by block. The fixture lays a
  chain or a contact pair across a block seam, so two items read each other's cells. With
  the read sets disabled the states differ deterministically. A threaded race test alone
  can pass by luck, because conflicting neighbors mostly sit in one thread's slab.
- **Tier 0 classification.** A host brute-force computation of W, R and the per-round
  selection must equal the kernel's, exactly, on the CPU and on a device.
- **Tier 1.** The oracle models the key order of conflicting items, which is cheap on tiny
  lattices (a few blocks give a few orders). It then tests the order law (RL-Q4). It is weak
  for terms over several cells: angle terms need at least 3 cells, the state space is
  (cells + 1)^sites, and moments of 2- and 3-site cells are degenerate. Tier 0 and tier 2
  carry those terms.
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

- Only `SequentialCPM` and `CheckerboardCPM` under `:exact` are called exact. `:exact` is
  called exact in docs and in the paper only after its tier 2 passes on a minimal case.
- The guarantees and their limits are in 5.3. "Exact" means every committed ΔH is exact and
  a phase equals a run of its items in key order, apart from the deferred whole-cell copies.
  The checkerboard kinetics still differ from `SequentialCPM`, and tier 2 measures them.
- On the CPU, `:exact` applies from RL1. On a device it applies from RL2. Until then the
  device keeps the lockless path of D-271, which is inexact for cells wider than the spacing
  and for every read outside the box.

## 9. Build order

1. The one lifecycle planner (section 3). Layouts and analysis helpers alongside.
2. Lags and small folds, when a model needs them.
3. The 14c chemotaxis variant.
4. The read layer, after W0.2: RL1 (read sets, the accessor, CPU `:exact` for every model,
   tiers 0-2, an A/B), then RL2 (device `:exact`, D-332 Q3) and RL3 (the per-pair contact
   store). D-329's refusal is lifted on the CPU by RL1 and on a device by RL2.

## 10. Open questions

- **Q1.** May the device check `@terminate` every k MCS (a stated keyword), or must the
  stop be exact to the MCS? Exact means one read-back per MCS on a device.
- **Q2.** Is FBA on the host acceptable for device FBCA runs (one read and one write per
  MCS)?
- **Q3.** The device form of `:exact`. It is decided by measurement at RL2 (D-343). The
  candidates and a recommendation are in 5.6 and RL-Q5.
- **Read layer.** RL-Q1 to RL-Q8 are in 5.14, each with a recommended answer.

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

Settled when the model is built, from its paper:
- **Q5.** Hastings acceptance with `skip_interior`. A recommendation is in 5.10 and RL-Q8;
  W0.4 settles it.
