# [Relation to ModelingToolkit](@id modelingtoolkit)

This page states exactly what PottsDynamics.jl takes from
[ModelingToolkit](https://docs.sciml.ai/ModelingToolkit/stable/) (MTK) and what it does
itself. Each claim below comes with the public function that makes it true and a short
example that you can run. The acceptance test
`lib/PottsModels/test/acceptance/modelingtoolkit_claims_tests.jl` checks every claim on every
published model, and checks that this page keeps saying them. The test's testset for a
claim is given in brackets, e.g. [C1].

## The claim in brief

PottsDynamics.jl is built on ModelingToolkit. Every Potts model is a ModelingToolkit system: an
`AbstractSystem` whose parameters, state variables, equations, observables, update rules
and Hamiltonian are Symbolics expressions that ModelingToolkit's generic tools can
inspect and index. The model wraps a complete ModelingToolkit `System`,
`PottsDynamics.inner(sys)`, which MTK's tools take where they need a `System`. The continuous parts of a model, its cell- and model-scale
ODEs, are ModelingToolkit systems compiled by `mtkcompile`; PottsDynamics.jl lowers the simplified
equations into its batched kernels. Entity-local initialization equations are
ModelingToolkit initialization systems, solved per cell by MTK's `InitializationProblem`.
Existing ModelingToolkit models plug in as components, continuous ones and clocked ones.
The stochastic lattice dynamics, a Markov operator over cell ownership with no equation
form in ModelingToolkit, are compiled from the symbolic Hamiltonian by PottsDynamics.jl's own code
generator into fused CPU and GPU kernels. This is the same division of labor Catalyst
uses for spatial reaction networks.

## One model with every part

The examples on this page use one small model. It has a cell ODE with an algebraic
variable, a model ODE, a diffusing field from a `PDESystem`, an update rule, an
initialization equation and a ModelingToolkit component in every cell:

```@example mtk
using PottsDynamics
using PottsDynamics.ModelingToolkitBase: System
using PottsDynamics.Fields: PDESystem, Differential, @variables, @parameters, laplacian, lattice_domain

@variables y(PottsDynamics.t) = 1.0
@parameters kc = 0.1
@named decay = System([PottsDynamics.D(y) ~ -kc * y], PottsDynamics.t)   # an ordinary MTK model

@parameters px py Dc = 0.1
@variables c(..) = 0.0
C = c(PottsDynamics.t, px, py)
@named heat = PDESystem([Differential(PottsDynamics.t)(C) ~ Dc * laplacian(C) - 0.1 * C], [],   # a field PDE, stepped by PottsDynamics
    lattice_domain(PottsDynamics.t, (px, py), (12, 8)), [PottsDynamics.t, px, py], [C], [Dc])

@potts_model AllParts begin
    @kinds medium A
    @parameters begin
        k = 0.1
        r = 0.2
    end
    @variables begin
        x(cell) = 2.0
        excess(cell) = 0.0
        m(model) = 0.0
        gap(model) = 0.0
        acc(cell) = 0.0
        rt(cell), [guess = 1.0]
    end
    @components cells(A) decay = decay
    @lattice Lattice((12, 8))
    @energy cells => (volume - 16.0)^2
    @fields heat
    @equations begin
        D(x) ~ -k * excess
        excess ~ x                     # algebraic: eliminated by mtkcompile
        D(m) ~ r * gap
        gap ~ 1 - m
    end
    @initialization_equations rt^2 ~ volume
    @after_mcs acc ~ Pre(acc) + excess
    @sweep Metropolis(; temperature = 1.0)
end

@named sys = AllParts()
σ = zeros(Int32, 12, 8); σ[3:6, 3:6] .= 1; σ[7:10, 3:5] .= 2   # cells of 16 and 12 sites
prob = PottsProblem(sys, [ownership => σ, kind => [:A, :A]], (0, 5);
    seed = 3, field_solver = ExplicitEuler(substeps = 2))
nothing # hide
```

## A model is an `AbstractSystem` [C1, C2]

A Potts model is a `PottsSystem`, a subtype of ModelingToolkit's `AbstractSystem` that
holds a complete MTK `System` (`PottsDynamics.inner(sys)`) for its quantities, equations and
observed quantities. The lattice, kinds and sweep are the Potts layer around it.

```@example mtk
const MTK = PottsDynamics.ModelingToolkitBase
(sys isa MTK.AbstractSystem, sys isa MTK.System, PottsDynamics.inner(sys) isa MTK.System, MTK.iscomplete(PottsDynamics.inner(sys)))
```

MTK's own accessors work on it and return Symbolics objects:

```@example mtk
MTK.parameters(sys)
```

```@example mtk
MTK.equations(sys)
```

Parameters are MTK parameters, and built-ins such as `kind` and `volume` are MTK inputs
`kind(t)`, `volume(t)` whose values the CPM supplies. What each symbol is in the model (a
cell variable, a built-in, …) is its `potts_entity` metadata:

```@example mtk
(all(MTK.isparameter, MTK.parameters(sys)), MTK.isinput(kind), PottsDynamics.get_potts_entity(kind))
```

`MTK.unknowns`, `MTK.observed`, `MTK.initial_conditions` (each parameter's value),
`MTK.guesses`, `MTK.inputs`, `MTK.outputs`, `MTK.independent_variable`, the metadata and
`nameof` work too, and `sys.k` is the declared symbol `k`. A model is complete
(`MTK.iscomplete(sys)` is `true`), so `sys.k` is never namespaced. Potts models merge with
MTK's `extend` (`@extend`), compose with MTK's `compose`, and rename with MTK's `rename` (and
`@named models[1:n] = Model()`). `PottsDynamics.component(name, system, model)` makes an MTK `System` a
component of the model (for a Catalyst reaction network the system is
`Catalyst.ode_model(complete(rn))`). The component joins as a model-scope component, as with
`@components model name = system`, and its quantities are namespaced, `name₊x`:

```@example mtk
@variables z(PottsDynamics.t) = 1.0
@parameters kz = 0.5
@named zdecay = System([PottsDynamics.D(z) ~ -kz * z], PottsDynamics.t)
composed = compose(sys, [zdecay])
zsol = solve(PottsProblem(composed, [ownership => σ, kind => [:A, :A]], (0, 5); seed = 3,
    field_solver = ExplicitEuler(substeps = 2)), SequentialCPM(); save_everystep = false)
zsol[:zdecay₊z][end]
```

A problem's `p` implements SciMLStructures: `Tunable` is
the floating-point scalar parameters, `Constants` the kind tables (and integer scalars), and CPM
parameters stay plain numbers. A `tunable = false` parameter is in `Constants`. Computed
parameters (a default such as `λ2 = 2λ`) are in neither portion: they are read-only,
and `SciMLStructures.replace` and `repack` derive them again through the model's derivation,
which is registered when a problem of the model is built in the process. Distributed workers
must therefore build the problem themselves before they `repack`; each `repack` of a model with
computed parameters costs one call of one compiled function (`LatticePDE.derivation`).
SymbolicIndexingInterface (SII) indexes a problem, a solution and an integrator by name,
including an algebraic variable that is not stored:

```@example mtk
using PottsDynamics.SymbolicIndexingInterface: getp, getu
sol = solve(prob, SequentialCPM(); saveat = 1)
(k = getp(prob, :k)(prob), x = getu(sol, :x)(sol)[end], excess = sol[:excess][end])
```

`LatticePDE.discretize(PottsDynamics.fields(sys), disc)` gives one SciML problem: an `ODEProblem` of
the rates, or a `DiscreteProblem` of the maps. A field algorithm steps it, and so does an
OrdinaryDiffEq solver. [SciML interop](@ref fields-sciml) shows the keywords of
`discretize`, sparse Jacobians, the integrator and the solution.

A `PDESystem` coupled by `@fields` or `PottsDynamics.couple` stays a plain ModelingToolkit system.
`PottsDynamics.fields(model)` is the `PDESystem` of the model's fields, and
`PottsDynamics.field_inputs(integ)` gives its inputs at the CPM state of an integrator, so
`discretize(PottsDynamics.fields(model), disc; inputs = collect(PottsDynamics.field_inputs(integ)))` solves the
fields with any SciML solver. The result matches the owned run only while σ is frozen: see
[The SciML path](@ref manual-sciml-path).

A field reads as SciML reads a variable in a Potts solution too: `sol[c]` (or `sol[:c]`) is
one grid per save, and `field_series(sol, :c)` is the time-first view of the field over the
saved MCS.

## [The fields under another discretization](@id mtk-discretization)

As above, `PottsDynamics.fields(model)` is a plain ModelingToolkit `PDESystem`, with each binding
written in as its CPM input:

```@example mtk
PottsDynamics.fields(sys) isa PDESystem
```

`PottsProblem(…; discretization)` gives the model's fields to any
`SciMLBase.AbstractDiscretization`. There is no other keyword for it:

1. Leave `discretization` out, or give a `LatticeDiscretization` of the model's lattice:
   the fields are the fused lattice fields, and the run is the same.
2. Give any other discretization: each MCS window steps
   `discretize(PottsDynamics.fields(model), discretization; inputs)`, solved with `field_solver`
   (a SciML algorithm such as `Tsit5()`), on the CPU.

```@example mtk
using PottsDynamics.LatticePDE: LatticeDiscretization, Grid
lprob = remake(prob; discretization = LatticeDiscretization(Grid((12, 8))))
solve(lprob, SequentialCPM())[:c][end] == solve(prob, SequentialCPM())[:c][end]
```

A discretization of the second kind must meet these rules. `PottsProblem` and `remake`
check them and throw an `ArgumentError` otherwise:

- `discretize` takes `inputs = [name => array, …]`, the CPM inputs at that MCS
  ([`PottsDynamics.field_inputs`](@ref) names them).
- The integrator reads and writes each field by name (`getu`, `setu`) as a vector of the
  lattice's sites in column-major order.
- The integrator sets each input and parameter by name (`setp`).

A discretization that grids the domain its own way (such as MethodOfLines') does not meet
them. Each window starts from the fields' current values and the CPM inputs at that MCS.
`remake(prob; discretization = …)` switches it, and a checkpoint loads only into a problem
with an equal discretization.

A discretization of the second kind is refused, with an `ArgumentError`, in these cases:

- a model with aux fields, map fields or masked conditions (`c ~ masked(cond, v)`). The
  lattice fields apply a masked condition to the initial state too, and a discretization's
  problem takes no mask;
- a `repeat` of the fields within one MCS;
- field entries in `solvers`, or `FieldGroups` as `field_solver`;
- a `field_solver` that is a lattice field solver, not a SciML algorithm, or no
  `field_solver`;
- a device backend, given to `PottsProblem` or `solve`.

A `LatticeDiscretization` of the first kind is checked too: its grid must be the lattice's,
its methods `FiniteVolume`, `backend` and `domain` left out, and `T` and `clock` left out
or equal to what the problem sets. The keywords of the window's solve (`reltol`, …) are
not exposed yet.

## The Hamiltonian as Symbolics expressions [C3]

`PottsDynamics.hamiltonian(sys)` gives the `@energy` terms as `domain => expr` pairs of Symbolics
expressions; `PottsDynamics.drives(sys)` gives the drives, and the sweep payload's `constraints`
gives the constraints. Generic code reads the whole sweep definition through MTK's metadata API:

```@example mtk
PottsDynamics.hamiltonian(sys)
```

```@example mtk
spec = MTK.getmetadata(PottsDynamics.inner(sys), PottsDynamics.PottsSweepSpec, nothing)
(MTK.hasmetadata(PottsDynamics.inner(sys), PottsDynamics.PottsSweepSpec), MTK.hasmetadata(decay, PottsDynamics.PottsSweepSpec),
 isequal(spec.hamiltonian, PottsDynamics.hamiltonian(sys)))
```

## Cell and model ODEs through `mtkcompile` [C4]

`PottsDynamics.ode_system(csys, :cell)` and `PottsDynamics.ode_system(csys, :model)` return the
ModelingToolkit `System` that `mtkcompile` produced from a compiled model `csys` (`nothing`
for a scope without ODEs). The algebraic variable `excess` is one of its `observed`
equations, not an unknown, and the problem does not store it:

```@example mtk
csys = mtkcompile(sys)
o = PottsDynamics.ode_system(csys, :cell)
(MTK.isscheduled(o), MTK.unknowns(o), MTK.observed(o))
```

```@example mtk
propertynames(prob.u0.cell)
```

PottsDynamics then lowers these simplified equations into one batched kernel that steps every
cell at once (see [Equations and solvers](@ref manual-equations)).

## Components [C5]

A ModelingToolkit `System` given to `@components` goes through `mtkcompile` like any MTK
model. Only its unknowns after simplification become cell variables (here `decay₊y`, one
per cell), and a clocked system with a `ShiftIndex` goes through MTK's discrete pass (see
[ODEs and ModelingToolkit components in cells](@ref tutorial-cell-odes)):

```@example mtk
sol[:decay₊y][end]
```

## Update rules in MTK's `Pre` form [C6]

A model's update rules are Symbolics equations in ModelingToolkit's `Pre` form that MTK's
generic tools can inspect. `PottsDynamics.updates(sys)` lists each `@before_mcs`, `@after_mcs` and
`@on_copy` statement with its phase, scope and cadence:

```@example mtk
u = only(PottsDynamics.updates(sys))
(u.phase, u.scope, u.every, u.eq)
```

Update rules are not ModelingToolkit events: PottsDynamics compiles and runs them in its sweep,
and the events of its inner `System`, `MTK.discrete_events(PottsDynamics.inner(sys))` and
`MTK.continuous_events(PottsDynamics.inner(sys))`, are empty:

```@example mtk
(MTK.discrete_events(PottsDynamics.inner(sys)), MTK.continuous_events(PottsDynamics.inner(sys)))
```

## Initialization per cell [C7]

`PottsDynamics.initialization_system(csys, :cell)` is a complete `System` whose
`initialization_equations` are the model's `@initialization_equations`, with inputs such
as `volume` as its parameters. When a problem is built, PottsDynamics builds MTK's
`InitializationProblem` of that system and solves its residual for every cell. Here `rt = √volume`, so the two
cells start with different values:

```@example mtk
isys = PottsDynamics.initialization_system(csys, :cell)
integ = init(prob, SequentialCPM(); save_everystep = false)
(MTK.initialization_equations(isys), integ[:rt])
```

Cross-entity and lattice initialization stay in PottsDynamics' own initialization phase (see
[Variables](@ref manual-variables)).

## What ModelingToolkit does not do

- **It does not simulate the CPM sweep** [C9]. `mtkcompile` of a Potts model is PottsDynamics'
  own method and returns a `CompiledPottsSystem`, not an MTK `System`. A Potts model is
  solved through `PottsProblem`; MTK's `ODEProblem` and `JumpProblem` of a Potts model are
  `ArgumentError`s that point there:

  ```@example mtk
  try
      MTK.ODEProblem(sys, [], (0.0, 1.0))
  catch err
      sprint(showerror, err)
  end
  ```

- **Fields are not compiled by MTK** [C8]. A field's equations come from a
  ModelingToolkit `PDESystem`, and `MTK.equations` lists them. MTK does not discretize or
  step them. LatticePDE lowers the `PDESystem` to lattice kernels, and PottsDynamics steps them in
  the MCS loop with the problem's `field_solver`. `PottsDynamics.ode_system(csys, :field)` is an
  `ArgumentError` that gives the SciML route below.

- **Update rules are not MTK events** [C6]. They are compiled and run by PottsDynamics, so a
  reader of `MTK.discrete_events` sees none.

Planned: update rules as ModelingToolkit callbacks (`SymbolicDiscreteCallback`), and
cross-entity initialization through MTK. When either lands, this page changes with it.
