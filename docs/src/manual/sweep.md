# [Sweep: `@sweep`](@id manual-sweep)

`@sweep` sets how copy attempts are accepted and how long an MCS lasts:

| Form | Meaning |
|---|---|
| `Metropolis(; temperature = T)` | accept if ``\Delta H \le 0``, else with probability ``e^{-\Delta H/T}`` |
| `Barker(; temperature = T)` | accept with probability ``1/(1 + e^{\Delta H/T})`` |
| `temperature = Tk[kind]` | a temperature per kind (or any cell expression); the copy uses `combine` of the source and target cells' values, and the medium never contributes |
| `combine = min` | how the two temperatures combine (default `min`); a named function or a callable struct, not an anonymous function (below) |
| `offset = ε` | shift ``\Delta H`` to ``\Delta H - \varepsilon`` in either law: Metropolis accepts if ``\Delta H \le \varepsilon``, else with probability ``e^{-(\Delta H - \varepsilon)/T}``; Barker with probability ``1/(1 + e^{(\Delta H - \varepsilon)/T})``. Morpheus's yield `Y` is `offset = -Y` |
| `mcs_duration = 0.5` | the time one MCS represents, for equations (default 1) |
| `attempts = 2` | copy attempts per mobile site in one MCS (default 1) |

`@sweep` checks four of these when the model is built, and throws an `ArgumentError` otherwise:

- `offset` must be finite. NaN and ±Inf are rejected.
- `mcs_duration` must be a positive, finite number. NaN, ±Inf, 0 and negative values are
  rejected, as are values that are not numbers and a symbolic parameter: the duration
  belongs to the sweep, not to the model's parameters, so it cannot be changed with
  `remake`. Build a new system to change it.
- `attempts` must be an integer of at least 1. To split the attempts of one MCS into
  passes with other phases between them, use `@schedule repeat(n, sweep(fraction = 1//n),
  …)` (below); it keeps `N` attempts per MCS.
- `combine` must be a named function or an instance of a callable struct. An anonymous
  function (`(a, b) -> (a + b) / 2`), a closure, or a function defined inside another
  function is rejected: its compiler-generated name changes between Julia sessions, so a
  checkpoint saved in one session would not load in the next. Define the function at the
  top level, or use a callable struct to carry parameters:

```julia
amean(a, b) = (a + b) / 2                 # combine = amean

struct Mix                                # combine = Mix(0.7)
    w::Float64
end
(m::Mix)(a, b) = m.w * a + (1 - m.w) * b
```

A wrapper is checked through: `min ∘ max` is accepted, while `Base.Fix2((a, b) -> a, 1)` or a
callable struct whose field holds an anonymous function is rejected. A named function is
identified by its module path and name, not its body, so redefining it under the same name
between saving and loading a checkpoint is not detected. Functions defined in a Pluto notebook
or inside a module are identified by that module path too, so a Pluto workspace function's
checkpoint does not reload in another notebook session, and the same function defined in a
script and in a module fingerprints differently.

`attempts = k` makes `k` copy attempts per mobile lattice site in the sweep of each MCS, so
one MCS is `k · N` copy attempts (`sol.stats.attempts` counts them). The other phases still
run once per MCS, and time advances one MCS (`mcs_duration`). This is not the same as `k`
MCS of `attempts = 1`, which also run the fields, updates, lifecycle and saving `k` times.
A paper that counts `n` attempts per site as one step can use `attempts = n`: one MCS is
then one paper step, and drives, equations and `@after_mcs` updates run once per paper
step. At `T ≤ 0` ties are accepted with probability ½, as in CompuCell3D, and with
probability `min(R, 1)/2` under `MetropolisHastings` (`R` its proposal ratio).

## [The order of one MCS: `@schedule`](@id manual-schedule)

`@schedule fields, sweep` is public. Every other form of `@schedule` is experimental: it
can change in a 0.x release (see [Experimental API](@ref experimental-api)).

One MCS runs its phases in this order:

| Phase | What runs |
|---|---|
| `before_mcs` | `@before_mcs` updates |
| `sweep` | the copy attempts |
| `after_mcs` | `@after_mcs` updates |
| `fields` | the fields of `@fields` (their `PDESystem` equations) |
| `components` | cell and model ODEs, discrete components, `@link`/`@unlink` |
| `operators` | (none yet) |
| `lifecycle` | `@divide` rules |
| `end_mcs` | history (`lag(x, k)`), derived quantities, then callbacks and saving |

`@schedule` lists phases in another order, for models whose paper steps the field before
the cells move (`@schedule fields, sweep`):

- Listed phases run in the listed order. Each unlisted phase goes right after the last
  placed phase that precedes it in the default order (first if none), so `@schedule
  fields, sweep` runs `before_mcs, fields, sweep, after_mcs, components, …`, and a schedule
  that lists phases in their default relative order is no schedule at all, bit for bit.
- `end_mcs` is always last; `before_mcs` must precede `sweep` and `after_mcs` must follow
  it. An unknown name, a name listed twice or a broken rule is an error naming the phase.
- Every phase reads current values in any order: integrals (`integral(x)`) are refreshed
  after each phase that moves cells (the sweep, a lifecycle that divides) and after each
  update that writes their operand, before the next phase that reads them.
- The order is part of the model (its fingerprint): a checkpoint does not cross orders.
- Reordering costs nothing on any backend: `step!` is one fold over a static tuple of the
  phases. A phase that runs on the host (an `Adaptive` ODE solver) costs one device↔host
  round trip per MCS wherever the schedule puts it.

`repeat(n, sweep(fraction = 1//n), …)` in `@schedule` interleaves phases within an MCS:
`@schedule repeat(4, sweep(fraction = 1//4), fields)` runs a quarter of the copy attempts,
then the fields over a quarter of the MCS, four times.

- Each pass makes its own share of the MCS's copy attempts: with `SequentialCPM` the
  attempts `(j−1)·N÷n+1 … j·N÷n` of the `N`, with `CheckerboardCPM` the block phases
  `(j−1)·P÷n+1 … j·P÷n` of the MCS's `P` (so `n` must divide `P`: `parts^d · switches`,
  64 by default in 2D and 3D). With nothing between the passes, the copies are exactly those
  of one plain sweep (on the CPU when the phases run inline).
- Fields inside the repeat step `mcs_duration / n` per pass (their substep count follows).
- A repeat holds the sweep, `fields`, `after_mcs`, `operators` and `@convert_sites` passes;
  at most one repeat. `SequentialCPM(; skip_interior = true)` cannot split a sweep.

```@example sweep
using PottsDynamics
using PottsDynamics.Layouts
using PottsDynamics.Fields

@variables c(..) = 0.0 incell(..)::Bool [input = true]
C = c(t, x, y)
signal = PDESystem([Differential(t)(C) ~ 0.2 * laplacian(C) + 0.1 * incell(t, x, y) - 0.05 * C], [],
    lattice_domain(t, (x, y), (20, 20)), [t, x, y], [C, incell(t, x, y)], []; name = :signal)

@potts_model FieldFirst begin
    @kinds medium cell
    @lattice Lattice((20, 20); neighborhood = Moore(1))
    @energy Volume(cell; target = 16.0, strength = 1.0)
    @fields c = signal (incell => kind == cell)
    @drive copy => -5.0 * (c[target] - c[source])
    @schedule fields, sweep
    @sweep Metropolis(; temperature = 4.0)
end

@named ff = FieldFirst()
σ = zeros(Int32, 20, 20); σ[8:11, 8:11] .= 1
sol = solve(PottsProblem(ff, [ownership => σ, kind => [:cell]], (0, 10); field_solver = ExplicitEuler(substeps = 2)),
    SequentialCPM(); save_everystep = false)
sol.retcode
```

## Choosing an acceptance law

Without an offset, Metropolis and Barker accept a copy and its reverse in the Boltzmann
ratio ``e^{-\Delta H/T}``. The neighbor-copy proposal is not symmetric, so neither law
samples the Boltzmann distribution exactly: the
[Hastings correction](@ref manual-algorithms-proposal-laws) does. The correction is an
algorithm choice, `SequentialCPM(; acceptance = MetropolisHastings())`, and
`@sweep MetropolisHastings(…)` is an error. Metropolis and Barker differ in their dynamics:

- Barker accepts a neutral copy (``\Delta H = 0``) with probability ½; Metropolis accepts
  all of them. For every ``\Delta H``, Barker accepts with at most the probability of
  Metropolis (Peskun, 1973), so Metropolis mixes faster.
- Fluctuations, diffusion and sorting therefore run slower per MCS under Barker. MCS times
  from a paper are comparable only under the same law: for a reproduction, use the paper's
  law. With integer contact energies ``\Delta H = 0`` is common, so the difference shows in
  practice.
- At ``T \le 0`` the two laws coincide: both accept ``\Delta H < 0`` and half the ties
  (with an offset, ``\Delta H < \varepsilon`` and half of ``\Delta H = \varepsilon``).
- Barker's acceptance is smooth in ``\Delta H``, which matters for gradient-based methods
  through the stochastic dynamics (e.g. StochasticAD.jl). This is a research direction, not a
  feature of PottsDynamics.jl.

The `acceptance` keyword of the algorithm overrides the model's law, so one problem runs
under both:

```@example sweep
using PottsDynamics

@potts_model Sorting begin
    @kinds medium dark light
    @parameters J[kind, kind] = [0 16 16; 16 2 11; 16 11 14]
    @lattice Lattice((40, 40); neighborhood = Moore(1))
    @energy begin
        Volume(dark, light; target = 25.0, strength = 1.0)
        Adhesion(J)
    end
    @sweep Metropolis(; temperature = 10.0)
end

@named sorting = Sorting()
op = layout(Tiling((5, 5); region = (11:30, 11:30), spacing = 0, kinds = [:dark, :light]), sorting)
prob = PottsProblem(sorting, op, (0, 50); seed = 1)
ratio(law) = (sol = solve(prob, SequentialCPM(; acceptance = law); save_everystep = false); sol.stats.accepted / sol.stats.attempts)
(metropolis = ratio(Metropolis()), barker = ratio(Barker()))
```

## A temperature per kind

A kind table gives each kind its own temperature; `combine = max` lets the hotter cell of a
copy set the temperature.

```@example sweep
@potts_model TwoTemperatures begin
    @kinds medium calm busy
    @parameters Tk[kind] = [0.0, 2.0, 20.0]
    @lattice Lattice((40, 40); neighborhood = Moore(1))
    @energy begin
        Volume(calm, busy; target = 25.0, strength = 1.0)
        contacts => 8.0 * (kind != neighbor_kind)
    end
    @sweep Metropolis(; temperature = Tk[kind], combine = max)
end

@named twotemps = TwoTemperatures()
op = layout(Tiling((5, 5); region = (11:30, 11:30), spacing = 2, kinds = [:calm, :busy]), twotemps)
prob = PottsProblem(twotemps, op, (0, 50); seed = 1)
sol = solve(prob, SequentialCPM(); save_everystep = false)
sol.stats.accepted / sol.stats.attempts                     # the fraction of accepted attempts
```

`sol.stats` counts the MCS, attempts and accepted copies of a run.

## A temperature per cell

A temperature can also be a cell variable, so it changes during a run. Here mature cells
freeze from MCS 25 on: their `T_cell` drops to 0, while stem cells keep `T_cell = -1`,
which means "use the kind's value". This is CompuCell3D's per-cell fluctuation amplitude,
where −1 means "use the type's value":
`temperature = ifelse(T_cell >= 0, T_cell, Tk[kind])`.

```@example sweep
@potts_model Freezing begin
    @kinds medium stem mature
    @parameters Tk[kind] = [0.0, 10.0, 10.0]
    @variables T_cell(cell) = -1.0
    @lattice Lattice((40, 40); neighborhood = Moore(1))
    @energy begin
        Volume(stem, mature; target = 25.0, strength = 1.0)
        contacts => 8.0 * (kind != neighbor_kind)
    end
    @after_mcs T_cell ~ ifelse(kind == mature && mcs >= 25, 0.0, T_cell)
    @sweep Metropolis(; temperature = ifelse(T_cell >= 0, T_cell, Tk[kind]))
end

@named freezing = Freezing()
op = layout(Tiling((5, 5); region = (11:30, 11:30), spacing = 2, kinds = [:stem, :mature]), freezing)
sol = solve(PottsProblem(freezing, op, (0, 50); seed = 1), SequentialCPM(); save_everystep = false)
(start = sol[:T_cell][1], finish = sol[:T_cell][end])
```

With the default `combine = min`, every copy that involves a frozen cell runs at ``T = 0``.

