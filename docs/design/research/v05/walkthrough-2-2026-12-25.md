# v0.5 release gate walkthrough: friction log (`D-393` / `#256`)

**Final verdict: PASS, 0 blocking items, with the documentation of PR #374 (`790e17052`).** The recheck is at the end of this log. The gate holds once that PR is merged.
> That PR addresses B1, B2, P1, P3, P4 and P5. The sections before the recheck describe `a73a35cc4`.

**First verdict, at `a73a35cc4`: BLOCKED, by two missing install lines in the docs (B1, B2).**

The packages themselves passed. The registry install works, and every documented snippet I ran works once the two missing packages are installed. No finding needs a change to package code. After the two documentation fixes, only `cell_odes.md` and `gpu.md` need another check.

## What was tested

- **Release candidate.** `a73a35cc4`, cloned to `./rc-source`. The monorepo was not modified.
- **Registry.** `./v05-registry`, built with LocalRegistry in the order LatticeFields, CorePotts, LatticePDE, PottsDynamics, PottsModels.
- **Install.** The documented `Pkg.add(["PottsDynamics", "PottsModels", "CairoMakie"])` in an empty Julia depot. No `Pkg.develop` and no path dependencies.
- **Versions.** `pkgversion` gives PottsDynamics 0.5.0, CorePotts 0.3.0, LatticeFields 0.1.0, LatticePDE 0.1.0, PottsModels 0.1.0. All five are registry-tracked.
- **Host.** `rocm-pc`, Julia 1.13.4, AMD Ryzen AI Max+ 395. Metal was skipped (Linux). Julia 1.12 was not tested.
- **Code run.** Every visible code block of each page, in order, in one fresh session per page. Lines marked `# hide` were removed, because a reader does not see them. No MCS count was shortened. One block was skipped: the two-line `@drive` fragment in `chemotaxis.md`, which is not standalone code. The page's own check of those two forms ran.
- **Sources read.** Public Markdown pages, READMEs, the hosted `dev` site and docstrings. No `src/`, `test/`, `docs/design/` or `docs/agent-memory/` file was opened. Some error messages and logs printed package file paths.

## Blocking friction

**B1. `tutorials/cell_odes.md` stops at an undocumented package.**

- **Where.** "Choosing the ODE solver", `using OrdinaryDiffEqTsit5: Tsit5` (line 116).
- **What happens.** `ArgumentError: Package OrdinaryDiffEqTsit5 not found in current path.`
- **Why it counts.** The FAQ says that the three-package `Pkg.add` "covers the tutorials". The page says "Load the solver package first", but not that it must be installed.
- **Verified fix.** After `Pkg.add("OrdinaryDiffEqTsit5")`, the page passes 9 of 9 blocks.
- **Suggested change.** Add that line above the snippet, and correct the FAQ sentence.

**B2. `tutorials/gpu.md` never says to install AMDGPU.jl (or Metal.jl).**

- **Where.** The first snippet, `using AMDGPU`. The page contains no `Pkg.add` and no "install". The README says only "load the backend package".
- **What happens.** After the documented install: `ArgumentError: Package AMDGPU not found in current path.`
- **Suggested change.** Add `Pkg.add("AMDGPU")` (Apple: `Pkg.add("Metal")`) above the first snippet. Mention the recompilation (P1).

Both are documentation-only fixes. In an interactive session Julia names the missing package and can offer to install it, so a reader can recover. They are still blocking under the gate's rule, which lists a missing install step.

## Non-blocking polish

- **P1. Adding AMDGPU recompiles most packages.** `Pkg.add("AMDGPU")` moved KernelAbstractions from 0.10.10 to 0.10.9 and KernelInterface from 0.5.0 to 0.4.7, so PottsDynamics compiled again. It also downloaded large ROCm artifacts. On this loaded host it took more than 15 minutes. Suggestion: warn about it on the GPU page, or tell GPU users to add AMDGPU in the first `Pkg.add`.
- **P2. The documented help call shows an "internal" warning.** The energies tutorial says to type `?PottsDynamics.Volume`. The answer starts with "The following bindings may be internal; they may change or be removed". `?PottsDynamics.Chemotaxis` does the same. `?Chemotaxis` and `?Adhesion` find nothing, although the tutorials use both names in models. Suggestion: mark these names `public`, and mention the `PottsDynamics.` prefix for all library terms.
- **P3. The CorePotts README does not say to add CorePotts.** `using CorePotts` fails after the documented install, because CorePotts is an indirect dependency. It works after `Pkg.add("CorePotts")`.
- **P4. Scope warnings when a page is saved as a script.** Three blocks of `energies.md` assign `ax` inside a `for` loop while a global `ax` exists. In a file, Julia prints "Assignment to `ax` in soft scope is ambiguous". The results are right, and the REPL prints nothing. Suggestion: use another name or `local ax`.
- **P5. A tutorial variable hides a Base function.** `chemotaxis.md` names its field system `strip`, which shadows `Base.strip` for the rest of the session. Suggestion: `strip_field`.
- **P6. The printed model is hard to read.** `chemotaxis.md` suggests `display(gradient)` to see what a drive expands to. The output has internal forms such as `LatticePDE.value_at(χ, LatticePDE.value_at(kind(t), new(t)))` and `kind(t) == 2` instead of the kind's name.
- **P7. Install and first-run times.** The empty-depot install took 896 s here, and the first model of a session 1 to 2 minutes or more. The docs say "several minutes" and "about a minute". The host was heavily loaded, so this does not show that the docs are wrong. A timing on an idle machine would settle it.
- **P8. Adding KaimonSlate to the same project also recompiles PottsDynamics.** It moved OrderedCollections from 2.0.3 to 1.8.2. The slider notebook needs KaimonSlate in its project, so its reader pays this once.

## Pass table

Wall time includes package loading and first-run compilation. Three to eight of my own jobs ran at once, next to an unrelated 30-thread job on the host. **The times are upper bounds, not benchmarks.**

| Page or script | Result | Blocks passed | Wall time |
|:---|:---|---:|---:|
| Documented `Pkg.add`, empty depot | **PASS** | | 896 s |
| `README.md` quickstart | **PASS** | 1/1 | 143 s |
| `index.md` quickstart | **PASS** | 2/2 | 144 s |
| `getting_started.md` | **PASS** | 11/11 | 168 s |
| `tutorials/energies.md` | **PASS** | 9/9 | 178 s |
| `tutorials/growth.md` | **PASS** | 8/8 | 183 s |
| `tutorials/chemotaxis.md` | **PASS** | 11/11 | 212 s |
| `tutorials/cell_odes.md` | **FAIL** | 8/9 | 206 s |
| `tutorials/cell_odes.md`, after `Pkg.add("OrdinaryDiffEqTsit5")` | PASS | 9/9 | 211 s |
| `tutorials/layouts.md` | **PASS** | 13/13 | 147 s |
| `tutorials/links.md` | **PASS** | 7/7 | 165 s |
| `tutorials/scans.md` | **PASS** | 6/6 | 142 s |
| `tutorials/gpu.md` (CPU code) | **PASS** | 1/1 | 147 s |
| `tutorials/gpu.md` (ROCm code), after `Pkg.add("AMDGPU")` | **PASS** on ROCm; install step missing (B2) | 2/2 | 31 s single run, 115 s ensemble |
| `tutorials/tumor_3d.md` | **PASS** | 8/8 | 262 s |
| `graner_glazier.jl`, downloaded from `dev` | **PASS** | whole script | 168 s |
| `merks.jl`, downloaded from `dev` | **PASS** | whole script | 245 s |
| `akeeb.jl`, downloaded from `dev` | **PASS** | whole script | 185 s |
| `foam.jl`, downloaded from `dev` | **PASS** | whole script | 162 s |
| `fortuna.jl`, downloaded from `dev` | **PASS** | whole script | 351 s |
| `openvt.jl`, downloaded from `dev` | **PASS** | whole script | 180 s |
| `wortel_act.jl`, downloaded from `dev` | **PASS** | whole script | 166 s |
| `graner_glazier_slate.jl`, downloaded from `dev`, run with `julia` in a project with KaimonSlate | **PASS** | whole script | not timed separately |
| Original model `custom/lure.jl` | **PASS** | whole script | 235 s |
| README snippets: PottsModels, LatticePDE, LatticeFields | **PASS** | 3/3 | under 60 s each |
| README snippet: CorePotts | PASS after `Pkg.add("CorePotts")` (P3) | 1/1 | |

## Output checks

A run without an error is not enough, so I also compared outputs with what the pages say.

- **Getting started.** Light cells surround the dark ones at 3200 MCS. Dark-light contacts fall much further at `J = 11` than at `J = 8`. The energy falls from 31321 to 26846.
- **Energies.** The three tables give a sorted, a mixed and a scattered aggregate. `total_energy(short_prob) == total_energy(base)` is `true`.
- **Growth.** The colony doubles about every 84 MCS. The deaths curve never decreases.
- **Chemotaxis.** Mean x rises from about 19 to about 70 at `χ = 300` and stays near 19 at `χ = 0`. The library drive and the written-out drive agree site for site (`true`).
- **Scans.** The heterotypic fraction falls from about 0.39 at `J = 8` to about 0.17 at `J = 14`.
- **3D tumor (`#253`).** 69 divisions and 44 transitions to necrotic. The z = 20 slice shows the necrotic cells in the nutrient minimum, as the page says.

- **GPU.** `HSA_OVERRIDE_GFX_VERSION` was unset, the device was a Radeon 8060S (gfx1151), and AMDGPU.jl was 2.13.1. The 1152 × 1152 run reached MCS 1600, its energy fell from 8.02e6 to 6.88e6, and the cell volumes sum to the occupied sites. The ensemble returned 64 solutions. I ran it on the 1152 × 1152 problem of the first snippet. A reader who also runs the CPU section gets its smaller problem.

These are single-seed or few-replicate checks of the documented claims. They are not a validation against the papers.

## Original model, from the public docs only

`custom/lure.jl` has two kinds on a 100 × 100 periodic lattice. Producers secrete an attractant and do not divide. Responders follow it, grow with the local concentration and divide.

- It ran on the first attempt, with no source lookup and no undocumented error.
- 26 responders + 155 divisions = 181 responders at the end, so the count closes. Producers stay at 14.
- The field is finite, and the cell volumes sum to the number of occupied sites.
- With `χ = 0` the same start ends in 5 clusters instead of 2 (one seed each).
- Pages used: Tutorials 1 to 3, Lifecycle, Drives, Plotting and Observables.

## Deviations and limits of this walkthrough

- **First install attempt discarded.** A 10-minute limit in my tooling stopped it, after I had also started another job against the same depot. The install result above comes from a second, uninterrupted install in a new empty depot (`depot-clean`, `user-project-clean`). The pages ran in the first depot after its precompilation finished.
- **First page runner discarded.** Its variables collided with names used on the pages (`kinds`, `strip`). Every page was rerun with an isolated runner, and only those results are in the table.
- **GPU job restarted.** The first one reached the 900 s cap while packages compiled, before any tutorial code ran.
- **Blocks were run by a script, not typed.** Videos were checked for existence and size, not watched.
- **Not run.** Manual pages, the Workshop and the Fields section, except where noted. The scripts were not opened in KaimonSlate's browser interface.

## Reproduce

The working files (registry and install scripts, block extraction, runners, extracted code, the original
model and the logs) were in a temporary workspace and are not in the repository. Relative paths in this
log, such as `./rc-source`, `depot-clean` and `custom/lure.jl`, refer to that workspace. To repeat the
walkthrough, follow "What was tested" above.

## Recheck of PR #374 (`790e17052`)

The PR changes documentation only, so the registry packages are unchanged. Each page ran in a new project, in page order, with its own `Pkg.add` lines. The compiled depot of the first walkthrough was reused, so these times leave out most package compilation.

| Page | Result | Blocks passed | Time |
|:---|:---|---:|---:|
| `tutorials/cell_odes.md` (B1) | **PASS** | 10/10 | 132 s |
| `tutorials/gpu.md` (B2), ROCm and CPU code | **PASS** | 4/4 | 111 s |
| `lib/CorePotts/README.md` (P3) | **PASS** | 1/1 | |

- **B1 resolved.** The install line works in the middle of the session, and the `Adaptive(Tsit5())` block gives 16 cells. The FAQ now names both exceptions.
- **B2 resolved.** The install line comes before `using AMDGPU`. The note covers the recompilation (P1).
- **Read, not run.** The renames in `chemotaxis.md` (P5) and `energies.md` (P4), and the four-package install in the GPU note.
- **Still open, non-blocking.** P2, P6, P7 and P8.
