Code stats review (`D-371`). The stats are information for review: no check fails on them, so you judge each change.

1. Check out the PR in your isolated worktree (`gh pr checkout <number>`).
2. Read the PR comment that starts with `<!-- potts-code-stats -->` (posted by the `Code stats` GitHub workflow for the PR's current head). If it is missing or older than the head, compute it yourself: `timeout -s KILL 600 ~/potts-queue/julia-scoped.sh --startup-file=no .github/ci/code_stats.jl --base <merge-base worktree> .` (create the merge-base worktree under `~/potts-ci/` and remove it afterwards).
3. For every stat whose count changed, and every listed new hit, read the hunk in `git diff origin/main...HEAD` and classify it:
   - **rule break**: it breaks a rule in `CLAUDE.md` or `DECISIONS.md` (for example a raw host transfer on the step path outside the counting helpers (`D-085`), model or author names in core code (`D-051`), `error(...)` or a bare `catch`, `@generated`, an unparameterized `::Function` argument, `Float64` in a device struct (`D-007`), `@inbounds` with no bounds reason, a line over 92 columns);
   - **explained**: the PR body, a commit message or an adjacent comment gives the reason;
   - **needs a reason**: neither of the above.
   A decrease needs no reason; mention it only if it removes something a test relied on.
4. Post one PR comment (not a review verdict) titled `Code stats review`, with one line per change: stat, `file:line`, class, and one sentence of reasoning. Say "No stat changed" when that is the case. Never invent counts: quote the report or your own run.
5. Remove the `stats:review` label and call `hub.finish_execution`.
