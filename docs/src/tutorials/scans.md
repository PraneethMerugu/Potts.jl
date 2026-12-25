# [Parameter scans and ensembles](@id tutorial-scans)

One run of a random model shows one outcome. To see how a model depends on a parameter, run several
replicates at each value. This figure takes 15 runs of a cell-sorting model, and one call to `solve`:

```@raw html
<img src="../scans_sorting.png" width="600" alt="Heterotypic fraction against the dark–light contact energy, mean and standard deviation of 3 replicates">
```

The model is Graner and Glazier's, as shipped in PottsModels, for 1600 MCS (Monte Carlo steps).
That is 100 of the paper's MCS.

```@example scans
using PottsDynamics, PottsModels, CairoMakie
using Statistics: mean, std
CairoMakie.activate!(type = "png") # hide

σ0, kinds0 = graner_glazier_state()
@named gg = GranerGlazier(; lattice = size(σ0))
prob = PottsProblem(gg, [ownership => σ0, kind => kinds0], (0, 1600); seed = 1)
nothing # hide
```

## A measure of sorting

As the cells sort, the fraction of dark–light contacts among all contacts between cells falls. Write
it as a plain function of a saved state. The lattice is periodic, so neighbors wrap around:

```@example scans
function heterotypic_fraction(u)
    σ, k = ownership(u), cell_kinds(u)
    mixed = total = 0
    for x in CartesianIndices(σ), step in ((1, 0), (0, 1), (1, 1), (1, -1))
        y = CartesianIndex(mod1.(Tuple(x) .+ step, size(σ)))
        a, b = σ[x], σ[y]
        (a == b || a == 0 || b == 0) && continue
        total += 1
        mixed += k[a] != k[b]
    end
    return mixed / total
end
heterotypic_fraction(prob.u0)
```

## [Change a problem with `remake`](@id scans-remake)

`remake` returns a new problem with some parts changed. It is cheap, because these changes reuse the
compiled code:

```@example scans
hot = remake(prob; p = [:T => 20.0])          # parameters, by name
other = remake(prob; seed = 2)                # another random stream
short = remake(prob; tspan = (0, 160))         # another time span
hot.f === prob.f                              # the same compiled functions
```

Two changes cost more. New solvers (`field_solver`, `ode_solver`, `solvers`) generate code again,
which takes about a second. A new structure (another term, another lattice size) needs a new model.

A plain loop is already a scan:

```@example scans
Js = [8.0, 10.0, 11.0, 12.0, 14.0]       # the dark–light energy; the paper's value is 11
function with_Jdl(prob, Jdl)
    J = [0 16 16; 16 2 Jdl; 16 Jdl 14]
    return remake(prob; p = [:J => J])
end
one_run = [heterotypic_fraction(solve(with_Jdl(prob, J), SequentialCPM(); save_everystep = false).u[end]) for J in Js]
```

## Replicates with an ensemble

`EnsembleProblem` runs `trajectories` replicates. Each gets its own random stream, so the replicates
are independent and each one is reproducible. `output_func` keeps only what you need from each
solution:

```@example scans
ens = EnsembleProblem(prob; output_func = (sol, i) -> (heterotypic_fraction(sol.u[end]), false))
results = solve(ens, SequentialCPM(); trajectories = 4, save_everystep = false)
results.u
```

## A scan in one ensemble

`prob_func` builds the problem of each trajectory from its number, `ctx.sim_id`. Here 15
trajectories make 3 replicates of each of the 5 values of `J`:

```@example scans
reps = 3
scan = EnsembleProblem(prob;
    prob_func = (p, ctx) -> with_Jdl(p, Js[mod1(ctx.sim_id, length(Js))]),
    output_func = (sol, i) -> (heterotypic_fraction(sol.u[end]), false))
res = solve(scan, SequentialCPM(); trajectories = reps * length(Js), save_everystep = false)
F = reshape(res.u, length(Js), reps)           # rows: J values, columns: replicates

fig = Figure(size = (600, 320))
ax = Axis(fig[1, 1]; xlabel = "J(dark, light)", ylabel = "heterotypic fraction at 100 paper MCS")
errorbars!(ax, Js, vec(mean(F; dims = 2)), vec(std(F; dims = 2)))
scatter!(ax, Js, vec(mean(F; dims = 2)))
vlines!(ax, 11; color = :gray, linestyle = :dash)
save("scans_sorting.png", fig) # hide
fig
```

Below the neutral value ``J_{dl} = (J_{dd} + J_{ll})/2 = 8``, the model favors mixing.
Above it, the higher the dark–light contact energy, the faster the aggregate sorts. The
dashed line is the paper's value.

!!! tip "Use every core"
    An ensemble runs on all of Julia's threads, so start Julia with `julia --threads=auto`. On the
    CPU, use `SequentialCPM` for ensembles ([timings](@ref performance-ensembles)). To run the
    trajectories one after another, pass `EnsembleSerial()` after the algorithm.

## See also

- [Running on a GPU](@ref tutorial-gpu) runs many replicates as one batch.
- The [paper page](@ref model-graner-glazier) of `GranerGlazier` compares this model with the paper.
