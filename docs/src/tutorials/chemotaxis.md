# [Tutorial 2: fields and chemotaxis](@id tutorial-chemotaxis)

Cells follow chemicals. In this tutorial they crawl up a gradient. Then they make the chemical
themselves and pull each other into clusters:

```@raw html
<video src="../chemotaxis_aggregation.mp4" controls autoplay loop muted playsinline width="420"></video>
```

A chemical is a **field**: a value at every site that obeys a partial differential equation. You
write the equation as a ModelingToolkit `PDESystem` and couple it to the cells with `@fields`.

```@example chemo
using PottsDynamics, CairoMakie
using PottsDynamics.Layouts
using PottsDynamics.Fields      # PDESystem, laplacian, lattice_domain, t, x, y
CairoMakie.activate!(type = "png") # hide
nothing # hide
```

## Make a gradient

A strip at the right edge makes the chemical, which diffuses and decays:

```math
\frac{\partial c}{\partial t} = D_c \nabla^2 c + s\,[x > 75] - k c
```

```@example chemo
Dt = Differential(t)
@parameters Dc = 1.0 s = 0.1 k = 0.001     # diffusion, production in the strip, decay
@variables c(..) = 0.0                     # the field, 0 at the start
C = c(t, x, y)
strip_field = PDESystem(
    [Dt(C) ~ Dc * laplacian(C) + s * (x > 75) - k * C],  # sites 76 to 80: site i has x = i - 0.5
    [],                                                  # edges: the same as the lattice's
    lattice_domain(t, (x, y), (80, 40)),                 # the size of the model's lattice
    [t, x, y], [C], [Dc, s, k]; name = :strip_field)
nothing # hide
```

Couple it to a model of one cell kind:

```@example chemo
@potts_model Gradient begin
    @kinds medium cell
    @parameters begin
        λ = 2.0
        V₀ = 25.0
        T = 8.0
        J[kind, kind] = [0 10; 10 8]
        χ = 0.0                             # chemotactic strength (off for now)
    end
    @lattice Lattice((80, 40); boundary = (Closed(), Periodic()), neighborhood = Moore(1))
    @energy begin
        cells(cell) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @fields c = strip_field                 # adds the field, and Dc, s and k as parameters
    @drive Chemotaxis(c; strength = χ)      # favors copies toward higher c
    @sweep Metropolis(; temperature = T)
end
nothing # hide
```

!!! note "Two sets of `@parameters` and `@variables`"
    Outside `@potts_model` they are ModelingToolkit's macros and make the symbols of the
    `PDESystem`. Inside, they are sections of the model. Below we run the outer ones again for a
    second field. That does not change `strip_field`.

Run it with 12 cells on the left, and plot the field at the end:

```@example chemo
@named gradient = Gradient()
start = layout(Scattered(12, (5, 5); region = (8:30, 1:40), kinds = [:cell], seed = 1), gradient)
prob = PottsProblem(gradient, start, (0, 1500);
    field_solver = ExplicitEuler(substeps = 8, lower_bound = 0.0), seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 25)

c_end = sol[:c][end]                        # the field at the last saved time, c_end[x, y]
fig = Figure(size = (600, 300))
ax = Axis(fig[1, 1]; xlabel = "x", ylabel = "c (mean over y)")
lines!(ax, 1:80, vec(sum(c_end; dims = 2)) ./ 40)
fig
```

The field takes at least 8 Euler steps per MCS (Monte Carlo step), and negative values are clipped
to 0. Without `substeps`, `ExplicitEuler()` chooses a stable count itself for an equation that is
linear in the field, as here. If the reaction is not linear (`- k * c^2`), give `substeps`
([which terms](@ref fields-solvers-bound)). If a field blows up to huge positive and negative values,
raise `substeps`.

One MCS advances the field by `mcs_duration`, 1 by default. So `Dc` is in squared site spacings
per MCS, and `k` is per MCS ([Sweep](@ref manual-sweep)).

!!! tip "Let a cell read the field"
    `integral(c) / volume` is the mean of `c` over a cell. Store it in a cell variable with
    `@after_mcs c_in ~ integral(c) / volume`. By default it reads the field of the MCS before.
    [Tutorial 4](@ref tutorial-tumor-3d) controls growth and death this way.

## Chemotaxis

`Chemotaxis(c; strength = χ)` adds a term to the energy change ``\Delta H`` of a copy from site
`source` into site `target`:

```math
\Delta H_\text{chem} = -\chi\,\big(c(\text{target}) - c(\text{source})\big)
```

So a cell that extends up the gradient lowers its energy. The term acts only when a cell gains
the site, not when the medium does. Switch it on:

```@example chemo
prob_chemo = remake(prob; p = [:χ => 300.0])
sol_chemo = solve(prob_chemo, SequentialCPM(); saveat = 25)
fig, ax, plt = pottsplot(sol_chemo; index = 1, figure = (; size = (600, 330)))
record(fig, "chemotaxis_gradient.mp4", eachindex(sol_chemo.t); framerate = 12) do i
    plt.index = i
end
nothing # hide
```

```@raw html
<video src="../chemotaxis_gradient.mp4" controls autoplay loop muted playsinline width="600"></video>
```

The cells crawl to the source on the right. The mean x-coordinate of their sites shows it.
`ownership(u)` is the matrix of cell numbers of a saved state:

```@example chemo
mean_x(u) = sum(x[1] for x in CartesianIndices(ownership(u)) if ownership(u)[x] != 0) / count(!=(0), ownership(u))
fig = Figure(size = (600, 300))
ax = Axis(fig[1, 1]; xlabel = "MCS", ylabel = "mean x of the cells")
lines!(ax, sol.t, mean_x.(sol.u); label = "χ = 0")
lines!(ax, sol_chemo.t, mean_x.(sol_chemo.u); label = "χ = 300")
axislegend(ax; position = :lt)
fig
```

### Writing the drive out

`Chemotaxis` is short for a `@drive` statement: a term that you add to ``\Delta H`` of one copy.
In it, `new` is the cell that gains the target site, and `old` is the cell that loses it (0 is the
medium). These two lines are the same drive:

```julia
@drive Chemotaxis(c; strength = χ)
@drive copy => ifelse(new != 0, -χ * (c[target] - c[source]), 0.0)
```

The written-out form is open to change. For example, `kind[new] == leader` as the condition limits
it to one kind. `Chemotaxis` has keywords for the common variants:

- `kinds = (leader,)`: only these kinds respond;
- `when = old == 0`: only extensions into the medium;
- `response = saturating(s)`: ``c/(s + c)``, a receptor that saturates.

!!! details "Check that the two forms are the same"
    Build the model with the written-out line and run both with one seed. The result `true` means
    that every site has the same owner:

    ```@example chemo
    @potts_model GradientByHand begin
        @kinds medium cell
        @parameters begin
            λ = 2.0
            V₀ = 25.0
            T = 8.0
            J[kind, kind] = [0 10; 10 8]
            χ = 300.0
        end
        @lattice Lattice((80, 40); boundary = (Closed(), Periodic()), neighborhood = Moore(1))
        @energy begin
            cells(cell) => λ * (volume - V₀)^2
            contacts => J[kind, neighbor_kind]
        end
        @fields c = strip_field
        @drive copy => ifelse(new != 0, -χ * (c[target] - c[source]), 0.0)
        @sweep Metropolis(; temperature = T)
    end

    @named by_hand = GradientByHand()
    function short(sys)
        start = layout(Scattered(12, (5, 5); region = (8:30, 1:40), kinds = [:cell], seed = 1), sys)
        prob = PottsProblem(sys, start, (0, 100); field_solver = ExplicitEuler(substeps = 8, lower_bound = 0.0), seed = 1)
        return solve(remake(prob; p = [:χ => 300.0]), SequentialCPM(); save_everystep = false)
    end
    ownership(short(by_hand).u[end]) == ownership(short(gradient).u[end])
    ```

    To see what a library drive expands to, print the model with `display(gradient)`.

## Cells that secrete

When the cells make the chemical themselves, chemotaxis pulls them together. A `PDESystem` cannot
see the cells. It reads an **input field** instead, here `secreting`, which is true or false at
every site:

```@example chemo
@parameters Dc = 1.0 s = 0.05 k = 0.005
@variables secreting(..)::Bool [input = true]
secretion = PDESystem([Dt(C) ~ Dc * laplacian(C) + s * secreting(t, x, y) - k * C], [],
    lattice_domain(t, (x, y), (80, 80)), [t, x, y], [C, secreting(t, x, y)], [Dc, s, k]; name = :secretion)
nothing # hide
```

In the model, `@fields` binds the input to an expression of the cells. PottsDynamics fills it at
every site once per MCS, before the field steps:

```@example chemo
@potts_model Aggregation begin
    @kinds medium cell
    @parameters begin
        λ = 2.0
        V₀ = 25.0
        T = 8.0
        J[kind, kind] = [0 10; 10 8]
        χ = 1000.0
    end
    @lattice Lattice((80, 80); boundary = Periodic(), neighborhood = Moore(1))
    @energy begin
        cells(cell) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @fields c = secretion (secreting => kind == cell)   # every site of a cell makes c
    @drive Chemotaxis(c; strength = χ)
    @sweep Metropolis(; temperature = T)
end

@named aggregation = Aggregation()
start = layout(Scattered(60, (5, 5); kinds = [:cell], seed = 1, gap = 2), aggregation)
prob = PottsProblem(aggregation, start, (0, 2000); field_solver = ExplicitEuler(substeps = 8, lower_bound = 0.0), seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 30)
nothing # hide
```

Color the sites by the field with `color = :c`. The cell outlines stay on top. The color range
covers every saved state, so a color keeps its meaning in the video:

```@example chemo
fig, ax, plt = pottsplot(sol; color = :c, index = 1, figure = (; size = (420, 420)))
record(fig, "chemotaxis_aggregation.mp4", eachindex(sol.t); framerate = 12) do i
    plt.index = i
end
nothing # hide
```

```@raw html
<video src="../chemotaxis_aggregation.mp4" controls autoplay loop muted playsinline width="420"></video>
```

Cells that happen to be close raise the chemical between them and pull each other into clusters.
The clusters grow by collecting more cells.

For one picture, leave out `index` and add a color bar:

```@example chemo
fig, ax, plt = pottsplot(sol; color = :c, figure = (; size = (480, 420)))
Colorbar(fig[1, 2], plt; label = "c")
save("aggregation.png", fig)
fig
```

`fieldplot(sol, :c)` draws the field without the cells ([Plotting](@ref manual-plotting)).

!!! details "Advanced: other bindings and several fields"
    A binding takes any expression of the site:

    - `kind == cell` selects sites by owner kind;
    - `volume[owner]` reads the volume of the cell that owns the site (a numeric input,
      declared without `::Bool`);
    - a kind-indexed parameter gives each kind its own coefficient: bind a numeric input
      to the table, `dk => δ[kind]`, and write `- dk * c` in the equation for a decay per
      kind;
    - a fold over the neighbors, such as `any(kind[n] == cell for n in VonNeumann(1)(site))`.

    One `PDESystem` can hold several fields that read each other. `@fields c, u = sys (…)`
    names them all.

    Every field takes the problem's `field_solver` (default `ExplicitEuler()`, the
    automatic substep count). To give a field its own scheme, add an entry of
    `solvers = [:c => ExplicitEuler(...)]`. See
    [Equations and solvers](@ref manual-equations).

## Next

In the published vasculogenesis model [`Merks2006`](@ref model-merks), endothelial cells secrete a
chemoattractant like this one and form networks. [Tutorial 3](@ref tutorial-growth) makes cells
grow, divide and die.
