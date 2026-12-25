# #125 item 2: random cell defaults, `position` in site defaults, and the Akeeb migration (design note, D-397)

Status: agreed (answers in §5). PR A (#296) implements §1 and is in review; its review
fixes (2026-12-14) are noted where they change this text. PR B (Akeeb, §2) is stacked on
it. Based on main 4f70d6b94 and the D-397 text on `docs/d397-v05-rulings` (4a75b4ee8).

## 1. The engine feature (PR A)

### 1.1 What exists today

- A variable default is evaluated in `_initial_state` (src/problem.jl:1583), on the host,
  when the state is built from an operating point. This happens in `PottsProblem` and in
  `remake(prob; u0 = op)`. A kind-conditional default (E1) is evaluated once per cell
  from its kind. Every other default is evaluated once and filled.
- `rand()` in a model body is `random_uniform(n)`, where `n` is the draw's occurrence
  number in the model (`_next_number!`, src/vocabulary.jl:982). In a rule it lowers to
  `uniform(T, draw(key, mcs, entity, stream_id("Potts.draw.$n"))[1])`
  (src/lower.jl:300).
- In a default, `rand()` reaches `_numeric`, which refuses it with "a default is evaluated
  once per build and must be deterministic" (src/problem.jl:1463). A site default cannot
  read `position`: it does not reduce to a number with the parameter values.
- Cell defaults also reach generated code in three places:
  - `_cell_default_inits` (src/codegen.jl:3397): cells that `@create` and
    `@convert_sites` make during a run. This is device code, with `key` and `mcs` in
    scope.
  - `_ref_default` (src/lower.jl:1059): a dead referent's value. Anything but a parameter
    or kind default is already refused there.
  - `_reset_value`: `clear_on_ownership_change` site variables. A symbolic default resets
    to `zero(T)` there.

### 1.2 Proposal: `rand()` in a cell variable's default

- **Scope.** `rand()` and `rand(set)` (and so `rand(0:74)`) may appear in the default of a
  **cell** variable. Parameter, model, link, site and field defaults keep the current
  refusal. Its message gains one clause: "`rand()` is allowed in a cell variable's
  default". `randn()` would lower the same way and could join for free, but D-397 names
  only `rand()`, so I leave it out unless you want it.
- **When it is drawn.** Once per cell, when the state is built from an operating point
  (`PottsProblem(sys, op, …)`, `remake(prob; u0 = op)`). This is the time today's
  defaults are evaluated. A value given in the operating point wins, and nothing is drawn
  for that variable. Daughters keep copying their mother's values, as today. A random
  default is never drawn during a run.
- **Address (the contract, as D-233 ruling 8 for `@convert_sites`).**
  `draw(RNGKey(seed, replica, repeat), 0, cell_entity(id, 1), stream_id("Potts.init.<var>"), k)`.
  - `seed`, `replica` and `repeat` are the problem's.
  - MCS is 0.
  - Cells are built with generation 1 (CorePotts model.jl:180).
  - The stream name is D-031 F-2's `Potts.init.<var>`. A vector variable uses its
    component's name (`p_1`).
  - `k` is the draw's index within that default: 0, 1, … in source order. The value is
    `uniform(Float64, word[1])`.
  - These names cannot meet the model's `Potts.draw.<n>` streams or CorePotts'
    reserved streams, and Philox gives every address its own words.
- **Numbering.** The macro evaluates the default inside `_init_draws(() -> default)`.
  This saves the model's draw counter, numbers the default's draws locally, and restores
  the counter. Adding a random default therefore leaves the address of every other draw
  in the model unchanged. For Akeeb, the `@divide` threshold keeps its stream.
- **Evaluation.** One compiled host function per variable with a random default, built
  once per model (cached under a lock, so the trajectories of a threaded ensemble share
  it), with `lower` like `_cell_default_inits` but in `Float64`. It binds `kind`, `id` and
  `__draw = (key, 0, cell_entity(id, 1))`, and maps the stream to `Potts.init.<var>`. It
  loops over cells serially. It reads parameters, `kind`, `id` and `rand()`. A read of
  `volume` or of other variables is refused in v0.5. A model without random defaults
  builds no such function, so its generated code and fingerprint do not change.
- **Reproducible.** Every value is a pure function of (seed, replica, repeat, id, variable,
  k) and the parameters. The loop runs once, on the host, before any backend sees the
  state. So the values are the same on the CPU and on every device, and for any thread
  count. A device problem uploads the host-built `u0`.
- **Float32.** The default is evaluated in `Float64` (draws included) and stored as `T`,
  as today's defaults are. A Float32 problem's column is `Float32.(the Float64 problem's
  column)`. For Akeeb's integer clocks, the two are equal. A Float32 problem's parameters
  are stored in Float32, and the defaults read the parameters as the problem holds them
  (in `T`, on every path: the constructor, `remake` with `u0` and the redraw; review fix).
  So `rand() <= pp` differs between T only for a draw between
  `pp` and `Float32(pp)`, with probability |pp − Float32(pp)| ≤ 3e-8. That is 0 for
  pp = 0.5. No Float64 reaches device code,
  because none of this runs there.
- **Refused in v0.5 (build-time errors that name the variable):**
  - **A random default in a model that makes cells during a run (`@create`,
    `@convert_sites`).** A new cell would take its declared default in device code. That
    could draw from `(key, mcs, cell_entity(d, generation[d]), "Potts.init.<var>", k)`,
    since `key` and `mcs` are already arguments of the init function, but it is new
    device code. I propose it for 0.6. Akeeb has neither rule.
  - **A random default read through a cell reference.** The existing `_ref_default` error
    already covers this case. I will make the message mention `rand()`.
  - **A `reference` (CellRef) variable with a random default.**

### 1.3 Proposal: `position` in a site variable's default

- A **site** variable's default may read `position` (with the lattice spacing and the
  hexagonal embedding, as `Potts._position`) and parameters. It is evaluated once per
  site when the state is built, by one compiled host loop (150k sites at 500 × 300 take
  about a millisecond). Per-site symbolic substitution would take seconds per build and
  hours over the reproduction sweep.
- **Refused in v0.5:**
  - `position` in any other scope (cell, model, link, parameter defaults);
  - a `position` default on a `clear_on_ownership_change` variable (its reset would
    silently be 0);
  - a `position` default on a coarse site variable (`lattice_level` ≠ 1);
  - `rand()` in a site default.

### 1.4 `remake` and the key

- **Existing defect (fix in PR A).** `CorePotts._remake` passes the *old* problem to
  `remake_state` (lib/CorePotts/src/problem.jl:402). So `remake(prob; u0 = op, p, seed)`
  evaluates defaults with the old parameters and runs `_host_init!` with the old seed.
  With random defaults, the reproduction's
  `remake(base; u0 = akeeb_state(; seed), p = [:pp => …], seed)` would draw every run's
  clocks from seed 1 with the old `pp`.
  - Fix: `remake_state(sys, prob, u0, kw; p, seed, replica, repeat)` receives the new
    values.
  - Today this differs only where a remake changes a parameter that a default reads.
    Three tests remake with `u0` and `p` together:
    - acceptance `remake_namedtuple_tests.jl:286` (frozen);
    - acceptance `solver_placement_tests.jl:497` (frozen);
    - `test/symbolic_integrals_tests.jl:161`.

    None appears to read the changed parameter in a default. PR A's fresh runs of their
    suites will confirm it.
- **Ensembles.** `EnsembleProblem` makes trajectory `i` as `remake(prob′; replica = i)`
  without a `u0`. If the state is kept, every replica shares one set of clocks, and the
  D-005 contract (independent trajectories) silently fails for these models.
  - **Proposal (recommended).** `PottsProblem` gains one field, `drawn::Vector{Symbol}`:
    the variables whose values came from random defaults. `remake` that changes `seed`,
    `replica` or `repeat` without a `u0` redraws exactly those columns for the problem's
    cells, with the new key. A `u0` that is a state (`sol.u[end]`, a checkpoint) gives
    `drawn = []`. `remake(prob; p)` keeps the state, as it does for every
    parameter-dependent default today.
  - **Alternative.** No field: the state is kept, and the docs tell users to pass `u0` in
    `prob_func`. I do not recommend it.
- `reinit!(integ)` returns to `prob.u0`, so to the same draws. A checkpoint restores its
  state and draws nothing.

### 1.5 PR A tests and evidence

- **Law:**
  - `x(cell) = rand()` over 20,000 cells is uniform (a chi-square goodness of fit, 50
    bins, α = 1e-3).
  - `rand(0:74)` is uniform on 0:74.
  - A kind-conditional random default keeps other kinds at their value.
  - Two random defaults, and two draws in one default, are uncorrelated (|r| < 4/√n).
- **The address:** each value equals an independent oracle written with
  `CorePotts.draw`.
- **Reproducibility:**
  - the same key gives the same column, and another seed, replica or repeat gives
    another;
  - a Float32 problem's column is `Float32.(the Float64 column)`;
  - one `group=gpu,rocm` item checks that the device integrator's column equals
    `prob.u0`'s.
- **Numbering:** a model with a rand() rule and an unused random default runs bit for bit
  like the same model without that default. The negative control is a draw that does
  consume a number.
- **`position`:** a site default equals `_position` on square, hexagonal and spaced (`spacing ≠ 1`) lattices, with 2D and 3D.
- **`remake`:**
  - `u0` with `p` uses the new `p`, and with `seed` uses the new key;
  - rekeying redraws only the `drawn` columns;
  - `p` alone keeps the state;
  - an ensemble's replicas differ.
- **Refusals:** each one, with its message.
- **Results-neutral:**
  - the code hash (`~/potts-ci/i173-codehash.jl`, main vs branch, fresh processes) is
    identical for every model and gate fingerprint;
  - targeted fresh runs: Potts `symbolic` and `core`, CorePotts `core`, PottsModels
    `core`.
  - No hot-path change, so no A/B.

## 2. The Akeeb migration (PR B)

### 2.1 Model

```julia
@parameters begin
    …
    pp = 0.5            # P(a follower has a mitotic clock), the paper's PP
end
@variables begin
    V_target(cell) = 10.0
    # a follower has a clock with probability pp, started uniformly in 0:74
    clock(cell) = ifelse(kind == follower, ifelse(rand() <= pp, rand(0:74), -1.0), -1.0)
    rate(cell) = ifelse(kind == follower, 0.015, 0.0)        # E1, deterministic
    cue(site) = position[2] - 1.0                             # c(x, y) = y − 1
end
```

- The law of `clock` is the old recipe's. A follower has a clock with probability `pp`
  (`P(u ≤ pp)` is exactly `pp` on the draw grid), uniform on 0:74 (bias ≤ 75/2³²). A
  leader has −1.
- `cue` equals `akeeb_state`'s `y − 1` exactly, because coordinates are 1-based.
- `rate` is a kind default, an existing feature with an exact equal value. D-397 names
  only `cue` and `clock`. Moving `rate` too makes `akeeb_state` the layout alone, which I
  recommend. The alternative keeps `:rate` in `akeeb_state`.
- The drive, energies, rules and `@divide` are unchanged, and the `@divide` draw keeps
  its address (§1.2).

### 2.2 `akeeb_state`

`akeeb_state(; lattice, seed, slab, seeding)` returns `[ownership => σ, kind => kinds]`,
exactly `layout(akeeb_layout(…), lattice)`, still quiet and with its height check. The
`pp` keyword is removed (D-254: no shim). `pp` is now a parameter
(`[akeeb_state(; seed); :pp => 0.3]` or `remake(prob; u0 = akeeb_state(; seed), p = [:pp => 0.3])`).
The docstring keeps "StableRNG" for the leaders (the inventory test checks it). The clock
seed is the run's (`PottsProblem(…; seed)`), no longer `akeeb_state`'s; every caller in
the repository passes the same number to both.

### 2.3 Frozen files (D-397 approves the first four; the fifth needs your OK)

1. **`acceptance/akeeb_inventory_tests.jl`**
   - Header comment: the new surface.
   - Item "keeps its shape":
     - `length(o) == 5` becomes `length(o) == 2`;
     - `[first(p) for p in o[3:5]] == [:clock, :rate, :cue]` and the three type checks of
       `o[3:5]` are replaced by the same checks on
       `PottsProblem(AkeebInvasion(…), o, …).u0`: `cell.clock` and `cell.rate`, Float64
       per cell, and `site.cue` a Float64 matrix.
   - Item "StableRNG only, reproducible":
     - `inventory_clocks` (the StableRNG oracle) becomes the counter oracle of §1.2 over
       the problem's key;
     - the `pp` cases pass `:pp => pp` in the operating point;
     - `rate` and `cue` are checked on `u0`, against the same values as now;
     - `pp == 0` still gives all −1;
     - the negative control becomes another seed's key.
   - The layout and inventory items are unchanged.
2. **`acceptance/substream_seeds_tests.jl`**
   - Header lines 24–37: the new clock source.
   - The block "akeeb_state's clocks go through the mixer" (`uses[] >= 1`) becomes
     `uses[] == 0`: `akeeb_state` draws no clocks, and the model draws them from the
     counter RNG.
   - The mixer, scan and decorrelation tests are unchanged. `akeeb.jl` adds nothing to
     `rng_sites` today, so the `>= 4` count is unchanged.
3. **`reproductions/10_akeeb.jl`**
   - The listed model (lines 49–95) mirrors the shipped constructor: it gains `pp` and
     the three defaults, and line 67's comment changes. The page's own check that both
     compile to the same code and run cell for cell stays.
   - `run_prob` (625): `u0 = akeeb_state(; seed)`, with `:pp => point[3]` added to `p`.
   - Line 128: "set PP with the parameter `pp`".
   - Line 565's table cell: "the default `position[2] − 1`".
   - The parameters table's PP row reads `par(:pp)`.
4. **`test/reproductions/10_akeeb_tests.jl`**
   - `prob_func` (222): `u0 = akeeb_state(; seed = s)`, with `:pp => pp` added to `p`.
   - Comment line 43.
   - Its tolerance checks (V-A1(c) |mean − 578| ≤ 55, V-C1, V-C2) are law-level and stay.
5. **NOT in D-397's list: `acceptance/voronoi_shapes_tests.jl:486–496`** (the item
   "layer_rng and the Akeeb clocks")
   - It reads `akeeb_state(; lattice = (99, 60), seed, pp = 0.5)`'s `:clock` column for
     seeds 1 and 2 and asserts that they differ. It breaks: there is no `pp` keyword and
     no `:clock` entry.
   - Proposed edit: the same assertion on `PottsProblem(AkeebInvasion(…),
     akeeb_state(; seed), …; seed).u0.cell.clock`, and the comment at lines 72–73.
   - I need your OK to add this file to the separate frozen commit.

Other frozen acceptance callers (12 files) pass `akeeb_state(…)` to a problem without
reading clocks, `pp`, rates or the cue. They keep working:
- `lifecycle_launch_fusion_tests` needs divisions > 0 in 60 MCS at 60 × 40 with
  `clock_min = 3` (certain with half the followers clocked);
- the fingerprint tests compare variants, not stored values.

### 2.4 Non-frozen edits

- `papers_tests.jl`: `pp` moves into the operating point, and the band is re-baselined
  (§3.3).
- `mechanisms_tests.jl:965–1000`: `op[3]`/`op[4]` become `prob.u0.cell.clock`/`.rate`,
  and `pp` moves into the operating point.
- `akeeb_initial_state_tests.jl`: its explicit `:clock`/`:rate`/`:cue` operating points
  stay valid (an operating point overrides a default). Only the `op[3]`/`op[5]` reads
  change.
- `published_models_tests.jl:157`: `p = [:pp => 0.0]`.
- `docs/models/akeeb.jl:184`: `u0[3]` becomes `prob.u0.cell.clock`.
- `docs/paper_runs/akeeb_invasion.jl`, `benchmark/kinetics/akeeb.jl`.
- The model docstring, `akeeb_state`'s docstring, and the changelog.

### 2.5 Which numbers move

- **Move:**
  - The clocks of every Akeeb run at a given seed, and so every per-seed trajectory,
    division count and metric.
  - The papers band constants.
  - The reproduction page's SMOKE numbers in the docs build.
  - Akeeb's fingerprint: one more parameter and the new defaults, so old Akeeb
    checkpoints stop loading (none are stored).
    **Correction (2026-12-24):** the fingerprint did not change. It hashes the generated
    code, which is the same. A checkpoint of `main` at `2c560f599` (no `pp`) loads: its
    state comes from the checkpoint and its parameters from the problem. Checkpoints from
    before the `PottsDynamics` rename do not load, for another reason (D-411).
  - Akeeb's generated kernels: only the parameter object gains `pp` (to confirm with the
    code hash).
- **Do not move:**
  - σ, kinds (the 16 P6.1a6 digests), rates and the cue;
  - the `@divide` draw addresses;
  - every other model.
- **Gate:** `akeeb_99x60` starts from different clocks. As in D-082, I check the warm
  cost in process (ratio ≤ 1.01) and report it. If you prefer, it can be an A/B in the
  `ab` lane.

## 3. Statistics

D-082's method was 120 seeds per arm at 99 × 60. It compared the division onset (first
division MCS, 184.0 ± 20.4 vs 186.1 ± 20.3), the fraction with no division by MCS 200
(28/120 in both), and divisions by MCS 300. It reported means and SDs, with no formal
test. D-093 then revalidated the band with an 80-seed ensemble. The repository's
convention since then is a Welch or paired TOST (`stat_accept`, test/shared/stats_body.jl)
with α ≤ 1e-3, power 0.9 and a negative control.

### 3.1 The initial law (cheap; a CI test in PR B, `:core`)

This is where the change is. Over seeds 1:40 at 500 × 300 (46,760 followers), from
`u0` alone (no runs):
- **The fraction of followers with a clock.** TOST against `pp`, margin 0.01,
  α = 1e-3. SE ≈ 0.0023, so the test has power > 0.99.
- **Clock values given a clock.** Chi-square goodness of fit to uniform 0:74 (75 cells,
  about 312 expected each), α = 1e-3.
- **Leaders all −1.** Exact.
- **`pp ∈ {0, 1}`.** Exact.
- **Neighbouring ids uncorrelated.** |r| < 4/√n.
- **Negative control.** `pp = 0.45` fails the TOST.

### 3.2 End to end (heavy-models lane, run once, recorded in the D-entry and the PR body)

- **Design.** At the published point (500 × 300, J_LF = 2, μ = 24, PP = 0.5, 701 MCS,
  `SequentialCPM(; proposal = VonNeumann(1))`), runs are paired by seed `s`. The same
  layout `akeeb_state(; seed = s)` and the same run seed `s` are used in both arms:
  - **arm O:** the new engine, with the old clocks in the operating point
    (`:clock => ` the StableRNG(`_substream_seed(s, :clock)`) recipe, copied into the
    test);
  - **arm N:** the clocks from the default.

  The arms differ only in the clock source.
- **Statistics, each a paired TOST on d_s = N − O** (`stat_accept(d; margin)`), with
  Bonferroni α = 5e-4 each (family 1e-3):
  1. **Divisions at 701** (the band's statistic). Margin δ = 6 divisions: 1 % of 585,
     about 0.37 σ between seeds (16.4).
  2. **Singles at 701** (the CI test bounds them to 150–300). Margin δ = 0.37 σ̂_singles,
     from the pilot.
- **Sample size.**
  - A pilot over seeds 1:40 estimates σ_d. Then n = ⌈(z₁₋α + z₁₋β/₂)² σ̂_d² / δ²⌉ =
    ⌈24.4 σ̂_d²/δ²⌉, capped at 600.
  - The worst case (no pairing gain, σ_d = √2 · 16.4) gives n = 365.
- **Negative control.** Arm N at `pp = 0.45` against arm O at 0.5 must fail statistic 1.
  It shows the test resolves a 5 % change in PP.
- **Continuity with D-082** (reported, not tested). D-082's three onset numbers at
  99 × 60, 120 seeds per arm.
- **Cost.**
  - At most about 1,800 runs × 2.6 s (`one_run_s` in the FULL record), about 80 CPU-min.
  - One `heavy-models` task: `~/potts-queue/heavy-model.sh <wt> 7200 <log> julia
    -t 12 …`, about 10–15 min wall with compilation. The lane is free now (lane-status:
    nothing queued). The script waits for A/B and CI, and I would not queue it into the
    03:00–05:30 window.
  - Outputs: a TSV and a provenance TOML under `docs/design/research/v05/akeeb-clock-tost/`.

### 3.3 Re-baseline of the papers band

- `papers_tests.jl:291–301` has `band = 585.0 ± 3.5 · 16.4/√4`, from D-068's seeds 1:40.
- The new mean and σ come from arm N over seeds 1:200, with the same formula, `n_full = 4`
  and z = 3.5.
- Each assertion is checked over the 200 seeds:
  - 578 inside the band;
  - seeds 1:4 inside;
  - singles in 150–300 (the range over 200 seeds);
  - `leader_front == outer_front` (the fraction of seeds);
  - the 99 × 90 orderings (motility, adhesion) at seeds 1:3 and 1:4.
- If an ordering assertion fails at its fixed seeds, I report it before re-picking
  anything.
- No extra runs: the 200 seeds are a subset of the TOST campaign's arm N.

### 3.4 The reproduction 10 FULL record

- **Re-run.** Nothing is required by D-397. As an optional check, the page at FULL (676 s)
  could run once on the heavy lane, with its verdict counts compared with the record's
  114 PASS / 2 FAIL / 3 PARKED / 1 reported. It would not be committed as a new record.
- **Note.** In `data/10/full-2026-10-07/README.md`, plus `provenance.toml`
  (`clock_source = …`):

  > Made at 246427f1 with clocks drawn on the host by `akeeb_state(; pp, seed)` from
  > `StableRNG(Potts._substream_seed(seed, :clock))`. Since <PR B commit> (D-397) the
  > model's `clock` default draws them from the counter RNG keyed by the run's seed, and
  > `pp` is a model parameter. Layouts, rates and the cue are unchanged, and the clock law
  > is the same (D-397 evidence: <TOST numbers>). So the record stands for the model's
  > law, but a run at HEAD gives other per-run values. `sweep.jl` and `run_wrapper.jl` are
  > kept as executed. They call `akeeb_state(; pp, seed)` and run only at 246427f1. The
  > page has been edited since (its hash is no longer `db4b7027…`). The page's FULL rows
  > read these TSVs, so the docs show the record's values beside SMOKE values computed
  > with the new clocks.

## 4. PR split

- **PR A, engine (results-neutral):**
  - random cell defaults, `position` in site defaults, the refusals;
  - the `remake` fix and the `drawn` redraw;
  - tests (§1.5), docs (variables.md "Initial values", changelog), the code hash identical
    for every existing model.
  - No frozen file and no A/B.
- **PR B, Akeeb, on A:**
  - commit 1: the model, `akeeb_state` and the non-frozen edits;
  - commit 2 (separate): the frozen edits (§2.3), with the voronoi file if you approve it;
  - commit 3: the initial-law test, the re-baselined band, the TOST record, the FULL
    record note, and the D-397 evidence lines.
  - Gate: in-process cost (or A/B).

## 5. Decisions (answered)

1. Rekeying redraws the `drawn` columns; a column given in the operating point is never
   drawn again (agreed).
2. `acceptance/voronoi_shapes_tests.jl:486–496` and its comment at 72–73 join PR B's
   frozen commit (maintainer, 2026-12-14).
3. `rate` moves to a kind default (agreed).
4. A random default in a model with `@create`/`@convert_sites` is refused in v0.5, naming
   0.6 (agreed).
5. `randn()` is left out (agreed).
6. PR B's gate follows D-390: the i173 code hash, main against the branch. Identical
   Akeeb sweep and kernel code: the full gate, no A/B. Otherwise an A/B on akeeb_99x60
   (CPU and ROCm) in the ab lane (agreed).

Review of PR A (2026-12-14), the fixes:
- the defaults read the parameters in `T` on every path (§1.2);
- `remake` builds and redraws with the remade problem's functions and `solve` keywords
  (`to` carries `f` and `kwargs`);
- the host functions are cached once per model and variable (§1.2);
- `u0 = nothing` or `missing` is no `u0`; a remade problem owns its `drawn` list;
- a parameter in the operating point of `remake(prob; u0 = op)` with a value other than
  the remade problem's is refused, naming `p = …`;
- `@initialization_equations` that read a random default through `D(x)` or an algebraic
  variable are refused, as direct reads are;
- an operating-point value of an algebraic variable (D-170) whose definition reads a drawn
  variable is refused when the state is built (a redraw would not solve it again).

Review of PR A, round 2 (2026-12-14), the fixes:
- a parameter that the operating point of `remake(prob; u0 = op)` gives as an expression
  is evaluated as the constructor evaluates it: from the raw values, then converted to `T`
  once. A remake that changes a parameter that the expression reads is refused. Building
  such an operating point at all needed a fix to the constructor (D-117; broken since
  F2-15, `acb772e5d`);
- a redraw (`remake` at another key, no `u0`) refuses the at-init field phases it cannot
  repeat from the kept state: a steady start (`init = :steady`) and a masked condition
  whose field input reads a drawn column. `u0 = op` is the exact route. Keeping the
  pre-init field arrays would lift this; it needs a new problem field (a follow-up);
- the D-170 refusal does not apply under `NoInit()` (nothing is solved);
- a default that reads a draw numbered among the model's draws is refused;
- the host-function cache drops the entries of dead models when it inserts.

Review of PR A, round 3 (2026-12-14), the fixes:
- the redraw checks the problem's at-init field phases as well as the remade problem's: a
  steady start in either is refused, and new functions whose at-init field phases do not
  include all of the problem's (a solver change that drops a steady start, a
  `discretization`, which runs no masked clamp at init) are refused;
- a kind table's entry given as an expression in a remake operating point is evaluated as
  the constructor evaluates it;
- variables.md names the Float32 exception to the `u0 = op` route (a follow-up issue).

Review of PR A, round 4 (2026-12-15), the fixes:
- a redraw puts the state's site arrays back as they were before the at-init phases
  (kept in `prob.drawn.pre`) and runs the remade problem's at-init phases, as a build at
  the new key does. The pre-init arrays read no drawn column, so the restore is exact. It
  replaces the round 2 and 3 refusals, and covers masks that read a parameter, each other
  or an aux field, where a clamp run again on a clamped state differs from a build;
- a kind table's expression entries in a remake operating point are compared alone, over
  the remade table (a `p` that changes another entry is accepted);
- maintainer rulings: Float32 defaults from `T` parameters (path A) and a build-time
  refusal of masked conditions under a non-lattice `discretization` are separate PRs.

Review of PR A, round 5 (2026-12-15), the fixes:
- the redraw starts from the whole built state (site, cell, model and history arrays), not
  only its site arrays: a status word set at init by a checked fold, or a cell column an
  at-init phase writes, no longer carries over from the old key. No built array other than
  the drawn columns depends on the key, so the restore stays exact;
- a redraw with no built state (the low-level `drawn` keyword) is an `ArgumentError`.

Follow-up PR, Float32 defaults (path A, D-401):
- the constructor evaluates every default, operating-point expression, link payload and
  initialization condition from the problem's parameters in `T`, as `remake` with `u0`
  and the redraw already did. The Float32 exception in variables.md is removed. The
  parameters and computed parameters are still the raw values rounded once (D-117).
- after its review (maintainer, "T values, Float64 math"): those `T` values are widened
  to `Float64`, every expression is evaluated in `Float64`, and the result is rounded
  once to the storage type, so the value does not depend on the order SymbolicUtils
  stores a sum in (a hash that changes between builds, D-107).

Follow-up PR, masked conditions under a discretization (maintainer ruling: refuse at build):
- a non-lattice `discretization` of a model with masked conditions is an `ArgumentError`
  at `PottsProblem` and at `remake`, as aux and map fields are (D-294). Before this, such a
  problem built and its initial state skipped the at-init clamp that D-145 and D-270
  promise. The redraw test that built one now checks the refusal.
