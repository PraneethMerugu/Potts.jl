# Test helpers: wait and convert through KernelAbstractions/KernelInterface (draft, not opened)

D-403 (KA 0.10 port, PR 1) restates D-340's rule that tests ask KernelInterface, not the backend. PR 1 applies it only to the Float64 checks (`KernelInterface.supports_float64`). The rest was left out of PR 1 on purpose (coordinator, 2026-12-15).

Still on backend-specific calls (all still exist in AMDGPU 2.13 and Metal 1.12, so nothing is broken):
- `test/shared/devices_module_body.jl`: `device_sync` calls `PKG.synchronize()`.
- `test/device_ir_tests.jl` and `test/shared/device_ir_scan.jl`: `AMDGPU.synchronize()`.
- `lib/LatticeFields/test/solvers_device_tests.jl`: `rocconvert`/`mtlconvert` and a backend-name match. These should become `KernelInterface.argconvert` and `KernelInterface.supports_float64`.

Ready-made change: `lp/ka010` commit 7cec1c3c3 (+17/−9 across 4 files). On the KA 0.10 port, 3 files apply cleanly and `test/device_ir_tests.jl` conflicts.

Verification: the ROCm GPU group (device IR scan, solver device tests) through a gate. Metal has no hardware here, so Metal stays unverified. After the change, D-403's sentence ("so far only the Float64 checks …") needs an amendment line.
