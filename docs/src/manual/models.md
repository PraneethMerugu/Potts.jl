# [Models: `@potts_model`](@id manual-models)

`@potts_model Name begin … end` defines a model. Each line in the block is a **section** that starts with
`@`:

```@example models
using PottsDynamics

@potts_model Blobs begin
    @structural_parameters begin
        n = 40                        # lattice size
    end
    @kinds medium blob
    @parameters begin
        λ = 1.0
        V₀ = 30.0
        T = 8.0
    end
    @lattice Lattice((n, n); boundary = Periodic(), neighborhood = Moore(1))
    @energy begin
        cells(blob) => λ * (volume - V₀)^2
        contacts => 10.0 * (kind != neighbor_kind)
    end
    @sweep Metropolis(; temperature = T)
end

@named blobs = Blobs()
```

The macro defines a function `Name(; name, kwargs...)`. Calling it builds the model, a `PottsSystem`, as
ModelingToolkit's `@mtkmodel` does for a system.

## The sections

| Section | Purpose | Page |
|:---|:---|:---|
| `@structural_parameters` | values fixed when the model is built (lattice size, switches) | this page |
| `@kinds` | cell kinds; the first is the medium; `[frozen]` marks obstacles | [Kinds](@ref manual-kinds) |
| `@parameters` | numbers of the model, scalars or kind-indexed tables | [Parameters](@ref manual-parameters) |
| `@variables` | state with a scope: `x(site)`, `x(cell)`, `x(model)`, `e(rel)` | [Variables and scopes](@ref manual-variables) |
| `@lattice`, `@neighborhoods` | the grid and the neighborhoods | [Lattices and neighborhoods](@ref manual-lattice) |
| `@energy` | the terms of the Hamiltonian | [Energy](@ref manual-energy) |
| `@drive` | non-energetic biases of copy attempts | [Drives](@ref manual-drive) |
| `@constraint` | hard rules on copy attempts | [Constraints](@ref manual-constraint) |
| `@before_mcs`, `@after_mcs`, `@on_copy` | discrete updates | [Updates](@ref manual-updates) |
| `@fields` | the fields: a ModelingToolkit `PDESystem`, its inputs bound to site expressions | [Equations and solvers](@ref manual-equations) |
| `@equations` | ODEs for cells and the model, algebraic equations, component couplings | [Equations and solvers](@ref manual-equations) |
| `@components` | ModelingToolkit systems in every cell or once in the model | [Equations and solvers](@ref manual-equations) |
| `@divide` | cell and cluster division | [Lifecycle](@ref manual-lifecycle) |
| `@relationship`, `@link`, `@unlink` | links between cells | [Relationships](@ref manual-relationships) |
| `@observed` | derived quantities | [Observables](@ref manual-observables) |
| `@sweep` | acceptance rule, temperature, MCS duration | [Sweep](@ref manual-sweep) |
| `@extend` | build on another model | this page |
| `@description`, `@metadata` | a description and metadata of the model, as in `@mtkmodel` | this page |

`@lattice` and `@sweep` are required (an extension may inherit them). Other lines in the
block are ordinary Julia, evaluated when the model is built; use them for helper functions.

## Building a model

`@named x = Name(...)` passes `name = :x`; `Name(; name = :x)` is the same. Keyword
arguments change structural parameters and parameter defaults:

```@example models
big = Blobs(; name = :big, n = 80, V₀ = 50.0)
PottsDynamics.lattice(big).dims
```

**Structural parameters** are fixed when the model is built: they size the lattice or
switch sections on and off. **Parameters** can also be changed later, per problem, with
`remake`, without rebuilding anything.

## Conditional sections

An `if` whose branches hold sections is evaluated when the model is built, so a structural
parameter can switch statements on or off:

```@example models
@potts_model MaybeConnected begin
    @structural_parameters begin
        connected = false
    end
    @kinds medium blob
    @lattice Lattice((40, 40); neighborhood = Moore(1))
    @energy begin
        cells(blob) => (volume - 30.0)^2
        contacts => 10.0 * (kind != neighbor_kind)
    end
    if connected
        @constraint connectivity(blob)
    end
    @sweep Metropolis(; temperature = 8.0)
end

MaybeConnected(; name = :b, connected = true)   # `connected = false` has no constraint line
```

Declaring sections (`@structural_parameters`, `@kinds`, `@parameters`, `@variables`,
`@extend`) cannot be conditional.

## Extending a model

`@extend` builds on another model, like ModelingToolkit's `@extend`:

```@example models
@potts_model StickyBlobs begin
    @extend λ, V₀, blob = base = Blobs(; n = 50)
    @parameters μ = 0.5
    @energy cells(blob) => μ * volume       # added to the base's terms
end

@named sticky = StickyBlobs()
```

- `base = Blobs(; n = 50)` builds the base model with keyword overrides.
- `λ, V₀, blob = …` binds names of the base for use in the extension: parameters, variables,
  kinds, neighborhoods.
- Terms, drives, constraints and rules accumulate, base first. An update or equation of
  the same variable replaces the base's.
- An extension without `@lattice`, `@sweep` or `@kinds` inherits the base's. An extension
  that adds kinds lists the base's first: `@kinds medium blob wall[frozen]`.
- Redeclaring a base name overrides it: `@parameters λ = 3.0` gives the base's `λ` a new default, and
  `@variables x(cell) = 1.0` replaces the base's variable `x`. Every expression that reads the name uses
  the new value. A parameter stays a parameter, and a variable a variable (see [Names](#Names)).

`extend(sys, base)` is the functional form.

## Inspecting a model

Printing a model lists its parts. `PottsDynamics.declared_parameters(sys)` and
`PottsDynamics.declared_variables(sys)` return the declared symbols, and `PottsDynamics.lookup(sys, :λ)` finds a quantity by name.
`generated_code(sys)` returns the code PottsDynamics generates (the energy change of a copy,
updates, and so on) as Julia expressions, for the curious.

```@example models
PottsDynamics.declared_parameters(sticky)
```

## Description and metadata

`@description` and `@metadata` work as in ModelingToolkit's `@mtkmodel`:

1. Give `@description` one string.
2. Give `@metadata` entries `Key = value`. Each key is a type.
3. Read them with ModelingToolkit's `description` and `getmetadata`.

```@example models
struct Source end      # a metadata key is a type

@potts_model Described begin
    @description "One cell kind held near a target volume."
    @metadata begin
        Source = "the Models manual"
    end
    @kinds medium host
    @lattice Lattice((8, 8))
    @energy cells(host) => (volume - 9.0)^2
    @sweep Metropolis(; temperature = 1.0)
end

@named described = Described()
MTK = PottsDynamics.ModelingToolkitBase
(MTK.description(described), MTK.getmetadata(described, Source, nothing))
```

The compiled model keeps the description of the model it was compiled from.

## Names

A model has one namespace. A name is one thing only: a kind, a parameter, a variable, an observed
quantity, a neighborhood, a relationship or a component. This includes the names inherited through
`@extend`. Using a name twice is an error that names both uses.

| Reserved | Examples |
|:---|:---|
| built-in quantities | `volume`, `surface`, `kind`, `neighbor_kind`, `owner`, `source`, `target`, `new`, `old`, `mcs`, `position`, `distance`, `id` |
| the two cells of a link | `a`, `b` |
| ModelingToolkit's names | `t`, `D`, `Pre` |
| functions of the model language | `lag`, `window_mean`, `cells`, `Halve`, `Aspherity` |
| the components of a vector `w[1:2]` | `w_1`, `w_2` |
| the unknown `y` of a component `clk` | `clk₊y` |

- An extension overrides a vector as a whole. The new vector may be longer than the base's, but not
  shorter.
- A model constructor is a Julia function in your module. Avoid names of functions that you load, such as
  `Toggle`, `Axis` or `Label` from Makie. Julia warns about such a clash, and the plotting function stops
  working.
