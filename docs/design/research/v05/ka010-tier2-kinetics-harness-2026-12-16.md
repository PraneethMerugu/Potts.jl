# D-370 tier 2 under KernelAbstractions 0.10 (PoCL): ported harness

Written 2026-12-16 for machine-checks step 9 and plan `research/ka010/03-verification-plan.md`
§2 row (5a). **Status: written, not run.** No Julia was run while writing (machine busy, then
a coordinator hold for an A/B window). The files have not been compiled or run. A smoke run
is the first step (below).

Files: `tier2.jl` (harness: run and compare), `t2_models.jl` (WortelActG, Rods and the
problem builders), `t2_team.jl` (the team-path records), `run.sh` (driver), `table.py`
(mean ± SE tables). Outputs: `out/<case>/` (`out-smoke/` with SMOKE=1), `out-base/`, `logs/`.

## What changed against the original (`~/lpwork/lockless-cpu/`, probe c21452a19)

| Original | Port |
|---|---|
| Ran on the probe worktree `wt` (now deleted). `LOCKLESS_CPU[]` chose exact (`cb`) or lockless (`ll*`) | Runs on any checkout: `TIER2_CHECKOUT` / `CHECKOUT`, default `ka010-port`. Also runs on `ka010-base` (main). No switch: `CheckerboardCPM` is lockless at every thread count (D-370) |
| Arms `seq`, `seq2`, `cb`, `ll4`, `ll8`, `clock`, `stale`; at scale `staleN`, `lagM` | Arms `seq`, `seq2`, **`ll1` (new)**, **`ll1b` (new: ll1 rerun on the first seeds)**, `ll4`, `ll8`, `neg` (the case's negative control). `cb` is gone: the exact CPU path no longer exists. Its role (reference for "lockless adds nothing") goes to `ll1`, and to the KA 0.9 `cb` outputs copied in as `cb09` |
| `ll4` at `-t 4`, `ll8` at `-t 8` and later `-t 8,0` | `ll1` at `-t 1,0`, `ll4` at `-t 4,0`, `ll8` at `-t 8,0` (`ITH=1` for `-t N,1`). The arm checks `Threads.nthreads(:default)` |
| Team evidence: two atomic counters added to library code (phases, inline phases) | No library change. Three records (below): final-state hashes against `ll1`, CPU seconds per Julia thread, wall per MCS |
| Cases in four files: `lockless.jl` (sort, foam, act), `kin576.jl` (foam576), `scale/scale.jl` (act576, act576s, rods576) | One file, `tier2.jl`, with cases sort, foam, act, act576s, act576, rods576. `foam576` (kin576) is not ported: the plan does not list it |
| Negative control for act (200²): none | `stale64` (volume and surface one phase stale, the scale pass's control): **new** |
| Rods: `edges(chain)`, `@relations` | `links(chain)`, `@neighborhoods` (D-394. The old names now fail at build time) |
| Stale wrapper: positional `CPMFunction(…, f.reads)` (15 fields) | `CPMFunction` has 14 fields since D-389 (no `reads`). The copy is built from `fieldnames` with ΔH replaced, so a later field change does not break it silently |
| GG runs: `kinetics.jl` `run_one`, and a separate `stale_run_one` | `gg_run`: `run_one` copied verbatim (kinetics.jl:112-194 at f18399268), with the stale snapshot as an option. The snapshot is read back from `integ.p.vsnap`, not asserted identical |
| `abwait.sh` before each Julia run | None. `ab.sh` pauses `suites` with `--wait`, so a suites task that waits for `ab` would deadlock |
| — | Every run also records `fhash` (FNV-1a of the final ownership and volume column, exact in a Float64) and `vol_col_err` |
| — | One process per thread count runs several cases and arms. A failing (case, arm) is logged as `FAILED` and the next one runs |

Unchanged: seed sets (seq and every `ll` arm 1_000_000 + i, seq2 2_000_000 + i, stale
4_000_000 + i, stale64 6_000_000 + i, lag10 7_000_000 + i); MCS counts, burn-in, lags and
observables; the statistic and the verdicts (`kinetics.jl` `compare`, called as it is);
seed counts (GG 256, act 1024, 576² 64, lag10 32).

## Recording that the team path ran

The plan asks for the phase counters' role without library code. On KA 0.10.9, PoCL runs a
launch of at most 8192 work items (32 workgroups of `BLOCK_GROUP` = 256) on the calling task,
unless its sampled serial time reaches 4 µs (`src/pocl/compiler/execution.jl:487, 903-915`,
`src/pocl/pocl.jl:104`). Every case here has at most 21 workgroups per phase (144²: 2;
200²: 3; 576²: 21), so whether a phase is threaded depends on timing. Records:

1. **Hashes (primary).** Draws are counter-based (key, MCS, block, index), so a threaded run
   whose every launch stayed on the calling task repeats `ll1` bit for bit with the same
   seed. If `ll4`/`ll8` and `ll1` differ seed by seed, concurrent work items changed a
   decision: the team ran, with real races. The compare summary prints
   `team path ran: ll4 differs from ll1` with the count of equal seeds. If all seeds are
   equal, the threaded arm tested nothing for that case.
2. **CPU per Julia thread** over an arm's seeds (`/proc/self/task/<tid>/stat`; meta
   `workers_frac`, `workers_busy`, `cpu_by_thread`). For GG and rods the other threads are
   idle unless a team runs (or ThreadTeams spins after one). **Act is confounded**: its
   `@after_mcs` site phase runs on Polyester `@batch` (`lib/LatticeFields/src/exec.jl:324`),
   whose workers spin on the same threads.
3. **Wall per MCS** of `ll1`, `ll4`, `ll8` (meta `wall_per_mcs_mean`). Informational: it is
   not an A/B, and the kinetics cores are shared with other work.

The meta also records the layout (`nblocks`, `workgroups`, `team_width_cap`, `pocl_rule`,
`serial_pass`), `ka` and `cpu_compute_units` (`KernelInterface.multiprocessor_count(CPU())`,
`-1` on KA 0.9), and the PoCL environment variables (`run.sh` unsets them).

`ll1` and vectorization (plan fact 3): `run.sh base` runs `seq` and `ll1` on main (KA 0.9,
32 seeds, sort/foam/act). If CAND's `ll1` hashes equal BASE's `ll1` seed by seed, then PoCL
on one thread reproduces KA 0.9's block order exactly, with no vectorization effect. If
they differ, the cause is open (order, or last-bit math in SPIR-V `exp`). The statistics
then decide (`ll1/cb09`, `ll1/seq`). Read `seq(base)~seq` first: if the sequential path
already differs between the trees, the `ll1` hash comparison says nothing.

## Commands

All from any directory. Each part is one pueue `suites` task. Queue them as separate tasks,
not `all`: `ab.sh` waits for a running suites task to end, so one 5 h task would hold
off every A/B.

```bash
# smoke (all code paths, 2-4 seeds, few MCS; -t 4 replaces -t 8; outputs in out-smoke*/)
SMOKE=1 bash /tmp/ka010/tier2/run.sh small
SMOKE=1 bash /tmp/ka010/tier2/run.sh scale
SMOKE=1 bash /tmp/ka010/tier2/run.sh base
SMOKE=1 bash /tmp/ka010/tier2/run.sh compare
#   quickest single check: SMOKE=1 CASES=sort bash /tmp/ka010/tier2/run.sh small

# full
pueue add -g suites -l ka010-tier2-small   -- bash /tmp/ka010/tier2/run.sh small
pueue add -g suites -l ka010-tier2-scale   -- bash /tmp/ka010/tier2/run.sh scale
pueue add -g suites -l ka010-tier2-base    -- bash /tmp/ka010/tier2/run.sh base
pueue add -g suites -l ka010-tier2-compare --after <the three ids> -- bash /tmp/ka010/tier2/run.sh compare
# means ± SE: out/means.md; every comparison: out/compare_all.log (summary at its end)
```

Each Julia process is
`timeout -s KILL <s> taskset -c 0-11,16-27 ~/potts-queue/julia-scoped.sh --startup-file=no -t <n>,0 --project=<checkout>/benchmark tier2.jl run <cases> <out> <arms…>`.
Timeouts are 4 h per process (1.5 h in smoke). Prerequisite: both benchmark environments
are instantiated and precompiled (machine-checks step 0).

Processes per part (full): `-t 8,0` seq seq2 neg ll8 · `-t 4,0` ll4 · `-t 1,0` ll1 ll1b.
In smoke the first process runs at `-t 4,0` with ll4, and there is no separate ll8 process.

## Expected wall time [I] (estimates, not measured)

From the KA 0.9 meta files (`wall_total_s`) plus load and compile. PoCL speed on these
cases is unknown, so allow ±50 %.

| Part | Processes | Estimate |
|---|---|---|
| small | t8: seq arms about 12 min, ll8 about 33 min (act 24) · t4: ll4 about 45 min (act 37) · t1: ll1 about 35-45 min (act 1024 seeds × 1500 MCS) | about 2-2.5 h |
| scale | t8: seq arms about 30 min (rods lag10 9 min), ll8 about 33 min · t4: ll4 about 40 min · t1: ll1 about 50 min | about 2.5-3 h |
| base | one t1 process, 32 seeds × 3 cases × 2 arms | about 10-15 min |
| compare | one t1 process | about 5 min |
| smoke, all parts | 6 processes, mostly load and compile | about 25-45 min |

The full total is about 5-6 h, above the plan's 2-4 h. The extra comes from `ll1` (one
thread over every seed, about 1.5 h) and `ll4` at 576² (not in the original scale pass). To
cut it, run `T2_SEEDS=512` for act: the GG figures are unchanged.

## Pass criteria (accepted by the coordinator 2026-12-16)

Per case, from the SUMMARY block of `compare_all.log`:

1. **Harness sanity.** `seq2/seq` PASSes every observable. `seq/seq09` PASSes every
   observable (the model and SequentialCPM on this tree match the November data; required
   before `cb09`/`ll809` are used as references).
2. **Negative control fails.** At least one observable FAILs for `neg/seq` (sort/foam
   `stale`, act/act576/act576s `stale64`, rods `lag10`). The new act-200² `stale64` has no
   KA 0.9 result to anchor it.
3. **Team path ran.** For `ll4` and `ll8`, the final-state hash differs from `ll1` on (nearly)
   every seed. A case where they are all equal is **not tested** for lockless concurrency.
4. **Lockless adds nothing (the D-370 bar).** `ll4/ll1` and `ll8/ll1` PASS every observable.
   This is the port's form of the original "ll vs cb".
5. **One thread is exact.**
   - `ll1b` equals `ll1` on every seed (one-thread repeatability, as D-370 states).
   - `ll1/cb09` PASSes every observable: PoCL on one thread has the kinetics of KA 0.9's
     exact checkerboard.
6. **Bookkeeping.** `vol_col_err_max` = 0 in every meta.
7. **Against `seq`, read with care.** The plan's literal bar, "every observable inside the
   margin vs `seq`, and `ll1` = `seq` within the bar", **will fail on Act from the
   checkerboard's own kinetic gap**, which D-370 accepted:
   - KA 0.9 `cb/seq` was act msd 1.073 (UNDECIDED, 200²);
   - act576 msd 1.063 (FAIL) and pers 1.048 (UNDECIDED);
   - act576s msd 1.041.

   Accepted bar: act may miss vs `seq`, but it must not be worse than KA 0.9 by more than
   the margin. The SUMMARY line "vs seq, port | KA 0.9 vs seq09" gives, per observable,
   `ll1/seq`, `ll4/seq` and `ll8/seq` beside KA 0.9's `cb09/seq09` and `ll809/seq09`. It
   prints `WORSE: <arm>` when the arm's distance from 1 exceeds the larger KA 0.9 distance
   by more than the observable's margin (point estimates of the ratio of means). GG and
   rods should pass against `seq` outright, as they did on KA 0.9.

## Uncertain points (not compiled; first smoke will tell)

- **The GG `stale` control keeps a host `Vector` in `p`.** The `PottsProblem` docstring says
  that `p` is isbits (`problem.jl:47`), but no check enforces it (no `isbits` test on `p`
  in CorePotts). `init` adapts `p` to the backend (`problem.jl:1215`, `_to_backend`). For
  `Array` this should be the same array, and the code reads `integ.p.vsnap` back in either
  case. `SequentialCPM` runs on the host (`problem.jl:1690-1700`, `sequential.jl`), so no
  PoCL kernel sees the vector. The original did the same.
- **The stale wrapper on DSL models** (`stale64`, `lag10`): ΔH sees cell columns as a custom
  `AbstractArray` (`StaleArr`). This worked on c21452a19. Since D-389 the generated code no
  longer emits read sets. If it now calls a method typed on `Matrix`/`Vector` for
  `anchor`/`m1`/`m2` or `volume`/`surface`, the stale arms fail (logged as `FAILED`, other
  arms unaffected). Only `SequentialCPM` uses it, so there is no SPIR-V issue.
- **WortelActG and Rods compile on PoCL** (Global() serial pass; `links`/`angles` reads):
  these are covered by the branch's tests and CI for comparable models, not by this exact
  model.
- **`proposal = Moore(1)` passed to the algorithm for a DSL model that declares the same
  proposal** (act, as in the original and in `benchmark/kinetics/act.jl:27`): it worked
  before.
- **Julia 1.13 `-t 4` means `-t 4,1` [I]** (the manual: from 1.12 one interactive thread
  is added unless `-t1`). The port uses `-t N,0` explicitly, as the original scale pass
  did.
- **`os_tid()` uses `syscall(186)`** (x86_64 `gettid`). `CLK_TCK` comes from
  `sysconf(_SC_CLK_TCK = 2)`. Both are Linux x86_64 only.
- **`table.py`** was run read-only on the old outputs and reproduced the old README's
  tables. It is the only file that was executed.

## APIs called, and where they were verified (CAND f18399268 unless noted)

| Name | Where |
|---|---|
| `kinetics.jl`: `NMCS, EVERY, BURN, CHECKPOINTS, LAGS` | benchmark/kinetics.jl:24-28 |
| `MARGIN`, `CASE_OBS` (mutable Dicts) | kinetics.jl:33, :36 |
| `case_state`, `nchanged`, `snapshot`, `minimage` | kinetics.jl:65, :73, :83, :110 |
| `outfile`, `load`, `compare(out, case, arm, ref)` (rows: verdict at index 8) | kinetics.jl:196, :215, :226-269 |
| `run_one` (copied into `gg_run`) | kinetics.jl:112-194 |
| PROGRAM_FILE guard (include is inert) | kinetics.jl:271 |
| `include("models.jl")` | kinetics.jl:21 |
| models.jl: `kindidx`, `graner_temperature`, `GRANER`, `graner_params`, `graner_state` | benchmark/models.jl:6, :12, :13, :16, :24 |
| `using CorePotts: contact_delta, volume_delta` | models.jl:4 |
| CorePotts exports `Lattice`, `Moore`, `initial_state`, `CPMFunction`, `SequentialCPM`, `CheckerboardCPM`, `PottsProblem`, `init`, `step!`, `remake`, `ownership` | lib/CorePotts/src/CorePotts.jl:27-49 |
| `contact_delta`, `volume_delta` (public) | CorePotts.jl:62 |
| `CPMState(ownership, cell, site, model, history)` (5 positional fields) | lib/CorePotts/src/model.jl:39-45 |
| `CPMFunction`: 14 fields, `delta_H` first, keyword constructor | model.jl:366-381, :383-397 |
| `remake(prob; f, tspan, seed)` | lib/CorePotts/src/problem.jl:434-437 |
| `init(...; save_start, save_end, save_everystep)` | problem.jl:606, :761 |
| `p` adapted at init | problem.jl:1215 |
| integrator fields `cache`, `f`, `p`, `state` | problem.jl:659-668 |
| `CheckerboardCache` fields `layout`, `reach`, `serial`, `launch` | lib/CorePotts/src/checkerboard.jl:295-318 |
| `BlockLayout` fields `k`, `nblocks`, `base` | checkerboard.jl:54-60 |
| `BLOCK_GROUP` = 256 | checkerboard.jl:364 |
| `_serial_pass(sl, f)` | checkerboard.jl:449-450 |
| every phase is one launch | checkerboard.jl:471-479 |
| moment columns `anchor`, `m1`, `m2` | lib/CorePotts/src/geometry.jl:125-133 |
| Potts re-exports CorePotts; `@potts_model` | src/Potts.jl:73-76 |
| `kind` | Potts.jl:177 |
| `@neighborhoods` (and `@relations` refused) | src/macro.jl:10, :263-278 |
| `links(rel)` (and `edges` refused) | src/vocabulary.jl:2351; macro.jl:1860-1866 |
| `angles(rel)` binds `curvature` | macro.jl:1848-1853 |
| `Global()` | vocabulary.jl:1877 |
| `@relationship chain(cell, cell) ordered = true` and `:chain => links` in the operating point | test/gpu_tests.jl:879, :895 |
| WortelAct body (WortelActG = it + Global veto) | lib/PottsModels/src/wortel_act.jl:55-89 |
| `PottsProblem(sys, [ownership => σ, kind => …, :λ_act => …], tspan; seed)` | benchmark/kinetics/act.jl:27 |
| KA 0.10.9: `KernelAbstractions.KernelInterface` exported | ~/.julia/packages/KernelAbstractions/ZAnqr/src/KernelAbstractions.jl:18-20 |
| `KI.multiprocessor_count(::POCLBackend)` | src/pocl/backend.jl:258 |
| compute units = min(device CUs, nthreads(:default)) | src/pocl/pocl.jl:90 |
| PoCL thread env vars | src/pocl/nanoOpenCL.jl:838-856 |
| team rule | src/pocl/compiler/execution.jl:487, :903-915 |
| `Threads.@threads :static` from thread 1, one task per default thread | Julia 1.13.4 base/threadingconstructs.jl:182-200 |

On BASE (main 671740081) the CorePotts names above are the same: the branch's diff in
`checkerboard.jl` is only the deep-copy method and `KernelInterface.zeros`.

## Commands not run (coordinator hold)

```bash
SMOKE=1 CASES=sort bash /tmp/ka010/tier2/run.sh small   # about 10 min: compile check of GG and the team records
SMOKE=1 bash /tmp/ka010/tier2/run.sh small && SMOKE=1 bash /tmp/ka010/tier2/run.sh scale \
  && SMOKE=1 bash /tmp/ka010/tier2/run.sh base && SMOKE=1 bash /tmp/ka010/tier2/run.sh compare
```
