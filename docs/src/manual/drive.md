# [Drives: `@drive`](@id manual-drive)

A **drive** biases copies in a way that no energy describes: chemotaxis, active motility,
protrusion. You write the term that it adds to ``\Delta H`` of one copy. **A negative value favors the
copy.**

```@example drive
using PottsDynamics
using PottsDynamics.Layouts

@potts_model Drives begin
    @kinds medium cell
    @parameters begin
        χ = 200.0
        μ = 5.0
    end
    @variables c(site) = 0.0
    @lattice Lattice((60, 30); neighborhood = Moore(1))
    @energy begin
        Volume(cell; target = 25.0, strength = 1.0)
        contacts => 8.0 * (kind != neighbor_kind)
    end
    @drive begin
        Chemotaxis(c; strength = χ)                                 # up the gradient of c
        copy => -μ * (displacement(new, 1) - displacement(old, 1))  # directed motion along +x
    end
    @sweep Metropolis(; temperature = 8.0)
end

@named drives = Drives()
c0 = [x / 60 for x in 1:60, y in 1:30]    # a fixed linear gradient
op = layout(Tiling((5, 5); region = (6:10, 13:17), kinds = [:cell]), drives)
prob = PottsProblem(drives, [op; :c => c0], (0, 200); seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 50)
mean_x(u) = sum(site -> site[1], findall(==(1), ownership(u))) / count(==(1), ownership(u))
mean_x.(sol.u)    # the x of the cell's center
```

The cell moves up the gradient, along +x. Use a library drive ([chemotaxis](#Chemotaxis),
[motility](#Motility-terms)), or write `copy => expression` with the names below.

## Names in a drive

| Name | Meaning |
|:---|:---|
| `source`, `target` | the site copied from, and the site copied into |
| `new`, `old` | the cell that gains the target (the owner of `source`), and the cell that loses it; 0 is the medium |
| `kind[new]`, `x[new]`, `volume[new]` | a quantity of a cell |
| `x[target]`, `kind[target]`, `owner[target]` | a site variable at a site; the kind and the number of its owner |
| `displacement(c, k)` | how far the copy would move the centroid of cell `c` (`new` or `old`) along axis `k` |
| `major_length[c]`, `minor_length[c]`, `eccentricity[c]`, `orientation[c]`, `polar_moment[c]` | the shape of cell `c` **before** the copy, 0 for the medium (in a cell energy, the same names are exact **after** it) |
| `direction[k]` | component `k` of the offset from source to target |
| `position[target][k]`, `position[source][k]` | component `k` of a site's position: lattice coordinates times `spacing` |
| `mcs`, `time` | the clock at the start of the MCS |
| `local_components`, `ring_arcs`, `ring_cells`, `ring_medium` | connectivity of the losing cell around the target ([Constraints](@ref manual-constraint)) |

- **Where.** These names also work in constraints, on-copy updates and a copy-scope `@sweep`
  temperature. `@constraint direction[1]^2 + direction[2]^2 <= 1.5` forbids diagonal copies.
- **Direction.** Along a periodic axis, `direction` is the short way round. On a hexagonal lattice it
  is the embedded offset ``(q + r/2, r√3/2)``.
- **Time.** `mcs` is the number of completed MCS, `n − 1` during the `n`-th one, and `time` is
  `mcs * mcs_duration`. Both count from MCS 0, not from the start of `tspan`, and stay constant during
  an MCS. That also holds when `@schedule repeat(…)` steps the fields several times. If you call
  `prob.f.delta_H` by hand, both are 0.

The shear of Jiang et al. (1999) uses all three:

```julia
@drive copy => γ0 * sin(ω * mcs) * (position[target][2] - y0) * direction[1]
```

A drive can also be a soft constraint. `@drive connectivity(A; rule = ArcOrPair(), penalty = E₀)` is
the connectivity penalty of Merks et al. ([Connectivity](@ref manual-connectivity)).

## Chemotaxis

`Chemotaxis(c; strength, response = identity, kinds = (), when = new != 0)` is the drive
`copy => -strength * (r(c[target]) - r(c[source]))`:

- `response`: `identity`, `saturating(s)` (``c/(s + c)``), `saturating_linear(s)`
  (``c/(s c + 1)``), or any function;
- `when`: the copies it acts on. The default, `new != 0`, acts when a cell gains the target
  (extensions and cell–cell copies); `true` acts on every copy, retractions included;
  `old == 0` on extensions into the medium only;
- `kinds`: only copies won by cells of these kinds.

## Motility terms

These library drives expand to drives that you can also write by hand. `displacement(c)` is the shift
of the centroid of cell `c` as a vector, and `kinds = (…)` limits a term to cells of those kinds.

| Drive | Expands to |
|:---|:---|
| `DirectedMotion(d; strength = μ, update_direction = m)` | `copy => Σ_{c ∈ new, old} ifelse(c != 0, -μ * dot(u(c), normalize(d[c])), 0.0)`, `u(c)` by the mode `m` (below) |
| `ExternalPotential(λ)` | `copy => dot(λ[new], displacement(new)) + dot(λ[old], displacement(old))` |
| `Haptotaxis(q; strength = s)` | `copy => ifelse(new != 0, -s * q[target], 0.0) + ifelse(old != 0, s * q[target], 0.0)` |

**`DirectedMotion`** moves cells along `d`, a tuple or vector with one component per axis, as in
Morpheus. Both cells of the copy count. `update_direction` gives `u(c)`:

| `update_direction` | `u(c)` |
|:---|:---|
| `:copy` (the default) | `normalize(direction)`, the offset of the copy |
| `:centroid` | `normalize(displacement(c))`, the shift of the centroid |
| `:mass` | `volume[c] * displacement(c)`, Morpheus's `cell-mass-displacement` |

A zero `d` or a zero shift gives zero. For the raw law without normalization or volume, write
`copy => -μ * (dot(d[new], displacement(new)) + dot(d[old], displacement(old)))`.

**`ExternalPotential`** is CompuCell3D's plugin in its center-of-mass form. A positive component pushes
cells toward lower coordinates. As a drive, it is not part of `total_energy`.

**`Haptotaxis`** is Morpheus's. A cell gains `-s · q` when it takes a site with substrate `q`, and pays
it back when it loses the site. `protrusion = false` or `retraction = false` drops one of the terms.

In these three drives, write a cell quantity without an index: `d = (cos(θ), sin(θ))` and
`strength = μ[kind]`. Each cell of the copy then reads its own value. `θ[new]` and `μ[kind[new]]` are
errors here.

```@example drive
@potts_model Motility begin
    @kinds medium cell
    @parameters λ = 60.0
    @variables fibronectin(site) = 0.0
    @lattice Lattice((60, 30); neighborhood = Moore(1))
    @energy begin
        Volume(cell; target = 25.0, strength = 1.0)
        contacts => 8.0 * (kind != neighbor_kind)
    end
    @drive begin
        ExternalPotential((λ, 0.0))                     # a uniform push toward x = 1
        Haptotaxis(fibronectin; strength = 5.0)         # held on the substrate
    end
    @sweep Metropolis(; temperature = 8.0)
end

@named motility = Motility()
fn = [y > 15 ? 1.0 : 0.0 for x in 1:60, y in 1:30]    # substrate on the upper half
op = layout(Tiling((5, 5); region = (36:40, 14:18), kinds = [:cell]), motility)
prob = PottsProblem(motility, [op; :fibronectin => fn], (0, 200); seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 100)
on_substrate(u) = count(fn[ownership(u) .== 1] .> 0) / count(==(1), ownership(u))
[(mean_x(u), on_substrate(u)) for u in sol.u]    # center x, share of sites on the substrate
```

Persistent motion needs a memory of each cell's past displacement. Keep a polarity `p(cell)[1:2]` as a
running mean of the centroid's change in an `@after_mcs` update, and bias with
`DirectedMotion(p; strength = μ)`.

## Folds over neighborhoods

A drive can fold over the sites around a site, with a generator over a neighborhood and an optional
`if`. The Act model of Niculescu et al. (2015) takes the geometric mean of `act` over the cell's own
sites around the source and the target. This is a small version, and `WortelAct` is the published
one:

```@example drive
@potts_model ActMemory begin
    @kinds medium cell
    @parameters begin
        λ_act = 200.0
        max_act = 20.0
    end
    @variables act(site) = 0.0
    @lattice Lattice((40, 40); neighborhood = Moore(1))
    @energy begin
        cells(cell) => 5.0 * (volume - 200.0)^2
        contacts => 20.0 * (kind != neighbor_kind)
    end
    act_mean(s) = geomean(act[n] for n in Moore(1; include_self = true)(s) if owner[n] == owner[s])
    @drive copy => -(λ_act / max_act) * (act_mean(source) - act_mean(target))
    @on_copy act[target] ~ ifelse(new != 0, max_act, 0.0)
    @after_mcs act ~ max(Pre(act) - 1, 0)
    @sweep Metropolis(; temperature = 20.0)
end
@named actmem = ActMemory()
op = layout(Tiling((14, 14); region = (14:27, 14:27), kinds = [:cell]), actmem)
sol = solve(PottsProblem(actmem, op, (0, 50); seed = 1), SequentialCPM(); save_everystep = false)
sol[:volume][end]
```

The folds are `sum`, `prod`, `mean`, `var`, `geomean`, `log1p_geomean`, `minimum`, `maximum`,
`argmax`, `only`, `count`, `any` and `all`. `argmax(x[n] for n in …)` and `only(n for n in …)` give a
site, and `only(x[n] for n in …)` gives the value. [Updates](@ref manual-updates) gives the tie rule
and the empty case.

## Limits

| Not allowed | Why | Do this |
|:---|:---|:---|
| `rand()` in a drive, energy or constraint | a random ``\Delta H`` breaks detailed balance | draw the number in an update, and read the stored value |
| `integral(x)` in a drive, constraint or on-copy update | an integral is refreshed only between sweeps, and the cells change at every copy | store it in a cell variable, as below |
| `direction` in an energy | the offset belongs to the copy, not to the state | write the term as a drive |

This drive and this constraint read an integral through a cell variable. It holds the value at the
start of the MCS:

```julia
@variables begin
    u(site) = 0.0
    s(cell) = 0.0
end
@before_mcs s ~ integral(u)                # the sum of u over the cell's sites
@drive copy => -0.5 * (s[new] - s[old])
@constraint s[new] < 100.0
```

A copy-scope `@sweep` temperature may read `integral` directly, and sees the same value.
