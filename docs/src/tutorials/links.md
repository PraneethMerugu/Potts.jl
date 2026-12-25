# [Links between cells](@id tutorial-links)

Tie cells together with springs. Links can stand for junctions in an epithelium, tethers between a
leader and its followers, or the bonds of a chain. Here motile cells link when they touch:

```@raw html
<video src="../links_sticky.mp4" controls autoplay loop muted playsinline width="420"></video>
```

```@example links
using PottsDynamics, CairoMakie
using PottsDynamics.Layouts
CairoMakie.activate!(type = "png") # hide
nothing # hide
```

## A chain of springs

Seven cells sit in a row, 6 sites apart. A spring links each cell to the next. The rest
length of 6 is shorter than the distance between the cells, so the chain contracts:

```@example links
@potts_model Chain begin
    @kinds medium cell
    @parameters begin
        k = 5.0                                    # spring constant
        J[kind, kind] = [0 12; 12 8]
    end
    @variables rest(bond) = 6.0                    # rest length, one value per link
    @relationship bond(cell, cell) capacity = 2    # at most 2 links per cell
    @lattice Lattice((80, 40); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        Volume(cell; target = 25.0, strength = 2.0)
        contacts => J[kind, neighbor_kind]
        links(bond) => k * (distance - rest)^2
    end
    @sweep Metropolis(; temperature = 10.0)
end
nothing # hide
```

In `links(bond) => …`, `distance` is the distance between the centroids of the two linked cells. The
cells themselves are `a` and `b`, in either order.

The initial links go into the operating point under the relationship's name, as pairs of
cell numbers:

```@example links
@named chain = Chain()
op = layout(Tiling((5, 5); spacing = 6, region = (5:76, 18:22), kinds = [:cell]), chain)
n = length(op[2].second)                          # number of cells
neighbors = [(i, i + 1) for i in 1:(n - 1)]
prob = PottsProblem(chain, [op; :bond => neighbors], (0, 600); seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 10)
fig, ax, plt = pottsplot(sol; index = 1, figure = (; size = (600, 330)))
record(fig, "links_chain.mp4", eachindex(sol.t); framerate = 12) do i
    plt.index = i
end
nothing # hide
```

```@raw html
<video src="../links_chain.mp4" controls autoplay loop muted playsinline width="600"></video>
```

## Reading the links

Three functions read the links of a saved state:

- `CorePotts.link_store(u.cell, :bond)` returns the link table of a saved state.
- `CorePotts.linked(store, a, b)` asks whether two cells are linked.
- `CorePotts.link_count(store, c)` counts the links of cell `c`.

```@example links
using PottsDynamics: CorePotts
store = CorePotts.link_store(sol.u[end].cell, :bond)
[CorePotts.linked(store, i, i + 1) for i in 1:(n - 1)]
```

To draw the links, pass the name of the relationship to `pottsplot`. Each link is a line
between the centroids of its two cells:

```@example links
fig = Figure(size = (600, 330))
ax = Axis(fig[1, 1]; aspect = DataAspect(), title = "MCS 600, links in white")
hidedecorations!(ax)
pottsplot!(ax, sol; links = :bond, linkcolor = :white, linkwidth = 2)
fig
```

## Making and breaking links

Links can also form and break during a run. `@link` checks every pair of touching cells that is not
yet linked, and `@unlink` checks every existing link. Here cells link on contact, and a link breaks
when it stretches beyond `ℓmax`:

```@example links
@potts_model Sticky begin
    @kinds medium cell
    @parameters begin
        k = 2.0
        ℓ₀ = 5.0
        ℓmax = 9.0
        J[kind, kind] = [0 10; 10 14]
    end
    @relationship bond(cell, cell) capacity = 3
    @lattice Lattice((60, 60); boundary = Periodic(), neighborhood = Moore(1))
    @energy begin
        Volume(cell; target = 25.0, strength = 2.0)
        contacts => J[kind, neighbor_kind]
        links(bond) => k * (distance - ℓ₀)^2
    end
    @link bond when = new_contact(a, b)
    @unlink bond when = distance > ℓmax
    @sweep Metropolis(; temperature = 12.0)
end

@named sticky = Sticky()
op = layout(Scattered(40, (4, 4); kinds = [:cell], seed = 2, gap = 2), sticky)
prob = PottsProblem(sticky, op, (0, 1500); seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 25)
fig, ax, plt = pottsplot(sol; index = 1, figure = (; size = (420, 420)))
record(fig, "links_sticky.mp4", eachindex(sol.t); framerate = 12) do i
    plt.index = i
end
nothing # hide
```

Without the links these cells would not stick. Their contact energy with each other (14)
is higher than with the medium (10). The links hold the clusters together:

```@example links
nlinks(u) = (s = CorePotts.link_store(u.cell, :bond); sum(c -> CorePotts.link_count(s, c), eachindex(volumes(u))) ÷ 2)
fig = Figure(size = (600, 300))
ax = Axis(fig[1, 1]; xlabel = "MCS", ylabel = "links")
lines!(ax, sol.t, nlinks.(sol.u))
fig
```

The conditions can read the kinds of the two cells (`kind[a] == leader`), cell variables (`x[a]`),
the `distance`, link variables and `mcs`. To run a rule less often, add `every`:
`@link bond when = …, every = 10`.

Daughters start without links, and a cell that a lifecycle rule removes loses its links. A cell squeezed
out by copies keeps its links until the next `@link` or `@unlink` rule runs. They add no energy.
[Relationships](@ref manual-relationships) has the details, and shows several relationships in one
model.
