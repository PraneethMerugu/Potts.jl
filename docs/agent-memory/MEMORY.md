# Potts.jl Active Memory Index

In-repo memory for Potts.jl (`main`). Historical notes (77 files) are preserved verbatim in [archive/](archive/). Compact at every Milestone close (`≤ 25` active entries).

## Active Index (22 entries)

1. **[SciML & Symbolic Architecture](sciml-architecture.md)** — `ModelingToolkitBase` W-lite container (`D-259`), `PDESystem`-only fields (`D-317`), no privileged paths across front ends, `LinearSolve` implicit core (`D-290`, `D-294`), and pre-paper zero-shim policy (`D-254`).
2. **[Generic Number Types](sciml-architecture.md#2-latticepde--latticefields-d-266d-270-d-301-d-323d-325)** — Propagate `u0`/`p`/`tspan` types (`Float32`/`Float64`/`Dual`); coarse folds intersect `free ∩ in-domain` (`D-324`); UQ uses counter RNG (`D-005`, `D-237`).
3. **[Lockless CPU & GPU Checkerboard](ka-kernels.md#1-lockless-checkerboard-d-271-d-370-w02)** — `D-370` deleted conflict scan, inline cutoff, and cluster-root claims; every CPU/GPU phase is one KA launch (`256`-block GPU groups); follow-ups track PoCL Tier-2 + Polyester→KA.
4. **[Staged Lifecycle Pipeline](ka-kernels.md#2-lifecycle-pipeline-d-351-d-352-w11w110)** — `W1.8` deleted `lifecycle_planner.jl`; paired 32-bit sums everywhere (`D-364`), 1-count quiet-round readback (`D-365`), speculative `@convert_sites` (`D-356`), whole-cluster division (`D-357`).
5. **[Connectivity & Proposal Laws](ka-kernels.md#3-connectivity-proposals--geometry-d-189-d-358-d-253-p60cd)** — `UnlikeNeighbor`, `MetropolisHastings`, `attempts = k` (`D-358`); `P6.0cd` 64-bit audit open on lockless `_block_lid`; `D-191` CC3D connectivity semantics.
6. **[Kernel Codegen Rules](ka-kernels.md#4-codegen--kernel-rules-internals-5-d-046-d-316)** — No `@generated`, `::F where {F}` pass-through, no reassigning captured vars in `ntuple`, no `throw` in kernels, `AllocCheck` clean (`KA` scheduler filter `Wave T2`).
7. **[Julia 1.13+ & Compile Hygiene](compiler-latency.md#1-julia-113--compilation-hygiene-d-277d-284)** — `julia = "1.12 - 1.13"` on `release` channel; `_js_kind` (`D-277`), `let`-wrapped stubs (`D-279`), `@structural_parameters` consolidation (`no eval/quote`, `Wave T3b`), `JULIA_PKG_GC_AUTO=false` for scratch envs.
8. **[Kernel Fusion & Quiet MCS](compiler-latency.md#2-kernel-launch--fusion-d-101-d-315-d-335-field-ir-experiments)** — Legal stencil fusion without cost model (`D-335`), `≤ 32` DRAM streams on gfx1151, zero syncs/transfers on quiet MCS (`D-101`, `D-179`).
9. **[ReTestItems & CI Discipline](compiler-latency.md#3-retestitems--test-suite-discipline-d-281d-298-d-336)** — Unified runner (`D-336`), literal `test_end_expr` payloads, `Main.PottsStats`/`PottsDevices` singletons, `≤ 700`-line test files, Welch TOST stats, Runic 92-col + `--check-bounds=yes` CI.
10. **[Hardware: `rocm-pc` & Phase 5 `mac-studio`](rocm-metal.md#1-current-hardware-rocm-pc-vs-phase-5-mac-studio)** — `rocm-pc` (gfx1151, ROCm 7.2.1, 128 GB unified RAM) runs all CI/A/Bs/FULL; Metal suites, A/B (`P6.0bi`), and residency (`D-339`, `D-340`) await Phase 5 `mac-studio`.
11. **[ROCm Diagnostics & MERKS Fix](rocm-metal.md#2-rocm--amdgpu-specifics)** — `DeviceIRScan` enforces zero `double` IR (`D-157`); branch-free small folds (`W0.5`); small `12×12` MERKS `QuasiSteady` tests pass `:V₀ => 9.0` (`D-276`).
12. **[KA 0.10 Migration Conditions](rocm-metal.md#4-ka-010-migration-conditions-lpka010-w18-d-338)** — KA 0.10 merged (`D-403`); a warm `step!` allocates 0 B at any thread count (`D-404`, #240); open for 0.6: PoCL `M > 1` lanes, `Val(1)`, `workgroup = nothing` vs `256`, `D-370` PoCL Tier-2.
13. **[Paper Fidelity & OpenVT](paper-models.md#1-core-paper-policies-d-048d-050-d-146-d-154d-156-d-185)** — All 12 models from `using Potts` alone; paper over code; 4-col deviations table; ship provisional (`D-155`); categorical cell colors, no outlines; American spelling (`STYLE.md`); OpenVT is models + analysis only (`D-372`).
14. **[Open Paper Models Queue](paper-models.md#2-status-of-the-12-paper-models--openvt-roadmapmd)** — Shipped: `01`, `04`, `09`, `10`; `15` models only (`D-372`); open: `05` (`Bauer 2009`), `06` (`Jiang 2005`), `07` (`Bauer 2007`), `11a` (`Jafari`), `12` (`Zajac`), `13` (`Starruß`), `14c` (`Dal-Castel`), plus `W6.1` Fortuna FULL runs. Deferred post-paper: `08` (`FBCA`) with the FBA operator (#202, 2026-12-09).
15. **[Option A Software Factory](workflow-infra.md#1-option-a-factory-architecture-paseo-hub-factory-ruling-2026-11-30)** — GitHub `main` + Issues/Milestones/PR labels + 1 Discord server + self-hosted Paseo Hub on `rocm-pc` via Tailscale Funnel; ≤ 2 auto retries → `needs-human`.
16. **[`rocm-pc` 40G Scope & Pueue Lanes](workflow-infra.md#2-rocm-pc-compute--process-rules-pc-kill-policy-pc-queue-two-lanes-d-248)** — Every Julia run uses `~/potts-queue/julia-scoped.sh` (`40G` scope) + `timeout -s KILL`; lanes `suites` (`slots=1`), `ab` (`slots=1`), `heavy-models`; never `pgrep -f`/`pkill -f` or manual `kill`.
17. **[Quiet A/B Windows](workflow-infra.md#2-rocm-pc-compute--process-rules-pc-kill-policy-pc-queue-two-lanes-d-248)** — Check `pueue status --group ab` first; during A/Bs hold all pushes to `main` (CI takes ~30 min), Kaimon `ex`, and screens; run A/Bs only after review `APPROVE`.
18. **[Kaimon MCP Workflow](workflow-infra.md#3-kaimon-mcp-workflow-httplocalhost2828mcp-kaimon-best-practices)** — Register worktrees via `kaimon-register.sh`; iterate in private session (`start_session(private=true)` + `test/runner/session.jl`); verify fixes via fresh `run_tests`; never report warm `ex` timings as gates.
19. **[Gitignored Docs Rule](workflow-infra.md#3-kaimon-mcp-workflow-httplocalhost2828mcp-kaimon-best-practices)** — `rg` and `grep_code` skip `.gitignore`d files; explicitly read `docs/references/`, `docs/src/status.md`, and `docs/design/research/author-questions/` directly when needed.
20. **[`AUTONOMY.md` §7 Protocol](workflow-infra.md#4-autonomymd-7-factory-discipline)** — Acceptance-first (`freeze: <item>`), disjoint write sets, `needs-human` science escalations, and 6 standing guardrails (denylist, ExplicitImports, bare-module, DSL docs, sibling, docs build).
21. **[Workspace Manifest Sync](compiler-latency.md#3-retestitems--test-suite-discipline-d-281d-298-d-336)** — Single gitignored root `Manifest.toml`; run `Pkg.resolve()` in main and `ab-base` after any dependency change.
22. **[Decision Index](../../docs/design/DECISIONS-INDEX.md)** — Thematic index of `D-001`–`D-404` separating active rulings from superseded entries in `docs/design/DECISIONS.md`.

## Rejected Ideas & Hard Limits

| Idea / Limit | Status / Rule | Reference |
|---|---|---|
| Exact trajectory playback, bitwise CPU/GPU parity, canonical hot-path reductions | **Rejected** — keep only free counter-RNG determinism (`same seed + same backend`) | `D-029`, [archive](archive/performance-over-exactness.md) |
| Legacy parity harness (`reference/`) | **Rejected / Removed** — test with spec oracles, invariants, negative controls | `D-048`, [archive](archive/ordinary-tests-over-parity.md) |
| Frozen test pinning, `frozen.toml`, `frozen_diff.jl`, `D-250` `AUTO` classifier | **Retired / Deleted** — pins fired on Julia/compiler shifts, not wrongness | `D-274`, `D-275`, [archive](archive/pins-deleted-now.md) |
| OpenVT submission package, `OPENVT_PACKAGE_BULK`, manuscript/page pins, consortium-data test tier (`OPENVT_MONOLAYER_REPO`) | **Removed** — submission not pursued; models, analysis and a statistical Seq-vs-CB test stay | `D-372` |
| Full `ModelingToolkit` (AGPL) & `Catalyst` extension | **Rejected** — `ModelingToolkitBase` only; Catalyst ext dropped 2026-10-17 | `D-256`, [archive](archive/field-compiler-cutover.md) |
| `LocalMath` in monorepo | **Removed** — keep core math self-contained / registered | `D-040` |
| Front end A `@equations` / `@boundary` field syntax | **Deleted** — fields enter via MTK `PDESystem` only | `D-317`, `D-320` |
| Claiming checkerboard (`D-246`), `lp/rl1` and the priority-round read layer (RL1/RL2, read sets), `lp/cb-components`, `lp/lc-eff`, `lp/lc-event` | **Parked / Deleted / Retired** — superseded by `D-370` lockless CPU checkerboard & `lp/lc-pipeline` (`W1.8`) | `D-271`, `D-333`, `D-337`, `D-363`, `D-368`, `D-370`, `D-389` |
| Pre-paper deprecation shims (`depwarn`, forwarding aliases, compat fixtures) | **Forbidden** — plain renames updating all callers in one commit | `D-254`, `D-286`, [archive](archive/no-shims-before-paper.md) |
| `Float64` or `Int64` atomics on Metal | **Hardware Limit** — zero `Float64` in device code/structs; paired 32-bit lifecycle sums (`_FORCE_PAIRED[]`) | `D-007`, `D-253`, `D-342`, `D-364` |
| `BigFloat` in kernels (KA 0.10 PoCL) | **Hardware Limit** — PoCL cannot compile `BigFloat`; keep `BigFloat` host-side only | `D-338` |
| `Rational` cell-sum accumulation | **Refused** — unsupported for cell sums (`Dual` exact sums by parts allowed) | `D-369` |
| `ROCmDeviceLibs_jll` 7.0 on KA 0.9 | **Blocked / Pinned** — 7.0 emits `double` IR; hold at `~6.2.1` until the KA 0.10 port merges (`AMDGPU 2.13`, no `ROCmDeviceLibs_jll`) | `D-295`, `D-403`, [rocm-metal.md](rocm-metal.md) |
| `Local()` connectivity in 3D / 2D `:full` | **Numerical Bias** — irreversible rule causes surface locking & volume overshoot; use `Simple()`/`Global()` | [archive](archive/local-connectivity-3d-bias.md) |
| `gpu_block_kernel!` 128-SGPR cap | **Hardware Limit** — avoid relying on LLVM noreturn-branch split; pack/reduce kernel args on KA 0.10 | `W1.8`, [rocm-metal.md](rocm-metal.md) |
| `W1.8` `_kind_bit` `v5` (`UInt32(k)` once, `% Int32`) | **Approved Interim** — kept for ROCm (`16.38 µs` vs `18.1 µs`); re-benchmark throw-free forms on KA 0.10 | [archive](archive/rulings-2026-11-30-w18-takeover.md) |
