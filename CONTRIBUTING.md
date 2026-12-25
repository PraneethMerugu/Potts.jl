# Contributing to PottsDynamics.jl

PottsDynamics.jl is a single Julia workspace (`Project.toml` `[workspace]`) that requires Julia 1.12 or 1.13.
The workspace keeps one gitignored `Manifest.toml` at the repository root. Never commit a `Manifest.toml` or a nested `[workspace]`.

## Use the development version

The user docs install the registered packages by name. To work on the code, or to use a version that is not registered yet, develop the packages from a clone instead. In a terminal, in a folder for your work:

```sh
git clone https://github.com/PraneethMerugu/PottsDynamics.jl
julia --project=.
```

Stay in the folder that holds the clone: in `PottsDynamics.jl` itself, `--project=.` would activate the workspace's PottsDynamics project, and the paths below would not resolve.

Then, in that Julia session:

```julia
using Pkg
Pkg.develop([PackageSpec(path = "PottsDynamics.jl/lib/CorePotts"), PackageSpec(path = "PottsDynamics.jl"),
             PackageSpec(path = "PottsDynamics.jl/lib/PottsModels"), PackageSpec(path = "PottsDynamics.jl/lib/LatticePDE")])
Pkg.add(["CairoMakie", "ModelingToolkitBase"])
Pkg.precompile()
```

LatticeFields comes with CorePotts and LatticePDE through their `[sources]`. Leave out the paths that you do not use. `Pkg.precompile()` compiles the packages, for several minutes. Without it, the first `using PottsDynamics` compiles them. To work inside the workspace itself (tests, docs), use the projects of the repository instead, as in the sections below.

## Test suites and `test_groups.toml`

Every package runs its tests with one runner, `test/runner/PottsTestRunner.jl`. Each test directory declares its groups in `test_groups.toml` (`test/test_groups.toml` and `lib/<Package>/test/test_groups.toml`).
Environment variables choose what runs, with the same names in every package; an unknown `GROUP` throws an `ArgumentError`.

```sh
GROUP=PottsDynamics julia --project=test test/runtests.jl
POTTS_TEST_NAME="coarse field" GROUP=PottsDynamics julia --project=test test/runtests.jl
```

| `GROUP` | Scope |
|---|---|
| `All` (default) | `LatticeFields`, `LatticePDE`, `CorePotts`, `PottsDynamics`, `Makie`, `PottsModels` |
| `PottsDynamics` | Every item of `test/`, without the plots |
| `Makie` | The plots: the items of `test/makie/`, with their QA |
| `CorePotts`, `LatticeFields`, `LatticePDE`, `PottsModels` | The `All` group of that package |
| `<Package>_<group>` | One group of `lib/<Package>/test` (for example `CorePotts_qa`, `LatticeFields_solvers`, `PottsModels_acceptance`) |
| `PottsDynamics_core`, `PottsDynamics_fields`, `PottsDynamics_symbolic`, `PottsDynamics_qa`, `PottsDynamics_gpu` | Parts of `PottsDynamics` |
| `GPU` | `LatticeFields_gpu`, `LatticePDE_gpu`, `CorePotts_gpu` and `PottsDynamics_gpu` on one device (`POTTS_GPU=metal\|rocm`); `PottsModels_gpu` is opt-in |
| `Multithreaded` | 4-thread checkerboard and `cell_sums` invariants (`julia -t 4`) |

The other variables are `POTTS_TEST_NAME`, `POTTS_TEST_TAGS`, `POTTS_TEST_QA`, `POTTS_TEST_WORKERS`, `POTTS_TEST_SHARD` and `POTTS_GPU`. [test/README.md](test/README.md) describes them, the groups of each package, and the `test_groups.toml` schema.

## Fast local loop (`test/runner/session.jl`)

Start a warm session to rerun individual `@testitem`s without restarting Julia. Test titles are plain descriptions, so select items by words in their titles, by a regex, or by tag:

```sh
julia --project=test -i test/runner/session.jl
```

```julia
run_tests(name = "coarse field")             # items whose name matches "coarse field"
run_tests(name = r"^a Coarse\(4\)")          # a regex
run_tests(tags = :fields_coarse)             # the items with a tag
run_tests(file = "fields_short_tests.jl")    # every item of one file
run_tests(name = "is_kind", workers = 1)     # in a fresh worker process
```

The same file starts a session for a package: `julia --project=lib/CorePotts/test -i test/runner/session.jl`. Revise picks up `src` edits when it is on the load path. Rerun through `runtests.jl` before you push: a long session can keep state that tests changed.

## Bounds checking (`--check-bounds`)

`test/runtests.jl` launches sublibrary runners with `--check-bounds=auto` unless the parent process sets `--check-bounds=yes` or `--check-bounds=no`.
Run with `--check-bounds=yes` when changing indexing, kernel bounds, or lattice layouts:

```sh
GROUP=LatticeFields julia --check-bounds=yes --project=test test/runtests.jl
```

CI runs `LatticeFields` under `--check-bounds=yes` on every push to `main`.

## Multithreaded tests (`-t 4`)

Run the multithreaded group with 4 Julia threads:

```sh
GROUP=Multithreaded julia -t 4 --project=test test/runtests.jl
```

## QA checks

Run the QA group of any package you touch:

```sh
GROUP=PottsDynamics_qa julia --project=test test/runtests.jl
GROUP=CorePotts_qa julia --project=test test/runtests.jl
GROUP=LatticeFields_qa julia --project=test test/runtests.jl
GROUP=LatticePDE_qa julia --project=test test/runtests.jl
GROUP=Makie julia --project=test test/runtests.jl      # the Makie extensions, QA included
GROUP=PottsModels_qa julia --project=test test/runtests.jl
```

The unified 5-package QA suites check `Aqua.jl` hygiene (including method ambiguities), `JET.jl` type stability, `AllocCheck.jl` zero-allocation hot paths, `ExplicitImports.jl` clean imports with extension loading, `Docs.undocumented_names` plus `docs/src` API documentation coverage, and core-package model-name and host-transfer guards.

## Formatting (`Runic.jl`)

The repository adopts [Runic.jl](https://github.com/fredrikekre/Runic.jl) for new and modified Julia code.
Format only the Julia files you edit; do not mechanically reformat unrelated files in feature or bugfix PRs.

```sh
runic --check --diff path/to/changed_file.jl
runic --inplace path/to/changed_file.jl
```

## Tracking known failures (`@test_broken`)

Never weaken tolerances, add version gates, or pin incidental literals to keep a broken test green.
Mark an unresolved, tracked failure with `@test_broken` and an adjacent comment naming the tracking issue (or `deviations.tsv` entry for paper reproductions) so CI keeps running the remaining checks and reports if the test starts passing.

## Documentation and doctests

Build the documentation and run all doctests offline from the repository root:

```sh
julia --project=docs docs/make.jl
```

The build writes the site to `docs/build` and never deploys it. CI hosts the docs on the `gh-pages` branch: a push to `main` updates [`dev/`](https://praneethmerugu.github.io/PottsDynamics.jl/dev/), and a tag `v*` adds its version and moves `stable/`.

Follow [docs/design/STYLE.md](docs/design/STYLE.md) for prose, docstrings, and terminology (American spelling, no em dashes).

## CI workflows

- `.github/workflows/pr-fast.yml`: runs on pull requests to `main` on `ubuntu-latest` for `Runic` formatting, test-runner checks, `CorePotts` QA (`Aqua`, `ExplicitImports`, `JET`, `AllocCheck`), and the documentation build.
- `.github/workflows/code-stats.yml`: runs on pull requests to `main` and posts one comment with source counts on the merge base and the head (raw host transfers, model names in core code, error forms, `@generated`, `::Function` arguments, `Float64` in adapted structs, `@inbounds`, lines over 92 columns), from `.github/ci/code_stats.jl`. No count fails the build: the reviewer asks for a reason where a count goes up.
- `.github/workflows/pr-tests.yml` ("PR CPU Tests"): runs on pull requests to `main` on `ubuntu-latest`. It runs the CPU test jobs that the change affects (`.github/ci/affected.jl`: the CPU groups in file shards, plus `LatticeFields` and `CorePotts` under `--check-bounds=yes`), and reports one check, "CPU tests", which auto-merge requires.
- `.github/workflows/ci-cpu.yml` ("CI (CPU)"): runs the same 21 jobs with coverage on `ubuntu-latest` on pushes to `main` that can affect a test, and on manual dispatch. It is the authority for the CPU suites of `main`.
- `.github/workflows/ci.yml` ("CI"): runs on pushes to `main` (ignoring `docs/design/**` and `docs/agent-memory/**`) on the self-hosted ROCm runner: the ROCm `GPU` group (`GROUP=Gate 'GPU'`) and the benchmark tooling tests. It uploads the `Manifest.toml` that it resolved.
- `.github/workflows/docs.yml`: builds documentation and runs doctests (`doctest = true`) on pushes to `main` and on tags `v*`, in its own concurrency group so docs failures never mask test failures. The build job runs on the self-hosted runner with a read-only token and uploads the site as an artifact. The `deploy` job on `ubuntu-latest` then pushes the site to `gh-pages`. A tag that another workflow pushes with `GITHUB_TOKEN` starts no run: dispatch this workflow on the tag.
- `.github/workflows/compat-1.12.yml`: runs `GROUP=PottsDynamics` (5 shards) and `GROUP=PottsModels` (4 shards) on Julia 1.12 on `ubuntu-latest`, on a weekly schedule and manual dispatch. Julia 1.10 LTS is out of range because `Project.toml` sets `compat julia = "1.12 - 1.13"`.
- `.github/workflows/check-bounds-weekly.yml`: runs `GROUP=PottsDynamics` under `--check-bounds=yes` in 8 shards on `ubuntu-latest`, on a weekly schedule and manual dispatch.
- `.github/workflows/cache-warm.yml`: builds the Julia depot that the other `ubuntu-latest` jobs restore, on pushes to `main` that change package code or a `Project.toml`, and twice a week. Each build resolves the newest dependency versions, and the depot keeps its `Manifest.toml`, from which those jobs start. CI keeps no other dependency lock.
- `.github/workflows/nightly-bench.yml`: runs the paired A/B (`benchmark/ab.jl`) of `main` since the last benchmarked commit on the self-hosted ROCm runner, nightly and on manual dispatch. A regression or an unreadable result files an issue.
