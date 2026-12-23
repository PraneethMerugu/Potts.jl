# Stale KernelAbstractions 0.9 CPU-launcher comments in the scan and walk (draft, not opened)

Found while porting to KA 0.10 (PR 1, feat/ka010-port). Outside PR 1's scope, so not fixed there.

Under KA 0.10, `CPU` is the PoCL backend: kernels compile to SPIR-V and run on a ThreadTeams pool, and the 0.9 `__run`/`Threads.@spawn` launcher is gone. These comments still describe the 0.9 launcher:

- `lib/CorePotts/src/allocation_scan.jl:108-110`: "(KernelAbstractions' CPU backend allocates in its launch path for such a kernel, about 400 B per launch.)" was measured on 0.9.
- `lib/CorePotts/src/allocation_scan.jl:385-386` (`_ScanCall`) and `lib/CorePotts/src/site_walk.jl:881-882` (`_WalkCall`): "so KernelAbstractions' varargs CPU launcher specializes `Kernel{CPU}(c)` without heap-allocating `arg_tuple`."
- `lib/CorePotts/src/site_walk.jl:419-423`: the static CPU workgroup for `_walk_boxes!`. The reason given (`@private` loses its size parameter under a dynamic workgroup) is about the 0.9 CPU backend. Whether it still holds on PoCL is W1.8 condition 2. The plan puts dropping `Val(1)` and the static form in PR 3-5 (0.6).

Suggested fix: once PR 2 (#240 close-out) has measured warm CPU launch bytes on KA 0.10 at 1/2/4/8 threads, restate each comment with that measurement or delete it. Also decide whether the packed-call structs (`_ScanCall`, `_WalkCall`) are still needed on 0.10.

Also (found while writing the CB copy log, 2026-12-16): `lib/CorePotts/src/checkerboard.jl:42-46` and `:356-362` say that KA's CPU backend "spreads [workgroups] over at most one task per thread", runs "a launch of one workgroup on the calling task", and that "tasks spawned for them cost more than they saved". Under PoCL the workgroups run on PoCL's own threads and the calling task waits; the one-workgroup-per-phase choice for small lattices (`BLOCK_GROUP = 256`) was measured on 0.9 and should be re-measured on 0.10 (the step 6 thread timing is the first data).
