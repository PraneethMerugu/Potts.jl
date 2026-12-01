---
name: wave-t1-retestitems-and-gates
description: Durable ReTestItems harness isolation/DeviceIR/passlog rules, PottsModels .git requirement, and Wave T1 baseline timings (lp/ts 35b61d3a)
type: durable
---

Wave T1 (`lp/ts` at `35b61d3a`, 2026-11-14) completed conversion of `Potts`, `CorePotts`, `LatticeFields`, `LatticePDE`, and `MakiePotts` to `ReTestItems` plus TS1c host compile speedups (`D-280`):

- **`@testitem` scope & `@potts_model` placement**: Each `@testitem` runs in an isolated module; `@potts_model` definitions placed at file top-level outside `@testitem`/`@testsetup` are invisible inside the item. Define item-local models inside the `@testitem` (or in a `@testsetup`).
- **`DeviceIRScan` module matching**: Under `ReTestItems`, item modules are gensymmed (e.g. `DeviceIR#123"`), so `test/shared/device_ir_scan.jl` `iscontrol(sig)` must match `r"DeviceIR(?:#\d+\")?\.gpu_devir_"`.
- **ROCm `device_coverage.jl` gating**: `PottsRTI.potts_suite(; gpu = true)` excludes `:gpu_only` (`:device_scan`), so `test/runtests.jl` keeps `test/device_coverage.jl` gated on `only && gpu == "rocm"` (`POTTS_DEVICE_ONLY=true`).
- **Per-worker passlog writes & item-level rows**: `test/shared/rti.jl` writes `$(path).$(getpid())` (concatenated post-run to avoid interleaved partial writes) and formats bare item-level failures/broken as `"(item level)"` (no extra `\t`) to preserve 6-column TSV rows.
- **`PottsModels` needs `.git`**: `15_openvt_package.jl:649-650` tests git-directory rejection (`ingit`); `rsync` copies lacking `.git` fail those 2 checks (`1759` vs `1762` passing `42225` pass / `101` broken in a temporary detached git worktree).
- **Wrapper exit status trap**: Check `*-time.txt` (`Exit status`) or use `~/lpwork/ts_final/memrun.sh` (`exit $s`), never `~/lpwork/tsr1s/memrun.sh` which exits 0 regardless of command failure.
- **Measured `GROUP=Potts` baseline on Julia `1.13.3` (`1765`, `taskset -c 0-11,16-27`)**: 1-proc `05dbab6b` `3491s` (`58:10.44`, `tree_peak=7319 MB`) -> `POTTS_TEST_WORKERS=4` `35b61d3a` `1101s` (`18:20.38`, `3.17x` faster, `tree_peak=13954 MB` within `24G` scope; `10147 pass, 0 fail, 0 error, 6 broken` across `538` passlog rows, `malformed 0`).
