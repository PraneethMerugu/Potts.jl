# Workflow, Compute Infrastructure & Factory Rules

Execution, queue management, Kaimon REPL usage, and Paseo Hub factory topology on `rocm-pc`.

## 1. Option A Factory Architecture (`paseo-hub-factory-ruling`, 2026-11-30)

- **Single source of truth:** GitHub `PraneethMerugu/Potts.jl` targeting **`main`** (Issues, Milestones, PR state-machine labels), paired with **1 Discord server** (`#engine`, `#models` Forum, `#bugs-ci`, `#compute-ops`) and versioned `.paseo/` workflows/triggers. No Beads alongside GitHub Issues.
- **Self-hosted Paseo Hub on `rocm-pc`:** Tailscale Funnel (`tailscale funnel --bg 3000`) with `PASEO_HUB_APP_URL`, `PASEO_HUB_TRUSTED_CLIENT_IP_HEADER=x-forwarded-for`, restricted `PASEO_REGISTRATION_MODE`, separate GitHub OAuth App (user login) and self-owned GitHub App (`[bot]` PRs/webhooks), plus Discord **Message Content Intent**.
- **Scaling & human gates:** Isolated worktrees (`git worktree`), centralized model tiers, ≤ 2 autonomous fix retries before `needs-human`, and human merge gates on `main`. Never force-push (`D-025`).

## 2. `rocm-pc` Compute & Process Rules (`pc-kill-policy`, `pc-queue-two-lanes`, `D-248`)

- **40G Scoped Cap + Timeout:** Every Julia run on `rocm-pc` goes through `~/potts-queue/julia-scoped.sh` (systemd scope `MemoryMax=40G`, raised from `24G` on 2026-11-29) wrapped in `timeout -s KILL <secs>`.
- **Never kill processes manually:** Never run `kill`, `pkill`, or `pgrep -f` / `pkill -f` (shell command-line self-match hung an RPE wait for 10 h). Record `$!` to a pidfile and poll `kill -0 $pid`, or inspect `pueue status`. If a run hangs without a bound, report it to the user.
- **Pueue lanes & cores:**
  - `suites` (`slots=1`, cores `0-11,16-27`, yields to CI/A/Bs).
  - `ab` (`slots=1`, exclusive on cores `12-15` / quiet machine; drains `suites` first). Note: if `ab.sh` leaves `suites` paused after an aborted/waiting A/B, verify `pueue status` (deadlock fix `fix/ab-sh-release`).
  - `heavy-models` (and `full14` on `0-11,16-27`, paused around A/Bs and full 55G CI gates).
- **Quiet A/B Windows (`D-171`, `D-242`):** During an `ab` run, **no pushes to `main` (restarts ~30 min CI, `ci-push-cadence`), no `ex` in Kaimon, no research screens, and no suites**. Check `pueue status --group ab` first. Wait until review `APPROVE`s before queuing an A/B.
- **Case-insensitive output safety:** Never distinguish run directories/logs only by letter case (`a_s1` vs `A_s1`), so files stay portable to macOS (`case-insensitive-names`).

## 3. Kaimon MCP Workflow (`http://localhost:2828/mcp`, `kaimon-best-practices`)

- **Worktree registration:** Run `~/potts-queue/kaimon-register.sh add <worktree>` on creation and `remove <worktree>` before deleting it.
- **Warm iteration (`ex`):** `start_session(project_path=<wt>/test or <wt>/lib/<Pkg>/test, private=true)` → `include("<wt>/test/runner/session.jl")` → iterate with `run_tests(name="...")` inside `ex`. Revise reloads `src/`, `ext/`, structs, `const`s, and test files; restart on `Project.toml` or `__init__` changes. Shut down (`manage_repl shutdown`) when done.
- **Verification (`run_tests`):** Always verify fixes with a fresh `run_tests(project_path=<wt> or <wt>/lib/<Pkg>, profile="<group>", pattern=...)`; the profile is the test group (`kaimon.toml`, generated from `test_groups.toml`). Never report warm `ex` runs or Kaimon timings as gates or A/Bs: the gate is `GROUP=Gate` via `~/potts-queue/gate.sh` (or a pueue `suites` task), and A/Bs run via the pueue `ab` lane (`.paseo/prompts/kaimon.md`).
- **Kaimon limits:** Never run `ex` during an A/B window. `pkg_add`/`pkg_rm` are disabled. Semantic `search_code` is off—use `grep_code` or plain grep, and **explicitly read gitignored files** (`docs/references/`, `docs/src/status.md`, `docs/design/research/author-questions/`) directly since `rg`/`grep_code` skip `.gitignore`d paths.

## 4. `AUTONOMY.md` §7 Factory Discipline

- **Acceptance-first (`D-048`, `D-275`):** Coordinator commits acceptance tests first (`freeze: <item>`); implementers never edit dispatched acceptance paths.
- **Disjoint write sets (§7.4):** Two parallel implementers never share a file.
- **Science escalations (§7.5):** Never relax tolerances on scientific failures—escalate with `needs-human`.
- **Standing guardrails:** Denylist scan, `ExplicitImports`, bare-module `using Potts` build, `Potts.DSL` docs check, sibling test, and `docs/make.jl` build.
