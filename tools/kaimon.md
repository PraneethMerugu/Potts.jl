# Julia test runs on `rocm-pc`

The one rule for test runs on the PC. `AGENTS.md` and `CLAUDE.md` point here. `test/README.md` describes the runner and the profiles in full, and `tools/pc/README.md` the scripts.

- **Register** the worktree: `~/potts-queue/kaimon-register.sh add "$(pwd)"`, and `remove` before cleanup.
- **Iterate** in a private warm session: `start_session(project_path=<wt>/test or <wt>/lib/<Pkg>/test, private=true)`, then `include("<wt>/test/runner/session.jl")` and `run_tests(name="...")` through `ex`. Shut it down with `manage_repl(command="shutdown")` when done.
- **Verify** in a fresh process with Kaimon `run_tests(project_path=<wt> or <wt>/lib/<Pkg>, profile="<group>", pattern="<regex>")`. The profile is the test group: each package root has a generated `kaimon.toml` with one profile per group of its `test_groups.toml`. Without a profile, a run is the package's `kaimon_default`: `PottsDynamics_core` at the root, `core` in CorePotts, LatticePDE and PottsModels, and `All` in LatticeFields. A `pattern="group=..."` throws. Examples:
  - `project_path=<wt>/lib/CorePotts, profile="qa"`
  - `project_path=<wt>, profile="PottsDynamics_qa"`
  - ROCm: `project_path=<wt>/lib/<Pkg>, profile="gpu", pattern="<regex>"`, or `project_path=<wt>, profile="GPU", pattern="<regex>"`
- **One `check_tests` per run**, after the reported `~eta`. Do Runic, `ExplicitImports` and docs meanwhile. A Kaimon job notice does not replace it: notices do not reach Paseo agents. A run that waits for a CI job or an A/B shows "0 testsets done".
- **Direct runs** go through the 40G scope, with a time limit:

  ```bash
  GROUP=CorePotts timeout -s KILL 3600 ~/potts-queue/julia-scoped.sh --project=test test/runtests.jl
  ```

  The wait for an A/B counts against the limit. From an agent, use Bash with `run_in_background: true` and a `timeout` longer than the limit (at most 7200000 ms).
- **Heavy suites** (`All`, `GPU` and `PottsModels` at the root; `All` and `core` of `lib/PottsModels`) run under Kaimon only with a pattern. A whole heavy suite is a direct run. For ROCm, set the device environment as CI does (`~/.bashrc` sets `HSA_OVERRIDE_GFX_VERSION`, which must be unset):

  ```bash
  env -u HSA_OVERRIDE_GFX_VERSION GPU_MAX_HW_QUEUES=8 GROUP=GPU POTTS_GPU=rocm \
      timeout -s KILL 7200 ~/potts-queue/julia-scoped.sh --project=test test/runtests.jl
  ```

- **Do not run `GROUP=Gate` here**, and the runner refuses the Kaimon profile `Gate`. Its lanes run in parallel and would share one 40G scope. CI uses it for the ROCm group (`ci.yml`).
- **Before a PR**, run targeted patterns only. The GitHub-hosted check "CPU tests" (`pr-tests.yml`) runs the CPU suites that the change affects. No workflow runs ROCm on a PR: when device or kernel code changes, run the targeted ROCm profiles of the touched packages here before the merge. After the merge, `ci-cpu.yml` runs every CPU suite and `ci.yml` the ROCm `GPU` group.
- **Timing:** an A/B by hand is `~/potts-queue/ab.sh <base-dir> <cand-dir> <cases> <cpu|rocm>`; the nightly one is `nightly-bench.yml`. While an A/B runs (`flock -ns ~/potts-queue/ab.lock true` fails), do not run `ex` and do not push to `main`. Never report a time from a warm session.
- Never use `kill`, `pkill`, `pgrep -f` or `pkill -f`.
