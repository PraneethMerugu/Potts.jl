---
name: paper-run-policy
description: Maintainer policy for paper reproductions — ship provisional, this Mac only, calibrate unstated params, PI sheet for author questions
metadata:
  type: project
---

Maintainer rulings, 2026-10-06 (the models/publications Q&A; recorded in D-154–D-156):
- **Provisional defaults.** If an author never answers, ship provisional now, with labelled defaults in the deviations table. No gate blocks a model's release.
- **Author questions.** Every model question goes on one sheet, gitignored `author-questions/PI_SHEET.md`, owned by the models/publications session, for the maintainer and Dr Jiang. Dr Jiang sends the letters. We never contact authors or the consortium.
- **Compute.** CPU FULL runs and sweeps may run on the maintainer's PC over Tailscale (100.107.82.114, amended 2026-10-06). Commits, merges and pushes stay on the Mac. Provenance records the producing machine. Metal stays on the Mac. PC: `ssh praneeth@100.107.82.114` (Ubuntu 24.04, Ryzen AI Max+ 395 16c/32t, 62 GB, Radeon iGPU gfx1151, no CUDA). Julia is at ~/.juliaup/bin/julia. tmux 3.4 is installed (2026-10-06): run detached jobs in tmux sessions. Run in ~/potts-full, NEVER in ~/actions-runner/_work (the CI runner's checkout). The CI runner shares the cores, so cap workers or pause the runner (the maintainer's call). Use the paper's n and lattice wherever feasible; record a cut as a deviation only when one is still needed.
- **Unstated parameters.** Calibrate them to the paper's figures, labelled as calibrated.
- **MTK claim (settled 2026-10-07, D-159).** The claim is "built on ModelingToolkit", in the wording of mtk-native-plan §5. Never write "fully MTK-native". D-162 (2026-10-07): say "update rules" (Symbolics equations in MTK Pre form). Call them "events" only once P6.4c stores @discrete_events as SymbolicDiscreteCallbacks. Never say MTK compiles the events.
- **Publishing.** Tutorials go to the live docs as each model's FULL run is frozen.

**Why:** the paper waits for all 12 models ([[paper-model-list]]), so nothing may stall on an unanswered question or on compute we don't have.
**How to apply:** plan every reproduction to finish on this machine. Write the deviation rows as you go. See [[full-run-artifacts]], [[no-cell-outlines]].
- **No intensive compute on the Mac (2026-10-06).** All suites, benchmarks, A/Bs, latency checks, docs builds and FULL runs go to the PC. Merge checks: commit the merge locally, bundle it to the PC, and run the checks there over SSH (worktrees in ~/potts-ci). Benchmarks are paired A/Bs with controls. If the PC is down, merges wait. **Metal verification is deferred until all paper models are done** (the maintainer is getting a Mac Studio); meanwhile ROCm plus a no-`double` kernel-IR check stand in.
- **PC core pinning.** Logical n and n+16 share physical core n. FULL runs and CI use `taskset -c 0-11,16-27`. Benchmarks and timed checks use cores 12–15 (logical 12–15, 28–31), one logical CPU each with its sibling idle. Unpinned timings under load are bimodal (40 vs 71 ns/site).
