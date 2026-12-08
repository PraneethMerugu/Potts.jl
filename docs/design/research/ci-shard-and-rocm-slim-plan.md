# CPU suites on GitHub-hosted runners, and a slimmer ROCm GPU group: plan

Status: Phases 0 and 1 merged in #168, Phase 4 in #170; Phases 2 and 3 implemented in CI
PR 3 (branch `feat/ci-phase2-3-cpu-cutover`, 2026-12-08), not merged. §8 records the Phase 1
measurements, the changes against this plan, and the draft decision entry. The proposal text
below is from 2026-12-04 and builds on PR #165 (D-375: `GPU_corepde` and `GPU_potts` groups,
the `GPU-CorePDE` and `GPU-Potts` gate lanes, `rocm_check_set`).

Evidence labels used below:

- **[M]** measured: a log or a run is cited.
- **[V]** verified by reading the source at the cited line.
- **[I]** inference: it needs a measurement or a code check before anyone relies on it.

Main sources: the PR #165 gate logs (`/tmp/gate-feat-i162-ci-load-balance/`, 2026-12-04), CI
run 47423992476 (job 145359609403), PR Fast Checks runs 47414607554 and 47394521254, `gh cache
list`, and two read-only audits of the device test files (their claims were spot-checked; see
§3).

## 0. Summary

1. **The CPU suites fit on `ubuntu-latest` as 17 jobs.** At 2 to 3 workers per job they need
   about 25 to 35 min each, once the depot cache is warm [I]. Peak memory per job stays under
   about 12 GB if Potts and LatticePDE use 2 workers [I, from M].
2. **The warm depot cache is the precondition, and today it never hits.** All 21 caches (10.37
   GB, at the 10 GB limit) belong to PR refs. No ubuntu job runs on `main`, so no PR can restore
   a cache, and `qa-fast` spends 24 to 25 of its 30 min precompiling [M]. Fixing this helps
   every PR, before any sharding.
3. **`main` has been red four runs in a row, because `--check-bounds=yes` runs only after
   merge** [M]. Moving CPU work to GitHub makes it cheap to run the check-bounds lanes before
   merge for the packages they cover.
4. **The timing-budget warnings in `parallel.sh` never fire in CI.** CI always sets
   `POTTS_CI_COVERAGE=1`, and the warning prints only without coverage [V].
5. **The largest ROCm win is to stop running PottsModels host items on the device lane.**
   `test/gpu_acceptance_tests.jl` runs 17 whole acceptance files, host items included. It costs
   about 1529 s of the 2887 item-seconds of `GPU_potts` [M]. Filtering it to device items saves
   an estimated 8 to 12 min [I].
6. **On the device, cost follows distinct kernel shapes, not case counts.** Device items run in
   one process and share a kernel cache [V]. Cuts that remove kernel shapes (types, `Val{M}`,
   hooks, lattice geometry) save time. Cuts that remove rounds or shrink lattices do not.
7. **The audits found one device test that never runs on a device:**
   `lib/LatticePDE/test/precond_tests.jl:143` [M, V]. They also found unused or log-only
   device work in five items (see §3.4).

## 1. Current state

### 1.1 Where each test runs today

| Stage | Where | What runs | Source |
|---|---|---|---|
| PR, every push | `ubuntu-latest` (`pr-fast.yml`) | Runic; test-runner items plus `CorePotts_qa`; docs build | `.github/workflows/pr-fast.yml:23-78` |
| PR, `needs-gate` | `rocm-pc`, Hub Haiku agent | `gate.sh` lanes `Libs\|Potts` (+`PottsModels`), 45 min cap; `benchmark/gate.jl cpu` when `src/` or `lib/CorePotts/src/` changed | `.paseo/triggers/github-pr-gate.yml:60-74` |
| PR, `needs-gpu-gate` | `rocm-pc`, Kaimon targeted `run_tests` | per touched package; `benchmark/gate.jl rocm` | `.paseo/triggers/github-pr-gate-gpu.yml` |
| PR, `needs-review` | `rocm-pc`, Kaimon | `Potts_qa`, CorePotts `qa`; swaps back to `needs-gate` if no `<!-- paseo-gate-cpu -->` comment for HEAD | `.paseo/triggers/github-pr-review.yml:62-72` |
| Push to `main` | `rocm-pc` (`ci.yml`) | all CPU suites with coverage, `GROUP=GPU`, benchmark tooling tests, LatticeFields and CorePotts under `--check-bounds=yes`, lock save | `.github/workflows/ci.yml:56-121` |
| Weekly / nightly | `rocm-pc` | Potts under check-bounds; determinism; Julia 1.12 compat; docs on push | `check-bounds-weekly.yml`, `determinism-nightly.yml`, `compat-1.12.yml`, `docs.yml` |

Every CPU suite therefore runs twice on `rocm-pc` per merged PR: once in the gate, once in
`ci.yml`. Both compete with GPU runs and A/Bs for the same machine.

### 1.2 Measured wall times and item-seconds

PR #165 gate, 2026-12-04, all lanes concurrent in `potts-gates.slice` [M]:

| Lane | Wall | Sum of item seconds | Items | Peak worker maxrss | Peak scope mem |
|---|---|---|---|---|---|
| GPU-Potts | 48:21 | 2887 | 77 | 28.8 % | 33.3 % |
| Potts | 44:01 | 9003 | 640 | 14.2 % | 36.6 % |
| GPU-CorePDE | 39:46 | 2340 | 73 | 28.7 % | 29.5 % |
| LatticePDE | 26:52 | 4307 | 343 | 12.8 % | 31.0 % |
| CorePotts | 24:06 | 4088 | 156 | 7.2 % | 18.6 % |
| PottsModels 1/3, 2/3, 3/3 | 21:53, 20:27, 17:54 | 1667, 1593, 1260 | | 8.8, 12.2, 18.7 % | 9.0, 11.9, 17.4 % |
| LatticeFields | 5:27 | 853 | | 5.5 % | 13.0 % |
| MakiePotts | 3:20 | 302 | | 6.5 % | 12.2 % |
| Multithreaded | 1:22 | | | 4.6 % | 3.4 % |

The percentages are ReTestItems' `maxrss` and `mem` columns. The denominator is most likely the
lane's 40G scope, since Julia's `Sys.total_memory` reads the cgroup limit [I]. On that reading,
the largest Potts worker peaked at about 5.7 GB and the Potts lane at about 14.6 GB in total.

Post-merge CI run 47423992476 (coverage on) [M]:

- Parallel step: 76:50.
- Lanes: PottsModels 18:37, 19:05 and 16:43; GPU 63:21; Potts 43:36.
- The serial chain took 76:50 in total: LatticeFields 6:28, LatticePDE 36:38, CorePotts 28:44,
  MakiePotts 2:48, Multithreaded 2:12.
- The job took about 100 min, then failed at CorePotts `--check-bounds=yes`. There were 40
  errors in `convert_pipeline_tests.jl:497-824`, `site_walk_tests.jl:1517/1525/1570` and
  `lifecycle_tests.jl:180`. The fix is PR #166, which is in `needs-gpu-gate`.
- The lock step (D-272) was skipped, so `~/potts-ci/Manifest.toml` is stale.
- Coverage: Potts 94.3 %, CorePotts 97.9 %, LatticeFields 95.3 %, LatticePDE 97.7 %,
  MakiePotts 96.5 %.

### 1.3 What `ubuntu-latest` costs today

PR Fast Checks, `qa-fast` job 145326869658 [M]:

- Total time: about 30 min.
- "Instantiate workspace and precompile": 24 to 25 min. Of that, 357 packages took 1460 s.
- Test runner items: about 40 s. CorePotts QA: about 2 min 15 s.
- Cache save: 1.5 to 2 min. Cache restore: 0 s (no hit).
- The docs job takes 36 to 38 min for the same reason.

Slowest cold precompiles on the runner [M]:

| Package | s | Package | s |
|---|---|---|---|
| Potts | 294 | PottsModels | 142 |
| SymbolicUtils | 252 | AMDGPU | 137 |
| LatticePDE | 185 | NonlinearSolveFirstOrder | 127 |
| JET | 150 | ModelingToolkitBase | 127 |
| Potts → PottsAMDGPUExt | 143 | PottsModels → PottsModelsAMDGPUExt | 90 |
| GPUCompiler | 87 | Metal | 56 |
| CorePotts | 53 | | |

**AMDGPU, Metal, GPUCompiler and both AMDGPU extensions are wasted work on a CPU runner.** The
test fixtures load no GPU package when `POTTS_GPU` is empty (`test/shared/devices.jl:6-7`) [V].
They compile only because `Pkg.precompile()` builds every extension whose trigger is in the
environment.

The same work on `rocm-pc`, warm, took 74 s for the AMDGPU extensions and PottsModels
(`precompile.log`) [M].

**Cache state** (`gh cache list`, 2026-12-04) [M]:

- 21 entries, all keyed `julia-cache;workflow=PR Fast Checks;job=qa-fast;...;run_id=...` or
  similar.
- 640 to 830 MB each, 10.37 GB in total, so entries are evicted as fast as they are made.
- A cache made on a PR ref is visible only to that PR. A cache made on `main` would be visible
  to every PR, but no ubuntu job runs on `main`.

**Runner speed** [I]:

- `ubuntu-latest` has 4 vCPUs, which are likely 2 physical cores with SMT.
- CorePotts QA took about 135 s there against 76 item-seconds in the contended gate. This
  suggests a factor of about 1.5 to 1.8 per core against `rocm-pc`.
- This plan uses 1.8 as the planning factor until Phase 1 measures it.

### 1.4 Findings that shape the plan

| # | Finding | Evidence |
|---|---|---|
| F1 | `--check-bounds=yes` runs only post-merge, so #152's out-of-bounds reads reached `main` and turned it red for four runs. | [M] CI run 47423992476; `ci.yml:104-118` |
| F2 | Budget warnings are dead code in CI: `report_budget` prints only when `POTTS_CI_COVERAGE=0`, and `ci.yml:90` always sets it to 1. | [V] `.github/ci/parallel.sh:60-68` |
| F3 | `pr-fast.yml` resolves afresh (`Pkg.resolve()` without the lock, `:55`, `:76`), so a new upstream release can fail PR checks while `main` stays pinned (D-272). | [V] |
| F4 | PR caches are never restored by another PR, and nothing seeds a `main` cache. | [M] `gh cache list` |
| F5 | `precond_tests.jl:143` ("FBDF matrix-free on the device with LatticeMultigrid") is tagged `:device` but not `:gpu_only`, so it is outside LatticePDE `[gpu]` (`tags = ["gpu_only"]`). In the CPU group its body is behind `POTTS_GPU == "rocm"` and runs nothing: 0.1 s in the gate. It has never run on a device in CI or the gate. | [M] `LatticePDE.log:153`; [V] `precond_tests.jl:143-149`, `lib/LatticePDE/test/test_groups.toml` |
| F6 | `ci_busy` counts runs of the workflow named `CI` (`tools/pc/ci-busy.sh:12-16`). If ubuntu jobs were added to `ci.yml`, gates would wait for cloud-only work. | [V] |
| F7 | `pr-auto-merge.yml` re-evaluates only on `workflow_run` of "PR Fast Checks" and "Code stats" (`:6-11`). It already blocks on any pending or failed check run (`:82-95`). | [V] |

## 2. Part 1: CPU suites on `ubuntu-latest`

### 2.1 Constraints

- **Hardware:** 4 vCPU, 16 GB RAM, about 14 GB of free disk [I: disk should be checked once,
  since AMDGPU and Metal artifacts are large].
- **Concurrency:** 20 concurrent jobs per account on the Free plan. This counts every workflow,
  across all PRs and `main`.
- **Cost:** the repository is public (`gh repo view`: `PUBLIC`) [M], so standard runners are
  free. Fork PRs run with a read-only token and no secrets, which is safe for `pull_request`.
- **Memory headroom:** about 2 GB is reserved for the OS and runner, so a job should stay under
  about 13 GB. ReTestItems' `memory_threshold = 0.8` (`test/test_groups.toml`) recycles a
  worker above 80 % of `Sys.total_memory`, which is about 12.8 GB on the runner. It is a backstop
  against OOM, not a sizing tool.
- **Shard granularity:** shards are file-level [V]. `shards()` deals files longest-first using
  `shard_weights.toml` in the test directory. Without that file every file weighs the median,
  which is 1.0 when nothing is known (`test/runner/PottsTestRunner.jl:928-948`). The files of all
  item groups in a run are dealt together, so every file runs in exactly one shard. Within a
  shard, ReTestItems spreads items over the workers.
- **Weights exist only for PottsModels** (`lib/PottsModels/test/shard_weights.toml`, total
  3359 s).

### 2.2 Shard matrix

Sizing rule: per-shard wall ≈ (item-seconds × 1.8) / workers / shards, plus 3 to 5 min for
cache restore, load and warm precompile. Item-seconds come from §1.2. All estimates are [I]
until Phase 1 measures them.

| Job | `GROUP` | Shards (`POTTS_TEST_SHARD`) | `POTTS_TEST_WORKERS` | Julia flags | Est. wall per shard | Memory note |
|---|---|---|---|---|---|---|
| Potts | `Potts` | `1/5` … `5/5` | 2 | | 27 to 32 min | 2 × ≤ 5.7 GB + coordinator |
| LatticePDE | `LatticePDE` | `1/3` … `3/3` | 2 | | 22 to 27 min | 2 × ≤ 5.1 GB |
| CorePotts | `CorePotts`, `POTTS_TEST_QA=false` | `1/2`, `2/2` | 3 | | 20 to 25 min | 3 × ≤ 2.9 GB |
| PottsModels | `PottsModels` | `1/4` … `4/4` | 0 (package default) | `-t 4` | 25 to 30 min | 1 × ≤ 7.5 GB |
| LatticeFields | `LatticeFields` | `1/1` | 3 | | 9 to 13 min | small |
| MakiePotts | `MakiePotts` | `1/1` | 2 | | 5 to 8 min | small |
| Multithreaded | `Multithreaded` | `1/1` | 0 (group default) | `-t 4` | 4 to 6 min | small |
| **Total** | | **17 jobs** | | | | |

Notes:

- **Potts needs 5 shards because one shard holds both `fields_implicit_tests.jl` (840 s) and
  `qa_tests.jl` (629 s).** With the longest-first deal, 5 shards keep each shard near 1800
  item-seconds.
- **CorePotts:** `convert_pipeline_tests.jl` alone is 1312 item-seconds. With 3 workers it takes
  about 13 min, so it does not bound a 2-shard split. `CorePotts_qa` already runs in `qa-fast`.
- **PottsModels:** `workers = 0` is deliberate (`lib/PottsModels/test/test_groups.toml`), so the
  plan shards more instead of adding workers.
- **More shards repeat more compile.** Each shard's workers compile the shared code paths again,
  and items are 86 to 98 % compile. So 5 Potts shards cost more total CPU than 3 would. They are
  chosen for wall time, which is what the PR queue waits on.

**Post-merge adds three check-bounds jobs and coverage.**

- LatticeFields under `--check-bounds=yes`: 1 job. It took 9m53s on `rocm-pc` (`ci.yml:108`).
- CorePotts under `--check-bounds=yes` with `POTTS_CHECK_BOUNDS_LANE=true`: shards `1/2` and
  `2/2`.
- That makes 20 jobs in total. The coverage flag slows every job, so the post-merge matrix is
  expected to be slower than the PR matrix.

### 2.3 Runner and tooling changes Part 1 needs

1. **Root and library shard weights.** Add `test/shard_weights.toml`,
   `lib/CorePotts/test/shard_weights.toml` and `lib/LatticePDE/test/shard_weights.toml`. Fill
   them with per-file item-seconds from a gate log (top entries in Appendix A).
   - The current deal falls back to equal weights, which splits Potts badly: one heavy file
     outweighs ten light ones.
2. **A weights tool.** `tools/shard_weights.jl <lane.log>…` reads `START … at <file>` and
   `DONE … <secs> secs` lines and writes the `[seconds]` table. Refresh the weights by hand when
   a shard drifts more than about 25 % from the mean. Stale weights still produce a correct
   split, only a slower one.
3. **Selective precompile.** Replace `Pkg.precompile()` for the root `test` environment with
   `julia --project=test -e 'using Potts, PottsModels, CorePotts'`. Loading compiles only the
   packages and extensions whose triggers load, so AMDGPU, Metal and their extensions are
   skipped.
   - Saves about 233 s per job whenever Potts or PottsModels changes (the two AMDGPU
     extensions), and about 280 s more on a cold cache [I].
   - Verify at implementation that no item in a CPU group loads AMDGPU or Metal indirectly.
4. **No runner change is needed for sharding itself.** `POTTS_TEST_SHARD`, `POTTS_TEST_WORKERS`
   and `POTTS_TEST_QA` already exist (`test/runner/PottsTestRunner.jl:13-18`).
   `POTTS_TEST_PASSLOG` gives a per-testset pass list for the verification in §5.

### 2.4 Depot caching

Proposal: **one shared depot cache, written only by `main`, restored by every PR.**

- **Key:** `potts-depot-v1-<os>-<julia minor>-<hash of the lock Manifest>`. Restore keys:
  `potts-depot-v1-<os>-<julia minor>-`.
- **Writer:** one "cache warmer" job on `push` to `main`, and on a weekly schedule so the entry
  stays active. It instantiates from the lock, precompiles every test environment the matrix
  uses (selectively, per §2.3), and saves the cache.
- **PR jobs restore only.** Use `actions/cache/restore` directly, or `julia-actions/cache` if its
  inputs allow turning off the save. This must be checked at implementation, since v3's inputs
  were not verified here.
- **Cleanup:** delete PR-ref caches after merge, or never create them. This keeps the 10 GB
  budget for about two `main` depots.
- **Expected size:** about 2 to 4 GB with Makie and JET included [I]. Measure it in Phase 0.

What a warm cache cannot remove:

| Change in the PR | Packages recompiled | Approx. cost on the runner [M, from §1.3] |
|---|---|---|
| `lib/LatticeFields/src` | LatticeFields, LatticePDE, CorePotts, MakiePotts, Potts, PottsModels | about 11 to 13 min on the critical path |
| `lib/CorePotts/src` | CorePotts, MakiePotts, Potts, PottsModels | about 8 to 9 min |
| `src/` | Potts, PottsModels | about 7 min |
| `lib/LatticePDE/src` | LatticePDE, Potts, PottsModels | about 10 min |
| tests only | none | under 1 min |

Each of the 17 jobs pays this separately, in parallel. A `precompile` job that then shares its
`compiled/` directory as an artifact could pay it once. That costs an upload and a download of
about 1 GB, and it serializes the matrix behind the job. **Recommendation:** start without it,
and add it only if Phase 1 shows the duplicated precompile dominates wall time.

### 2.5 The dependency lock (D-272) once CPU work leaves `rocm-pc`

D-272 requires that the lock is saved only when every step of a run passed, and that every run
starts from the last green Manifest. With CPU on GitHub and GPU on `rocm-pc`, "every step" spans
two workflows.

Proposal:

1. **The source of truth moves from `~/potts-ci/Manifest.toml` to a GitHub cache entry**
   `potts-lock-<sha>`, made on `main` and readable by PRs. `~/potts-ci/Manifest.toml` stays as a
   mirror for the local users: `docs.yml`, `determinism-nightly.yml` and
   `check-bounds-weekly.yml` (`docs.yml:34`, `determinism-nightly.yml:31`,
   `check-bounds-weekly.yml:36`) [V].
2. **Both workflows resolve the same way.** They restore the newest `potts-lock-` entry, run
   `Pkg.resolve()`, and print `manifest_diff.jl`. The `rocm-pc` job may keep its local copy as a
   fallback when GitHub is unreachable.
3. **The `rocm-pc` CI job owns the save, as its last step.** It waits (up to a timeout) for the
   ubuntu CPU workflow run on the same SHA. It saves only if:
   - that run succeeded;
   - its own steps passed;
   - the two resolved Manifests are identical. The CPU run uploads its Manifest as an
     artifact, and the comparison uses `manifest_diff.jl`.

   It then writes `~/potts-ci/Manifest.toml` and saves `potts-lock-<sha>` with
   `actions/cache/save`.
4. **If the Manifests differ, nothing is saved,** and the step prints the diff. This can happen
   only when a Project changed and the registry moved between the two resolves. The next green
   run saves.
5. **Bootstrap:** seed `potts-lock-bootstrap` once from the current `~/potts-ci/Manifest.toml`.
   It is stale but green.
6. **PR jobs (`pr-fast.yml` and the new PR matrix) also restore `potts-lock-`.** This fixes F3.
7. **Unchanged:** `compat-1.12.yml` keeps its own `Manifest-1.12.toml` lock.

### 2.6 Coverage

Today, `parallel.sh` runs each suite with `--code-coverage=@$ROOT`. `coverage_summary.jl` then
merges `*.jl.cov` and `*.jl.<pid>.cov` per line within one tree, for the five packages it
reports (it excludes PottsModels and GPU) [V].

On GitHub, each post-merge job writes `.cov` files into its own checkout. The proposal:

1. Each job uploads `**/*.cov` under `src ext lib test` as artifact `cov-<job>-<shard>`.
2. A `coverage` job, which `needs` the whole matrix with `if: always()`, downloads every artifact
   into `cov/<artifact>/`.
3. `coverage_summary.jl` gains a `--roots cov/*` mode that sums per-line counts across roots
   before it applies the current rules. The file names would collide if the artifacts were
   unpacked into one tree.
4. The summary stays non-gating, as today (H4).
5. Coverage runs post-merge only. Pre-merge jobs run without coverage, which is faster.

**Acceptance:** for one SHA, the merged per-package percentages equal the `rocm-pc` summary to
within 0.2 points. They should match exactly when the same tests run [I]. A difference would
point to a dropped artifact or a merge bug.

### 2.7 Timing budgets and timing-sensitive tests

1. **Delete the dead budget code** in `parallel.sh` (F2), or replace it with per-job
   `timeout-minutes` (hard cap 60 min) and a job summary that lists the 10 slowest items.
   Absolute wall times on shared runners are noise. Speed regressions are the job of
   `benchmark/gate.jl` and the A/B lane (D-157, D-171, D-291), which stay on `rocm-pc`.
2. **The 4 `:timing` items are safe on GitHub.** They are
   `test/layouts_tests.jl:469`, `lib/CorePotts/test/corepotts_tests.jl:657` and two LatticePDE
   device items [V].
   - The two CPU ones assert deterministic quantities:
     - `@allocated(step!(integ)) == 0` and `stats.compile_time == 0` in CorePotts;
     - warning counts in layouts.
   - The runner already runs them alone, after the parallel items (`PottsTestRunner.jl:1027-1031`).
3. **Four untagged in-process ratio tests in PottsModels may flake on shared vCPUs** [V]:

   | File:line | Assertion |
   |---|---|
   | `lib/PottsModels/test/acceptance/integral_fold_hoist_tests.jl:249` | `minimum(ratios) <= 1.2` |
   | `…/boundary_site_proposal_tests.jl:1363` | `ratio >= SPEEDUP` (1.5) |
   | `…/scattered_mask_tests.jl:461` | `ratio <= 2.5` (the source notes about 9.8 at a5a2819) |
   | `…/openvt_table_s1_tests.jl:627` | `minimum(rs) <= 1.5` |

   - All four take a minimum over repetitions, which makes them robust to slowdowns but not to
     noise that affects one side only.
   - PottsModels already runs with `workers = 0`, so they run alone in their process.
   - **Proposal:** tag them `:timing`, to document them. Count their failures over the
     Phase 1 shadow runs. If any one flakes, run that item on `rocm-pc` in the GPU job, after
     the GPU groups. Do not loosen the threshold.
4. **Thread-dependent items need `-t 4`, and the Multithreaded job gets it.** These are
   `test/frames_threads_tests.jl`, `test/cell_sums_tests.jl` and
   `test/lifecycle_clusters_threads_tests.jl`. On 4 vCPUs the
   threads share 2 physical cores [I], so these tests check correctness, not scaling.

### 2.8 Affected-package filter

This ports the SciML idea: `sublibrary-project-tests.yml` selects a changed library plus its
transitive dependents. SciML's script cannot be used as it is, because our `test_groups.toml`
schema differs and our runner rejects unknown keys.

**Dependency closure** (from the root `Project.toml` `[sources]` and each library's `[deps]`)
[V]:

| Changed package | Jobs selected |
|---|---|
| LatticeFields | all CPU jobs |
| LatticePDE | LatticePDE, Potts, PottsModels, Multithreaded |
| CorePotts | CorePotts, MakiePotts, Potts, PottsModels, Multithreaded |
| MakiePotts | MakiePotts |
| Potts (`src/`, `ext/`) | Potts, PottsModels, Multithreaded |
| PottsModels | PottsModels |

**Path rules**, applied in order (first match per path; the union is taken over paths):

1. `docs/design/**`, `docs/agent-memory/**`, `*.md` outside `docs/src`, `.paseo/**`: nothing.
2. `test/runner/**`, `test/shared/**`, `test/test_groups.toml`, any `test_groups.toml`,
   `Project.toml` (root or any library), `.github/ci/**`, the CPU workflow files: **all** jobs.
3. `lib/<P>/src/**`, `lib/<P>/ext/**`: the closure of `<P>`.
4. `src/**`, `ext/**`: the closure of Potts.
5. `lib/<P>/test/**`: `<P>` only. Test changes do not propagate, as in SciML.
6. `test/**` (root): Potts and Multithreaded. If any `gpu_*`/`device_*` file changed, also add
   the `needs-gpu-gate` hint (unchanged rule).
7. `benchmark/**`: nothing on GitHub. Benchmark tests stay on `rocm-pc`.
8. Anything else: **all** jobs. This is the safe default.

**Implementation:** a Julia script, `.github/ci/affected.jl`, reads `git diff --name-only
<base>...HEAD`. It prints the matrix as JSON for `fromJSON` in the workflow. A `matrix` job
runs it in under 1 min, without the package depot.

**Post-merge runs ignore the filter** and run all 20 jobs. This keeps D-232's rule ("no test
removed from per-push CI") and catches mistakes in the filter.

### 2.9 Workflow and trigger changes

| File | Change | Phase |
|---|---|---|
| `.github/workflows/pr-fast.yml` | Restore the `potts-lock-` cache and the `main` depot cache, restore-only. Keep the job names "Runic formatting" and "Test runner & CorePotts QA", because `pr-auto-merge.yml:84-85` requires them. | 0 |
| new `.github/workflows/cache-warm.yml` | Runs on push to `main` and weekly: builds and saves the depot cache. | 0 |
| new `.github/workflows/ci-cpu.yml` | On push to `main` and dispatch: the full matrix (§2.2) with coverage, check-bounds jobs, coverage merge, and a Manifest artifact. A **separate file named "CI (CPU)"**, so `ci_busy` (F6) ignores it with no change. | 1 (shadow), 3 (authoritative) |
| new `.github/workflows/pr-tests.yml` | On `pull_request` to `main`: `matrix` job (§2.8), the affected matrix without coverage, CorePotts and LatticeFields check-bounds jobs when selected, and an aggregator job **"CPU tests"** (`needs` all, `if: always()`, fails unless every job succeeded or was skipped). | 2 |
| `.github/workflows/pr-auto-merge.yml` | Add "PR CPU Tests" to `workflow_run.workflows` (`:6-11`) and require the "CPU tests" check by name next to `qa_ok` (`:85`). | 2 |
| `.paseo/triggers/github-pr-gate.yml` | Stop running CPU `gate.sh` lanes. Wait (up to 40 min) for "CPU tests" on HEAD with `gh pr checks`. On success, write `<!-- paseo-gate-cpu -->` citing the GitHub run. Keep `benchmark/gate.jl cpu` on `rocm-pc` for `src/` and `lib/CorePotts/src/` changes. The label flow is unchanged. | 2 |
| `.paseo/triggers/github-pr-review.yml` | No change in Phase 2, because the marker comment still appears. In Phase 4, read the "CPU tests" check instead of the comment. | 2 / 4 |
| `.paseo/triggers/github-pr-gate-gpu.yml` | No change. It already runs targeted ROCm runs only. | none |
| `.github/workflows/ci.yml` | Becomes "CPU-free": precompile only `test`, the `lib/*/test` environments needed by the GPU groups, and `benchmark`. Run the GPU groups (§2.10), the benchmark tooling tests, and the lock save (§2.5). Remove the CPU lanes from `parallel.sh`, or retire it. | 3 |
| `.github/workflows/check-bounds-weekly.yml` | Optional: move to ubuntu as 2 Potts shards under `--check-bounds=yes` (26 min on `rocm-pc`). | 4 |
| `tools/pc/ci-busy.sh` | No change if the CPU workflow is a separate file. Update the comment at `:4-5`. | 3 |
| `test/README.md`, `docs/design/DECISIONS.md` | A new decision entry (D-376 or later) that records the move, amends D-157, D-232 and D-272, and states the new "green" rule. | 2 to 3 |

**The local CPU gate stays available.** `gate.sh <wt> 'Libs|Potts|PottsModels'` and Kaimon
`profile="Gate"` keep working for humans and agents who want a local run. Only the Hub trigger
stops calling them by default.

**Interaction with the Hub's 1 h token window (D-374).** A GitHub check does not depend on a Hub
token. The Hub gate step only polls, so the "gate timed out waiting for CI or A/B" retry path
(`github-pr-gate.yml:71-73`) becomes rare.

### 2.10 What stays on `rocm-pc`

| Work | Why it stays | Where |
|---|---|---|
| `GPU_corepde` and `GPU_potts`, then `device_coverage.jl` once | Needs the GPU. D-375's `rocm_check_set` runs the coverage check after both. | `ci.yml` (post-merge); `needs-gpu-gate` (pre-merge, targeted) |
| `benchmark/gate.jl cpu` / `rocm`, A/Bs | Needs a quiet, pinned machine (D-157, D-171, D-291). | Hub gate steps; `ab` lane |
| `benchmark/test/*.jl` | Times the A/B harness and the machine lock (`ci.yml:96-103`). | `ci.yml` |
| Determinism nightly, Julia 1.12 compat, docs deploy | Unchanged. They read the local lock mirror. | as today |
| Any `:timing` item found flaky in Phase 1 | Needs uncontended cores. | `ci.yml`, after the GPU groups |

**Running the two GPU halves in CI.** With no CPU lanes beside them, run them as two concurrent
processes on disjoint core pairs. This is two KFD contexts, which D-375 allows for correctness
runs. The rule against concurrent KFD contexts in D-291 applies to timed runs.

The simplest invocation that reuses D-375's machinery is `GROUP=Gate julia --project=test
test/runtests.jl 'GPU'`. That lane regex selects the `GPU` set, runs both lanes, and then
`device_coverage.jl`. The lane CPU pinning is designed around `lane-julia.sh` and
`POTTS_LANE_CPUS`. Check how the runner behaves without `POTTS_LANE_JULIA` before relying on
this [I].

Expected wall time: today the two GPU lanes overlap with each other and with the CPU lanes. Run
uncontended, they should approach their solo times, for example 27m48s for `Potts_gpu` alone
[M]. This would bring the CI GPU job to about 30 min before the slimming in Part 2 [I].

## 3. Part 2: slimming the ROCm GPU group

### 3.1 Rules every cut must respect

- **D-048:** keep spec oracles, invariants and **asserted negative controls**. A cut removes
  duplicated work, not a check of a distinct property.
- **D-157 and the `:device_scan` items:** `DeviceIRScan.check` at
  `test/gpu_acceptance_tests.jl:303` and `lib/CorePotts/test/gpu_lockless_ir_tests.jl:821` scans
  every kernel the group compiled. `device_coverage.jl:14-49` fails if any CorePotts `gpu_*` or
  `*_body!` kernel is missing from the union of the two scans (44 of 44 at PR #165 [M]).
  **This is the safety net for every cut.** A cut that removes the only launch of a kernel
  fails the gate.
- **The Float64 carve-out control runs only `if !isempty(reg)`**
  (`test/shared/device_ir_scan.jl:221`) [V]. The item that registers the carve-out,
  `test/gpu_fields_tests.jl:102`, must stay, or the control is skipped silently.
- **D-292:** refusal tests assert a type and at most one token. Moving a refusal test is allowed,
  but its assertion must not be weakened.
- **D-371:** no prose or source-scan tests are added as replacements.
- **D-274, D-275, and MEMORY.md's rejected ideas:** no frozen pins or recorded values as
  replacements. No bitwise CPU/GPU trajectory parity beyond what the items already assert by
  design (fixed-point sums, serial references).
- **D-291 and D-375:** wall-time comparisons for this work run on a quiet machine, never as `ex`
  timings. A/Bs are only for performance claims, not for test runtime.
- **INTERNALS §5:** no code-rule change is needed. All cuts are in test files.

### 3.2 The cost model on the device

Three facts decide which cuts pay off.

1. **Device items run serially in one process** (`PottsTestRunner.jl:985-986`, `:1034-1043`)
   [V]. The first item to compile a kernel shape pays for it, and later items reuse it. The
   per-item seconds in the gate logs therefore depend on order. Dropping an item moves its share
   of the generic compile to the next item.
2. **A new kernel compile comes only from a new shape.**
   - What makes a new shape: the lattice type (`Lattice{N,M,G}`: dimension, mask, Square or
     Hex), the tracker `NamedTuple` types, the hooks and rule arguments, `Val{M}` local-memory
     sizes, the Euler control `Val`, the site index width, and in LatticePDE a new
     (system, `T`, backend, algorithm stage) [V].
   - What does not: the boundary (a runtime `periodic` field), `groups`, lattice size, MCS and
     round counts [V].
   - Codegen is keyed by expression through `RuntimeGeneratedFunction`
     (`lib/LatticeFields/src/compile/lower.jl:144`) [V]. Re-discretizing one system should
     therefore hit the same kernels [I].
3. **The "compile %" column likely leaves out device codegen** [I]. ReTestItems counts
   Base's cumulative compile timer, which may not include GPUCompiler's LLVM AMDGPU codegen.
   The CorePotts items look "run-bound", for example the site walk at 259 s with 17 % compile.
   The rounds they run take milliseconds, so most of that "run" time is probably device compile.
   - Verify before the CorePotts cuts: run `site_walk_tests.jl:1639` and
     `lifecycle_pipeline_tests.jl:591` twice in one warm private Kaimon session. A much faster
     second run confirms the kernel-shape model.

**Consequences:**

- Shrinking lattices, cutting rounds or cutting `groups` grids saves little.
- Merging items saves nothing, because they already share a process.
- Removing a host reference build saves a full host compile. This matters most in LatticePDE,
  where every comparison builds a second problem on `KernelAbstractions.CPU()`.

### 3.3 Proposed cuts

Saving estimates are per-item gate seconds scaled by the share removed. They are [I] and
overstated for the reason in §3.2. Only a group-level run before and after settles them.

#### R1. `test/gpu_acceptance_tests.jl`: run only the device items of each acceptance file

- **What:** 17 items each call `PottsModelsTestFile.run_file(@__MODULE__, path)`. That runs
  every `@testitem` of a PottsModels acceptance file, host items included
  (`test/shared/pottsmodels_test_file.jl:51-63`) [V]. Only `openvt algorithms` passes
  `only = r"on the device"` (`:104`).
- **Cost:** about 1529 s of 2887 item-seconds in `GPU_potts` [M]:

  | Item | s | Item | s |
  |---|---|---|---|
  | device lifecycle | 296 | ODE expansion | 288 |
  | column copies | 173 | boundary schedule | 149 |
  | kind classes | 101 | launch fusion | 91 |
  | Table S1 | 90 | transfer counters | 78 |
  | time fold | 71 | cell ODE Jacobi | 61 |
  | lifecycle launch fusion | 59 | topology | 42 |
  | boolean | 38 | device wait | 37 |
  | openvt | 32 | killing copy | 14 |
  | frozen refresh | 10 | | |

- **Mechanism:**
  1. Tag every device item in the 17 PottsModels acceptance files with `:device`. These are the
     items whose body does real work under `ON_DEVICE`, plus the Metal-only `WAITS_ON` items,
     which skip on ROCm.
  2. Add a `tags` keyword to `run_file` that matches the `tags = [...]` of each `@testitem`,
     parsed the same way as `_setups`.
  3. Make `run_file` return the number of items it ran. Each calling item asserts `n >= 1`, so
     a tag typo cannot make an item vacuous.
  4. Tagging is safe for the CPU suite: PottsModels groups select by file, not by tag, and
     `core` excludes only `qa_tests.jl`.
- **Device items per file**, from a first classification by script, to be confirmed by hand:

  | File | Device items | File | Device items |
  |---|---|---|---|
  | device_lifecycle | 6/11 | ode_expansion | 2/5 |
  | column_copies | 3/7 | boundary_schedule | 1/12 |
  | kind_classes | 1/16 | launch_fusion | 5/11, plus 2 Metal-only |
  | openvt_table_s1 | 1/18 | transfer_counters | 1/3 |
  | time_fold_metal | 1/5 | cell_ode_jacobi | 1/8 |
  | lifecycle_launch_fusion | 1/1 | topology_tracking | 1/13 |
  | boolean_network | 1/9 | device_wait | 1/1 |
  | killing_copy_energy | 1/7 | frozen_kind_refresh_bytes | 1/3 |

- **Proof that it is strength-preserving:**
  - Every removed item is a host item that the PottsModels CPU shards run on the same commit,
    with the same assertions.
  - In the GPU lane, these items run with an explicit `backend = CPU()` [V], so the lane adds
    nothing for them.
  - The `:device_scan` item stays. It sees the same kernels, because host items compile no
    device kernels.
  - `device_coverage.jl` still guards the CorePotts kernel set.
- **Risk:** low.
  - A device item misclassified as host would drop silently. To catch this, compare the
    `Pass` count of `GPU_potts` before and after: the drop must equal the asserted host tests
    of the removed items.
  - Diff the device IR kernel lists in `<logs>/device-ir/Potts.txt` before and after. They must
    be identical.
- **Estimated saving:** 8 to 12 min of `GPU_potts` wall [I].
  - The host items of these files weigh about 620 s in the CPU weights.
  - In the GPU lane they also compile host code a second time, in a process already loaded with
    AMDGPU.

#### R2. CorePotts device items: fewer kernel shapes

| # | File:line | Change | Shapes removed | Must keep |
|---|---|---|---|---|
| R2a | `lib/CorePotts/test/lifecycle_pipeline_tests.jl:599` | The full `frozen × rich` grid on both lattices (8 problem types) becomes a pairwise grid: 2D (F,F) and (T,T); 3D (T,F) and (F,T). [V] | 8 → 4 types | Each of frozen and rich on device in both dimensions. The CPU grids at `:354` and `:377` keep the full product. |
| R2b | `lib/CorePotts/test/site_walk_tests.jl:1652-1658` | Run one Euler control instead of both. Run the frozen-hook suite on one non-target case and one target case (now 3 + 2). | 1 to 2 full shape sets (`Val(ctl)`, frozen ± targets) | At least one `euler_controls` and one `weighted_controls` negative control on device. The CPU twin `:1570` keeps all of them. |
| R2c | `lifecycle_pipeline:658`, `:832`; `convert_pipeline:682`; `lifecycle_clusters:111`, `:342` | One lattice per variant. `:658` 4 → 2; `:832` 5 → 3; `:682` 4 → 2 (2D without clusters, 3D with clusters); `:111` and `:342` 2 → 1. | about 7 types | **One Int64 case per pipeline** (convert, lifecycle, clusters), including clusters and pieces. These are the only Int64 device walks. 3D square in every family. |
| R2d | `site_walk_tests.jl:1631` | Pieces suite with lanes `(nothing,)` only. | the `M = 64` boxes/regions/fold/label shapes for 5 tracker types | The probed lanes already give multi-wave workgroups. |
| R2e | `site_walk_tests.jl:1609` | `target_suite` with lanes `(nothing, 64)`. `Val{1}` stays in `:1581`. | `Val{1}` target shapes, 2D and 3D | Medium risk: lanes = 1 with targets is then not run on a device (the CPU twin uses 4 and 32). Needs a human call. |
| R2f | `allocation_scan_tests.jl:191, 230, 256` and walk case generators `:643`, `:838`, `:874`, `:1384` | Replace sub-workgroup sizes chosen for `n mod 32` with sizes above G\* that have the same residue. Give walk cases a common capacity. | up to about 25 scan shapes | **Blocked:** G\* (the probed workgroup on gfx1151) is unknown. Read `_probe_groupsize(backend, 10^6)` once on ROCm first. Sub-G\* capacities are a production path (pipeline caps of about 20 to 40), so keep some. |

**Must stay on device** [V, audit]:

- the `walk_controls` (corrupt partial, stray rule, live one-pass);
- at least one each of `target_controls`, `euler_controls` and `weighted_controls`;
- the convert `Rational` refusal;
- `target_stress` (the only thousands-into-one join);
- the hex cases (`:1639` `short[4]`, `:1626`, `lifecycle_pipeline:804`);
- the length-2 periodic axis (`:1639` `short[1]`);
- the Int64 items;
- `alloc_full_workgroup(…, 1024)`;
- `walk_rounds` and `target_rounds`.

**Order:** do R2a, R2b and R2c first (low risk, most shapes). R2d next. R2e and R2f only after
the §3.2 check and the G\* read.

**Estimated saving:** the four site-walk items plus `lifecycle_pipeline:591` add up to about
700 s [M]. R2a to R2d might remove a third of the shapes in them, for about 3 to 6 min [I].

#### R3. LatticePDE `lib/LatticePDE/test/device_tests.jl`

| # | Line | Change | Mechanism | Risk / what stays |
|---|---|---|---|---|
| R3a | `:642` coarse CN/BDF2/QS and kind fold (58 s) | **The host twin `hh` is built, initialized and stepped, then never read** (`(h, hh, rh) = out`, `:673`; only `d`, `dh`, `h`, `rd`, `rh` are used) [V]. Build the twin on the device only. | removes 4 host twin compiles and runs | None for the asserted checks. |
| R3b | `:642` | Optionally also drop the device twin. Move the Float32 CN/BDF2/QS twin agreement to the CPU `coarse_tests.jl:85-135`, which already checks coarse == twin in Float64. Keep device ≈ host (`:679`). | 4 more problem builds | Low. The coarse-vs-twin property moves to the CPU in Float32. |
| R3c | `:798` coupled steady (91 s) | Drop the "q1 QS" case (`:818`). The linear coupled steady path is covered on hex by `:866` "coupled QuasiSteady", and the nonlinear square case by `nl`. | about 1/3 of the item | Linear rows on a square lattice are then covered only implicitly. Needs a human call. |
| R3d | `:866` hex implicit (136 s) | Keep F64 for BackwardEuler (num), BDF2 and coupled QS. Drop F64 for the field row BE, CN and QS-num (`:905`): 12 → 9 pairs. | about −25 % of the item | Verified: `:443` runs CN/BDF2 in F32 only and `:968` covers Dual{F64} CN, so keeping F64 BDF2 preserves plain-F64 coverage for every implicit solver on device. |
| R3e | `:1287` kernel-argument budget (69 s) | Drop the 64-field host build (`igh`, `:1314`). Instead, assert that each field equals field 1 off the mask and equals `k` on it, and check field 1 against a 1-field host problem. | removes the largest host compile in the file (one fused kernel over 128 arrays) | Medium: the 1-field reference must use the same substeps. The mask-launch split assertion (`:1323`) stays, and it is the only device check of that split. |
| R3f | `:510` R1 (52 s, `:timing`) | The 128² block (`:553-564`) only logs `tg` and `tk`; there is no assertion [V, audit]. Move it to a benchmark script for the `ab` lane, and keep the 32² checks. | about 14 solves at 128² | None for the asserted checks. The item keeps its `:timing` tag. |
| R3g | `:991` cross-grid | Drop one of the 3 operators. | 1/3 of 24 discretizations | Operator-specific coefficient reads. **Not recommended** without a reason to think the operators share code. |

**Must stay:** `:866` (the only hex device check), `:1287` (the only mask budget check), `:935`
(the only implicit Dual check), `:54` and `:510` (`:timing`), and the `:365` negative control
(`max_iter` 4 vs 5).

#### R4. Potts root device items

| # | File:line | Change | Mechanism | Risk / what stays |
|---|---|---|---|---|
| R4a | `test/gpu_fields_tests.jl:269` cell averages (113 s) | Under `_FLOAT_ATOMICS = true`, the runs `a0, b0, ja0, jb0` feed only `@info` (`:326-332`) [V]. Drop them. Keep the asserted control `@test bits(site(backend)…) != bits(host0…)` (`:325`). | Removes the float-atomics recompile of 2 models plus 84 MCS. The flag enters as a `Val`, so these are new shapes. | Diagnostic output is lost. If it is wanted, move it to a script. |
| R4b | same item, `:314` | The merks reproducibility check runs only `if` the two states are equal, and logs nothing otherwise. It may often be vacuous [I]. | **Strengthening, not a cut:** count how often it fires, and assert it fires at least once over its runs, or make it an explicit `@test_broken` when it cannot. | Needs a check of how often states differ. |
| R4c | `test/gpu_fields_tests.jl:356` weighted surfaces (85 s) | `b0` and `conv0` under float atomics are log-only (`:423-433`). Only `a0` is asserted (`:425`). Drop `b0` and `conv0`. Optionally return `sw`/`sc` from `cs_site_sum_digests` to avoid the 2 duplicated runs. | about 8 runs, about 300 MCS, no new compile | Low. |
| R4d | `test/gpu_tests.jl:90-111` | The MERKS BackwardEuler, CN and BDF2 device runs check only retcode, finiteness and sign. `gpu_fields_tests.jl:152` runs the same model, solvers and `T` with stronger checks. Drop the three runs. Keep the V₀ = 9.0 QS check (`:117-126`, D-276), or move it into `:152`. | mostly run time (shapes already shared) | Low. |
| R4e | `test/convert_tests.jl:265` | The host solve (`:272`) repeats the CPU item at `:226-228`, which already asserts `== CV_EXPECTED`. Compare the device result to `CV_EXPECTED` directly. | one host compile | Low. The comparison target stays a spec value. |
| R4f | `test/gpu_tests.jl:406` (Akeeb) | 12 CPU Float64 runs of 150 MCS on 99×60 inside the GPU group (`n_ak = 12`). This is the largest host-only cost in the group. | Move the host statistics to a CPU item, and keep the device side in the GPU group. | Check what the item asserts on the host side before splitting. |

**Must stay:** `gpu_fields_tests.jl:102` (carve-out control), `fields_implicit_tests.jl:850`
(the only Dual{F32} Potts device check, and the only launch of `_tpart_body!`/`_tzero_body!`;
`device_coverage.jl` fails without it), the hex device-vs-host check `gpu_tests.jl:324`, the
compile-hold copy `:345-362`, and every `device_ir_tests.jl` control.

#### R5. Coverage gaps the audit found (additions, not cuts)

| # | File:line | Change |
|---|---|---|
| R5a | `lib/LatticePDE/test/precond_tests.jl:143` | Add `:gpu_only` so LatticePDE `[gpu]` runs it on ROCm (F5). Its body is already ROCm-gated. Cost: one 64² FBDF discretization. |
| R5b | `test/gpu_fields_tests.jl:314` | See R4b. |
| R5c | `lib/LatticePDE/test/device_tests.jl:553-564` | See R3f. The 128² block asserts nothing today. |

### 3.4 What is deliberately not proposed

- **Shrinking lattices.** They are 16² to 40² in LatticePDE and near the minimum for full
  workgroups in the site walk. Items are compile-bound, so it would save nothing.
- **Splitting device items for parallelism.** The device group runs in one process by design,
  and splitting would repeat the generic compile.
- **Running the GPU halves at the same time as timed work.** D-291 forbids two KFD contexts
  during timing.
- **Removing either `:device_scan` item or `device_coverage.jl`.** They are what makes the other
  cuts safe.
- **Replacing serial-reference comparisons with recorded values.** D-274 and D-275 forbid it.

### 3.5 Expected effect

| Group | Today (contended gate) | After R1, R2a to R2d, R3a, R3f, R4a, R4c to R4e [I] |
|---|---|---|
| `GPU_potts` | 48:21 (27:48 alone) | about 32 to 38 min contended; about 17 to 20 min alone |
| `GPU_corepde` | 39:46 | about 33 to 37 min contended |

These are estimates. The CorePotts part depends on the §3.2 check. A larger saving comes from
the scheduling change in §2.10: once the CPU suites leave `rocm-pc`, the GPU groups run
uncontended in CI.

## 4. Rollout after PR #165

**Phase 0: prerequisites.** These change no behavior and can start as soon as PR #165 and PR
#166 merge and `main` is green.

1. Write `cache-warm.yml`, make `pr-fast.yml` restore only, and add the lock-cache bootstrap
   (§2.4, §2.5).
2. Delete the PR-ref caches once, by hand. This is a destructive action, so it needs the
   maintainer's approval.
3. Add the shard weights and `tools/shard_weights.jl` (§2.3). Close the #164 items that are
   only text: the `(5)` comment in `potts-wait.sh`, and the decision range in `AGENTS.md` and
   `CLAUDE.md`.
4. R5a, a one-line tag fix. It needs `needs-gpu-gate`.

Exit criterion: a new PR's `qa-fast` restores a cache and finishes in under 10 min.

**Phase 1: shadow CPU matrix on `main`.**

1. Add `ci-cpu.yml`, triggered by push to `main` and by dispatch, and mark it non-blocking. It
   runs beside the unchanged `ci.yml`.
2. Collect 5 to 10 runs.
3. Measure per-shard wall, memory and precompile share, and the flakes of the 4 ratio tests.
4. Rebalance the shard counts.

The cost to `rocm-pc` is nothing.

**Phase 2: pre-merge on GitHub.**

1. Add `pr-tests.yml` with the affected filter and the "CPU tests" aggregator.
2. Update `pr-auto-merge.yml`.
3. Switch `github-pr-gate.yml` to poll the check.
4. Record the new decision.

The local CPU gate becomes optional. This is the step that frees `rocm-pc` during the day.

**Phase 3: post-merge cutover.**

1. Make `ci-cpu.yml` authoritative: coverage, check-bounds and the Manifest artifact.
2. Remove the CPU lanes from `ci.yml`.
3. Run the GPU halves concurrently (§2.10).
4. Move the lock save to the cross-workflow rule (§2.5).

This closes #164's open item, the CI `parallel.sh` GPU split.

**Phase 4: ROCm slimming.** Phase 4 can overlap Phases 1 to 3, because it touches only test
files. It runs as small PRs, each through `needs-gpu-gate` and the `GPU` gate set, in this order:

1. R1, the largest and simplest win.
2. R3a, R3f, R4a, R4c, R4d and R4e: dead or log-only work.
3. The §3.2 warm-rerun check and the G\* read, done once in a private Kaimon session, outside an
   A/B window.
4. R2a, R2b and R2c, then R2d.
5. R3b, R3c, R3d (keeping F64 BDF2) and R3e; defer R2e until the §3.2 check measures `Val{1}` savings.

Optional extras in this phase: move `check-bounds-weekly.yml` to ubuntu; have the review trigger
read the check instead of the marker comment.

## 5. Verification criteria

**Part 1** (Phase 1 shadow runs, compared against `rocm-pc` on the same SHA):

1. **Same tests run.**
   - With `POTTS_TEST_PASSLOG` set, the union of passed testset names across all shards of a
     group equals that group's list from a `rocm-pc` gate run.
   - Counts match exactly, except for data-dependent counts already known, such as the 3-test
     Potts_gpu difference in #164. Any difference is explained before cutover.
2. **Every file runs in exactly one shard.** The runner guarantees this. Check it once by
   listing the files per shard.
3. **Memory:** the peak scope `mem` stays at or below 80 % of 16 GB on every job, and no OOM
   kill occurs in 10 runs.
4. **Wall time:** with a warm cache, every PR matrix job finishes in 35 min or less, and the p50
   from PR push to "CPU tests" complete is 45 min or less. The post-merge matrix with coverage
   finishes in 60 min or less.
5. **Flakes:** 0 failures in 10 shadow runs on SHAs that were green on `rocm-pc`. If a failure
   reproduces only on GitHub, it is a finding, and it must not be hidden by a retry.
6. **Coverage:** the merged percentages per package are within 0.2 points of the `rocm-pc`
   summary.
7. **Lock:** a deliberately failing dispatch run with `update_deps` saves nothing, and the next
   green run saves a Manifest identical on both sides.

**Part 2** (each PR):

1. `device_coverage.jl` reports `defined == scanned` (44 of 44 today) with `allowlisted = 0`.
2. Both `:device_scan` items pass, and the kernel lists in `device-ir/*.txt` change only by the
   kernels the PR intends to drop. R1, R3a, R4a and R4c to R4e should change none.
3. Pass counts drop by exactly the asserted tests of the removed cases. The PR description lists
   the expected delta.
4. Every negative control in §3.3's "must stay" lists still has an `@test` that runs.
5. The wall time of `GROUP=Gate 'GPU'` is reported from two runs on a quiet machine, before and
   after, never from `ex`.

## 6. Risks and tradeoffs

| Risk | Effect | Mitigation |
|---|---|---|
| Cold or evicted cache | Each job pays about 25 min of precompile, so the PR matrix takes about 55 to 60 min. | `main`-only writer, restore-only PRs, weekly refresh, size check in Phase 0. |
| Concurrency limit (20 jobs) | Two PRs at once, or a PR during a `main` run, queue each other. | The affected filter, per-PR `cancel-in-progress`, and running post-merge coverage at lower priority. Accept the queueing. |
| OOM on 16 GB | A shard dies without a test failure. | 2 workers for Potts and LatticePDE; `memory_threshold`; Phase 1 measurement. Add a shard rather than a worker. |
| Shared-runner noise | The ratio tests in §2.7 may flake. | Tag them, measure them, and move only the flaky ones to `rocm-pc`. |
| Filter bug skips an affected package | A regression merges, and post-merge catches it. | Conservative rules (unknown paths run all), and the full post-merge run. Keep the local gate available. |
| Two-workflow "green" | The lock is saved while the other half fails, or never saved. | The `rocm-pc` job saves only after it sees the CPU run succeed on the same SHA, with identical Manifests (§2.5). |
| CPU and GPU on different hardware | A failure seen only on GitHub (Zen 5 vs EPYC, AVX-512 differences) is harder to debug. | `rocm-pc` can still run any group locally. Note it in the new decision entry. |
| ROCm cut drops a unique check | Weaker verification. | The kernel-list diff, `device_coverage`, explicit pass-count deltas, and the "must stay" lists. |
| Estimates wrong | Less saving than planned. | Every number marked [I] is measured in Phase 1 or before its Phase 4 PR. |

**The main tradeoff:** total compute rises, because 17 jobs compile what 1 machine compiled
once. In exchange, wall time per PR drops, and `rocm-pc` is free for GPU work and A/Bs. Public
repository minutes are free, so the extra compute costs only queue time.

## 7. Maintainer decisions (2026-12-04)

1. **Pre-merge CPU on GitHub:** **Decided — pre-merge for every PR** (`pull_request` to `main`, safe for forks and free).
2. **`needs-gate` label:** **Decided — drop `needs-gate` right away in Phase 2** and have `github-pr-review` read the `"CPU tests"` GitHub check directly (keeping local `gate.sh` available for manual/agent runs).
3. **`--check-bounds=yes` pre-merge:** **Decided — yes** for `CorePotts` and `LatticeFields` pre-merge. (`Potts` under `--check-bounds=yes` stays weekly or moves optionally in Phase 4.)
4. **GitHub cache budget:** **Decided — yes**; delete the 21 existing PR-ref caches in Phase 0 and configure PR jobs as restore-only (`main`-only writer).
5. **Untagged `PottsModels` ratio tests:** **Decided — measure flakes on GitHub in Phase 1** rather than moving immediately; move only any item that proves flaky.
6. **Phase 4 judgment-call cuts:** **Decided (recommendation accepted 2026-12-04):**
   - **Take:** `R3b` (`Float32` coarse-vs-twin check to CPU `coarse_tests.jl`), `R3c` (drop `"q1 QS"` linear square steady), `R3d` (keep `Float64` `BDF2` alongside `BackwardEuler (num)` and `coupled QS`, drop `Float64` on field-row `BE`, `CN`, and `QS-num`: 12 → 9 pairs), and `R3e` (1-field host reference + off-mask/on-mask checks instead of 64-field host `igh`).
   - **Defer:** `R2e` (dropping `lanes = 1` from `target_suite`) until the §3.2 warm-rerun measurement quantifies `Val{1}` compile savings.
7. **Log-only diagnostics (`R4a`, `R4c`, `R3f`):** **Decided — delete them.**
8. **Decision entry:** **Decided — record `D-376`** (or next free ID after #165 merges) amending `D-157`, `D-232`, and `D-272`, and referencing `D-374` and `D-375`.

## 8. Phase 1 measurements and Phases 2 and 3 (CI PR 3, 2026-12-08)

### 8.1 The shadow runs [M]

Seven `ci-cpu.yml` runs on `main`, 2026-12-05 to 2026-12-08: 47576049234, 47590339848,
47650189054, 47699841917, 47939893402, 48007482016, 48080019333. Times come from the jobs API
(step timestamps); minutes, median / max over the 7 runs.

| Job | Wall | Precompile | Test |
|---|---|---|---|
| Potts 1/5 … 5/5 | 27.9 to 36.6 / 51.1 | 10.4 to 18.5 / 22.9 | 14.4 to 20.0 / 27.4 |
| LatticePDE 1/3 … 3/3 | 23.9 to 29.5 / 41.4 | 10.9 to 11.9 / 14.9 | 13.2 to 19.0 / 24.7 |
| CorePotts 1/2, 2/2 | 19.7, 24.7 / 29.8 | 2.8 to 3.3 / 4.8 | 15.6, 23.6 / 24.8 |
| CorePotts check-bounds 1/2, 2/2 | 30.4, 23.8 / 34.8 | | 28.7, 21.0 / 29.5 |
| PottsModels 1/4 … 4/4 | 31.1 to 36.7 / 46.9 | 7.1 to 17.2 | 17.0 to 23.3 |
| LatticeFields (and check-bounds) | 13.8 (9.7) / 17.0 | 4.0 | 9.2 (7.2) |
| MakiePotts | 19.9 / 25.5 | 14.2 | 5.7 |
| Multithreaded | 21.3 / 25.9 | 16.7 | 4.1 |

- **Precompile dominates.** The depot is always the one of the previous `main` commit, so
  every job recompiles the changed packages: 10 to 18 min for the jobs that load Potts. The
  depot restore takes about 0.5 min. More shards would add compile, not remove it; a shared
  precompile job (§2.4) is the lever if the 35 min target of §5.4 must hold at the maximum.
- **Memory:** the peak was 11.3 GB of 16 GB (70 %, Potts 2/5); every other job stayed at or
  below 9.6 GB. No OOM and no worker death.
- **Ratio tests (§2.7.3):** all four ran in 7 of 7 runs with 0 failures, so they stay
  untagged (§7.5).
- **Shard counts stay** (Potts 5, LatticePDE 3, CorePotts 2, PottsModels 4). The weights were
  regenerated from these 7 runs; with them, and with setup units (§8.2), the simulated deal
  has max / mean 1.00 in every group.

Two defects showed in every run or most runs:

| Defect | Runs | Cause |
|---|---|---|
| 48 errors (`LP_silent` 22, `LP_implicit` 17, `OrderedSetup` 6, `TestRunnerSetup` 2, `ConvertSetup` 1) | 7 of 7 | A `@testsetup` defined in one `*_tests.jl` file and used in another file of another shard (§8.2) |
| `timeinputs_tests.jl:297`: warm step allocated 1536 bytes, expected 0 | 4 of 7 (once in only one of two runs of one SHA) | Probably an allocation by another task of the worker during the measured step [I] |

**Item counts against `rocm-pc`, same SHA** (`ci.yml` run 48007482083, `ci-cpu.yml` run
48007482016, f8c44e3a4): Potts 672 = 672, PottsModels 844 = 844, LatticeFields 143 = 143,
LatticePDE 342 = 342, MakiePotts 37 = 37, Multithreaded 4 = 4, CorePotts 167 + 1 = 168 on
`rocm-pc` (with QA) and 96 + 72 = 168 in the GitHub check-bounds jobs (with QA). The two plain
CorePotts shards run 161, without the 7 QA items (`POTTS_TEST_QA=false`, §2.2).

### 8.2 The `@testsetup` sharding defect

ReTestItems includes every `*_testsetup.jl` / `*_testsetups.jl` file of a run, but only the
`*_tests.jl` files it is given. It silently drops a setup it cannot find, and the item fails
later with an `UndefVarError`. Eleven setups are defined in one `*_tests.jl` file and used by
another: five at the root, three in CorePotts and three in LatticePDE.

The fix is in `test/runner/PottsTestRunner.jl`:

- `shards` deals setup units: the files that a cross-file setup joins go to one shard.
- `run_paths`, and a single-file run, add the files that define their items' setups
  (transitively) and skip those files' items, so every item runs exactly once.

Two runner tests check the rule on a temporary tree and on every shard (n = 2 to 6) of every
test directory.

### 8.3 Changes against this plan

1. **Affected rules (§2.8).** `.github/ci/affected.jl` derives the package closure from each
   job's test environment, not from the package graph alone. So LatticePDE also selects
   MakiePotts (its test environment loads LatticePDE), and PottsModels sources also select
   Potts and Multithreaded (the root test environment loads PottsModels).
   - A test or benchmark path also selects every test directory with a `.jl` file that names
     the file in a string. The root tests include `lib/PottsModels/test/fixtures.jl`,
     `lib/CorePotts/test/oracle_core.jl` and `benchmark/models.jl`, and run
     `lib/PottsModels/test/acceptance/transfer_counters_tests.jl`.
   - Markdown selects nothing only outside `docs/`, because the QA items read `docs/src` and
     `docs/models`.
2. **`needs-gate` (§7.2).** No new PR gets `needs-gate`. `github-pr-gate.yml` stays as a
   poller of "CPU tests" for PRs that still carry the label. The review reads the check in
   Phase 2 (§2.9 had planned this for Phase 4). `benchmark/gate.jl cpu` moves to
   `github-pr-gate-gpu.yml`, which every `src/` and `lib/CorePotts/src/` change reaches.
3. **`pr-auto-merge.yml`** reads the check runs with `per_page=100`. A PR head now has more
   than the API's default 30 check runs, so "CPU tests" could be on page 2.
4. **`ci-cpu.yml`** wrote no `result.tsv` for a failed job: the default `bash -e` shell
   stopped at the failing pipe. The step is now `.github/ci/cpu_job.sh`, shared with
   `pr-tests.yml`.
5. **The lock.** `cache-warm.yml` no longer saves a lock, so only a green `ci.yml` saves one
   (§2.5). The wait for "CI (CPU)" runs on `rocm-pc`, so `ci_busy` stays true until that run
   ends. The two usually end within minutes of each other [I].
6. **`timeinputs_tests.jl`** takes the least of three warm steps, not one.

### 8.4 Draft decision entry (the maintainer assigns the number at merge)

> **D-NNN: The CPU suites run on GitHub-hosted runners; `ci.yml` runs the ROCm GPU group (CI
> plan PR 3, 2026-12-08).** Amends D-157, D-232, D-272 and D-374; builds on D-375.
>
> - **Pre-merge.** Every PR to `main` runs `pr-tests.yml`: the CPU jobs that the change
>   affects (`.github/ci/affected.jl`), without coverage. LatticeFields and CorePotts also run
>   under `--check-bounds=yes`. One check, "CPU tests", passes when every selected job passed
>   or none was selected, and `pr-auto-merge.yml` requires it.
> - **Hub flow (amends D-374).** `needs-gate` leaves the flow. Build and fix turns add
>   `needs-gpu-gate` for device paths, else `needs-review`. The review approves only a HEAD
>   whose "CPU tests" passed; a failure is a gate fix round. `benchmark/gate.jl cpu` runs in
>   the GPU gate. `gate.sh` and Kaimon `profile="Gate"` stay for runs by hand.
> - **Post-merge (amends D-157 and D-232).** `ci-cpu.yml` ("CI (CPU)", `ubuntu-latest`) runs
>   all 20 CPU jobs with coverage and the check-bounds jobs. `ci.yml` ("CI", `rocm-pc`) runs
>   `GROUP=Gate 'GPU'` and the benchmark tooling tests. `main` is green when both are green on
>   the SHA. Every test still runs on every push to `main`; a PR runs the affected subset.
> - **Lock (amends D-272).** `ci.yml` saves the lock only when its own steps passed, the
>   CI (CPU) run of the SHA succeeded, and both resolved the same Manifest. It saves the
>   `potts-lock-<sha>-<run>` cache entry, the source of truth, and the mirror
>   `~/potts-ci/Manifest.toml`. `cache-warm.yml` saves depots only.
> - **Shards.** A file shard keeps the files of a cross-file `@testsetup` together, and a run
>   includes the files that define its items' setups.
> - **Consequences.** CPU and GPU tests run on different hardware: reproduce a failure seen
>   only on GitHub with `gate.sh` on `rocm-pc`. Total compute rises, because 20 jobs compile
>   separately; `rocm-pc` is free for GPU work and A/Bs during the day. A failed "CI (CPU)"
>   run alerts `#bugs-ci` (`ci-notify.yml`).
> - **Evidence.** The 7 shadow runs and the item counts of §8.1, and the PR 3 runs.

## Appendix A. Per-file item-seconds for shard weights (PR #165 gate, contended) [M]

| Potts | s | CorePotts | s | LatticePDE | s |
|---|---|---|---|---|---|
| fields_implicit_tests.jl | 840 | convert_pipeline_tests.jl | 1312 | numbers_tests.jl | 554 |
| qa_tests.jl | 629 | site_walk_tests.jl | 720 | implicit_tests.jl | 340 |
| fields_couple_tests.jl | 380 | lifecycle_pipeline_tests.jl | 604 | implicit_hex_tests.jl | 273 |
| fields_groups_tests.jl | 367 | lifecycle_clusters_tests.jl | 361 | quasisteady_tests.jl | 236 |
| oracle_tests.jl | 346 | proposal_laws_tests.jl | 178 | coarse_tests.jl | 191 |
| symbolic_integrals_tests.jl | 337 | lifecycle_tests.jl | 110 | odepath_tests.jl | 170 |
| lifecycle_rules_tests.jl | 297 | compartments_tests.jl | 96 | qa_tests.jl | 146 |
| symbolic_cadences_tests.jl | 293 | allocation_scan_tests.jl | 92 | coupled_tests.jl | 141 |
| fields_coarse_tests.jl | 272 | oracle_tests.jl | 82 | jacobian_tests.jl | 127 |
| symbolic_compartments_tests.jl | 237 | qa_tests.jl | 76 | bdf2_tests.jl | 117 |
| (83 files, total 9003) | | (33 files, total 4088) | | (49 files, total 4307) | |

The full tables can be regenerated from `/tmp/gate-feat-i162-ci-load-balance/<lane>.log`
with the proposed `tools/shard_weights.jl`. These weights come from a contended run. Relative
weights are what matter for the deal.

## Appendix B. Sources not re-verified here

- The `julia-actions/cache@v3` inputs (save toggle, cleanup). Check them at implementation.
- GitHub's runner specifications and limits: 4 vCPU, 16 GB, 20 concurrent jobs on the Free
  plan, 10 GB cache per repository. These are as documented by GitHub at the time of writing.
  Recheck them if the account plan changes.
- The SciML reusable workflows (`grouped-tests.yml`, `sublibrary-project-tests.yml`,
  `sublibrary-test-shard.yml`) were read through the GitHub API during this planning. Only
  their selection logic is borrowed.
