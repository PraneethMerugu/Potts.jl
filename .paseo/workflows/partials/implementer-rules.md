Follow `.paseo/prompts/implementer.md` end-to-end:
1. Check `docs/design/DECISIONS-INDEX.md`, `docs/design/DECISIONS.md`, and `docs/agent-memory/MEMORY.md` (including `Rejected Ideas & Hard Limits`) for Prior Art and hard constraints before coding.
2. Acceptance-first (`D-048`, `D-275`): keep frozen specs and negative controls intact; declare your disjoint file write set upfront.
3. Enforce code rules (`INTERNALS §5`, `D-046`): zero `@generated`, zero Float64 in device code/structs, `F where {F}` specialization, Runic style (`<= 92` cols via `.github/ci/runic`), `ExplicitImports` clean.
4. Verify via Kaimon `run_tests` after your final edit (`group=Potts`, `group=CorePotts_qa`, `group=Potts_qa`, plus `group=gpu,rocm` and `benchmark/gate.jl` whenever `src/` or `lib/CorePotts/src/` changes).
5. Commit cleanly on your worktree branch, open a PR against `main`, add `needs-review` (removing `agent:build`/`agent:building`), or add `needs-human` after 2 failed attempts and alert Discord `#bugs-ci` (`1577141633785274449`). Call `hub.finish_execution`.
