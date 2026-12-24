# [API](@id api)

Every documented public name of the packages. PottsDynamics re-exports the CorePotts exports, so
`using PottsDynamics` brings in the names of the PottsDynamics section and of the first CorePotts section.
A public name that is not exported is written qualified (`CorePotts.EVENT_NONE`) or
imported (`using CorePotts: EVENT_NONE`).

```@contents
Pages = ["api.md"]
Depth = 2
```

Some names are experimental: they can change in a 0.x release without deprecation. Their
docstrings say so, and the [Experimental API](@ref experimental-api) page lists them.

## PottsDynamics

The modeling language: `@potts_model`, `PottsProblem` for symbolic models, layouts,
solver specifications, and measurements of a state: `total_energy` and the public, not
exported, `PottsDynamics.boundary_lengths` and `PottsDynamics.anneal` (see [Boundary lengths and annealed
states](@ref manual-analysis)).

[Relation to ModelingToolkit](@ref modelingtoolkit) explains, with examples, how each
part of a model relates to ModelingToolkit; this section lists the functions it uses.

The sweep's definition is visible to ModelingToolkit's generic tools.
`PottsDynamics.hamiltonian(sys)` gives the `@energy` terms as `domain => expr` pairs of Symbolics
expressions, `PottsDynamics.drives(sys)` gives the `@drive` expressions, and the payload's
`constraints` property gives the `@constraint` entries. Generic code detects
a Potts model, and reads its sweep, with MTK's metadata API on the model's inner System:

```julia
using ModelingToolkitBase: getmetadata, hasmetadata
hasmetadata(PottsDynamics.inner(sys), PottsDynamics.PottsSweepSpec)   # true for every Potts model, false for a plain System
spec = getmetadata(PottsDynamics.inner(sys), PottsDynamics.PottsSweepSpec, nothing)
spec.hamiltonian, spec.drives, spec.constraints, spec.temperature, spec.proposal
```

The payload is a description: a Potts model is still solved through `PottsProblem`, and
`ODEProblem`/`JumpProblem` of a Potts model are `ArgumentError`s.

The update rules are visible the same way. `PottsDynamics.updates(sys)` lists every `@before_mcs`,
`@after_mcs` and `@on_copy` statement as written, with its phase, the scope of the variable
it writes, its cadence (a `PottsDynamics.Every`) and its `Equation` in ModelingToolkit's `Pre` form:

```julia
for u in PottsDynamics.updates(sys)
    println(u.phase, " ", u.scope, " ", u.every, ": ", u.eq)   # e.g. after_mcs cell Every(1): x ~ Pre(x) + 1
end
```

PottsDynamics compiles and runs these rules in its sweep; they are not ModelingToolkit events, so
`ModelingToolkitBase.discrete_events(sys)` is empty.

A model's cell and model ODEs are ModelingToolkit systems compiled by `mtkcompile`.
`PottsDynamics.ode_system(csys, :cell)` and `PottsDynamics.ode_system(csys, :model)` return them from a
compiled model `csys` (see [Equations and solvers](@ref manual-equations)).
Its entity-local initialization is too: `PottsDynamics.initialization_system(csys, :cell)` and
`PottsDynamics.initialization_system(csys, :model)` are the systems whose `initialization_equations`
are the model's `@initialization_equations`, solved through MTK's `InitializationProblem`
when a problem is built (see [Variables](@ref manual-variables)).
A model's fields come from a ModelingToolkit `PDESystem`: `@fields` in `@potts_model`, or
`PottsDynamics.couple(model, pdesys; inputs)` outside it, couples it. `PottsDynamics.fields(model)` is the
`PDESystem` of the model's fields, and `PottsDynamics.field_inputs(integ)` gives its inputs at the CPM
state of an integrator (see
[The SciML path](@ref manual-sciml-path)). `using PottsDynamics.Fields` brings the names a field's
`PDESystem` is written with:

```@docs
PottsDynamics.Fields
PottsDynamics.Fields.t
PottsDynamics.Fields.x
PottsDynamics.Fields.y
PottsDynamics.Fields.z
```

`using PottsDynamics.Layouts` brings the initial-state vocabulary (`layout`, its layers, shapes and
point patterns) into scope (see [Layouts](@ref manual-layouts)):

```@docs
PottsDynamics.Layouts
```

```@autodocs
Modules = [PottsDynamics]
Private = false
```

## CorePotts

The numerical layer: lattices and neighborhoods, the algorithms, solutions, ensembles,
callbacks and checkpoints.

```@autodocs
Modules = [CorePotts]
Private = false
Filter = t -> Main.corepotts_exported(t)
```

### Public, not exported

The lattice and randomness primitives, the tracker hooks, the link-store hooks and the
trigger codes that generated code and hand-written models call. Write them qualified
(`CorePotts.with_capacity`) or import them.

```@autodocs
Modules = [CorePotts]
Private = false
Filter = t -> !Main.corepotts_exported(t) && !Main.corepotts_interface(t)
```

### Interface for model compilers

The hooks, defaults and counted host transfers that PottsDynamics builds problems and generates code
against. They are public so that a model compiler can use them; a model does not need them.

```@autodocs
Modules = [CorePotts]
Private = false
Filter = t -> Main.corepotts_interface(t)
```

## PottsModels

Published models as `@potts_model` constructors, and their initial states. The model
constructors and their state functions are documented on their pages in
[Paper models](@ref paper-status); those that no page documents are listed here.

```@autodocs
Modules = [PottsModels]
Private = false
Filter = t -> !Main.on_model_page(t)
```

## PottsModels.Analysis

```@autodocs
Modules = [PottsModels.Analysis]
Private = false
```

## LatticePDE and LatticeFields

The field library has its own API page in the fields section:
[Fields API](@ref fields-api).

## Plotting

The plot functions are in the packages above. They need a Makie backend: `using CairoMakie`
or `using GLMakie`. [Plotting and videos](@ref manual-plotting) shows how to use them.

- CorePotts has [`pottsplot`](@ref), [`pottsboundaries`](@ref) and [`contactmap`](@ref),
  each with a `!` form that adds to an axis.
- LatticeFields has [`fieldplot`](@ref), listed on the [Fields API](@ref fields-api) page.
  PottsDynamics and LatticePDE re-export it.
