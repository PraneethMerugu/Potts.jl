# PottsDynamics.jl — Agent Working Rules

Design lives in `docs/design/` (read [AUTONOMY.md](docs/design/AUTONOMY.md) first; [ROADMAP.md](docs/design/ROADMAP.md) holds milestones; [DECISIONS-INDEX.md](docs/design/DECISIONS-INDEX.md) indexes `D-001`–`D-413` in [DECISIONS.md](docs/design/DECISIONS.md)). Read [docs/agent-memory/MEMORY.md](docs/agent-memory/MEMORY.md) at the start of every session.

## Layout and Environments

One Julia ≥ 1.13 workspace (`julia = "1.12 - 1.13"`): root [Project.toml](Project.toml) lists every package and test project under `[workspace]` with one gitignored `Manifest.toml`. Never add a `Manifest.toml` or nested `[workspace]` anywhere else.

- `src/` — `PottsDynamics` (`ModelingToolkitBase` W-lite symbolic layer, lowering, codegen)
- `lib/CorePotts` — numerical solvers, lockless checkerboard, lifecycle pipeline (no Symbolics)
- `lib/LatticeFields` — field grids, KA stencil executor, coarse folds
- `lib/LatticePDE` — MTK `PDESystem` discretizer and explicit/implicit/steady solvers
- `lib/CorePotts/ext/CorePottsMakieExt.jl`, `lib/LatticeFields/ext/LatticeFieldsMakieExt.jl` — plotting recipes, loaded with a Makie backend
- `lib/PottsModels` — published paper models (`using PottsDynamics` only)

Tests: `julia --project=test test/runtests.jl` with `GROUP=All|CorePotts|LatticeFields|LatticePDE|PottsModels|PottsDynamics|Makie` (`POTTS_GPU=rocm`), or `julia --project=lib/<Pkg>/test lib/<Pkg>/test/runtests.jl`.

**Gitignored files:** `rg` and `grep_code` skip `.gitignore`d paths. Read `docs/references/`, `docs/src/status.md`, and `docs/design/research/author-questions/` explicitly when needed.

## Compute & Kaimon (`rocm-pc`)

Rules: [tools/kaimon.md](tools/kaimon.md); scripts: [tools/pc/README.md](tools/pc/README.md).

- **40G scope + timeout:** Run every direct Julia job as `timeout -s KILL <secs> ~/potts-queue/julia-scoped.sh <julia args>` (`MemoryMax=40G`, no swap), e.g. `GROUP=<group> ... --project=test test/runtests.jl`.
- **No process killing:** Never run `kill`, `pkill`, or `pgrep -f`/`pkill -f` (self-match hazard). Poll saved PIDs (`kill -0 $pid`).
- **Quiet A/B windows:** An A/B (`~/potts-queue/ab.sh <base-dir> <cand-dir> <cases> <cpu|rocm>`, or the nightly `nightly-bench.yml`) holds `~/potts-queue/ab.lock`, and scoped runs wait for it. While `flock -ns ~/potts-queue/ab.lock true` fails, do not push to `main` (it starts ~30 min of CI) and do not run Kaimon `ex`.
- **Kaimon MCP (`http://localhost:2828/mcp`):**
  - Register worktrees with `~/potts-queue/kaimon-register.sh add <wt>` (`remove <wt>` before cleanup).
  - Iterate in a private session: `start_session(project_path=<wt>/test or <wt>/lib/<Pkg>/test, private=true)` → `include("<wt>/test/runner/session.jl")` → `run_tests(name="...")` via `ex`; shut down (`manage_repl shutdown`) when finished. Never report `ex` timings.
  - Verify fixes in a clean process via **targeted** `run_tests(project_path=<wt>/lib/<Pkg> or <wt>, profile="<group>", pattern="...")`: the profile is the test group (generated `kaimon.toml`; `profile="gpu"` in a package or `profile="GPU", pattern="<regex>"` at the root for ROCm). Call `check_tests` once after its `~eta`. Full `PottsModels`, `GPU` or `All` need a pattern under Kaimon; CI runs the whole suites.

## Code Rules (`INTERNALS §5` & `D-046`)

- No `@generated`, no heterogeneous tuple recursion (`D-316` callback/group tuple exception only); models vary only via `RuntimeGeneratedFunctions` (`drop_expr`'d).
- `CorePotts`/`LatticeFields`/`LatticePDE` types must not encode model content (`D-046` allows RGF ids, parameter `NamedTuple`, `SMatrix` sizes, state `NamedTuple`s).
- `@inline` only on leaf primitives; no `@inbounds` without adjacent bounds proof; no `throw` inside kernels (set status word).
- Every pass-through of a function argument is `::F where {F}`. Closures passed to `ntuple` etc. must not reassign captured variables.
- Device code and structs must not touch `Float64` (Metal has no doubles).
- Warm `step!` allocates zero bytes (`AllocCheck` clean). No pre-paper shims or `depwarn`s (`D-254`).
- **Runic style** (92 cols) checked on all `.jl` files by CI (`format` job, `.github/ci/runic`); `ExplicitImports` clean.

## Docs, Git & Ecosystem Context

- Follow [STYLE.md](docs/design/STYLE.md) (American spelling, STE rules, glossary).
- Repo is `PraneethMerugu/PottsDynamics.jl` targeting **`main`**. Never force-push (`D-025`). Never commit `docs/references/` or `docs/design/research/author-questions/`.
- Ecosystem reference outside this repo: `~/PottsEcosystem/AGENTS.md`.
