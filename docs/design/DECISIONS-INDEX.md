# Decision Index (`D-001`–`D-390`)

Thematic index to [DECISIONS.md](DECISIONS.md). Do not edit or delete entries in `DECISIONS.md`; check here first to separate **Active** rulings from **Superseded / Retired** ones.

## 1. Core Architecture, Scope & Codegen

| IDs | Topic | Status & Key Notes |
|---|---|---|
| `D-001`–`D-004`, `D-024`, `D-040` | Monorepo rewrite, package split, `LocalMath` removal | **Active** (`D-002` branch superseded: `monorepo` reconciled to `main`; `D-040` removed `LocalMath`). |
| `D-005`–`D-010`, `D-012`–`D-014` | Philox4x32 RNG, no `Float64` on Metal (`D-007`), `SequentialCPM`/`CheckerboardCPM`, `PottsState`, RGF codegen | **Active** (`D-008` claiming replaced by `D-271`/`D-370`; `D-009` `BoundarySiteCPM` → `skip_interior` `D-198`). |
| `D-015`, `D-017`, `D-026`–`D-028`, `D-037`–`D-039`, `D-041`–`D-047` | MTKBase symbolic surface, lattice/neighborhoods, `DynamicQuantities`, update discrete semantics, `D-046` type rule, `D-047` latency | **Active** (`D-015`/`D-038`/`D-077` amended by `D-256`, `D-259`, `D-165`; `D-037` liveness amended by `D-066`). |
| `D-016`, `D-105`, `D-107`, `D-118`, `D-121`–`D-124`, `D-130`, `D-132` | Deterministic codegen fingerprints & hash independence | **Active** for codegen determinism (`D-107`, `D-132`); **Retired** for hardcoded test-file pin literals (`D-274`, `D-275`). |
| `D-025`, `D-095`, `D-181`, `D-297` | Maintainer gates, MIT license (`D-181`), early cut-over (`D-095`), no dev IDs in public docs (`D-297`) | **Active** (never force-push `D-025`; `monorepo` → `main` cut-over complete, `monorepo` branch retired 2026-12-02; `D-297` regex guard removed by `D-371`, the rule stays and review enforces it). |
| `D-029`, `D-030`, `D-031`, `D-032`, `D-379` | Performance over exact playback (`D-029`), Julia-only coupling, legacy-spec adjudication, CC3D/Morpheus alignment, `per_length` normalization (`D-379`) | **Active** foundational principles (`D-379` records the Magno closed form, lattice-unit convention, and refusals; `D-030` amended by `D-387`: FBA solves go to an external dynamic-FBA library (#202), COBREXA/AbstractFBCModels for I/O only). |
| `D-254`, `D-286`, `D-288`, `D-299` | Pre-paper zero-shim rule (`D-254`), DSL math aliases (`D-288`), Runic 92-col style (`D-299`) | **Active** (`D-299` line-length QA check removed by `D-371`; 92 columns is a review rule with a code stat). |
| `D-287`, `D-290`, `D-293`, `D-294`, `D-298`, `D-371` | SciML conformance (`LinearSolve`, `InitializationProblem`, `AbstractSystem`, QA guards), behavior tests, no prose or source scans, per-PR code stats (`D-371`) | **Active** (`D-137` superseded by `D-256`/`D-259` W-lite container; `D-298` check-bounds and CompatHelper workflows target `main`). |

## 2. Checkerboard, Read Layer & Kernels

| IDs | Topic | Status & Key Notes |
|---|---|---|
| `D-008`, `D-033`, `D-036`, `D-058` | KA kernels, compartments as cluster IDs, multi-relationship claim sets | **Active** (`D-058` claims superseded on CPU by `D-370` lockless mode). |
| `D-065`, `D-237`, `D-246`, `D-247`, `D-253` | 64-bit RNG entities (`D-237`), two-word picks (`D-247`), `Int64` site lists (`D-253`) | **Active** (`D-246` claiming priority word **Deleted** by `D-271`; `P6.0cd` audit open on lockless `_block_lid`). |
| `D-271`, `D-343`, `D-354`, `D-359`, `D-363`, `D-368`, `D-370`, `D-378`, `D-383`, `D-389` | Lockless block checkerboard & read-layer trajectory | **`D-271` & `D-370` Active** (CPU+GPU lockless everywhere, scan/inline cutoff/cluster-root claims deleted); `D-363` (`lp/rl1`) & `D-368` (`lp/cb-components`) **Superseded/Parked** by `D-370`; `D-378` (neighbor writes: write radius widens the spacing; `reach` counts a written site as read) **Active**; `D-383` (RL3, lockless per-pair contact store, G6b) **Active**; `D-343`/`D-354` read layer **Retired** by `D-389` (RL1/RL2 gone, `CPMFunction.reads` deleted, live reads are the one path, D-332 Q3 closed). |
| `D-335`, `D-338`, `D-339`, `D-340`, `D-369` | Legal stencil fusion (`D-335`), no `BigFloat` on PoCL (`D-338`), Metal residency (`D-339`/`D-340`), `Rational` refusal (`D-369`) | **Active** (`D-335` supersedes `cutover/DESIGN.md §5`; `D-340` withdrew Metal-only hook). |

## 3. Lifecycle, Ownership, Connectivity & DSL Semantics

| IDs | Topic | Status & Key Notes |
|---|---|---|
| `D-035`, `D-066`, `D-089`, `D-096`, `D-101`, `D-108`, `D-179`, `D-365` | Cell liveness (`alive ⇔ volume > 0`, `D-066`), device lifecycle, zero-sync quiet MCS (`D-101`, `D-179`, `D-365`) | **Active** (`D-035`/`D-089` old planner replaced by `D-351`/`D-352`/`D-365`; `D-315` grants coupled-steady dot-product sync exception). |
| `D-055`, `D-070`, `D-079`, `D-083`, `D-231`, `D-233`, `D-245`, `D-342`, `D-344`–`D-361`, `D-364`, `D-366`, `D-367`, `D-373`, `D-376`, `D-377`, `D-380`, `D-384`, `D-385` | Staged lifecycle pipeline (`D-351`–`D-352`), paired 32-bit sums (`D-364`), `@convert` (`D-356`, `D-366`), clusters (`D-357`), `@transition` (`D-348`, `D-361`), `Pre(x,k)` (`D-355`), `@create` (`D-345`, `D-377`), retirement chains (`D-344`), retirement into a cell (`D-376`), division `RandomSide` default & plane tie rule (`D-377`), `normal(v)` & per-rule planes (`D-384`), zero normal skips and NaN normal fails (`D-385`), device division log (`D-350`, `D-373`) | **Active** (`D-351` supersedes `D-332` planner, `D-333`, `D-337`; `D-364` amends `D-342` to paired 32-bit sums on every backend; `D-373` amends `D-350`: checkpoints carry the drained records, lost records throw; `D-376` amends `D-344` to a held second walk round in the same MCS; `D-377` records W2.2/W2.3 rulings and amends `D-150` ruling 5; `D-380` lowers `rand(::AbstractRange)` to one arithmetic floor and refuses ranges over 2^23; `D-385` amends `D-384`: a zero normal skips the division and a NaN normal fails the run, code pending in #203). |
| `D-052`, `D-100`, `D-177`, `D-198`, `D-358` | Proposal laws (`UnlikeNeighbor`, `MetropolisHastings`, `attempts`, `skip_interior`) | **Active** (`D-198` supersedes `D-177` `BoundarySiteCPM`; `D-358` corrects `n/n′` on `skip_interior`). |
| `D-056`, `D-057`, `D-062`, `D-073`, `D-091`, `D-094`, `D-138`, `D-141` | Layouts (`Scattered`, `Tiling`, `Frame`, `InsertUntil`, `Voronoi`, `Eden`, `paint!`) | **Active**. |
| `D-074`, `D-099`, `D-189`, `D-191`–`D-194`, `D-201` | Connectivity vocabulary (`Local`, `Simple`, `Global`, Euler tracker) | **Active**. |
| `D-061`, `D-075`, `D-076`, `D-080`–`D-088`, `D-092`, `D-093`, `D-102`–`D-140`, `D-329`, `D-330`, `D-334`, `D-381`, `D-386` | Target DSL (`api-synthesis` R3), `track = (:ΔH,)`, named kind tables (`D-334`), ordered chains/angles (`D-329`, `D-330`), `Potts.updates`/`ode_system`/`initialization_system` (`D-160`–`D-170`) | **Active** (`D-081`/`D-128` custom frozen hook removed by `D-360`; `D-085` raw-transfer QA guard removed by `D-371`, counters and the Metal wait identity stay; `D-112`–`D-117` computed params amended by `D-312`; `D-329` sequential-only angle refusal removed by `D-363`, angle terms run on the lockless checkerboard (`D-370`, `D-389`); `D-381` moment-tensor descriptors `orientation`/`eccentricity`/`minor_length`/`polar_moment`, W5.3a G4a; `D-386` mean contact point as the provisional `interfaces(k, k)` default, W5.3d G4b, amends `D-383` "Geometry"). |

## 4. Field Compiler Cutover (`LatticeFields` / `LatticePDE`)

| IDs | Topic | Status & Key Notes |
|---|---|---|
| `D-256`–`D-270`, `D-301`, `D-303`–`D-325` | Field-compiler cutover (`MTKBase` W-lite, `ExplicitEuler`/`BackwardEuler`/`CrankNicolson`/`BDF2`/`QuasiSteady`, `LinearSolve` PCG/MG/Chebyshev, coarse masks `D-324`, `F4-16` dropped `D-321`) | **Active** (`D-256`–`D-309` confirmed by `D-286`; `D-317` & `D-320` deleted front end A's `@equations`/`@boundary` field syntax; pin-table re-freezes `D-258`–`D-265`, `D-303`–`D-319` are **Historical** after `D-274`/`D-275`). |
| `D-276`, `D-278`, `D-315` | `MERKS` `:V₀ => 9.0` steady fix, `gpu_fc_op` isolation, coupled steady dot-product sync | **Active**. |

## 5. Testing, CI, Performance Gates & Autonomy

| IDs | Topic | Status & Key Notes |
|---|---|---|
| `D-019`, `D-020`, `D-048`, `D-053`, `D-157`, `D-171`, `D-232`, `D-242`, `D-248`, `D-252`, `D-272`, `D-289`, `D-291`, `D-292`, `D-296`, `D-336`, `D-374`, `D-375`, `D-382`, `D-390` | Ordinary tests (`D-048`), `rocm-pc` CI & pueue lanes (`D-157`, `D-232`, `D-248`), paired `ab.jl` + `gate.jl` (`D-171`, `D-242`, `D-252`, `D-291`), unified `ReTestItems` runner (`D-281`–`D-284`, `D-296`, `D-336`), typed refusal assertions (`D-292`), decoupled Hub factory triggers & auto-merge (`D-374`), two gate GPU lanes, gate-level device IR check & 6 lanes (`D-375`), CPU suites on GitHub-hosted runners (`D-382`) | **Active** (`D-157` Metal checks deferred to Phase 5 `mac-studio`; `D-157`/`D-232` CI branch updated from `monorepo` to `main`; `D-374` amends `AUTONOMY.md §7` for `<55m` decoupled Hub gates and `ready-to-merge` auto-merge; `D-375` splits the gate `GPU` lane in two, moves `device_coverage.jl` to the gate, and sets `max_lanes = 6`; at most 2 KFD contexts for correctness runs only, `D-291` unchanged for timed runs; `D-382` moves the CPU suites to GitHub-hosted runners (`pr-tests.yml` affected jobs and the "CPU tests" check pre-merge, `ci-cpu.yml` post-merge), leaves `ci.yml` the ROCm GPU group, saves the lock from a GitHub-hosted job, and drops `needs-gate`). |
| `D-021`, `D-022`, `D-054`, `D-059`, `D-060`, `D-072`, `D-131`, `D-134`, `D-136`, `D-250`, `D-274`, `D-275` | Legacy parity harness (`D-021`/`D-022`), frozen test pins, `frozen.toml`, `D-250` `AUTO` | **Superseded / Retired** (`D-048` replaced parity; `D-274`/`D-275` deleted all pins, `frozen.toml`, `frozen_diff.jl`, and `D-250` `AUTO`). |
| `D-277`, `D-279`, `D-280`, `D-281`–`D-285` | Julia 1.13+ fixes (`_js_kind`, `let`-wrapped stubs), `Base.@nospecializeinfer`, `TS-H` / `Wave T1`–`T3b` / `ts-tidy` | **Active** (`D-285` testset "DSL vocabulary is documented" removed by `D-371`; `D-281` H3 `docs.yml` runs on `main`). |

## 6. Published Paper Models & OpenVT Benchmark

| IDs | Topic | Status & Key Notes |
|---|---|---|
| `D-049`–`D-051`, `D-146`, `D-154`–`D-156`, `D-172`, `D-183`, `D-185`, `D-195`, `D-249`, `D-300`, `D-325`, `D-326`, `D-332`, `D-349`, `D-387`, `D-388` | Paper model scope (12, then 11 after `D-387`), paper-over-code, deviations tables, ship provisional, no speed claims, per-cell colors, privacy (`D-183`, `D-195`), American spelling (`D-249`), `SciMLStyle` docstrings (`D-326`), parallel-first model plan (`D-332`, `D-349`), FBA/FBCA deferral (`D-387`), U-items (`D-388`) | **Active** (re-freeze clauses in early model entries are historical after `D-275`; `D-051` R0 source scan is a code stat since `D-371`; `D-332` amended by `D-343`, `D-351`, `D-354`, `D-370`, `D-387` (Q1 closed; Q2 and random-order rounds deferred with #202); `D-154`/`D-156` scope amended by `D-387`: FBCA 08a/08b leave the paper; `D-388`: U3 #175 and U6 #178 off the critical path, U5 #177 and U8 #179 deferred). |
| `D-068`, `D-069`, `D-071`, `D-082`, `D-142`, `D-143`, `D-152`, `D-163`, `D-191`, `D-241` | **10 Akeeb 2026** (`InsertUntil`, `find_peaks`, `μ = 24`, FULL extras, CC3D 4.3.1 vs ≥ 4.7.0) | **Active / Shipped**. |
| `D-063`, `D-106`, `D-144`, `D-151`, `D-166`, `D-239` | **09 Graner–Glazier** (`MARGIN = 60`, `V-PRE7`, late coarsening deviation) | **Active / Shipped**. |
| `D-098`, `D-153`, `D-184`, `D-200`, `D-202`, `D-240` | **01 Merks 2006/2008** (`P6.3f` video clock overlays & `P6.3g-v` video re-render open) | **Active / Shipped Provisional**. |
| `D-147`–`D-150`, `D-168`, `D-173`–`D-175`, `D-178`, `D-180`, `D-204`, `D-206`, `D-211`–`D-229`, `D-271`, `D-372` | **15 OpenVT Monolayer** (models, chain API and analysis port; submission package, reproduction page and records removed by `D-372`) | **Models Active** (`D-148`–`D-150`, `D-213`); packaging, page, record and checkerboard-entry entries (`D-168`, `D-173`–`D-175`, `D-178`, `D-180`, `D-204`, `D-206`, `D-211`, `D-212`, `D-214`–`D-227`, `D-229`) **Superseded** by `D-372`; `D-147` **Amended** by `D-372` (the consortium submission ends); `D-228` (callback dispatch) **Active**; `D-271` **Active** (see the checkerboard row); `Analysis.welch_test` replaces `openvt_spread_*`. |
| `D-186`–`D-190`, `D-203`, `D-205`, `D-210`, `D-230`, `D-236`, `D-238` | **04 Foam (Jiang 1999)** (analysis, `direction`, `κ_b` scan stopped for F1 shear gate) | **Active / Shipped Provisional**. |
| `D-067`, `D-327`, `D-328`, `D-331`, `D-347`, `D-353` | **14 Fortuna / Thomas** (`14a`/`14b` merged; `W6.1` FULL runs wait for Waves 0–5 `D-353`; `W3.1` no longer holds them, `D-387`) | **Active**. |
| `D-234`, `D-235`, `D-346` | **05/07 Bauer**, **06 Jiang 2005**, **11a Jafari Nivlouei** reverse-engineered parameters | **Active** (awaiting Wave 2 builds). |
