# [Lifecycle: division, transition, removal, creation, conversion](@id manual-lifecycle)

## Division: `@divide`

A division rule reads `@divide cells(k₁, k₂, …) [Every(n)] when = condition, along = plane,
side = s, x => rule, …`, or `normal = v` in place of `along = plane`:

| Part | Meaning |
|---|---|
| `cells(k…)` | the kinds that divide by this rule (`cells`: every kind) |
| `Every(n)` or `every = n` | check the rule only at MCS where `mcs % n == 0` (default: every MCS) |
| `when` | a cell-scope condition: `volume`, cell variables, component variables, `mcs`, `rand()` |
| `along` | a named plane: `minor_axis()` (the default: the plane contains the minor axis and cuts across the long axis), `major_axis()` (the plane contains the major axis and cuts along the long axis), or `RandomPlane()` (the plane through the centroid whose normal is a uniformly random unit vector, drawn for each division) |
| `normal` | in place of `along`: the normal vector of the plane, one component per lattice axis: fixed `normal = (1.0, 0.0)` (the plane cuts across the x axis), a cell vector `normal = o` (for `@variables o(cell)[1:2]`) or `normal = centroid() .- c₀`, an expression of the cell `normal = (cos(θ), sin(θ))`, or drawn from a set `normal = rand(((1, 0), (0, 1)))`; only the direction counts, so the vector needs no `normalize` |
| `side` | which side of the plane the daughter takes (experimental): `RandomSide()` (a fair coin for each division, the default, as in CompuCell3D) or `CanonicalSide()` (the side the normal points to: the `normal` vector, or for a named plane the principal axis across it, the major axis for `minor_axis()` and the minor axis for `major_axis()`, or the drawn normal for `RandomPlane()`; a drawn normal points either way with equal probability, so with `RandomPlane()` both sides give the same distribution of divisions, but `RandomSide()` adds a coin, so for one seed the divisions differ) |
| `x => value` | set `x` in both daughters (an expression of the parent's state); a value that draws (`rand()`, `rand(set)`, `randn()`, `randn(μ, σ; lower_bound)`) is drawn separately for each daughter; a value that reads `daughter` is evaluated for each daughter with its own state (`daughter` is 1 for the cell that keeps the number, 2 for the new cell) |
| `x => Halve()` | halve the parent's `x` between the daughters |
| `kind => k` | the daughter's kind: a kind or an expression of the parent's state, such as `ifelse(rand() < q, stem, progenitor)` (default: the parent's kind); the parent keeps its kind |

`along` and `normal` describe a plane in two ways. `minor_axis()` and `major_axis()` name
an axis that lies in the plane, `RandomPlane()` draws the plane, and a vector given to
`normal` is perpendicular to the plane. So `along = major_axis()` cuts along the long axis
of the cell, and `normal = (1.0, 0.0)` cuts across the x axis. A rule gives `along` or
`normal`, not both. A vector given to `along` is refused when the model is built, with a
message that names `normal`. With neither, the plane is `minor_axis()`.

Rules run at the end of the MCS. The daughter takes a new cell number and its sites are
on one side of the plane through the centroid; state without a rule is copied. Sites on
the plane stay with the parent. A plane expression reads the cell's variables, built-ins,
parameters, `mcs`, `centroid` and `rand()`; it cannot read folds, integrals, histories or
references.

If a plane's normal is the zero vector at run time (every component exactly zero), the
division is skipped. It takes no cell slot, its state rules do not run, and it does not
count in `stats.lifecycle.divisions` or `empty_daughters`. The skip is counted in
`stats.lifecycle.zero_normal_skips`, and the first skip of a solve gives a warning. The
cell can divide in a later MCS, and a transition in the same MCS still runs. Only the
direction of a normal counts, so a very small normal such as `(1e-20, 0.0)` divides as
`(1.0, 0.0)` does. A normal with a NaN or ±Inf component stops the run: the solver throws
a `CorePotts.DivisionNormalError` at its next host read point. A division whose daughter
gets no site (for example, a cell of one site) still counts in `empty_daughters`.

The normal is judged in the float type of the state (`T` of `PottsProblem`; `Float32` on
a device), in which its components are computed. A component too small for that type
becomes zero, and a component above its largest finite value becomes Inf. So with
`T = Float32`, a normal such as `(1e-50, 0.0)` is the zero vector and skips the division,
and a normal such as `(1e40, 0.0)` stops the run.

The rule `clock => ifelse(daughter == 1, 0.0, rand())` sets the parent's clock to 0 and
draws the new cell's. The `when` condition, the plane and `kind =>` read the parent
before the division. The `x => …` rules run after the split, when the volume, moments and
contacts of the parent and the daughter are already their own: `volume` in a rule's
value is the parent's new volume (the new cell's in a rule that reads `daughter`).
Several rules are tried in order and the first that fires for a cell wins. Each rule
divides on its own plane and side, also when several rules share a kind. A problem
reserves `capacity` cell slots (by default twice the initial cells plus 64); pass a larger
`capacity` for long growth runs. When the slots run out, divisions wait and a warning gives
a `capacity` to raise it to. On the CPU, when the model has no `RemoveTo` rule, that number
is exact for the MCS that deferred: the slots in use plus the daughters it requested. On a
GPU, or when the model has a `RemoveTo` rule (even if nothing is removed), it is a lower
bound, and the warning says so. Later divisions can need more slots in both cases.

```@example lifecycle
using PottsDynamics
using PottsDynamics.Layouts

@potts_model Divider begin
    @kinds medium cell
    @parameters V₀ = 25.0
    @variables begin
        mass(cell) = 1.0
        clock(cell) = 0.0
    end
    @lattice Lattice((40, 40); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(cell) => 2.0 * (volume - V₀ * (1 + clock / 50))^2
        contacts => 8.0 * (kind != neighbor_kind)
    end
    @after_mcs clock += 1
    @divide cells(cell) Every(5) when = (clock >= 50) && (rand() < 0.5), along = minor_axis(),
        clock => 0.0, mass => Halve()
    @sweep Metropolis(; temperature = 8.0)
end

@named divider = Divider()
op = layout(Tiling((5, 5); region = (16:25, 16:25), kinds = [:cell]), divider)
sol = solve(PottsProblem(divider, op, (0, 200); seed = 1, capacity = 64), SequentialCPM(); save_everystep = false)
alive = sol[:volume][end] .> 0
(cells = count(alive), divisions = sol.stats.lifecycle.divisions, total_mass = sum(sol[:mass][end][alive]))
```

The total mass stays 4: `Halve()` conserves it.

A rule whose value draws gives each daughter its own draw: with
`@divide cells(cell) when = volume >= X * A₀, along = RandomPlane(), X => randn(2.0, 0.4; lower_bound = 0.0)`
both daughters of a division draw a new size threshold `X` from a normal distribution
truncated at 0 (the parent's draw is keyed by its cell number, the daughter's by hers). A
rule without a draw sets the same value in both.

## Clusters

With compartments (see [Energy](@ref manual-energy)), `@divide clusters(k) when = …` divides
a whole cluster when its root (lowest live member, of kind `k`) meets the condition; every
member is split by the same plane, and the daughters form a new cluster. The plane reads
what a cell division's plane reads: the root's variables, the cluster's volume and
centroid, model-scope and site variables, and parameters. A kind divides either by
`cells(…)` or by `clusters(…)` rules, not both. If the plane's normal of a cluster
division is the zero vector, the division is skipped and counted once, at the root. No
member of that cluster divides in that MCS: neither with the cluster nor by its own
`cells(…)` rule.

## Transition: `@transition`

A transition rule changes the kind of a cell. The cell keeps its cell number, its sites and
its state. The rule reads `@transition cells(k₁, k₂, …) => target [Every(n)] when =
condition, x => value, …`:

| Part | Meaning |
|---|---|
| `cells(k…) => target` | the kinds that change, and the one kind that they change to |
| `Every(n)` or `every = n` | check the rule only at MCS where `mcs % n == 0` (default: every MCS) |
| `when` | a cell-scope condition, as for `@divide` |
| `x => value` | set the cell variable or component variable `x` at the transition |

```@example lifecycle
@potts_model Maturation begin
    @kinds medium young mature
    @variables age(cell) = 0.0
    @lattice Lattice((40, 40); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells => 2.0 * (volume - 25.0)^2
        contacts => 8.0 * (kind != neighbor_kind)
    end
    @after_mcs age += 1
    @transition cells(young) => mature when = (age >= 20) && (rand() < 0.1), age => 0.0
    @sweep Metropolis(; temperature = 8.0)
end

@named maturation = Maturation()
op = layout(Tiling((5, 5); region = (16:25, 16:25), kinds = [:young]), maturation)
sol = solve(PottsProblem(maturation, op, (0, 60); seed = 1), SequentialCPM(); saveat = 20)
[count(==(2), v) for v in sol[:kind]]
```

The list gives the number of `mature` cells, of 4, at times 0, 20, 40 and 60.

The rules run at the end of the MCS, with the division rules. Each condition reads the
state before any rule of that MCS applies. The rules apply in this order:

1. A cell that meets a `@remove` condition is removed, and no other rule applies to it.
2. The first `@transition` whose kinds and condition hold changes the cell's kind. A cell
   that is already of the target kind does not transition.
3. The `@divide` rules then apply as usual. They select a rule by the kind before the
   transition. Both daughters are of the new kind and carry the transition's values.

A transition computes all of its values before it writes any of them, so `y => x + 1.0,
x => 5.0` reads the old `x`. In a value, `kind` is the new kind. The target must be one
kind of the model, not the medium (use `@remove`) and not a kind class. `Halve()` is a
division rule and is refused in a transition. `sol.stats.lifecycle.transitions` counts the
transitions of a run.

A value reads the state of its own cell. At another cell, such as `w[partner]`, it reads
the state before the rules of that MCS: the kind, and the variables that no transition
sets, such as those that only a division sets. Other cells apply their own rules at the
same time, in no fixed order. Thus these reads at another cell are refused when the model
compiles:

- a variable that a transition sets, because that cell's transition may set it at the
  same time;
- a cell reference, such as `partner[partner]`, because references to removed cells are
  reset at the same time;
- a tracker, such as `volume[partner]`, a contact count or another built-in quantity,
  because the removals and divisions of the MCS update them at the same time.

To use such a value, copy it into a variable of the cell with an update, such as
`@after_mcs y_seen ~ y[partner]`, and read that variable in the transition.

A component scoped to kinds (`@components cells(k) c = …`) runs only while the cell is of
one of those kinds. While the cell is of another kind, the component's variables keep
their values. When the cell returns, the component continues from those values. A
transition value such as `c.x => 0.0` replaces them.

## Removal: `@remove`

A removal rule takes a cell out of the model at the end of the MCS. Its sites become
medium, and its volume and moments become 0. The rule reads `@remove cells(k…) [Every(n)]
when = condition`. The option `sites => medium` states the default.

```@example lifecycle
@potts_model Clearance begin
    @kinds medium cell
    @lattice Lattice((40, 40); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells => 2.0 * (volume - 25.0)^2
        contacts => 8.0 * (kind != neighbor_kind)
    end
    @remove cells(cell) when = (mcs == 20) && (id <= 2)
    @sweep Metropolis(; temperature = 8.0)
end

@named clearance = Clearance()
op = layout(Tiling((5, 5); region = (16:25, 16:25), kinds = [:cell]), clearance)
sol = solve(PottsProblem(clearance, op, (0, 40); seed = 1), SequentialCPM(); saveat = 20)
([count(>(0), v) for v in sol[:volume]], sol.stats.lifecycle.removals)
```

The rule fires in MCS 20, which ends at time 21 (MCS are numbered from 0). So the saved
states at times 0, 20 and 40 hold 4, 4 and 2 cells.

### Removal into a cell: `sites => ref`

With `sites => ref`, the sites of a removed cell join the cell that the reference `ref`
names, such as a `CellRef` variable of the removed cell. The receiving cell keeps its
kind, and its volume, moments and other trackers gain the sites. A rule can also add
values to cell variables of the receiving cell, written `x[ref] += value` (or `-=`):

```julia
@variables begin
    core(cell)::CellRef
    V_target(cell) = 25.0
end
@remove cells(viable) when = dying, sites => core, V_target[core] += volume
```

These rules apply:

- A `ref` that is 0, names a dead cell or names the removed cell itself sends the sites to
  the medium. Then the updates do not apply.
- If `ref` is also removed in the same MCS, the sites go on to the destination of `ref`.
  A chain is followed over at most 16 links. The sites of a cell left in a cycle or a
  longer chain go to the medium, and `sol.stats.lifecycle.remove_unresolved` counts these
  cells. The result does not depend on cell numbers.
- A value is read from the removed cell's state before the rules of the MCS. The updates
  of all cells that join one cell are added in increasing number of the removed cell, so a
  float sum gives the same result in every run, on every algorithm and backend.
- If the receiving cell divides or transitions in the same MCS, it does so after the sites
  join it and the updates apply. Its division plane uses the joined sites, and its
  transition values read the joined state.
- `ref` must be a reference of the removed cell read at that cell. A read at another cell
  (`core[core]`) and a random draw are refused. Each update names `ref` itself, and a rule
  updates each variable once.
- A model that reads cell-scope `pieces` or `largest_piece` cannot use `sites => ref`.

## Creation: `@create`

`@create` is experimental: it can change in a 0.x release (see [Experimental
API](@ref experimental-api)).

A creation rule makes a new cell of kind `k` from the sites of a ball. The rule reads
`@create k [Every(n)] when = condition, at = Sphere(center, r), frozen = :skip`, followed
by state rules `x => value`:

```julia
@parameters r0 = 3.0
@variables V_target(cell) = 25.0
@create B when = mcs == 100, at = Sphere((20.0, 20.0), r0), V_target => volume
```

These rules apply:

- `when`, `center` and `r` are model-scope expressions. They read the state before the
  lifecycle of the MCS. `center` has one coordinate per lattice axis, in the coordinates
  of a site's `position` (the lattice spacing included). `Circle` and `HyperSphere` are
  the same as `Sphere`.
- The ball holds the sites within `r` of `center`. On a periodic axis the ball wraps. A
  ball wider than the period covers one period.
- The creations come after the removals, transitions and divisions of the MCS, in rule
  order.
- The new cell takes the sites of the medium and of the cells that are not in an event of
  the MCS. A cell that divides, transitions or is removed in the MCS, and a daughter, keep
  their sites; a cell that only receives the sites of removed cells (`sites => ref`) is not
  held, so a creation can take its sites in the same MCS.
  `sol.stats.lifecycle.create_skipped` counts the kept sites.
- `frozen` sets what happens to the frozen sites in the ball, the sites of `[frozen]`
  kinds. With `frozen = :skip` (the default), they keep
  their owner and `create_skipped` counts them. With `frozen = :overwrite`, the new cell
  takes them too, for example to paint a cell over a matrix.
- A cell that gives sites loses volume and keeps its target and its other variables. Its
  trackers (volume, surface, moments, contact counts) stay exact.
- The new cell takes the lowest free cell number that no event of the MCS used. Its
  variables start at their defaults for kind `k`. Then the state rules apply. They read
  the new cell after it took its sites, so `V_target => volume` puts it at rest.
- `@on_copy` rules do not run for the sites that a creation takes.
- A creation that takes no site makes no cell (`create_empty`), and its cell number keeps
  its kind and generation. A creation that finds no
  free cell number waits (`create_deferred`): raise `capacity`. `creations` counts the
  new cells.
- `k` is one cell kind, not the medium or a kind class. A state rule sets a cell variable
  once and cannot set `kind`.
- A model that reads cell-scope `pieces` or `largest_piece`, or that has compartment
  clusters, cannot use `@create`.

## Site conversion: `@convert_sites`

`@convert_sites`, `transfer` and `created` are experimental: they can change in a 0.x
release (see [Experimental API](@ref experimental-api)).

A site conversion pass moves single sites from one cell to another. Each candidate site
converts independently, with a probability. Use it when part of a cell changes, for
example the sites of a cytoplasm that touch a substrate become its lamellipodium
(`PottsModels.FortunaMigration`). To change the kind of a whole cell, use `@transition`. A
pass reads:

```julia
@convert_sites name domain begin
    from = …            # optional
    to = …
    at = …              # optional
    p = …               # optional
    transfer(x, from => to, per_site = a)
    x[to] += e          # or `m += e` for a model variable m
end
```

| Part | Meaning |
|---|---|
| `name` | the name of the pass, a phase of the MCS (see below) |
| `domain` | `clusters(k…)`: one entity per cluster whose root is of kind `k`; `cells(k…)`: one entity per alive cell of kind `k`; not the medium |
| `from` | the cell that gives sites, a reference such as `sibling(k)` (default: `sibling(k)` of the domain kind, which needs a domain of one kind) |
| `to` | the cell that takes the sites, a reference such as `sibling(k)` |
| `at` | a site condition: only the sites of `from` where it holds are candidates (default: `true`) |
| `p` | the probability that a candidate converts, clamped to [0, 1] (default: 1) |
| `transfer(x, from => to, per_site = a)` | move `a · n` of the cell variable `x` from `from` to `to`, with `n` the number of sites the entity converted |
| `x[to] += e`, `m += e` | add `e` once per converted site, to a cell variable at a reference or to a model variable |

```@example lifecycle
@potts_model Protrusion begin
    @kinds medium cytoplasm lamellipodium
    @variables begin
        V_target(cell) = ifelse(kind == cytoplasm, 64.0, 0.0)
        births(model) = 0.0
    end
    @lattice Lattice((40, 40); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells => 2.0 * (volume - V_target)^2
        contacts => 8.0 * (kind != neighbor_kind)
    end
    @convert_sites protrusion clusters(cytoplasm) begin
        to = sibling(lamellipodium)
        at = position[1] > 20.0
        p = ifelse(mcs == 10, 0.5, 0.0)
        transfer(V_target, from => to, per_site = 1.0)
        births += created
    end
    @sweep Metropolis(; temperature = 2.0)
end

@named protrusion = Protrusion()
op = layout(Tiling((8, 8); region = (17:24, 17:24), kinds = [:cytoplasm]), protrusion)
sol = solve(
    PottsProblem(protrusion, op, (0, 20); seed = 1), SequentialCPM(); save_everystep = false
)
u = sol.u[end]
(kind = u.cell.kind[1:2], volume = u.cell.volume[1:2], V_target = u.cell.V_target[1:2],
    births = u.model.births[1])
```

In MCS 10, each site of the cytoplasm right of `x = 20` converts with probability 0.5.
The cytoplasm has no lamellipodium, so the first conversion makes one (cell 2). Cell 1
gives its target volume to cell 2, one unit per converted site, so the sum of the targets
stays 64.

These rules apply:

- `p` and `at` are site expressions. They read the state at the start of the pass, with
  `from` and `to` bound to the entity's two cells. They can read references (`sibling`,
  `members`, `centroid(c, k)`), cell variables at a reference and site variables.
- A candidate converts if `u < clamp(p, 0, 1)`. `u` is a uniform number drawn for the
  MCS and the site from the stream `"Potts.convert.<name>"`. So the decisions do not
  depend on the algorithm, the threads or the backend. A `p` that is NaN converts nothing.
- `rand()` and `randn()` are refused in a pass: the draw of each site is the pass's own.
- When the entity has no alive `to`, `to = sibling(k)` makes a new cell of kind `k` on
  its first conversion; `to = sibling(k) | Fresh(k)` is the same. The new cell takes a
  free cell number. Its variables start at their defaults for kind `k`, also defaults that
  are expressions of `kind`. In a write, `created` is
  true for the conversion that made `to` and false for the others.
- `transfer` runs once per entity and pass, so the sum of `x` over `from` and `to` stays
  the same. It does nothing when the entity converted no site.
- A compound write adds `e` once per converted site. The adds of a pass are summed
  exactly per target, so the result does not depend on their order. A transfer or write
  cannot read a variable that the pass transfers or writes: that is refused when the
  model is compiled.
- A site that converts changes its owner as a copy does, but no `@on_copy` rule runs.
  A site variable with `clear_on_ownership_change` is reset there. The trackers of both
  cells (volume, surface, moments, contact counts) stay exact.
- Each pass is a named phase of the MCS. By default the passes run in declaration order,
  right before `lifecycle`. `@schedule` can place a pass by its name, also inside a
  `repeat`. The name cannot be a phase name (`sweep`, `lifecycle`, …), and two passes
  cannot share a name. A pass of an `@extend` model replaces the base's pass of the same
  name.
- An entity that needs a new cell when no cell number is free waits, and converts nothing
  in that MCS. `sol.stats.lifecycle.conversions_deferred` counts these, and a warning at
  the end of the solve gives a lower bound on the `capacity` the run needs. A candidate
  beyond the site walk's bound for one round also waits (`conversions_waited`).
- With `[frozen]` kinds, `from` and `to` must be `sibling(k)` of kinds that are not
  frozen.
- A model that reads cell-scope `pieces` or `largest_piece`, or that has an
  `interfaces` term, cannot have a pass.

## Death by shrinking

A cell also dies when it loses its last site. To model a gradual death, set its target
volume to zero:

```@example lifecycle
@potts_model Apoptosis begin
    @kinds medium cell
    @variables begin
        V_target(cell) = 25.0
        doomed(cell) = 0.0
    end
    @lattice Lattice((40, 40); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(cell) => 2.0 * (volume - V_target)^2
        contacts => 8.0 * (kind != neighbor_kind)
    end
    @after_mcs begin
        doomed ~ ifelse((Pre(doomed) > 0) || ((mcs == 20) && (id <= 2)), 1.0, 0.0)
        V_target ~ ifelse(doomed > 0, 0.0, 25.0)
    end
    @sweep Metropolis(; temperature = 8.0)
end

@named apoptosis = Apoptosis()
op = layout(Tiling((5, 5); region = (16:25, 16:25), kinds = [:cell]), apoptosis)
sol = solve(PottsProblem(apoptosis, op, (0, 100); seed = 1), SequentialCPM(); saveat = 20)
[count(>(0), v) for v in sol[:volume]]
```

Cells 1 and 2 are doomed at MCS 20 and gone soon after. A dead cell has volume 0 and drops out of
energies, folds and plots. Its slot keeps volume 0 until a division or a new cell (`@create`,
`@convert_sites`) reuses it. A daughter in a reused slot starts from the parent's state. So
count deaths when they happen, for example with a `model` variable updated in `@after_mcs`
(see [Tutorial 3](@ref tutorial-growth)), not by counting empty cells in a saved state. `@constraint no_extinction` forbids
the copies that would empty a cell, for models in which cells must not die.
