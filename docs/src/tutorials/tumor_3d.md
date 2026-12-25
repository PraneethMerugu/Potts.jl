# [Tutorial 9: a 3D tumor with a nutrient](@id tutorial-tumor-3d)

This tutorial builds a small tumor in three dimensions. A nutrient diffuses in from the
outside, and the tumor cells consume it. Cells with enough nutrient grow and divide. Cells
with too little nutrient die. You will learn:

- how to write a lattice, a layout and a field in 3D;
- how to hold a field at a value on the faces of the lattice;
- how a cell reads a field, and how the field controls growth and death;
- how to choose contact energies and a temperature in 3D;
- how to plot a 3D run, whole and in slices.

[Tutorial 2](@ref tutorial-chemotaxis) explains fields, and [Tutorial 3](@ref tutorial-growth)
explains growth and division. Read them first.

!!! note "A teaching model, not a reproduction"
    The model follows the idea of Jiang et al. (2005), *A multiscale model for avascular
    tumor growth*, Biophys. J. **89**, 3884–3894,
    doi:[10.1529/biophysj.105.060640](https://doi.org/10.1529/biophysj.105.060640).
    An avascular tumor has no blood vessels, so nutrients reach it only by diffusion.

    The paper has five chemical fields, a protein network in every cell, quiescent cells and
    cells that leave the surface. This page keeps one field and two cell kinds. Its parameter
    values are our own choice, not the paper's. Do not compare its numbers with experiments.

```@example tumor
using PottsDynamics, CairoMakie
using PottsDynamics.Layouts
using PottsDynamics.Fields
CairoMakie.activate!(type = "png") # hide
nothing # hide
```

## The nutrient

The nutrient `c` diffuses, and living tumor cells consume it at the rate `u * c`:

```math
\frac{\partial c}{\partial t} = D_c \nabla^2 c - u\, c\,[\text{living tumor cell}]
```

Outside the lattice there is plenty of nutrient, so hold `c = 1` on all six faces. A
condition on a face reads the field with one coordinate fixed: `c(t, 0, y, z)` is the low
face of `x`, and `c(t, side, y, z)` is the high face:

```@example tumor
Dt = Differential(t)
@parameters Dc = 1.0 u = 0.1               # diffusion, consumption
@variables c(..) = 1.0 consuming(..)::Bool [input = true]
C = c(t, x, y, z)

domain = lattice_domain(t, (x, y, z), (40, 40, 40))
side = maximum(domain[2].domain)           # 40.0, the high end of x (and of y and z)
faces = [
    c(t, 0, y, z) ~ 1.0, c(t, side, y, z) ~ 1.0,
    c(t, x, 0, z) ~ 1.0, c(t, x, side, z) ~ 1.0,
    c(t, x, y, 0) ~ 1.0, c(t, x, y, side) ~ 1.0,
]
nutrient = PDESystem([Dt(C) ~ Dc * laplacian(C) - u * consuming(t, x, y, z) * C], faces,
    domain, [t, x, y, z], [C, consuming(t, x, y, z)], [Dc, u]; name = :nutrient)
nothing # hide
```

Two things differ from the 2D fields of Tutorial 2:

- The field has a third coordinate, `z`. `using PottsDynamics.Fields` brings it, as it brings
  `x` and `y`.
- The second argument of `PDESystem` holds the face conditions. A closed face without a
  condition lets nothing through (see [Boundary conditions](@ref fields-boundaries)).

## The model

```@example tumor
@potts_model Tumor3D begin
    @kinds medium tumor necrotic
    @parameters begin
        λ = 2.0          # strength of the volume constraint
        V₀ = 64.0        # target volume of a new cell: 4×4×4 sites
        g = 1.0          # growth of the target volume per MCS at c = 1
        c_crit = 0.3     # a cell below this nutrient level can die
        p_death = 0.05   # its probability to die, per MCS
        shrink = 1.0     # loss of target volume of a dead cell, per MCS
        T = 60.0
        J[kind, kind] = [0 16 16; 16 8 8; 16 8 8]
    end
    @variables begin
        V_target(cell) = V₀
        c_in(cell) = 1.0                       # mean nutrient in the cell
    end
    @lattice Lattice((40, 40, 40); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(tumor, necrotic) => λ * (volume - V_target)^2
        contacts => J[kind, neighbor_kind]
    end
    @fields c = nutrient (consuming => kind == tumor)
    @after_mcs begin
        c_in ~ integral(c) / volume
        V_target ~ ifelse(kind == necrotic, max(Pre(V_target) - shrink, 0.0), Pre(V_target) + g * c_in)
    end
    @divide cells(tumor) when = volume >= 2V₀, along = RandomPlane(), V_target => V₀
    @transition cells(tumor) => necrotic when = (c_in < c_crit) && (rand() < p_death)
    @observed begin
        tumor_cells ~ count(true for k in cells(tumor))
        necrotic_cells ~ count(true for k in cells(necrotic))
    end
    @sweep Metropolis(; temperature = T)
end
nothing # hide
```

The new pieces:

- `Lattice((40, 40, 40); …)` is a 3D lattice. Nothing else in the model says that it is 3D.
  `volume` counts sites, and `Moore(1)` is now the 26 surrounding sites.
- `consuming => kind == tumor` binds the input of the field, so necrotic cells consume
  nothing.
- `c_in ~ integral(c) / volume` is the mean nutrient over the sites of the cell. The growth
  `g * c_in` and the death rule read it.
- `@transition cells(tumor) => necrotic when = …` changes the kind of a cell. A tumor cell
  below `c_crit` dies with probability `p_death` in each MCS. The cell keeps its sites and its
  cell number.
- The target volume of a necrotic cell falls by `shrink` per MCS. The cell shrinks and
  disappears, and its neighbors take the space.
- `@observed` counts the living and the necrotic cells of every saved state.

## Run it

Start with 8 cells, 2 per axis, in the middle of the lattice. A 3D layout takes three numbers
per box and three ranges for the region:

```@example tumor
@named tumor3d = Tumor3D()
start = layout(Tiling((4, 4, 4); region = (17:24, 17:24, 17:24), kinds = [:tumor]), tumor3d)
prob = PottsProblem(tumor3d, start, (0, 800); seed = 1, capacity = 300)
sol = solve(prob, SequentialCPM(); saveat = 20)
(divisions = sol.stats.lifecycle.divisions, deaths = sol.stats.lifecycle.transitions)
```

`capacity = 300` reserves slots for 300 cells, which leaves room for the divisions. The problem
names no field solver, so it uses `ExplicitEuler()`, which chooses its own number of substeps.

Plot the two observed counts over time:

```@example tumor
fig, ax, plt = plot(sol; idxs = [:tumor_cells, :necrotic_cells])
axislegend(ax; position = :lt)
fig
```

At first every cell has enough nutrient, and all cells divide. Later the cells in the middle
starve. From then on, growth at the surface competes with death in the middle.

## Plot in 3D

`pottsplot` draws a 3D run as voxels, one per site. The medium is not drawn:

```@example tumor
fig, ax, plt = pottsplot(sol; figure = (; size = (460, 420)))
Legend(fig[1, 2], ax)
fig
```

The living cells hide the necrotic core. To see inside, draw a plane of the lattice with
`slice`. `slice = :z => 20` is the plane `z = 20`, through the middle of the tumor. A slice is a
2D plot, so it has cell outlines and takes `color = :c`:

```@example tumor
fig = Figure(size = (820, 380))
ax1, plt1 = pottsplot(fig[1, 1], sol; slice = :z => 20)
ax2, plt2 = pottsplot(fig[1, 2], sol; slice = :z => 20, color = :c)
ax1.title = "kinds, z = 20"
ax2.title = "nutrient, z = 20"
Colorbar(fig[1, 3], plt2; label = "c")
axislegend(ax1)
fig
```

The nutrient is lowest in the middle, and the necrotic cells are there.

A video of the slice shows the core form. Give both plots the same `Observable` as `index`:

```@example tumor
i = Observable(1)
fig = Figure(size = (740, 380))
pottsplot(fig[1, 1], sol; slice = :z => 20, index = i)
pottsplot(fig[1, 2], sol; slice = :z => 20, index = i, color = :c)
record(k -> i[] = k, fig, "tumor_3d_slice.mp4", eachindex(sol.t); framerate = 8)
nothing # hide
```

```@raw html
<video src="../tumor_3d_slice.mp4" controls loop muted playsinline width="740"></video>
```

To turn a 3D plot with the mouse, load GLMakie instead of CairoMakie (see
[Plotting](@ref manual-plotting)).

## Why the core dies

Consumption and diffusion set a length, ``L = \sqrt{D_c / u}``. It is the depth to which the
nutrient enters the tumor. Here ``L = \sqrt{1.0 / 0.1} \approx 3.2`` sites, less than one cell.

An estimate gives the size at which the core starts to starve. Take the tumor as a ball of
radius ``R`` in a large medium, with the nutrient at its steady state. The nutrient at the
center is then

```math
c(0) = \frac{1}{\cosh(R / L)}
```

It falls to `c_crit = 0.3` at ``R = L \cosh^{-1}(1 / 0.3) \approx 5.9`` sites. A ball of that
radius has the volume of about 14 cells of 64 sites. The simulation differs from the estimate
in three ways:

- a cell reads its mean nutrient, not the value at the center;
- a starving cell dies after a random delay;
- the faces that hold ``c = 1`` are close to the tumor.

Test the estimate. `remake(prob; p = [:u => 0.05])` halves the consumption, so ``L`` rises to
4.5 sites and the radius to about 8.4. The core should form later, in a larger tumor.

## [Energies and temperature in 3D](@id tutorial-tumor-3d-parameters)

Values of `J` and `T` that work in 2D do not work in 3D. A site has more neighbors in 3D, so
the same `J` costs more. Two counts for one site show it. The first is the number of contacts
across a flat surface, per site of that surface. The second is the energy to add one site on
top of a flat surface, the smallest step by which a cell moves:

| Neighborhood | Contacts across a flat surface, 2D → 3D | Energy of one added site, 2D → 3D |
|---|---|---|
| `VonNeumann(1)` | 1 → 1 | 2J → 4J |
| `Moore(1)` | 3 → 9 | 2J → 8J |

The Metropolis rule compares this energy with `T`. Take `Moore(1)` and `J = 16`, and leave out
the volume term:

- In 2D at `T = 20`, the step costs 32. The rule accepts it with probability
  ``e^{-32/20} \approx 0.2``.
- In 3D at `T = 20`, the step costs 128. The probability is ``e^{-128/20} \approx 0.002``, so
  the cells are almost frozen and keep the shape of the boxes that they started from.
- In 3D at `T = 60`, the probability is ``e^{-128/60} \approx 0.12``, the same as in 2D at
  `T = 15`.

The volume term needs the same care. A single 4×4×4 cell has 728 contacts, 11 per site. A
single 5×5 cell in 2D has 56, about 2 per site. So contacts squeeze a 3D cell more, and a weak
`λ` lets it shrink.

To move a 2D model with `Moore(1)` to 3D:

1. Keep the ratios between the entries of `J`. They decide how the cells sort.
2. Multiply `T` by 4, the ratio of the energies in the table.
3. Run the model for a short time and look at a slice. If the cells keep their box shape, raise
   `T`.
4. If the cells are much smaller than their target volume, raise `λ`.

These steps give a start, not a calibration. Only ratios matter: if you multiply `J`, `λ` and
`T` by one number, the model does not change.

!!! note "Time and length"
    One MCS and one site have no units of their own. `Dc = 1.0` means 1 site² per MCS. To give
    the model units, choose the size of a site and the duration of an MCS, and convert every
    parameter with them. The [FAQ](@ref faq) says how fields follow `mcs_duration`.

## What you learned

- A 3D model is a 2D model with a 3D lattice, a 3D layout and fields that read `z`.
- The conditions of a `PDESystem` hold a field at a value on the faces of the lattice.
- `integral(c) / volume` is the mean of a field in a cell. Growth, division and death can read
  it.
- `@transition` changes the kind of a cell.
- `pottsplot(sol)` draws voxels, and `slice = :z => k` draws a plane.
- In 3D, `T` and `λ` must be larger than in 2D for the same `J`.

You have finished the tutorials. The [Workshop](@ref workshop) has exercises to practice with,
and the [Manual](@ref manual-models) describes every part of the model language.
