# ROCm, Metal & KA 0.10 Backend Notes

Hardware details, backend workarounds, and KA 0.10 migration conditions.

## 1. Current Hardware (`rocm-pc` vs Phase 5 `mac-studio`)

- **`rocm-pc` (`praneeth-NucBox-EVO-X2`, `100.107.82.114`):** Ubuntu 24.04.4, AMD Ryzen AI Max+ 395 (16 cores / 32 threads), 128 GB unified memory (64 GiB BIOS VRAM carve-out, ~62 GiB OS RAM, ~31 GiB default GTT), Radeon 8060S iGPU (`gfx1151`), ROCm 7.2.1 (`/opt/rocm`). Hosts all CI, suites, A/Bs, and FULL runs (`D-157`, `D-232`).
- **Metal (`mac-studio`, Phase 5):** Metal compute is unavailable on `rocm-pc` (no Apple GPU). Full Metal suite verification, Metal A/B (`P6.0bi`), buffer-residency check (`D-339`, `MTL_SHADER_VALIDATION=1`), and `128 GB` scale runs wait for Phase 5 on `mac-studio` (`no-mac-compute` updated for Phase 5). Until then, ROCm + the static no-`double` LLVM IR check (`DeviceIRScan`, `D-157`) stand in for Metal.

## 2. ROCm / AMDGPU Specifics

- **`ROCmDeviceLibs_jll` 7.0 `double` bug (`D-295`):** Held at `~6.2.1` on KA 0.9 because 7.0 injects `double` into device IR. The hold ended with the KA 0.10 merge (#316, 2026-12-18, `D-403`): `AMDGPU 2.13` does not use `ROCmDeviceLibs_jll`.
- **`DeviceIRScan` (`test/shared/device_ir_scan.jl`):** Matches gensymmed ReTestItems modules `r"DeviceIR(?:#\d+\")?\.gpu_devir_"`. `device_coverage.jl` runs only on an unfiltered ROCm run: at the end of `GROUP=GPU` when no name pattern, tags, file or shard narrows the items, and once after the gate's `GPU` lanes. A filtered run logs one line that says why it did not run. The runner sets `POTTS_TEST_FILTERED`, and on a filtered run the scan's "at least one kernel" assertion becomes `@test_skip` when no kernel of the suite compiled (`test/README.md`, `#199`).
- **ROCm `small-folds` miscompile (`W0.5`):** Guarded keep-first loop (`cnt == 0 || isless(...)`) miscompiled on ROCm; avoided with a branch-free step (`~/lpwork/small-folds/rocm_min.jl` reproducer—retest after KA 0.10 / AMDGPU upgrade).
- **ROCm F3-23 r1 & MERKS `QuasiSteady` (`D-276`, `D-278`):** `F3-23 r1` aligns with lockless checkerboard (`recompute rtol 1e-5` + σ-conditional bitwise checks); small `12×12` MERKS `QuasiSteady` fixtures must pass `:V₀ => 9.0` (or use `≥ 24×24` lattice) so cells don't consume 100% of ECM sites and make `0 = r(c)` singular (`merks-quasisteady-needs-ecm`).
- **SGPR / VGPR pressure (`W1.8`):** `gpu_block_kernel!` hit the 128-SGPR cap on ROCm when `_kind_bit` used throw-based bounds checks; `W1.8` used `_kind_bit` `v5` (checked `UInt32(k)` once, `% Int32` out). KA 0.10 uses the unchecked `k % UInt32` (`D-403`). On KA 0.10, pack/reduce `gpu_block_kernel!` arguments rather than relying on LLVM noreturn-branch splitting. 3D lifecycle pass 1 also spills (~192 VGPRs / ~1600 spills, `W1.1` follow-up).

## 3. Metal Hard Limits (`D-007`, `D-253`, `D-339`, `D-340`, `D-342`)

- **No `Float64`:** Metal has no hardware doubles—zero `Float64` literals, fields, or IR instructions in device code (`D-007`).
- **No `Int64` atomics (`D-253`, `D-342`, `D-364`):** Lifecycle sums use paired 32-bit atomics everywhere (`_FORCE_PAIRED[]` tests the paired path on CPU/ROCm). Metal refuses `@convert_sites` and varying masks above `2³¹ - 1` sites.
- **Buffer residency (`D-339`, `D-340`):** Checkerboard converted-once `_LaunchArgs` residency on Metal is unverified. `D-340` withdrew the Metal-only residency hook: if `MTL_SHADER_VALIDATION=1` fails on `mac-studio`, the fix must be backend-neutral.

## 4. KA 0.10 Migration Conditions (`lp/ka010`, `W1.8`, `D-338`)

**Merged 2026-12-18** (`7f1714d48`, #316, `D-403`; #240 close-out #317, `D-404`). `lp/ka010` was only the guide. What the port changed: device waits are `KernelAbstractions.synchronize` with no timeout (`DeviceTimeoutError` removed); on the CPU, `AllocationScan`/`SiteWalk` run exactly 2 lanes and refuse 1 (`KernelAbstractions.jl#996`; probe-sized CPU lanes wait for 0.6); a deep copy of a converted-once cache resets its launch task so it converts its arguments again (on the CPU an `Array` argument is a raw pointer). Accepted regressions: `wortel +13 ns/site` (`LoopFullUnrollPass`), `graner +5–6 ns/site`. Known PoCL bugs: `KernelAbstractions.jl#996` / `pocl#2418` (worked around by the 2 CPU lanes), `llvm-project#246540` / `KernelAbstractions.jl#997` (`@test_broken` only where a fresh run shows it).

**#240 fixed on KA 0.10 (`D-404`, PR 2; closing the issue is the maintainer's call):** a warm `step!` allocates 0 B at 1/2/4/8 threads (checkerboard and lifecycle launches). `test/threaded_allocs_tests.jl` (`:multithreaded`) checks a 768² checkerboard (more than 8192 blocks per phase, so always on the thread team) and the quiet lifecycle round at capacities 64/4096/65536. Warm up and measure in one world: the first launch of a kernel in a newer world fills KA's lookup cache once (456 B).

**Logged conditions (`ROADMAP.md`, `W1.8`), state after the merge:**
1. Treat PoCL as multi-lane (`M > 1`, `_scan_lanes(backend, tile) = tile`, open workgroup + probe) in `AllocationScan`/`SiteWalk`. #316 did the correctness part only (exactly 2 CPU lanes, `D-403`); wider CPU lanes are 0.6 work.
2. Drop static `Val(1)` `::CPU` lane kernels only if KA 0.10's `CPU()` stops heap-allocating open-workgroup launches/`@private` memory in `_walk_boxes!` (or PoCL replaces `CPU()`). PR 1's 2 CPU lanes already leave `Val(1)` unused on the CPU: `benchmark/gate.jl`'s CPU zero-warm-allocation rows for the lifecycle cases are this check (pending).
3. `_kind_bit`: done, the unchecked form is in use (`D-403`). Packing `gpu_block_kernel!` arguments: open, 0.6.
4. `workgroup = nothing` vs `BLOCK_GROUP` (`256`): on the CPU KernelAbstractions now chooses the size (`D-403`); a device keeps `256`, open for 0.6.
5. Done in #316: the `D-370` Tier-2 CPU rerun under PoCL (no port comparison failed; `act` MSD at 8 threads undecided), and `LatticeFields`' Polyester loops moved to KA's thread team (`D-403`).
