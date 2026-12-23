# Ensemble probe after D-406: CPU and ROCm `EnsembleProblem`, and batched `:wg` replicas

Probe only. Main `2c6646b98` (#328), worktree `spike-ensemble-gpu` left clean. Machine
rocm-pc: Ryzen AI Max+ 395 (16C/32T Zen 5), Radeon 8060S (gfx1151, 40 CUs), Julia 1.13.4,
KernelAbstractions 0.10.9, AMDGPU 2.13.1, GPUToolbox 3.10.0, SciMLBase 3.61.0, ThreadTeams
2.0.1. Run 2026-12-22 11:39–13:35 EST, after CI run 51099347294 freed the PC.

## Executive summary

1. **Today's ROCm ensembles are capped by HIP hardware queues, not by `_device_wait`.**
   After D-406 a small-lattice trajectory is one single-workgroup launch per MCS (one CU
   of 40). `EnsembleThreads` gives each task its own stream. HIP maps streams onto
   `GPU_MAX_HW_QUEUES` = 4 HSA queues by default. Measured aggregate speedups over one
   trajectory:
   - Default queues: 3.6–4.1× at 4 threads, 3.4–6.3× at 8–32 threads when R > t.
   - Environment variable `GPU_MAX_HW_QUEUES=16` with 8–16 threads: 6.0–8.0× on the fused
     cases, 4.9–5.6× on the unfused `gg_288` and `fortuna_80`. Raising the queue limit is a
     low-risk fix with no code change (+10–71% at t=16, R=64).
   - The variable must be in the environment before `using AMDGPU`. Set from Julia after
     AMDGPU loads, it has no effect (4.43× vs 4.85× unset vs 8.23× set first, GG72 t=8
     R=32).
   - The hardware keeps about 8 queues resident. With 16 or 32 streams the extra queues are
     time-sliced (kernel p99 3.6–6.3 ms against a 0.21 ms median), so throughput stays near
     8×. t=32 with 32 queues is slower than t=16 with 16.
2. **`_device_wait` no longer spins** (AMDGPU 2.13 / GPUToolbox 3.10: a short poll, then a
   worker thread), and a warm solve waits only at trajectory end. D-273's "waiting
   trajectory spins" premise is stale. The host threads are still busy, though: the ROCm
   ensemble processes average 5.9 / 11–12 / 18–22 cores at t = 8 / 16 / 32.
   Likely cause (hypothesis, unprofiled): HIP's dispatch waiting for space in a full AQL
   queue while the host runs ahead.
3. **Batched `:wg` replicas (one workgroup per replica, one launch per MCS) are the large
   win, for sweep-dominated small lattices.** The prototype reuses each replica's own
   `init` and its converted launch arguments, and runs the unchanged `block_stay!`,
   generated `delta_H`/`commit!` and re-centering. Results:
   - **Graner–Glazier 72²:** 393,866 MCS/s at R = 160 (0.49 ns/site·MCS). That is 83× one
     trajectory, 10.2× the best `EnsembleThreads`, and 1.79× the best CPU (32-thread
     `SequentialCPM`).
   - **Compartments 100²:** 96,860 MCS/s at R = 160. That is 69× one trajectory, 8.9× the
     best `EnsembleThreads`, and 1.31× the best CPU.
   - **Zajac 150²:** 10,129 MCS/s (3.7× streams), but only 0.44× the CPU. Its 192-VGPR kernel
     fits one workgroup per CU, so it saturates at R = 40.
   - **Not batched in the prototype:** models with field, site or lifecycle phases run those
     phases once per replica. They stay launch-bound: OpenVT 4.6×, Merks2008 5.4× and Wortel
     49× one trajectory.
   - **Correctness:** 0 B per warm step and status 0 throughout. Order-independent controls
     are bitwise equal to solo runs in 16 of 16 replicas. Per-replica `p` works.
4. **CPU ensembles are near-optimal as they are.** `SequentialCPM` `EnsembleThreads` scales
   13–15× on 16 cores and gains another 15–29% from SMT at 32 threads on most cases
   (Fortuna +6%, Merks2008 −6%; GG72 219,951 MCS/s, 0.88 ns). Nested PoCL/ThreadTeams launches inside `Threads.@threads` run inline
   on the trajectory's thread, with 0 B per warm step and no cross-task contention.
   `CheckerboardCPM` in a CPU ensemble is 1.4–1.9× slower per site than `SequentialCPM`.
5. **No-go:** batched per-phase launches (design C-c) for large unfused lattices
   (`gg_288` 0.71×, `fortuna_80` 0.34× of streams with raised queues), and integrator or
   launch-argument reuse across trajectories (setup is ≲ 5 ms per trajectory).

**Answer to Q1:** CPU ensembles: yes, near-optimal; run with all 32 threads. ROCm
ensembles: no. There is one quick fix today (raised HW queues, with device concurrency
capped near 8), and one structural change worth a design item (batched `:wg` replicas for
small fused lattices, with batched phases next).

## 1. Method

- **Harness** (`/tmp/ensemble-probe/`):
  - `s1_ens.jl`: today's `solve(EnsembleProblem(prob), alg, ens; trajectories = R)`, with no
    new code.
  - `variants/batched_wg.jl`: the prototype.
  - `s1_alloc.jl`: allocations inside `Threads.@threads`.
  - `hwq_env.jl`: whether `GPU_MAX_HW_QUEUES` set from Julia takes effect.
  - `prof.sh`: rocprofv3 from the artifact.
- **Cases** come from `benchmark/gate.jl` `cases(T)`, unchanged: `Float32` on ROCm,
  `Float64` on the CPU. One case is added, `gg_288` (GG tiled 4 × 4, 1296 blocks: unfused).
  `fortuna_80` is the 3D unfused case.
- **Rates.** Warm steady state is the marginal cost (w(N2) − w(N1)) / (N2 − N1) of whole
  ensemble solves, with N1 = N2/4 and N2 set by a 0.6 s (ROCm) or 1.0 s (CPU)
  single-trajectory budget. Each point is the minimum of 2 solves. Setup is the intercept.
  "Aggregate MCS/s" sums over trajectories. "ns/site·MCS" = wall / (R · N · sites).
  Batched rows are the minimum of 3 timed blocks of 200 MCS (100 for the large cases),
  `step` then `AMDGPU.synchronize()`.
- **Host rules followed:**
  - Every run went through `wait_and_lock` (CI, `ab` and `suites` idle), then the builders'
    probe lock (`/tmp/potts-probe-bench.lock`).
  - Every run used `julia-scoped.sh` (40G), `taskset` and `timeout -s KILL`, with
    `HSA_OVERRIDE_GFX_VERSION` and `JULIA_AMDGPU_DISABLE_ARTIFACTS` unset.
  - Phase A (ROCm, ≤ 8 threads) ran on CPUs 12-15,28-31 with `gate.lock` shared.
  - Phase B (CPU sweeps and ROCm t ≥ 16) ran with `gate.lock` exclusive. CPU t=16 used
    cores 0-15 (one thread per physical core); t = 24 and 32 used 0-31. No Kaimon.
- **Limits:**
  - Single processes, not paired A/Bs.
  - Small effects (< ~10%) between rows are within noise. Example: compartments t=8 reads
    3.55× at R=8 but 5.32× at R=32.
  - Batched rows repeat to 0.1% (GG72 R=160: 393,866 and 393,887 in separate processes).
  - CPU `SequentialCPM` and device `CheckerboardCPM` are different algorithms (D-271,
    P6.0bl), so equal MCS/s is not equal science.
  - K2 (S-a) and K3 (S-b census) of P6.0bj were not run.

## 2. Stage 0: audit of today's path (details: `stage0_audit.md`)

- **Trajectory mapping.** Trajectory i = `remake(prob; replica + i)`, a full `init` →
  `solve!` → `PottsSolution`. `EnsembleThreads` = SciMLBase `tmap` = `Threads.@threads`:
  `nthreads()` tasks, each a contiguous chunk of trajectories.
- **Device waits.**
  - A warm device `step!` only enqueues. D-406: one `fused_mcs_kernel!` launch of G ≤ 640
    items for ≤ 640 blocks.
  - Waits happen at `_finish!` and the final save only.
  - `_device_wait` → `AMDGPU.synchronize()` → `GPUToolbox.cooperative_wait`: 32 busy + 224
    yielding polls, then a blocking `hipStreamSynchronize` on one of 4 wait-worker threads.
- **Streams and memory.**
  - AMDGPU streams are per task (pooled) and created with flags 0.
  - Allocation is stream-ordered (`hipMallocFromPoolAsync` / `hipFreeAsync`); copies use
    `hipMemcpyWithStream`. So nothing in a trajectory forces a device-wide sync.
- **CPU nesting.** Inside `Threads.@threads`, `jl_in_threaded_region() ≠ 0`, so ThreadTeams
  runs every PoCL host-kernel launch and LatticeFields host loop on the calling task.
  There is no pool contention, and a CPU `CheckerboardCPM` trajectory is a one-thread
  checkerboard.
- **Integrator reuse.** `reinit!` cannot change the replica: `PottsIntegrator.key` is
  `const`. Reuse across trajectories would need a new API.

## 3. Stage 1: measured `EnsembleProblem` on main

Summary, the best aggregate MCS/s per method family (ns/site·MCS) [config, R]. Full per-R
tables: `tables.md`.

| case | sites | CPU Seq | CPU CB | ROCm Serial | ROCm Threads, default queues | ROCm Threads, `GPU_MAX_HW_QUEUES` | ROCm Batched | batched / best CPU | batched / best streams |
|---|---|---|---|---|---|---|---|---|---|
| graner_glazier_72 | 5,184 | 219,951 (0.88) [t32, R32] | 119,184 (1.62) [t32] | 4,755 (40.6) | 33,846 (5.70) [t8, R8] | 38,546 (5.00) [t8, R32] | **393,866 (0.49)** [:wg, R160] | 1.79× | 10.2× |
| compartments_100 | 10,000 | 74,211 (1.35) [t32] | 49,426 (2.02) [t32] | 1,430 (69.9) | 8,754 (11.4) [t16, R64] | 10,897 (9.18) [t16] | **96,860 (1.03)** [:wg, R160] | 1.31× | 8.9× |
| wortel_act_100 | 10,000 | **146,746 (0.68)** [t32] | – | 2,538 (39.4) | 14,465 (6.91) [t16] | 18,878 (5.30) [t16] | 117,936 (0.85) [:wg, R256] | 0.80× | 6.2× |
| openvt_monolayer_100 | 10,000 | **150,596 (0.66)** [t32] | – | 6,747 (14.8) | 33,418 (2.99) [t16] | 50,819 (1.97) [t8] | 31,074 (3.22) [:wg, R160] | 0.21× | 0.61× |
| zajac_150 | 22,500 | **23,194 (1.92)** [t32] | 16,190 (2.75) [t32] | 350 (127) | 1,938 (22.9) [t16] | 2,707 (16.4) [t8] | 10,129 (4.39) [:wg, R160] | 0.44× | 3.7× |
| merks2008_202 | 40,804 | 3,024 (8.11) [t16] | – | 2,017 (12.2) | 7,926 (3.09) [t8] | **12,135 (2.02)** [t16] | 10,928 (2.24) [:wg, R160] | 3.6× | 0.90× |
| gg_288 (unfused) | 82,944 | **12,781 (0.94)** [t32] | 7,651 (1.58) [t32] | 2,782 (4.33) | 11,409 (1.06) [t16] | 12,546 (0.96) [t16] | 8,904 (1.35) [C-c, R64] | 0.70× | 0.71× |
| fortuna_80 (3D, unfused) | 134,400 | 3,827 (1.94) [t32] | – | 847 (8.78) | 3,008 (2.47) [t8] | **4,601 (1.62)** [t16] | 1,569 (4.74) [C-c, R64] | 0.41× | 0.34× |

### 3.1 ROCm `EnsembleThreads`, the D-273 path

Speedup over one trajectory (aggregate / solo) by threads t and HW queues (R ≥ t):

| case | t=4 | t=8 | t=16 | t=32 | t=8, HWQ=16 | t=16, HWQ=16 | t=32, HWQ=32 |
|---|---|---|---|---|---|---|---|
| graner_glazier_72 | 3.9–4.0 | 5.0 (7.1 at R=8) | 5.5–6.2 | 4.7–5.5 | 7.0–8.0 | 7.8–7.9 | 6.2–7.5 |
| compartments_100 | 4.0–4.1 | 3.6–5.3 | 4.8–6.3 | – | – | 7.8–7.9 | 6.0 |
| openvt_monolayer_100 | 4.1 | 4.4 | 5.1 | 4.8–4.9 | 7.4–7.5 | 6.6–6.8 | 4.3–4.4 |
| zajac_150 | 3.8–4.0 | 3.9–4.2 | 4.8–5.7 | 4.7–4.9 | 7.8–7.9 | 7.1–7.8 | 5.3–5.5 |
| merks2008_202 | 3.7–3.8 | 3.7–3.9 | 3.4–3.6 | – | – | 6.0 | 5.1–5.3 |
| gg_288 | 3.8–3.9 | 3.8–3.9 | 3.8–4.4 | – | – | 4.9 | 4.8 |
| fortuna_80 | 3.6 | 3.4–3.7 | 2.8–3.5 | – | – | 5.5–5.6 | 5.1–5.3 |

- **D-273's 2.6× plateau (OpenVT 1400², before D-406) does not appear on these cases.**
  With 4 threads every case runs about 4×, including the unfused `gg_288` and
  `fortuna_80`. The new ceiling is the HW queue count.
- **rocprofv3 (`profiles_summary.txt`):**
  - GG72 t=8: 8 streams on 4 HSA queues, throughput-equivalent concurrency 3.6.
  - With `GPU_MAX_HW_QUEUES=16`: 8 queues, concurrency 7.6 (84% of the time at 8).
  - t=16 / HWQ=16: 16 queues active but concurrency 7.2, with mean kernel time 384 µs
    against a 207 µs median (p99 6.3 ms).
  - t=32 / HWQ=32: concurrency 7.1, p90 3.6 ms.
  - So about 8 queues run at once and the rest are time-sliced.
  - The fused kernel's duration does not change with concurrency (about 203 µs).
- **Default queues with R > t lose more** (GG72 t=8: 7.1× at R=8, 5.0× at R=32/64). The
  no-env control of `hwq_env.jl` repeats 7.0–7.7× at R = t = 8. Hypothesis (unproven): at
  a trajectory boundary, one stream's blocking end-of-run copy waits behind another
  stream's deep backlog on a shared HSA queue. Raised queues remove the effect (8.0×). The
  profiler perturbs this case (3.6× even at R = 8), so traces are cited only for
  raised-queue comparisons.
- **`GPU_MAX_HW_QUEUES` must be set before AMDGPU loads** (`hwq_env.jl`, GG72 t=8 R=32,
  where the default loses): unset 4.85×; `ENV` set before `using AMDGPU` 8.23×; set
  after `using AMDGPU` but before the first stream 4.43× (no effect). HIP reads it when
  AMDGPU initializes, so a `CorePottsAMDGPUExt.__init__` cannot set it. (An R = t = 8 run
  could not tell the cases apart: 7.0–7.7× unset, 7.97× early, 7.44× late.)
- **Setup per trajectory** is ≲ 5 ms (intercepts of ±0.1 s over 64 trajectories). The
  batched prototype's 256 `init`s took 0.03–0.24 s. Neither matters for runs of ≥ 100 MCS.
- **Other observations:**
  - Allocations: 0 B per warm `step!` inside 16 concurrent tasks (ROCm and CPU).
  - `EnsembleSerial` leaves 7 µs between fused launches (95% busy on GG72): one trajectory
    keeps its CU busy.

### 3.2 CPU ensembles

- **`SequentialCPM` scaling.**
  - At t=16 (one thread per core): 13–15× one thread. Merks2008 reaches 8.5–9×; its
    lone run threads the field loops.
  - At t=32: +15–29% over t=16 (GG72 +24%, compartments +29%, `gg_288` +27%, Zajac +22%),
    except Fortuna (+6%) and Merks2008 (−6%, field-bound).
  - t=24 falls in between.
  - R = 2t is 3–10% below R = t on some cases; this is untested further.
- **`CheckerboardCPM` per thread** is 1.4–1.9× slower than `SequentialCPM` (GG72 t=16:
  98,890 vs 177,038). Its 64 phase launches per MCS run inline on one thread.
- **Allocations and contention.** 0 B per warm step in 16 concurrent tasks, both
  algorithms. No PoCL queue fallback was seen.

## 4. Stage 2: batched `:wg` prototype (`variants/batched_wg.jl`)

### 4.1 Design (AoA, "array of converted arguments")

- **Per-replica state.** Each replica r is an ordinary
  `init(remake(prob; replica = prob.replica + r), CheckerboardCPM(); backend)` with its own
  arrays.
- **Stacked arguments.** The cache already holds the sweep's run-constant arguments,
  converted once (`cache.args.once`): an isbits `NamedTuple` of device pointers, RGFs,
  layout and key. The R of them go into one `ROCArray`, and the R converted `p` into
  another.
- **`bfused!`** is `fused_mcs_kernel!`'s body with `r = @index(Group, Linear)`. It runs R
  workgroups of the solo G in one launch per MCS. `block_stay!`, `_drawn_offset` and
  `_between_sweeps!`, and with them every generated function, run unmodified.
- **`bphase!`/`brecenter!`** are the C-c form: ndrange (nblocks, R) per phase, for lattices
  over 640 blocks.
- **Unbatched entries.** Model phases and the lifecycle run per replica from the same task.
- **D-046:** no new type encodes model content (the array's element type is the existing
  converted-arguments type).

### 4.2 Results (R sweep; full rows in `tables.md`)

| case | G (blocks) | VGPR solo / batched | saturates at R | best aggregate | × solo | per-replica penalty at R=1 |
|---|---|---|---|---|---|---|
| graner_glazier_72 | 96 (81) | 57 / 72 | 160 | 393,866 MCS/s | 83× | 1.02× |
| compartments_100 | 160 | 95 / 94 | 160 | 96,860 | 69× (103× batched R=1) | 1.48× |
| wortel_act_100 | 160 | – | ≥ 256 (per-replica Act phase) | 117,936 | 49× | 1.25× |
| zajac_150 | 352 | 192 / 192 | 40 (1 WG per CU) | 10,129 | 29× | 1.14× |
| merks2008_202 | 640 (625) | – | 32 (per-replica field steps) | 10,928 | 5.4× | 1.30× |
| openvt_monolayer_100 | 160 | – | 32 (per-replica lifecycle) | 31,074 | 4.6× | 1.08× |

- **Above saturation** a second wave of workgroups costs a step: GG72 drops from 393,866
  at R=160 to 340,515 at R=256. Batches should be sized in multiples of the resident
  workgroup count (G and VGPR dependent: 160 for GG72 and compartments, 40 for Zajac).
- **One launch vs per-phase launches** on small lattices (GG72 R=128): fused 363,704 vs
  C-c 100,603 MCS/s (3.6×). Zajac R=128: 8,616 vs 7,999.
- **Unfused lattices (C-c).** `gg_288` R=64 reaches 8,904 against streams with raised
  queues 12,546. `fortuna_80` reaches 1,569 against 4,601. Streams already fill the GPU
  there; no gain.
- **Counters** (rocprofv3, `P6`/`P7`):
  - R=1: occupancy 0.23 / 0.39 / 0.86% (GG72 / compartments / Zajac), GL2 hit 96–98%.
  - R=64: occupancy 23% (compartments) and 27% (Zajac); GL2 hit falls to 65–73%, as 64
    working sets spill the 2 MB L2 into MALL.
- **Memory.** Free device memory moved by < 0.5 GiB for 64 Fortuna replicas (63.68 →
  63.26 GiB). R > 160 is limited by workgroup residency, not memory, on these lattices.
- **Allocations and status.** Warm batched MCS: 0 B; status 0 and volume recounts
  correct in every row.

### 4.3 Correctness (`A6_bwg_equiv`, 16 replicas × 40 MCS, against solo `init` + `step!` on ROCm)

- **Order-independent controls are bitwise equal.** GG with λ = 0: 16/16 replicas;
  compartments: 16/16; OpenVT monolayer: 16/16. The constant-address-space variant also
  gave 16/16.
- **Volume-coupled models are statistically equal.** GG72 matched 15/16 and Zajac 11/16
  bitwise; solo reruns repeated 4/4. Accepted copies per MCS: GG72 298.1 ± 4.2 vs 298.0 ±
  4.2; Zajac 441.3 ± 3.6 vs 441.0 ± 3.8. This is the D-271/D-370 contract (device runs are
  not repeatable when copies read cells other work items write). The batched kernel's
  different workgroup timing changes race outcomes.
- **Heterogeneous `p`** (a `prob_func` changing T per replica, through `ps[r]`): accepted
  per MCS rises monotonically 183 → 399. Replicas 1 and R equal their solo runs exactly.

### 4.4 Why the batched kernel costs up to 1.5× per replica

- **Cause: a private copy of the argument struct.** `bfused!` keeps a private 456-byte
  copy of the per-replica struct (`alloca [57 x i64]`, 464 B scratch, SGPR spills 66 /
  194 / 385 for GG72 / compartments / Zajac). The solo kernel reads the same struct in
  place from its byref kernarg (0 scratch). Everything is inlined in both kernels.
- **The load address space does not matter.** Loading through the constant address space
  (`BATCH_CONST=1`) changed nothing.
- **Fix: a layout change.** Keep one shared struct in kernarg and offset per-replica
  arrays by `r` (strided batched arrays, the research doc's `ReplicaSlice`). This is not
  implemented. It is the first item of any GE2 design.

### 4.5 What breaks or stays easy

- **Easy:**
  - Seed-only and parameter sweeps (`ps[r]`, isbits `PottsParameters`).
  - R up to 256 and beyond (memory is ample).
  - Order-independent bitwise checks against solo runs.
  - `output_func` per replica after host copies.
- **Needs work:**
  - Batching phases. `SitePhase`, `FieldPhase` and `ConvertPass` all go through
    LatticeFields `Exec.launch!(backend, body, n, args)`, so one batched `launch!` (AoA
    over args, ndrange × R) covers them.
  - The lifecycle pipeline (per-stage arguments; the planner already runs one workgroup).
  - Per-replica stop predicates and status words.
  - Ragged capacity: one capacity per batch; types must match across replicas.
- **Cannot batch:** `HostPhase`, host lifecycle planner, host `DiscreteCallback`s, a
  `prob_func` that changes types. These stay on streams.

## 5. Quick wins tested on today's ensembles

| candidate | result | verdict |
|---|---|---|
| `GPU_MAX_HW_QUEUES` ≥ 8 (env, before AMDGPU loads) | 1.10–1.71× over default at t=16, R=64 (GG72 29.5k → 37.5k, Zajac 1.94k → 2.43k, Merks2008 7.1k → 12.1k, Fortuna 2.8k → 4.6k, `gg_288` 11.4k → 12.5k); 7.6× vs 3.6× concurrency in traces | **GO** |
| Device concurrency capped near 8 tasks | t=16/32 with 16/32 queues is no faster than t=8–16 with 16; t=32 default is 4.7–5.5× | **GO** (with the above) |
| Yielding vs spinning `_device_wait` | already cooperative; waits only at trajectory end | no change needed |
| Shared caches / pre-built launch args / `reinit!` reuse | setup ≲ 5 ms per trajectory; `key` is `const` | **NO-GO** now |
| CPU thread count | `SequentialCPM` best at all 32 SMT threads (+15–29% over 16) | **GO** (docs) |
| CPU `CheckerboardCPM` ensembles | 1.4–1.9× slower than `SequentialCPM` | use `SequentialCPM` on CPU |

## 6. Ranked recommendations

| # | recommendation | expected gain (measured) | risk | D-046 / single KA path | verdict |
|---|---|---|---|---|---|
| 1 | **Raise HIP HW queues for device ensembles**: `GPU_MAX_HW_QUEUES=8` (or 16) exported before Julia starts (runner, CI, `kaimon-julia.sh`, docs: GPU tutorial and the `EnsembleProblem` docstring). A package cannot set it once AMDGPU is loaded (measured). Cap concurrent device trajectories at about 8 (a device ensemble runs `min(nthreads, 8)` tasks), which also keeps host threads free. | 1.1–1.7× over today's t=16 default; 7.5–8× one trajectory on fused cases | Low. Docs and env only; the cap is a small `__solve` change. HSA queues cost some host memory. | No impact; no new kernel. Amends D-273's prose (the spin and 2.6× claims). | **GO** |
| 2 | **Docs for CPU ensembles**: `SequentialCPM` with `-t` = all SMT threads; CPU `CheckerboardCPM` ensembles are slower; nested KA is safe. | +15–29% vs 16 threads | None | None | **GO** |
| 3 | **Batched `:wg` ensembles for fused (≤ 640-block) lattices**, as a design item reframing GE1/GE2 (closer to GE6 with K = 1): batched sweep, then batched `Exec.launch!` for phases, then lifecycle. Start with the strided-layout fix (§4.4). | 6–10× best streams, 1.3–1.8× best CPU on sweep-dominated models (GG72, compartments); 0.44× CPU on Zajac | Medium. New ensemble algorithm, per-replica status/stop/output, a second sweep kernel unless solo becomes R = 1 of it (only after the §4.4 fix, or solo runs lose 1.0–1.5×). | D-046 clean (generic arrays of converted arguments, or `ReplicaSlice`). Single path: needs a ruling. Amends D-273 ("not done: batched") and builds on D-406. | **GO for a design + gated build** (gate: ≥ 1.3× best CPU on 2 gate models after batched phases) |
| 4 | Batched per-phase (C-c) for unfused lattices | 0.34–0.71× of streams | – | – | **NO-GO** |
| 5 | Reuse integrators or launch arguments across trajectories | ≲ 5 ms per trajectory | API change (`const key`) | – | **NO-GO** (revisit for runs < ~50 MCS) |
| 6 | Bound host run-ahead to free CPU (5.9–22 busy cores) | enables a CPU+GPU split (GE7); the batched path already uses 1 host thread | Low–medium | None | **Investigate** only if GE7 is pursued |

## 7. Unresolved and next steps

- Unverified mechanisms (hypotheses):
  - The head-of-line blocking that hurts default queues at R > t.
  - Where the host CPU time goes (HIP dispatch waits vs Julia scheduler).
  - The hardware basis of the ~8-queue residency (MES slots).
- Not measured:
  - Batched phases and lifecycle (OpenVT, Merks2008 and Wortel plateaus are
    per-replica-launch bound).
  - A strided-layout kernel.
  - GE7 (CPU-32 `SequentialCPM` beside a 1-thread batched GPU, sharing LPDDR5X).
  - K2/K3 of P6.0bj.
  - Metal and CUDA.
- Equivalence ran 40 MCS × 16 replicas only. A K1/K2 kinetics harness run (64 seeds)
  on batched replicas would be the acceptance check for a build.
- Single runs per configuration on a shared box. Decisions that depend on < 10% effects
  need `ab` lanes.

## Files

- `REPORT.md` (this file), `stage0_audit.md`, `tables.md` (every row, per case and R),
  `profiles_summary.txt`.
- Scripts: `common.jl`, `s1_ens.jl`, `s1_alloc.jl`, `hwq_env.jl`,
  `variants/batched_wg.jl`, `run.sh`, `prof.sh`, `phase{0,A,B,C,P}.sh`,
  `prof_analyze.py`, `tables.py`.
- Logs: `logs/*.log` (each with busy processes at start and end).
- Profiles: `profiles/P*` (rocprofv3 CSV) and `profiles/isa_*` (GCN/LLVM dumps of solo and
  batched kernels).
