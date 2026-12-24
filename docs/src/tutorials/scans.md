# [Tutorial 7: parameter scans with remake and ensembles](@id tutorial-scans)

This tutorial shows how a model depends on a parameter. A single run of a stochastic model
shows one outcome, so you run many replicates at many parameter values. You will learn:

- how `remake` changes parameters, the initial state, the seed and the time span without
  recompiling;
- how to run replicates with `EnsembleProblem`;
- how to scan a parameter inside one ensemble with `prob_func`;
- how to summarize the results.

We scan the Graner & Glazier (1992) sorting model. This is the shipped `GranerGlazier`
with the paper's parameters and initial aggregate. Only the run length is shorter. The paper
runs up to 10⁴ of its MCS (Monte Carlo steps). Here we run 100 of its MCS, which is 1600 of
ours.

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

The fraction of dark–light contacts among all contacts between different cells falls as
the cells sort. It is a plain function of a saved state. The lattice is periodic, so
neighbors wrap around:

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

## remake

`remake` returns a new problem with some parts changed. It is cheap for parameters, the
initial state, the seed and the time span, because these changes never regenerate code:

```@example scans
hot = remake(prob; p = [:T => 20.0])          # parameters, by name
other = remake(prob; seed = 2)                # another random stream
short = remake(prob; tspan = (0, 160))         # another time span
hot.f === prob.f                              # the same compiled functions
```

A plain loop is a scan:

```@example scans
Js = [8.0, 10.0, 11.0, 12.0, 14.0]       # the dark–light energy; the paper's value is 11
function with_Jdl(prob, Jdl)
    J = [0 16 16; 16 2 Jdl; 16 Jdl 14]
    return remake(prob; p = [:J => J])
end
one_run = [heterotypic_fraction(solve(with_Jdl(prob, J), SequentialCPM(); save_everystep = false).u[end]) for J in Js]
```

## Replicates with an ensemble

`EnsembleProblem` runs `trajectories` replicates of a problem. Each replicate gets its own
random stream (its `replica` number). The replicates are therefore independent, and each is
reproducible on its own. `output_func` reduces each solution to what you need. The ensemble
then does not keep every saved state:

```@example scans
ens = EnsembleProblem(prob; output_func = (sol, i) -> (heterotypic_fraction(sol.u[end]), false))
results = solve(ens, SequentialCPM(); trajectories = 4, save_everystep = false)
results.u
```

## A scan in one ensemble

`prob_func` builds the problem of each trajectory. Its second argument carries the
trajectory number `sim_id`. Here trajectory `i` gets the `J` value `Js[mod1(i, 5)]`, so 15
trajectories are 3 replicates of each value. The ensemble still gives every trajectory its
own random stream:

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
fig
```

Below the neutral value ``J_{dl} = (J_{dd} + J_{ll})/2 = 8``, the model favors mixing.
Above it, the higher the dark–light contact energy, the faster the aggregate sorts. The
dashed line is the paper's value.

!!! tip "Threads"
    On the CPU, an ensemble runs its trajectories on all of Julia's threads. To use every
    core, start Julia with `julia --threads=auto`. This also uses the SMT threads. On a
    16-core CPU, 32 threads gave 15–29% more MCS per second than 16 on most models. Use
    `SequentialCPM` for CPU ensembles. A `CheckerboardCPM` trajectory runs its phases on
    its own thread and is 1.4–1.9 times slower per site. To run the trajectories one after
    another, use
    `solve(ens, SequentialCPM(), EnsembleSerial(); trajectories = n, save_everystep = false)`.

!!! note "What `remake` cannot change cheaply"
    Changing the model's structure (a new term, another lattice size) needs a new model.
    Changing the solvers of fields and ODEs (`field_solver`, `ode_solver`, `solvers`) with
    `remake` regenerates the code. This takes about a second.

## What you learned

- `remake(prob; p, u0, seed, tspan)` changes a problem without recompiling.
- `EnsembleProblem` runs independent, reproducible replicates. `output_func` keeps what
  you need.
- `prob_func` with `ctx.sim_id` turns one ensemble into a parameter scan.

The full run of the sorting model, as long as in the paper:

```@example scans
Main.paper_run("graner_glazier", "../../") # hide
```

**See also:** the paper page of [`GranerGlazier`](@ref model-graner-glazier), which builds this model and compares it with the paper.

Next, [Tutorial 8](@ref tutorial-gpu) runs models on a GPU.
