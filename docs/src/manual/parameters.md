# [Parameters: `@parameters`](@id manual-parameters)

`@parameters` declares the numbers of a model with their defaults: scalars, tables per kind, and values
computed from other parameters. You can change them for one problem, during a run or per trajectory of an
ensemble, and the model does not compile again.

```@example params
using PottsDynamics
using PottsDynamics.Layouts

@potts_model Params begin
    @kinds medium dark light
    @parameters begin
        A₀ = 20.0
        V_big = 2A₀                            # computed from A₀
        V₀[kind] = [0.0, V_big, A₀]            # a table computed from A₀
        λ = 1.0
        J[kind, kind] = [0 16 16; 16 2 11; 16 11 14]
        drift[1:2] = [0.5, 0.0]
    end
    @lattice Lattice((40, 40); neighborhood = Moore(1))
    @energy begin
        cells(dark, light) => λ * (volume - V₀[kind])^2
        contacts => J[kind, neighbor_kind]
    end
    @sweep Metropolis(; temperature = 10.0)
end

@named params = Params(; λ = 2.0)          # keyword: a new default
op = layout(Tiling((5, 5); region = (11:30, 11:30), kinds = [:dark, :light]), params)
prob = PottsProblem(params, op, (0, 10))
prob.p
```

`prob.p` holds the values. Read one with `getp(prob, :λ)(prob)`. Change them with `remake`:

```@example params
prob2 = remake(prob; p = [:λ => 5.0, :J => [0 16 16; 16 2 14; 16 14 14]])
getp(prob2, :λ)(prob2), getp(prob2, :J)(prob2)[2, 3]
```

In a callback, write `integ.ps[:T] = 5.0`.

## Forms

| Form | Meaning |
|:---|:---|
| `λ = 1.0` | a scalar |
| `V₀ = 2A₀` | a default computed from other parameters |
| `J[kind, kind] = [0 16; 16 2]` | a table indexed by two kinds (medium first) |
| `V₀[kind] = [0.0, 40.0, 25.0]` | a table indexed by one kind |
| `J[kind, kind] = [0 Jx; Jx 2]` | a table whose entries are computed from other parameters |
| `J[medium, cell] = 16` | one entry of a table, by kind name (below) |
| `J[kind, kind] = 0.0` | the value of every entry not listed by name |
| `μ[kind, kind] = 0.0, [symmetric = false]` | a two-kind table whose (k₁, k₂) and (k₂, k₁) entries differ |
| `d[1:2] = [1.0, 0.5]` | a vector; its components are `d_1`, `d_2` |
| `λ = 1.0, [unit = u"J"]` | a parameter with a unit (see below) |
| `T = 1.0, [tunable = false, bounds = (0, 10), description = "…"]` | a parameter with ModelingToolkit's other metadata (see below) |

## Changing values

`p` can be a vector of pairs, a `Dict` or a NamedTuple (`remake(prob; p = (λ = 5.0,))`), and all three
mean the same change. `u0` takes the same forms. As in SciML, `p = missing` (or `nothing`) keeps the
problem's parameters, and `u0 = missing` keeps its state. An unknown name is an `ArgumentError`.

Values are converted to the problem's number type (`Float64`, or `Float32` for GPU problems), so a
`remake` never changes the compiled code. A variable's default that reads a parameter reads the converted
value (see [Variables](@ref manual-variables)).

## Computed parameters

A computed default such as `V_big = 2A₀` follows its inputs: `remake` with a new `A₀` also
changes `V_big`. The entries of a kind table can be computed the same way
(`V₀[kind] = [0.0, V_big, A₀]` above, or `J[kind, kind] = [0 Jx Jx; Jx 2 Jx-5; Jx Jx-5 14]`),
and the table follows its inputs too.

```@example params
prob3 = remake(prob; p = [:A₀ => 30.0])
getp(prob3, :V_big)(prob3), getp(prob3, :V₀)(prob3)
```

- **Read-only.** A computed parameter can be read everywhere (`getp`, `integ.ps[:V_big]`,
  `sol.ps[:V_big]`), but not written. A write is an `ArgumentError` that names its inputs, and nothing is
  changed. Change the inputs instead.
- **Always current.** It is evaluated again after every change of an input: `remake`, `setp`,
  `integ.ps[:A₀] = 25.0`. Chains follow too: with `β = 2α` and `γ = β + 1`, a new `α` moves both.
- **Fixed on request.** `Params(; V_big = 50.0)` makes `V_big` an ordinary parameter with that value. The
  model then compiles once more.
- **What a default may use.** Earlier parameters, entries of a kind table (`V₀[light]`), Julia's functions
  (`sqrt`, `exp`, `min`, `floor`, `div`, …), comparisons with `ifelse`, `c ? a : b` and `&&`, constants
  such as `π`, and functions registered with `@register_symbolic`.
- **What it may not use.** Variables, built-ins such as `volume`, and `rand()`. Each is an `ArgumentError`
  that names the parameter, as is a function that fails on the values. A call on literal numbers only,
  such as `sqrt(-1.0)`, fails with Julia's own error in the model constructor.

In a table index, a kind's name stands for its number. The medium is 0, and the other kinds follow in
`@kinds` order. So with `@kinds medium dark light`, `V₀[2]` and `V₀[light]` are the same. A model may not
define its own `div` or `÷`.

A whole parameter object, `remake(prob; p = checkpoint.p)`, gives its base values, and the computed ones
are evaluated again.

## Tables by kind name

A table written as a matrix depends on the order of the kinds, and a swapped row is easy to
miss. Write each entry by its kind names instead, one line per entry:

```@example params
@potts_model Named begin
    @kinds medium dark light
    @parameters begin
        V₀[kind] = 0.0                   # every entry not listed below
        V₀[dark] = 40.0
        V₀[light] = 20.0
        J[medium, medium] = 0
        J[medium, dark] = 16
        J[medium, light] = 16
        J[dark, dark] = 2
        J[dark, light] = 11              # also J[light, dark]
        J[light, light] = 14
    end
    @lattice Lattice((40, 40); neighborhood = Moore(1))
    @energy begin
        cells(dark, light) => (volume - V₀[kind])^2
        contacts => J[kind, neighbor_kind]
    end
    @sweep Metropolis(; temperature = 10.0)
end

@named named = Named()
nprob = PottsProblem(named, layout(Tiling((5, 5); region = (11:30, 11:30),
    kinds = [:dark, :light]), named), (0, 10))
getp(nprob, :J)(nprob)
```

- An entry is `J[k₁, k₂] = v` (or `V₀[k] = v` for a one-kind table). `k₁` and `k₂` are kind
  names from `@kinds`, including the medium. `v` is a number or an expression of
  parameters, as in the matrix form.
- A two-kind table is symmetric: `J[dark, light] = v` sets both `J[dark, light]` and
  `J[light, dark]`. List one of the two.
- The line `J[kind, kind] = v` gives the value of every entry that is not listed. Without
  it, list every entry.
- The table becomes the same array as the matrix form. The parameter object, the generated
  code and `remake` are identical, so names cost nothing at run time.
- In a model that extends another (`@extend`) and has no `@kinds` of its own, the entries
  use the kind names the extension binds.

### Asymmetric tables

A table whose (k₁, k₂) and (k₂, k₁) entries differ, such as a cell-surface coefficient
indexed by a cell's kind and its neighbor's, is declared with the option
`symmetric = false` on its `kind, kind` line. An entry then sets one side only:

```julia
μ[kind, kind] = 1.0, [symmetric = false]
μ[dark, light] = 4.0                   # μ[light, dark] stays 1.0
μ[light, dark] = 9.0
```

The option applies to the matrix form too (`μ[kind, kind] = [1 2; 3 4], [symmetric = false]`).
A table without it must be symmetric for every value it takes: when the model is built, in
`remake`, in a setter and in the operating point. An asymmetric value is an `ArgumentError`
that names the two entries.

### Changing entries by name

`remake`, setters and the operating point take a table's entries by name. The entries not
listed keep their values, and a symmetric entry sets both sides:

```@example params
nprob2 = remake(nprob; p = [:J => [(:dark, :light) => 14.0], :V₀ => [:dark => 30.0]])
getp(nprob2, :J)(nprob2)[2, 3], getp(nprob2, :J)(nprob2)[3, 2], getp(nprob2, :V₀)(nprob2)
```

The same entries work in `integ.ps[:J] = [(:dark, :light) => 14.0]`, in the operating
point and in a constructor keyword. In a keyword, the entries apply over the declared
table:

```julia
Model(; name = :m, J = [(:dark, :light) => 1.0])   # the declared J, with this entry
Model(; name = :m, J = 5.0)                        # every entry 5.0
```

Everywhere a table takes one value, an array or entries. One value sets every entry, and an
array replaces the table, its declared value and its entry lines. Outside a model, an entry
names its kinds: `(1, 2) => v` is an `ArgumentError`, because `1` would read as a kind
number, not as a matrix index.

A table with an entry computed from parameters (`J[dark, light] = Jx`) is a computed
parameter: change its inputs (`remake(prob; p = [:Jx => 14.0])`) instead.

### Limits

Each of these is an `ArgumentError` that names the table and the entry, and suggests the fix:

| Mistake | Fix |
|:---|:---|
| a matrix of the wrong size | include the medium's row and column |
| a kind without a value | list it, or add a line `J[kind, kind] = v` |
| an entry with a name that is not a kind | check the spelling, and declare `@kinds` before `@parameters`; in an extension, bind the base's kinds in the `@extend` line |
| an entry given twice, or `J[k₁, k₂]` and `J[k₂, k₁]` in a symmetric table | list one |

## Units and metadata

Parameters, variables and fields can carry units as ModelingToolkit metadata,
`λ = 1.0, [unit = u"J"]`. When the package DynamicQuantities is loaded, compiling the model
checks that every energy term, update and equation is dimensionally consistent. Built-in
quantities (`volume`, `surface`, distances) are in lattice units. Without DynamicQuantities
the units are ignored.

A parameter also takes ModelingToolkit's metadata `tunable`, `bounds` and `description`:

- `tunable = false` moves the parameter from `SciMLStructures.Tunable` to `Constants`.
- `bounds = (lo, hi)` holds at every value the parameter takes. A value outside it is an `ArgumentError`
  that names the bound, and nothing changes.
- `description` is a string that `show` prints with the model's parameters.

!!! details "Parameters as ModelingToolkit objects"
    - Every parameter is a ModelingToolkit parameter (`ModelingToolkitBase.isparameter` is true). A kind
      table is an array parameter, `J[1:n, 1:n]` for `n` kinds with the medium.
    - A model reads a table entry as LatticePDE's registered read `value_at(J, kind, neighbor_kind)`, or
      `value_at(J, kind)` for a one-kind table. A field equation does the same, with two integer inputs.
    - `ModelingToolkitBase.istunable`, `getbounds` and `getdescription` read the metadata. The parameters
      of a component keep theirs.
    - In a component, a binding of parameters, `k2 = 2k`, is the computed parameter `comp₊k2`. An initial
      value of parameters, `y(t) = 2k` or `initial_conditions = [y => 2k]`, is the default of the cell
      variable. An initial value that reads an unknown is an error that names the component.
