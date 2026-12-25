# [Lifecycle: division, transition, removal, creation, conversion](@id manual-lifecycle)

These rules change which cells exist, at the end of an MCS:

| Rule | Does |
|:---|:---|
| [`@divide`](#Division:-@divide) | cuts a cell in two |
| [`@transition`](#Transition:-@transition) | changes the kind of a cell |
| [`@remove`](#Removal:-@remove) | takes a cell out of the model |
| [`@create`](#Creation:-@create) (experimental) | makes a cell from the sites of a ball |
| [`@convert_sites`](#Site-conversion:-@convert_sites) (experimental) | moves single sites from one cell to another |

A cell can also [die by shrinking](#Death-by-shrinking), without a rule.

## Division: `@divide`

Here a cell grows with its clock. After 50 MCS it divides across its long axis. The clock restarts in
both daughters, and the mass is shared between them:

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
    @divide cells(cell) Every(5) when = (clock >= 50) && (rand() < 0.5),
        along = minor_axis(), clock => 0.0, mass => Halve()
    @sweep Metropolis(; temperature = 8.0)
end

@named divider = Divider()
op = layout(Tiling((5, 5); region = (16:25, 16:25), kinds = [:cell]), divider)
prob = PottsProblem(divider, op, (0, 200); seed = 1, capacity = 64)
sol = solve(prob, SequentialCPM(); save_everystep = false)
alive = sol[:volume][end] .> 0
(; cells = count(alive), sol.stats.lifecycle.divisions, total_mass = sum(sol[:mass][end][alive]))
```

The total mass stays 4: `Halve()` conserves it.

A division rule reads `@divide cells(k₁, k₂, …) [Every(n)] when = condition, along = plane, x => rule, …`:

| Part | Meaning |
|:---|:---|
| `cells(k…)` | the kinds that divide by this rule (`cells`: every kind) |
| `Every(n)` or `every = n` | check the rule only at MCS where `mcs % n == 0` (default: every MCS) |
| `when` | a condition on the cell: `volume`, cell variables, component variables, `mcs`, `rand()` |
| `along` | a named plane (below); the default is `minor_axis()` |
| `normal` | in place of `along`: a vector perpendicular to the plane (below) |
| `side` | which side the daughter takes (experimental, below) |
| `x => rule` | the state of the daughters (below); without a rule, `x` is copied to both |
| `kind => k` | the daughter's kind, such as `ifelse(rand() < q, stem, progenitor)` (default: the parent's); the parent keeps its kind |

The parent keeps its cell number, and the daughter takes a new one. If several rules fire for one
cell, the first one wins.

### The division plane

The plane goes through the centroid. Name it with `along`, or give its normal. Use one, not both:

| Plane | Cuts |
|:---|:---|
| `along = minor_axis()` | across the long axis (the plane contains the minor axis) |
| `along = major_axis()` | along the long axis (the plane contains the major axis) |
| `along = RandomPlane()` | in a uniformly random direction, drawn for each division |
| `normal = (1.0, 0.0)` | across the x axis |
| `normal = o` | across a cell vector, `@variables o(cell)[1:2]` |
| `normal = centroid() .- c₀`, `normal = (cos(θ), sin(θ))` | across an expression of the cell |
| `normal = rand(((1, 0), (0, 1)))` | across one vector of a set, drawn at random |

Only the direction of a normal counts, so it needs no `normalize`. Sites on the plane stay with the
parent.

`side = RandomSide()`, the default, gives the daughter one side by a fair coin, as in CompuCell3D.
`side = CanonicalSide()` gives it the side that the normal points to. For a named plane, the normal is
the principal axis across it.

### The state of the daughters

| Rule | Sets |
|:---|:---|
| `x => value` | both daughters, from the parent's state |
| `x => Halve()` | half of the parent's `x` in each |
| `x => rand()`, `x => randn(μ, σ; lower_bound = 0.0)` | a separate draw in each |
| `x => ifelse(daughter == 1, 0.0, rand())` | each on its own: `daughter` is 1 for the cell that keeps the number, and 2 for the new cell |

The condition, the plane and `kind =>` read the parent before the division. The `x => …` rules run
after the split, so `volume` in a value is already the new volume.

### [Capacity](@id manual-lifecycle-capacity)

A problem reserves `capacity` cell slots, by default twice the initial cells plus 64. For a long
growth run, pass a larger one. When the slots run out, divisions wait, and a warning gives the capacity
that this MCS needed. That number is exact on the CPU, in a model without a `@remove … sites => ref`
rule. Otherwise it is a lower bound, and the warning says so. Later divisions can need more.

### Clusters

With compartments (see [Energy](@ref manual-energy)), `@divide clusters(k) when = …` divides a whole
cluster. The root, the lowest live member, must be of kind `k` and meet the condition. One plane splits
every member, and the daughters form a new cluster. The plane reads the root's variables, the
cluster's volume and centroid, model and site variables, and parameters. A kind divides either by
`cells(…)` or by `clusters(…)` rules, not both.

## Transition: `@transition`

A transition changes the kind of a cell. The cell keeps its cell number, its sites and its state. Here
young cells mature at random after 20 MCS:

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

The rule reads `@transition cells(k₁, k₂, …) => target [Every(n)] when = condition, x => value, …`:

| Part | Meaning |
|:---|:---|
| `cells(k…) => target` | the kinds that change, and the one kind that they change to |
| `Every(n)` or `every = n` | check the rule only at MCS where `mcs % n == 0` (default: every MCS) |
| `when` | a cell-scope condition, as for `@divide` |
| `x => value` | set the cell variable or component variable `x` at the transition |

In one MCS, each condition reads the state before any rule applies. Then the rules apply in this order:

1. A cell that meets a `@remove` condition is removed, and no other rule applies to it.
2. The first `@transition` whose kinds and condition hold changes the cell's kind. A cell that is
   already of the target kind does not transition.
3. The `@divide` rules apply, selected by the kind before the transition. Both daughters are of the new
   kind and carry the transition's values.

The values of a transition are computed before any of them is written, so `y => x + 1.0, x => 5.0`
reads the old `x`. In a value, `kind` is the new kind. The target is one kind, not the medium (use
`@remove`) and not a kind class. `sol.stats.lifecycle.transitions` counts the transitions of a run.

A component scoped to kinds (`@components cells(k) c = …`) runs only while the cell is of
one of those kinds. While the cell is of another kind, the component's variables keep
their values. When the cell returns, the component continues from those values. A
transition value such as `c.x => 0.0` replaces them.

## Removal: `@remove`

A removal takes a cell out of the model. Its sites become medium. The rule reads
`@remove cells(k…) [Every(n)] when = condition`:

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

By default the sites go to the medium (`sites => medium`). With `sites => ref`, they join the cell that
the reference `ref` names, such as a `CellRef` variable of the removed cell. The receiving cell keeps
its kind. The rule can also add values to its variables, with `x[ref] += value` (or `-=`):

```julia
@variables begin
    core(cell)::CellRef
    V_target(cell) = 25.0
end
@remove cells(viable) when = dying, sites => core, V_target[core] += volume
```

- **No live receiver.** If `ref` is 0, a dead cell or the removed cell itself, the sites go to the
  medium and the updates do not apply.
- **Chains.** If `ref` is also removed in the same MCS, the sites go on to its own destination, over at
  most 16 links. The sites of a cell in a cycle or a longer chain go to the medium, and
  `sol.stats.lifecycle.remove_unresolved` counts these cells.
- **Values** are read from the removed cell before the rules of the MCS. They are added in the order of
  the removed cells' numbers, so the sum is the same in every run.
- **Order.** If the receiving cell divides or transitions in the same MCS, it does so after the sites
  join it.

## Creation: `@create`

`@create` is experimental: it can change in a 0.x release (see [Experimental
API](@ref experimental-api)).

A creation makes a new cell of one kind from the sites of a ball:

```julia
@parameters r0 = 3.0
@variables V_target(cell) = 25.0
@create B when = mcs == 100, at = Sphere((20.0, 20.0), r0), V_target => volume
```

The rule reads `@create k [Every(n)] when = condition, at = Sphere(center, r), frozen = :skip`, followed
by state rules `x => value`.

- **The ball** holds the sites within `r` of `center`, in the coordinates of `position`. It wraps on a
  periodic axis. `Circle` and `HyperSphere` are the same as `Sphere`. `when`, `center` and `r` are
  expressions of the model scope.
- **What it takes.** The new cell takes sites from the medium and from other cells, which lose volume
  and keep their targets. It does not take sites from a cell that divides, transitions or is removed in
  the same MCS. (A cell that only receives the sites of a removed cell can give sites.)
  `sol.stats.lifecycle.create_skipped` counts the sites it had to leave.
- **Frozen sites** keep their owner with `frozen = :skip` (the default). With `frozen = :overwrite`, the
  new cell takes them too, for example to paint a cell over a matrix.
- **State.** Variables start at their defaults for kind `k`. Then the state rules apply. They read the
  new cell with its sites, so `V_target => volume` puts it at rest. `@on_copy` rules do not run.
- **Order.** Creations come after the removals, transitions and divisions of the MCS, in rule order.
- **Counts.** `creations` counts the new cells. `create_empty` counts creations that took no site and
  made no cell. `create_deferred` counts creations that found no free cell number: raise `capacity`.

## Site conversion: `@convert_sites`

`@convert_sites`, `transfer` and `created` are experimental: they can change in a 0.x
release (see [Experimental API](@ref experimental-api)).

A site conversion pass moves single sites from one cell to another, each with a probability. Use it when
part of a cell changes. In `PottsModels.FortunaMigration`, for example, sites of a cytoplasm that touch
the substrate become its lamellipodium. To change the kind of a whole cell, use `@transition`.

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

A pass reads:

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
|:---|:---|
| `name` | the name of the pass, a phase of the MCS (see below) |
| `domain` | `clusters(k…)`: one entity per cluster whose root is of kind `k`; `cells(k…)`: one entity per alive cell of kind `k`; not the medium |
| `from` | the cell that gives sites, a reference such as `sibling(k)` (default: `sibling(k)` of the domain kind, which needs a domain of one kind) |
| `to` | the cell that takes the sites, a reference such as `sibling(k)` |
| `at` | a site condition: only the sites of `from` where it holds are candidates (default: `true`) |
| `p` | the probability that a candidate converts, clamped to [0, 1] (default: 1) |
| `transfer(x, from => to, per_site = a)` | move `a · n` of the cell variable `x` from `from` to `to`, with `n` the number of sites the entity converted |
| `x[to] += e`, `m += e` | add `e` once per converted site, to a cell variable at a reference or to a model variable |

- **What it reads.** `p` and `at` are site expressions. They read the state at the start of the pass:
  references (`sibling`, `members`, `centroid(c, k)`), cell variables at a reference and site variables.
- **The draw** of each site depends only on the seed, the MCS, the site and the pass's name, not on the
  algorithm, the threads or the backend. A `p` that is NaN converts nothing.
- **A missing receiver.** If the entity has no live `to`, its first conversion makes a new cell of that
  kind, with the defaults of its variables. `created` is true for that one conversion.
  `to = sibling(k) | Fresh(k)` says the same in full.
- **Transfers and adds.** `transfer` runs once per entity and pass, and keeps the sum of `x` over `from`
  and `to`. A compound write adds `e` once per converted site. The result does not depend on the order.
- **Side effects.** The trackers of both cells stay exact. No `@on_copy` rule runs. A site variable with
  `clear_on_ownership_change` is reset at a converted site.
- **When it runs.** Each pass is a named phase of the MCS. By default the passes run in declaration order
  right before `lifecycle`. `@schedule` can place a pass by its name, also inside a `repeat`. In an
  `@extend`ed model, a pass replaces the base's pass of the same name.
- **Waiting.** An entity that needs a new cell when no cell number is free converts nothing in that MCS.
  `sol.stats.lifecycle.conversions_deferred` counts these, and a warning suggests a `capacity`.
  `conversions_waited` counts candidates that wait because one round of the pass has a size limit.

## Death by shrinking

A cell also dies when it loses its last site. To model a gradual death, let its target volume fall to
zero:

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

Cells 1 and 2 are doomed at MCS 20 and gone soon after. To forbid this kind of death, add
`@constraint no_extinction`, which refuses the copies that would empty a cell.

!!! note "A dead cell keeps its slot"
    A dead cell has volume 0 and drops out of energies, folds and plots. Its slot stays until a division
    or a new cell reuses it. So count deaths when they happen, with a `model` variable updated in
    `@after_mcs` ([Tutorial 3](@ref tutorial-growth)), not from the empty slots of a saved state.

## Limits

**Division planes**

| Case | What happens |
|:---|:---|
| a vector given to `along` | an error when the model is built, which names `normal` |
| a fold, `integral`, history or reference in the plane | an error: the plane reads the cell's variables, built-ins, parameters, `mcs`, `centroid` and `rand()` |
| a normal of exactly zero | the division is skipped and takes no slot; `stats.lifecycle.zero_normal_skips` counts it, with one warning per solve. The cell can divide later |
| the same for a cluster | the skip counts once, at the root, and no member divides in that MCS |
| a normal with a NaN or ±Inf component | the run stops with a `CorePotts.DivisionNormalError` |
| a daughter without a site, such as from a one-site cell | counted in `empty_daughters` |

A normal is judged in the number type of the problem. With `T = Float32`, `(1e-50, 0.0)` is zero and
skips the division, and `(1e40, 0.0)` is infinite and stops the run.

**Reads at another cell.** A transition value such as `w[partner]` reads the state before the rules of
the MCS. These reads are errors when the model compiles, because the other cell can change them at the
same time:

- a variable that a transition sets;
- a cell reference, such as `partner[partner]`;
- a tracker, such as `volume[partner]` or a contact count.

Copy the value into a variable first (`@after_mcs y_seen ~ y[partner]`), and read that one.

**Not allowed**

| Rule | Not allowed |
|:---|:---|
| `@transition` | `Halve()` |
| `@remove … sites => ref` | a `ref` read at another cell (`core[core]`) or drawn at random; two updates of one variable |
| `@create` | the medium or a kind class as `k`; a state rule for `kind`; two rules for one variable; a model with compartment clusters |
| `@convert_sites` | `rand()` and `randn()`; a pass named like a phase or another pass; a model with an `interfaces` term |
| `from` and `to` of `@convert_sites`, in a model with frozen kinds | anything but `sibling(k)` of a kind that is not frozen |
| `@convert_sites`, a transfer or write | reading a variable that the pass changes |

A model that reads cell-scope `pieces` or `largest_piece` cannot use `sites => ref`, `@create` or
`@convert_sites`.
