# [Tutorial 3: growth, division and death](@id tutorial-growth)

One cell grows, divides, and becomes a colony. Then we let some of the cells die:

```@raw html
<video src="../growth_death.mp4" controls autoplay loop muted playsinline width="420"></video>
```

Growth needs memory: each cell keeps its own target volume and updates it every MCS (Monte Carlo
step). Division and death then follow from simple rules.

```@example growth
using PottsDynamics, PottsModels, CairoMakie
using PottsDynamics.Layouts
CairoMakie.activate!(type = "png") # hide
nothing # hide
```

## The growing monolayer

This is the OpenVT *growing monolayer* benchmark. The target volume of each cell grows steadily,
and a cell that reaches twice its first volume divides along a random plane:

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
    @variables V_target(cell) = A₀              # one target volume per cell
    @lattice Lattice((80, 80); boundary = Closed(), neighborhood = Moore(1))
    @neighborhoods proposal = Moore(1)
    @energy begin
        cells(cell) => λ * (volume - V_target)^2
        contacts => J[kind, neighbor_kind]
    end
    # at the end of every MCS, grow the target (β = 0: always)
    @after_mcs V_target ~ ifelse(volume >= β * Pre(V_target), Pre(V_target) + A₀ / τ, Pre(V_target))
    # at twice A₀, cut the cell in two and reset both targets
    @divide cells(cell) when = volume >= 2A₀, along = RandomPlane(), V_target => A₀
    @sweep Metropolis(; temperature = T)
end
nothing # hide
```

Two things to know:

- In `@after_mcs`, the left side is the new value and `Pre(V_target)` is the value before the
  update.
- `V_target => A₀` sets the target of **both** daughters. State without a rule is copied to both.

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

`capacity` is the number of cell slots that the problem reserves, and every division takes a new
one. For more slots, build a new `PottsProblem` with a larger `capacity`. That is fast, because
the compiled code is reused.

!!! note "This model ships with PottsModels"
    `OpenVTGrowingMonolayer` is the same model with the parameters of the benchmark's Artistoo
    implementation, on a 400×400 lattice. The benchmark's reference model is
    `OpenVTReferenceMonolayer` ([its page](@ref model-openvt)). The same seed gives the same run
    as ours, site for site:

    ```@example growth
    shipped = OpenVTGrowingMonolayer(; name = :openvt, lattice = (80, 80))
    sol_shipped = solve(PottsProblem(shipped, start, (0, 420); seed = 1, capacity = 200), SequentialCPM(); save_everystep = false)
    ownership(sol_shipped.u[end]) == ownership(sol.u[end])
    ```

## Counting cells

A cell that has lost all its sites keeps its slot, with volume 0, until a later division reuses it.
So count the cells with a positive volume:

```@example growth
ncells = [count(>(0), v) for v in sol[:volume]]
fig = Figure(size = (600, 300))
ax = Axis(fig[1, 1]; xlabel = "MCS", ylabel = "cells", yscale = log2)
lines!(ax, sol.t, ncells; label = "simulation")
lines!(ax, sol.t, 2 .^ (sol.t ./ 84); label = "doubling every τ = 84 MCS", linestyle = :dash)
axislegend(ax; position = :lt)
fig
```

The colony doubles about every `τ` MCS, as designed. `sol.stats.lifecycle.divisions` counts the
divisions of the run.

!!! note "Contact inhibition"
    The benchmark's inhibited runs set `β ≈ 0.9`: a cell squeezed below 90% of its target
    stops growing. Try `remake(prob; p = [:β => 0.9])` on a longer run. The effect appears
    once the colony is crowded.

## Cell death

The benchmark has no death, so add it as an **extension**: `@extend` takes all the sections of a
model and adds new ones. Each living cell starts to die with probability `p_death` per MCS. The
target volume of a dying cell drops to zero, so the volume term squeezes it out:

```@example growth
@potts_model GrowthAndDeath begin
    @extend V_target, A₀, τ, β = base = GrowingMonolayer()   # the names we use below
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

- **Names.** The extension can use only the base's names listed in `@extend`. The others stay in the
  model, with their terms and updates ([Extending a model](@ref "Extending a model")).
- **Updates.** The new update of `V_target` **replaces** the base's: one equation per variable.
- **Random numbers.** `rand()` is drawn fresh for every cell at every MCS, from the problem's seed.
- **Folds.** `count(true for c in cells if …)` visits every cell. Inside it, a bare `dying` is the
  `dying` of the cell being visited. The name `c` only marks the fold.

Start from four cells, so that the colony survives early deaths:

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
    A cell is gone when it has no site left. Count deaths as they happen, as `deaths` does. Slots
    with volume 0 in a saved state do not give the number, because a division can reuse them. If
    cells must never disappear, add `@constraint no_extinction`.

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

## The benchmark at full size

`OpenVTReferenceMonolayer`, the benchmark's reference model, from one cell to 10⁴ cells:

```@example growth
Main.paper_run("openvt_monolayer", "../../") # hide
```

## Next

[Tutorial 4](@ref tutorial-tumor-3d) puts fields, growth and death together in a 3D tumor, where a
nutrient decides which cells divide and which die.
