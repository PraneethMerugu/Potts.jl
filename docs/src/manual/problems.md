# [Problems, solvers and solutions](@id manual-problems)

A **problem** is a model with a start, a time span and the solvers of its fields and ODEs. `solve` runs
it, and the **solution** holds the saved states:

```@example problems
using PottsDynamics
using PottsDynamics.Layouts

@potts_model Simple begin
    @kinds medium cell
    @parameters T = 8.0
    @variables age(cell) = 0.0
    @lattice Lattice((30, 30); neighborhood = Moore(1))
    @energy begin
        Volume(cell; target = 25.0, strength = 1.0)
        contacts => 8.0 * (kind != neighbor_kind)
    end
    @after_mcs age += 1
    @sweep Metropolis(; temperature = T)
end
@named simple = Simple()
op = layout(Tiling((5, 5); region = (6:25, 6:25), spacing = 1, kinds = [:cell]), simple)
prob = PottsProblem(simple, op, (0, 100); seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 25)
```

`PottsProblem(sys, op, (t0, t1); kwargs...)` compiles the model `sys` and builds the start from the
operating point `op`. Times are in MCS.

## `PottsProblem`

The operating point is a vector of pairs:

| Key | Value |
|:---|:---|
| `ownership` | integer array over the lattice: the cell number of each site (0 = medium) |
| `kind` | kind of each cell, by name (`:dark`) or number |
| `cluster` | compartment group of each cell (optional) |
| a variable, `:x` | initial value: a number, an array over the lattice (site, field), a vector over cells (cell) |
| a parameter, `:λ` | a value replacing the default |
| a relationship, `:bond` | initial links, `[(1, 2), …]` |

| Keyword | Meaning |
|:---|:---|
| `seed`, `replica`, `repeat` | the random stream (`seed` for a study, `replica` per ensemble trajectory); each is 0 by default |
| `T` | number type of the state and code: `Float64` (default) or `Float32` (GPUs) |
| `capacity` | cell slots reserved for divisions |
| `field_solver`, `ode_solver`, `solvers` | integrators, see [Equations and solvers](@ref manual-equations) |
| `track = (:energy_change,)` | sum ``\Delta H`` over the accepted copies, see [The energy account](#The-energy-account) |

!!! warning "The default seed is 0, not a random number"
    Two problems built without a `seed` use the same random stream. A loop that builds and
    solves the same problem again therefore repeats one run, and does not give replicates.
    For replicates, use an `EnsembleProblem`, which gives each trajectory its own `replica`
    ([Parameter scans](@ref tutorial-scans)), or change the stream yourself with
    `remake(prob; replica = i)`.

## `solve`, `init` and the integrator

`solve(prob, alg)` takes `SequentialCPM()` on the CPU, or `CheckerboardCPM()` on the CPU or a GPU
([Choosing an algorithm](@ref manual-algorithms)). The keyword `proposal` of either one replaces the
model's proposal neighborhood for this solve.

`solve` keywords: `saveat` (a number: every so many MCS; or a list of times),
`save_start`, `save_end`, `callback`, and `backend` (GPU). The solution holds `sol.t`,
`sol.u` (the saved states), `sol.retcode`, `sol.stats` and `sol.prob`. `sol[i]` is the
`i`-th saved state, and `sol(t)` the state saved at MCS `t`:

```@example problems
sol(50) === sol.u[3]
```

`init` returns an **integrator** that you advance yourself, as in SciML:

```@example problems
integ = init(prob, SequentialCPM(); save_everystep = false)
step!(integ)                    # one MCS
integ.t, integ[:age][1]
```

```@example problems
integ.ps[:T] = 2.0              # takes effect from the next MCS
integ[:age] = 0.0               # write state
sol2 = solve!(integ)            # run to the end
sol2.t
```

`integ.u` is the live state, as in SciML: a write into it is seen by the next MCS after
`derivative_discontinuity!(integ, true)`. On a GPU backend it holds device arrays.
`current_state(integ)` is a host copy of the current state.

!!! details "Type inference of `init`"
    The setup in `init` and `solve` is not type-inferable, by design. It runs on the host behind a
    function barrier, so it compiles once per session, not once per model. The inferred return type of
    `init` is the abstract `PottsIntegrator`, and `@inferred init(prob, alg)` fails. The work after the
    barrier is specialized: a warm `step!` does not allocate.

## A saved state

A state holds plain arrays. Read them with the accessors: `ownership(u)` (cell numbers),
`cell_kinds(u)`, `volumes(u)` and `cell_generations(u)` (one entry per cell). The other
quantities (declared cell variables, site and field variables, model variables) have no
accessor: read them with `sol[:name]` (see [Symbolic indexing](@ref manual-indexing)), which
works for every quantity, derived ones included.

```jldoctest
julia> using PottsDynamics

julia> u = CPMState(Int32[0 1; 1 2], (kind = Int32[1, 2], volume = [2, 1]));

julia> ownership(u)
2×2 Matrix{Int32}:
 0  1
 1  2

julia> volumes(u)
2-element Vector{Int64}:
 2
 1
```

## Checkpoints

A checkpoint saves an integrator, so a long run can be stopped and resumed exactly:

```@example problems
integ = init(prob, SequentialCPM(); save_everystep = false)
foreach(_ -> step!(integ), 1:40)
ck = checkpoint(integ)
path = tempname() * ".jls"
save_checkpoint(path, ck)
resumed = init(prob, SequentialCPM(); checkpoint = load_checkpoint(path), save_everystep = false)
resumed.t
```

The resumed run uses the same random stream, so it equals the uninterrupted run (with
`skip_interior = true`, it is equal in distribution).

Resume with the same model, solvers, schedule and neighborhoods. The checkpoint stores what it was
made with, and refuses a problem that differs:

| Checked | Details |
|:---|:---|
| the model and its solvers | with the keywords of an `Adaptive` solver |
| the schedule | `Every(n)` rules, clocked components, `mcs_duration` |
| the `@sweep` law | `Metropolis` or `Barker`, its `offset` and `attempts` |
| the neighborhoods | proposal, contact and every other one that the model reads, compared by their offsets and weights |

Two things are not checked: a neighborhood that nothing reads or that only `@observed` reads, and the
`proposal` keyword of the algorithm.

!!! note "A solver with an anonymous function"
    A closure such as `Adaptive(Rodas5P(); isoutofdomain = (u, p, t) -> any(<(0), u))` has no name
    that outlives the Julia session. Its checkpoints load only in the session that made them. To
    resume in a new session, pass a named top-level function (`isoutofdomain = nonnegative`) or an
    instance of a callable struct.

## The energy account

`PottsProblem(…; track = (:energy_change,))` sums the ``\Delta H`` of every accepted copy, energy plus
drives, into `sol.stats.accepted_energy_change`. The offset of the acceptance law is left out. Without
`track`, nothing is summed and the run costs nothing extra.

Use it to check a run. If the drives are the copy differences of a state function ``G``, the sum is
``\Phi(\text{end}) - \Phi(\text{start})`` with ``\Phi = H + G``. That holds for a run without lifecycle
events and without copies that take a cell's last site.

`remake(prob; track)` switches it on for a problem built from a model. A hand-written problem passes a
new `f` (`CPMFunction(…; track)`).

## Changing a problem: `remake`

`remake(prob; p, u0, tspan, seed, replica)` returns a new problem without regenerating code;
`remake(prob; field_solver, ode_solver, solvers)` regenerates it. See
[Parameter scans and ensembles](@ref tutorial-scans).
