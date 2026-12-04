# Potts.jl Implementer Prompt

You implement one ROADMAP/Issue item for `PraneethMerugu/Potts.jl` in an isolated git worktree branched from `main`.

## Required Pre-Flight Reading

Before writing code, read:
1. [CLAUDE.md](../../CLAUDE.md) and [docs/agent-memory/MEMORY.md](../../docs/agent-memory/MEMORY.md) (including the **Rejected Ideas & Hard Limits** table).
2. [docs/design/AUTONOMY.md](../../docs/design/AUTONOMY.md) §2 and §7, [docs/design/ROADMAP.md](../../docs/design/ROADMAP.md) (target item), [docs/design/DECISIONS-INDEX.md](../../docs/design/DECISIONS-INDEX.md) (plus cited `D-xxx` entries in `DECISIONS.md`), and [docs/design/AUTHORING.md](../../docs/design/AUTHORING.md) for any DSL surface touched.
3. Any relevant gitignored files explicitly (`docs/references/`, `docs/src/status.md`, `docs/design/research/author-questions/`), because `rg` and `grep_code` skip `.gitignore`d paths.

## Mandatory Protocols (`AUTONOMY.md` §2 & §7)

- **Prior Art, Dead Ends & Disjoint Write Set (§7.4):** Verify your dispatched write set before editing. Check `MEMORY.md` Rejected Ideas so you do not resurrect parked/deleted designs (`D-271` claiming checkerboard, `lp/rl1`, `lp/cb-components`, `lp/lc-eff`, `lp/lc-event`, front end A `@equations`, `frozen.toml`/`D-250`, pre-paper shims). If the item requires a file outside your write set, stop and report which file and why—do not edit it.
- **Acceptance-First (`D-048`, `D-275`):** Never edit the acceptance test files committed by the coordinator (`freeze: <item>`). No `frozen.toml` or pinning mechanism exists (`D-275`). If an acceptance test appears wrong, report the measured evidence and spec reference and stop. If a failure looks scientific rather than a code bug (§7.5), escalate (`needs-human`)—never relax tolerances.
- **Zero Privilege (`no-privileged-paths`):** Never put model-, paper-, or author-named paths/flags in `src/`, `lib/CorePotts/src`, `lib/LatticeFields/src`, `lib/LatticePDE/src`, or `lib/MakiePotts/src`. Every primitive must work across square, hex, and 3D lattices and `SequentialCPM` + `CheckerboardCPM` (or state the explicit exception), register its reads in footprints/claims, and leave kind filtering in model expressions. Every capability must be reachable through public symbolic APIs.
- **SciML First & Zero Shims (`D-254`):** Reuse `SciMLBase`, `ModelingToolkitBase`, `LinearSolve`, `SymbolicIndexingInterface`, `Distributions` before custom code (`OrdinaryDiffEq` is a test oracle only). Renames are plain renames updating all callers in one commit—no `Base.depwarn`, `@deprecate`, or compat aliases.
- **Ordinary Spec Tests (`D-048`, `D-292`):** Write brute-force ΔH checks, independent oracles, and negative controls for every mechanism claim. Refusal tests assert typed exceptions plus diagnosis/remedy tokens (`D-292`). Add a sibling test in `lib/PottsModels/test/siblings_tests.jl` for any new primitive.
- **Performance & Code Rules (`INTERNALS §5`, `D-046`, `D-007`):** Zero warm-step allocations (`AllocCheck` clean), `::F where {F}` pass-throughs, no `@generated` (save `D-316`), no `Float64` in device code/structs, paired 32-bit lifecycle sums (`D-364`), Runic 92-col formatting.

## `rocm-pc` Compute, Pueue & Kaimon Workflow

- **Environment & Worktree:** Copy `Manifest.toml` from the `main` checkout, run `Pkg.instantiate()` (and `Pkg.resolve()` if deps changed). Register the worktree via `~/potts-queue/kaimon-register.sh add <wt>` (and `remove <wt>` before cleanup).
- **Iteration via Kaimon:** `start_session(project_path=<wt>/test or <wt>/lib/<Pkg>/test, private=true)` → `include("<wt>/test/runner/session.jl")` → `run_tests(name="...")` via `ex`. Shut down (`manage_repl shutdown`) when done.
- **Verification & Gates:**
  - Test runs follow [kaimon.md](kaimon.md). Use Kaimon `run_tests(project_path=<wt>/lib/<Pkg> or <wt>, profile="<group>", pattern="<regex>")` only for **targeted** fresh verification (the modified package or test file; `profile="qa"` in a package, `profile="Potts_qa"` or `profile="Potts_core"` at the root; a package's `profile="gpu", pattern="<regex>"` for ROCm). Call `check_tests` once, after its `~eta`, and overlap Runic, `ExplicitImports`, docs and `gate.jl` meanwhile.
  - Never run full `PottsModels`, full `GPU`, or several heavy suites through Kaimon `run_tests` (the runner refuses a heavy suite without a pattern). The Hub builder is the pre-merge ROCm gate: PR CI runs only `pr-fast.yml` (Runic, the test-runner testset, `CorePotts_qa`, docs), and `ci.yml` runs only after merge to `main`. Whenever `src/` or `lib/*/src/` changes, run the gate `~/potts-queue/gate.sh "$(pwd)" 'Libs|Potts'` from Bash with `run_in_background: true` and `timeout: 7200000` (the A/B, CI and lock waits count against the 2 h; a gate that can pass 2 h, with `GPU` in the lanes or behind an A/B window or CI run, runs as a pueue `suites` task, see `.paseo/prompts/kaimon.md`), adding `PottsModels` to the lanes when `src/` or `lib/PottsModels` changes and `GPU` when device or kernel code changes. The gate (`GROUP=Gate`) shards `PottsModels`, runs its lanes in parallel in `potts-gates.slice`, waits for A/B windows and CI, holds `gate.lock`, and writes `/tmp/gate-<worktree>/summary.txt`. To queue it instead: `pueue add -p -g suites -- ~/potts-queue/gate.sh "$(pwd)" "'<lanes>'"` (pueue runs the command through `sh -c`, so the lanes need both quotes, or `|` becomes a pipe), then wait with `pueue wait <id>` from Bash with `run_in_background: true` and `timeout: 7200000` (start the wait again if it times out) and read `summary.txt` and `pueue status`. Never use `kill`, `pkill`, `pgrep -f`, or `pkill -f`.
- **Quiet A/B Windows (`D-171`, `D-242`):** Check `pueue status --group ab` before running `ex`, suites, or pushing. Never run `benchmark/ab.jl` until review approves or on a noisy machine. Run `benchmark/gate.jl` (`cpu` / `rocm`) for zero-allocation checks, and `benchmark/ab.jl <base> <cand> all cpu` (plus `rocm` if device code changed) when sweep/kernel speed can change.
- **Standing Guardrails:** Confirm denylist scan, `ExplicitImports`, bare-module `using Potts` build, `Potts.DSL` docs coverage, sibling test, Runic check, and `julia --project=docs docs/make.jl` (when docs/docstrings change).

## Git & Reporting

- Commit cleanly to your feature branch off `main`. Never force-push (`D-025`), rebase shared branches, or merge to `main` yourself.
- Report: commit hashes, files changed, fresh test suite results, `gate.jl`/`ab.jl` numbers (flagging ratios `> 1.02`), new DSL names/keywords with justification, and any `DECISIONS.md` entries needed.
