# [Variables and scopes: `@variables`](@id manual-variables)

`@variables` declares the state of a model. Every variable has a **scope**, written like an
argument, that says where it lives:

| Declaration | Scope | One value per | Typical use |
|---|---|---|---|
| `act(site) = 0.0` | site | lattice site | memory of protrusions, labels |
| `c(..) = 0.0` in a `PDESystem` | field | lattice site, integrated by a PDE | chemicals (see [`@fields`](@ref manual-equations)) |
| `V_target(cell) = 25.0` | cell | cell | target sizes, clocks, protein levels |
| `g(model) = 0.0` | model | whole model | global signals, counters |
| `rest(bond) = 6.0` | link of relationship `bond` | link | rest lengths of links |
| `rest(link) = 6.0` | link of the model's only relationship | link | rest lengths of links |

A field is a dependent variable of a `PDESystem`, which `@fields` couples into the model;
it is not declared in `@variables`. The value after `=` is the default initial value. Initial values can also be given in the
operating point: `:c => c0` (an array over the lattice for site and field variables, a
vector over cells for cell variables, a number for any scope).

A default or an operating-point value that reads parameters (`w(cell) = c0 / 11`,
`:z => c0 / 11`) reads the problem's parameter values: the values as given, rounded once
to the problem's number type `T`. Each value is widened to `Float64`, the expression is
computed in `Float64`, and the result is rounded once to the variable's type: `T`, or for a
field its `lattice_storage`. The rules are:

- In a `Float32` problem with `c0 = 0.73`, `w` is `Float32(Float64(0.73f0) / 11)`.
- A literal keeps its value: `0.1 * c0` is `0.1 * Float64(0.73f0)`, rounded once, not
  `0.1f0 * c0`.
- A field stored as `Float64` in a `Float32` problem is not rounded again. With
  `c0 = 0.3` it starts at `0.30000001192092896` (`Float64(0.3f0)`), not at `0.3`.
- A computed parameter (`k0 = c0 / 7`) is computed from the values as given and rounded
  once to `T`. A default reads that rounded value.
- `@initialization_equations` read the same values and solve in `Float64`.

`PottsProblem(sys, op, tspan)`, `remake(prob; u0 = op)`, `reinit!(integ, op)` and a redraw
(`remake(prob; seed = 2)`) all evaluate this way, so they build the same state.

In a `Float32` problem, two kinds of value follow other rules, so they can differ in the
last bits:

- `remake(prob; p = …)` and the parameter setters compute the computed parameters again
  from the stored `Float32` values, in `Float32`. The result can differ from a fresh build
  with the same values.
- A cell made during the run (`@create`, `@convert_sites`) takes its defaults in the run's
  code, in `T`. There `0.1 * c0` is `0.1f0 * c0`, and arithmetic among parameters runs in
  `Float32`. Such a cell can start from another value than a cell built with the state.

Options go in brackets after the default. The field options (`bounds`, `lattice_storage`,
`lattice_level`) are metadata of the field's variable in its `PDESystem`, such as
`@variables c(..) = 0.5 [bounds = (0, 1)]`:

- `[clear_on_ownership_change = true]` (site variables): the value at a site is reset to
  0 whenever the site changes owner. This is how the "act" memory of the Act model forgets
  the previous cell.
- `[unit = u"…"]`: a unit, see [Parameters](@ref manual-parameters).
- `[bounds = (lo, hi)]` (fields): the interval the field's values stay in. The stability
  bound of the field solvers takes it for a coefficient that reads the field
  (`DivKGrad(:harmonic)(c, c)`, a nonlinear reaction), so such a rate gets an automatic
  substep count (see [Equations and solvers](@ref manual-equations)). A field that starts outside
  its bounds is an error, and so is a constant boundary or masked value outside them. The
  start is compared as stored at the build, in the field's storage type: `c0 = 0.3` with
  `bounds = (0, 0.3)` is in its bounds in a `Float32` problem. During
  the run, a field whose bounds the stability bound used is checked after each MCS on the
  CPU. On a device it is checked at the saves and at the end, so a run stepped with `step!`
  and no saves finds a leak only at its next save. A field that leaves its bounds gets one
  warning that names the field, the value and the site. Under `ExplicitEuler` the run ends
  with `ReturnCode.Unstable`, since its substep count holds only inside the bounds. Under the
  implicit solvers the run goes on, since the bounds set only the solve's counts and the
  solve checks its own steps (the Newton check, the shift clamp; both warn). `CrankNicolson` and `BDF2` can undershoot a bound
  by a few percent; `lower_bound = lo`, the low end of the bounds, clips each substep there.
- `[lattice_storage = Float16 | Float32 | Float64]` (fields): the field's own array type,
  whatever the state type `T` of the problem. Its kernels compute in the field solver's
  `compute_type` (default: `T`) and round once at each store. A Float32 problem with
  `c(..) = 0.0 [lattice_storage = Float64]` and `field_solver = ExplicitEuler(; compute_type = Float64)`
  steps `c` exactly as a Float64 problem does, while the CPM stays in Float32. A Float16 field
  takes every field solver; an implicit solver solves it in `T` and rounds each update to
  Float16.
- `[lattice_level = Coarse(k)]` (fields): the field lives on the lattice coarsened by `k` (a
  power of two) on every axis. Each node of the coarse grid is a block of `k` sites per axis,
  and the field's array has one value per node. Every axis of the lattice must have a size
  that `k` divides. The field's equation, its conditions and its solver run on the coarse grid,
  with the spacing `k h`. A CPM read of the field at a site reads the node of the site's
  block, so `integral(c) / volume` is the cell's average over its sites. The fine reads in
  the field's terms are folded over each node's block:
  - Every fine read folds by one rule: `kind`, any integer, real or `Bool` input, an input
    bound to a CPM value (`isP => kind == P`, `r => R[kind]`, `vol => volume[owner]`), and a
    field of the lattice. A condition used as a number is its mean over the block: on a block
    a quarter of whose sites are of kind P, `isP` and `kind == P` are both 0.25. So the node
    receives the block's total source, `isP + 0.5 * isQ` and `r` give the same rate, and
    `kind == medium` and `kind != medium` sum to 1. A bound input and its binding written
    out in the equation give the same value.
  - A mask whose condition reads fine values (`c ~ masked(kind == medium, v)`) blends. A
    node is masked, and holds `v`, only when the condition holds at every site of its block.
    On a block that the condition covers in part, the node holds the value of the block's
    free part: the sites where the condition is false. The field's equation folds each fine
    read over the free sites only, and on an irregular domain over the free sites inside it:
    an out-of-domain site is not a site where the equation holds, so it never enters a fold. On a block with 8 medium sites and 8 sites of kind P,
    `kind == P` is 1, not 0.5. The free volume `(1 - f) k^d` times a folded source is the
    fine sum of that source over the free sites, with `f` the masked fraction of the block, so
    no source of a free site is lost. The spatial operator is not a fine sum: it acts on the
    node values, so the flux through a face is the operator's, not the free children's. The
    masked sites hold `v`, and the mean of the block is `f v + (1 - f) c`.
  - A spatial operator acts on the node values: a free part exchanges with the free parts of
    its neighbors, and a masked neighbor gives `v`. A CPM read of the field at a site of a
    blended block reads the value of the free part, at a masked site too. When the mask
    moves, the free part keeps its value, and a site that the mask releases takes that value.
  - Two fields with complementary conditions, `masked(kind == medium, v)` and
    `masked(kind != medium, w)`, on a block that each condition covers by half: neither node
    is masked, and each holds the value of its own free part. On the fine grid, and with
    `Coarse(1)`, a site is masked or free, and the rule is the fine one.
  - A fine coefficient of a spatial operator (`DivKGrad(K, c)` with `K` reading fine values)
    takes the arithmetic mean of its fine values over the block, then the face mean. It is
    not a homogenized coefficient: where `K` varies inside a block, the arithmetic mean is
    larger than the block's effective conductivity.
  - A term that reads a fine field nonlinearly (`max(g - gT, 0)`, `g / (K + g)`,
    `r * g` for a field `g` of the lattice) is replaced by its mean over the block, with
    each fine value at its own site. The coarse field then receives the fine integral of the
    term.
  - A spatial operator reads its operand on the operand's own grid. In a row of another grid
    it still works: `D(u) ~ laplacian(c)` with a coarse `c` and a fine `u` reads the coarse Laplacian
    at the node of each site's block, and `D(c) ~ laplacian(g)` with a fine `g` and a coarse `c` reads
    the block mean of the fine Laplacian, the net flux through the faces of the block over its
    volume. It holds for `laplacian`, `DivKGrad` and `Advect`, in 2D, 3D and on a hexagonal lattice.
    PottsDynamics adds the aux field `L ~ laplacian(c)` on the grid of the operand for you, and the term is
    the same as writing it. Under an implicit solver it is a cross term: exact when the fields
    do not read each other in a loop, and warned, with the term as written, when they do.
- `[guess = g]` (cell and model variables): the starting point when
  `@initialization_equations` solve for the variable, see below. A variable with a guess and
  no value is written `r(cell), [guess = -1.0]`.

A vector variable `p(cell)[1:2] = [0.0, 0.0]` has components `p_1`, `p_2`; `p ~ …`, `Pre(p)`,
`dot`, `norm` and `normalize` work component-wise.

## Initial values that differ per cell or per site

A default is evaluated when the state is built (`PottsProblem(sys, op, tspan)`, or
`remake(prob; u0 = op)`). A value in the operating point replaces it. Besides numbers and
parameter expressions, two kinds of default give each entity its own value.

**A cell variable's default may draw `rand()` or `rand(set)`.** It is drawn once per cell
when the state is built, never during the run:

```julia
@parameters pp = 0.5
@variables clock(cell) =
    ifelse(kind == follower, ifelse(rand() <= pp, rand(0:74), -1.0), -1.0)
```

- Such a default may read parameters, kind tables, `kind` and `id`. It may not read
  `volume` or other variables.
- The draws have their own random stream per variable. Draw `k` of the default of `x` for
  cell `id` is `draw(RNGKey(seed, replica, repeat), 0, cell_entity(id, 1),
  stream_id("Potts.init.x"), k)`, with `k = 0, 1, …` in source order. For a vector
  variable, each component has its own stream (`Potts.init.pv_1`, `Potts.init.pv_2`), but
  `k` counts the draws of the whole default: in `pv(cell)[1:2] = [rand(), 2rand()]`,
  `pv_2` reads draw `k = 1` of its stream. Each value is a
  function of the problem's `seed`, `replica` and `repeat`, the cell and the parameters.
  So it is the same on the CPU and on every device, for any number of threads.
- The default is evaluated in `Float64`, with the problem's parameter values (in `T`),
  and stored in `T`. `rand()` is in (0, 1) in `Float64`. Stored in a `Float32` problem, a
  draw within about 3e-8 of 1 rounds to `1.0f0`, so a stored `rand()` is in (0, 1] there.
  Comparisons inside the default (`rand() <= pp`) are made in `Float64`, before rounding.
- The model's other draws keep their streams: adding a random default changes none of the
  run's other draws.
- `remake(prob; seed)`, `remake(prob; replica)` and `remake(prob; repeat)` without a
  `u0` (or with `u0 = nothing` or `missing`) draw these columns again at the new key, as a
  state built at that key holds them. Ensemble trajectories therefore each get their own
  draws. `prob.drawn` lists the drawn columns. It also holds a copy of the state as it
  was built, before the initialization (one more copy of the state in memory).
  - A column given in the operating point is never drawn again.
  - The redraw starts from that copy: it draws the columns again, then runs the remade
    problem's initialization (the masked conditions, a steady start, the aux fields, the
    integrals and the energy snapshots), as a state built at the new key does. This also
    holds for a remake that changes the field solvers or the discretization.
  - Values written in place into `prob.u0`, the drawn columns, the fields or any other
    array, are therefore lost on a redraw. To keep them, pass the state itself:
    `remake(prob; u0 = deepcopy(prob.u0), seed = 2)`. A state given as `u0` is never
    drawn again.
  - With a new `p` as well (`remake(prob; p = [:pp => 0.3], seed = 2)`), the drawn
    columns are drawn and the state initialized with the new parameter values. The other
    columns and the fields keep the values they were built with, including those whose
    defaults read a parameter (`w(cell) = 2c0`): pass `u0 = op` to evaluate every default
    again.
  - `remake(prob; p)` alone keeps the state.
- `remake(prob; u0 = op)` takes the parameters from `p`, not from `op`. A parameter in
  `op` with a value other than the remade problem's is an error: give it with
  `remake(prob; u0 = op, p = [:pp => 0.3])`. A parameter that `op` gives as an expression
  (`:pp => a0 / 11`) is evaluated as the constructor evaluates it. If the remade problem
  changes a parameter that the expression reads, that is an error too.
- In v0.5 a model with `@create` or `@convert_sites` cannot have a random default: a cell
  made during the run takes its declared default in the run's kernels, where it cannot be
  drawn yet (planned for 0.6). `randn()`, a random default on a `::CellRef` variable, and a
  random default of a variable that `@initialization_equations` read (directly, through
  the rate of a `D(x)`, or through an algebraic variable) are also refused. So is an
  operating-point value of an algebraic variable whose definition reads a drawn variable:
  give that variable in the operating point too.

**A site variable's default may read `position`**, the site's coordinates (1-based, with
the lattice spacing and the hexagonal embedding), and parameters:

```julia
@variables cue(site) = position[2] - 1.0
```

A site variable that is cleared on ownership change needs a number as its default.

## Initialization equations: `@initialization_equations`

Some initial values follow from others: a target volume twice the starting volume, a
protein level at its steady state, a variable that makes an algebraic quantity start at a
given value. `@initialization_equations` states them as equations, in ModelingToolkit's
syntax (MTK's `initialization_eqs`), and PottsDynamics solves them for every cell when the problem is
built, before the first MCS:

- An equation is `lhs ~ rhs`, explicit or implicit, linear or nonlinear. It reads the cell's
  own variables (bare), its built-ins `volume`, `id` and `kind`, parameters, kind tables at
  the cell's own kind (`g[kind]`), model variables, and `D(x)` of a cell or model ODE
  variable `x`, its rate at the start (`D(x) ~ 0` is a steady start).
- A variable declared **without a value** (`Vt(cell)`) is solved for when an equation of its
  scope names it; otherwise it starts at 0.0, as before. A **written value**, `= 0.0`
  included, or a value in the operating point fixes the variable, as in ModelingToolkit.
- Every solved variable needs exactly one equation: too many conditions ("overdetermined",
  for example a fixed variable that an equation also determines) and too few
  ("underdetermined") are errors naming a variable.
- Every result is checked against the equations, each to a residual small against the size
  of its terms, so small and large scales are solved alike. Equations without a solution
  for a cell (`k * x ~ volume` with `k = 0`, or `a + b ~ volume` with `a + b ~ volume + 1`)
  and equations that do not determine the variables uniquely (`a + b ~ volume` with
  `2a + 2b ~ 2volume`: their Jacobian is singular at the solution) are errors naming the
  cell and the variables; neither a least-squares answer nor the guess is returned. A root
  where the terms vanish (`sin(v) ~ 0` at `π`) passes on its Newton correction instead. A
  root of multiplicity `m` is solved only to about `eps^(1/m)`: about `1e-8` for a double
  root (`(v - 1)^2 ~ 0`), `1e-5` for a triple one; at 0, where its terms vanish too
  (`v^3 ~ 0` from `guess = 1.0`), it cannot be told from a miss and is refused. Equations
  flat around the result (`max(v, 1000) ~ 1000` from `v = 1`, `clamp`, `floor`) do not
  determine it and are refused, and so are equations whose terms are so much larger than
  the variable that Float64 cannot resolve it (`v + 1e15 ~ 1e15 + volume`).
- A guess may be an expression of parameters (`[guess = g0]`), evaluated with the problem's
  parameter values.
- A nonlinear equation is solved from the variable's guess (`[guess = g]`, else 0.0), which
  picks the root: `r^2 ~ volume` gives `-√volume` with `guess = -1.0`. Without a guess,
  an equation symmetric in the variable such as `r^2 ~ volume` fails: its Jacobian is zero at
  0.0, so the solve cannot start. Give such variables a guess.
- An equation that reads no cell quantity is a model equation. The model is initialized first,
  and cell equations read its values.
- An operating-point value for an algebraic variable (`y ~ expr` in `@equations`) is the
  condition `y ~ value`, so the variables of its definition are solved for.
- Initialization runs when the problem is built and again on `remake(prob; u0 = map)`. A
  saved state passed as `u0` keeps its values. `remake(prob; p = …)` changes parameters
  only: it neither initializes again nor re-evaluates written values such as `w(cell) = c0`,
  so pass `u0 = map` as well when the start depends on the new parameters. Daughter cells
  are not initialized.
- Initialization adds to the first problem of a session, beyond the same model without it,
  about 0.05 s for explicit equations, 0.1–0.15 s for one nonlinear or a linear system, and
  0.25–0.45 s for coupled nonlinear equations mixed with explicit ones and steady ODE starts
  (measured on an Apple M-series laptop); later problems pay a few milliseconds, plus about
  2 µs per cell.
- Equations read one cell (or the model). Reads of another cell (`x[j]`), neighbor gathers,
  folds over cells, and site, field and link variables are errors for now.

```@example vars
using PottsDynamics
using PottsDynamics.Layouts

@potts_model Initialized begin
    @kinds medium cell
    @parameters begin
        α = 0.1
        κ = 0.5
    end
    @variables begin
        V_target(cell)
        p(cell)
        r(cell), [guess = -1.0]
    end
    @lattice Lattice((30, 30))
    @energy cells(cell) => (volume - V_target)^2
    @equations D(p) ~ α * volume - κ * p
    @initialization_equations begin
        V_target ~ 2volume                # explicit
        D(p) ~ 0                          # steady start: p = α volume / κ
        r^2 ~ volume                      # the root picked by the guess
    end
    @sweep Metropolis(; temperature = 8.0)
end

@named initialized = Initialized()
σ = zeros(Int32, 30, 30); σ[5:8, 5:8] .= 1; σ[15:17, 15:17] .= 2
prob = PottsProblem(initialized, [ownership => σ, kind => [:cell, :cell]], (0, 10))
integ = init(prob, SequentialCPM(); save_everystep = false)
(V_target = integ[:V_target], p = integ[:p], r = integ[:r])
```

Each scope's equations are a ModelingToolkit system:
[`PottsDynamics.initialization_system(mtkcompile(sys), :cell)`](@ref PottsDynamics.initialization_system)
(`:model` for the model) is a complete `System` whose `initialization_equations` are the
equations as written, with the variables they name as unknowns and inputs such as `volume`
as parameters. PottsDynamics builds MTK's `InitializationProblem` of each scope once per problem and
solves it for every cell.

## Reading variables inside a model

What a name means depends on where it is read:

- In a **cell** context (a `cells(…)` energy term, a cell update, a division rule), a
  bare cell variable `x` is the value of the current cell, and `x[c]` of cell `c`
  (`x[owner[s]]` for the owner of site `s`).
- In a **site** context (a `sites` term, a site update, a field equation), a bare site or
  field variable is the value at the current site, `kind` the kind of its owner.
- In a **copy** context (drives, constraints, on-copy updates), sites are `source` and
  `target` and cells `new` and `old`: `c[target]`, `x[new]`, `kind[old]`.
- In a **contact** term, `x` and `neighbor(x)` are a site variable's values on the two sides of the
  pair.

```@example vars
using PottsDynamics

@potts_model Scopes begin
    @kinds medium cell
    @variables begin
        mark(site) = 0.0, [clear_on_ownership_change = true]
        age(cell) = 0.0
        ncells(model) = 0.0
        pol(cell)[1:2] = [1.0, 0.0]
    end
    @lattice Lattice((30, 30); neighborhood = Moore(1))
    @energy begin
        cells(cell) => (volume - 25.0)^2
        contacts => 8.0 * (kind != neighbor_kind)
    end
    @on_copy mark[target] ~ 1.0                       # copy scope: a site written
    @after_mcs begin
        age += 1                                       # cell scope
        ncells ~ count(true for c in cells)            # model scope: a population fold
        pol ~ normalize(Pre(pol) .+ [0.0, 0.1])        # a vector, component-wise
    end
    @sweep Metropolis(; temperature = 8.0)
end

@named scopes = Scopes()
op = layout(Tiling((5, 5); region = (6:25, 6:25), spacing = 1, kinds = [:cell]), scopes)
sol = solve(PottsProblem(scopes, [op; :age => 10.0], (0, 20)), SequentialCPM(); save_everystep = false)
(age = sol[:age][end][1], ncells = sol[:ncells][end], marked = count(>(0), sol[:mark][end]),
 pol = (sol[:pol_1][end][1], sol[:pol_2][end][1]))
```

## Built-in quantities

These names are always available where they make sense:

| Name | Meaning | Where |
|---|---|---|
| `volume`, `surface` | sites of the cell; bonds to other owners | cell |
| `kind`, `id`, `generation` | kind, number and generation of the cell | cell |
| `major_length`, `minor_length` | length of the cell's long and short axes (`minor_length` is experimental), from its moment tensor (`4√λ` in 2D, `2√(5λ)` in 3D) | cell scope; cell, link, angle and `interfaces` terms; contact and site terms only through `lag(major_length[owner], k)` or a population fold ([Lags in energies](@ref lag-in-energies)); `major_length[c]` in drives |
| `eccentricity` (experimental) | `√(1 − λ_min/λ_max)` of the moment tensor: 0 round, towards 1 long (in 2D computed in a stable form from the exact moment sums, so a round cell gives exactly 0 and `Float32` keeps its precision near 0) | cell scope; cell, link, angle and `interfaces` terms; contact and site terms only through `lag(eccentricity[owner], k)` or a population fold ([Lags in energies](@ref lag-in-energies)); `eccentricity[c]` in drives |
| `orientation` (experimental) | angle of the long axis to the x axis, in `(−π/2, π/2]` (2D only; write terms in `2θ`) | cell scope; cell, link, angle and `interfaces` terms; contact and site terms only through `lag(orientation[owner], k)` or a population fold ([Lags in energies](@ref lag-in-energies)); `orientation[c]` in drives |
| `polar_moment` (experimental) | `Σ \|x − x̄\|²` over the cell's sites, the second polar moment about the centroid (in 2D, the moment of inertia about the axis normal to the plane) | cell scope; cell, link, angle and `interfaces` terms; contact and site terms only through `lag(polar_moment[owner], k)` or a population fold ([Lags in energies](@ref lag-in-energies)); `polar_moment[c]` in drives |
| `euler`, `euler(; adjacency = :full)` | Euler characteristic of the cell (see [below](@ref "Euler characteristic")) | cell; `euler[c]`, `euler(c; adjacency)` in drives |
| `centroid(k)` | coordinate `k` of the centroid | cell (not energies) |
| `integral(x)` | sum of the site expression `x` over the cell's sites | cell (not energies, drives, constraints or on-copy updates) |
| `integral(x; over = cluster)` | sum of the site expression `x` over the sites of the cell's compartment cluster (its alive members); `volume`, `kind` in `x` are each site's owner's | as `integral(x)` |
| `centroid(c, k)`, `separation(a, b)` | another cell's centroid; the minimum-image centroid difference (see [Cell references](@ref manual-references)) | between sweeps, and in drives as the centroids before the copy (not energies, constraints or on-copy updates) |
| `minimum_image(d, k)` | `d` wrapped to the image nearest 0 on axis `k` | everywhere (square lattices) |
| `owner`, `kind`, `position` | owner, its kind, coordinates (`position[1]`) of a site | site |
| `neighbor_kind`, `neighbor_owner`, `weight` | the other side of a contact pair, the neighborhood weight | contacts |
| `source`, `target`, `new`, `old` | the sites and cells of a copy | drives, constraints, on-copy |
| `direction[k]`, `position[target][k]` | the copy's source→target offset (minimum image on periodic axes), a copy site's coordinates | drives, constraints, on-copy |
| `displacement(c, k)` | shift of cell `c`'s centroid along `k` if the copy is accepted | drives, on-copy |
| `a`, `b`, `distance` | the two cells of a link, their centroid distance | links, link rules |
| `mcs` | the number of completed MCS | updates, equations, rules, drives, constraints, on-copy (not energies) |
| `time` | the time, `mcs × mcs_duration` | equations, drives, constraints, on-copy (not energies, updates or rules) |
| `lag(x, k)`, `window_mean(x, n)` | `x` at the end of the MCS `k` back; the mean over the last `n` MCS. `x` reads variables, `volume`, `surface` and the moment descriptors ([Updates](@ref manual-updates), [Lags in energies](@ref lag-in-energies)) | energies, updates, equations, rules (not drives, constraints or on-copy) |
| `cluster`, `cluster_volume`, `cluster_surface` | compartments (see [Energy](@ref manual-energy)) | cell |

### Euler characteristic

`euler` is the Euler characteristic χ of the cell's sites, exact after every copy, like
`volume` and `surface`. In 2D it is pieces minus holes: a disc reads 1, a ring 0, two
separate pieces 2. In 3D it is pieces minus tunnels plus cavities: a solid ring reads 0 and
a hollow ball 2.

```julia
@energy begin
    cells(epithelium) => λ_hole * (1 - euler)          # a penalty per hole of a one-piece cell
    cells(cyst) => λ * (euler(; adjacency = :full) - 2)^2
end
@drive copy => μ * euler[old]                          # before-values in copy scope; the medium reads 0
@observed χ(cell) ~ euler
```

The `adjacency` keyword says which sites are connected:

- `:face`, the default: sites sharing an edge (2D) or a face (3D). The holes are read with full adjacency.
- `:full`: sites sharing any corner. The holes are read with face adjacency.

So four sites round an empty center, touching only at corners, read `euler = 4` (four
pieces) and `euler(; adjacency = :full) = 0` (one ring). A hexagonal lattice has one
adjacency, and both forms give the same value.

On a periodic axis χ is that of the cell on the torus. A cell that wraps round the axis
counts the cycle as a hole: a band round a periodic 2D lattice reads 0, as does a rod
through a periodic 3D axis. Out-of-domain sites are background, so a pocket against a
closed wall is not a hole. A periodic axis must have length 2 or more: on a periodic axis
of length 1 the target's neighbors wrap onto the target itself, so building a problem that
reads `euler` on such a lattice is an error (make the axis closed, or longer).

A model that reads `euler` anywhere, an observable included, tracks one `Int32` column per
adjacency it reads (`u.cell.euler`, `u.cell.euler_full`). The column costs a read of the
target's 8, 6 or 26 neighbors per accepted copy and per ΔH. A model that never names
`euler` has no column and no code.
