# [Updates: `@before_mcs`, `@after_mcs`, `@on_copy`](@id manual-updates)

Updates change state at fixed points of the simulation. They are equations: the left side
is the variable's new value, `Pre(x)` its value before the update.

| Section | When | Scope of the left side |
|---|---|---|
| `@before_mcs` | at the start of every MCS | site, field, cell, model or link variables |
| `@after_mcs` | at the end of every MCS, after the copy attempts | site, field, cell, model or link variables |
| `@on_copy` | after every accepted copy | `x[target]` of a site variable, `x[new]`/`x[old]` of a cell variable, or a neighbor write `(x[n] ~ … for n in R(target))` |

A bare variable on the left updates every site, every live cell, the model, or every link
of a relationship (see [Relationships](@ref manual-relationships)), depending on its scope.

```@example updates
using PottsDynamics
using PottsDynamics.Layouts

@potts_model Clocks begin
    @kinds medium cell
    @variables begin
        age(cell) = 0.0
        hits(site) = 0.0
        ticks(model) = 0.0
        lagged(model) = 0.0
        smooth(cell) = 0.0
        noise(cell) = 0.0
        mean_hits(cell) = 0.0
    end
    @lattice Lattice((30, 30); neighborhood = Moore(1))
    @energy begin
        Volume(cell; target = 25.0, strength = 1.0)
        contacts => 8.0 * (kind != neighbor_kind)
    end
    @on_copy hits[target] += 1                         # count accepted copies per site
    @after_mcs begin
        age ~ Pre(age) + 1
        lagged ~ lag(ticks, 3)                         # ticks, three MCS ago
        noise ~ rand()                                  # a fresh uniform number per cell
        smooth ~ window_mean(noise, 10)                 # its mean over the last 10 MCS
        mean_hits ~ integral(hits) / volume             # mean over the cell's sites
    end
    @after_mcs Every(5) ticks += 1                      # every 5 MCS
    @sweep Metropolis(; temperature = 8.0)
end

@named clocks = Clocks()
op = layout(Tiling((5, 5); region = (6:25, 6:25), spacing = 1, kinds = [:cell]), clocks)
sol = solve(PottsProblem(clocks, op, (0, 20); seed = 1), SequentialCPM(); saveat = 1)
(
    ticks = sol[:ticks], lagged = sol[:lagged], age = sol[:age][end][1],
    smooth = sol[:smooth][end][1],
)
```

## Rules

- **Compound assignments.** `x += e` means `x ~ Pre(x) + e`; also `-=`, `*=`, `/=`.
- **One equation per variable** in a phase: two updates of the same variable are an error
  that suggests `+=`. In an extension, an update of a variable replaces the base's.
- **New and previous values.** In a phase, a bare `y` that the phase also updates reads
  the new value of `y`, whatever the order of the lines: the update of `y` runs first.
  This holds across sections of the same phase (two `@after_mcs` blocks) and across scopes
  (a cell update that reads a model variable). `Pre(y)` reads the value before the phase.
  A bare self-reference (`x ~ x + 1`) is the previous value, as `Pre(x)`. Updates that read
  each other's new values in a cycle are an error when the model is built.
- **Cell writes on `CheckerboardCPM`.** Two copies in flight at the same time can write the
  same cell (see [Choosing an algorithm](@ref manual-algorithms)). Each cell variable that
  `@on_copy` writes follows one rule, set by its writes:
  - **A variable with a sum.** A write is a sum when it adds terms to the written cell's
    own value: `n[new] += e`, `n[new] -= e`, `n[new] ~ n[new] + e` or
    `n[new] ~ n[new] - e`. If one write of `n` is a sum, every write of `n` that reads the
    written cell adds its change to the cell, so every copy counts. This includes a
    dilution such as `n[old] *= f` beside `n[new] += n[old] / volume[old]`, so a transfer
    keeps its total. A write that is not a sum adds its change to first order: when two
    copies dilute one cell at the same time, the result is off by about `(1 - f)²` of the
    value.
  - **Other variables.** If no write of `n` is a sum, every write of `n` stores its value:
    `n[new] *= f`, `n[new] /= f`, `max(n[new], n[old])`, `min`, `ifelse(c, n[new], v)`,
    `e - n[new]`, `2 * n[new] + e`. When two copies write one cell, the value of one of
    them stays, and the update of the other is lost.

  A write that does not read the written cell (`n[new] ~ e`) stores its value, also in a
  variable with a sum, where it can erase the change of another copy at the same time. A
  `CellRef` is always stored, whatever its right side reads, so it names a cell that a
  copy wrote. Only a read with the same index counts as a read of the written cell: a read
  of the same cell through a reference or a cluster root is not detected. `SequentialCPM`
  commits one copy at a time, so there every form gives the written value.
- **Cadence.** `@after_mcs Every(n) …` runs at the MCS where `mcs % n == 0` (MCS are numbered
  from 0).
- **Lags.** `lag(x, k)` is the value of a site, field, cell or model variable, or of a
  cell's `volume`, `surface` or moment descriptor (`eccentricity`, …), at the end of the MCS
  `k` before the current one (`k` ≥ 1). It is not `Pre(x)`: `lag(x, 1)` differs from
  `Pre(x)` when `x` changed earlier in the same MCS. Before the run started, a lag is the
  initial value. A new cell (made by a division, `@create` or `@convert_sites`, also in a
  slot a dead cell left) starts its own history: a cell made during the run reads its value
  at birth until its first MCS boundary; after it, a lag that reaches back past that
  boundary reads the value the cell had there. Inside `divide!` and an `@create`
  `init!`, a new cell's lags read its current value; its birth value is fixed when the phase
  that made it ends. A division daughter does not inherit the mother's history; the mother
  keeps hers. The operand of a lag reads these quantities, parameters and constants, indexed
  by the cells and sites of its term (`u[owner]`, `volume[a]`); a lag may sit in a fold, as
  in `sum(lag(u, 2) for c in cells)`. Other built-ins (`kind`, `mcs`, `euler`,
  `centroid(…)`, …), link variables, `integral(…)`, folds over cells, random draws and
  references have no history; store them in a variable and lag that. Energies read lags
  too ([Lags in energies](@ref lag-in-energies)); copy-step code (drives, constraints,
  `@on_copy` updates, the copy-scope temperature) does not.
- **Windowed means.** `window_mean(x, n)` is the mean of `x` over the last `n` MCS, the
  current value included: `(x + lag(x, 1) + … + lag(x, n - 1)) / n`. The window counts
  MCS, whatever the cadence of the update that writes `x`. Early in the run, and early in a
  new cell's life, the lags read the values above, so the mean is always over `n` values;
  gate on `mcs` (or on an age variable) to use another value until the window is full, for
  example `ifelse(mcs < 100, x0, window_mean(x, 100))`.
- **Randomness.** `rand()` is a uniform number in (0, 1), drawn fresh for every cell or site
  and every MCS from the problem's seed; the draws are the same on any backend. `rand(set)`
  picks an element uniformly from a tuple, vector, or range (`rand((a, b))`, `rand(1:6)`)
  using one `rand()` draw. A tuple or vector costs one comparison per element; a range of
  numbers costs the same at any length (`first(r) + step(r) * floor(length(r) * u)`, with
  at most 2²³ elements); `randn()` is a standard normal number with the same contract,
  `randn(μ, σ)` is `μ + σ * randn()`, and `randn(μ, σ; lower_bound)` is redrawn while it
  is `≤ lower_bound` (a truncated normal; after 64 draws all `≤ lower_bound` the value is
  NaN and the run fails with `ReturnCode.Failure`, which for a bound below `μ + 2σ` does
  not happen in practice). Each draw depends only on the seed, the MCS, the cell or site
  and the draw's place in the model. Other random functions (`rand(Int32)`, `rand(2)`,
  `randn(3)`, `randexp()`, `shuffle(v)`, `Base.rand(…)` with non-set arguments) are an
  error when the model is built: they would run once, at build time, and become constants.
- **Folds.** Updates can fold over the cells (`count(true for c in cells(k))`,
  `sum(volume for c in cells)`, `mean`, `var`, `minimum`, `maximum`, `argmax`, `only`,
  `any`, `all`), over the sites (`sum(x[s] for s in sites)`) and over a neighborhood around a
  site (`sum(c[n] for n in Moore(1)(site))`).
- **Picking folds.** `argmax` and `only` can give an element, not a value:
  - `argmax(cx for c in cells(k))`, or Julia's form `argmax(c -> cx[c], cells(k))`, is the
    cell with the largest `cx`. Over a neighborhood or `sites` it is a site.
  - This differs from Julia: there, `argmax(x for x in v)` is a position, not an element.
    Inside a model the generator form must fold over a neighborhood, `cells`, `members` or
    `sites`; over a plain Julia collection it is an error when the model is built. Write
    `argmax(f, v)` or `only(v)` for a plain collection.
  - A tie goes to the lowest cell id, the lowest site index, or the first offset of the
    neighborhood. The comparison is Julia's `isless`, so NaN counts as the largest value.
  - `only(cells(k))` and `only(c for c in cells(k) if …)` are the one cell that passes.
    `only(n for n in R(site) if …)` is the one site. `only(x[n] for n in … if …)` is the
    value at that element, not the element.
  - A picked cell is a reference: `cx[argmax(…)]` reads the cell's value, and a reference
    to no cell (0) reads the medium's value.
  - If `only` finds no element or several, or `argmax` finds none, the fold reads 0 and the
    run ends with `ReturnCode.Failure`. A site fold reads its anchor site (site 1 over
    `sites`) instead of 0.
- **Variance.** `var(x for …)` is the sample variance, as `Statistics.var`.
  `var(x for …; corrected = false)` divides by ``n`` instead of ``n - 1``. It is NaN for
  fewer than two values, or for no value with `corrected = false`. Folds take no other
  keyword.

  ```@example updates
  @potts_model Leader begin
      @kinds medium A B[frozen]
      @variables begin
          cx(cell) = 0.0
          tip(cell) = 0.0
          spread(model) = 0.0
          anchor_x(model) = 0.0
      end
      @lattice Lattice((30, 30); boundary = Closed(), neighborhood = Moore(1))
      @energy cells(A) => 5.0 * (volume - 16)^2
      @after_mcs begin
          cx ~ centroid(1)
          tip ~ id == argmax(cx for c in cells(A))
          spread ~ var(cx for c in cells(A))
          anchor_x ~ cx[only(cells(B))]
      end
      @sweep Metropolis(; temperature = 2.0)
  end
  @named leader = Leader()
  op = layout(Tiling((4, 4); region = (5:24, 13:16), kinds = [:A, :A, :A, :A, :B]), leader)
  sol = solve(PottsProblem(leader, op, (0, 5); seed = 1), SequentialCPM())
  (sol.retcode, sol[:tip][end], sol[:spread][end], sol[:anchor_x][end])
  ```
- **Contact counts.** In cell scope (cell updates and equations, division conditions and
  rules, cell observed quantities), `count(pred for _ in contacts)` is the number of the
  cell's contact pairs (s, s′), s in the cell and s′ a neighbor of s (inside the lattice)
  owned by another cell or the medium, for which `pred` holds; `contacts(rel)` uses a
  neighborhood declared in `@neighborhoods` instead of the contact neighborhood. `pred` reads the
  partner's kind `neighbor_kind` (`medium` for the medium) and constants: `count(true for _ in
  contacts)` is the unweighted `surface` over the contact neighborhood, and the free-surface
  fraction `count(neighbor_kind == medium for _ in contacts) / count(true for _ in contacts)` is
  the share of a cell's contacts with the medium. Each count is a tracker kept exact by
  every accepted copy and every division, removal and kind change, so reading it costs
  nothing per MCS; it is not available in energies, drives or constraints.

  ```@example updates
  @potts_model Exposure begin
      @kinds medium A B
      @variables begin
          free(cell) = 0.0
          touching_b(cell) = 0.0
      end
      @lattice Lattice((30, 30); boundary = Closed(), neighborhood = Moore(1))
      @energy begin
          Volume(A, B; target = 25.0, strength = 1.0)
          contacts => 8.0 * (kind != neighbor_kind)
      end
      @after_mcs begin
          free ~ count(neighbor_kind == medium for _ in contacts) / count(true for _ in contacts)
          touching_b ~ count(neighbor_kind == B for _ in contacts)
      end
      @sweep Metropolis(; temperature = 8.0)
  end

  @named exposure = Exposure()
  σ = zeros(Int32, 30, 30)                          # a 4 × 4 block of 5 × 5 cells
  for (k, (a, b)) in enumerate(Iterators.product(0:3, 0:3))
      σ[5 + 5a .+ (1:5), 5 + 5b .+ (1:5)] .= k
  end
  op = [ownership => σ, kind => [isodd(k) ? :A : :B for k in 1:16]]
  prob = PottsProblem(exposure, op, (0, 10); seed = 1)
  sol = solve(prob, SequentialCPM(); save_everystep = false)
  free, touching = sol[:free][end], sol[:touching_b][end]
  (corner = free[1], inner = free[6], b_contacts = touching[1:4])
  ```
- **Neighbor cells** (experimental). Between sweeps (cell updates and cell equations, lifecycle conditions,
  `@remove` destinations and values, `@transition` values, division planes, link rules,
  `@observed`), `neighbors(r)` is the fold domain of
  the distinct cells that touch the cell `r` names (`id`, a `CellRef`, a fold's cell) over
  the contact neighborhood; by default the medium is not an element, and with
  `neighbors(r; medium = true)` it is one more element, the reference 0, when the cell
  touches it (a cell variable `x[n]` reads 0 there). `common_surface_area(a, b)` is the
  summed weight of the contact neighborhood's site pairs between two cells (the number of
  contact links for unit weights), and `common_surface_area(a, 0)` the interface with the
  medium, so `sum(common_surface_area(id, n) for n in neighbors(id))` plus
  `common_surface_area(id, 0)` (or the `sum` over `neighbors(id; medium = true)`) is the
  `surface` on the same neighborhood. Over an empty set, `sum` and `count` give 0, `mean` 0,
  `minimum` `Inf`, `maximum` `-Inf` and `argmax` 0. A CompuCell3D loop over
  `NeighborTracker` with an `if neighbor:` guard is the default form; a Morpheus
  `NeighborhoodReporter` without `noflux-cell-medium` is `medium = true`.

  A neighbors fold reads like a fold over a neighborhood, not like a fold over `cells(k)`:
  the neighbor `n` is a reference (`x[n]`, `kind[n]`), and bare names and `id` keep naming
  the enclosing cell. So `sum(common_surface_area(id, n) * (u[n] - u) for n in
  neighbors(id))` is a flux between touching cells (in a `cells(k)` fold, `u` and `id`
  would name the element, and this would be 0). A body that reads a bare cell quantity and
  never names `n` gets a warning when the model is built.

  `argmax(common_surface_area(id, n) for n in neighbors(id))` is the neighbor of longest
  interface (the lowest number among ties; 0 without neighbors), which `@remove … sites =>
  …` can take. The neighbors come from a contact table rebuilt from σ whenever it may be
  stale before a read, so the values are exact; a model that reads neither name pays
  nothing. `neighbors(r; max_neighbors = k)` sets the slots per cell (default 16 in 2D, 32
  in 3D); a cell with more neighbors fails the run with a warning that names
  `max_neighbors`. They are not available in energies, drives, constraints, on-copy
  updates or the temperature, which are read during the sweep. Division state rules and
  `@create` values refuse them too: they run in a lifecycle round, which reads the table
  from before the round (the parent's row predates the split, a new cell has no row). In a
  model with a `@remove … sites => ref` rule, division planes and `@transition` values
  refuse them as well: a cell that takes the sites and divides or changes kind in the same
  MCS does so in a second round, when its row still lists the removed cell.

  ```@example updates
  @potts_model LateralSignal begin
      @kinds medium A
      @variables begin
          delta(cell) = 0.0
          signal(cell) = 0.0
          heir(cell)::CellRef
      end
      @lattice Lattice((30, 30); boundary = Closed(), neighborhood = Moore(1))
      @energy begin
          Volume(A; target = 25.0, strength = 1.0)
          contacts => 8.0 * (kind != neighbor_kind)
      end
      @after_mcs begin
          # the neighbors' Delta, weighted by the shared interface (Morpheus'
          # NeighborhoodReporter with scaling = length, mapping = average)
          signal ~ sum(delta[n] * common_surface_area(id, n) for n in neighbors(id)) /
              surface
          heir ~ argmax(common_surface_area(id, n) for n in neighbors(id))
      end
      @sweep Metropolis(; temperature = 8.0)
  end

  @named lateral = LateralSignal()
  σ = zeros(Int32, 30, 30)                          # a 4 × 4 block of 5 × 5 cells
  for (k, (a, b)) in enumerate(Iterators.product(0:3, 0:3))
      σ[5 + 5a .+ (1:5), 5 + 5b .+ (1:5)] .= k
  end
  delta0 = [isodd(k) ? 1.0 : 0.0 for k in 1:16]
  op = [ownership => σ, kind => fill(:A, 16), :delta => delta0]
  sol = solve(PottsProblem(lateral, op, (0, 5); seed = 1), SequentialCPM())
  (signal = sol[:signal][end][1:4], heir = sol[:heir][end][1:4])
  ```
- **Cell quantities.** `centroid(k)` is the `k`-th centroid coordinate of a cell;
  `integral(x)` sums a site expression over the cell's sites. A fold inside `x` that does
  not read the site, such as `integral(w * mean(volume[c] for c in cells))`, is computed
  once per recomputation of the integral, not at every site: it costs what
  `integral(w) * mean(volume[c] for c in cells)` costs. Folds that draw `rand()`, and folds
  nested inside a fold that reads the site, stay per site. The sum is exact fixed point, so
  `integral(x)` and the cell averages do not depend on the order of the sites, and a rule
  that thresholds an average (`when = avg > θ`) does not flip with that order. Each term is
  rounded to about `m * N * 2^-62`, with `m` the largest `abs(x)` in the cell and `N` the
  lattice sites (1.5e-11 m at 300³), so a cell average is within about that of the exact
  average. When a cell's sum sits in values far below `m`, the sum's relative error can
  reach `n_c * N * 2^-62` for a cell of `n_c` sites (3.7e-6 for one cell of 2048² with one
  site at `m`): coarser than a Float64 sum, and no finer than a sequential Float32 sum. A
  NaN in `x` makes the cell's sum NaN. In a derivative run, a `ForwardDiff.Dual` sum is
  summed part by part: the value and each partial is such an exact sum. A sum beyond the
  problem's number type is stored as `±Inf`, and the run warns and names the variable. The
  other sums over sites are exact too, and also the same on the CPU and on a device:
  `surface` and `cluster_surface` over a weighted lattice neighborhood after a division or a
  `@convert_sites` pass, and the compound writes of a `@convert_sites` pass. The weighted
  sums count each weight in integer units, so a weight is held to within `4 * N * W * 2^-62`
  (with `W` the sum of the weights), and a weight below half a unit counts as 0. Copies
  still add the weights themselves, so a weighted `surface` tracker matches a recount from
  the sites only to within that bound per division; compare them with a tolerance, not for
  equality.
- **`@convert_sites` compound writes** (`x[to] += e`, `m += e`) add `e` once per converted
  site, as an exact sum per target. Every `e` reads the state from before the pass's writes:
  an `e` may not read a variable that the pass writes (refused when the model is built). The
  writes are evaluated twice (an exponent pass and a sum pass), which is safe for `rand()`,
  whose draw depends only on the seed, the MCS, the site and the pass. A write into a
  `ForwardDiff.Dual` variable is summed part by part (the two passes run once per part).
- **`@on_copy`** writes the target site of an accepted copy, with the copy names `new`,
  `old`, `source`, `target`: `act[target] ~ ifelse(new != 0, max_act, 0.0)`.
  It runs inside the sweep, while `integral(x)` is refreshed only between sweeps, so an
  `integral` in an `@on_copy` right-hand side is an error at build; keep it in a cell
  variable updated `@before_mcs` (`s ~ integral(x)`) and read `s[new]`, `s[old]`.
- **`@on_copy` neighbor writes** set a site or field variable at the sites of a neighborhood
  around the target, where an optional filter holds:
  `(O2[n] += O2[target] / max(nfree, 1) for n in Moore(1)(target) if owner[n] == 0)`.
  Every value is computed from the state before the copy's writes, so the line may read a
  neighbor-written variable only at `target`, or its own variable at its own `n`. The
  filter is evaluated with the right side, so a shape descriptor or `displacement(c, k)`
  in it reads the cell before the copy, as in a drive. A variable has one neighbor write
  and otherwise only a write at the target, the neighborhood must not include the target, and
  no energy may read the variable. A neighborhood that aliases on a short periodic axis
  (shorter than twice its radius plus one) is an error at build. The right side is evaluated once for each written site, so its cost scales with
  the size of the neighborhood. `SequentialCPM` runs the writes exactly. `CheckerboardCPM`
  widens its spacing by the neighborhood's radius, so no two work items read or write each
  other's sites (exact per copy); on a minimal multi-seed case its kinetics match
  `SequentialCPM` within 20 % of the effect of the write (D-332 tier 2).
