# PottsDynamics.jl — Agent Working Rules

Design lives in `docs/design/` (read [AUTONOMY.md](docs/design/AUTONOMY.md) first; [ROADMAP.md](docs/design/ROADMAP.md) holds milestones; [DECISIONS-INDEX.md](docs/design/DECISIONS-INDEX.md) indexes `D-001`–`D-412` in [DECISIONS.md](docs/design/DECISIONS.md)). Read [docs/agent-memory/MEMORY.md](docs/agent-memory/MEMORY.md) at the start of every session.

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

## Compute, Pueue & Kaimon (`rocm-pc`)

- **40G scope + timeout:** Run fresh Julia jobs via `~/potts-queue/julia-scoped.sh` (`MemoryMax=40G` systemd scope) wrapped in `timeout -s KILL <secs>`.
- **No process killing:** Never run `kill`, `pkill`, or `pgrep -f`/`pkill -f` (self-match hazard). Poll saved PIDs (`kill -0 $pid`) or `pueue status`.
- **Pueue lanes & quiet A/B windows:** `suites` (`slots=1`, cores `0-11,16-27`), `ab` (`slots=1`, quiet machine), `heavy-models`. Check `pueue status --group ab` before running anything; during an A/B, hold pushes to `main` (CI takes ~30 min), Kaimon `ex`, and research screens.
- **Kaimon MCP (`http://localhost:2828/mcp`):**
  - Register worktrees with `~/potts-queue/kaimon-register.sh add <wt>` (`remove <wt>` before cleanup).
  - Iterate in a private session: `start_session(project_path=<wt>/test or <wt>/lib/<Pkg>/test, private=true)` → `include("<wt>/test/runner/session.jl")` → `run_tests(name="...")` via `ex`; shut down (`manage_repl shutdown`) when finished.
  - Verify fixes in a clean process via **targeted** `run_tests(project_path=<wt>/lib/<Pkg> or <wt>, profile="<group>", pattern="...")`: the profile is the test group (generated `kaimon.toml`; `profile="gpu"` in a package or `profile="GPU", pattern="<regex>"` at the root for ROCm). Call `check_tests` once after its `~eta`. Full or multi-suite gates (including the full `GPU` group) run only as `GROUP=Gate` via `~/potts-queue/gate.sh <wt> '<lanes>'` (Bash `run_in_background` with `timeout: 7200000`, or a pueue `suites` task when it can pass 2 h, as with `GPU`; `.paseo/prompts/kaimon.md`); A/Bs run only through the pueue `ab` lane. The runner refuses full `PottsModels`, full `GPU` or `All` under Kaimon without a pattern. Rules: [.paseo/prompts/kaimon.md](.paseo/prompts/kaimon.md).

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
