# Stage 0: read-only audit of today's ensembles (main `2c6646b98`)

Sources read: `research/gpu-ensembles.md` (written 2026-10-06, before D-271/D-273/D-403/D-406),
D-273, D-406, ROADMAP P6.0bj, `lib/CorePotts/src/problem.jl` (ensemble `__solve`, `_step!`,
`_solve!`, `_finish!`), `checkerboard.jl` (`fused_mcs_kernel!`, `CheckerboardCache`,
`_fused_group`, `sync_launch!`), `launch_args.jl`, `transfers.jl` (`_device_wait`),
`checkpoint.jl` (`reinit!`), LatticeFields `exec.jl` (`launch!`), SciMLBase 3.61.0
`basic_ensemble_solve.jl`, AMDGPU 2.13.1 `hip/stream.jl`, GPUToolbox 3.10.0
`synchronization.jl`, KernelAbstractions 0.10.9 `pocl/compiler/execution.jl`,
ThreadTeams 2.0.1 `pool.jl`/`ranges.jl`.

## A. What an ensemble does today

- `solve(EnsembleProblem(prob), alg; backend)` → `EnsembleThreads()` on every backend
  (D-273). Trajectory `i` = `remake(prob; replica = prob.replica + i)` (`_ReplicaProbFunc`).
- SciMLBase `solve_batch(::EnsembleThreads)` → `tmap` → `Threads.@threads for i in 1:R`:
  `nthreads()` tasks, each a contiguous chunk of trajectories (homogeneous runs balance).
  `R == 1` or `nthreads() == 1` falls back to `EnsembleSerial`.
- Every trajectory is a full `init` → `solve!` → `PottsSolution`: its own device arrays,
  `CheckerboardCache`, launch-argument conversion (`_launch_args`), fused-group query
  (`_fused_group` → `_max_group`: a compile-cache lookup after the first), and at the end
  `_finish!` (count/status/track folds: a few small `to_host` copies) and the final save
  (a host snapshot of the state).
- Warm `step!` on a device only enqueues (D-406: one `fused_mcs_kernel!` launch per MCS for
  ≤ 640 blocks; per-phase launches otherwise). No per-MCS host wait.

## B. Device `EnsembleThreads` + D-406: bottleneck candidates

1. **The wait is no longer a CPU spin (D-273's premise is stale).** `_device_wait` =
   `KernelAbstractions.synchronize` = `AMDGPU.synchronize()` → `HIP.synchronize(stream;
   blocking = false)` → `GPUToolbox.cooperative_wait`: 32 `pause` polls + 224 `yield` polls of
   `hipStreamQuery`, then the blocking `hipStreamSynchronize` moves to a wait-worker thread
   (`MAX_WAIT_WORKERS = 4`; more concurrent waiters poll on their own thread). And a warm
   solve waits only at `_finish!`/final save, not per MCS. So the wait style should not cap
   ensembles; the host thread instead runs ahead until HIP's dispatch queue is full.
2. **HIP hardware queues (hypothesis, to measure).** ROCclr maps HIP streams onto at most
   `GPU_MAX_HW_QUEUES` HSA queues per device (default 4); extra streams share them
   round-robin. A fused MCS is **one workgroup on one CU** (of 40 on gfx1151). If kernels
   from different streams that share an HSA queue serialize, at most ~4 trajectories run at
   once: ≤ 4/40 of the GPU, whatever the thread count. D-273's plateau ("4 at once take
   most of it", 2.6×) fits this. Test: `GPU_MAX_HW_QUEUES=16/32`, rocprofv3 queue ids and
   kernel overlap.
3. **Per-trajectory setup** (`remake` + `init` + `_finish!` + final copy), paid R times.
   Measured as `setup_per_solve` (Stage 1). `reinit!` keeps the integrator's key (no
   replica change), so integrator reuse across trajectories would need a key reset (a new
   API, not a quick win).
4. **One AMDGPU stream per Julia task** (task-local); `Threads.@threads` creates
   `nthreads()` tasks, so streams = min(R, nthreads). Arrays allocated by a task's stream;
   no cross-stream hand-offs inside a trajectory.
5. **Small-lattice occupancy.** D-406 deliberately puts a ≤ 640-block MCS in one
   workgroup: the GPU is ~1/40 busy per trajectory. Only many trajectories at once (streams
   or a batch) can fill it; this is the case for batched `:wg` replicas.

## C. CPU `EnsembleThreads`

1. **Nested KA/PoCL launches do not contend.** Inside `Threads.@threads`,
   `jl_in_threaded_region() ≠ 0`, so ThreadTeams' `foreach_range` (which runs every
   PoCL host-kernel launch and LatticeFields' host loops, D-403) runs the launch serially on
   the calling task. A `CheckerboardCPM` trajectory in a threaded ensemble is therefore a
   one-thread checkerboard (its 64 phase launches per MCS run inline). No pool fight, no
   oversubscription. (`R == 1`/one thread uses the whole team.)
2. **PoCL queue fallback.** A host kernel whose estimated stack exceeds 1 MiB runs on PoCL's
   own threads through its queue (several µs per launch, a shared pool across tasks). The
   checkerboard leaves the CPU workgroup size to KA so it stays under; explicit-size kernels
   (LatticeFields solver workgroups) could fall back. Spot-checked by timing/allocations.
3. **`SequentialCPM`** is a plain host loop per trajectory: no KA, no shared state.
   Scaling is set by cores, SMT and cache (small lattices fit L2: 1 MB/core on Zen 5).
