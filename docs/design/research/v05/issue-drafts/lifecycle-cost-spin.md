# `benchmark/lifecycle_cost.jl` still spins on `hipStreamQuery` (draft, not opened)

KA 0.10 PR 1 removes the ROCm `hipStreamQuery` spin from the library (`_device_wait`) and from `benchmark/gate.jl` (`device_sync`). D-403 makes `KernelAbstractions.synchronize` the wait on every backend.

`benchmark/lifecycle_cost.jl:177-185` (`sync(b)`) still spins on `AMDGPU.HIP.isdone` and then calls `AMDGPU.synchronize(; blocking = true)`. It is a standalone study script, not in the gate or the A/B, so PR 1 left it alone (scope).

Fix: `sync(b) = KA.synchronize(b)` (no-op on the CPU), and drop `isrocm`, unless the script still needs it elsewhere. Check that the script runs on KA 0.10 at all before relying on its numbers.
