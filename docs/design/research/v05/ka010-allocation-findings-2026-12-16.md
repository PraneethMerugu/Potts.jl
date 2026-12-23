# B: the 112 B in test/edge_updates_tests.jl:240 (CI run 49735923211, Potts 5/5)

Scripts and logs: /tmp/ka010/b-allocs/ (profile.jl, yieldprobe.jl, yieldprobe2.jl, hunt.jl; *.log).
All fresh processes through julia-scoped.sh, KA 0.10.9, head f18399268.

## Result
- The 112 B is not Potts', CorePotts', KA's or GPUToolbox's allocation. It is another task's
  `sleep()` (Timer 64 B + IntrusiveLinkedList{Task} 32 B + SpinLock 16 B = 112 B), which ran
  while CheckerboardCPM's `step!` yielded, and `@allocated` counts it.
- Why `step!` yields on KA 0.10: PoCL's `wait(::Event)` (KA src/pocl/nanoOpenCL.jl:1771) uses
  GPUToolbox `cooperative_wait(...; spin = 50e-6)`: it spins 50 µs, then subscribes a completion
  callback and waits on a condition, which yields to other tasks. A kernel past 50 µs yields.
  KA 0.9's CPU backend did not yield at -t1.
- SequentialCPM's step launches nothing here, so it never yields: 0 B everywhere.

## Evidence (fresh processes)
| run | threads | alg | steps | result |
|---|---|---|---|---|
| hunt.jl Profile.Allocs, all tasks | 4 | CB | 1000 | 3 allocs, 112 B: Timer/IntrusiveLinkedList/SpinLock <- sleep <- Revise wait_for_repl_backend (startup.jl's Revise) |
| hunt.jl | 4 | Seq | 1000 | 0 |
| hunt.jl | 1 | CB, Seq | 1000 each | 0 (no other task woke) |
| yieldprobe2 no companion | 4 | CB | 400 | 1 step = 112 B (same sleep) |
| yieldprobe2 non-allocating companion | 4 | CB | 400 | 1 step yielded, 0 B (wait path itself allocates nothing) |
| yieldprobe2 | 1, 4 | Seq | 400 | 0 yields, 0 B |
| yieldprobe allocating companion | 1 | CB | 20 | companion ran 3095 times inside step!; @allocated 382848 B, 13424 B |
| warm Kaimon session Profile.Allocs | 4 | CB | 2000 | 4112 B, all in Kaimon's message loop and Revise's watcher tasks |
- CI: worker at 1 thread (ReTestItems, 2 workers x 1 thread, --code-coverage); the item failed once with 112 B,
  the same size as one `sleep`. Inferred (not observed in CI): a sleeping task in the worker woke during the yield.
- GPUToolbox's Completion pool can allocate a new `Completion` when none is released; not seen in any run above.

## Options
1. `own_allocated` as is does NOT help: it excuses only KA-frame allocations, so another task's Timer still counts.
2. Count only the measured call's allocations: Profile.Allocs (sample_rate = 1) and keep allocations whose stack
   passes through a @noinline wrapper frame around the call. Exact, not weaker; ignores other tasks.
3. `minimum` of @allocated over k steps: simpler but hides a periodic allocation of ours. Not recommended.
4. KA internal `blocking_waits[] = true` in tests: tests a different wait path. Not recommended.

## Note for C (openvt fold ratio; not measured)
If the 50 µs spin-then-yield (callback subscription plus condition wait) explains part of the
openvt CB fold/surface ratio, a 5b-style result would show it as a per-step cost step that
appears only for launches whose kernel time crosses ~50 µs: plot per-step time against
kernel length for the fold and surface launches; a jump of several µs per launch near
50 µs, and none for the Seq runs (which launch nothing), points at the wait path rather
than the fold's work.
