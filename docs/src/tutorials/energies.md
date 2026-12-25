# [Tutorial 1: energies and adhesion](@id tutorial-energies)

The same two kinds of cells can sort, mix or scatter. Only the contact energies differ:

```@raw html
<img src="../energies_outcomes.png" width="720" alt="Three aggregates after 600 MCS: sorted, mixed and scattered">
```

Here, everything a cell "wants" is a term of the energy ``H``. Cells tend toward low ``H``, and the
temperature lets them climb: a copy that raises ``H`` by ``\Delta H`` is still accepted with
probability ``e^{-\Delta H / T}``. This tutorial builds ``H`` term by term.

```@example energies
using PottsDynamics, CairoMakie
using PottsDynamics.Layouts
CairoMakie.activate!(type = "png") # hide
nothing # hide
```

## One cell and its volume

Start with one cell in the medium:

```@example energies
@potts_model OneCell begin
    @kinds medium cell
    @parameters begin
        λ = 1.0          # strength of the volume constraint
        V₀ = 40.0        # target volume
        λₛ = 0.0         # strength of the surface constraint (off for now)
        S₀ = 60.0        # target surface
        T = 10.0         # temperature
        J[kind, kind] = [0 8; 8 0]
    end
    @lattice Lattice((30, 30); boundary = Periodic(), neighborhood = Moore(1))
    @energy begin
        cells(cell) => λ * (volume - V₀)^2 + λₛ * (surface - S₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @sweep Metropolis(; temperature = T)
end

@named one = OneCell()
start = layout(Tiling((6, 6); region = (13:18, 13:18), kinds = [:cell]), one)
prob = PottsProblem(one, start, (0, 300); seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 5)
nothing # hide
```

`layout` paints the start. Here `Tiling` fills a region with boxes of 6×6 sites, one cell per
box, and the region holds one box ([more layouts](@ref tutorial-layouts)).

The cell starts with 36 sites and grows towards its target of 40. `sol[:volume]` holds the
volumes of all cells at every saved time, and this cell is element 1:

```@example energies
cell_volume(sol) = [v[1] for v in sol[:volume]]
fig = Figure(size = (600, 300))
ax = Axis(fig[1, 1]; xlabel = "MCS", ylabel = "volume (sites)")
lines!(ax, sol.t, cell_volume(sol); label = "λ = 1")
hlines!(ax, 40; color = :gray, linestyle = :dash)
fig
```

The volume fluctuates around ``V_0``. A larger ``\lambda`` holds it tighter:

```@example energies
for λ in (0.3, 5.0)
    s = solve(remake(prob; p = [:λ => λ]), SequentialCPM(); saveat = 5)
    lines!(ax, s.t, cell_volume(s); label = "λ = $λ")
end
axislegend(ax; position = :rb)
fig
```

!!! note "Why does the volume settle below the target?"
    The contact term charges ``J = 8`` for every bond between the cell and the medium. A
    smaller cell has fewer such bonds, so the two terms balance a little below ``V_0``. If
    the constraint is weak, the contact term wins and the cell can shrink away entirely.
    Try ``\lambda = 0.1``.

## The surface term and cell shape

`surface` is the number of bonds between a cell and its neighbors, here the 8 Moore neighbors of
each site. A small target surface makes the cell round, and a larger one makes it irregular:

```@example energies
fig = Figure(size = (700, 260))
for (i, S₀) in enumerate((40.0, 70.0, 110.0))
    s = solve(remake(prob; p = [:λₛ => 1.0, :S₀ => S₀]), SequentialCPM(); save_everystep = false)
    panel = Axis(fig[1, i]; title = "S₀ = $S₀", aspect = DataAspect())
    hidedecorations!(panel)
    pottsplot!(panel, s)
end
fig
```

At ``S_0 = 110`` the term rewards boundary so much that the cell tears into pieces. Nothing in
the energy keeps a cell whole. To keep it whole, add `@constraint connectivity(cell)`
([Constraints](@ref manual-constraint)).

## Adhesion between kinds

With several kinds, the contact table ``J`` decides which cells stick to which. This is
Steinberg's *differential adhesion hypothesis*: tissues sort like immiscible liquids. Compare
three tables for one mixed aggregate of dark and light cells:

| Table | dark–dark | dark–light | light–light | cell–medium | Outcome |
|:---|:---|:---|:---|:---|:---|
| sorting | 2 | 11 | 14 | 16 | dark inside, light outside |
| mixing | 14 | 2 | 14 | 16 | dark and light alternate |
| scattering | 14 | 14 | 14 | 4 | cells leave the aggregate |

```@example energies
@potts_model TwoKinds begin
    @kinds medium dark light
    @parameters begin
        λ = 1.0
        V₀ = 25.0
        T = 10.0
        J[kind, kind] = [0 16 16; 16 2 11; 16 11 14]
    end
    @lattice Lattice((50, 50); boundary = Periodic(), neighborhood = Moore(1))
    @energy begin
        cells(dark, light) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @sweep Metropolis(; temperature = T)
end

@named twokinds = TwoKinds()
start = layout(Tiling((5, 5); region = (11:40, 11:40), kinds = [:dark, :light, :light, :dark]), twokinds)
base = PottsProblem(twokinds, start, (0, 600); seed = 3)

tables = ["sorting" => [0 16 16; 16 2 11; 16 11 14],
          "mixing" => [0 16 16; 16 14 2; 16 2 14],
          "scattering" => [0 4 4; 4 14 14; 4 14 14]]
fig = Figure(size = (900, 300))
for (i, (label, J)) in enumerate(tables)
    s = solve(remake(base; p = [:J => J]), SequentialCPM(); save_everystep = false)
    panel = Axis(fig[1, i]; title = label, aspect = DataAspect())
    hidedecorations!(panel)
    pottsplot!(panel, s)
end
save("energies_outcomes.png", fig) # hide
fig
```

Dark cells are blue and light cells are green. A pair of kinds that is cheap to keep in contact
ends up in contact. If contact with the medium is cheapest, the aggregate falls apart.

The sorting table is the one of Graner and Glazier (1992), in a smaller setup than theirs.
[Getting started](@ref getting-started) runs their model.

!!! note "Surface tension"
    For two kinds `d` and `l` the effective surface tensions are
    ``\gamma_{dl} = J_{dl} - (J_{dd} + J_{ll})/2`` and ``\gamma_{dM} = J_{dM} - J_{dd}/2``.
    Sorting needs ``\gamma_{dl} > 0``. The kind with the larger ``\gamma`` against the
    medium ends up inside.

## Temperature

The temperature sets how often a copy that raises ``H`` is accepted. At low ``T`` the tiled start
stays almost frozen. At high ``T`` the boundaries are ragged and the sorting is noisier:

```@example energies
fig = Figure(size = (900, 300))
for (i, T) in enumerate((2.0, 10.0, 30.0))
    s = solve(remake(base; p = [:T => T], tspan = (0, 300)), SequentialCPM(); save_everystep = false)
    panel = Axis(fig[1, i]; title = "T = $T", aspect = DataAspect())
    hidedecorations!(panel)
    pottsplot!(panel, s)
end
fig
```

## Library one-liners

Common terms have one-line forms, which expand to the same `domain => expression` pairs. Here is
`TwoKinds` again:

```@example energies
@potts_model TwoKindsShort begin
    @kinds medium dark light
    @parameters begin
        λ = 1.0
        V₀ = 25.0
        T = 10.0
        J[kind, kind] = [0 16 16; 16 2 11; 16 11 14]
    end
    @lattice Lattice((50, 50); boundary = Periodic(), neighborhood = Moore(1))
    @energy begin
        Volume(dark, light; target = V₀, strength = λ)   # cells(dark, light) => λ * (volume - V₀)^2
        Adhesion(J)                                      # contacts => J[kind, neighbor_kind]
    end
    @sweep Metropolis(; temperature = T)
end

@named short = TwoKindsShort()
short_prob = PottsProblem(short, start, (0, 600); seed = 3)
total_energy(short_prob) == total_energy(base)
```

The result `true` shows that both forms give the same energy.
`Surface(kinds...; target, strength)` is the surface term.

!!! note "`Volume` in the REPL"
    Inside `@potts_model`, `Volume` is always the Potts term. After `using CairoMakie`, the name
    is Makie's plot type in the REPL. For the help of the term, type `?PottsDynamics.Volume`.

## Per-kind parameters

A parameter can have one value per kind, as `J` has one per pair. Here dark cells get twice the
target volume of light cells. The medium comes first:

```@example energies
@potts_model TwoSizes begin
    @kinds medium dark light
    @parameters begin
        λ = 1.0
        V₀[kind] = [0.0, 50.0, 25.0]
        J[kind, kind] = [0 16 16; 16 8 11; 16 11 8]
    end
    @lattice Lattice((50, 50); boundary = Periodic(), neighborhood = Moore(1))
    @energy begin
        cells(dark, light) => λ * (volume - V₀[kind])^2
        contacts => J[kind, neighbor_kind]
    end
    @sweep Metropolis(; temperature = 10.0)
end

@named twosizes = TwoSizes()
start = layout(Tiling((5, 5); region = (11:40, 11:40), kinds = [:dark, :light]), twosizes)
s = solve(PottsProblem(twosizes, start, (0, 200); seed = 1), SequentialCPM(); save_everystep = false)
vols, kinds = s[:volume][end], s[:kind][end]
(dark = sum(vols[kinds .== 1]) / count(==(1), kinds), light = sum(vols[kinds .== 2]) / count(==(2), kinds))
```

## Next

The [energy manual page](@ref manual-energy) lists every domain and the quantities each can
read. [Tutorial 2](@ref tutorial-chemotaxis) adds a chemical that cells follow.
