# [Tutorial 6: links between cells](@id tutorial-links)

Potts.jl ties cells together with **links** of a named **relationship**. Such ties
include junctions in an epithelium, tethers between a leader and its followers, and springs
in a mechanical model. You will learn:

- how to declare a relationship and give its links an energy;
- how to start with links, and how to make and break links with `@link` and `@unlink`;
- how to read the links of a saved state.

The models on this page are generic teaching models.

```@example links
using Potts, MakiePotts, CairoMakie
using Potts.Layouts
using PottsModels.Analysis: centroids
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

- `@relationship bond(cell, cell) capacity = 2` declares a set of links between cells.
  Each cell has at most 2 links.
- `rest(bond)` is a **link variable**: one value per link of `bond`.
- `links(bond) => …` is an energy term summed over every link. Inside it, `a` and `b` are
  the two linked cells, in either order (a term that reads them unevenly is the mean of
  its two orders). `distance` is the distance between their centroids.

The initial links go into the operating point under the relationship's name, as pairs of
cell numbers:

```@example links
@named chain = Chain()
op = layout(Tiling((5, 5); spacing = 6, region = (5:76, 18:22), kinds = [:cell]), chain)
n = length(op[2].second)                          # number of cells
neighbors = [(i, i + 1) for i in 1:(n - 1)]
prob = PottsProblem(chain, [op; :bond => neighbors], (0, 600); seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 10)
record_potts("links_chain.mp4", sol; framerate = 12, title = "", figure = (; size = (600, 330)))
nothing # hide
```

```@raw html
<video src="../links_chain.mp4" controls autoplay loop muted playsinline width="600"></video>
```

## Reading the links

The links live in the per-cell state. Three functions read them:

- `CorePotts.link_store(u.cell, :bond)` returns the link table of a saved state.
- `CorePotts.linked(store, a, b)` asks whether two cells are linked.
- `CorePotts.link_count(store, c)` counts the links of cell `c`.


```@example links
using Potts: CorePotts
store = CorePotts.link_store(sol.u[end].cell, :bond)
[CorePotts.linked(store, i, i + 1) for i in 1:(n - 1)]
```

To draw the links, connect the centroids of linked cells. `centroids` from
`PottsModels.Analysis` takes the matrix of cell numbers. The plot draws a site `i` between
`i - 1` and `i`, hence the `- 0.5`:

```@example links
function draw_links!(ax, u, name)
    store = CorePotts.link_store(u.cell, name)
    xy = centroids(ownership(u))
    for a in eachindex(xy), b in (a + 1):length(xy)
        CorePotts.linked(store, a, b) || continue
        lines!(ax, [xy[a][1], xy[b][1]] .- 0.5, [xy[a][2], xy[b][2]] .- 0.5; color = :white, linewidth = 2)
    end
end
fig = Figure(size = (600, 330))
ax = Axis(fig[1, 1]; aspect = DataAspect(), title = "MCS 600, links in white")
hidedecorations!(ax)
pottsplot!(ax, renderframe(sol.u[end]))
draw_links!(ax, sol.u[end], :bond)
fig
```

## Making and breaking links

Links can also form and break during a run:

- `@link bond when = condition` checks every pair of cells that touch and are not yet
  linked (`new_contact(a, b)`). It links each pair for which the condition holds.
- `@unlink bond when = condition` checks every existing link.

Here motile cells stick together when they meet. A link breaks when it stretches beyond
`ℓmax`:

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
record_potts("links_sticky.mp4", sol; framerate = 12, title = "", figure = (; size = (420, 420)))
nothing # hide
```

```@raw html
<video src="../links_sticky.mp4" controls autoplay loop muted playsinline width="420"></video>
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

The conditions can use:

- the kinds of the two cells (`kind[a] == leader`);
- cell variables (`x[a]`);
- the `distance`;
- link variables;
- `mcs`.

To run a rule less often, add `every`: `@link bond when = …, every = 10`.

A model can declare several relationships. Each has its own capacity, link variables,
energy and rules.

Cells removed by the lifecycle lose their links. A cell squeezed out by copies keeps its
links until the next link rule. Daughters start unlinked. See
[Relationships](@ref manual-relationships).

## What you learned

- `@relationship name(cell, cell) capacity = k` declares links. `links(name) => …` gives
  them an energy with `a`, `b` and `distance`.
- Initial links go in the operating point as `:name => [(1, 2), …]`.
- `@link` and `@unlink` make and break links during a run.

Next, [Tutorial 7](@ref tutorial-scans) scans parameters with ensembles.
