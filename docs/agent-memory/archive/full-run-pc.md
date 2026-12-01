---
name: full-run-pc
description: The Tailscale PC used for FULL runs — SSH user, hardware, Julia path, CI-runner caveat
metadata:
  type: reference
---

FULL reproduction runs happen on `praneeth@100.107.82.114` (praneeth-NucBox-EVO-X2), over Tailscale SSH with key auth. Tailnet policy refuses the usernames praneethmerugu and root.

- **System:** Ubuntu 24.04.4, AMD Ryzen AI Max+ 395 (16 cores / 32 threads), 62 GB RAM visible, 360 GB free disk.
- **GPU:** Radeon 8060S iGPU (gfx1151), with ROCm 7.2.1 at /opt/rocm. No NVIDIA, so the PC is ROCm works for KA kernels (F32/F64, atomics verified, D-157).
- **Julia:** 1.12.6 at `~/.juliaup/bin/julia`; it is not on PATH for non-interactive SSH.
- **tmux:** 3.4 installed 2026-10-06; use it for detached runs.
- **CI runner:** the PC is also a self-hosted GitHub Actions runner. `~/actions-runner/_work/Potts.jl/Potts.jl` is CI's checkout, so never run there; use a separate clone. FULL runs share the cores with CI jobs.

- **Clone:** `~/potts-full`, made from a git bundle (remote named "bundle"). No GitHub credentials are on the PC. Syncs go as bundles from the Mac, and nothing is committed from the PC.
- **Threads:** FULL runs are capped at 24. Pausing the CI runner needs an explicit ask each time.

Specs verified 2026-10-06. Related: [[paper-rulings-2026-10-06]], [[full-run-artifacts]]

**D-157 (2026-10-06):** all intensive compute goes to the PC: suites, benchmarks, A/Bs, docs builds and FULL runs. Merge checks run in `~/potts-ci` worktrees, from bundles. Metal verification is deferred until the paper models are done, when a Mac Studio arrives. Until then ROCm on gfx1151 (verified) plus a no-double IR check stand in for Metal. Any timing or throughput figure in a spec or the paper must name its machine and backend; Metal figures from earlier runs are M1 Pro numbers.
