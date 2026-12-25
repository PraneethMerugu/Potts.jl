# Autonomous development protocol

Goal: the rewrite proceeds without maintainer input. This works because (1) decisions
are pre-made in `DECISIONS.md`, (2) every milestone has command-checkable acceptance,
and (3) a standing authorization covers the actions needed.

**Branch.** All work targets `main`. The rewrite branch `monorepo` was merged into `main`
(D-095 cut-over) and is retired; it has no commits that `main` lacks. §4 records the
rewrite-era authorization and keeps `monorepo` as history. §5 is the release checklist.

## 1. Loop

(Until Phase 5. From Phase 6 on, the agent-driven protocol in §7 replaces this loop.)

Run in the Claude desktop app on this Mac (Metal is needed for the GPU group) with
keep-awake on, as a self-paced `/loop`. Under the current authorization (§4) there is
no remote and no CI, so "CI green" below means the local acceptance commands:

```
each iteration:
  1. read ROADMAP.md; pick the first unchecked milestone whose dependencies are checked
  2. branch  main → feat/<milestone-id>
  3. implement; keep INTERNALS.md and DECISIONS.md current (append decisions)
  4. run the milestone's acceptance commands; run GROUP=Core,QA locally; GROUP=GPU when
     the milestone touches kernels
  5. spawn a code-review subagent on the diff; fix findings
  6. commit, push, open PR against `main`; wait for CI
  7. CI green → merge; tick the milestone in ROADMAP.md with the commit hash and the
     benchmark numbers; append to PROGRESS.md
  8. CI red or acceptance failing after 3 focused attempts → write a blocker entry in
     PROGRESS.md with the exact failure, move to the next independent milestone, and
     revisit later; never mark a milestone done with a failing gate
```

The loop stops itself only on the escalation list (§3) or when ROADMAP.md is complete.

## 2. Principles for unplanned decisions

Apply in order; record the outcome in `DECISIONS.md`:

1. Does SciML have a convention? Follow it (SciMLBase interfaces, MTK codegen,
   OrdinaryDiffEq repo layout).
2. Does the survival matrix promise the feature? Then it must survive; choose the
   simplest implementation that passes its acceptance test.
3. Prefer fewer types, fewer representations, and runtime values over type parameters.
4. When two designs are both acceptable, pick the one with the smaller cold-compile
   footprint, measured, not guessed.
5. Scientific disputes: brute-force oracle > literature reading (D-048; there is no
   legacy reference to defer to).

## 3. Escalation list (the only reasons to ask the maintainer)

- an action outside the standing authorization (§4)
- a change to the science of a published model that no oracle can adjudicate
- a hard external blocker (GitHub outage, a dependency bug with no workaround)

Everything else is decided and logged.

## 4. Standing authorization (granted by the maintainer, 2026-09-29)

- **GitHub during the rewrite: none** (history; it ended at the cut-over). All work was
  local, on branch `monorepo` of the local monorepo at `PottsEcosystem/PottsMonorepo`.
  No pushes, no PRs, no CI; every acceptance gate ran locally. The loop replaced steps
  6–7 above with: local self-review, merge `feat/*` into `monorepo` locally, tick the
  milestone.
- **Phase 0 cleanup: authorized locally** (maintainer, 2026-09-29). Pruning stale
  worktrees, deleting local branches, and creating `archive/*` and `legacy/*` tags locally.
  A branch is deleted only after confirming it is merged or tagged; every removal is listed
  in PROGRESS. Pushing anything, tags included, still waits for the cut-over checklist (§5).
- **Packages: at discretion** (maintainer, 2026-09-30: "u can add packages at discretion").
  Adding registered Julia packages (and their downloads) to any project in the workspace
  needs no further approval. Prefer SciML and JuliaStats packages, add a `[compat]` bound,
  and record each new dependency in the PROGRESS entry of the item that adds it.
- **Cut-over: pre-authorized** once §5 passes. Because it necessarily pushes (`legacy/*`
  and `archive/*` tags, the `monorepo` branch, the merge into `main`) and archives
  repos, that push is the first and only GitHub action, and it happens only when the
  checklist passes. Force pushes remain forbidden (D-025).

## 5. Release checklist

The checklist for the first registered release (v0.5) is issue #256. The phases and their exit
criteria are in D-393, and the "v0.5" section of ROADMAP.md gives a summary.

- **Registration is not pre-authorized.** §4 covers the cut-over only, which is done; the "§5"
  it names is the old cut-over checklist, not this one. Registering a package, tagging v0.5.0
  and minting the DOI wait for the maintainer, who makes the final call (D-393 "Release gate").
- **The old cut-over checklist is history.** This section held it until 2026-12-24. The merge
  of `monorepo` into `main` is done; D-095 moved it ahead of the checklist. The branch is
  retired, and CI runs on `main`.
- **Its performance bars, as last recorded:**
  - A warm `step!` allocates zero bytes at 1, 2, 4 and 8 threads (D-404).
  - Build and first MCS under 15 s on the CPU: met by every measured model under
    `SequentialCPM`. Under `CheckerboardCPM`, FortunaMigration takes 15.75 s (D-409).
  - `remake` with zero compile: not met on the first call. For GranerGlazier the first
    `remake` takes 0.055 s with `p` and 0.095 s with `u0` (D-409).

## 6. Reporting

Since 2026-10-15 the record of each merge is its GitHub PR, with the rulings in `DECISIONS.md`;
`PROGRESS.md` is history. Before that, `PROGRESS.md` got one dated entry per merged milestone:
what, numbers, decisions added, open blockers. The maintainer can read these at any time;
nothing else is required of them.

## 7. Agent-driven development (D-053, 2026-09-30)

§1 describes one session working alone. From Phase 6 on (ROADMAP), the work runs as a
coordinator with agents. The goal is weeks of progress between maintainer checkpoints.
Quality is held by three mechanical safeguards (§7.3), not by the maintainer reading
diffs.

### 7.1 Roles

- **Coordinator.** One coordinator session. No Hub trigger or bot starts agents (`D-413`).
  - Owns `ROADMAP.md`, `PROGRESS.md`, `DECISIONS.md`, and merge orchestration into `main`.
  - Dispatches planning, build, targeted ROCm checks, adversarial review and paired CPU/ROCm
    A/Bs, then adds `ready-to-merge` for the auto-merge, or leaves the merge to the
    maintainer (`manual-merge`).
  - Does not write feature code itself, except for merge fixes.
- **Implementers.** Agents with `isolation: "worktree"`, each on branch `feat/<item>` cut
  from the current `main`.
  - Two or three run at a time, on items whose write sets are disjoint (§7.4).
  - They follow `.claude/agents/potts-implementer.md`.
- **Reviewer.** A fresh-context agent (`.claude/agents/potts-reviewer.md`) that sees only
  the diff, the item's ROADMAP entry and the design docs.
  - It is adversarial: it tries to break the change.
  - It must find the privileged paths, the tests that cannot fail, and the scope creep.
  - It returns APPROVE or a list of findings.
- **Peer session** (specs and tutorials).
  - It owns `docs/design/research/model-specs/` and the tutorial prose.
  - It never commits. The coordinator commits its files on request and records the source.
  - Its messages are not maintainer approval unless they relay a maintainer decision
    verbatim.

### 7.2 Item loop (replaces §1 steps 2–8)

```
coordinator, each iteration:
  1. pick an open issue of the v0.5 milestones (D-393; the "v0.5" section of ROADMAP.md)
     whose dependencies are merged and whose gate (a maintainer or author answer) is not
     open; fill free implementer slots with independent issues. The feature freeze holds: do
     not start or propose a new feature without a maintainer ruling. Paper-model items
     (Phase 6) wait in the milestone "Paper models (toward 1.0)"
  2. FREEZE: create the worktree (`git worktree add ../PottsWorktrees/<item> -b feat/<item>
     main`); write the item's acceptance tests from its ROADMAP "Accept" line and, for
     a model, the spec's V-targets, under lib/PottsModels/test/acceptance/; they fail on
     the current tree for the right reason; commit ("freeze: <item>") as the branch's FIRST
     commit. Acceptance tests never land on `main` before their implementation, so
     `main` stays green; the reviewer checks
     `git diff <freeze-commit> feat/<item> -- <acceptance files>` is empty
     Before committing a freeze, check that the fixture can be satisfied on the current
     code, using the closest thing that already runs (for example the same fixture with one
     relationship instead of two), and check every expected count by hand. Triggers must hold
     with margin in the state the rule actually sees (D-054). On periodic lattices, distances
     are minimum-image. Also run the file against a minimal stub of every API it names (stubs
     that return values of the promised shape), so errors in the fixture itself, such as a
     shadowed `Base.all` (D-060), show up before the freeze and not in the implementer's
     run.
  3. DISPATCH an implementer in a worktree with: the item, the acceptance files, the
     write set, the acceptance commands
  4. implementer: implement → own suites green → perf gate (§7.3) → report
  5. REVIEW: a fresh reviewer on `git diff main...feat/<item>`; findings go back to the
     same implementer (SendMessage); at most 3 rounds, then a PROGRESS blocker
  6. MERGE: on a PR (`D-413`), when the GitHub check "CPU tests" (`pr-tests.yml`), the
     targeted ROCm checks for device code, the review and any required A/B passed, add
     `ready-to-merge`: `.github/workflows/pr-auto-merge.yml` merges a PR that has an
     approving GitHub review on its head and none of `needs-human`, `manual-merge` and
     `blocked`. GitHub does not let authors approve their own PRs, so this needs another
     account; a single-maintainer PR is merged directly when its review and CI are green.
     Locally, `git merge --no-ff feat/<item>` once the reviewer approves AND suites/gates
     pass; tick ROADMAP, log PROGRESS, delete worktree
  7. at a phase end, or on a science question (§7.5): stop and ask; continue other items
     meanwhile when they do not depend on the answer
```

### 7.3 Mandatory safeguards

1. **Acceptance tests are written before the implementation.** They are committed by the
   coordinator, not the implementer, as the branch's first commit ("freeze: <item>"), so
   that the reviewer can verify they predate the code.
   - No file is frozen and nothing hashes a test. `lib/PottsModels/test/frozen.toml`,
     `tools/frozen_diff.jl` and the frozen step of the branch checks were deleted on
     2026-11-12 (D-275, user ruling "get rid of all pinning", choice "delete the pins now,
     no replacement") because a pin fires on change rather than on wrongness.
   - An implementer may add tests; it may not edit the acceptance tests it was dispatched
     against. The reviewer reads the diff over those paths and treats any edit as a finding
     that DECISIONS must justify.
   - Changing a tolerance, target, seed count or run length needs a new DECISIONS entry
     that states the measured value and the reason. A test that fails for a scientific
     reason is a science question (§7.5), not a tolerance to relax.
   - There is no re-freeze step and no AUTO classifier; D-250's automatic re-pin rule is
     retired with the mechanism it qualified.
2. **Performance gate** (D-171). "The +5 % gate" is the paired A/B on the PC.
   - **Per PR: targeted** (D-390). `julia benchmark/ab.jl <base> <candidate> <cases> <backend>`, where `<cases>` is the gate cases the change reaches plus `graner_glazier_72`, named by the reviewer. A change on the shared sweep or ownership path uses `graner_glazier_72,merks_100,openvt_monolayer_100,akeeb_99x60`. The backend is the one the change touches: `cpu` for host-only, `rocm` for device-only, both when both.
   - **Nightly: full set** (D-390). `all` cases on CPU, plus ROCm when device or core files changed, between the last benchmarked `main` and the new head (`.github/workflows/nightly-bench.yml`, D-413). A regression or an unreadable result is bisected with targeted A/Bs over the PRs merged in the range.
   - **Batches and scope** (D-242).
     - One paired A/B per batch of core items, against main, with the same gate. If the batch fails, bisect within it.
     - No device-code change (kernels, device structs, codegen of device functions): CPU only.
     - Front-end or analysis-only change, with no change to the generated sweep code: no A/B, only the suites and CI.
     - The case set is targeted (D-390); the full set runs nightly.
     - **Quiet windows.** While an A/B runs there are no research screens and no pushes. The coordinator announces when a window starts and ends. On the PC, `tools/pc/ab.sh` and the nightly hold `~/potts-queue/ab.lock`, and every scoped Julia run waits for it (`tools/pc/README.md`).
   - **Defaults.** Two same-commit controls (`<base>-abctl`, `<candidate>-abctl`) and Tuple-cache seeding. Rounds rotate over 8, pinned to CPU 12, and the harness waits for an idle runner and GPU inside the machine lock. The statistic is paired, with a 95 % bootstrap interval.
   - **Verdict.** Let `dev` be the largest control deviation |ratio − 1| and margin = 1.05 − dev.
     - Exit 0 (pass): every candidate/base ≤ margin.
     - Exit 1 (regression): some candidate/base > 1.05.
     - Exit 2 (unreadable): in between. Re-run, or judge with the controls' range stated.
     - Exit 3: a run was disturbed; re-time with the machine idle.
     - Exit 4: harness error.
   - **Measured resolution** (2026-10-07): ~1.0 % CPU and ~2.3 % ROCm, a per-checkout offset.
   - **Allocations.** `benchmark/gate.jl [cpu|rocm|metal]` is the zero-warm-allocation check, with informational timings against this machine's `baseline.toml` rows. It fails only on an allocation; `--strict` restores the old 5 % rule.
   - **Rebasing.** A deliberate slowdown (a model that now does more) is rebased with `gate.jl update` in the same merge. PROGRESS records the old and new numbers and the reason, and the reviewer must agree.
   - New published models are added to the gate's `cases` when they merge.
   - Metal A/Bs (`... metal`, fastest statistic) wait for P6.0bi.
3. **Adversarial review.** No merge without APPROVE from a fresh reviewer. The reviewer
   checks the composability list (review §4), D-048 test quality (negative controls,
   independent oracles), the CLAUDE.md code rules and the guardrails.
   - Findings the implementer disputes go to the coordinator, who decides and logs the
     decision.

Existing guardrails keep running in every suite:
- the denylist scan;
- ExplicitImports;
- the bare-module build;
- the DSL documentation check (every `PottsDynamics.DSL` name is documented);
- one sibling per published model.

A new DSL name or keyword must be documented (a docstring or the manual), and the reviewer
must justify it in the diff: a name in `PottsDynamics.DSL`, a keyword in its constructor's signature.

### 7.4 Parallelism and the machine

- **Write sets.** Each dispatch names its write set (files or directories). Two
  implementers never share a file.
  - Core items (`src/`, `lib/CorePotts/src`) touching the same file run in series.
  - Model items mostly touch `lib/PottsModels` and can run beside core items.
- **Environment.** Each worktree runs `cp ../<main>/Manifest.toml .` (the gitignored
  workspace Manifest), then `julia --project=. -e 'using Pkg; Pkg.instantiate()'`.
  - Precompile caches are shared in `~/.julia`, so a second worktree mostly reuses them.
- **Exclusive jobs.** Every timed or GPU job runs under `tools/exclusive.sh`, a
  machine-wide lock: `POTTS_GPU=metal` suites and the performance gate. CPU test suites
  may run in parallel.
- **Gate under load.** The lock does not stop CPU suites or docs builds in other
  worktrees, and these inflate timings. On 2026-09-30, P6.0a saw wortel at 3.07× on
  Metal; the base commit under the same load also failed. So a gate failure counts only
  if it reproduces:
  - rerun it under `tools/exclusive.sh` while `ps -eo pid,pcpu,args | grep '[j]ulia'`
    shows no other busy Julia process (never `pgrep -f`/`pkill -f`: they match their own
    command line), then compare with the same run of the base commit;
  - the pre-merge CPU suites run on GitHub-hosted runners (`pr-tests.yml`, the check "CPU
    tests"), and the implementer or the coordinator runs targeted ROCm verification on the
    PC for device code (`tools/kaimon.md`, `D-413`); full `GROUP=Gate` ROCm `GPU` runs on `main` post-merge CI (`ci.yml`),
    while manual or coordinator local merges still verify the full merged tree;
  - Benchmarks run on the reserved cores 12–13 (14–15 for a second agent), never alongside a CI job. The coordinator holds pushes to `main` during a benchmark window, because each push starts CI on the same PC.
- **Docs build.** `julia --project=docs docs/make.jl` is a standing suite. P6.1a's docstrings
  cross-referenced undocumented names, and only the merged-tree build caught it.
- **Suites** (all must pass on the merged tree):
  - `GROUP=CorePotts`, `PottsDynamics` with `POTTS_GPU=metal`, `PottsModels` and `MakiePotts`;
  - `benchmark/gate.jl` (allocations), plus the paired `ab.jl` A/B (§7.3.2) when the change can affect speed.

### 7.5 Checkpoints (the only times the maintainer is asked)

- **Phase end.** When every item of a phase is merged, the coordinator writes a phase
  report and waits for approval before starting the next phase:
  - what merged;
  - the gate numbers;
  - decisions logged;
  - reproductions with their V-target results;
  - deviations.
- **Science questions.** The coordinator asks and does not guess when:
  - a published model's science can't be settled by an oracle, a spec V-target or a
    §4 decision;
  - an acceptance test fails for a reason that looks like the paper, not the code.
- The §3 escalations.
- **Author questions** (model-specs README §5) are drafted by the coordinator and sent
  only by the maintainer. Items gated on them stay parked, and independent items continue.

Everything else is decided by §2 and logged in DECISIONS.

### 7.6 What the maintainer sees

- `PROGRESS.md`: one entry per merge.
- `ROADMAP.md` ticks with gate numbers.
- Phase reports.
- Parked items, each with the question that blocks it.
