# Check-bounds failure and the 128 B flake (2026-12-16, builder)

## 1. CorePotts check-bounds 2/2 (run 49847648888, checkerboard_passes_tests.jl:207, Global veto window 2)

Verdict: (c). Not an out-of-bounds access. With bounds checks on, a heap allocation in the kernel fails on PoCL.

- Repro `/tmp/ka010/cb/veto_cb.jl`, fresh, `--check-bounds=yes -g2 -t 1`: seed 4 fails at step 2, KernelException on work-item (6,1,1), as in CI.
  - Device stack: `gc_pool_alloc` (GPUCompiler runtime.jl:189) <- `MArray` (StaticArraysCore.jl:194) <- `_keeps_window` pieces.jl:372 (`seen = MVector{...}(...)`) <- `_keeps_search` <- `global_keeps` <- `post_w` <- `block_attempt!` checkerboard.jl:188 <- `block_stay!` <- `gpu_block_kernel!`. Output: veto_cb.out.
- KA 0.10 PoCL device runtime: `malloc(sz) = C_NULL` (pocl/device/runtime.jl:55), so `gc_pool_alloc` raises OOM and the kernel reports an exception. A device heap allocation can never succeed silently.
- Under --check-bounds=yes the MVector scratch (`seen`, `tmark`, `stack`) escapes through the bounds-error path, so it is heap-allocated instead of kept on the stack. In plain runs it stays on the stack: the same repro without --check-bounds (-g2) passes seeds 4, 1, 2, 3 (veto_plain.out), and any allocation would have raised the same exception.
- On KA 0.9 the CPU ran kernels as host Julia, where the heap allocation was legal, so main passes.
- `_keeps_window` is the only MVector scratch in kernel code (grep). A ROCm or CUDA run under --check-bounds would fail the same way (not tested).
- Run 49735923211 (f5d8359da): its check-bounds failures were the plain-data errors fixed later (geometry capture, BitVector in boxes, boxed constant in division plane; the same tests failed in the plain jobs too). The LatticeFields failure was the `@test_broken` passing unexpectedly under check-bounds. Both pass at ac14ac5fb.

## 2. retire_into_tests.jl:630 / division plane 128 B

- The allocation is ThreadTeams' `new_job_closure` (128 B: Slot 32, Tuple 24, SimpleVector 32, OpaqueClosure 40), at the lifecycle site walk's host launch (`_walk_regions_launch!`), under `_measured_call`.
- ThreadTeams caches one job closure per chunk-function type (`StealRanges{HostLaunch}`, shared by every KA host launch) and per task world (`tls_world_age`). It is built at the first *team* launch in a world.
- KA chooses team or serial per launch from timings: `host_schedule` runs serially when `serial_duration(h, total) < host_kernel_serial_ticks` (execution.jl:903-913, run_short).
- Thus the walk launch of the warm-up integrator can run serially (no closure built) while the measured integrator's event-MCS walk runs on the team (closure built, 128 B). It is timing-dependent, hence intermittent, and it happens once per world: never twice in a run, and only the event MCS (the only MCS with a walk launch).
- Probe `/tmp/ka010/cb/ri_probe.jl` (fresh, -t 4): cache world vs tls vs global world around each step.
  - Trial 1: no closure built during warm-up or measurement, 0 B.
  - Trial 2: closure first built during the warm-up, 0 B after.
  - A method defined mid-statement (global world +2) did not rebuild it, so my earlier invokelatest-relaunch hypothesis is not supported.
  - At -t 1 no closure is ever built (no team).
- The division plane failure is the same 128 B at the same site (warm loop with the probe: 1 of 8 runs, the first after load).
- A second warm-up step does not reliably fix it: a warm-up cannot force a team launch.
