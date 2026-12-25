# [Tutorial 3: growth, division and death](@id tutorial-growth)

This tutorial builds a growing colony from one cell. Tissues grow because cells grow and
divide. They shrink because cells die. You will learn:

- how to give each cell its own state with a `cell` variable;
- how to update cell state every MCS (Monte Carlo step) with `@after_mcs` and `Pre`;
- how to divide cells with `@divide`, and what happens to the daughters' state;
- how to make cells die, and how to extend a model with `@extend`.

```@example growth
using PottsDynamics, PottsModels, CairoMakie
using PottsDynamics.Layouts
CairoMakie.activate!(type = "png") # hide
nothing # hide
```

## The growing monolayer

The OpenVT *growing monolayer* benchmark starts from one cell. Each cell's target volume
grows steadily. A cell that has reached twice the initial volume divides along a random
plane.

This is the model with the parameters of the benchmark's Artistoo implementation. It is
the shipped constructor `OpenVTGrowingMonolayer`. Only the lattice is smaller (benchmark:
400×400; here: 80×80), and the run is shorter. This tutorial uses that 2024 set as a
lighter teaching example. The benchmark's reference model is `OpenVTReferenceMonolayer`
(the manuscript's Table S1, [Paper models](@ref model-openvt)).

```@example growth
@potts_model GrowingMonolayer begin
    @kinds medium cell
    @parameters begin
        A₀ = 25.0                               # initial (and daughter) target volume
        λ = 20.0                                # volume constraint strength
        τ = 84.0                                # MCS for the target volume to grow by A₀
        β = 0.0                                 # contact inhibition threshold (0: none)
        T = 20.0
        J[kind, kind] = [0.0 20.0; 20.0 20.0]   # no net adhesion
    end
    @variables V_target(cell) = A₀
    @lattice Lattice((80, 80); boundary = Closed(), neighborhood = Moore(1))
    @neighborhoods proposal = Moore(1)
    @energy begin
        cells(cell) => λ * (volume - V_target)^2
        contacts => J[kind, neighbor_kind]
    end
    @after_mcs V_target ~ ifelse(volume >= β * Pre(V_target), Pre(V_target) + A₀ / τ, Pre(V_target))
    @divide cells(cell) when = volume >= 2A₀, along = RandomPlane(), V_target => A₀
    @sweep Metropolis(; temperature = T)
end
nothing # hide
```

The new pieces:

- `@variables V_target(cell) = A₀` gives **every cell** its own target volume, starting at
  `A₀`. The energy reads it like `volume`: each cell is pulled towards its own target.
- `@after_mcs` runs equations at the end of every MCS. The left side is the new value.
  `Pre(V_target)` is the value before the update. So the target grows by `A₀/τ` per MCS,
  as long as `volume >= β * Pre(V_target)` (with `β = 0`, always).
- `@divide cells(cell) when = …, along = …, rules…` acts at the end of the MCS. It divides
  every cell of kind `cell` whose condition holds. `RandomPlane()` cuts along a uniformly
  random line through the centroid. `V_target => A₀` resets the target of **both**
  daughters. State without a rule is copied to both.

`openvt_monolayer_state` places one square cell of volume `A₀` at the center:

```@example growth
@named monolayer = GrowingMonolayer()
start = openvt_monolayer_state(; lattice = (80, 80))
prob = PottsProblem(monolayer, start, (0, 420); seed = 1, capacity = 200)
sol = solve(prob, SequentialCPM(); saveat = 6)
fig, ax, plt = pottsplot(sol; index = 1, figure = (; size = (420, 420)))
record(fig, "growth_monolayer.mp4", eachindex(sol.t); framerate = 12) do i
    plt.index = i
end
nothing # hide
```

```@raw html
<video src="../growth_monolayer.mp4" controls autoplay loop muted playsinline width="420"></video>
```

`capacity` is the number of cell slots that the state reserves. Every division takes a new
slot. The capacity is set when the problem is built: `remake` cannot change it. For more
slots, build a new `PottsProblem` with a larger `capacity`. This is fast, because the
model's code is reused (no recompilation).

The written-out model is the shipped one: the same seed gives the same run, site for
site. The result `true` below shows it.

```@example growth
shipped = OpenVTGrowingMonolayer(; name = :openvt, lattice = (80, 80))
sol_shipped = solve(PottsProblem(shipped, start, (0, 420); seed = 1, capacity = 200), SequentialCPM(); save_everystep = false)
ownership(sol_shipped.u[end]) == ownership(sol.u[end])
```

## Counting cells

Dividing cells take new cell numbers. A cell that disappears leaves its slot with volume 0
until a later division reuses it (see [Cell death](#Cell-death) below). So the live
cells are those with a positive volume:

```@example growth
ncells = [count(>(0), v) for v in sol[:volume]]
fig = Figure(size = (600, 300))
ax = Axis(fig[1, 1]; xlabel = "MCS", ylabel = "cells", yscale = log2)
lines!(ax, sol.t, ncells; label = "simulation")
lines!(ax, sol.t, 2 .^ (sol.t ./ 84); label = "doubling every τ = 84 MCS", linestyle = :dash)
axislegend(ax; position = :lt)
fig
```

The colony doubles about every `τ` MCS, as designed. `sol.stats.lifecycle.divisions`
counts the divisions of the run.

!!! note "Contact inhibition"
    The benchmark's inhibited runs set `β ≈ 0.9`: a cell squeezed below 90% of its target
    stops growing. Try `remake(prob; p = [:β => 0.9])` on a longer run. The effect appears
    once the colony is crowded.

## Cell death

The benchmark has no death, so we add it as an **extension** of the model. `@extend`
builds on a model: it takes all its sections and adds new ones. Here each living cell
starts dying with probability `p_death` per MCS. A dying cell's target volume drops to
zero, so the volume term squeezes it out:

```@example growth
@potts_model GrowthAndDeath begin
    @extend V_target, A₀, τ, β = base = GrowingMonolayer()
    @parameters p_death = 0.002
    @variables begin
        dying(cell) = 0.0
        deaths(model) = 0.0                       # cells that have started to die
    end
    @after_mcs begin
        dying ~ ifelse((Pre(dying) > 0) || (rand() < p_death), 1.0, 0.0)
        V_target ~ ifelse(Pre(dying) > 0, 0.0,
            ifelse(volume >= β * Pre(V_target), Pre(V_target) + A₀ / τ, Pre(V_target)))
        deaths ~ Pre(deaths) + count(true for c in cells if (dying > 0) && (Pre(dying) == 0))
    end
end
nothing # hide
```

- `@extend V_target, A₀, τ, β = base = GrowingMonolayer()` includes the base model and makes
  its names usable here. `base` is the variable (and the name) that holds the base model
  while the extension is built. The names before it are the base's names that the new
  sections use. The base's other names stay in the model, with their terms and updates,
  but the new sections cannot use them (see [Extending a model](@ref "Extending a model")).
- The new `@after_mcs` update of `V_target` **replaces** the base's (one equation per
  variable). `dying` is new.
- `rand()` is a uniform random number. It is drawn fresh for every cell at every MCS from
  the problem's seed.
- `deaths(model)` is one number for the whole model. Its update counts the cells that
  started dying in this MCS (a fold over the cells with a condition). It adds them up, so
  it counts every death of the run.
- In a fold over `cells`, a bare cell quantity is the value of the cell that the fold
  visits: `dying` in `count(true for c in cells if (dying > 0) && …)` is the `dying` of each
  cell `c` in turn. The name `c` only marks the fold: the body does not have to use it.

This extension starts from four cells (a `Tiling` layout, see [Tutorial 4](@ref
tutorial-layouts)). With four cells, the colony survives early deaths:

```@example growth
@named growth_death = GrowthAndDeath()
start4 = layout(Tiling((5, 5); region = (36:45, 36:45), kinds = [:cell]), growth_death)
prob_death = PottsProblem(growth_death, start4, (0, 420); seed = 1, capacity = 200)
sol_death = solve(prob_death, SequentialCPM(); saveat = 6)
fig, ax, plt = pottsplot(sol_death; index = 1, figure = (; size = (420, 420)))
record(fig, "growth_death.mp4", eachindex(sol_death.t); framerate = 12) do i
    plt.index = i
end
nothing # hide
```

```@raw html
<video src="../growth_death.mp4" controls autoplay loop muted playsinline width="420"></video>
```

```@example growth
alive = [count(>(0), v) for v in sol_death[:volume]]
fig = Figure(size = (600, 300))
ax = Axis(fig[1, 1]; xlabel = "MCS", ylabel = "cells")
lines!(ax, sol_death.t, alive; label = "alive")
lines!(ax, sol_death.t, sol_death[:deaths]; label = "deaths so far")
axislegend(ax; position = :lt)
fig
```

!!! note "How a cell dies"
    A cell is gone when it has no site left. Any rule that drives its volume to zero does
    it: a zero target, as here, or a contact term that makes the cell lose every copy. The
    dead cell's slot keeps volume 0 until a later division gives it to a daughter.
    So count deaths as they happen (as `deaths` does), not from the dead cells of a saved
    state.

    If cells must never disappear, add `@constraint no_extinction`. It forbids copies that
    would take a cell's last site.

!!! details "Advanced: more division rules"
    - `when` can use any cell quantity, `mcs` and `rand()`:
      `when = (clock > 75 + 50 * rand()) && (volume > V_max)`. Here `clock` is a cell
      variable of the model (`@variables clock(cell) = 0.0`, with an update that advances
      it), not a built-in.
    - `Every(n)` after the domain checks a rule only every `n` MCS:
      `@divide cells(cell) Every(10) when = …`.
    - `along` also takes `minor_axis()` (across the long axis, the default) or
      `major_axis()` (along the long axis). A plane can also be given by its normal
      vector: `normal = (1.0, 0.0)` cuts across the x axis.
    - State rules: `x => value` sets both daughters. `x => Halve()` halves the parent's
      value between them. Anything without a rule is copied.

    See [Lifecycle](@ref manual-lifecycle).

## What you learned

- `x(cell)` variables hold per-cell state. `@after_mcs x ~ f(Pre(x), …)` updates it.
- `@divide cells(k) when = …, along = …, x => value` divides cells and sets daughter state.
- Cells die by losing all their sites. `rand()` gives reproducible random events.
- `@extend` builds a new model on an existing one. An update of the same variable replaces
  the base's.

The benchmark's reference model, `OpenVTReferenceMonolayer` (Table S1), from one cell to
10⁴ cells:

```@example growth
Main.paper_run("openvt_monolayer", "../../") # hide
```

**See also:**

- [the OpenVT benchmark page](@ref model-openvt) for `OpenVTReferenceMonolayer`, the
  benchmark's reference model;
- [Tutorial 9](@ref tutorial-tumor-3d), a 3D tumor in which a nutrient controls growth and
  death.

Next, [Tutorial 4](@ref tutorial-layouts) builds initial states from layouts.
