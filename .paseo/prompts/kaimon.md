# Julia test runs on `rocm-pc`: Kaimon and the gate

The one rule for test runs on the PC. `implementer.md` and the triggers point here.
`test/README.md` describes the runner, the profiles and the gate in full.

- **Register** the worktree: `~/potts-queue/kaimon-register.sh add "$(pwd)"`, and `remove`
  before cleanup.
- **Iterate** in a private warm session: `start_session(project_path=<wt>/test or
  <wt>/lib/<Pkg>/test, private=true)`, then `include("<wt>/test/runner/session.jl")` and
  `run_tests(name="...")` through `ex`. Shut it down with `manage_repl(command="shutdown")`
  when done.
- **Verify** in a fresh process with Kaimon `run_tests(project_path=<wt> or <wt>/lib/<Pkg>,
  profile="<group>", pattern="<regex>")`. The profile is the test group: each package root
  has a generated `kaimon.toml` with one profile per group of its `test_groups.toml`. Without
  a profile, a run is the package's `kaimon_default`: `PottsDynamics_core` at the root, `core` in
  CorePotts, LatticePDE and PottsModels, and `All` in LatticeFields. Examples:
  `project_path=<wt>/lib/CorePotts, profile="qa"`; `project_path=<wt>, profile="PottsDynamics_qa"`;
  ROCm: `project_path=<wt>/lib/<Pkg>, profile="gpu", pattern="<regex>"` or
  `project_path=<wt>, profile="GPU", pattern="<regex>"`. A `pattern="group=..."` throws.
- **One `check_tests` per run**, after the reported `~eta`; do Runic, `ExplicitImports` and
  docs meanwhile. A Kaimon job notice does not replace it: notices do not reach Paseo and
  Hub agents.
- **Heavy suites** (`All`, `GPU` and `PottsModels` at the root; `All` and `core` of
  `lib/PottsModels`) run under Kaimon only with a pattern. A whole heavy suite, or more than
  one suite, runs only as the gate.
- **The gate** is `GROUP=Gate`: whole suites in parallel lanes, each pinned to its own cores
  and 40G scope. Start it from Bash with `run_in_background: true` and `timeout: 7200000`:
  `~/potts-queue/gate.sh "$(pwd)" '<lanes>'`. `<lanes>` is a regex on the lane sets `GPU`,
  `Libs`, `PottsDynamics` and `PottsModels` (a full match); without it, `Libs`, `PottsDynamics` and
  `PottsModels` run. The logs and `summary.txt` are in `/tmp/gate-$(basename "$(pwd)")`; the
  exit code is non-zero when a lane failed. Without `timeout`, Bash stops a background
  command after 30 min. At the timeout, the gate and all its lanes stop and no
  `summary.txt` is written. The A/B, CI and lock waits count against the 2 h. A gate waits
  for A/B windows and CI and holds `gate.lock` exclusively; Kaimon test runs share the lock,
  so the two never overlap. Kaimon `run_tests(project_path=<wt>, profile="Gate",
  pattern="<lanes>")` runs the same gate, but its end does not wake an idle agent, so Hub
  runs use `gate.sh`.
- **A gate that can pass 2 h** (`GPU` in the lanes: its two lanes took 40 and 48 min,
  and the whole gate 50 min, on 2026-12-04 (`D-375`); or an A/B window or CI run in
  progress) runs as a pueue `suites` task: `pueue add -p -g suites --
  ~/potts-queue/gate.sh "$(pwd)" "'<lanes>'"` (`-p` prints the task id; pueue runs the
  command through `sh -c`, so the lanes need both quotes, or `|` becomes a pipe). Wait with
  `pueue wait <id>` from Bash with `run_in_background: true` and `timeout: 7200000`, and
  start the wait again if it times out (the task goes on). When it ends, read
  `/tmp/gate-$(basename "$(pwd)")/summary.txt` and `pueue status`.
- **Which lanes** before a PR (`pr-fast.yml`, and `pr-tests.yml` with the CPU suites that the
  change affects, run on PRs on GitHub-hosted runners; post-merge on `main`, `ci-cpu.yml`
  runs every CPU suite on GitHub (for a push that a test can see) and `ci.yml` the ROCm
  `GPU` group on this PC):
  Under Hub triggers (`D-374`, 1h token cap), no trigger runs CPU `gate.sh` lanes: the review
  starts when the PR's "CPU tests" check ends (`pr-cpu-review.yml` adds `needs-review`) and
  reads it, and `github-pr-gate-gpu.yml` runs package/targeted ROCm suites. A local CPU gate is optional; for local/manual gates,
  when `src/` or `lib/*/src/` changes run `Libs|PottsDynamics`, add `PottsModels` when `src/` or
  `lib/PottsModels` changes, and add `GPU` when device or kernel code changes.
- Direct Julia runs go through `~/potts-queue/julia-scoped.sh` inside `timeout -s KILL
  <secs>`. Never use `kill`, `pkill`, `pgrep -f` or `pkill -f`.
