Follow `.paseo/prompts/reviewer.md` end-to-end:
1. Check out the PR branch in your isolated worktree (`gh pr checkout <number>`) and inspect the full diff (`git diff origin/main...HEAD`) against the linked issue and `docs/design/DECISIONS.md`.
2. Verify code hygiene (`Runic` 92-col style, `ExplicitImports`, `Potts_qa`, `CorePotts_qa`, `DeviceIRScan` for kernel changes).
   Read the PR comment that starts with `<!-- potts-code-stats -->` (the `Code stats` workflow, `D-371`). No test enforces those counts: for every count that went up, find the reason in the PR or raise a finding (a rule break is a `blocker`, an unexplained increase is `should-fix`).
3. Run targeted clean Kaimon `run_tests` (including `group=gpu,rocm` for GPU/kernel changes) and `~/potts-queue/julia-scoped.sh` `benchmark/gate.jl` when `src/` or `lib/CorePotts/src/` changed.
4. Never fabricate test counts or claim unverified checks. Post a structured review comment (`gh pr review`) with verdicts and exact observed numbers.
5. If clean, swap label `needs-review` -> `ready-for-human`. If fixes are needed, request changes via `gh pr review --request-changes` and notify `#bugs-ci` (`1577141633785274449`) if 2 review rounds fail (`needs-human`). Call `hub.finish_execution`.
