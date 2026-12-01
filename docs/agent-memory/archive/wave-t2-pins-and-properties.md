---
name: wave-t2-pins-and-properties
description: Wave T2 decisions and test/CI gotchas (AllocCheck collapsed scheduler frames, TS1-10 non-git PottsModels, determinism-nightly fresh-depot sequence, H5 -t 4 rule, U5 DSL_NAMES)
type: durable
---

Wave T2 (`lp/t2` code at `b5ed4a2f`, `D-282` at `d8a1744e`, 2026-11-14) completed post-Option-D pin replacements, property/oracle suites, `TS1-*` cleanups, and nightly cross-build determinism:

- **`AllocCheck` collapsed scheduler backtraces**: `check_allocs(CorePotts.checkerboard_mcs!, ...)` reports allocations inside `KernelAbstractions`' CPU task scheduler (`sync_end`, `wait`, `enq_work`, locks, channels, `multiq_size`, `_growend_internal!`) whose backtraces truncate at `multiple call sites @ unknown` (`tail.file === :unknown`). `lib/CorePotts/test/qa_tests.jl` enforces zero `CorePotts` allocations by checking direct zero allocations on `_phase_conflict!` and `block_stay!`, plus asserting every `cb_allocs` entry either passes through `KernelAbstractions` or terminates at `multiple call sites @ unknown` with zero `CorePotts` frames and all frames in Base scheduler files.
- **Non-git `PottsModels` (`TS1-10`)**: `lib/PottsModels/test/reproductions/15_openvt_package.jl` falls back to a self-contained temp `git init` checkout for `git` checks when the outer directory lacks `.git` (`PottsModels` 1-of-3 passes cleanly in non-git `rsync` snapshots).
- **`determinism-nightly.yml` workspace prerequisite**: `tools/fingerprint_compare.jl` expects its checkout directory `A` (with `.git`) to already have a resolved/instantiated workspace `Manifest.toml` (`Pkg.resolve`, `Pkg.instantiate`, `Pkg.precompile` for `.` and `lib/PottsModels/test`), because `archive_copy(a)` copies `a/Manifest.toml` into the `git archive HEAD` clone `B`. Verified `all 10 fingerprints agree` under `JULIA_DEPOT_PATH="$TMPDEPOT:$HOME/.julia"`.
- **SciML harness choices (`H5`, `U5`, `4(a)`)**: Threaded execution stays in a single isolated `-t 4` subprocess inside `test/cell_sums_tests.jl` (`TS1-4`) rather than `num_threads` execution in `test/runtests.jl` (`H5`); `DSL_NAMES` stays in `lib/PottsModels/test/guardrails.jl` as an explicit public DSL surface guardrail (`U5`); `MakiePotts` replaces `reference/makiepotts-v02.png` with golden-free pixel property checks in `lib/MakiePotts/test/visual_regression_tests.jl`.
