Read `CLAUDE.md`, `AGENTS.md`, and `docs/agent-memory/MEMORY.md` before starting work.

Host rules on `rocm-pc`:
- Gitignored files (`docs/references/`, `docs/src/status.md`, `docs/design/research/author-questions/`) are skipped by `rg` and `grep_code`: read them directly when needed.
- Never force-push (`D-025`), never commit secrets, `.env`, `docs/references/`, or `docs/design/research/author-questions/`, and never touch protected branch `main` directly (work via PR).
- Never bypass permissions, pre-committed acceptance checks, or frozen reproduction rules (`D-048`, `D-275`).
- Check compute lanes first with `~/potts-queue/lane-status.sh`. Never run `pgrep -f` or `pkill -f`.
- Run Julia tests via Kaimon (`start_session(private=true)` + `test/runner/session.jl` for fast iteration, `run_tests(pattern="group=...")` for clean verification, `manage_repl(command="shutdown")` when done). Pass `pattern="group=gpu,rocm"` for ROCm GPU suites.
- Any direct Julia invocation must run inside `~/potts-queue/julia-scoped.sh` (`40G` limit) wrapped in `timeout -s KILL <secs>`.
- After at most 2 failed repair attempts on a blocking error, stop, add the `needs-human` label on the GitHub item, and escalate clearly instead of looping.
