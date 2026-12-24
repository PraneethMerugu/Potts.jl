# Authoring surface specification

The user-facing language of the rewritten PottsDynamics. Principles:

1. **Author the Hamiltonian.** Users write `H` as sums over domains; the compiler derives
   ΔH. Named terms (`Volume`, …) are one-line library functions, not special objects.
2. **Coexist with ModelingToolkit.** A Potts model is an `AbstractSystem`; parameters,
   variables, equations, `Pre`, `Differential`, events, `compose`/`extend`, `@named`,
   `mtkcompile`, `remake`, SymbolicIndexingInterface and `EnsembleProblem` behave as in
   MTK. PDEs and ODEs are MTK equations; PottsDynamics only adds lattice operators and scopes.
3. **Dimension-generic and neighborhood-generic.** 1D, 2D and 3D lattices, per-axis
   boundaries and spacing, and neighborhoods of any order, are first class.
4. **Readable names.** Renames from the current packages are listed in §9.

---

## 1. A complete model

```julia
using PottsDynamics

@potts_model Sorting begin
    @structural_parameters begin
        lattice = (72, 72)
    end
    @kinds medium dark light
    @parameters begin
        λ  = 1.0
        V₀ = 40.0
        T  = 10.0
        J[kind, kind] = [0 16 16; 16 2 11; 16 11 14]
    end
    @lattice Lattice(lattice; boundary = Periodic(), neighborhood = Moore(1))
    @energy begin
        cells(dark, light) => λ * (volume - V₀)^2
        contacts           => J[kind, kind′]
    end
    @sweep Metropolis(; temperature = T)     # the paper's 16 attempts/site = 16 MCS
end

@named sys = Sorting()
prob = PottsProblem(sys, [ownership => labels, kind => kinds], (0, 100); seed = 1)
sol  = solve(prob, SequentialCPM())
sol[count(dark)]                    # symbolic indexing (SII)
sol[100][volume]                    # cell quantities at MCS 100
plot(sol, 100)                      # MakiePotts recipe
```

`@potts_model` mirrors `@mtkmodel`: a block of sections that produce a
`PottsSystem <: ModelingToolkitBase.AbstractSystem` that holds a complete MTK `System`
(W-lite LA, v3 §7.1: MTK's `equations`, `unknowns`, `parameters`, `observed` and `sys.x` read the
inner System). Everything the macro does is also available as the plain constructor
(`PottsSystem(; name, kinds, lattice, sweep, energies, equations, …)`); the macro is sugar.

---

## 2. Sections

| Section | Purpose | MTK analogue |
|---|---|---|
| `@structural_parameters` | values baked into generated code (lattice size, orders) | same |
| `@kinds` | cell kinds; the first is the medium (kind 0); `[frozen]` marks obstacles; `name = (kind, …)` declares a kind class (D-135) | — |
| `@parameters` | numeric parameters, incl. kind-indexed arrays `J[kind, kind]` | same |
| `@variables` | state with a **scope** in the signature: `x(site)`, `x(cell)`, `x(model)`, `c(field)`, `e(link)` (a link variable of the model's only relationship) or `e(rel)` (a link variable of `@relationship rel`) | `@variables`, scope is PottsDynamics |
| `@lattice` | `Lattice(dims; boundary, neighborhood, spacing)` | — |
| `@energy` | Hamiltonian terms as `domain => expression` pairs | — |
| `@drive` | non-energetic proposal biases (`copy => expr`) | — |
| `@constraint` | hard proposal constraints | — |
| `@equations` | differential equations (`D(x) ~ …`, `∂t`) for fields, per-cell ODEs, model ODEs | same |
| `@initialization_equations` | conditions on initial cell and model values (`Vt ~ 2volume`, `D(x) ~ 0`), solved per cell before the first MCS (D-170) | `initialization_eqs` |
| `@before_mcs`, `@after_mcs`, `@on_copy` | discrete updates as equations with `Pre` | discrete events |
| `@divide`, `@remove`, `@create`, `@transition` | lifecycle rules | — |
| `@convert_sites` | a site conversion pass: single sites move from one cell to another, each with a probability (D-233) | — |
| `@relationship`, `@link`, `@unlink` | cell–cell links | — |
| `@components` | MTK subsystems (ODE, or discrete-time clocked `Shift` systems such as Boolean networks) coupled to the model | same |
| `@observed` | derived quantities | `observed` |
| `@sweep` | protocol: `Metropolis(; temperature, offset)` (1 MCS = N attempts) | solver options |

**Conditional sections (implemented).** An `if`/`elseif`/`else` whose branches hold section
macros is evaluated when the model is constructed, so a structural parameter can switch
statements on or off:

```julia
@structural_parameters begin connected = false end
…
if connected
    @constraint connectivity(cell; rule = ArcOrPair())
end
```

Declaring sections (`@structural_parameters`, `@kinds`, `@parameters`, `@variables`,
`@extend`) cannot be conditional.

**Kind classes (D-135, implemented).** A line `name = (member, …)` in `@kinds` declares a
named set of kinds; members are declared kinds or earlier classes, flattened in order.
Class lines may sit anywhere among the kinds (block or one-line form) and never shift kind
numbers:

```julia
@kinds begin
    medium; fluid; matrix
    ecm = (fluid, matrix)
    tip; stalk
    endothelial = (tip, stalk)
    mix = (ecm, tip)                  # (fluid, matrix, tip)
end
```

- A class goes wherever a list of kinds does, alone or mixed with kinds: `cells(g)` (energy
  domains, `@divide`, `@components`, population folds `for c in cells(g)`), `clusters(g)`,
  `connectivity(g)`, `Volume(g; …)`, `Surface(g; …)`, `Chemotaxis(…; kinds = g)`,
  `cells(ecm, tip)`.
- On a symbolic kind (`kind`, `kind′`, `kind[new]`, `kind[old]`, `kind[c]`, `kind[n]`),
  `x ∈ g` is `(x == k₁) | … | (x == kₙ)` in member order, and `x ∉ g` its negation: constant
  kind numbers, nothing allocated, so it runs on every backend. A model written with classes
  has the same generated code and fingerprint as the one with the `||` chains spelled out;
  a class no statement reads changes nothing.
- A class is not an index: `J[g, kind′]` and `γ[g]` are errors naming the class, and so is
  `kind == g` / `kind != g` (use `∈`/`∉`). Operating points and layouts (`Tiling`,
  `Scattered`, `Border`, `InsertUntil` `kind`/`into`) take kinds, not classes:
  `layout(l, sys)` rejects a class name.
- Rejected at construction (`ArgumentError`): an empty class, a member listed twice (also
  after flattening), the medium as a member (write `kind[x] == medium || kind[x] ∈ g`), a
  member that is not a kind or an earlier class, a name used by another declaration (D-113:
  "kind class" is a category) or a reserved name.
- Classes are stored on the `PottsSystem` (`kind_classes`, `PottsDynamics.KindClass`; not hashed,
  their effect is in the code). `@extend g = base = Base()` binds a base class like a kind;
  an extension may restate a base class with the same members in the same order and add new
  ones; restating it with other members, or in another order, is an error naming it.

---

## 3. Lattices and neighborhoods

```julia
@lattice Lattice((128, 128, 64);
    boundary     = (Periodic(), Periodic(), Closed()),   # per axis, or one for all
    spacing      = (1.0, 1.0, 2.0),                       # anisotropic voxels
    neighborhood = Moore(2))                              # default neighborhood for `contacts`
```

- Dimension comes from `dims`; all generated code is `N`-generic. 1D, 2D and 3D are
  tested; nothing in the compiler assumes `N == 2`.
- `spacing` scales Cartesian quantities only: positions, `centroid`, `distance` and the
  field domains. `volume`, `surface` and contact pairs count sites and pairs, and
  `per_length` (§12.1) is in lattice units.
- `geometry = Square()` (default, cubic in 3D) or `Hexagonal()` (2D; 7 published
  Morpheus models use it). Neighborhoods are defined per geometry.
  **Hexagonal (implemented).**
  - Sites are axial `(q, r)` on the usual array, placed at `(q + r/2, r·√3/2)`.
  - `Hex(k)` is the hex-distance ball: 6, 18, 36 neighbours. `Moore(k)` and
    `VonNeumann(k)` mean `Hex(k)` on these lattices. `Ball`/`NeighborOrder` use Euclidean
    distance in the embedding.
  - Cartesian quantities: `centroid`, `displacement`, shapes, principal axes, division
    planes and link distances.
  - `Δ` and `∇` use the 6-point stencils: exact for quadratic (`Δ`) and linear (`∇`)
    fields, with zero flux at closed faces.
  - Periodic axes make a rhombic torus. `position` and domain predicates see axial
    coordinates.
  - One spacing.
- `domain = mask` (Bool array or image via TiffImages.jl) or `domain = x -> expr`
  restricts the lattice to an irregular region; the domain edge is a boundary for both
  copies and fields.
- **Neighborhood roles are separate.** `neighborhood` sets the contact and surface
  neighborhoods. The proposal neighborhood defaults to the first shell (`VonNeumann(1)`: 4 in
  2D, 6 in 3D) unless the model sets `@neighborhoods proposal = …`. That becomes the
  problem's proposal; `SequentialCPM(; proposal)` and `CheckerboardCPM(; proposal)`
  override it per solve (D-049 F-1). Widening contact never widens proposals.
- **Neighborhoods** have an order or a radius:
  - `Moore(k)`: Chebyshev distance ≤ k (order 1 = 8 neighbours in 2D, 26 in 3D)
  - `VonNeumann(k)`: Manhattan distance ≤ k
  - `Ball(r)`: Euclidean distance ≤ r, in lattice spacing units
  - `NeighborOrder(k)`: all offsets in the first k distinct distance shells, cumulative
    (CompuCell3D `NeighborOrder`; 2D counts 4, 8, 12, 20, 24, 28; 3D 6, 18, 26, 32, 56, 80)
  - `Stencil([(1,0), (0,1), …])`: explicit offsets
  - `Moore(2; weights = inverse_distance)` weighted neighborhoods for contact energies
  - `include_self = true` adds the zero offset (e.g. Artistoo's Act geometric mean)
- Named neighborhoods can be declared and referenced:
  ```julia
  @neighborhoods begin
      proposal = Moore(1)
      contact  = Moore(2; weights = inverse_distance)
      act      = VonNeumann(1)
  end
  @energy contacts(contact) => weight * J[kind, kind′]
  ```
- Boundaries: `Periodic()`, `Closed()` (no proposals across), `Wall(kind)` (a frozen
  ring of a kind), or a mask array for arbitrary domains.
- The compiler's footprint analysis (INTERNALS §2.4) reads the orders here to set the
  checkerboard stride, so higher-order neighborhoods just work on GPU, at the cost of
  more colours.

---

## 4. Energies (global H)

`@energy` declares terms of `H`. Each term has a **domain**, which fixes what the
expression may refer to:

| Domain | Sum over | Names in scope |
|---|---|---|
| `cells(kinds…)` | every cell of those kinds (kinds or kind classes, flattened) | `volume`, `surface`, `centroid`, `inertia`, `elongation`, `kind`, `id`, `generation`, any `x(cell)`; `x[c]` explicit |
| `sites` | every lattice site | `owner`, `kind`, `position`, any `x(site)`, fields `c` at the site |
| `contacts` / `contacts(neighborhood)` | every **unordered** neighbouring pair `{s, s′}` with `owner[s] ≠ owner[s′]`, counted once (CompuCell3D convention) | `kind`, `kind′`, `owner`, `owner′`, `weight`; any site or field variable as `x` (its value at `s`) and `x′` (at `s′`), read where the term is evaluated (see below); and **cell state of both owners** `y[owner]`, `y[owner′]` (makes the term non-local: its cells join the checkerboard claim set) |
| `links(relationship)` | every link of that relationship | `a`, `b` (cells; reserved: no declaration (kind, kind class, parameter, variable, observed, neighborhood, relationship, component) may be named `a` or `b`, D-075 Q8, D-076), `distance`, that relationship's link variables |
| `interfaces(k₁, k₂; max_neighbors = 16)` | every pair of touching cells `a`, `b` of those kinds (not the medium), once; 2D lattices only (§12.4) | `a`, `b`, `common_surface_area`, `axis_distance(a, interface_centroid)`, `axis_distance(b, interface_centroid)`; the moment descriptors and cell variables of `a` and `b` (`eccentricity[a]`, `α[kind[b]]`, `x[a]`) |
| `clusters(kinds…)` | every compartment cluster whose root cell is of those kinds (§12.7a) | `cluster_volume`, `cluster_surface`, `kind`, `id` |

There is no `model` energy domain (earlier drafts listed one; D-209).

Examples:

```julia
@energy begin
    cells(dark, light) => λ * (volume - V₀)^2
    cells(dark)        => λₛ * (surface - S₀)^2
    cells(tumor)       => -κ * elongation                      # elongation constraint
    contacts           => J[kind, kind′]
    contacts(contact)  => weight * J[kind, kind′]              # weighted, order 2
    sites              => μ * c * (kind == tumor)              # field-coupled site energy
    links(bond)        => k * (distance - ℓ₀)^2                # spring between linked cells
end
```

Site values in contact terms. A contact term may read any site or field variable `x` as
`x` (at `s`) and `x′` (at `s′`). An asymmetric term is averaged with its mirror
(`kind ↔ kind′`, `owner ↔ owner′`, `x ↔ x′`), like every contact term. The value read is the
site's current value. Updates, field equations and on-copy writes change it; the copy itself
does not. A copy changes only the owner of the target, so ΔH covers the contact pairs around
the target. An `@on_copy x[target] ~ …` write, and a variable with
`clear_on_ownership_change`, enter ΔH with their after-copy value at the target (D-045). An
on-copy write at the source, which would change pairs away from the target, is rejected. The
reads at `s′` lie within the contact radius, so they add no reach and no checkerboard claims.
`x′` exists only in contact terms, and only for site and field variables. Reading `m′` for
a cell or model variable, a parameter or any other quantity of the model, declared or
inherited through `@extend`, is an error when the constructor runs ("primes exist only for
site/field variables"); the neighbouring cell's value of a cell variable is `m[owner′]`. A
local named `x′` (a `let`, generator or closure variable) is ordinary Julia and stays
valid. Because `x′` is reserved next to a site or field variable `x`, no quantity may be
named `x′` beside it; every `PottsSystem` is checked for this at construction, whether
built by `@potts_model`, `@extend` or programmatically (D-061).

```julia
@variables cue(site) = 0.0
@energy begin
    contacts        => J[kind, kind′] + β * (kind != kind′) * (cue + cue′) / 2   # cue-gated adhesion
    contacts(outer) => weight * γ * (cue - cue′)^2                               # any contact neighborhood
end
```

Copy-varying reads in energies (D-209). ΔH evaluates a cell term for the copy's two cells
(with their own bare `volume`, `surface`, …, and cell variables, substituted), a link term on
their links, and a contact term on the pairs at the target. So:

- A fold over a neighborhood around a site (`sum(q[n] for n in far(s))`) in a `cells`, `links`
  or `contacts` term may read, in its body and filter, only values no copy changes: site and
  field variables that no `@on_copy` update writes and that are not
  `clear_on_ownership_change` (static fields, or values updated at MCS boundaries),
  parameters, constants, `id`, and `a`, `b` compared with such values. The bare cell
  quantities (`volume`, `y`) and, in a contact term, the pair names `owner`, `owner′`,
  `kind`, `kind′` are fine, as are copy-varying factors outside the fold
  (`volume * sum(q[n] …)`, `distance * count(q[n] == a …)`). The fold's anchor must be
  static (a site number or a static expression, not `owner[40] + 39`).
- σ at an explicit site is refused anywhere in these terms: `owner[i]`, `kind[i]`,
  `x[owner[i]]` (including `volume[owner[i]]`), in a fold or outside one.
- In a cell term, indexed copy-varying cell quantities are refused: `volume[·]`,
  `surface[·]`, the indexed `euler`/`euler_full` and `pieces` family (`pieces`,
  `largest_piece` and their `:full` forms), `kind[id]`, and `y[·]` for a cell variable an
  `@on_copy` update writes; read them bare. `y[id]` of a static or `@after_mcs`-written `y`
  is fine.
- An explicit-site read (`act[40]`) of a site or field variable that an `@on_copy` update
  writes or that is `clear_on_ownership_change` is refused in every domain; a contact
  term's bare `act`, `act′` read the pair and stay allowed.
- Population folds (`for c in cells`, `for s in sites`) are exempt: reads at their bound
  variable (`volume[c]`, `owner[s]`, an on-copy `y[c]`) are exact (D-041).

Each is an `ArgumentError` at `mtkcompile` ("… which a copy changes") naming the statement.
Use a static field or parameter instead, or a `@drive` (§5), which reads ownership at the
copy.

Library one-liners expand into the same pairs and remain available for discoverability:

```julia
Volume(dark, light; target = V₀, strength = λ)       # ≡ cells(dark, light) => λ*(volume-V₀)^2
Surface(dark; target = S₀, strength = λₛ)
Adhesion(J)                                           # ≡ contacts => J[kind, kind′]
Chemotaxis(c; strength = μ)                           # a @drive, see §5
```

**What the compiler does with H** (the "optimize it hard" list, INTERNALS §2.5):

1. For each term, determine which quantities a copy changes (tracker deltas
   `δvolume = ∓1`, `δsurface`, `δcentroid`, site values at the target, contact pairs
   around the target, incident links) and substitute `q → q + δq`.
2. Form `E(after) − E(before)` symbolically and simplify. Polynomial terms collapse
   to closed forms: `λ(V−V₀)²` becomes `λ(±2(V−V₀) + 1)`.
3. Drop terms untouched by the proposal; classify the rest by domain.
4. Fuse all neighborhood loops of the same neighborhood into one loop.
5. Precompute pure kind tables (`J[kind, kind′]`) into constant memory; pure-kind
   contact terms plus integer-volume terms may additionally table Boltzmann factors.
6. CSE across all terms; parameters marked structural become literals.
7. Select trackers: only quantities that appear in some term are maintained.
8. **Self-verification:** because the user wrote `H`, the compiler also generates
   `total_energy(sys)`. Checking `ΔH == H(after) − H(before)` is a test helper, not an
   automatic compiler check: it runs on random flips of the models listed in the
   PottsModels test suite (`selfcheck`) and in the ΔH oracle tests of the acceptance files
   (e.g. P6.0ca's static gathers and controls). A new model or a new energy form gets the check only
   when a test calls it (D-209).
   - **A dead cell leaves `H`** (D-066 item 4, D-083): `total_energy` sums cell terms
     over alive cells (`volume > 0`), cluster terms over roots of clusters with an alive
     member, and link terms over links with both ends alive; free slots add nothing.
   - **Killing copies.** A copy that takes the old owner `o`'s last site pays o's cell
     terms down to the empty state (and its cluster's terms, when no alive member is
     left), while `H(after)` no longer contains them. So the check is
     `ΔH == H(after) − H(before) + E_cell(o, empty) [+ E_cluster(empty)]`; the test
     helpers add this credit with the internal `PottsDynamics._killing_credit(prob, u, prop, a)`.
     Links carry no credit: the killing copy's ΔH removes o's links at their pre-copy
     energy (`link_delta`). A term with `E(empty) = 0` (e.g. `λ·volume²`) needs no credit.

---

## 5. Drives and constraints

```julia
@drive begin
    copy => μ * (c[target] - c[source])                        # chemotaxis
    copy => -(λ_act / max_act) * (geomean_act(source) - geomean_act(target))
end
@constraint begin
    connectivity(endothelial)                # local connectivity preserved
    volume[owner[target]] > 1                # no extinction (default; can be disabled)
end
```

Inside proposal-scoped expressions: `source`, `target` (sites), `owner[·]`, `kind[·]`,
`x[·]` for site state, `volume[owner[source]]` etc. for cell quantities. A drive is
added to ΔH with unit weight; `copy => expr` is the copy-attempt context.

**Connectivity values (implemented, D-051 R0).** Copy-scope integers about the losing cell
(`old`) around the target:
- `local_components`: its pieces in the target's neighbourhood after the copy;
- `ring_arcs`: its arcs on the 2D neighbour ring;
- `ring_cells`: distinct cells on that ring;
- `ring_medium`: medium sites on that ring (out-of-domain sites on a `Closed()` face are not
  medium; a `Periodic()` ring wraps).

Connectivity rules are then ordinary statements:

| Rule | Statement |
|---|---|
| Hard (CC3D, Morpheus) | `@constraint connectivity(k)`, i.e. `local_components == 1` for losers of kind `k` (D-074: zero pieces, the last site or an isolated fragment, is rejected too, so such a cell cannot die by copies) |
| Ring rule (TST `ConnectivityPreservedP`, Merks) | `connectivity(k; rule = ArcOrPair())`, i.e. `ring_arcs <= 1 \|\| (ring_cells == 2 && ring_medium == 0)` (one arc, or exactly two cells and no medium on the ring, D-099; zero arcs pass; D-074 covers the local rule only) |
| Soft penalty (Artistoo, CC3D strength, Merks E₀ under Metropolis) | `@drive copy => λ * (local_components > 1)` |

An unknown `rule` is an error.

**Chemotaxis family.** `Chemotaxis(c; strength, response, kinds, when)`:
- `response`: `identity`, `saturating(s)` = `c/(s + c)`, `saturating_linear(s)` =
  `c/(s c + 1)`, or any function;
- `when`: the copy condition, default `new != 0` (the gaining cell is a cell, so
  retractions get 0; D-075). `when = true` means every copy, retractions included; any
  other condition selects exactly its copies, e.g. `old == 0` for extensions only.
- `kinds`: additionally requires `kind[new] ∈ kinds`, so with `kinds` given retractions
  stay 0 whatever `when` says.

**Neighbourhood memory (Act family).** Write the mean as a fold:
`geomean(x[n] for n in Moore(1; include_self = true)(s) if owner[n] == owner[s])`. `mean`
and `log1p_geomean` give the other variants. CorePotts has `neighborhood_mean(x, σ, ctx,
site, owner; relation, fold)` for hand-written models.

---

## 6. State, dynamics and randomness

```julia
@variables begin
    act(site)   = 0.0, [clear_on_ownership_change = true]
    clock(cell) = 0.0
    total(model)
end

@on_copy   act[target] ~ max_act                       # after an accepted copy
@after_mcs act ~ max(Pre(act) - 1, 0)                  # synchronous, every MCS
@after_mcs Every(10) total ~ sum(act)                  # cadence
@before_mcs clock ~ Pre(clock) + rand(Normal(1, 0.1))  # addressed randomness
```

- Updates are equations; the left side is the variable at the new MCS, `Pre(x)` the
  previous value, `lag(x, k)` k steps back (histories are inferred).
  **Implemented:**
  - `lag(x, k)` is the value at the end of the MCS `k` before the current one, i.e. at
    the MCS boundary after the lifecycle. `lag(x, 1)` differs from `Pre(x)` when `x`
    changed earlier in the same MCS.
  - It works for site, field and model quantities, anywhere the MCS clock is available:
    updates, equations, division conditions and rules, and link rules.
  - Each lagged variable gets one ring buffer, as deep as its largest `k`. The rings
    start as the initial value and take the value at the MCS boundary (CorePotts
    `end_mcs` phases). A value changed after that, by a callback or a setter, reaches the
    ring at the next boundary.
  - Lags of cell variables are rejected, because rings would not follow capacity growth
    and division. Chain `Pre` instead.
  - Lags are also rejected in energies and `@observed`.
- **Compound assignments (implemented).** `x += e` is `x ~ Pre(x) + e` (also `-=`, `*=`,
  `/=`), including indexed on-copy targets (`hits[target] += 1`) and vectors. Every
  compound write of one target in a block folds into one update that reads the same
  previous value: `x += a; x -= b` gives `x ~ Pre(x) + a - b`.
- **One writer per target (implemented).** A target written twice in the same phase and
  cadence is an error that suggests `+=`. In `extend`, an extension's update of a target
  replaces the base's, and its equation or observed quantity of the same name replaces the
  base's. Structural replacement is therefore explicit: redeclare the target.
- **Cell writes at a copy on `CheckerboardCPM` (implemented, D-271, D-391).** Copies in
  flight at the same time can write one cell. The rule is per cell column (#236, rulings of
  2026-12-09 and 2026-12-10). A write is a sum when its right side is a `+` call with the
  written cell's own value, `x[idx]` with the left side's index, as one bare term that no
  other term reads through the same index: `n[new] += e`, `n[new] -= e`,
  `n[new] ~ n[new] + e`, `n[new] ~ n[new] - e` (Symbolics stores `a - e` as `a + (-1)e`).
  - If a write of the column is a sum, every write of the column that reads the written
    cell adds its change atomically (`CorePotts.oncopy_cell!`), each from one load of the
    cell (#229). A write that is not a sum, such as the dilution `c[old] *= f` beside the
    transfer `c[new] += c[old] / volume[old]`, then adds `v - pre`: exact for "update,
    then add", with an error of order `(Δ/p)²` between two such updates (two `*= f` from
    `p0` give `p0(2f - 1)` for `p0 f²`).
  - If no write of the column is a sum, every write is a plain store of one aligned
    scalar: `*=`, `/=`, `max`, `min`, `ifelse`, `e - n[new]`, `2n[new] + e`. When two
    copies write one cell, the last writer's value stays, never a mix of the two, and the
    other copy's update is lost.
  - A write that does not read the written cell (`n[new] ~ e`, `n[new] ~ n[old]`) and
    every write of a `CellRef` are plain stores, in every column. In a column with a sum,
    such a store can erase a concurrent add.
  - A read of the same cell through another index (a `CellRef`, a cluster root) is not
    detected as a self-read.

  Before #208 any read of the column, at any row, took the additive path, and a reference
  could end as a cell id that no copy wrote; before #236 every numeric self-read did, so
  two `*= 2` copies from `p0` could leave `3p0`.
- **Neighbor writes at a copy (implemented, D-051 Q7).** An `@on_copy` line can write a site
  or field variable at the sites of a neighborhood around the target:
  ```julia
  @on_copy begin
      (O2[n] += O2[target] / max(nfree, 1) for n in Moore(1)(target) if owner[n] == 0)
      O2[target] ~ ifelse(nfree > 0, 0, O2[target])
  end
  ```
  - The form is a parenthesized generator over one neighborhood at `target`, with an optional
    `if` filter. The body is `x[n] ~ e` or a compound write (`x[n] += e`, read as
    `x[n] ~ Pre(x[n]) + e`).
  - The commit computes every value from the state before its writes. So a neighbor
    write reads a neighbor-written variable only at the target, or its own variable at
    its own site `n`. A read elsewhere, such as a fold of `x` around `n`, is an error.
  - A variable has one neighbor write. Besides that write it may be written only at the
    target (`x[target] ~ …`), not at the source.
  - Only site and field variables can be written: not cell or model variables, and not
    `lattice_level` fields. The neighborhood must not include the target (`include_self`).
  - No energy may read a neighbor-written variable, because ΔH does not apply the write.
  - `SequentialCPM` runs neighbor writes exactly. The neighborhood's radius is the
    footprint's write distance, and a written site also counts as read, so
    `CheckerboardCPM` spaces its active sub-regions by the read plus the write distance:
    no two work items read or write each other's sites (exact per copy,
    `CorePotts.Footprint`). A minimal multi-seed case passes D-332 tier 2.
- Neighborhood expressions are generator comprehensions over a neighborhood, in any scope:
  ```julia
  geomean_act(s) = geomean(act[n] for n in Moore(1)(s) if owner[n] == owner[s])
  ```
  `sum`, `prod`, `mean`, `var`, `geomean`, `minimum`, `maximum`, `argmax`, `only`,
  `count`, `any`, `all` are recognized and lowered to unrolled loops with the right fold;
  `if` filters become masks. Inline comprehensions work everywhere an expression does,
  including division conditions and rules, `@link`/`@unlink` conditions, `links(name) =>`
  energies, the index of an `@on_copy` update and `@observed` quantities (D-132).
- **Picking folds and the variance (implemented).** `argmax`, `only` and `var` fold over a
  neighborhood, over `cells(k…)`, `members(cluster)` and `sites`, as the other folds do:
  - `argmax(x for c in cells(k))` and Julia's `argmax(c -> x[c], cells(k))` give the
    element with the largest value: a cell (a reference, so `cx[argmax(…)]` reads 0 for
    none), or a site over a neighborhood or `sites`. This differs from Julia's generator form,
    which gives a position. So `argmax`/`only` over a plain Julia generator in a model is
    an `ArgumentError`; `argmax(f, v)` and `only(v)` on a collection stay Julia's. Ties go
    to the first element: the lowest cell id or site index, or the first offset of the
    neighborhood. The order is `isless`, as in Julia, so NaN is the largest value.
  - `only(cells(k))` is the one cell of kind `k`, and `only(n for n in R(s) if …)` the one
    site. `only(x[n] for … if …)` is the body's value at the one element. A body that is a
    cell (`only(owner[n] for n in …)`) gives a reference.
  - With no element or several (`only`), or no element (`argmax`), the fold reads 0 (a
    site fold reads its anchor site, or site 1 over `sites`, so that indexing stays in
    bounds). It sets the bit `CorePotts.STATUS_FOLD_SIZE` of the model's status word, and
    the run ends with `ReturnCode.Failure` at the next host read point. Kernels never
    throw.
  - `var(x for …)` is `Statistics.var`: the sample variance, or the population variance
    with `corrected = false`. It is NaN for fewer than two values, or for no value with
    `corrected = false`.
    It uses Welford's one-pass update, which is stable in `Float32`. Any other keyword on
    a fold over a neighborhood or a population is an `ArgumentError` when the model is built.
- `rand(dist)` inside any expression is an addressed draw: reproducible, backend
  independent, keyed to the site/cell/MCS it belongs to.
- **After-MCS order (D-130; INTERNALS §1.6).** After the copy sweep, every MCS runs, in
  this order: the after-MCS updates (`@after_mcs`), the field steps, the cell ODEs, the
  model ODEs, the discrete ticks (discrete `@components`), and the link rules
  (`@link`/`@unlink`); then the lifecycle (division, removal, …) and the MCS boundary
  (integrals refreshed, `lag(x, k)` rings pushed). Each stage sees what the earlier ones
  wrote in the same MCS (the ODEs see the updated values, the ticks the stepped unknowns).
- **Reserved suffixes (D-130).** Names ending in `__ode`, `__tick` or `__next` are PottsDynamics'
  internal state slots: any declared name with one is an `ArgumentError` naming the
  quantity and the suffix, at build or `mtkcompile`: variables and parameters (scalar or
  vector, `@variables v(cell)[1:2]`), `@observed` names, and a component's unknowns,
  parameters, discrete nodes and observed names (`comp₊w__ode`). A suffix elsewhere in the
  name (`v__oder`, `ode__d`) is accepted.

### Differential equations, in MTK syntax

**Solvers are problem keywords (D-075, P6.0c; implemented).** The model states the
equations; the problem states how each field and ODE is integrated. The solvers are
compiled into the phase code when the problem is built (MethodOfLines' `discretize`
placement), so a different scheme is a different problem. They are not `@sweep` keywords
(`@sweep` with `field_solver` or `ode_solver` is an error naming the keyword) and not
algorithm fields.

```julia
prob = PottsProblem(sys, op, (0, 500);
    field_solver = ExplicitEuler(substeps = 15, lower_bound = 0.0),   # required when the model has a field
    ode_solver = ExplicitEuler(),                                # the default: one step per MCS (D-038)
    solvers = [V => Adaptive(Rodas5P(); reltol = 1e-8)])         # per variable, keyed symbolically
prob2 = remake(prob; field_solver = ExplicitEuler(substeps = 30, lower_bound = 0.0))
```

- `field_solver = ExplicitEuler(; substeps, lower_bound)` has **no default**: a model with an
  integrated field (`D(c) ~ …`) needs it, even when `solvers` names every field, and a
  model without one rejects it. `substeps = nothing` takes the stable count from the
  diffusion coefficient; an explicit `n` is a minimum. `lower_bound` clips after every substep. A
  published model's docstring gives its value (Merks: `ExplicitEuler(substeps = 15,
  lower_bound = 0.0)`, the paper's schedule).
- `ode_solver` integrates every cell and model ODE (`D(x) ~ …`, components):
  `ExplicitEuler(; substeps)`, `RK4(; substeps)` or `Adaptive(alg; kwargs...)`. It has a
  default, so a model without ODEs accepts it silently (it changes nothing, fingerprint
  included), unlike `field_solver`. For an ODE, `ExplicitEuler()` is one step per MCS,
  the same as `ExplicitEuler(substeps = 1)`.
- `solvers = [x => solver, …]` overrides `ode_solver` (or, with an `ExplicitEuler`,
  `field_solver`) for the integrated variables it names: by the Potts variable, its name
  (`:x`), a component variable (`grn.x` or `Symbol("grn₊x")`), or a component system
  (`grn`: all its integrated unknowns). A key that is a parameter, a variable without an
  equation, or named twice is an error.
- **Jacobi across solvers.** The ODEs of one solver (equal specifications, by their
  canonical string) step together in one phase. When a scope has several such groups,
  each writes scratch slots `x__ode` and one publish per scope copies them back after the
  last group, so every rate's reads of its own cell's (or the model's) unknowns see the
  state at the start of the step, whatever the solvers or the equation order.
- **Jacobi across cells (P6.0n).** A cell ODE may read other cells' ODE unknowns: `y[j]`
  (`y[3 - id]`, `y[owner[n]]` in a gather) or a population fold over cells that stays in
  the ODE kernel because it reads `time` (folds without `time` are computed once before
  the ODEs). Every such read sees the other cell's state at the start of the MCS, held over
  the whole step (all stages and substeps), under both algorithms, on the GPU, whatever
  the cell labels: the cell ODEs then write scratch `x__ode` even with one solver group.
  Only a bare `y` and a literal `y[id]` outside folds are the cell's own unknown, which
  advances through the stages and substeps as usual; so does any index expression
  (`w[ifelse(y > 0.5, id, j)]` follows the stepped `y`). Every other indexed or fold read
  sees the start-of-step value, even when it lands on the cell itself: a gather's
  `y[owner[n]]` with `owner[n] == id`, `y[max(id, 1)]`, or the cell's own term of a fold
  left in the kernel. A cell scope with one group and no such reads writes its variables
  directly (no scratch; the code of such a model is unchanged). Cell ODEs run before model ODEs, which see the cells' new
  values (D-077 N3, unchanged).
- `remake(prob; field_solver | ode_solver | solvers = …)` rebuilds the code through the
  same codegen point and keeps `u0` (re-laid out for the scratch slots, values kept), `p`,
  the seed and the solver keywords it does not name. `remake(prob; p | u0 | seed)` never
  regenerates (`f` is the same object). Cost: a new specification on Merks 100² takes
  about 0.3 s of code generation plus 0.4 s of compilation at the first solve; an
  identical one reuses the compiled functions (a few ms). A first `Adaptive` algorithm also
  compiles OrdinaryDiffEq (seconds).
- The D-016 fingerprint hashes a canonical string of the resolved per-variable solvers
  (`Adaptive`'s algorithm by fully qualified type and fields, closures' captures
  included, and its sorted keywords; the `ExplicitEuler`/`RK4` fields), so a checkpoint
  loads only into an equally discretised problem; equal specifications built from fresh
  objects match. The algorithm's type and fields belong to the solver package, so the
  fingerprint can change with its version (as it does with Julia's).
- **Depth cap and session-bound closures (D-130).** The canonical string prints values at
  most 8 levels deep; a deeper or cyclic value in an `Adaptive` algorithm or keyword is an
  `ArgumentError` naming `Adaptive` (and the keyword) from `PottsProblem` and `remake`,
  never a truncation (which grouped different solvers together). A closure or anonymous
  function (`isoutofdomain = (u, p, t) -> …`, `Rodas5P(step_limiter! = …)`) is accepted:
  its canonical string holds a compiler-generated name (`var"#…"`), so the fingerprint
  also hashes a token drawn when PottsDynamics loads. Within a session the same closure, or one
  of the same type and captures, fingerprints alike and its checkpoints load; across
  sessions the fingerprint always differs, so its checkpoints are session-bound. Named
  functions, callable structs and stable wrappers (`Returns(false)`) load across sessions;
  use one of them to resume in a new session. The token enters only the fingerprint hash,
  never the canonical string or the solver grouping. `tools/fingerprint_compare.jl A B`
  compares the published systems' and ODE fixtures' fingerprints between two checkouts
  (the D-078 merge check).

**Adaptive and stiff solvers (implemented).**
`ode_solver = Adaptive(Rodas5P(); reltol = 1e-8)` (or a `solvers` entry) integrates cell
and model ODEs on the host with any SciML ODE algorithm. The user loads OrdinaryDiffEq;
PottsDynamics depends only on SciMLBase. An equation with `rand()` cannot be integrated
adaptively (the solver re-evaluates the rate at trial steps). The integrator's parameter
tuple is set to the current cell and MCS before each `reinit!` (P6.0c; before, the
initial-step guess evaluated the rate with the previous cell's tuple, a stale host
snapshot on a device), so adaptive trajectories changed within tolerance.
- One integrator is created on first use and re-initialized per cell and per MCS
  (`reinit!`, set `p`, `solve!` to `t + mcs_duration`).
- On a device, each MCS copies to the host only what the solve uses: the unknowns, the
  state leaves the rates read (found in the generated code) and, for cell ODEs, `volume`;
  only the results go back (D-092). The domain mask is copied once per run (it never
  changes); parameters are isbits and need no copy. A rate that uses the state in a way
  the scan does not follow copies the whole state, as before.
- The fixed-step `ExplicitEuler`/`RK4` stay the GPU-resident default.

**Model scope (implemented).**
- `D(x) ~ rhs` on a model variable advances with the problem's `ode_solver`, in a
  single-work-item kernel. The right side may use population folds, `mcs` and `time`.
- `@components model name = sys` instantiates an MTK system once for the whole model.
  Its unknowns are model variables and its parameters are model parameters, which can be
  coupled to model-scope expressions:
  `@equations pk.dose ~ count(true for c in cells)`.

```julia
@equations begin
    D(g) ~ r * g * (1 - g / K)                                # per-cell ODE (g(cell))
    D(h) ~ -h                                                 # model ODE (h(model))
end
@sweep Metropolis(; temperature = T, mcs_duration = 1.0u"min")
# …
prob = PottsProblem(sys, op, tspan; field_solver = ExplicitEuler(substeps = 4),
    ode_solver = Adaptive(Tsit5()))
```

The variable's scope decides what the equation is: a cell variable becomes a batched
per-cell ODE, a model variable a scalar ODE. `D = Differential(t)` and `t` are MTK's. A
field is not written here: its PDE is a PDESystem (`using PottsDynamics.Fields`), coupled into the
model with `@fields` (§12.5). A field line in `@equations` is refused with that route
(D-320). `MethodOfLines` remains available for PDEs that should not use the built-in
stencils.

---

## 7. Lifecycle and relationships

```julia
@divide  cells(tumor)  when = volume >= 2V₀,
                        along = minor_axis(),            # or RandomPlane(), or normal = (0,0,1)
                        clock => 0.0, act => Halve()      # state rules for daughters
@remove  cells(tumor)  when = volume == 0
@create  medium        when = rand(Bernoulli(p_seed)), kind = tumor, at = RandomSite()
@transition cells(follower) => leader  when = distance_to(front) < 2

@relationship bond(cell, cell)  distance = centroid_distance, capacity = 6
@link   bond  when = new_contact(a, b) && kind[a] == leader
@unlink bond  when = distance > ℓ_max
```

Rules are evaluated at the MCS boundary; conflicts resolve deterministically (stable
priority).

**Cadence (P6.0f).** Each rule has its own `Every(n)`, written after the domain
(`@divide cells(ka) Every(2) when = …`) or as `every = n`
(`@link tether when = …, every = 10`); a rule gets one cadence, and the default is `Every(1)`.
A rule is checked at the MCS where `mcs % n == 0`, with MCS numbered from 0 as for updates.
So `Every(2)` and `Every(3)` rules in one model fire at MCS 0, 2, 4, … and at MCS 0, 3, 6, ….
The programmatic form is `PottsDynamics.divide(domain, PottsDynamics.Every(n); when = …)`. A model whose
rules all share one cadence pays nothing per MCS for it; the lifecycle pass is skipped
outright on the other MCS. Under `@extend`, division rules accumulate. An extension's rule
for kinds the base already divides at another cadence adds to the base's rule and does not
replace it: both rules apply, each at its own cadence (on an MCS where both are checked,
only the first match fires; see below), and a warning names the two.

**Several rules for one cell.** Rules are tried in model order (a base's before an
extension's), and the first rule whose cadence, kinds and `when` all hold for a cell wins:
it divides the cell, and only its daughter state rules run. A rule that was not checked, or
did not fire, never writes the daughters' state, even when it names the same kind.

Daughter state rules: `Halve()` (conservative), `Copy()`, `Reset(v)`,
`Redraw(dist)`; the default is `Copy()`.

**Transitions and removals (implemented).** `@transition cells(k…) => target [Every(n)]
when = cond, x => value, …` changes a cell's kind; the cell keeps its number, sites and
state. `@remove cells(k…) [Every(n)] when = cond` removes a cell, gives its sites to the
medium and zeroes its trackers (`sites => medium` states the default; `sites => ref`
gives them to a cell, such as the neighbor of longest interface,
`argmax(common_surface_area(id, n) for n in neighbors(id))`, #172). Both lower onto the
core events (`EVENT_TRANSITION`,
`EVENT_REMOVE`). For models built without the macro, the public functions
`PottsDynamics.transition(cells(k) => t; when, every)`, `PottsDynamics.remove(cells(k); when, every)` and
`PottsDynamics.divide(cells(k); when, along | normal, every)` make the rules; the target `t` is a
kind number or a kind name (`:b`), resolved when the model compiles. A rule without `when` is
an `ArgumentError`.
- Order per cell: a matching `@remove` wins; then the first matching `@transition` (none
  when the cell already has the target kind); then the `@divide` rules, matched on the
  kind before the transition. A dividing cell transitions first, so both daughters get the
  new kind and the transition's values.
- Conditions read the state before any rule of the MCS. A transition computes every value
  before it writes; `kind` in a value is the new kind. At another cell, a value reads the
  pre-round state: the kind, and the variables that no transition sets (also those that
  only a division sets; the new kinds and the division rules are written in a later
  launch). These reads at another cell are a `PottsCompileError`, because other cells
  apply their rules at the same time, in no fixed order: a variable that a transition
  sets, a cell reference (the planner resets references to removed cells in the same
  launch), and a tracker, contact count or other built-in quantity (the walk updates them
  as it applies the removals and divisions).
- The target is one kind: the medium (use `@remove`) and kind classes are refused, as are
  `Halve()`, `kind => …` and non-cell targets in the values. Transitions cannot be
  combined with `@divide clusters(…)` rules (cluster members take their root's rule).
- Kind-scoped components rest outside their kinds: their columns keep their values and
  are not integrated, and they resume from them on return unless the transition sets them
  (`c.x => 0.0`).
- A Bernoulli draw (`rand(Bernoulli(p))`) is planned; write `rand() < p` today.

**Frozen kinds follow the lifecycle (P6.0d, D-081).** The sites of cells of `[frozen]`
kinds never change owner. The mask is recomputed after every MCS that had a lifecycle
event (transition, division, removal), so a cell that becomes frozen stops moving from the
next sweep, a released cell moves, and a removed frozen cell's sites become mobile. It is
built on the integrator's backend by one kernel (a site is frozen when its owner's kind is
frozen or it lies outside the domain); MCS without events, and models without a frozen
kind (a domain alone included), pay nothing. On a device the whole lifecycle, the refresh
included, runs on the device with no synchronization (D-089): the mask is current for the
next sweep at once, and its counts stay on the device until the next host read.
`stats.refreshes` counts the recomputations.

`stats.attempts` is the sum over MCS of the number of mobile sites at that MCS's sweep,
which may reach zero mid-run (the MCS then makes no attempt). On the CPU it is exact after
every `step!`. On a device it, `stats.lifecycle` and `stats.refreshes` are exact at the
host read points: a save, `current_state(integrator)`, `checkpoint`, the end of
`solve!`, and after `refresh_frozen!`/`reinit!`. Between those they may lag (the device
counts are folded in at the next read point, exactly).

State written outside the lifecycle:
- `setu`/`set_state!` on `kind` refreshes the mask itself.
- A `DiscreteCallback` that writes `integrator.state.cell.kind` directly must call
  `refresh_frozen!(integrator)` or SciML's `derivative_discontinuity!(integrator, true)`; otherwise the
  change reaches the mask at the next lifecycle event.
- `reinit!` recomputes the mask and accepts a state with a different number of frozen
  sites.
- `frozen_sites(prob, u)` is the mask of a saved state (MakiePotts draws each frame's
  obstacles from it).

```julia
freeze = DiscreteCallback((u, t, integ) -> t == 100,
    integ -> (integ.state.cell.kind[3] = 2; derivative_discontinuity!(integ, true)))   # kind 2 is `wall[frozen]`
```

### Relationships

A model declares any number of named relationships (P6.0b). Each has its own link store,
capacity, link variables, `links(name)` terms, `@link`/`@unlink` rules and claim set:

```julia
@variables begin
    rest(bond) = 12.0            # a link variable of `bond`
    len(tether) = 18.0           # … of `tether`
end
@relationship bond(cell, cell)   capacity = 1
@relationship tether(cell, cell) capacity = 2
@energy begin
    links(bond)   => k₁ * (distance - rest)^2
    links(tether) => k₂ * (distance - len)^2
end
@link   tether when = new_contact(a, b) && kind[a] == follower, every = 10
@unlink bond   when = distance > 30.0
```

- **Link variables name their relationship as their scope**: `rest(bond)`. With exactly
  one relationship `rest(link)` still means that one; with several it is an error
  ("ambiguous"), as is a scope that is neither a scope nor a relationship. A link term or
  link rule reads only its own relationship's link variables (another relationship's
  payload has no slot for its links).
- **Re-declared link variables keep their relationship** (D-127). An extension that
  re-declares an inherited link variable to change its default (`@variables rest(link) =
  9.0` over a base's `rest(bond)`) changes only the default: an unscoped `x(link)` takes
  the inherited relationship, whatever relationships the extension declares (none, one or
  several). A new unscoped link variable follows the rule above. Re-declaring it scoped to
  another relationship (`rest(tether)`) is an `ArgumentError` when the extension is built
  (`@extend` or `extend`), naming the variable and both relationships: a payload column
  belongs to one relationship. So is re-declaring it in another scope (`rest(cell)`), or a
  base's other variable as a link variable, and two `@extend` bases declaring one link
  variable on different relationships. A body built on its own binds its `rest(link)` to
  its only relationship, but a functional `extend(body, base)` over a base declaring `rest`
  re-binds it to the base's relationship, as `@extend` would.
- **Initial links** are given per name in the operating point:
  `PottsProblem(sys, [ownership => σ, :bond => [(1, 2)], :tether => [(2, 3)]], tspan)`. An
  link variable's operating-point value (`:rest => 9.0`, one number, or a parameter
  expression evaluated at construction: a later `remake` of parameters does not re-seed
  it) is its initial value
  on every initial link of its relationship, both ends, converted to `T`, at construction
  and in `remake(prob; u0 = op)` (D-127); anything but a number is an `ArgumentError`
  naming the variable. Without it, initial links start at the declared default. A link
  made by `@link` starts at the declared default (compiled into the rule); the operating
  point is state and never changes the fingerprint.
- **Storage.** Relationship `r` keeps its adjacency in the cell column `links__r`
  (`maxdeg × capacity`, 0 = empty slot; `CorePotts.adjacency_name(r)`), and each link
  variable `x` its payload in `link_x` (link variable names are unique per model, so a
  payload column belongs to one relationship). The columns are flat cell quantities, so
  capacity growth, division, checkpoints, device transfer and host phases treat them like
  any other. Generated code works on a *link store view*, a NamedTuple
  `(; links = st.cell.links__r, link_x = st.cell.link_x)` of the state's arrays: it costs
  nothing and is valid in kernels. Query links with `CorePotts.link_store(u.cell, :r)`,
  e.g. `CorePotts.linked(CorePotts.link_store(u.cell, :bond), 1, 2)`.
- **Checkerboard claims.** A copy's ΔH reads the centroids of the link partners of `old`
  and `new` in every relationship, so all of them are claimed; a claim set missing one
  relationship would let a concurrent copy move a partner whose centroid this copy read.
  Partners are *shared read claims* (`CPMFunction(…; reads)`): copies that only read a cell
  may commit together, a copy that writes it excludes them. Exclusive partner claims would
  also be exact, but they serialise a whole linked chain (a cell linked by two
  relationships ties both chains together).
- **Lifecycle.** Removed cells lose their links, daughters start unlinked, in every
  relationship.
- **Host phases.** `@link`/`@unlink` rules run on the host as `CorePotts.HostPhase`s whose
  `reads`/`writes` PottsDynamics fills in (D-092). On a device, each time the phase runs it copies
  down σ (for `@link`), the cell columns the rule reads (centroid trackers, `volume`, the
  cell variables in `when`) and the relationship's adjacency and payload columns, and copies
  only the latter back. The domain mask comes down once per run (it never changes). A `when`
  that reads a model, site or history value makes the phase copy the whole state down
  (those leaves are not declarable yet).
- A hand-written `HostPhase(f!; every, reads, writes)` declares the same way (`:σ` or cell
  column names; `nothing`, the default, copies the whole state down and every cell column
  back). `reads` columns are read-only: writing a `reads`-only or undeclared leaf is
  undefined (on the host the change persists, on a device it is dropped). The body gets the
  live `p`.

---

## 8. Composition, coupling, problems

```julia
@named growth = GrowthODE()                      # any MTK ODESystem
@potts_model Invasion begin
    @components growth = growth
    @equations  V₀[cell] ~ growth.V_target       # couple by equation
    ...
end

@named tumor  = Invasion(; lattice = (300, 300))
sys = compose(tumor, extend(...))                # MTK composition, namespacing
csys = mtkcompile(sys)

prob = PottsProblem(csys, [ownership => labels, kind => kinds, act => 0.0, λ => 1.0],
                    (0, 500); seed = 7)
sol  = solve(prob, CheckerboardCPM(); backend = MetalBackend(), saveat = 0:10:500)

remake(prob; p = [λ => 2.0])                     # zero recompilation
EnsembleProblem(prob; trajectories = 32)         # seeds vary; one compiled model
checkpoint(integrator); init(prob, alg; checkpoint = ck)
```

Operating points, `remake`, `getu`/`setp`, `observed`, ensembles and callbacks are
MTK/SciMLBase semantics unchanged. Declared variables are SII variables: `integ[:px] = v`
and `setu` write into the live (device) state, while built-ins are read-only. `integ.ps[:λ] = v` takes
effect from the next MCS without recompiling; a problem's parameters change with `remake`.

**Extending models (implemented).** `@extend λ, dark = base = Sorting()` works like
MTK's `@extend`:
- It builds the base model (keywords override its parameters).
- It binds the listed names: parameters, variables, kinds, neighborhoods.
- It merges the base into the model being defined. Terms accumulate base first, and
  same-named parameters and variables are redeclared by the extension.
- An extension that declares no `@lattice`, `@sweep` or `@kinds` inherits the base's.
- The base's kinds must come first in the extension's `@kinds`, which may add more (for
  example `wall[frozen]`).

`extend(sys, base)` is the functional form. Quantities can also be read by name:
`sol[:volume]`, `sol[:c]`, `sol[:my_observed]`.

---

**Units (implemented).** Declare units with MTK metadata:
`λ = 1.0, [unit = u"J"]`, `J[kind, kind] = …, [unit = u"J"]`, `c(field) = 0.0, [unit = u"mol"]`.
With DynamicQuantities loaded (`PottsDynamicQuantitiesExt`, on MTK's unit inference),
`mtkcompile` checks the model:
- Every term of H (energies, drives, the temperature) has one unit.
- Each update's right side has its variable's unit, and each division rule matches its
  variable.
- Conditions and constraints are dimensionless.
- Equations and observed quantities are internally consistent. Equation rates are not
  compared with a time unit, because the MCS clock carries none.

Built-ins are unitless (lattice units). Folds keep the body's unit, except `count`, `any`
and `all`. Without units, or without DynamicQuantities, the check is skipped.

## 9. Renames for readability

| Old | New |
|---|---|
| `CheckerboardSweepCPM` | `CheckerboardCPM` |
| `CPUBackend()`, `MetalBackend()` wrappers | `CPU()`, `MetalBackend()` from KernelAbstractions/Metal |
| `PottsInitialState(ownership = LabelledCells(labels; cells, medium))` | `ownership => labels, kind => kinds` in the operating point |
| `Protocol(Sweep(; temperature, attempts = AttemptsPerSite(16)))` | `@sweep Metropolis(; temperature)`; 1 MCS = N attempts, so a paper's "16 attempts per site" is 16 MCS |
| `ContactEnergy([(a ↔ b) => J, …])` | `contacts => J[kind, kind′]` with a kind-indexed parameter |
| `HamiltonianTerm(:name; domain, anchor, expression)` | `@energy domain => expression` |
| `ProposalDrive(:name, expr; drive_scale)` | `@drive copy => expr` |
| `ProposalConstraint`, `LocalConnectivity(kind)` | `@constraint`, `connectivity(kind)` |
| `SiteState`, `CellState`, `FieldState`, `ModelState`, `HistoryState` | `@variables x(site)`, `x(cell)`, `c(field)`, `x(model)`, `lag(x, k)` |
| `Synchronous(:name, Assign(x, e); phase = AfterMCS())` | `@after_mcs x ~ e` |
| `AcceptedCopy(:name, Assign(x, e); when)` | `@on_copy x[target] ~ e` (optionally `when = …`) |
| `LifecycleProcess(Divide(...))`, `RetireAtZero()` | `@divide`, `@remove` |
| `RelationshipState/Energy/Process` | `@relationship`, `links(name) =>`, `@link/@unlink` |
| `gather(...; bind, at, over, where)` + `LocalMath.fold(...)` | generator comprehensions over neighborhoods |
| `ProposalContext(:copy)`, `SiteBinding`, `CellBinding` | bound names `source`, `target`, `owner[·]` |
| `Observation(:name, expr)` | `@observed name ~ expr` |
| `NativeComponent`/`ODEComponent(...)` | `@components` + coupling equations |
| `DiscreteFieldEuler(...)` | `PottsProblem(…; field_solver = ExplicitEuler(substeps = n))` |
| `PottsSavedState` | `sol[t]` state view with `[volume]`, `[act]`, `.ownership` |

---

## 10. The published models in the new surface

### Graner–Glazier sorting — §1 above.

The sources in `lib/PottsModels/src` are the reference (each docstring names the paper, the
parameter set and the remaining differences); D-049 records the fidelity decisions.

### Wortel Act migration (`WortelAct`, Artistoo semantics)

```julia
act_mean(s) = geomean(act[n] for n in Moore(1; include_self = true)(s) if owner[n] == owner[s])
@drive copy => -(λ_act / max_act) * (act_mean(source) - act_mean(target))     # every copy
@on_copy act[target] ~ ifelse(new != 0, max_act, 0.0)                          # gained sites active
@after_mcs act ~ max(Pre(act) - 1, 0)
if connected
    @constraint connectivity(cell; rule = ArcOrPair())
end
```

### Merks vasculogenesis (`MerksVasculogenesis`, Merks et al. 2006)

```julia
@energy begin
    cells(endothelial) => λ * (volume - V₀)^2 + λ_L * (major_length - L)^2
    contacts => J[kind, kind′]
end
if contact_inhibited                                   # PLoS 2008 extension-only form
    @drive copy => ifelse((old == 0) && (kind[new] == endothelial), -χ * (c[target] - c[source]), 0.0)
else                                                   # 2006: every copy
    @drive copy => -χ * (c[target] - c[source])
end
@equations D(c) ~ Dc * Δ(c) + σc * (kind == endothelial) - δc * c * (kind == medium)
@constraint connectivity(endothelial; rule = Local())
```

Its problem gives the field solver (D-075): `PottsProblem(MerksVasculogenesis(…), op, tspan;
field_solver = ExplicitEuler(substeps = 15, lower_bound = 0.0))`.

### OpenVT growing monolayer (`OpenVTGrowingMonolayer`, Artistoo parameter set)

```julia
@variables V_target(cell) = A₀
@energy begin
    cells(cell) => λ * (volume - V_target)^2
    contacts => J[kind, kind′]
end
@after_mcs V_target ~ ifelse(volume >= β * Pre(V_target), Pre(V_target) + A₀ / τ, Pre(V_target))
@divide cells(cell) when = volume >= 2A₀, along = RandomPlane(), V_target => A₀
```

### Akeeb–Marcus–Jiang leader/follower invasion (relationships + MTK ODE)

```julia
@named clock = ODESystem([D(m) ~ 1 / τ], t; name = :clock)   # mitotic clock, MTK
using PottsDynamics.Fields                                     # the field: a PDESystem
@variables c(..) = 0.0 src(..)::Bool [input = true]
field = pdesystem([Differential(t)(c(t, x, y)) ~ Δ(c(t, x, y)) - 0.1c(t, x, y) + src(t, x, y)]; name = :field)

@potts_model Invasion begin
    @structural_parameters begin lattice = (500, 300) end
    @kinds medium leader follower
    @parameters begin λ = 1.0; V₀ = 40.0; T = 8.0; μ = 30.0; k = 0.5; ℓ₀ = 6.0
                      J[kind, kind] = [0 16 16; 16 4 6; 16 6 8] end
    @components clock = clock                     # per-cell instance (cell scope inferred)
    @lattice Lattice(lattice; boundary = (Closed(), Periodic()), neighborhood = Moore(1))
    @fields c = field (src => kind == leader)
    @energy begin
        cells(leader, follower) => λ * (volume - V₀)^2
        contacts                => J[kind, kind′]
        links(bond)             => k * (distance - ℓ₀)^2
    end
    @drive copy => -μ * (c[target] - c[source]) * (kind[source] == leader)
    @relationship bond(cell, cell)  distance = centroid_distance, capacity = 4
    @link   bond when = new_contact(a, b) && kind[a] == leader && kind[b] == follower
    @unlink bond when = distance > 2ℓ₀
    @divide cells(follower) when = clock.m >= 1, along = RandomPlane(), clock.m => 0
    @sweep Metropolis(; temperature = T, mcs_duration = 1.0u"min")
end
# PottsProblem(…; field_solver = ExplicitEuler(), ode_solver = Adaptive(Tsit5()))
```

---

## 11. Extensibility

- **New energy or drive terms:** write the expression. No registry needed.
- **New library helpers:** functions returning `domain => expr` pairs.
- **New neighborhoods:** `Stencil(offsets)` or a subtype of `AbstractRelation` with
  `offsets(rel, N)`.
- **New lifecycle rules or state rules:** subtypes with an `expand` method (the one
  registry that remains).
- **Custom kernels:** the numerical layer (`CorePotts`) accepts hand-written
  `delta_H`/`commit!` functions for anything the symbolic layer cannot express.

---

## 12. Additions from the Morpheus and CompuCell3D research

Sources: `research/morpheus-gaps.md` (50 published Morpheus models surveyed),
`research/cc3d-gaps.md` (reference manual + C++ source). Julia-only per D-030.

### 12.1 Energies and acceptance

```julia
@energy begin
    contacts(; per_length = true) => J[kind, kind′]       # Magno et al. 2015 normalization
    cells(tumor) => λₛ * (surface(; per_length = true) - S₀)^2
    contacts => HomophilicAdhesion(cad; strength = α)      # min(cad[owner], cad[owner′])
    contacts => J[kind, kind′] - α * cad[owner] * cad[owner′]   # any adhesion-molecule law
end
@drive ExternalPotential(λ⃗; kinds = (tumor,))             # CC3D center-of-mass form: ΔE = λ⃗·(Δc_new + Δc_old)
@sweep Metropolis(; temperature = T[kind], combine = min,  # per-kind/per-cell T; medium never contributes
                  offset = 0.0)                          # accept if ΔH ≤ offset; Morpheus yield Y ≡ offset = -Y
```

- `per_length = true` divides by the lattice/neighborhood constant so energies are per unit
  boundary length (square orders 1–4: 1.273, 3.074, 5.620, 11.31; computed for any neighborhood).
  The constant is `CorePotts.per_length_scale(spec, lattice)`: the mean number of unordered
  pairs that cross a unit length (2D) or unit area (3D) of a straight interface,
  `ρ ⟨|cos θ|⟩ Σₒ ‖o‖ / 2`, with `⟨|cos θ|⟩ = 2/π` in 2D and `1/2` in 3D and site density
  `ρ` (1 square and cubic, `2/√3` hex). Compilation folds `1/c` into the term as a number.
  For `NeighborOrder` 1–8 it is within 0.05 % of Morpheus's square, hex and cubic
  tables (§12.9).
  `contacts(r; per_length = true)` uses neighborhood `r`; `surface(; per_length = true)` and
  `surface(c; per_length = true)` use the surface neighborhood. A `Weighted` or asymmetric
  neighborhood and a 1D lattice are compile errors.
- `per_length` lengths are in **lattice units** (one site spacing is 1), as Morpheus's
  node lengths are. `surface`, `volume` and contact pairs count sites and pairs, so an
  isotropic `@lattice spacing = (h, h)` does not change them or `per_length`; to get a
  physical length, multiply by `h` (`h^2` for a 3D area) in the term. Only Cartesian
  quantities (`centroid`, `distance`, positions, field domains) use `spacing`. With
  anisotropic `spacing`, `per_length` is a compile error: use one spacing on all axes, or
  drop `per_length` and scale `J` by hand.
- Temperature may be a scalar, `T[kind]`, or cell state; the copy uses
  `combine(T_source, T_target)` (default `min`), and medium never contributes.
- At `T ≤ 0`: accept if `ΔH < offset`, reject if `>`, accept with probability ½ at equality
  (CompuCell3D convention).
- Library one-liners: `HomophilicAdhesion`, `HeterophilicAdhesion`, `AdditiveAdhesion`,
  `Aspherity`, `ExternalPotential`, `FreezeMotion(kind)`, `Haptotaxis(field)`.
  **Implemented (#216)**, in `src/vocabulary.jl` beside `Volume` and `Chemotaxis`, under
  full names as Morpheus and CompuCell3D use them (maintainer, 2026-12-09); each
  generates the same code as its hand-written expansion (manual: Energy, Drives,
  Constraints):
  - `HomophilicAdhesion(a; strength = s)` ≡ `-s * min(a[owner], a[owner′])`,
    `HeterophilicAdhesion(a₁, a₂; strength = s)` ≡ `-s * (min(a₁[owner], a₂[owner′]) +
    min(a₂[owner], a₁[owner′]))`, `AdditiveAdhesion(a; strength = s)` ≡
    `-s * (a[owner] + a[owner′]) / 2`: expressions for a contact term. The sign follows
    Morpheus's documentation (`E = -s · min`; maintainer, 2026-12-09); Morpheus's
    homophilic and heterophilic source adds `+s · min`, so their `strength = s` ports as
    `-s`. Morpheus's `AddonAdhesion` returns `-(a s + a′ s′)/2`, the sign here, so its
    `strength = s` ports as `s`. `AdditiveAdhesion` acts on
    cell-medium contacts too (the medium reads 0); filter it with
    `ifelse((owner != 0) & (neighbor_owner != 0), …, 0.0)` for Morpheus's one `Contact`
    pair. The equilibrium-binding form (`equilibriumConstant`) is not built.
  - `Aspherity(kinds…; target = α, strength = λ)` ≡
    `cells(kinds…) => λ * (surface(; per_length = true) - α S(volume))^2`, with
    `S = 2√(πV)` (2D) or `4π (3V/4π)^(2/3)` (3D), Morpheus's aspherity mode.
  - `ExternalPotential(λ⃗; kinds)` ≡ `copy => Σ_{c ∈ new, old} λ⃗[c] · displacement(c)`
    (gated by `kind[c] ∈ kinds`): a drive, because `centroid` is refused in energies. The
    sign is CompuCell3D's (`ExternalPotentialPlugin.cpp`, center-of-mass form): a positive
    component pushes toward lower coordinates. (An earlier draft of this section wrote
    `-dot(λ⃗, centroid)`, the opposite sign.)
  - `Haptotaxis(a; strength = s, kinds, protrusion, retraction)` ≡
    `copy => ifelse(new != 0, -s a[target], 0) + ifelse(old != 0, s a[target], 0)`,
    Morpheus's `haptotaxis.cpp`.
  - `FreezeMotion(kinds…; when = c -> cond)` ≡ `!(frozen(new) | frozen(old))`, a
    constraint, Morpheus's `freeze_motion.cpp`.

### 12.2 Motility and proposal-scope names

In `@drive`/`@bias`, in addition to `source`, `target`, `direction`:

| Name | Meaning |
|---|---|
| `δcentroid[new]`, `δcentroid[old]` | centroid shift of the gaining / losing cell if the copy is accepted. **Implemented** as the vector `displacement(new)`, `displacement(old)` (no second name) |
| `normal` | outward surface normal at the target, from the contact neighborhood |
| `velocity[c]`, `displacement[c]` | tracked motility quantities (per MCS, since birth). Not built: they need a per-cell store of past centroids kept through division (engine work, #216). `displacement(c)` already names the copy's shift, so the since-birth quantity needs another name |

```julia
@variables polarity(cell)::SVector{2,Float64} = zeros(2)
@drive copy => -μ * dot(polarity[owner[source]], δcentroid[owner[source]])   # persistent/directed motion
@after_mcs polarity ~ normalize(α * Pre(polarity) + (1 - α) * velocity)      # persistence memory
```

**Implemented (scalar form).** `centroid(k)` is coordinate `k` of the cell's centroid (cell
scope: updates, division conditions and rules, observed; periodic-safe moment trackers).
`displacement(c, k)` is the exact shift of cell `c`'s centroid along axis `k` if the copy is
accepted (proposal scope; `c` is `new` or `old`, zero for the medium or any other cell).
Either one switches the moment trackers on. Axes are checked against the lattice at
`mtkcompile`; `centroid` is not allowed in energies (ΔH would miss the copy's shift — use
`displacement` in a drive) and is 0 for empty cell slots. Persistent motion in scalars:

```julia
@variables begin px(cell) = 0.0; py(cell) = 0.0; cx(cell) = 0.0; cy(cell) = 0.0 end
@drive copy => -μ * (px[new] * displacement(new, 1) + py[new] * displacement(new, 2) +
                     px[old] * displacement(old, 1) + py[old] * displacement(old, 2))
@after_mcs begin
    px ~ ifelse(mcs == 0, 0.0, α * Pre(px) + (1 - α) * (centroid(1) - Pre(cx)))
    py ~ ifelse(mcs == 0, 0.0, α * Pre(py) + (1 - α) * (centroid(2) - Pre(cy)))
    cx ~ centroid(1); cy ~ centroid(2)
end
```

(On periodic axes use a wrapped difference for the velocity.) `displacement(c)` without an
axis is the vector of the shifts (the table's `δcentroid[c]`). `normal`, `velocity[c]`
and `PersistentMotion` are still to come.

Library: `DirectedMotion(d; strength, update_direction, kinds)` (**implemented**, #216,
Morpheus's `directed_motion.cpp`: `copy => Σ_{c ∈ new, old, c ≠ 0} -μ[c] · u(c) ·
normalize(d[c])`, with `u(c)` by `update_direction`: `:copy` (default,
`source-to-target-norm`) `normalize(direction)`; `:centroid`
(`cell-displacement-direction`) `normalize(displacement(c))`; `:mass`
(`cell-mass-displacement`) `volume[c] · displacement(c)`, the volume before the copy.
`normalize(0) = 0`, as Morpheus's `VDOUBLE::norm`. Each cell quantity in `d` and `μ` (a
cell variable, or a built-in such as `kind` or `volume`) is read at each cell, so
`strength = μ[kind]` is per kind; `θ[new]` and `kind[new]` there are refused. Morpheus's `protrusion`, `retraction`, `mode = "oriented"` and
`surface-normal` are not built. The raw law
`copy => -μ * Σ_c dot(d[c], displacement(c))` stays a hand-written line),
`PersistentMotion(; memory, strength)` (not built: it
needs per-cell state and an `@after_mcs` rule, so it is not one term; write the memory
update and use `DirectedMotion(p; …)`),
`Chemotaxis(c; law = Linear() | Saturating(s) | MichaelisMenten(K) | LogScaled(),
mode = Extension() | Retraction() | Reciprocal() | Interface(filter))`.

### 12.3 Cell-level reductions and neighbor-cell iteration

```julia
@observed begin
    exposure(cell)  ~ common_surface_area(id, 0)        # the interface with the medium
    signal(cell)    ~ sum(delta[n] * common_surface_area(id, n)
                          for n in neighbors(id)) / surface               # juxtacrine
    c_total(cell)   ~ integral(c)            # field integrated over the cell's sites
    c_mean(cell)    ~ mean(c)
    c_center(cell)  ~ c[centroid]
    n_tumor(model)  ~ count(cells(tumor))
end
```

- **Implemented (#172): `neighbors(r)` and `common_surface_area(a, b)`.** The name
  `common_surface_area` follows the maintainer ruling of 2026-12-09: the shared-interface
  quantity has this one name, here and in the `interfaces(cell, cell)` terms of #173
  (earlier drafts wrote `contact(c, n)`).
  - `neighbors(r; medium = false, max_neighbors)` is a fold domain: the distinct alive
    cells that touch the cell reference `r` names (`id`, a `CellRef` variable,
    `sibling(k)`, a fold's cell) over the contact neighborhood. The folds are those of a
    population (`sum`, `mean`, `count`, `any`, `all`, `minimum`, `maximum`, `argmax`,
    `only`); the elements come in increasing cell number.
  - **The medium (ruling of 2026-12-09).** By default the medium is not an element, and
    `common_surface_area(id, 0)` reads the interface with it. With `medium = true` the
    medium is one more element, the reference 0, first, and only when the cell touches
    the medium. There `common_surface_area(id, n)` is the interface with the medium, a cell
    variable `x[n]` reads 0 and `kind[n]` is the medium kind; so
    `sum(common_surface_area(id, n) for n in neighbors(id; medium = true))` is the
    perimeter on an unweighted neighborhood. An `argmax` over it may return 0 (the medium).
    `max_neighbors` counts cells only; the medium element takes no slot.
  - **Porting notes.** CompuCell3D's `NeighborTracker` lists the medium as a `None` entry:
    a loop with an `if neighbor:` guard is the default form, and a loop that counts the
    list (`len`) or has a medium branch is `medium = true` (or `common_surface_area(id, 0)`
    for the medium alone). Morpheus's `NeighborhoodReporter` includes the medium unless
    `noflux-cell-medium` is set: its default is `medium = true`.
  - **Scope: a neighbors fold reads like a fold over a neighborhood (a site gather), not like
    `cells(k)`.** Bare names in the body keep naming the enclosing cell, and the neighbor
    is read through the bound reference: `x[n]`, `kind[n]`,
    `common_surface_area(id, n)`. So
    `sum(common_surface_area(id, n) * (u[n] - u) for n in neighbors(id))` is a flux
    between touching cells. In a fold over `cells(k)` the bare names and `id` name the
    element instead; read that way, `u[n] - u` and `common_surface_area(id, n)` would be
    0 for every neighbor, without an error. A body that reads a bare cell quantity and
    never names `n` (`sum(volume for n in neighbors(id))`) gets a construction warning,
    because it is the cell's own value times its neighbor count.
  - `argmax(common_surface_area(id, n) for n in neighbors(id))` is the neighbor of
    longest interface (the lowest number among ties, so the medium wins a tie when it is
    an element), or 0 for a cell without neighbors. Over an empty set (no neighbors, and
    no medium element), `sum` and `count` are 0, `mean` is 0, `minimum` is `typemax`
    (`Inf`), `maximum` is `typemin` (`-Inf`), `any` is `false` and `all` is `true`;
    `only` fails the run unless exactly one element matches.
  - `common_surface_area(a, b)` is the sum of the contact neighborhood's weights over the
    links between the two cells; on an unweighted neighborhood it is the number of contact
    links. `common_surface_area(a, 0)` is the interface with the medium. On the contact
    neighborhood that `surface` uses,
    `sum(common_surface_area(id, n) for n in neighbors(id)) + common_surface_area(id, 0)`
    equals `surface`.
  - They are read between sweeps only: cell updates and cell equations, lifecycle
    conditions, `@remove` destinations (`@remove … sites => heir` with
    `heir ~ argmax(common_surface_area(id, n) for n in neighbors(id))`, or the `argmax`
    written in the rule), `@remove` and `@transition` values, division planes, link rules,
    `@observed`; cell equations include `Adaptive` integration. In energies, drives,
    constraints, on-copy updates and the temperature they are a `PottsCompileError`.
    Division state rules and `@create` values are a `PottsCompileError` too: they run in a
    lifecycle round, which reads the table from before the round, so the parent's row
    predates the split and a new cell has no row. In a model with a
    `@remove … sites => ref` rule, division planes and `@transition` values are a
    `PottsCompileError` as well: a destination that divides or changes kind in the same
    MCS does so in a replay round after the join, when its row still lists the removed
    cell (D-392).
  - The engine is the CorePotts contact table (`empty_contacts`, `ContactPhase`), one
    lockless launch on every backend, with rows sorted by neighbor number. It is rebuilt
    from σ as `integral(x)` is refreshed: after each σ-moving entry (the sweep, the
    lifecycle, a `@convert_sites` pass) when a later entry of the MCS reads it, at the MCS
    boundary and at init. A model that reads neither name has no table and compiles as
    before; one that reads them only in `@observed` stores none (`getu` rebuilds it from
    the saved σ).
  - `max_neighbors` defaults to 16 in 2D and 32 in 3D; the largest value among a model's
    reads applies. A cell that touches more cells sets `STATUS_CONTACT_OVERFLOW` in the
    model status word, and the run ends with `ReturnCode.Failure` and a warning naming
    `max_neighbors` and the MCS at the next host read (as D-150 and D-383).
  - Planned: `contact_point(a, b)` (per-pair sums of the contact points),
    `Pre(neighbors)`, a `neighborhood` keyword and `per_length`.
- Reductions over a cell's sites (`sum`, `mean`, `integral`, `maximum`, …) and over
  populations are maintained or recomputed at the boundary as the compiler decides.
  **Implemented: `integral(x)`.**
  - It is the sum of the site expression `x` over the cell's sites, in cell scope:
    updates, equations, division conditions and rules, observed quantities, and the
    temperature.
  - For a mean, divide by `volume`. For a count, use `integral(x > θ)`.
  - Each distinct integral gets one cell array, recomputed by an atomic `CellReduce`
    kernel at the MCS boundary (`end_mcs`, after the lifecycle) and when an integrator
    starts (`at_init`, so `remake` is respected).
  - When after-MCS updates, equations, division rules or link rules read an integral,
    it is also recomputed right after the copy sweep.
  - Read in an update block that writes one of its variables bare, it folds the new
    values (D-042): it is recomputed after the writing stage, before the next stage that
    reads it (and before the equations, lifecycle or temperature that read it after the
    block). An integral whose variables no update writes costs no extra pass.
  - `integral(Pre(x))` in an update block folds the values before the block (D-042) over
    the cell's sites as the block sees them (after the sweep): it is its own slot,
    refreshed once at the start of the block, needs no `x__pre` snapshot, and is distinct
    from `integral(x)` in the same block. An integral mixing `Pre` and bare reads of
    variables the block writes is an error (no single refresh point gives both).
  - Outside update blocks (equations, division conditions and rules, link rules, discrete
    ticks, the temperature, observed quantities) a bare `Pre(x)` is the stored value, while
    `integral(Pre(x))` would read the block-start fold shared with the update block, and
    observed queries would fold the queried state; the meaning is ambiguous, so it is an
    error there. Keep the block-start fold in a cell variable (`s ~ integral(Pre(x))` in
    the block).
  - Observed integrals are computed from the queried state itself.
  - It is not maintained through copies: site values also change through updates and
    fields, so a maintained sum would drift, and a recompute costs one pass over the
    sites. For the same reason it is rejected in energies, drives, expression constraints
    and `@on_copy` right-hand sides (D-125, D-129).

### 12.4 Shape descriptors (CompuCell3D definitions)

`inertia` (tensor), `major_length`, `minor_length` (2D: `4√(λ/V)` of the inertia
eigenvalues), `semiaxes`, `orientation`, `elongation = major_length / minor_length`,
`eccentricity`. These names replace any informal "elongation".

**Implemented:** `major_length` is a cell built-in, readable in energies, cell updates,
division rules and observed quantities (D-049 F-3). It is `4√λ₁` of the covariance of the
cell's sites in 2D (Merks et al. 2006, Eq. 5) and `2√(5λ₁)` in 3D, from the exact moment
trackers. In an energy its ΔH is exact: `CorePotts.major_length_after` evaluates the length
with the target site added or removed. The length constraint is
`cells(k) => λ_L * (major_length - L)^2`.

**Implemented (W5.3a):** `minor_length`, `eccentricity`, `orientation` and `polar_moment` are
cell built-ins like `major_length`. All five come from the same integer moment sums, in
Cartesian coordinates on a hexagonal lattice, with `λ₁ ≥ … ≥ λ_min` the eigenvalues of the
covariance:

- `minor_length`: `4√λ_min` in 2D, `2√(5λ_min)` in 3D.
- `eccentricity`: `√(1 − λ_min/λ₁)`, 0 for a round cell or a single site. It is defined
  on the covariance only. In 2D the in-plane inertia tensor has the same two eigenvalues
  (its axes exchanged), so the value is the same. In 3D the inertia tensor has the
  eigenvalues `λ₂ + λ₃`, `λ₁ + λ₃`, `λ₁ + λ₂`, which give a different ratio. In 2D it is
  computed as `ε² = 2R/(τ + R)`, with `τ = C_xx + C_yy` and
  `R = √((C_xx − C_yy)² + 4C_xy²)` formed from the exact integer sums, because the direct
  form cancels near a round cell (D-381, amended for #173).
- `orientation`: the angle of the major axis to the x axis, `atan(2C_xy, C_xx − C_yy)/2`, in
  `(−π/2, π/2]`. An axis has no sign, so the angle jumps at ±π/2; write terms in `2θ`
  (`ε cos(2(orientation − θ₀))`) to be continuous. It is 0 when the axis is undefined. 2D
  only: a model on a 3D lattice that reads it is refused at `mtkcompile`, and a query
  `sol[orientation]` is refused too. Both arguments of `atan` are formed from the exact
  integer sums, so the angle keeps its precision near a round cell and is the long axis
  that `axis_distance` measures from (D-381, amended for #225).
- `polar_moment`: `Σ |x − x̄|²` over the cell's sites (each site counts once), the moment of
  inertia about the axis normal to the plane through the centroid in 2D. For a filled
  ellipse with semi-axes `a`, `b` it is about `A(a² + b²)/4`, `A = πab`. Its numerator is
  an exact integer.

The four descriptors form `V m2 − m1 m1ᵀ` in `Int64`. It holds a compact cell of up to
about 4·10⁶ sites in 2D and 2·10⁷ in 3D, and a one-site-wide rod up to about 10⁵ sites
long. The stable 2D `eccentricity` also adds these terms (up to about twice their trace),
which lowers its bounds to about 3·10⁶ sites for a compact cell on a hexagonal lattice and
about 8·10⁴ sites for a one-site-wide rod. A larger cell overflows without a warning (a
kernel cannot throw).

Each is exact per copy in a cell energy (`CorePotts.<name>_after`, the target site added to
`new` and removed from `old`). In the copy scope (drives, constraints, on-copy updates),
`orientation[new]`, `eccentricity[old]`, `major_length[owner[target]]`, … read a cell's
descriptor before the copy, 0 for the medium. A reference (`x[partner]`) cannot read them;
keep the value in a cell variable between sweeps. A query of a descriptor on a model that
reads none (so keeps no moment trackers) is refused with that remedy.

**Implemented (W5.3d, D-386):** an `interfaces(k₁, k₂) => E` term sums `E` over every pair
of touching cells `a`, `b` of those kinds, once, on a 2D lattice. The model keeps a
per-pair contact store (D-383) of `max_neighbors` slots per cell, and in `E`:

- `common_surface_area` (or `common_surface_area(a, b)`): the number of links of the pair
  in the `contact` neighborhood.
- `interface_centroid`: the pair's mean contact point, the mean of the midpoints of its
  links. It is read only as the argument of `axis_distance`.
- `axis_distance(c, interface_centroid)`, for `c` = `a` or `b`: the distance of that point
  from the long axis of `c` through its centroid, `|r × â|`, with `r` the offset of the
  point from the centroid and `â` the unit major axis that `orientation` reports. It is
  Zajac's `r sin θ` (12b Eq. 2), taken at the mean contact point, the provisional reading
  of D-386; a per-link average of `r sin θ` is only a test reference.

Zajac's contact cost is
`interfaces(cell, cell) => -common_surface_area * (α * eccentricity[a] *
axis_distance(a, interface_centroid)) * (α * eccentricity[b] * axis_distance(b,
interface_centroid))`. The energy change of a copy recomputes every pair of `old` and
`new`, before and after, from the store and the moment sums. It is exact on
`SequentialCPM`, and on `CheckerboardCPM` on one thread or for a phase of at most 256
blocks (D-370). With more threads or on a device, `CheckerboardCPM` reads other cells
live. On 4 CPU threads the accepted energy change matched the trajectory's to 2e-12.

On a device at the default settings, an `interfaces` term is relatively exact only to
about 10 % of the term's own energy change. The reason: a copy changes the moments of its
cells, and with them every pair of those cells. A work item about one cell away reads
those moments live in the same phase, and neither copy counts the joint change of a pair
they share. On a 256² tiling of 18-site cells (ROCm, 20 MCS, 16 seeds) the error was 4.7
to 13 % of the term's own change, or 0.6 to 1.4 % of the total; on a 36 × 30 tiling it
reached 11 % of the total. The workaround is `CheckerboardCPM(; region = 3)`, which keeps
the work items 21 sites apart: the error falls to Float32 rounding, and a run takes about
10 times as long on that lattice (2.1 s against 0.2 s for 20 MCS).

The limits are enforced: a model with an `interfaces` term cannot have `@divide`,
`@transition`, `@create`, `@remove` or `@convert_sites` yet; a cell that touches more than
`max_neighbors` cells within one MCS fails the run; a weighted `contact` neighborhood is
refused; and a term that is not symmetric in `a` and `b` takes the mean of its two orders
when a pair matches the filter in both orders.

### 12.5 Fields

A model's fields are a plain MTK `PDESystem`, written with `using PottsDynamics.Fields` and coupled
into the model with `@fields` (or `PottsDynamics.couple(model, pdesys; inputs)`); front end A's field
lines in `@equations`, `@boundary` and `@bcs` were removed in F4-B6 (D-320). The CPM enters
through inputs (`[input = true]`) that the `@fields` line binds to model expressions; a kind
table is the model's (`dk => δ[kind]`).

```julia
using PottsDynamics.Fields
@parameters Do = 10.0 k = 0.1 σ = 1.0
@variables c(..) = 0.0 o(..) = 0.0 dk(..) [input = true] tumor(..)::Bool [input = true]
C, O = c(t, x, y), o(t, x, y)
tumor_fields() = pdesystem([Differential(t)(C) ~ DivKGrad(:harmonic)(dk(t, x, y), C) + σ * tumor(t, x, y) - k * C,
        0 ~ Do * Δ(O) - k * tumor(t, x, y) * O],      # quasi-steady (LinearSolve.jl)
    [c(t, 0, y) ~ 1.0]; name = :tumor_fields)         # a face condition; the other faces are zero flux

@potts_model Tumor begin
    # … kinds (with `tumor`), parameters (`Dc[kind]`), lattice …
    @fields c, o = tumor_fields() (dk => Dc[kind], tumor => kind == tumor)
end
```

- Kind-dependent coefficients use harmonic-mean faces.
- Secretion locations: `interior(kind)`, `rim(kind)`, `outer_rim(kind)`,
  `contact_with(kind_a, kind_b)`, `centroid(kind)`, with optional `clamp = cmax`.
- Substeps are chosen automatically from the stability limit; secretion is split
  across substeps.
- `@brownians` inside `@equations` gives cell SDEs and noisy fields (StochasticDiffEq).

### 12.6 Kind-scoped dynamics and intracellular models

```julia
@equations cells(tumor) begin                 # per-cell ODE block, own solver/step/time scale
    D(x) ~ k1 - k2 * x
end; solver = Tsit5(), dt = 0.1, time_scale = 1.0
@components cells(tumor) grn = grn                          # MTK discrete (clocked, `Shift`) System
@components cells(tumor) stoch = JumpSystem(...)            # or Catalyst.jl ReactionSystem
@components cells(tumor) sbml = SBMLToolkit.readSBML("model.xml")
```

**Implemented (D-038).**
- `@components cells(k) clock = sys` instantiates an MTK `System` per cell.
  - `clock.m` is the cell variable `clock₊m`. It can be read anywhere, and division
    rules can set it.
  - `@equations clock.r ~ volume / V₀` couples a component parameter to a cell-scope
    expression. Uncoupled parameters become model parameters (`clock₊τ`), which can be
    set by `remake(prob; p = [:clock₊τ => …])`.
- Cell ODEs advance with the problem's `PottsProblem(…; ode_solver = ExplicitEuler(substeps = n) |
  RK4(substeps = n) | Adaptive(alg))`, or per variable with `solvers` (§6).

**Discrete-time components: Boolean and discrete networks (P6.0k, D-065 Q9, implemented).**
A Boolean or discrete network is a plain MTK discrete-time `System`; PottsDynamics has no network
type and no truth-table helper.

```julia
using PottsDynamics.ModelingToolkitBase: System, ShiftIndex, Clock, @variables, @parameters, @named
k = ShiftIndex(PottsDynamics.t, 0)    # one tick per MCS; ShiftIndex(Clock(n * mcs_duration)): every n MCS
@variables A(PottsDynamics.t)::Bool = false B(PottsDynamics.t)::Bool = false C(PottsDynamics.t)::Bool = false
@parameters wnt::Bool = false
@named grn = System([A(k) ~ wnt | (B(k - 1) & !C(k - 1)),     # x(k-1): the previous tick (synchronous)
                     B(k) ~ A(k - 1),
                     C(k) ~ !(A(k) | B(k - 1))], PottsDynamics.t)       # x(k): A's new value (ordered by MTK)

@potts_model Tumour begin
    @kinds medium tumour
    @variables signal(cell) = 0.0
    @components cells(tumour) grn = grn
    @equations grn.wnt ~ signal > 0.5                 # a cell-scope coupling, sampled at the tick
    @divide cells(tumour) when = grn.A & (volume >= 40)
    ...
end
```

- **Storage.** Each discrete variable `x` becomes the cell (or, with `@components model`,
  model) variable `grn₊x`, holding the value of the latest tick. A `Bool` node is stored in
  the model's scalar type as exact 0/1, so `sol[:grn₊A]`, the operating point
  (`:grn₊A => [true, false, …]`), division copies and plotting treat it like any cell
  variable. Model statements read `grn.A` as a `Bool` (`grn.A & …`) or as 0/1 (`λ * grn.A`).
  A deeper lag (`z(k - 2)`) keeps its own slot, `grn₊zₜ₋₁`; an array variable `z[1:n]`
  has one slot per element, `grn₊z_1 … grn₊z_n`. A node read at another cell
  (`grn.A[j]`) is a `Bool` as well.
- **Timing.** One fused phase per clock runs at the end of the MCS: after the updates, the
  fields and the ODEs, before the link rules and the lifecycle; for live cells
  (`volume > 0`) of the component's kinds only. Ticks follow MTK clock time: `Clock(dt;
  phase)` ticks at `t = phase + k·dt` (after MCS `t - 1`, in units of `mcs_duration`), and
  `t = 0` is the initial state. So `Clock(2)` ticks after MCS 1, 3, …, one MCS later than
  `Every(2)` (MCS 0, 2, …): the state saved at `t` has had `t ÷ 2` ticks.
  `Clock(n; phase = 1)` ticks after MCS 0, n, …, as `Every(n)` does. `dt` and `phase`
  must be whole numbers of MCS, with `0 ≤ phase < dt`.
- **Update order is MTK's.** Every rule reads the state before the tick (a `x(k - 1)` read
  is synchronous); a same-step read `x(k)` sees the new value, because `mtkcompile`
  substitutes its rule. Several components on one clock and scope share one phase. Every
  component that ticks at a given MCS (cell or model scope, any clock) reads the other
  components' pre-tick values, whatever the declaration order: with more than one tick
  phase, new values go to scratch slots (`grn₊x__tick`) and are published after all ticks.
  The same holds across cells: a rule reading another cell's node (`grn.A[j]`, a gather, a
  link partner) sees its pre-tick value, through the same scratch slots.
- **Couplings (as D-038).** `@equations grn.p ~ expr` replaces a component parameter by a
  cell-scope expression (cell variables, `volume`, `integral`, population folds, other
  components' state, `rand()`). A `Bool` parameter coupled to a number reads it as
  `!iszero`; write thresholds explicitly (`signal > 0.5`). An uncoupled parameter is a
  model parameter (`grn₊wnt`, 0/1 for a `Bool`). A continuous component coupled to a node
  (`ode.k ~ grn.A`) holds the latest tick over the MCS (zero-order hold); a discrete one
  coupled to an ODE state (`grn.s ~ ode.x > 0.5`) samples it at the tick.
- **Initial values** come from the MTK defaults and the operating point. MTK's
  initialization is never run (it is ill-posed for Boolean maps). A node or lag without a
  default must be given in the operating point.
- **Rejected at `mtkcompile`**, with an `ArgumentError` naming the component: a node
  without an update of its own ("every discrete variable needs an update"); `D(x)` in a
  discrete component (use a continuous and a discrete component, coupled); `Sample`/`Hold`;
  implicit rules and algebraic loops of same-step reads; several clocks in one component
  (one component per clock); a `Bool` node given a non-`Bool` rule; a period or phase that
  is not a whole number of MCS; an update or equation writing a node.
- Write updates as `x(k) ~ f(x(k - 1))` (MTK rejects `x(k + 1) ~ f(x(k))`) and clocks as
  `Clock(dt; phase)`. `ShiftIndex()` (an inferred clock) is not available.
- Random-order asynchronous updating is written in MTK form: a per-cell draw
  `@equations grn.u ~ rand()` and rules `A(k) ~ ifelse(u < 1/3, f_A, A(k - 1))`.
- Components compile with ModelingToolkitBase's `mtkcompile`. Full `ModelingToolkit` (AGPL)
  is not a dependency, and PottsDynamics has no extension for it (D-256).

**Randomness (implemented).**
- `rand()` inside a model is a uniform draw in (0, 1), fresh every MCS for every cell or
  site. Each occurrence has its own counter-based Philox stream, keyed by
  `(seed, replica, repeat)`, so results are identical across schedules and backends.
- It is available in updates, equations, division conditions and rules, for example
  `@divide cells(f) when = clock > 75 + 50rand()`.
- It is an error in energies, drives and constraints, where a random ΔH would break
  detailed balance.

### 12.7 Lifecycle additions

```julia
@divide cells(tumor) when = clock >= τ,
    normal = o,                              # plane from a cell vector o(cell)[1:2]
    clock => (daughter == 1 ? 0.0 : rand(Uniform(0, 1)))   # `daughter` index; parent via Pre
@create tumor at = density(ρ(position)), when = rand(Bernoulli(p))
@remove cells(tumor) when = volume < 2,
    sites => argmax(common_surface_area(id, n) for n in neighbors(id))   # longest interface
@terminate when = count(cells(tumor)) == 0
```

`side = RandomSide()` (default, CompuCell3D) or `CanonicalSide()`; a named plane `along =
minor_axis()` / `major_axis()` / `RandomPlane()` (an axis the plane contains), or its normal
`normal = v`, with `v` a cell-scope vector expression (`normal = o`, `normal = centroid() .-
c₀`; not normalized), not both (D-394). Each
`@divide` rule has its own plane and side, also among rules of one kind (W2.4).
The normal is evaluated before a daughter slot is allocated (D-385):
- **Zero normal.** Every component exactly zero (in the plane's float type) skips the
  division: no slot, no state rules, no count in `divisions` or `empty_daughters`.
  `stats.lifecycle.zero_normal_skips` counts it, and the first skip of a solve warns.
  The cell may divide in a later MCS; a transition in the same MCS still runs. A tiny
  nonzero normal splits as the unit one (its scale is removed exactly, by a power of
  two).
- **NaN or ±Inf component.** The run fails: `CorePotts.DivisionNormalError` at the next
  host read point.
- **Empty daughter.** A daughter that gets no site (a 1-site cell) is known only after
  the split; it still counts in `divisions` and `empty_daughters`.

### 12.7a Compartments (D-036, implemented)

```julia
@energy begin
    contacts => ifelse(cluster[owner] == cluster[owner′], Jint, J[kind, kind′])
    clusters(cytoplasm) => λc * (cluster_volume - Vc)^2 + λs * (cluster_surface - Sc)^2
end
@divide clusters(cytoplasm) when = cluster_volume >= 2Vc, mass => Halve()
PottsProblem(sys, [ownership => σ, kind => kinds, cluster => groups], tspan)
```

- **Clusters.** A cluster is named by its lowest live member (the root). `clusters(k)`
  selects the clusters whose root is of kind `k`.
- **Where the trackers can be read.** Cells can read their cluster's trackers in updates,
  division conditions and observed quantities.
  - They cannot read them in cell energies: those values change when other members copy,
    so a cell-local ΔH would be wrong.
  - `cluster` itself never changes on a copy, so any energy can use it.
- **Dividing clusters.** `@divide clusters(…)` divides a cluster as a unit:
  - Only the root's condition counts (`clusters(k)` matches the root's kind).
  - Every member splits along one plane through the cluster centroid.
  - The state rules apply to every member. The daughters form a new cluster.
- **Cell and cluster divisions in one model (P6.0a).** Each `@divide` rule divides by its
  own domain, in the same lifecycle pass: `cells(k)` divides the cell alone,
  `clusters(k)` the whole cluster of the root.
  - A kind is divided by one domain only: naming it in both a `cells(…)` and a
    `clusters(…)` rule (bare `cells`/`clusters` name every kind) is an error at
    `mtkcompile`.
  - A `cells(k)` rule divides a member of a multi-cell cluster alone, and its daughter
    joins the parent's cluster (a nucleus dividing inside its cytoplasm). A lone cell's
    daughter is a lone cell (its own cluster).
  - When a cluster divides, its members' own `cells(…)` divisions in that MCS are dropped
    (the members already divide with the cluster).
  - Each `@divide` rule has its own plane (`along` or `normal`) and side, also among the
    rules of one domain (W2.4).
  - A cluster's plane is evaluated at its root from the cluster's moments, before slots
    are allocated. It reads what a cell's plane reads: the root's variables, the
    cluster's volume and centroid, model-scope and site variables, and parameters (#201,
    D-397). A zero normal skips the whole cluster division (D-385, §12.7), counted
    once at the root. The fired rule still claims the members, as a deferred cluster
    division does: no member divides in that MCS, neither with the cluster nor by its own
    `cells(…)` rule (maintainer, 2026-12-09), and the members' dropped divisions are not
    counted. Their transitions run. A NaN or ±Inf component fails the run.

### 12.7b `sibling` and `birth` serials (D-066, D-245)

- `sibling(k)` is the alive member of kind `k` of the cell's cluster; with several, the
  one with the lowest `birth` (the oldest).
- `birth` is a cell's monotone serial, never reused. A model without divisions or
  `@convert_sites` has none: `birth` is the slot.
- **Kept only when read.** A dividing model keeps serials only when it reads them: bare
  `birth`, `birth[ref]`, `sibling`, or any `@convert_sites`. `members` and `root` do not
  count. Otherwise the state has no `birth` column, and reading `birth` or `sibling` after
  the run (`sol[birth]`) is an `ArgumentError`. To record serials, declare them in the
  model:

  ```julia
  @observed bth(cell) ~ birth
  ```

### 12.8 Initialization, import and steering

- **Layouts (P6.1a, implemented).** Host-side initial conditions built from layers and
  returned as an operating point:

  ```julia
  tiles = Tiling((5, 5); spacing = 1, region = (3:28, 3:28), kinds = [:dark, :light])
  seeds = Scattered(6, (3, 3); region = (2:29, 2:29), kinds = [:dark], seed = 1)
  op = layout(overlay(Border(:wall), seeds), (30, 30))  # [ownership => σ, kind => kinds]
  prob = PottsProblem(sys, op, (0, 100))              # or layout(…, sys): its lattice
  ```

  - `Tiling(size; spacing = 0, region, kinds, partial = :skip)`: boxes filling `region` (a
    tuple of ranges; default the whole lattice) in column-major order; `kinds` is cycled.
    `partial = :skip` places whole boxes only; `partial = :clip` also starts boxes up to the
    end of the region and keeps the part of each inside region ∩ lattice (CompuCell3D
    clips at the lattice only). On a periodic axis a last box closer than `spacing` to the
    first (through the wrap) is skipped.
  - `Scattered(n, size; region, kinds, seed, gap = 1)`: `n` boxes at random positions, at
    least `gap` medium sites apart (Chebyshev; through the wrap on periodic axes; in axial
    coordinates on hex, which is conservative). Random sequential placement with
    `StableRNG(seed)` (`seed` is a `UInt64`). It throws an `ArgumentError` when the boxes
    cannot fit, and also when placement jams: that happens near half of the densest
    packing, so a feasible dense request can throw. Like every layer it overwrites
    earlier ones, so keep it off a `Border` with a `region` (as above).
  - `Border(kind; width = 1)`: one cell owning every site within `width` of the edge of
    each closed axis. Periodic axes have no edge: on `(Periodic(), Closed())` the border is
    two walls that are still one (frozen) cell; all-periodic is an error. On a lattice
    with a domain (P6.1a2) it paints the domain boundary instead: every in-domain site
    within Chebyshev distance `width` (lattice indices, through the wrap on periodic axes)
    of an out-of-domain site or a closed lattice edge, e.g. a ring on a disk. Chebyshev is
    Moore(1) graph distance on square lattices and conservative on hex, so the ring seals
    the domain.
  - `InsertUntil(kind; into, fraction | number, seed, region, misses = :retry)` (P6.2a):
    one-site cells of `kind` inserted at sites drawn uniformly from `region` with
    `StableRNG(seed)`. A draw hits a site of a cell of a kind in `into` painted before this
    layer; anything else misses. `misses = :count` counts a miss towards the stop rule
    without creating a cell (CompuCell3D-style scripts' empty cells, D-068). One stop rule:
    `number = n` (counted ≥ n) or `fraction = r` (K + counted ≥ r·(N + counted), N and K
    the live cells, and those of `kind`, painted before the layer). The rule is checked
    before the first draw and after each hit only, so `:count` can overshoot by trailing
    misses. It throws when the region holds no allowed site or runs out of them.
  - `overlay(layers...)`: later layers overwrite earlier ones; ids follow layer order.
    Cells left with no site are dropped. Partly covered cells keep what remains, which can
    be disconnected pieces: `layout` warns, naming the cell, when the remaining sites are
    not connected under the lattice neighbourhood (linear time; cells still a box are
    skipped, and the lattice-sized visited array is allocated only for a flood fill).
    Every built-in layer takes `splits = :warn | :allow`: a split cell is not warned about
    when every layer that cut it (took one of its sites) has `splits = :allow`.
  - `remake(l; kw...)` rebuilds a built-in layer with some keywords changed, through its
    keyword constructor (so it validates): `remake(Scattered(…); seed = 2)`.
  - `layout(l, dims)`: `dims` means a closed square lattice with `Moore(1)`. For a
    hexagonal, periodic, domain or non-Moore lattice pass the `PottsSystem` (or
    `CompiledPottsSystem`): the layouts use its boundaries, neighbourhood, domain and
    geometry. A CorePotts `Lattice` also works but has no neighbourhood, so `Moore(1)` is
    assumed. On a lattice with a domain, no cell may cover a site outside it.
  - `layout(l, x; report = true)` returns `(point, report)` (P6.1a6, D-091): one row per
    leaf layer in paint order (an `overlay` contributes its flattened leaves), with `type`
    (`nameof` the layer's type), `requested`, `painted` (cells created), `dropped` (of
    those, cells left with no site), `misses` and `counted` (`InsertUntil`'s missed draws
    and stop-rule count; `counted = painted` for other layers) and `splits` (cells cut only
    by this layer that end up disconnected, whatever its `splits` setting).
  - Coordinates are lattice indices, so layouts are N-D. On a hexagonal lattice they are
    axial, and a box is a rhombus.
  - **Adding a layout** (P6.1a6, D-091). Subtype `AbstractLayout` and add one method,
    `PottsDynamics.paint!(op::PottsDynamics.LayoutState, l, lat)` (its return value is ignored). `op` is
    opaque, used only through the accessors `new_cell!(op, kind) -> id` (the next id,
    `ncells(op) + 1`), `assign!(op, x, id) -> sites written` (a site tuple or a box of
    unit ranges), `owner(op, x)` (0 = medium), `kindof(op, id)`, `ncells(op)` and
    `record!(op; requested, painted, misses = 0, counted = painted)` (the layer's report
    row). The lattice is read only through `size(lat)`, `isperiodic(lat, d)` and
    `indomain(lat, x)`; `core_lattice(lat)` is the CorePotts `Lattice` for `shift`,
    `relation` and `embed`. All of these and `LayoutState`, `paint!` are declared `public`
    (so a layout in another package passes ExplicitImports' qualified-access check), as
    are CorePotts' `shift`, `relation` and `embed`. Ids are those of the paint so far;
    cells with no site are dropped after the whole layout. A random layout owns its seed,
    so adding a layer never changes another layer's draws. Planned: Eden growth and splits, BrickWall, Chains,
    Fibres, FromImage/FromMask. Spheres and Plane are not separate layers (D-087): they are
    `Objects(Interior(Sphere(r)), points)` and a one-layer `Fill(kind; region = …)` slab (P6.5c, D-244).
- **PIFF import/export** (pure Julia).
- **MorpheusML importer** (pure Julia, EzXML.jl + expression translation to Symbolics):
  makes the Morpheus model repository a test corpus.
- Live steering: a Makie panel bound to `setp` (MakiePotts).

### 12.9 CompuCell3D and Morpheus semantics matched for portability

| Topic | Rule |
|---|---|
| Neighbor order | `NeighborOrder(k)` cumulative distance shells |
| Proposals | `SequentialCPM`: a uniform **mobile target** site, then a uniform **offset** from the proposal neighborhood gives the **source**; an off-lattice, frozen or same-owner source consumes the attempt, and one MCS is `N_mobile` attempts. `SequentialCPM(; skip_interior = true)`: the same law, with the interior (null) picks skipped exactly. `CheckerboardCPM`: every site is a target once per MCS (colours in random order; frozen targets are null), with the same uniform source offset |
| Contact H | unordered pairs counted once |
| Surface | unlike-neighbour pairs within the surface neighborhood, no lattice factor |
| Acceptance | `ΔH ≤ offset` → accept, else `exp(-(ΔH - offset)/T)`; T ≤ 0 tie → ½ |
| Temperature | per-cell ≥ per-kind ≥ global precedence; `combine` default `min` |
| External potential | `H = Σ λ⃗·x_COM`; positive component pushes toward negative coordinates |
| Chemotaxis default | source cell's parameters, falling back to target's |
| Uptake | subtract `max_amount` if `c > max_amount`, else `relative·c` (CompuCell3D `Uptake`) |
| Division | parent side randomized by default; neighbours share a face (no corner-only contact) |
| Morpheus yield | `offset = -yield` |

**Pair-counting notes (topology audit §2.4, §7).** PottsDynamics counts each unordered
unlike-owner pair once and applies no lattice factor, to contacts or to `surface`.
- **CC3D, Artistoo, TST, Chaste** also count each pair once in contact ΔH, so their `J`
  maps 1:1 to `contacts => J` at the same neighborhood (CC3D `NeighborOrder(k)` ↔ ours).
- **Morpheus `boundaryLengthScaling`.** Morpheus counts once but divides by a
  lattice- and order-specific constant (Magno, Grieneisen & Marée 2015), so `J` and
  `surface` are per node length. The default is `norm` since Morpheus 2.3, with
  `optimal` picking the neighbour order. The constants are the table in
  `CPMShape::BoundaryLengthScaling`, Morpheus `core/cpm_shape.cpp` on branch `main`
  (`gitlab.com/morpheus.lab/morpheus/-/raw/main/morpheus/core/cpm_shape.cpp`, read
  2026-12-07 at commit `110278081c`), for `NeighborOrder` 1–8:
  - square: 1.273, 3.074, 5.620, 11.31, 14.92, 18.74, 26.79, 35.97
  - hexagonal: 2.206, 6.025, 10.44, 22.11, 28.72, 36.36, 52.26, 61.09
  - cubic: 1.500, 5.742, 9.206, 12.21, 25.62, 40.32, 48.80, 71.30

  Port with `J_Potts = J_Morpheus / norm` and scale surface targets and λ to match, or
  use `per_length = true`. The exact place Morpheus applies the division is
  **unverified** (interaction_energy.cpp ~L371-432, delegated read).
- **CC3D hex `surfaceMF`.** CC3D's SurfaceTracker multiplies the order-1 unlike count by
  `lmf.surfaceMF`, which is 1 on the square lattice and not 1 on hex. Divide a CC3D hex
  surface target by it (and scale its λ) when porting. Its hex value, and whether
  CC3D applies a hex factor to contact energies too, are **unverified** (no CC3D source
  in the repo; `research/cc3d-connectivity-source-check.md` does not cover it).
- `per_length = true` (§12.1) is the PottsDynamics form of the Morpheus normalization. Its
  closed form is within 0.05 % of every entry of the three tables above (largest
  difference 0.042 %; `test/per_length_tests.jl`, issue #176). Morpheus also has a 1D table
  (order `k` → `k`); PottsDynamics refuses `per_length` in 1D.

### 12.10 Deliberately skipped

Viscosity (experimental, hot-path), ConvergentExtension (documented as broken),
OrientedGrowth and Elasticity/Plasticity (covered by polarity and relationships),
InterfaceConstraint (per-copy tracker, unused in published models), per-flip energy
output, BoundaryWalker/BoxWatcher/OpenCL variants (implementation details), Python/C++
interop (D-030), plotting/logging plugins (MakiePotts covers them), ParamSweep
(`EnsembleProblem` covers it).
