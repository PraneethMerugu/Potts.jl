# The symbolic vocabulary of a Potts model: parameters, scoped variables, built-in names,
# kind tables, relation gathers and the helpers `@potts_model` rewrites expressions into.
#
# Every model quantity is an MTK symbol: parameters are `@parameters` (kind tables are array
# parameters), built-ins are inputs `volume(t) [input = true]`, and each carries what it is
# in the model under the `potts_entity` metadata key (`PottsEntity`). Lowering (`lower.jl`)
# maps entities to state reads.

"""
    PottsEntity

The metadata key `potts_entity`: what a quantity is in a Potts model.

The value is an `Entity`, as in `kind(t) [input = true, potts_entity = Builtin(:kind)]`.
`LatticePDE.pdesystem` refuses a model's built-ins by this tag
(`LatticePDE.pdesystem_refusal`).

See also [`get_potts_entity`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
struct PottsEntity end
Symbolics.option_to_metadata_type(::Val{:potts_entity}) = PottsEntity

"""
    get_potts_entity(x)

Return the `potts_entity` metadata of `x`.

# Arguments
- `x`: a symbolic quantity, or any value.

# Returns
- The `Entity` of `x`, or `nothing` when `x` has none.

See also [`PottsEntity`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
get_potts_entity(x) = info(x)

"""
    Entity(role, name, default, options)

The `potts_entity` metadata value of a model quantity (`[potts_entity = Builtin(:volume)]`):
what it is in the model, its name, its default and options.

- `:param`: scalar parameter (an MTK `@parameters` symbol, `default` value)
- `:kindtable`: kind-indexed array parameter (`J[1:nk, 1:nk]`, read
  `J[kind, neighbor_kind]`), `default` an array over kinds including the medium
- `:site`, `:cell`, `:model`, `:field`, `:link`: scoped state variables `x(t)`
- `:builtin`: names bound by domains (`volume`, `neighbor_kind`, `source`, …), MTK inputs
  `x(t)`
- `:bound`: the iteration variable of a relation gather (`options.relation`, `options.op`)
"""
struct Entity
    role::Symbol
    name::Symbol
    default::Any
    options::NamedTuple
end
"""`Builtin(name)`: the `potts_entity` of the built-in `name` (`volume`, `kind`, …)."""
Builtin(name::Symbol) = Entity(:builtin, name, nothing, (;))

function info(x)
    (
        u = Symbolics.unwrap(x);
        if u isa SymbolicUtils.BasicSymbolic
            SymbolicUtils.getmetadata(u, PottsEntity, nothing)
        else
            nothing
        end
    )
end
role(x) = (i = info(x); i === nothing ? :none : i.role)
function _tag(x, i::Entity)
    return Symbolics.wrap(SymbolicUtils.setmetadata(Symbolics.unwrap(x), PottsEntity, i))
end

_sym(name::Symbol) = Symbolics.unwrap(only(Symbolics.@variables $name))

# ---------------------------------------------------------------------------------------
# Built-in names

const BUILTIN_NAMES = (
    :volume, :surface, :kind, :neighbor_kind, :owner, :neighbor_owner, :id, :generation,
    :weight, :source, :target, :old, :new, :mcs, :position, :a, :b, :distance, :cluster,
    :cluster_volume, :cluster_surface, :time, :site, :neighbor_site,
    :major_length, :minor_length, :eccentricity, :orientation, :polar_moment,
    :local_components, :ring_arcs, :ring_cells, :ring_medium, :direction, :euler,
    :euler_full, :pieces, :pieces_full,
    :largest_piece,
    :largest_piece_full, :birth, :pivot, :angle, :curvature, :daughter,
    :common_surface_area, :interface_centroid,
)

# A built-in is an MTK input `name(t)`: the CPM supplies its value wherever it is read.
_builtin(n::Symbol) = _tag(only(Symbolics.@variables $n(t) [input = true]), Builtin(n))
"""Built-in symbols, one per name in `BUILTIN_NAMES` (shared by every model)."""
const B = NamedTuple{BUILTIN_NAMES}(map(_builtin, BUILTIN_NAMES))
# Text shown to users (statement descriptions, errors) names a built-in as written in a
# model, `volume`, not as the MTK input it is, `volume(t)`.
const _BUILTIN_CALL_TEXT = Regex(
    "(?<![\\w′₊])(" *
        join(sort(collect(string.(BUILTIN_NAMES)); by = length, rev = true), "|") *
        ")\\(t\\)"
)
_builtin_text(s::AbstractString) = replace(s, _BUILTIN_CALL_TEXT => s"\1")

# Tracker deltas substituted during ΔH derivation (not user-visible)
const DVOLUME = _tag(_sym(:δvolume), Entity(:delta, :volume, nothing, (;)))
const DSURFACE = _tag(_sym(:δsurface), Entity(:delta, :surface, nothing, (;)))
const DCSURFACE = _tag(
    _sym(:δcluster_surface),
    Entity(:delta, :cluster_surface, nothing, (;))
)
# not deltas: the cell's moment-tensor descriptors after the copy (not additive)
const DMAJOR = _tag(_sym(:δmajor_length), Entity(:delta, :major_length, nothing, (;)))
const DMINOR = _tag(_sym(:δminor_length), Entity(:delta, :minor_length, nothing, (;)))
const DECCENTRICITY = _tag(
    _sym(:δeccentricity),
    Entity(:delta, :eccentricity, nothing, (;))
)
const DORIENTATION = _tag(_sym(:δorientation), Entity(:delta, :orientation, nothing, (;)))
const DPOLAR = _tag(_sym(:δpolar_moment), Entity(:delta, :polar_moment, nothing, (;)))
# The cell built-ins computed from the moment trackers (`m1`, `m2`), each by the CorePotts
# function of its name, and exact after a copy by `<name>_after`
const _SHAPE_NAMES = (
    :major_length, :minor_length, :eccentricity, :orientation, :polar_moment,
)
const DEULER = _tag(_sym(:δeuler), Entity(:delta, :euler, nothing, (;)))
const DEULER_FULL = _tag(_sym(:δeuler_full), Entity(:delta, :euler_full, nothing, (;)))
# not deltas: a cell's pieces and largest piece after the copy
const DPIECES = _tag(_sym(:δpieces), Entity(:delta, :pieces, nothing, (;)))
const DLARGEST = _tag(_sym(:δlargest_piece), Entity(:delta, :largest_piece, nothing, (;)))
const DPIECES_FULL = _tag(_sym(:δpieces_full), Entity(:delta, :pieces_full, nothing, (;)))
const DLARGEST_FULL = _tag(
    _sym(:δlargest_piece_full),
    Entity(:delta, :largest_piece_full, nothing, (;))
)

# `euler(; adjacency)` and `euler(c; adjacency)` (D-192): `@potts_model` rewrites a
# call of `euler` to this. Each adjacency is its own built-in (one tracker column each);
# `:face` is the bare `euler`. On a hexagonal lattice the two are the same (D-192 Q4).
const _EULER_ADJACENCIES = (:face, :full)
function _euler_builtin(adjacency)
    adjacency isa Symbol && adjacency in _EULER_ADJACENCIES || throw(
        ArgumentError(
            "`euler(; adjacency = $(repr(adjacency)))`: the adjacency is `:face` (the \
                default) or `:full`"
        )
    )
    return adjacency === :face ? B.euler : B.euler_full
end
# `surface(; per_length = true)` and `surface(c; per_length = true)` (AUTHORING §12.1):
# `@potts_model` rewrites a call of `surface` to this. The surface count is divided by a
# marker that compilation replaces with the per-length constant of the surface relation
# (`CorePotts.per_length_scale`), so the value is in units of boundary length. The marker
# prints as `per_length_scale(surface)`, so a message that shows an unfolded expression
# reads in the user's terms.
const PER_LENGTH_SURFACE = _tag(
    _sym(Symbol("per_length_scale(surface)")), Entity(:per_length, :surface, nothing, (;))
)
_per_length_surface(x, per_length::Bool) = per_length ? x / PER_LENGTH_SURFACE : x
_surface(; kws...) = _per_length_surface(B.surface, _per_length_kw("surface", kws))
function _surface(c; kws...)
    return _per_length_surface(_index(B.surface, c), _per_length_kw("surface", kws))
end
function _surface(args...; kws...)
    throw(
        ArgumentError(
            "`surface` takes at most one cell, got $(length(args)) arguments; write \
                `surface`, `surface(; per_length = true)` or `surface(old; per_length)`"
        )
    )
end
# The keywords of `surface(…)` and `contacts(…)`: only `per_length`, a literal `Bool`
function _per_length_kw(what, kws)
    for k in keys(kws)
        k === :per_length || throw(
            ArgumentError(
                "`$what` takes only the keyword `per_length`, got `$k`; remove `$k`"
            )
        )
    end
    v = get(kws, :per_length, false)
    v isa Bool || throw(
        ArgumentError(
            "`$what(…; per_length = $v)`: `per_length` is a literal `true` or `false`; \
                to scale by a parameter, multiply the term by it"
        )
    )
    return v
end

_euler(; adjacency = :face) = _euler_builtin(adjacency)
_euler(c; adjacency = :face) = _index(_euler_builtin(adjacency), c)
function _euler(args...; kwargs...)
    throw(
        ArgumentError(
            "`euler` takes at most one cell (`euler(old; adjacency)`) and only the \
                keyword `adjacency`"
        )
    )
end

# Cell-scope `pieces` and `largest_piece` (D-189 ruling 9): the number of connected
# components of a cell's sites and the site count of the largest, under `:face` (the bare
# names) or `:full` adjacency, exact trackers like `euler`. `pieces(c, shell(target))` stays
# the shell fold (`_Pieces`); `@potts_model` rewrites a bare `pieces` to
# `_bare_pieces(pieces)` and a call of `largest_piece` to `_largest_piece`.
function _pieces_builtin(name, adjacency)
    adjacency isa Symbol && adjacency in _EULER_ADJACENCIES || throw(
        ArgumentError(
            "`$name(; adjacency = $(repr(adjacency)))`: the adjacency is `:face` (the \
                default) or `:full`"
        )
    )
    name === :pieces && return adjacency === :face ? B.pieces : B.pieces_full
    return adjacency === :face ? B.largest_piece : B.largest_piece_full
end
_largest_piece(; adjacency = :face) = _pieces_builtin(:largest_piece, adjacency)
_largest_piece(c; adjacency = :face) = _index(_pieces_builtin(:largest_piece, adjacency), c)
function _largest_piece(args...; kwargs...)
    throw(
        ArgumentError(
            "`largest_piece` takes at most one cell (`largest_piece(old; adjacency)`) and \
                only the keyword `adjacency`"
        )
    )
end

# ---------------------------------------------------------------------------------------
# Declarations

"""
`parameter(name, default; unit, tunable, bounds, description)`: a scalar model parameter,
with MTK's metadata: `unit` (`VariableUnit`), `tunable = false` (out of
`SciMLStructures.Tunable`, into `Constants`), `bounds = (lo, hi)` (checked at build and at
every write) and `description` (shown with the model). The metadata is MTK's own, so
`ModelingToolkitBase.istunable`, `getbounds` and `getdescription` read it.
"""
function parameter(
        name::Symbol, default; unit = nothing, tunable = true,
        bounds = nothing, description = nothing, origin = nothing
    )
    return _with_meta(
        _tag(
            _param(name; tunable = _tunable(name, tunable)), Entity(
                :param, name, default,
                _origin(_meta_options(name, tunable, bounds, description), origin)
            )
        ), unit, bounds, description
    )
end
# a component's bound parameter keeps where it was bound, `(component, name)`, for its
# messages
_origin(opts, ::Nothing) = opts
_origin(opts, o) = (; opts..., origin = o)
# (`tunable = false` through MTK's own declaration: its metadata key is not public)
function _param(name::Symbol; tunable::Bool = true)
    tunable && return Symbolics.unwrap(only(ModelingToolkitBase.@parameters $name))
    return Symbolics.unwrap(only(ModelingToolkitBase.@parameters $name [tunable = false]))
end
function _tunable(name, t)
    return if t isa Bool
        t
    else
        throw(
            ArgumentError(
                "parameter `$name`: `tunable` is `true` or `false`; got $(repr(t))"
            )
        )
    end
end

_with_unit(x, ::Nothing) = x
function _with_unit(x, u)
    return Symbolics.wrap(
        SymbolicUtils.setmetadata(Symbolics.unwrap(x), ModelingToolkitBase.VariableUnit, u)
    )
end
# MTK's metadata on a parameter's symbol (only what is given: a parameter without metadata
# keeps its plain symbol)
function _with_meta(x, unit, bounds, description)
    x = _with_unit(x, unit)
    u = Symbolics.unwrap(x)
    bounds === nothing ||
        (u = SymbolicUtils.setmetadata(u, ModelingToolkitBase.VariableBounds, bounds))
    description === nothing ||
        (
        u = SymbolicUtils.setmetadata(
            u, ModelingToolkitBase.VariableDescription,
            description
        )
    )
    return Symbolics.wrap(u)
end
# the metadata a parameter's entity keeps (`tunable`, `bounds` as Float64), checked here
function _meta_options(name, tunable, bounds, description)
    tunable isa Bool ||
        throw(ArgumentError("parameter `$name`: `tunable` is `true` or `false`; \
            got $(repr(tunable))"))
    description === nothing || description isa AbstractString ||
        throw(ArgumentError("parameter `$name`: `description` is a string; \
            got $(repr(description))"))
    opts = tunable ? (;) : (; tunable)
    bounds === nothing && return opts
    (
        bounds isa Tuple && length(bounds) == 2 && all(b -> b isa Real, bounds) &&
            !any(isnan, bounds) &&
            bounds[1] <= bounds[2]
    ) || throw(
        ArgumentError(
            "parameter `$name`: `bounds` is a pair `(lo, hi)` of numbers with " *
                "lo ≤ hi (`bounds = (0, 2)`); got $(repr(bounds))"
        )
    )
    return (; opts..., bounds = (Float64(bounds[1]), Float64(bounds[2])))
end
# a value of parameter `i` outside its declared bounds (every entry of a kind table); `ps`,
# the model's parameters, lets a computed parameter name the inputs to change
function _check_bounds(i::Entity, v, ps = nothing)
    b = get(i.options, :bounds, nothing)
    b === nothing && return v
    for x in (v isa AbstractArray ? v : (v,))
        b[1] <= x <= b[2] && continue
        head = string(
            "parameter `", i.name, "` = ", v isa AbstractArray ? "$v (entry $x)" : x,
            " is outside its declared bounds (", _bnum(b[1]), ", ", _bnum(b[2]), ")"
        )
        ps !== nothing && _is_symbolic(i.default) &&
            throw(ArgumentError(string(head, ": ", _computed_message(ps, i))))
        throw(
            ArgumentError(
                string(
                    head,
                    ": give a value in them, or change `bounds` in its declaration"
                )
            )
        )
    end
    return v
end
_bnum(x) = isinteger(x) && isfinite(x) ? string(Int(x)) : string(x)

"""
`kind_parameter(name, values; symmetric = nothing, …)`: a parameter indexed by kind (medium
included), the array parameter `name[1:n]` or `name[1:n, 1:m]` of `values`' shape. It is
read through LatticePDE's `value_at` (`J[kind, neighbor_kind]` in a model), never MTK's
`getindex`, which a compiled template cannot take with an input index. A two-kind table is
symmetric unless `symmetric = false`; the value is checked against the model's kinds when
the model is built (`_check_kind_table`).
"""
function kind_parameter(
        name::Symbol, values; unit = nothing, tunable = true,
        bounds = nothing, description = nothing, symmetric = nothing
    )
    (values isa AbstractArray && ndims(values) in (1, 2)) ||
        throw(ArgumentError("kind table `$name` takes a vector (one value per kind) or a \
            matrix; got $(repr(values))"))
    symmetric === nothing || symmetric isa Bool || throw(
        ArgumentError(
            "kind table `$name`: `symmetric` is `true` or `false`; got $(repr(symmetric))"
        )
    )
    symmetric === nothing || ndims(values) == 2 || throw(
        ArgumentError(
            "kind table `$name[kind]` has one kind axis; `symmetric` applies to a \
                two-kind table `$name[kind, kind]`"
        )
    )
    n = size(values)
    x = if _tunable(name, tunable)
        if length(n) == 1
            only(ModelingToolkitBase.@parameters $name[1:n[1]])
        else
            only(ModelingToolkitBase.@parameters $name[1:n[1], 1:n[2]])
        end
    else
        if length(n) == 1
            only(ModelingToolkitBase.@parameters $name[1:n[1]] [tunable = false])
        else
            only(ModelingToolkitBase.@parameters $name[1:n[1], 1:n[2]] [tunable = false])
        end
    end
    return _with_meta(
        _tag(
            x, Entity(
                :kindtable, name, values,
                _table_options(
                    _meta_options(name, tunable, bounds, description), symmetric
                )
            )
        ),
        unit, bounds, description
    )
end

function _kind_word(k)
    (
        u = _unwrap(k); i = u isa SymbolicUtils.BasicSymbolic ? info(u) : nothing;
        i === nothing ? repr(k) : string(i.name)
    )
end

# --- Kind tables: every written form becomes one array here ------------------------------
#
# A kind table (`J[kind, kind]`, `V₀[kind]`) is written as a vector or matrix (medium
# first), as one value for every entry, or as entry lines `J[k₁, k₂] = v`.
# `_kind_table` turns each into the array; everything after it (the parameter's symbol,
# checks, compilation, `remake`) sees only the array. Entries are keyed by kind number
# inside a model (a kind name is its number there) and by kind name everywhere else
# (`remake`, setters, operating points and constructor keywords).

# `J[dark, light]` for an entry key `ks` of table `name`
function _entry_text(name, kinds, ks)
    word(k) = k isa Integer && 0 <= k < length(kinds) ? string(kinds[k + 1]) :
        k isa Symbol ? string(k) : _kind_word(k)
    return string(name, "[", join(map(word, ks), ", "), "]")
end
_entry_value_text(v) = v isa AbstractString ? repr(v) : string(v)

# the 0-based kind number of `k` in an entry of table `name`. With `by_name` (`remake`,
# setters, operating points and constructor keywords) an entry names its kinds; a number
# there is refused, since it would read as a kind number, not as a matrix index.
function _entry_kind(name, kinds, ks, k, by_name::Bool = false)
    if by_name && !(k isa Symbol)
        names = join((":$(kinds[min(i + 1, length(kinds))])" for i in 1:length(ks)), ", ")
        throw(
            ArgumentError(
                "kind table `$name`: the entry key \
                    `$(repr(length(ks) == 1 ? ks[1] : ks))` gives `$(repr(k))`, not a \
                    kind name; give kind names, \
                    $(length(ks) == 1 ? names : "($names)") => v (the kinds are \
                    $(join(kinds, ", ")))"
            )
        )
    end
    if k isa Integer && !(k isa Bool)
        0 <= k < length(kinds) && return Int(k)
    elseif k isa Symbol
        i = findfirst(==(k), kinds)
        i === nothing || return i - 1
    end
    what = k isa Integer && !(k isa Bool) ? "kind number $k" :
        k isa Symbol ? "`$k`" : "`$(_kind_word(k))`"
    throw(
        ArgumentError(
            "kind table `$name`: $what in `$(_entry_text(name, kinds, ks))` is not a \
                kind; " *
                "the kinds are $(join(kinds, ", ")) (the medium first)"
        )
    )
end

"""
    _kind_table(name, nd, kinds, value, entries = (); symmetric = true, base = nothing,
                by_name = false)

The array of kind table `name` with `nd` kind axes, in a model whose kinds (the medium
first) are `kinds`. `value` is the declared value: an array (returned as given, with no
`entries`), `nothing` (no value: every entry listed) or one value for every
entry. `entries` are `ks => v` with `ks` a kind or a tuple of kinds. With `symmetric` (two
kind axes), (k₁, k₂) also sets (k₂, k₁). `base`, an array, gives the unlisted entries (in
`remake` and setters, the current table). With `by_name`, entry keys must be kind names
(`Symbol`s); inside a model, where a kind name is its number, they are numbers.
"""
function _kind_table(
        name::Symbol, nd::Integer, kinds, value, entries = ();
        symmetric::Bool = true, base = nothing, by_name::Bool = false
    )
    nk = length(kinds)
    if value isa AbstractArray
        ndims(value) == nd || throw(
            ArgumentError(
                "kind table `$name` has $nd kind $(nd == 1 ? "axis" : "axes") but its \
                    value is a $(join(size(value), "×")) array; give " *
                    (nd == 1 ? "a vector (one value per kind)" : "a matrix")
            )
        )
        isempty(entries) && return value
        throw(
            ArgumentError(
                "kind table `$name` is written both as an array and as entry lines \
                    `$(_entry_text(name, kinds, first(entries)[1]))` = …; give its other \
                    entries one value (`$name[$(join(fill("kind", nd), ", "))] = 0.0`) \
                    instead of the array, or keep only the array"
            )
        )
    end
    value === nothing && isempty(entries) && base === nothing && throw(
        ArgumentError(
            "kind table `$name` has no value: give a $(nd == 1 ? "vector" : "matrix") " *
                "(medium first), one value for every entry, or its entries by kind \
                name (`$name[$(join(fill("k", nd), ", "))] = v`)"
        )
    )
    nk >= 1 || throw(
        ArgumentError(
            "kind table `$name`: declare the kinds (@kinds) before the parameters"
        )
    )
    shape = ntuple(_ -> nk, nd)
    A = Any[nothing for _ in CartesianIndices(shape)]
    given = Dict{NTuple{nd, Int}, Any}()     # entry → its key as written
    for (key, v) in entries
        ks = key isa Tuple ? key : (key,)
        length(ks) == nd || throw(
            ArgumentError(
                "kind table `$name`: the entry `$(_entry_text(name, kinds, ks))` has \
                    $(length(ks)) $(length(ks) == 1 ? "kind" : "kinds"); the table has \
                    $nd kind $(nd == 1 ? "axis" : "axes")"
            )
        )
        ix = NTuple{nd, Int}(map(k -> _entry_kind(name, kinds, ks, k, by_name) + 1, ks))
        cells = symmetric && nd == 2 ? unique([ix, reverse(ix)]) : [ix]
        for c in cells
            haskey(given, c) || continue
            prev, pv = given[c]
            this = _entry_text(name, kinds, ks)
            was = _entry_text(name, kinds, prev)
            same = prev == ks
            sym = " (the table is symmetric: one entry sets both; declare it \
                `[symmetric = false]` for an asymmetric table)"
            throw(
                ArgumentError(
                    if same
                        "kind table `$name`: the entry `$this` is given twice; keep one"
                    elseif isequal(pv, v)
                        "kind table `$name`: `$this` repeats `$was`; keep one" * sym
                    else
                        "kind table `$name`: `$this = $(_entry_value_text(v))` conflicts \
                            with `$was = $(_entry_value_text(pv))`; keep one" * sym
                    end
                )
            )
        end
        for c in cells
            A[c...] = v
            given[c] = (ks, v)
        end
    end
    for c in CartesianIndices(A)
        t = Tuple(c)
        haskey(given, t) && continue
        if base !== nothing
            A[c] = base[c]
        elseif value !== nothing
            A[c] = value
        end
    end
    if base === nothing && value === nothing
        missing_ = [
            Tuple(c) for c in CartesianIndices(A)
                if !haskey(given, Tuple(c)) && (!symmetric || nd == 1 || issorted(Tuple(c)))
        ]
        if !isempty(missing_)
            shown = join(
                (
                    "`$(_entry_text(name, kinds, map(i -> i - 1, m)))`" for m in
                        first(missing_, 4)
                ),
                ", "
            )
            more = length(missing_) > 4 ? " and $(length(missing_) - 4) more" : ""
            medium = any(m -> 1 in m, missing_) ?
                " (the medium, $(kinds[1]), is a kind of every table too)" : ""
            throw(
                ArgumentError(
                    "kind table `$name`: no value for $shown$more$medium; give " *
                        (length(missing_) == 1 ? "it" : "them") * ", or one value for \
                        every entry not listed, `$name[$(join(fill("kind", nd), ", "))] = \
                        0.0`"
                )
            )
        end
    end
    E = mapreduce(typeof, promote_type, A)
    return E[a for a in A]
end

# an asymmetric table keeps `symmetric = false` among its options (a symmetric one, the
# default, keeps none)
_table_options(opts, symmetric) = symmetric === false ? (; opts..., symmetric) : opts
_is_symmetric_table(i::Entity) = get(i.options, :symmetric, true) === true

# an entry of a table as a number, or `nothing` for an expression of parameters
function _table_number(a)
    u = _unwrap(a)
    if u isa SymbolicUtils.BasicSymbolic
        return SymbolicUtils.isconst(u) ? SymbolicUtils.unwrap_const(u) : nothing
    end
    return u isa Number ? u : nothing
end

# The value `A` of kind table `name` against the model's kinds (the medium first): one
# entry per kind along every axis and, for a symmetric two-kind table, `A[i, j] == A[j, i]`
# wherever both are numbers (entries that are expressions are checked on their values when
# the problem is built). Run when the model is built and after every change of the value.
function _check_kind_table(name, A, kinds, symmetric::Bool)
    nk = length(kinds)
    nk >= 1 || throw(
        ArgumentError(
            "kind table `$name`: the model has no kinds; declare them with @kinds, the \
                medium first (`@kinds medium cell`)"
        )
    )
    if !all(==(nk), size(A))
        nd = ndims(A)
        hint = if nk >= 2 && all(==(nk - 1), size(A))
            " It has one entry too few per axis: the first " *
                (nd == 1 ? "entry" : "row and column") * " is the medium's " *
                "($(kinds[1]), kind 0). Add " * (nd == 1 ? "it" : "them") * "."
        else
            ""
        end
        throw(
            ArgumentError(
                "kind table `$name` is $(join(size(A), "×")); the model has $nk kinds \
                    with the medium ($(join(kinds, ", "))), so it needs " *
                    join(fill(nk, nd), "×") * "." * hint * " Or write it by kind name, " *
                    "`$name[$(join((kinds[min(i + 1, nk)] for i in 1:nd), ", "))] = v`."
            )
        )
    end
    (symmetric && ndims(A) == 2) || return nothing
    for j in 1:nk, i in 1:(j - 1)
        a, b = _table_number(A[i, j]), _table_number(A[j, i])
        (a === nothing || b === nothing || a == b || isequal(a, b)) && continue
        throw(
            ArgumentError(
                "kind table `$name` is symmetric, but `$name[$(kinds[i]), $(kinds[j])]` = \
                    $a and `$name[$(kinds[j]), $(kinds[i])]` = $b: make them equal, or \
                    declare the table `$name[kind, kind] = …, [symmetric = false]`"
            )
        )
    end
    return nothing
end

const SCOPES = (:site, :cell, :model, :field, :link)
# The scope keywords a declaration writes, `x(scope)`: each is the role of its variables.
# `x(link)` is a link variable of the model's only relationship (D-394, completing the link
# rename of N7; the role was `:edge` before #265).
const SCOPE_KEYWORDS = SCOPES
# What a quantity of role `role` is, in a message: `a link variable`, `a field`
function _role_noun(role::Symbol)
    role === :field && return "a field"
    role in SCOPES && return "a $role variable"
    role === :param && return "a parameter"
    role === :kindtable && return "a kind table"
    role === :builtin && return "a built-in"
    role === :observed && return "an observed quantity"
    return "not a declared variable"
end
# A declared quantity written `x(t)`, a scoped variable or a built-in input: one leaf of an
# expression (walks never descend into its call of `t`).
_is_quantity_call(i) = i !== nothing && (i.role in SCOPES || i.role === :builtin)

"""
`variable(x, scope; default, guess, options...)`: tag an `x(t)` variable with its scope.
Without `default` the variable starts at 0.0 and is free for `@initialization_equations`;
`guess` (MTK's guess metadata) seeds its initialization solve. A scope outside
`SCOPE_KEYWORDS` names a relationship: `rest(bond)` is a link variable of `@relationship
bond` (option `relationship = :bond`; `mtkcompile` checks the name). `rest(link)` belongs to
the model's only relationship.

A field takes `[lattice_level = Coarse(k)]` (LatticePDE's [`Coarse`](@ref)): it lives on
the lattice coarsened by `k` per axis, its array has one value per node (a block of `k`
sites per axis), and its equation runs there. Its fine reads (`kind`, other site reads) are
folded over each block. A CPM read of the field at a site reads the node whose block holds
the site, so `integral(c) / volume` is the cell's average over its sites. An `@on_copy`
write to it and `clear_on_ownership_change` are refused (a node holds sites of several
owners).
"""
const _VARIABLE_OPTIONS = (
    :clear_on_ownership_change, :vector, :index, :relationship,
    :reference, :lattice_storage, :bounds, :lattice_level,
)

# `default` when no value was written (`x(cell)`, D-170): the variable starts at 0.0 as
# before, and is marked `PottsNoValue`, so that initialization solves for it when its
# scope's initialization conditions name it. A written value (`= 0.0` included) fixes it.
struct _NoValue end
const _NO_VALUE = _NoValue()
"""Metadata key marking a variable declared without a value; see `_written`."""
struct PottsNoValue end
function _written(x)
    (
        u = Symbolics.unwrap(x);
        !(
            u isa SymbolicUtils.BasicSymbolic &&
                SymbolicUtils.getmetadata(u, PottsNoValue, false)
        )
    )
end

function variable(
        x, scope::Symbol; default = _NO_VALUE, unit = nothing,
        guess = nothing, type = nothing, kwargs...
    )
    written = !(default isa _NoValue)
    written || (default = type === CellRef ? 0 : 0.0)
    options = NamedTuple(kwargs)
    # `partner(cell)::CellRef` (R6, D-066 item 5): a cell variable holding a slot id (0:
    # none)
    if type !== nothing
        u0 = Symbolics.unwrap(x)
        n0 = SymbolicUtils.iscall(u0) ? nameof(SymbolicUtils.operation(u0)) : nameof(u0)
        type === CellRef || throw(
            ArgumentError(
                "variable `$n0`: `::$type` is not a variable type; the one declared " *
                    "type is `CellRef` (`$n0(cell)::CellRef`, a reference to a cell)"
            )
        )
        scope === :cell ||
            throw(ArgumentError("variable `$n0`: a `CellRef` is a cell variable, \
                `$n0(cell)::CellRef`"))
        (default isa Integer && !(default isa Bool) && default >= 0) || throw(
            ArgumentError(
                "variable `$n0`: a `CellRef` defaults to a cell id or 0 (no reference), \
                    got $(repr(default))"
            )
        )
        options = (; options..., reference = true)
    end
    if !(scope in SCOPES)
        haskey(options, :relationship) && throw(
            ArgumentError(
                "`relationship` is given twice; specify it either as `name(rel)` or \
                    `[relationship = rel]`, not both"
            )
        )
        options = (; options..., relationship = scope)
        scope = :link
    end
    u = Symbolics.unwrap(x)
    name = SymbolicUtils.iscall(u) ? nameof(SymbolicUtils.operation(u)) : nameof(u)
    haskey(options, :relationship) && scope !== :link &&
        throw(ArgumentError("variable `$name`: `relationship` applies to link variables"))
    for (k, v) in pairs(options)
        k in _VARIABLE_OPTIONS || throw(
            ArgumentError(
                "variable `$name`: unknown option `$k` " *
                    "(options: `unit`, `guess`, `clear_on_ownership_change`; a field " *
                    "also takes `lattice_storage`, `bounds` and `lattice_level`)"
            )
        )
        k === :clear_on_ownership_change && v === true && !(scope in (:site, :field)) &&
            throw(ArgumentError("variable `$name`: `clear_on_ownership_change` applies to \
                site variables"))
        # `[lattice_storage = Float16 | Float32 | Float64]` (P5 role model): a field's own
        # storage type, narrower or wider than the state type `T` (its kernels compute in
        # the group's `compute_type`, and each store rounds once to the storage)
        k === :lattice_storage && !(scope === :field && v in (Float16, Float32, Float64)) &&
            throw(
            ArgumentError(
                "variable `$name`: `lattice_storage` applies to fields and is `Float16`, " *
                    "`Float32` or `Float64` (the state type `T` is the default storage; \
                        got " *
                    (v isa Type ? string(v) : repr(v)) *
                    (scope === :field ? ")" : " on a variable that is not a field)")
            )
        )
        # `[bounds = (lo, hi)]` on a field (field metadata): the interval its values stay
        # in, which the stability bound takes for a coefficient that reads the field
        if k === :bounds
            scope === :field || throw(
                ArgumentError(
                    "variable `$name`: `bounds` applies to fields (`@variables " *
                        "c(..) = 0.5 [bounds = (0, 1)]` in a PDESystem: the interval the \
                            field's values stay in)"
                )
            )
            (
                v isa Tuple && length(v) == 2 && all(b -> b isa Real, v) &&
                    !any(isnan, v) &&
                    v[1] <= v[2]
            ) || throw(
                ArgumentError(
                    "variable `$name`: `bounds` is a pair `(lo, hi)` of numbers with lo " *
                        "≤ hi (`bounds = (0, 1)`); got $(repr(v))"
                )
            )
        end
        # `[lattice_level = Coarse(k)]` on a field: the grid coarsened by `k` per axis
        # (LatticePDE's metadata); its CPM reads read the node whose block holds the site
        if k === :lattice_level
            scope === :field || throw(
                ArgumentError(
                    "variable `$name`: `lattice_level` applies to fields (`@variables " *
                        "c(..) = 0.5 [lattice_level = Coarse(4)]` in a PDESystem: the \
                            field on the grid coarsened by 4)"
                )
            )
            v isa Coarse || throw(
                ArgumentError(
                    string(
                        "variable `", name,
                        "`: `lattice_level` is a grid, `Coarse(k)` (k a power ",
                        "of two: the lattice coarsened by k sites per axis); got ", repr(v),
                        if v isa Integer && v >= 1 && ispow2(v)
                            "; write `lattice_level = Coarse($v)`"
                        else
                            ""
                        end
                    )
                )
            )
            get(options, :clear_on_ownership_change, false) === true && v.k > 1 && throw(
                ArgumentError(
                    "variable `$name`: `clear_on_ownership_change` with `lattice_level " *
                        "= $v`: a node of the coarse grid holds a block of sites of " *
                        "several owners, so one site's change cannot clear it; drop one \
                            of the two options"
                )
            )
        end
    end
    haskey(options, :bounds) && (
        options = (;
            options..., bounds = (Float64(options.bounds[1]), Float64(options.bounds[2])),
        )
    )
    # `Coarse(1)` is the lattice itself: no level
    haskey(options, :lattice_level) && options.lattice_level.k == 1 &&
        (options = NamedTuple(k => v for (k, v) in pairs(options) if k !== :lattice_level))
    v = _with_unit(_tag(x, Entity(scope, name, default, options)), unit)
    written || (v = _with_metadata(v, PottsNoValue, true))
    # `[guess = g]` (MTK's variable metadata): seeds the variable's initialization solve
    guess === nothing || (v = ModelingToolkitBase.setguess(v, guess))
    return v
end
function _with_metadata(x, key, value)
    return Symbolics.wrap(SymbolicUtils.setmetadata(Symbolics.unwrap(x), key, value))
end

# ---------------------------------------------------------------------------------------
# Vector quantities: `p(cell)[1:2]`, `d[1:3] = …` declare scalar components `p_1, p_2, …`
# (tagged `vector = :p, index = i`) and bind `p` to this vector of them.

"""
    QuantityVector

A declared vector quantity (`@variables p(cell)[1:2]`, `@parameters d[1:2]`): an
`AbstractVector` of its scalar components `p_1, p_2, …`, which are ordinary variables or
parameters. `p[i]` is component `i`; `p[new]` (a cell or site) the vector there; `Pre(p)`,
`p ~ rhs`, `dot`, `norm`, `normalize` and arithmetic act component-wise.
"""
struct QuantityVector <: AbstractVector{Num}
    name::Symbol
    components::Vector{Num}
end
Base.size(v::QuantityVector) = size(v.components)
Base.getindex(v::QuantityVector, i::Int) = v.components[i]

_component_name(name, i) = Symbol(name, :_, i)
_component(v, i) = v isa Union{AbstractVector, Tuple} ? v[i] : v
function _vector_length(r)
    r isa AbstractUnitRange && first(r) == 1 && return length(r)
    throw(
        ArgumentError(
            "vector quantities are declared with a range `1:n` (e.g. `p(cell)[1:2]`)"
        )
    )
end

"""
`vector_variable(name, 1:n, scope; default, unit, options...)`: components `name_i` of a
vector variable.
"""
function _check_components(name, v, n)
    v isa Union{AbstractVector, Tuple} && length(v) != n &&
        throw(ArgumentError("`$name` has $n components; got $(length(v)) values"))
    return v
end

function vector_variable(
        name::Symbol, r, scope::Symbol; default = _NO_VALUE,
        unit = nothing, guess = nothing, options...
    )
    n = _vector_length(r)
    _check_components(name, default, n)
    _check_components(name, guess, n)
    return QuantityVector(
        name, [
            variable(
                only(Symbolics.@variables $(_component_name(name, i))(t)), scope;
                default = _component(default, i), unit = _component(unit, i),
                guess = _component(guess, i), vector = name, index = i, options...
            ) for i in 1:n
        ]
    )
end
"""`vector_parameter(name, 1:n, default; unit, tunable, bounds, description)`: components
`name_i` of a vector parameter (the metadata applies to every component)."""
function vector_parameter(
        name::Symbol, r, default; unit = nothing,
        tunable = true, bounds = nothing, description = nothing
    )
    n = _vector_length(r)
    _check_components(name, default, n)
    return QuantityVector(
        name, [
            _with_meta(
                _tag(
                    _param(_component_name(name, i); tunable = _tunable(name, tunable)),
                    Entity(
                        :param, _component_name(name, i), _component(default, i),
                        (;
                            vector = name, index = i,
                            _meta_options(name, tunable, bounds, description)...,
                        )
                    )
                ),
                _component(unit, i), bounds, description
            ) for i in 1:n
        ]
    )
end

"""`lhs ~ rhs` in updates and equations: component-wise for vectors."""
_eq(a, b) = a ~ b
function _eq(a::AbstractVector, b)
    b isa AbstractVector || return [x ~ b for x in a]
    length(a) == length(b) ||
        throw(DimensionMismatch("`~` between vectors of lengths $(length(a)) \
            and $(length(b))"))
    return [x ~ y for (x, y) in zip(a, b)]
end
"""`D(x)`, component-wise for vectors."""
_D(x) = D(x)
_D(v::AbstractVector) = map(_D, v)

function _dot(a::AbstractVector, b::AbstractVector)
    length(a) == length(b) ||
        throw(DimensionMismatch("dot of vectors of lengths $(length(a)) and $(length(b))"))
    return sum(a .* b)
end
_norm(a::AbstractVector) = sqrt(sum(abs2, a))
"""`normalize(v)`: `v / norm(v)`, and zero where `norm(v) == 0`."""
_normalize(a::AbstractVector) = (n = _norm(a); [ifelse(n > 0, x / n, zero(x)) for x in a])

"""
State of one model build: the bound-variable and draw counter, the spatial dimension of
the lattice being declared (for `centroid()`, `displacement(c)`) and a one-shot flag set
just before an `@extend` base's constructor runs. Every constructor call gets its own state
(`_in_build`) except that base, so builds on other threads or tasks, or other models built
inside a model's body, never share or reset it.
"""
mutable struct _Build
    count::Int
    dim::Int
    enter::Bool
    # inside a variable's default (`_init_draws_begin`): its draws, numbered -1, -2, …
    # there and not in `count`
    indefault::Bool
    initcount::Int
end
_Build(count, dim, enter) = _Build(count, dim, enter, false, 0)
const _BUILD = Base.ScopedValues.ScopedValue{Union{Nothing, _Build}}(nothing)
"""The current build's state (task-local outside a constructor, e.g. at the REPL)."""
function _build()
    b = _BUILD[]
    b === nothing || return b
    return get!(() -> _Build(0, 0, false), task_local_storage(), :potts_build)::_Build
end
"""Run a model constructor body: a fresh build state unless it is an `@extend` base, which
continues the outer model's numbering."""
function _in_build(f)
    b = _BUILD[]
    b !== nothing && b.enter && (b.enter = false; return f())
    return Base.ScopedValues.with(f, _BUILD => _Build(0, 0, false))
end
"""`f(args...; kws...)` as an `@extend` base: numbering continues, and the outer model's
lattice dimension is kept. Only `f`'s own build continues the outer state; any other model
built meanwhile (in `f`'s body) gets its own."""
function _nested(f, args...; kws...)
    b = _build()
    dim = b.dim
    b.enter = true
    try
        return f(args...; kws...)
    finally
        b.enter = false
        b.dim = dim
    end
end
_set_dim!(d) = (_build().dim = d)
_next_number!() = (_build().count += 1)

"""
A variable's default is evaluated between `_init_draws_begin()` and
`_init_draws_end(saved)` (`@variables`, in a `try … finally`, with no closure: a closure
would capture the constructor's locals). Its draws are numbered within it (-1, -2, … in
order) and not counted among the model's draws (D-397). A default's `k`-th draw is
addressed by its variable's `Potts.init.<name>` stream and `k - 1`, so a random default
never moves the address of another draw.
"""
function _init_draws_begin()
    b = _build()
    saved = (b.indefault, b.initcount)
    b.indefault, b.initcount = true, 0
    return saved
end
function _init_draws_end(saved::Tuple{Bool, Int})
    b = _build()
    b.indefault, b.initcount = saved
    return nothing
end
# the number of a new `rand()` draw: the model's next, or (in a default) the default's next
_draw_number!() = (b = _build(); b.indefault ? -(b.initcount += 1) : _next_number!())
_in_default() = _build().indefault
function _lattice_dim()
    if (d = _build().dim) > 0
        return d
    else
        throw(ArgumentError("`centroid()` and `displacement(c)` need the model's @lattice \
            declared before them"))
    end
end

# ---------------------------------------------------------------------------------------
# Symbolic operations recognised by lowering (the field operator `laplacian` is
# LatticePDE's)

# `x[i]` and `J[a, b]` in a model are LatticePDE's registered reads `value_at(x, i)` (an
# explicit site or cell, `act[target]`, or a kind-table entry `Dk[kind]`) and `value_at(J,
# a, b)`.
"""
`gather(n, anchor, body, cond)`: fold of `body` over relation neighbors `n` of `anchor`.
"""
function gather end

gather(n, a, b, c) = throw(ArgumentError("`gather` is symbolic-only"))
"""
`population(n, body, cond)`: fold of `body` over live cells or sites `n` (`n`'s metadata).
"""
population(n, b, c) = throw(ArgumentError("`population` is symbolic-only"))

Symbolics.@register_symbolic gather(n, a, b, c)
Symbolics.@register_symbolic population(n, b, c)
"""`cell_centroid(k)`: coordinate `k` of the current cell's centroid (cell scope)."""
cell_centroid(k) = throw(ArgumentError("`cell_centroid` is symbolic-only"))
"""
`copy_displacement(c, k)`: change of cell `c`'s centroid along axis `k` by the copy
(proposal scope).
"""
copy_displacement(c, k) = throw(ArgumentError("`copy_displacement` is symbolic-only"))
Symbolics.@register_symbolic cell_centroid(k)
Symbolics.@register_symbolic copy_displacement(c, k)

"""
`centroid(k)`: coordinate `k` of the cell's centroid (lattice units; periodic axes wrap
into the lattice). Cell scope: updates, equations, division conditions and rules, observed.
"""
_centroid(k::Integer) = cell_centroid(Num(k))
_centroid() = Num[_centroid(k) for k in 1:_lattice_dim()]
"""
`centroid(c, k)`: coordinate `k` of the centroid of the cell that reference `c` names
(`sibling(k)`, a `CellRef`, `root(cluster)`, a fold's cell), in `centroid(k)`'s convention:
lattice units, embedded on a hexagonal lattice, periodic axes wrapped into [1, L + 1). A
dead referent or 0 reads 0. Between sweeps: cell and site updates, field equations,
`@convert_sites` decisions (`sibling(owner, k)` names a site's cluster member), division
conditions and rules, `@observed`, folds. In copy scope only drives read it, as the centroid
before the copy; not in energies (no ΔH), constraints or on-copy updates.
"""
_centroid(c, k) = Symbolics.wrap(ref_centroid(_symarg(c), _symarg(k)))

# called only when a value is computed outside a model's statements: a default (evaluated
# from parameters alone, with no lattice or state)
function _GEOMETRY_DEFAULT(name)
    return "`$name` reads the lattice and the cells, so it cannot be computed in a " *
        "default value (defaults are expressions of parameters); write it in an update, \
            equation or @observed"
end
"""`ref_centroid(c, k)`: coordinate `k` of the centroid of referent `c` (cell scope)."""
ref_centroid(c, k) = throw(ArgumentError(_GEOMETRY_DEFAULT("centroid(c, k)")))
Symbolics.@register_symbolic ref_centroid(c, k)
"""
`ref_separation(a, b, k)`: component `k` of the minimum-image `centroid(a) − centroid(b)`.
"""
ref_separation(a, b, k) = throw(ArgumentError(_GEOMETRY_DEFAULT("separation")))
Symbolics.@register_symbolic ref_separation(a, b, k)
"""`axis_minimum_image(d, k)`: `d` wrapped to the image nearest 0 on axis `k`."""
axis_minimum_image(d, k) = throw(ArgumentError(_GEOMETRY_DEFAULT("minimum_image")))
Symbolics.@register_symbolic axis_minimum_image(d, k)

"""
`minimum_image(d, axis)`: on a periodic axis of length L, the representative of `d` modulo L
nearest 0 (|d| = L/2 keeps its sign); on a closed axis `d` itself. `axis` is a literal
lattice axis. Lattice units; inputs are assumed within one period. A pure function of `d`
and the lattice: every scope, drives, constraints and energies included. Square lattices (on
a hexagonal one use `separation`).
"""
_minimum_image(d, k) = Symbolics.wrap(axis_minimum_image(_symarg(d), _symarg(k)))

"""
`separation(a, b)`: the minimum-image vector `centroid(a) − centroid(b)` of the cells two
references name, N components (`separation(a, b)[k]`, `norm(separation(a, b))`). On a square
lattice component k is `minimum_image(centroid(a, k) − centroid(b, k), k)`; on a periodic
hexagonal lattice it is the embedded nearest image on the rhombic torus (the distance
`CorePotts.centroid_distance` measures). A dead referent, or the reference 0, gives 0 in
every component (it is not the distance to the medium): guard a read whose referents may be
dead with `alive(ref)`, e.g.
`ifelse(alive(sibling(nucleus)), norm(separation(id, sibling(nucleus))), d₀)`. Available
where `centroid(c, k)` is.
"""
function _separation(a, b)
    return Num[
        Symbolics.wrap(ref_separation(_symarg(a), _symarg(b), Num(k)))
            for k in 1:_lattice_dim()
    ]
end
"""
`displacement(c, k)`: how far the copy moves the centroid of cell `c` (`new` or `old`) along
axis `k` (minimum image on periodic axes; zero for the medium or other cells). Proposal
scope: drives and on-copy updates, e.g. persistent motion
`copy => -μ * (px[new] * displacement(new, 1) + px[old] * displacement(old, 1) + …)`.
"""
_displacement(c, k::Integer) = copy_displacement(c, Num(k))
_displacement(c) = Num[_displacement(c, k) for k in 1:_lattice_dim()]

"""
`integral(x)`: the sum of the site expression `x` over the cell's sites (cell scope; divide
by `volume` for the mean). Read in an update block it is fresh: it reflects the
state after the copy sweep, and the new value of every variable of `x` written bare in the
same block (the reading update runs after the writer, and the integral is recomputed in
between). Recomputed at the start of the after-MCS phases, after each update that writes
one of its variables when something reads it later, and at the MCS boundary.
`integral(Pre(x))` (update blocks only) folds the values before the block. A fold over
`cells` or `sites` in `x` that does not read the site (e.g. `mean(volume[c] for c in
cells)`) is the same at every site: it is computed once per recomputation, not per site.
Folds that draw `rand()`, and folds nested inside a fold that reads the site, stay per site.
"""
cell_integral(x) = throw(ArgumentError("`integral` is symbolic-only"))
Symbolics.@register_symbolic cell_integral(x)
"""`cluster_integral_sum(y)`: `y = cell_integral(x)` summed over the alive members of the
current cell's compartment cluster (`integral(x; over = cluster)`, E7)."""
function cluster_integral_sum(y)
    throw(ArgumentError("`integral(x; over = cluster)` is symbolic-only"))
end
Symbolics.@register_symbolic cluster_integral_sum(y)
"""Cell-state name of the tracker for `integral(x)`."""
function _integral(x; over = nothing)
    if over ===
            nothing
        return cell_integral(x isa Num ? x : Num(x))
    else
        return _integral_over(x, over)
    end
end

# `integral(x; over = cluster)` (E7, D-243): the site expression `x` summed over the sites
# of every alive member of the cell's cluster. The integrand is in site scope: a bare
# `volume` (and a bare cell variable) is the value of the site's owner, the member the site
# belongs to so `integral(volume; over = cluster)` is Σ_members V_m².
function _integral_over(x, over)
    u = _unwrap(over)
    (u isa SymbolicUtils.BasicSymbolic && isequal(u, _unwrap(B.cluster))) || throw(
        ArgumentError(
            "`integral(x; over = …)`: `over` is `cluster` (the alive members of the \
                cell's compartment cluster); got `$over`"
        )
    )
    y = _unwrap(x isa Num ? x : Num(x))
    sub = Dict{Any, Any}(_unwrap(B.volume) => _unwrap(value_at(B.volume, B.owner)))
    for v in _bare_vars(y)
        info(v).role === :cell && (sub[v] = _unwrap(value_at(Symbolics.wrap(v), B.owner)))
    end
    y = Symbolics.substitute(y, sub; fold = Val(false), filterer = _pair_scope)
    return Symbolics.wrap(cluster_integral_sum(cell_integral(Symbolics.wrap(y))))
end
# named by content (`_symkey`), not by Symbolics' hash, which differs between builds
# (D-107), of the operand as stored (its site-independent folds read from slots, D-110)
function _integral_name(x)
    return Symbol(:integral_, string(_fnv64(_symkey(_integral_operand(x))); base = 62))
end

"""`history_lag(x, k)`: `x` at the end of the MCS `k` before the current one."""
history_lag(x, k) = throw(ArgumentError("`history_lag` is symbolic-only"))
Symbolics.@register_symbolic history_lag(x, k)

"""
`history_window(x, n)`: the sum of `x` at the ends of the `n` MCS before the current one
(`history_lag(x, 1) + … + history_lag(x, n)`), read from the history ring in one loop; 0
for `n = 0` (`window_mean(x, 1)`).
"""
history_window(x, n) = throw(ArgumentError("`history_window` is symbolic-only"))
Symbolics.@register_symbolic history_window(x, n)

# the operations that read a history ring rather than the variable
_is_history_op(op) = op === history_lag || op === history_window

"""
`Pre(x)`: the value of `x` before the update being written (MTK). A two-argument
`Pre(x, k)` is refused: the lag of `x` is `lag(x, k)` (renamed in v0.5, D-394).
"""
_pre(x) = _builtin_now(ModelingToolkitBase.Pre(x))
# MTK's `Pre` distributes over a call's arguments, and a built-in is a function of `t`, so
# `Pre(w[new])` is `value_at(Pre(w), Pre(new))`. A built-in is an input the CPM supplies
# when the statement runs; it has no previous value: `Pre(new)` is `new`.
function _builtin_now(x)
    u = _unwrap(x)
    u isa SymbolicUtils.BasicSymbolic || return x
    sub = Dict{Any, Any}()
    _walk_all(u) do y
        if iscall(y) && operation(y) isa ModelingToolkitBase.Pre &&
                role(arguments(y)[1]) === :builtin
            sub[y] = arguments(y)[1]
        end
    end
    isempty(sub) && return x
    r = Symbolics.substitute(u, sub; fold = Val(false))
    return x isa Num ? Symbolics.wrap(r) : r
end
_pre(v::AbstractVector) = [_pre(x) for x in v]
# `Pre(x, k)` was renamed `lag(x, k)` in v0.5 (D-394)
function _pre(x, k)
    i = x isa AbstractVector ? nothing : info(x)
    n = i === nothing ? "x" : string(i.name)
    throw(
        ArgumentError(
            "`Pre($n, $k)`: the lag of a quantity is `lag($n, $k)` (renamed from \
                `Pre(x, k)` in v0.5); `Pre(x)`, with one argument, is the value of `x` \
                before the update"
        )
    )
end

"""
`lag(x, k)`: the value of the site, field, cell or model quantity `x` at the end of the
MCS `k` before the current one (the MCS boundary, after the lifecycle), read from a ring
buffer of depth `k`. `x` reads variables, `volume`, `surface` and the moment descriptors
(D-399), indexed by the term's own cells and sites; a site variable may also be read at a
given site (`lag(q[232], 2)`), even one that a copy writes, and a contact, site, link,
angle, interfaces or cluster term may read the lag of a cell variable that an on-copy
update writes (`lag(y[owner], 2)`): a copy changes the current value and not the ring.
`lag(x, 1)` is `Pre(x)` unless `x` changed earlier in the same MCS. Before the run
started, the lag is the initial value. A cell made during the run (a
division, `@create` or `@convert_sites`) starts its own history: it reads its value at birth
until its first MCS boundary; after it, a lag that reaches back past that boundary reads the
value there. Inside `divide!` and an `@create` `init!`, a new cell's lags read its current
value; its birth value is fixed when the phase that made it ends. A division daughter does
not inherit the mother's history. Lags are available where the MCS clock is: energies,
updates, equations, division conditions and rules, link rules; not in copy-step code.
"""
_lag(v::AbstractVector, k::Integer) = [_lag(x, k) for x in v]
function _lag(x, k::Integer)
    (k >= 1 || throw(ArgumentError("lag(x, k) needs k ≥ 1")); history_lag(x, Num(k)))
end
# a lag names its depth: `lag(x)` and a non-integer `k` are refused with the form
function _lag(x, k)
    throw(ArgumentError("`lag(x, k)` takes an integer number of MCS k ≥ 1; got `$k`"))
end
function _lag(x)
    i = x isa AbstractVector ? nothing : info(x)
    n = i === nothing ? "x" : string(i.name)
    throw(
        ArgumentError(
            "`lag($n)`: a lag names how many MCS back it reads, `lag($n, k)` with an \
                integer k ≥ 1 (`lag($n, 1)` is the value at the end of the previous MCS); \
                `Pre($n)`, with one argument, is the value before the update"
        )
    )
end

"""
`window_mean(x, n)`: the mean of `x` over the last `n` MCS, the current value included:
`(x + lag(x, 1) + … + lag(x, n - 1)) / n`, with `lag(x, k)` the lag of `x` (so the window
counts MCS, whatever the cadence of the update that writes `x`). `x` is a site, field, cell
or model quantity (a variable, `volume`, `surface` or a moment descriptor), or an
expression of them; `n` is a literal integer ≥ 1. Early in the
run, and early in a new cell's life, the lags read the values `lag(x, k)` gives there, so
the mean is always over `n` values. Available where `lag(x, k)` is.
"""
function _window_mean(x, n::Integer)
    n >= 1 || throw(ArgumentError("window_mean(x, n) needs n ≥ 1"))
    # also for n = 1 (a window of no lags): the operand and context checks are the same
    return (x + history_window(x, Num(n - 1))) / n
end
_window_mean(v::AbstractVector, n::Integer) = [_window_mean(x, n) for x in v]
_window_mean(x, n) = throw(ArgumentError("window_mean(x, n): `n` is a literal integer"))

"""
`_nonzero(x)`: a Boolean node of a discrete component read from its slot (stored in the
model's scalar type as exact 0/1): `true` unless the stored value is zero. Symbolically it
has symtype `Bool`, so it stands in for the MTK `Bool` variable in the component's rules.
"""
_nonzero(x::Real) = !iszero(x)
_nonzero(x::Bool) = x
Symbolics.@register_symbolic _nonzero(x)::Bool

"""`random_uniform(n)`: the `n`-th authored draw of a model, uniform in (0, 1)."""
random_uniform(n) = throw(ArgumentError("`random_uniform` is symbolic-only"))
Symbolics.@register_symbolic random_uniform(n)

"""
`rand()` inside a model: a uniform draw in (0, 1), fresh per MCS and per cell (or site),
from its own counter-based stream (reproducible on any backend and schedule). Available in
updates, equations, division conditions and rules; not in energies, drives or constraints
(a random ΔH would break detailed balance). In a cell variable's default
(`clock(cell) = rand(0:74)`) it is drawn once per cell when the state is built (D-397).
"""
_rand() = random_uniform(Num(_draw_number!()))

# ---------------------------------------------------------------------------------------
# Helpers the macro rewrites user syntax into

"""`x[i...]` inside a model: indexing of symbolic quantities, `getindex` otherwise."""
# a Bool quantity (a node of a discrete component) read at a cell stays a Bool
function _index(x::Num, i)
    (
        _no_class_index(i);
        if SymbolicUtils.symtype(Symbolics.unwrap(x)) <: Bool
            _nonzero(value_at(x, i))
        else
            value_at(x, i)
        end
    )
end
# the vector at a cell/site
_index(x::QuantityVector, i::Num) = Num[value_at(c, i) for c in x.components]
_index(x::QuantityVector, i::Integer) = x.components[i]
_index(x::Symbolics.Arr, i) = (_no_class_index(i); value_at(x, i))           # a kind table
_index(x::Symbolics.Arr, i, j) = (_no_class_index(i, j); value_at(x, i, j))
_index(x, i...) = (_no_class_index(i...); getindex(x, i...))

"""
`neighbor(x)` (alias `x′`) of a site (or field) variable `x`: its value at the other site of
a contact pair (`x[neighbor_site]`; a bare `x` in a contact term is `x[site]`, the pair's
first site).
"""
function _primed(x::Num)
    role(x) in (:site, :field) ||
        throw(ArgumentError("`neighbor($(x))`: only site and field variables have a value \
            at the other site of a contact pair"))
    return value_at(x, B.neighbor_site)
end
function _primed(x::QuantityVector)
    return QuantityVector(
        Symbol(x.name, '′'), Num[
            value_at(c, B.neighbor_site)
                for c in x.components
        ]
    )
end

# `&&`, `||`, `!` in models become the symbolic `&`, `|`, `!` (operands are pure, so
# non-short-circuit evaluation is equivalent).
# `b` and the branches are thunks: short-circuit/lazy on real values, as in plain Julia.
_andq(a::Bool, b) = a && b()
_andq(a, b) = a & b()
_orq(a::Bool, b) = a || b()
_orq(a, b) = a | b()
_notq(a) = !a
_ifelseq(c::Bool, a, b) = c ? a() : b()
_ifelseq(c, a, b) = ifelse(c, a(), b())

# `div(a, b)` and `a ÷ b` in models: `div` rounding toward zero, registered (Symbolics has
# no `div` on `Num`). Floats use Base's generic formula, which stays in the operands' type
# (Base's `div` on Float32 goes through Float64, which GPUs reject): equal to Base's where
# the quotient is exact in the type (|a / b| < 2^24 in Float32). Integers keep `div`.
_intdiv(a, b) = div(a, b)
_intdiv(a::Integer, b::Integer) = div(a, b)
_intdiv(a::T, b::T) where {T <: AbstractFloat} = round((a - rem(a, b)) / b)
_intdiv(a::Real, b::Real) = _intdiv(promote(a, b)...)
Symbolics.@register_symbolic _intdiv(a, b)
# piecewise constant: zero derivative (as `floor`)
Symbolics.@register_derivative _intdiv(a, b) I Symbolics.unwrap(Num(0))

"""Neighbors of `anchor` over a relation spec, as the iterator of a gather."""
struct Around{R}
    relation::R
    anchor::Any
end
_around(spec, anchor) = Around(spec, anchor)

"""`fold(body(n) for n in R(s) if cond(n))`: a gather when `R` is a relation, a population
fold for `cells(k)`, else plain Julia."""
function _fold_or_gather(fold, body, R, s, cond; kws...)
    R isa ShellRelation && return _shell_fold(fold, body, Around(R, s), cond; kws...)
    R isa Union{CorePotts.AbstractRelationSpec, RelationRef} &&
        return _gather(fold, body, Around(R, s), cond; kws...)
    (isempty(kws) || (_symbolic_kws(fold) && (R in (cells, members, neighbors)))) ||
        return if cond === nothing
        _plain_fold(fold)((body(n) for n in R(s)); kws...)
    else
        _plain_fold(fold)((body(n) for n in R(s) if cond(n)); kws...)
    end
    # `contacts(rel)` (D-150)
    R isa ContactDomain && return _contact_fold(fold, body, R(s), cond)
    R === cells && return _population(fold, body, cells(s), cond; kws...)
    # a cluster's members (R6)
    R === members && return _population(fold, body, members(s), cond; kws...)
    # a cell's neighbors (#172)
    R === neighbors && return _neighbor_fold(fold, body, neighbors(s), cond; kws...)
    _plain_fold(fold)
    return if cond === nothing
        fold(body(n) for n in R(s))
    else
        fold(body(n) for n in R(s) if cond(n))
    end
end

"""
`fold(body(n) for n in itr if cond(n))`: a population fold over `cells(…)`/`sites`, else
plain Julia.
"""
function _fold_iter(fold, body, itr, cond; kws...)
    itr === cells && (itr = CellDomain(Int[]))
    pop = itr isa _Population
    nb = itr isa NeighborsDomain
    (isempty(kws) || ((pop || nb) && _symbolic_kws(fold))) || return if cond === nothing
        _plain_fold(fold)((body(n) for n in itr); kws...)
    else
        _plain_fold(fold)((body(n) for n in itr if cond(n)); kws...)
    end
    pop && return _population(fold, body, itr, cond; kws...)
    nb && return _neighbor_fold(fold, body, itr, cond; kws...)
    # a cell's contacts (D-150)
    itr isa ContactDomain && return _contact_fold(fold, body, itr, cond)
    _plain_fold(fold)
    return if cond === nothing
        fold(body(n) for n in itr)
    else
        fold(body(n) for n in itr if cond(n))
    end
end

"""
    _plain_fold(fold) -> fold

`fold` for a generator over a plain Julia iterator inside a model. `argmax` and `only` are
refused: over a neighborhood or a population they give the element, while Julia's generator
form gives a position, so the same spelling would mean two things.
"""
function _plain_fold(fold::F) where {F}
    (fold === argmax || fold === only) && throw(
        ArgumentError(
            "`$fold(x for … in itr)` over a plain Julia iterator inside a \
                model: inside models this spelling folds over a neighborhood, `cells`, \
                `members` or `sites` and gives the element; write `argmax(f, itr)` or \
                `only(itr)` for a plain collection"
        )
    )
    return fold
end

const _POPULATION_FOLDS = (
    :sum, :mean, :var, :minimum, :maximum, :argmax, :only, :count, :any, :all,
)

# Keywords on a population fold stay symbolic: `_fold_options` accepts `var`'s `corrected`
# and names any other keyword in its error, instead of a host fold over no cells
_symbolic_kws(fold) = nameof(fold) in _POPULATION_FOLDS

# The options of the fold `op` with keywords `kws` (`var`'s `corrected`, default `true`)
function _fold_options(op, kws)
    for (k, v) in pairs(kws)
        (op === :var && k === :corrected && v isa Bool) || throw(
            ArgumentError(
                "`$op(…; $k = $(repr(v)))`: " * (
                    op === :var ? "`var` takes only `corrected = true | false`" :
                        "`$op` over a neighborhood or a population takes no keywords"
                )
            )
        )
    end
    return op === :var ? (; corrected = get(kws, :corrected, true)) : (;)
end

function _population(fold, body, d, cond; kws...)
    op = nameof(fold)
    op in _POPULATION_FOLDS ||
        throw(ArgumentError("`$op` over a population is not supported; use one \
            of $_POPULATION_FOLDS"))
    k = _next_number!()
    role = d isa SiteDomain ? :bound_site : :bound_cell
    kinds = d isa SiteDomain ? Int[] : d.kinds
    opts = _fold_options(op, kws)
    op in (:argmax, :only) && Threads.atomic_add!(_CHECKED_BUILT, 1)
    name = Symbol(role === :bound_cell ? :c_ : :s_, k)
    n = _tag(_sym(name), Entity(role, :n, nothing, (; op, kinds, opts...)))
    b = body(n)
    c = cond === nothing ? true : cond(n)
    # the alive cells of the enclosing cell's cluster `d.cluster`
    if d isa MembersDomain
        same = _index(B.cluster, n) == Symbolics.wrap(outer_value(_symarg(d.cluster)))
        c = c === true ? same : same & c
    end
    return _picked(population(n, b, c), n, b)
end

# A fold that picks a cell (`argmax(… for c in cells(k))`, `only(owner[n] for n in …)`) is a
# reference: it reads 0 (the medium) when it found none
_picked(f, n, b) = _element_kind(info(n), n, b) === :cell ? Symbolics.wrap(as_ref(f)) : f

const FOLDS = (
    :sum, :prod, :mean, :var, :geomean, :log1p_geomean, :minimum, :maximum, :argmax,
    :only, :count, :any, :all, :distinct, :pieces,
)

# A fold over `shell(s)`. Two folds lower to the same code as a ring builtin (D-193):
# `distinct(owner[n] for n in shell(target) if owner[n] != 0)` is `ring_cells`,
# `count(owner[n] == 0 for n in shell(target))` is `ring_medium`.
function _is_true(x)
    x = _unwrap(x)
    return x === true || (
        x isa SymbolicUtils.BasicSymbolic && SymbolicUtils.isconst(x) &&
            SymbolicUtils.unwrap_const(x) === true
    )
end
function _shell_fold(fold, body, a::Around, cond; kws...)
    _shell_anchor(a.anchor)
    count0 = _build().count
    g = _gather(fold, body, a, cond; kws...)
    (iscall(_unwrap(g)) && operation(_unwrap(g)) === gather) || return g
    n, anchor, b, c = arguments(_unwrap(g))
    if isequal(_unwrap(anchor), _unwrap(B.target))
        own = _unwrap(_index(B.owner, n))
        op = nameof(fold)
        alias = if op === :distinct && isequal(_unwrap(b), own) &&
                isequal(_unwrap(c), _unwrap(_index(B.owner, n) != 0))
            B.ring_cells
        elseif op === :count && isequal(_unwrap(b), _unwrap(_index(B.owner, n) == 0)) &&
                _is_true(c)
            B.ring_medium
        else
            nothing
        end
        if alias !== nothing
            _build().count = count0            # the fold numbers nothing, as the builtin
            return alias
        end
    end
    return g
end

"""`log1p_geomean(itr)`: `exp(mean(log1p.(max.(itr, 0)))) − 1`."""
log1p_geomean(itr) = expm1(sum(v -> log1p(max(zero(v), v)), itr) / length(itr))
"""`geomean(itr)`: geometric mean, zero if any value is zero (Niculescu et al. 2015)."""
geomean(itr) = any(iszero, itr) ? zero(first(itr)) : exp(sum(log, itr) / length(itr))
"""`mean(itr)`: arithmetic mean (a fold over neighborhoods inside models)."""
mean(itr) = sum(itr) / length(itr)
"""
`var(itr; corrected = true)`: the variance of `itr` (a fold over neighborhoods and
populations inside models), as `Statistics.var`: the sample variance with
`corrected = true` (divided by `n - 1`), the population variance with `corrected = false`
(by `n`). `NaN` for fewer than two values, or for no value with `corrected = false`; an
empty input of a float type gives that type's `NaN`. Welford's one-pass update, stable in
`Float32`.
"""
function var(itr; corrected::Bool = true)
    y = iterate(itr)
    if y === nothing
        E = eltype(itr)
        return E <: Number && isconcretetype(E) ? oftype(float(zero(E)), NaN) : NaN
    end
    x, state = y
    n, m = 1, float(x)
    s = zero(m)
    while (y = iterate(itr, state)) !== nothing
        x, state = y
        n += 1
        d = x - m
        m += d / n
        s += d * (x - m)
    end
    return n <= corrected ? oftype(s, NaN) : s / (n - corrected)
end

"""
    _gather(fold, body, around, cond)

`fold(body(n) for n in around if cond(n))` with a fresh bound site variable `n`.
"""
function _gather(fold, body, a::Around, cond = nothing; adjacency = nothing, kws...)
    op = nameof(fold)
    op in FOLDS ||
        throw(ArgumentError("`$op` is not a recognized fold over a neighborhood; use one \
            of $FOLDS"))
    op === :pieces && !(a.relation isa ShellRelation) && _not_shell()
    adjacency === nothing || op === :pieces ||
        throw(ArgumentError("`$op` over a neighborhood takes no `adjacency`; only `pieces` \
            does"))
    opts = if op === :pieces
        (;
            relation = a.relation, op,
            full = _check_adjacency("pieces", something(adjacency, :face)) === :full,
        )
    else
        (; relation = a.relation, op, _fold_options(op, kws)...)
    end
    op in (:argmax, :only) && Threads.atomic_add!(_CHECKED_BUILT, 1)
    n = _tag(_sym(Symbol(:n_, _next_number!())), Entity(:bound, :n, nothing, opts))
    b = body(n)
    c = cond === nothing ? true : cond(n)
    return _picked(gather(n, a.anchor, b, c), n, b)
end

# ---------------------------------------------------------------------------------------
# Kind classes (D-135): a named set of cell kinds, declared in `@kinds` as `name = (k, …)`

"""
    KindClass(name, kinds)

A named set of cell kinds, declared in `@kinds` as `name = (kind, …)`.

Members are kinds or earlier classes, flattened in order. A class is usable wherever a list
of kinds is: `cells(g)`, `clusters(g)`, `connectivity(g)`, `Volume(g; …)`,
`Surface(g; …)`, `Chemotaxis(…; kinds = g)`, and mixed with kinds (`cells(g, k)`). On a
symbolic kind, `kind[x] ∈ g` is `(kind[x] == k₁) | … | (kind[x] == kₙ)` in member order,
and `kind[x] ∉ g` is its negation, so a class costs nothing at run time. `∈ g` is meant
for kind-valued expressions (`kind`, `neighbor_kind`, `kind[new]`, `kind[c]`, …): on any
other quantity it compares that value with the kind numbers. `kind == g` throws an error
(a kind is never equal to a set of kinds). A class is not an index into a kind table, and
operating points and layouts take kinds, not classes.

A `KindClass` iterates over its kind numbers.

# Fields
- `name::Symbol`: the class name.
- `kinds::Vector{Int}`: the kind numbers (the medium is 0, then the cell kinds in order).

# Examples
```julia
PottsSystem(; name = :m, kinds, lattice, sweep, kind_classes = [KindClass(:tumor, [1, 2])])
```

See also [`PottsSystem`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
struct KindClass
    name::Symbol
    kinds::Vector{Int}
end
Base.iterate(g::KindClass, i...) = iterate(g.kinds, i...)
Base.length(g::KindClass) = length(g.kinds)
Base.isempty(g::KindClass) = isempty(g.kinds)
Base.eltype(::Type{KindClass}) = Int
Base.:(==)(g::KindClass, h::KindClass) = g.name === h.name && g.kinds == h.kinds
Base.hash(g::KindClass, h::UInt) = hash(g.kinds, hash(g.name, hash(KindClass, h)))
Base.show(io::IO, g::KindClass) = print(io, "kind class `", g.name, "` = ", Tuple(g.kinds))
Base.in(x::Integer, g::KindClass) = x in g.kinds
# `kind == g` would otherwise fall back to `===` and silently become `false` (`!=`: `true`)
function _class_compare(g::KindClass)
    throw(
        ArgumentError(
            "`$(g.name)` is a kind class; test membership with " *
                "`ismember(kind, $(g.name))` (or `kind ∈ $(g.name)` outside @equations)"
        )
    )
end
Base.:(==)(::Num, g::KindClass) = _class_compare(g)
Base.:(==)(g::KindClass, ::Num) = _class_compare(g)
Base.:(!=)(::Num, g::KindClass) = _class_compare(g)
Base.:(!=)(g::KindClass, ::Num) = _class_compare(g)
# on a symbolic kind: an unrolled `|` of equalities with constant kind numbers, folded left
# in member order (the same expression as the explicit `(x == k₁) || (x == k₂) || …`)
function Base.in(x::Num, g::KindClass)
    ks = g.kinds
    isempty(ks) && throw(ArgumentError("kind class `$(g.name)` is empty"))
    r = x == ks[1]
    for i in 2:length(ks)
        r = r | (x == ks[i])
    end
    return r
end

# `ismember(kind, g)`: LatticePDE's kind-set term, with the class's kind codes in member
# order
LatticePDE.ismember(x::Num, g::KindClass) = ismember(x, Tuple(g.kinds))
"""
The unrolled `|` of equalities a kind-set term `ismember(x, (k₁, …, kₙ))` stands for, folded
left in member order: the expression `x ∈ g` builds for a class `g` of the same kinds.
"""
function _ismember_or(x, ks::Tuple)
    isempty(ks) && throw(ArgumentError("`ismember($x, ())`: the kind set is empty"))
    r = Num(x) == ks[1]
    for i in 2:length(ks)
        r = r | (Num(x) == ks[i])
    end
    return r
end

"""Build the class `name` from its members' names and values (kind numbers or classes)."""
function _kind_class(name::Symbol, names::Tuple, members::Tuple)
    isempty(members) &&
        throw(ArgumentError("kind class `$name` is empty; list at least one kind"))
    ks = Int[]
    for (n, m) in zip(names, members)
        if m isa KindClass
            append!(ks, m.kinds)
        elseif m isa Integer && !(m isa Bool)
            m == 0 && throw(
                ArgumentError(
                    "kind class `$name` lists the medium `$n`, which is not a cell kind; " *
                        "write `kind[x] == $n || kind[x] ∈ $name` instead"
                )
            )
            push!(ks, m)
        else
            throw(
                ArgumentError(
                    "kind class `$name`: `$n` is not a kind or an earlier kind class"
                )
            )
        end
    end
    allunique(ks) ||
        throw(ArgumentError("kind class `$name` lists a kind twice (after flattening its \
            classes): $(Tuple(ks))"))
    return KindClass(name, ks)
end
function _no_class_index(is...)
    for i in is
        i isa KindClass && throw(
            ArgumentError(
                "`$(i.name)` is a kind class and cannot index a kind table; " *
                    "index by a kind (e.g. `J[kind, neighbor_kind]`) and gate with `kind \
                        ∈ $(i.name)`"
            )
        )
    end
    return nothing
end
"""Kind numbers of a list of kinds and classes, classes flattened in place."""
_flat_kinds(ks) = Int[k for x in ks for k in (x isa KindClass ? x.kinds : (x,))]
const _KindArg = Union{Integer, KindClass}

# ---------------------------------------------------------------------------------------
# Domains, statements

"""Energy domains: `cells(kinds...)`, `contacts`, `contacts(neighborhood)`, `sites`."""
struct CellDomain
    kinds::Vector{Int}
end
struct ContactDomain
    # a named relation (`:contact` = the lattice neighborhood)
    relation::Symbol
    # `contacts(…; per_length = true)`: the term is divided by the relation's per-length
    # constant at compile time (AUTHORING §12.1)
    per_length::Bool
end
ContactDomain(relation::Symbol) = ContactDomain(relation, false)
struct SiteDomain end
struct CopyDomain end
"""
Compartment clusters whose root cell is of `kinds`: `clusters(k) => E(cluster_volume, …)`.
"""
struct ClusterDomain
    kinds::Vector{Int}
end

cells(kinds::_KindArg...) = CellDomain(_flat_kinds(kinds))
clusters(kinds::_KindArg...) = ClusterDomain(_flat_kinds(kinds))
function (d::ContactDomain)(relation::Symbol; kws...)
    return ContactDomain(relation, _per_length_kw("contacts", kws))
end
(d::ContactDomain)(; kws...) = ContactDomain(d.relation, _per_length_kw("contacts", kws))
const CONTACTS = ContactDomain(:contact)
const SITES = SiteDomain()
"""The copy-attempt domain of `@drive copy => expr`."""
const COPY = CopyDomain()

struct EnergyTerm
    domain::Any
    expr::Any
end
struct Drive
    expr::Any
end
# ---------------------------------------------------------------------------------------
# Connectivity (D-189): rule values, `connected`, the `connectivity` helper, and the
# shell folds `shell`, `pieces`, `distinct`. The rules read the target's neighbour SHELL (8
# sites on a square lattice, 6 on a hexagonal one, 26 in 3D; `CorePotts.shell_offsets`),
# whatever the model's neighbourhood. See the "Connectivity" manual page.

function _check_adjacency(who, a)
    (a === :face || a === :full) ||
        throw(ArgumentError("$who: `adjacency` must be `:face` or `:full`, got $(repr(a))"))
    return a
end

"""
    Local(; gain = true, adjacency = :face)

The local connectivity rule (CompuCell3D's `Connectivity` plugin with its defaults):
a copy that the losing cell `old` takes no part in is free (the medium is never tested);
otherwise it is accepted only if

- `old`'s sites on the target's shell form exactly one piece under `adjacency` (zero pieces,
  the cell's last site or an isolated fragment, is refused);
- the shell is not full: not every shell position is in the domain and owned by `old`
  (taking the target would make a hole);
- if `gain`: the gaining cell `new` (the medium included) owns a shell site adjacent to the
  target: a face neighbor under `:face`, any shell site under `:full`.

`adjacency = :face` joins shell sites that are face neighbors (4 in 2D, 6 hex, 6 in 3D);
`:full` joins any neighbors (8, 26). A hexagonal lattice has one adjacency: there `:full`
is `:face`.
"""
struct Local
    gain::Bool
    adjacency::Symbol
    function Local(; gain = true, adjacency = :face)
        gain isa Bool ||
            throw(ArgumentError("Local: `gain` must be `true` or `false`, \
                got $(repr(gain))"))
        return new(gain, _check_adjacency("Local", adjacency))
    end
end

"""
    ArcOrPair()

The ring rule of the Tissue Simulation Toolkit (`ConnectivityPreservedP`; Merks et al. 2006,
2008; Niculescu et al. 2015): accept when the losing cell's shell sites form at most one
face piece (zero pieces pass, so the last site can be taken), or else exactly two distinct
cells and no medium are on the shell. Out-of-domain shell positions (a closed face) count as
one extra cell there, as TST's frame does. Not a connectivity test: it
allows splits at two-cell interfaces.
"""
struct ArcOrPair end

"""
    Simple(; adjacency = :face)

The simple-point rule (Bertrand & Malandain 1994; Durand & Guesnet 2016): the target must be
a simple point of the losing cell and of the gaining cell, each with its shell sites, so no
copy splits a cell or makes or fills a hole (2D, hex), a cavity or a tunnel (3D). The cell
uses `adjacency`, the background (other cells, the medium, out-of-domain positions) the dual
one: `:face` is (4, 8) in 2D and (6, 26) in 3D, `:full` is (8, 4) and (26, 6). The last site
is refused. The medium is never tested.
"""
struct Simple
    adjacency::Symbol
    Simple(; adjacency = :face) = new(_check_adjacency("Simple", adjacency))
end

"""
    Global(; window = nothing, adjacency = :face)

Connectivity of the whole cell, not of the target's shell (CompuCell3D's
`ConnectivityGlobal` without its hole heuristic; Bauer et al. 2009). Cell `c` stays
connected through a copy when it is the medium or the copy does not increase its number of
pieces (connected components of its sites under `adjacency`): an already fragmented cell
stays movable, and the last site may be taken. Both cells are tested: the losing cell must
not split, the gaining cell must gain a site adjacent to it.

The veto `@constraint connectivity(k…; rule = Global())` is evaluated after the acceptance
draw (local test, ΔH, draw, then the search), which gives the trajectory of evaluating it
first at a fraction of the cost; so a refused copy whose ΔH is not finite fails the run.

`window` (a positive number of sites, or `nothing`) is used by `CheckerboardCPM` only: the
losing cell's search stays inside the index-space box of radius `window` round the target
(minimum image on periodic axes), and a copy whose touching pieces all leave the box is
refused and counted in `stats.connectivity_deferred`. The checkerboard keeps its copies in
flight farther apart than the window. `SequentialCPM` (with or without `skip_interior`) is
exact and ignores it. `window = nothing` is exact everywhere: on the CPU a host flood, on a
device one work item after each phase over the copies it deferred, one at a time. Each work
item of the windowed search holds an `MVector` stack of `CAP` `Int32`s and two bit sets of
`CAP` bits, `CAP` = the box's site count (≤ (2·window + 1)^d): ≈ 4.25·CAP bytes per thread
(≈ 1 KB at window 7 in 2D, ≈ 14 KB at window 7 in 3D), so keep windows small in 3D.
`adjacency` is `:face` (4 in 2D, 6 hex, 6 in 3D) or `:full` (8, 26; on hex `:full` is
`:face`).
"""
struct Global
    window::Union{Nothing, Int}
    adjacency::Symbol
    function Global(; window = nothing, adjacency = :face)
        window === nothing || (window isa Integer && window > 0) ||
            throw(ArgumentError("Global: `window` must be `nothing` or a positive \
                integer, got $(repr(window))"))
        return new(
            window === nothing ? nothing : Int(window),
            _check_adjacency("Global", adjacency)
        )
    end
end

function Base.show(io::IO, r::Local)
    return print(io, "Local(; gain = ", r.gain, ", adjacency = ", repr(r.adjacency), ")")
end
Base.show(io::IO, ::ArcOrPair) = print(io, "ArcOrPair()")
Base.show(io::IO, r::Simple) = print(io, "Simple(; adjacency = ", repr(r.adjacency), ")")

_rule(who, r::Local) = r
_rule(who, r::ArcOrPair) = r
_rule(who, r::Simple) = r
_rule(who, r::Global) = r
function _rule(who, r)
    throw(ArgumentError("$who: `rule` must be `Local()`, `ArcOrPair()`, `Simple()` or \
        `Global()`, got $(repr(r))"))
end
# the rule as a constant of the generated code: Local 0–3 (gain + 2 full), ArcOrPair 4,
# Simple 5–6, Global 7 + full + 2 window (window `nothing` is 0)
_rule_code(r::Local) = Int(r.gain) + 2 * Int(r.adjacency === :full)
_rule_code(::ArcOrPair) = 4
_rule_code(r::Simple) = 5 + Int(r.adjacency === :full)
_rule_code(r::Global) = 7 + Int(r.adjacency === :full) + 2 * something(r.window, 0)
"""The `Global` rule of rule code `code` (`_rule_code`), or `nothing` for a local rule."""
function _global_rule(code::Integer)
    if code < 7
        return nothing
    else
        return Global(;
            window = (code - 7) ÷ 2 == 0 ? nothing : (code - 7) ÷ 2,
            adjacency = isodd(code - 7) ? :full : :face
        )
    end
end
function Base.show(io::IO, r::Global)
    return print(
        io, "Global(; window = ", repr(r.window), ", adjacency = ", repr(r.adjacency), ")"
    )
end

"""`_connected(c, code)`: rule `code` (`_rule_code`) holds for cell `c` (`old` or `new`)."""
function _connected end
_connected(c, code) = throw(ArgumentError("`connected` is symbolic-only"))
Symbolics.@register_symbolic _connected(c, code)::Bool

function _which_cell(who, c)
    x = _unwrap(c)
    isequal(x, _unwrap(B.old)) && return :old
    isequal(x, _unwrap(B.new)) && return :new
    throw(ArgumentError("$who: the cell is `old` (the losing cell) or `new` (the gaining \
        cell), got `$c`"))
end

"""
    connected(c; rule = Local())

The copy-scope Boolean "under `rule`, cell `c` stays connected through this copy", for
`c = old` (the losing cell) or, under `Simple()`, `c = new` (the gaining cell). It is `true`
when `c` is the medium. Compose it like any condition:

    @constraint connected(old) | (volume[old] == 1)      # allow death but not splitting
    @drive copy => λ * !connected(old; rule = Simple())

`Local()` and `ArcOrPair()` test only the losing cell (`Local`'s gain test is part of it),
so `connected(new; …)` takes `Simple()` or `Global()`. Under `Global()`, `connected` is
exact on the host algorithms; on `CheckerboardCPM` a rule with a window searches inside it,
and an undecided copy reads `false`.
"""
function connected(c; rule = Local())
    r = _rule("connected", rule)
    who = _which_cell("connected", c)
    who === :new && !(r isa Union{Simple, Global}) && throw(
        ArgumentError(
            "connected(new; rule = $r): only `Simple()` and `Global()` test the gaining " *
                "cell; `Local()` and `ArcOrPair()` test the losing cell, `connected(old; \
                    …)`"
        )
    )
    return Symbolics.wrap(_connected(who === :old ? B.old : B.new, _rule_code(r)))
end

"""A hard constraint: `expr` (proposal scope) must hold, or a connectivity rule `expr` that
must hold when the losing cell is of `kinds` (and `gain`, if any, when the gaining cell
is)."""
struct Constraint
    kind::Symbol                   # :expr, :connectivity, :no_extinction
    kinds::Vector{Int}
    expr::Any
    gain::Any                      # :connectivity under `Simple()`: the gaining cell's test
end
Constraint(kind::Symbol, kinds, expr) = Constraint(kind, kinds, expr, nothing)

"""
The soft form `connectivity(…; penalty)`: `penalty` × [the veto form refuses], a drive.
"""
struct ConnectivityPenalty
    expr::Any
end

"""
    connectivity(kinds...; rule = Local(), penalty = nothing)

Connectivity for cells of `kinds` (every kind if none; kind classes work too), in one of two
statements:

- `@constraint connectivity(k…; rule)`, the veto: a copy is refused when the losing cell is
  of `kinds` and `connected(old; rule)` fails; under `Simple()` and `Global()` also when the
  gaining cell is of `kinds` and `connected(new; rule)` fails (each cell against the kind
  filter); the `Global` veto is evaluated after the acceptance draw;
- `@drive connectivity(k…; rule, penalty)`, the penalty: every copy the veto would refuse
  is charged `penalty` (a number or a parameter), ΔH += penalty · [refused]. TST's
  `conn_diss` and Merks' E₀ are `@drive connectivity(k; rule = ArcOrPair(), penalty = E₀)`.

`rule` is `Local()` (the default; CompuCell3D's `Connectivity`), `ArcOrPair()` (TST),
`Simple()` (no splits, no holes) or `Global(; window, adjacency)` (the whole cell;
CompuCell3D's `ConnectivityGlobal`). A `penalty` in `@constraint`, or none in `@drive`, is
an `ArgumentError`. See the "Connectivity" manual page for the rules and the mapping from
other frameworks.
"""
function connectivity(kinds::_KindArg...; rule = Local(), penalty = nothing)
    r = _rule("connectivity", rule)
    ks = _flat_kinds(kinds)
    code = _rule_code(r)
    c = Constraint(
        :connectivity, ks, _connected(B.old, code),
        r isa Union{Simple, Global} ? _connected(B.new, code) : nothing
    )
    penalty === nothing && return c
    return ConnectivityPenalty(penalty * _refused(c))
end

# [the veto form refuses], as a symbolic copy-scope condition
function _refused(c::Constraint)
    function of(cell)
        return if isempty(c.kinds)
            nothing
        else
            foldl(|, [_index(B.kind, cell) == k for k in c.kinds])
        end
    end
    side(cell, test) = (k = of(cell); t = !Symbolics.wrap(test); k === nothing ? t : k & t)
    out = side(B.old, c.expr)
    c.gain === nothing || (out = out | side(B.new, c.gain))
    return out
end

"""
    shell(target)

The target's neighbor shell as a neighborhood for `pieces`, `distinct` and the other folds:
the 8 sites of the 3×3 box (square 2D), the 6 neighbors (hex), the 26 sites of the 3×3×3
box (3D), whatever the model's neighborhood. Periodic axes wrap; positions off a closed face
are not part of it.
"""
struct ShellRelation end
const SHELL = ShellRelation()
function (s::ShellRelation)(anchor; kws...)
    isempty(kws) || throw(
        ArgumentError(
            "shell($anchor; $(join(keys(kws), ", "))): the shell takes no options; it is " *
                "the target's neighbor shell without the target itself (no `include_self`)"
        )
    )
    return Around(s, _shell_anchor(anchor))
end
# the shell is anchored at a site (`target`, `source`), never at a cell
function _shell_anchor(anchor)
    x = _unwrap(anchor)
    (isequal(x, _unwrap(B.old)) || isequal(x, _unwrap(B.new))) && throw(
        ArgumentError(
            "shell($anchor): the shell is anchored at a site, e.g. `shell(target)`; " *
                "`$anchor` is a cell. For the pieces of a cell's shell sites write \
                    `pieces($anchor, shell(target))`"
        )
    )
    return anchor
end
Base.show(io::IO, ::ShellRelation) = print(io, "shell")

"""
    pieces(c, shell(target); adjacency = :face)
    pieces(n for n in shell(target) if cond(n); adjacency = :face)
    pieces, pieces(; adjacency = :face)              # cell scope
    pieces[c], pieces(c; adjacency = :face)          # copy scope, c ∈ {old, new}

The shell fold: the number of pieces (connected components) of the shell sites owned by `c`
(any cell expression; `0` for the medium), or of the shell sites where `cond` holds; two
sites are joined when they are face neighbors (`:face`) or any neighbors (`:full`).
`pieces(old, shell(target))` is the old `ring_arcs`/`local_components` for a cell. Only
`shell` is a neighborhood for `pieces` (no custom shells in v1).

The cell built-in: the number of connected components of the cell's sites under
`adjacency` (0 for a dead cell), an exact tracker. In cell energies
(`@energy cells(k) => α * (pieces >
1)`) the copy sees its exact after-value; in a drive or constraint `pieces[old]`,
`pieces(new; adjacency)` read the value before the copy (the medium reads 0). See also
`largest_piece`.
"""
struct _Pieces end
Base.nameof(::_Pieces) = :pieces
Base.show(io::IO, ::_Pieces) = print(io, "pieces")
const PIECES = _Pieces()
function (f::_Pieces)(c, a::Around; adjacency = :face)
    a.relation isa ShellRelation || _not_shell()
    _shell_anchor(a.anchor)
    return _gather(f, n -> n, a, n -> _index(B.owner, n) == c; adjacency)
end
# the cell-scope built-in: `pieces(; adjacency)`, `pieces(c; adjacency)`, `pieces[c]`
(::_Pieces)(; adjacency = :face) = _pieces_builtin(:pieces, adjacency)
(::_Pieces)(c; adjacency = :face) = _index(_pieces_builtin(:pieces, adjacency), c)
_index(::_Pieces, i) = _index(B.pieces, i)
"""A bare `pieces` in a model body: the cell-scope built-in (a structural parameter named
`pieces` shadows it and is returned as is)."""
_bare_pieces(::_Pieces) = B.pieces
_bare_pieces(x) = x
function (::_Pieces)(args...; kws...)
    throw(
        ArgumentError(
            "pieces: write `pieces(c, shell(target))`, " *
                "`pieces(n for n in shell(target) if cond)`, or the cell's `pieces`, " *
                "`pieces(; adjacency)`, `pieces[c]`, `pieces(c; adjacency)`"
        )
    )
end
function _not_shell()
    throw(
        ArgumentError(
            "pieces: the neighborhood must be `shell` (`pieces(c, shell(target))`); " *
                "no other neighborhood is a shell in v1"
        )
    )
end

"""
    distinct(body(n) for n in R(s) if cond(n))

The number of distinct values of `body` over the in-domain sites of neighborhood `R` (or
`shell`) at `s` where `cond` holds; the medium's 0 is a value. `ring_cells` is
`distinct(owner[n] for n in shell(target) if owner[n] != 0)`.
"""
struct _Distinct end
Base.nameof(::_Distinct) = :distinct
Base.show(io::IO, ::_Distinct) = print(io, "distinct")
const DISTINCT = _Distinct()
(::_Distinct)(itr) = length(unique(itr))

"""`no_extinction`: forbid copies that remove a cell's last site."""
const NO_EXTINCTION = Constraint(:no_extinction, Int[], nothing)

energy(p::Pair) = EnergyTerm(_domain(p.first), p.second)
# bare `cells`/`clusters` mean every kind
_domain(::typeof(cells)) = CellDomain(Int[])
_domain(::typeof(clusters)) = ClusterDomain(Int[])
_domain(d) = d

# ---------------------------------------------------------------------------------------
# Relationships (cell–cell links, CorePotts `relationships.jl`)

"""
`@relationship name(cell, cell) capacity = k`: a symmetric link set, at most `k` per cell.
With `ordered = true` (capacity 2) each member has a predecessor and a successor: the links
form chains, read with `prev`, `next` and `rank`.
"""
struct RelationshipSpec
    name::Symbol
    capacity::Int
    ordered::Bool
end
RelationshipSpec(name::Symbol, capacity::Integer) = RelationshipSpec(name, capacity, false)
function relationship(
        name::Symbol; ordered::Bool = false, capacity::Integer = ordered ? 2 : 4
    )
    ordered && capacity != 2 && throw(
        ArgumentError(
            "@relationship $name: an ordered relationship links each member to one \
                predecessor and one successor, so its capacity is 2 (got $capacity); \
                drop `capacity` or set `capacity = 2`"
        )
    )
    return RelationshipSpec(name, Int(capacity), ordered)
end
struct RelationshipRef
    name::Symbol
end

# Ordered relationships: `prev`, `next`, `rank`, `linked` (any relationship) and the
# energy domain `angles`
"""
`RelationshipQuery(relationship, what)`: the symbolic operation of `prev`, `next`, `rank`
(`what` = `:prev`, `:next`, `:rank`; one cell argument) and `linked` (two cells) on the
relationship named `relationship`. Symbolic only; lowered to reads of its link store.
"""
struct RelationshipQuery
    relationship::Symbol
    what::Symbol
end
Base.nameof(q::RelationshipQuery) = q.what
Base.show(io::IO, q::RelationshipQuery) = print(io, q.what, "{", q.relationship, "}")
function (q::RelationshipQuery)(args...)
    throw(ArgumentError("`$(q.what)` is symbolic-only"))
end
# a scalar (`linked` a Bool, the others a cell id or a rank), also when a substitution
# rebuilds the term
function SymbolicUtils.promote_symtype(q::RelationshipQuery, args...)
    return q.what === :linked ? Bool : Real
end
function SymbolicUtils.promote_shape(::RelationshipQuery, ::SymbolicUtils.ShapeT...)
    return SymbolicUtils.ShapeVecT()
end
function _relationship_query(what, r, cells...)
    r isa RelationshipRef || throw(
        ArgumentError(
            "`$what`: the first argument is a relationship declared with \
                `@relationship`, got $(repr(r))"
        )
    )
    return Symbolics.wrap(
        SymbolicUtils.term(
            RelationshipQuery(r.name, what), map(c -> _unwrap(_symarg(c)), cells)...
        )
    )
end
"""
    prev(rel, c)

Return the predecessor of cell `c` in the ordered relationship `rel`, or 0 when `c` is a
head.

The result is a reference, as a `CellRef` variable is: read through it as
`kind[prev(chain, id)]` and test it with `alive`. It reads the stored links, which change
only between sweeps. Available where references are read.

# Arguments
- `rel`: an ordered relationship (`@relationship rel(cell, cell) ordered = true`).
- `c`: a cell: `old`, `new`, `id`, a reference, a fold's cell, `a`, `b` or `pivot`.

# Returns
- A cell reference: the predecessor, or 0.

# Examples
```julia
@after_mcs ahead ~ prev(chain, id)       # `ahead(cell)::CellRef`
```

See also `next`, `rank`, `linked`.
"""
_rel_prev(r, c) = _relationship_query(:prev, r, c)
"""
    next(rel, c)

Return the successor of cell `c` in the ordered relationship `rel`, or 0 when `c` is a
tail.

The result is a reference, as for `prev`.

# Arguments
- `rel`: an ordered relationship.
- `c`: a cell, as for `prev`.

# Returns
- A cell reference: the successor, or 0.

# Examples
```julia
@after_mcs gap ~ norm(separation(id, next(chain, id)))
```

See also `prev`, `rank`.
"""
_rel_next(r, c) = _relationship_query(:next, r, c)
"""
    rank(rel, c)

Return the position of cell `c` in its chain of the ordered relationship `rel`: 1 for a
head, 2 for its successor, and so on.

A cell in no link has rank 1, and the reference 0 has rank 0. The rank is not stored: each
read walks the predecessors, so it costs one step per member ahead of `c`. In a drive that
cost is paid at every copy attempt.

# Arguments
- `rel`: an ordered relationship.
- `c`: a cell, as for `prev`.

# Returns
- The rank, an integer.

# Examples
```julia
@after_mcs position_in_rod ~ rank(chain, id)
```

See also `prev`, `next`.
"""
_rel_rank(r, c) = _relationship_query(:rank, r, c)
"""
    linked(rel, a, b)

Return whether cells `a` and `b` are linked in the relationship `rel`.

`rel` can be any relationship, ordered or not.

# Arguments
- `rel`: a relationship.
- `a`, `b`: cells, as for `prev`.

# Returns
- `Bool`: `true` when the link exists.

# Examples
```julia
@drive copy => -ε * linked(bond, old, new)
```

See also `prev`, `next`.
"""
_rel_linked(r, a, b) = _relationship_query(:linked, r, a, b)
_is_relationship_query(op, whats = (:prev, :next, :rank, :linked)) =
    op isa RelationshipQuery && op.what in whats

"""
    angles(rel) => E

Energy domain: sum `E` over every member of the ordered relationship `rel` that has both a
predecessor and a successor, once each.

In `E`, `pivot` is the member, `a` its predecessor and `b` its successor. `angle` is the
angle at the pivot between the centroids of `a` and `b`, in `[0, π]`, and `curvature` is
`1/R` of the circle through the three centroids. Both use minimum-image vectors. A triple
with a dead member adds nothing. Every algorithm runs a model with an angle term. The
energy change of a copy is exact on `SequentialCPM`, and on `CheckerboardCPM` when the
copies of a phase run in order (on the CPU: one Julia thread, or one workgroup). Otherwise
the checkerboard reads the centroids of the chain members live, while other work items may
move them (see `CheckerboardCPM`).

# Arguments
- `rel`: an ordered relationship.
- `E`: an expression of parameters, the cell variables of `pivot`, `a` and `b`, `angle`
  and `curvature`.

# Returns
- An energy domain (`AngleDomain`), used on the left of `=>` in `@energy`.

# Examples
```julia
@energy angles(chain) => ξ * curvature^2
```

See also `links`, `prev`, `next`.
"""
struct AngleDomain
    relationship::Symbol
end
function _angles(r)
    r isa RelationshipRef || throw(
        ArgumentError(
            "`angles`: the argument is an ordered relationship declared with \
                `@relationship name(cell, cell) ordered = true`, got $(repr(r))"
        )
    )
    return AngleDomain(r.name)
end
"""
Energy domain `links(rel)`: every link once; names `a`, `b` (cells), `distance`, link
variables.
"""
struct EdgeDomain
    relationship::Symbol
end
links(r::RelationshipRef) = EdgeDomain(r.name)

"""
    interfaces(k1, k2; max_neighbors = 16) => E

Energy domain: sum `E` over every pair of touching cells `a`, `b` with `kind[a]` in `k1`
and `kind[b]` in `k2`, once per pair (D-386, W5.3d).

Two cells touch when at least one pair of their sites are neighbors over the model's
`contact` neighborhood. In `E`:
- `common_surface_area` is the shared interface of the pair: the sum of the neighborhood's
  weights over the links between the two cells (each unordered site pair once). A
  weighted `contact` neighborhood is refused, so here it is the number of such site pairs,
  the value `common_surface_area(a, b)` gives between sweeps (D-392).
  `common_surface_area(a, b)` is the same value.
- `axis_distance(a, interface_centroid)` is the distance of the pair's mean contact point
  from the long axis of `a` (the axis `orientation` reports), measured from the centroid
  of `a`; `axis_distance(b, interface_centroid)` is the same for `b`. The mean contact
  point is the mean of the midpoints of the site pairs. On a hexagonal lattice the
  distance is Cartesian.
- Cell reads are indexed: `eccentricity[a]`, `orientation[b]`, `α[kind[a]]`, `x[a]` for a
  cell variable `x`. Every moment-tensor descriptor (D-381) and every cell variable of `a`
  and `b` can be read. `volume`, `surface` and the other quantities a copy changes cannot.

When a pair matches the filter in one order only, `E` is evaluated in that order. When it
matches in both orders and `E` is not symmetric in `a` and `b`, the energy of the pair is
the mean of the two orders.

The model keeps a per-pair contact store of `max_neighbors` slots per cell (default 16;
a between-sweep `neighbors(…)` read defaults to 16 in 2D and 32 in 3D). A cell must touch
at most that many cells within one MCS: a full row fails the run with a message that
names `max_neighbors`. 2D lattices only. A model with an `interfaces` term cannot
have `@divide`, `@transition`, `@create`, `@remove` or `@convert_sites` yet. The energy
change of a copy is exact on `SequentialCPM`, and on `CheckerboardCPM` on one thread or for
a phase of at most 256 blocks (D-370). With more threads or on a device, concurrent work
items read other cells live. On a device at the default `region`, work items about one cell
apart read the moments of neighboring cells while those cells change, so the energy change
is relatively exact only to about 10 % of the term's own energy change (about 1 % of the
total on a 256² tiling of 18-site cells). `CheckerboardCPM(; region = 3)` keeps the work
items 21 sites apart (default `parts`) and makes it exact to Float32 rounding, at about 10
times the device time on that lattice. `init` warns once per session about a device run
at the default `region`; an explicit `region` silences the warning. `region = 3` is
measured for these 18-site cells with the default `parts`: for larger or elongated cells,
`(parts - 1) * region` must cover about two cell lengths. To keep the default spacing,
pass the value that the warning prints (1 for most 2D models).

# Arguments
- `k1`, `k2`: kinds or kind classes; the medium (kind 0) is not allowed.

# Keywords
- `max_neighbors::Integer = 16`: the slots of the store per cell (at least 1).

# Returns
- An energy domain (`InterfaceDomain`), used on the left of `=>` in `@energy`.

# Examples
```julia
@energy interfaces(cell, cell) => -common_surface_area *
    (α[kind[a]] * eccentricity[a] * axis_distance(a, interface_centroid)) *
    (α[kind[b]] * eccentricity[b] * axis_distance(b, interface_centroid))
```

See also `contacts`, `links`.
"""
struct InterfaceDomain
    kinds_a::Vector{Int}
    kinds_b::Vector{Int}
    max_neighbors::Int
end
function interfaces(k1::_KindArg, k2::_KindArg; max_neighbors::Integer = 16)
    max_neighbors >= 1 || throw(
        ArgumentError("interfaces: `max_neighbors = $max_neighbors`; use at least 1")
    )
    return InterfaceDomain(_flat_kinds((k1,)), _flat_kinds((k2,)), Int(max_neighbors))
end

"""
    axis_distance(c, interface_centroid)

In an `interfaces(k1, k2)` term: the distance of the pair's mean contact point from the
long axis of cell `c` (`a` or `b`), measured from the centroid of `c`. See `interfaces`.

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
axis_distance(c, p) = throw(
    ArgumentError(
        "`axis_distance` is symbolic-only: use it in an `interfaces(k1, k2)` term"
    )
)
Symbolics.@register_symbolic axis_distance(c, p)

# `interface_links`: reserved for a per-link reading of `interfaces` terms (D-386), so that
# it can come later without breaking models. Every use is refused.
struct _InterfaceLinks end
function _interface_links_error()
    return PottsCompileError(
        "`interface_links` is reserved: an `interfaces` term reads each pair through its \
            mean contact point (`axis_distance(a, interface_centroid)`), and a per-link \
            reading is not available (D-386)"
    )
end
Base.iterate(::_InterfaceLinks, _...) = throw(_interface_links_error())
Base.length(::_InterfaceLinks) = throw(_interface_links_error())
# (named arguments: Julia 1.12 refuses `(_...; _...)` in the method of a callable value)
(::_InterfaceLinks)(args...; kws...) = throw(_interface_links_error())
const INTERFACE_LINKS = _InterfaceLinks()

"""
`@link rel when = cond` / `@unlink rel when = cond`, checked every `every` MCS on the host.
"""
struct LinkRule
    relationship::Symbol
    action::Symbol          # :link or :unlink
    when::Any
    every::Int
end
function link_rule(action::Symbol, r::RelationshipRef, args...; when, every = nothing)
    n, rest = _rule_cadence("@$action", args, every)
    isempty(rest) ||
        throw(ArgumentError("@$action: `$(first(rest))` is not a cadence `Every(n)`"))
    return LinkRule(r.name, action, when, n)
end

"""
Bind each unscoped link variable `x(link)` of one model body, when the body is built
(before `@extend` merges it with others, so a base's `rest(link)` stays its own
relationship's). A re-declaration of a link variable of one of `bases` (the body's
`@extend`s) keeps that variable's relationship, whatever relationships the body declares;
only its default is the body's. A new one binds to the body's only relationship (marked
`implicit_relationship`, so a later functional `extend` over a base declaring it may still
re-bind it); a body declaring several leaves it unscoped, and `mtkcompile` reports it as
ambiguous. Two bases declaring one link variable on different relationships is an
`ArgumentError`.
"""
function _bind_link_scope(vars, rels, bases = ())
    # D-127: a payload column belongs to one relationship, so a re-declaration inherits it
    inherited = Dict{Symbol, Symbol}()
    # link variable → the base declaring it
    from = Dict{Symbol, Symbol}()
    for b in bases, (n, r) in _edge_relationships(_p(b, :variables))
        old = get!(inherited, n, r)
        old === r || throw(
            ArgumentError(
                "bases `$(from[n])` and `$(nameof(b))` both declare link variable " *
                    "`$n`, on `$old` and `$r`; rename one (a link variable belongs to \
                        one relationship)"
            )
        )
        get!(from, n, nameof(b))
    end
    own = length(rels) == 1 ? only(rels).name : nothing
    isempty(inherited) && own === nothing && return vars
    return map(vars) do x
        i = info(x)
        (i !== nothing && i.role === :link && !haskey(i.options, :relationship)) || return x
        r = get(inherited, i.name, nothing)
        r === nothing || return _tag(
            x, Entity(
                :link, i.name, i.default, (;
                    i.options..., relationship = r,
                )
            )
        )
        own === nothing && return x
        return _tag(
            x,
            Entity(
                :link, i.name, i.default,
                (; i.options..., relationship = own, implicit_relationship = true)
            )
        )
    end
end
"""Link variable name → relationship, for the link variables among `xs` bound to one."""
function _edge_relationships(xs)
    out = Dict{Symbol, Symbol}()
    for x in xs
        i = info(x)
        i !== nothing && i.role === :link && haskey(i.options, :relationship) &&
            (out[i.name] = i.options.relationship)
    end
    return out
end
"""`x` with its relationship settled: the `implicit_relationship` mark dropped."""
function _settle_link_scope(x)
    i = info(x)
    (i !== nothing && i.role === :link && haskey(i.options, :implicit_relationship)) ||
        return x
    return _tag(x, Entity(:link, i.name, i.default, _without_implicit(i.options)))
end
function _without_implicit(o::NamedTuple)
    return (; (k => v for (k, v) in pairs(o) if k !== :implicit_relationship)...)
end
"""
`new_contact(a, b)`: the pair touches and is not yet linked (the candidates of `@link`).
"""
new_contact(a, b) = true
drive(p::Pair{CopyDomain}) = Drive(p.second)
drive(p::Pair) = throw(ArgumentError("a drive must be `copy => expr`"))
drive(p::ConnectivityPenalty) = Drive(p.expr)
function drive(c::Constraint)
    c.kind === :connectivity && throw(
        ArgumentError(
            "@drive connectivity(…) needs a `penalty` (the soft form: ΔH += penalty for " *
                "every copy the rule refuses); the veto form, without `penalty`, goes in \
                    @constraint"
        )
    )
    throw(ArgumentError("a drive must be `copy => expr`"))
end
constraint(c::Constraint) = c
function constraint(::ConnectivityPenalty)
    throw(
        ArgumentError(
            "@constraint connectivity(…; penalty): a `penalty` is the soft form, which " *
                "goes in @drive (`@drive connectivity(k; rule, penalty)`); @constraint \
                    takes the veto form, without `penalty`"
        )
    )
end
constraint(x) = Constraint(:expr, Int[], x)

"""
Synchronous or on-copy update `lhs ~ rhs` in `phase` (`:before_mcs`, `:after_mcs`,
`:on_copy`).
"""
struct Update
    phase::Symbol
    eq::Equation
    every::Int
end
"""
    Every(n)

The cadence of an update or rule: `@before_mcs Every(n) …`, `@after_mcs Every(n) …`,
`@divide … Every(n)`, `@link … Every(n)`.

The rule runs at the MCS where `mcs % n == 0`, with MCS numbered from 0. So
`@after_mcs Every(5)` runs after MCS 0, 5, 10, …, and its writes are seen at t = 1, 6, 11,
…. The default is `Every(1)`, every MCS. [`PottsDynamics.updates`](@ref) reports each
update's cadence as an `Every`.

# Arguments
- `n::Integer`: the period in MCS, `n ≥ 1`. Throws an `ArgumentError` otherwise.

# Fields
- `n::Int`: the period.

# Examples
```jldoctest
julia> using PottsDynamics

julia> PottsDynamics.Every(5).n
5
```

See also [`PottsDynamics.updates`](@ref).
"""
struct Every
    n::Int
    function Every(n::Integer)
        return n >= 1 ? new(Int(n)) : throw(ArgumentError("Every(n) needs n ≥ 1; got $n"))
    end
end
update(phase::Symbol, eq::Equation) = Update(phase, eq, 1)
update(phase::Symbol, e::Every, eq::Equation) = Update(phase, eq, e.n)
update(phase::Symbol, eqs::AbstractVector{<:Equation}) = [update(phase, eq) for eq in eqs]
function update(phase::Symbol, e::Every, eqs::AbstractVector{<:Equation})
    return [update(phase, e, eq) for eq in eqs]
end

"""
    _neighbor_update(phase, eq, R, s, cond)

The on-copy neighbor write `@on_copy (x[n] ~ rhs for n in R(target) if cond)`: one
update that writes `x` at every site `n` of the relation `R` around `s` (the target) where
`cond` holds. `eq(n)` gives the equation `x[n] ~ rhs` for the bound site `n`, `cond(n)`
the filter, or `nothing` for none.

The update's left side is `x[gather(n, s, n, cond)]`, with `n` a bound site whose metadata
holds the relation and `op = :neighbors`; its right side reads `n` bare. `mtkcompile`
checks the rest (D-051 Q7; `_check_neighbor_write`).
"""
function _neighbor_update(phase, eq::F, R, s, cond::C) where {F, C}
    phase === :on_copy || throw(
        ArgumentError(
            "`(x[n] ~ … for n in R(target) if …)` writes neighbor sites at an accepted \
                copy: use it in @on_copy, not in @$phase"
        )
    )
    R isa Union{CorePotts.AbstractRelationSpec, RelationRef, ShellRelation} || throw(
        ArgumentError(
            "@on_copy: `for n in $R($s)` does not iterate a neighborhood; a neighbor " *
                "write loops over a neighborhood at the target, e.g. " *
                "`for n in Moore(1)(target)`"
        )
    )
    n = _tag(
        _sym(Symbol(:n_, _next_number!())),
        Entity(:bound, :n, nothing, (; relation = R, op = :neighbors))
    )
    e = eq(n)
    e isa Equation || throw(
        ArgumentError(
            "@on_copy: a neighbor write assigns one scalar site variable, " *
                "`(x[n] ~ … for n in R(target))`; got `$e`"
        )
    )
    lhs = _unwrap(e.lhs)
    (
        iscall(lhs) && operation(lhs) === value_at && length(arguments(lhs)) == 2 &&
            isequal(_unwrap(arguments(lhs)[2]), _unwrap(n))
    ) || throw(
        ArgumentError(
            "@on_copy: the left side of a neighbor write is the variable at the bound \
                site, `x[n] ~ … for n in R(target)`; got `$(e.lhs)`"
        )
    )
    c = cond === nothing ? true : cond(n)
    at = gather(n, _unwrap(s), n, _unwrap(c))
    return Update(phase, value_at(arguments(lhs)[1], at) ~ e.rhs, 1)
end

"""
The neighbor write of an update (`_neighbor_update`) as `(; x, n, anchor, cond, relation)`:
the variable, the bound site, the anchor, the filter and the relation; `nothing` for any
other update.
"""
function _neighbor_write(u)
    lhs = _unwrap(u.eq.lhs)
    (iscall(lhs) && operation(lhs) === value_at && length(arguments(lhs)) == 2) ||
        return nothing
    x, idx = arguments(lhs)
    idx = _unwrap(idx)
    (iscall(idx) && operation(idx) === gather) || return nothing
    n, anchor, _, cond = arguments(idx)
    ni = info(n)
    (ni !== nothing && get(ni.options, :op, nothing) === :neighbors) || return nothing
    return (; x, n, anchor, cond, relation = ni.options.relation)
end
"""The left side of a neighbor write as written: `x[n for n in R(target)]`."""
function _neighbor_lhs_string(w)
    R = w.relation
    r = R isa RelationRef ? R.name : R isa ShellRelation ? :shell : R
    return "$(info(w.x).name)[n for n in $r($(w.anchor))]"
end

"""
    @divide cells(kinds) [Every(n)] when = cond, along = plane, side = s, x => rule, …
    @divide cells(kinds) [Every(n)] when = cond, normal = v, side = s, x => rule, …
    @divide clusters(kinds) [Every(n)] when = cond, along = plane, side = s, x => rule, …
    @divide clusters(kinds) [Every(n)] when = cond, normal = v, side = s, x => rule, …

A division rule: `when` (cell scope, may use `mcs`), the plane, `side`, daughter state
rules `x => value` (applied to both parent and daughter) or `x => Halve()`, and at most
one `kind => k`.

The plane is given in one of two ways, not both (D-394):
- `along`, a named plane: `minor_axis()` (the default: the plane contains the minor axis
  and cuts across the long axis), `major_axis()` (the plane contains the major axis and
  cuts along the long axis), or `RandomPlane()` (the plane through the centroid whose
  normal is a uniformly random unit vector, drawn for each division).
- `normal`, the normal vector of the plane, one component per lattice axis: fixed, such as
  `normal = (1.0, 0.0)` (a cut across the x axis); a cell-scope vector, such as
  `normal = o` for `@variables o(cell)[1:2]` (only the direction counts, so `o` needs no
  `normalize`); a vector expression, such as `normal = (cos(θ), sin(θ))`; or a plane drawn
  from a set, `normal = rand(((1, 0), (0, 1)))`.
A vector given to `along` is refused with a message that names `normal`.

`side` is `RandomSide()` (the default, as in CompuCell3D: a fair coin per division picks
the half the daughter takes) or `CanonicalSide()`: the daughter takes the side the normal
points to, the `normal` vector or, for a named plane, the principal axis across it (the
major axis for `minor_axis()`, the minor axis for `major_axis()`) or the drawn normal (for
`RandomPlane()`). A drawn normal points either way with equal probability, so with
`RandomPlane()` both sides give the same distribution of divisions; `RandomSide()` adds a
coin, so for one seed the divisions differ. `kind => k` gives the
daughter's kind (a kind or an expression of the parent's variables, such as
`ifelse(rand() < q, stem, progenitor)`; by default the parent's kind). The parent keeps its
kind. `when`, the plane and `kind` read the parent before the division; the state rules run
after the split, when the volume and the other trackers of parent and daughter are their
own. A state rule value that reads `daughter` is evaluated once for each cell, with its own
trackers and draws: `daughter` is 1 for the cell that keeps the parent's id and 2 for the
new cell. With `clusters`,
a compartment cluster whose root is of `kinds` divides as a unit when `when` holds at the
root (`cluster_volume` is the cluster's); every member splits along one plane through the
cluster centroid and the state rules apply to every member. A cluster's plane reads what
a cell's plane reads: the root's variables, the cluster's volume and centroid, model-scope
and site variables, and parameters (#201). Each rule has its own plane and side, also
among the rules of one domain. Only a literal zero vector is refused. A
normal that is the zero vector at run time (every component exactly zero; a tiny normal
splits as a unit one) skips the division (D-385): no daughter slot, no state rules, no
count in `divisions` or `empty_daughters`. `stats.lifecycle.zero_normal_skips` counts the
skips, the first skip of a solve warns, and the cell may divide in a later MCS. A
transition of the same cell in that MCS still runs. A normal with a NaN or ±Inf component
fails the run: `CorePotts.DivisionNormalError` is thrown at the next host read point. A
division whose daughter gets no site (a 1-site cell) still counts in `empty_daughters`.
A cluster division with a zero normal is skipped once, at the root, and no member divides
in that MCS, neither with the cluster nor by its own `cells(…)` rule.

`Every(n)` (or `every = n`) checks the rule only at MCS where `mcs % n == 0` (MCS are
numbered from 0, as for updates); the default is `Every(1)`, every MCS. Each rule of a model
has its own cadence.
"""
struct DivideRule
    domain::Union{CellDomain, ClusterDomain}
    when::Any
    along::Any
    side::Union{CorePotts.RandomSide, CorePotts.CanonicalSide}
    rules::Vector{Pair{Any, Any}}
    every::Int
end
struct AlongMinor end
struct AlongMajor end
struct AlongRandom end
_major_axis() = AlongMajor()
_minor_axis() = AlongMinor()
_random_plane() = AlongRandom()
# `principal_axis()` is not a plane name (D-394): the error names the default plane
function _no_principal_axis(args...)
    throw(ArgumentError("@divide: `principal_axis()` is not a plane name; the default \
        plane, which contains the minor axis and cuts across the long axis, is \
        `along = minor_axis()`"))
end
"""Daughter state rule: halve the quantity between parent and daughter."""
struct Halve end
# `Split()` was renamed `Halve()` in v0.5 (D-395); `Splits(layer, k)` is a layout layer
function _old_split(args...)
    throw(
        ArgumentError(
            "`Split()` is `Halve()` (renamed in v0.5): in `@divide`, `x => Halve()` halves \
                `x` between the daughters"
        )
    )
end

function divide(d::Union{typeof(cells), typeof(clusters)}, args...; kw...)
    return divide(_domain(d), args...; kw...)
end
# a cadence keyword `every`: an `Every`, or an integer n for `Every(n)`
_as_cadence(what, every::Every) = every
_as_cadence(what, every::Integer) = Every(every)
function _as_cadence(what, every)
    throw(
        ArgumentError(
            "$what: `every = n` takes an integer n ≥ 1 or `Every(n)`; got $(repr(every))"
        )
    )
end
"""
The cadence of a rule from its positional `Every(n)` or its `every = n` keyword (at
most one of them; default 1), and the other positional arguments. Every rule that takes a
cadence (`@divide`, `@link`/`@unlink`, and future lifecycle rules) parses it here.
"""
function _rule_cadence(what, args, every)
    cadences = Every[a for a in args if a isa Every]
    every === nothing || push!(cadences, _as_cadence(what, every))
    length(cadences) <= 1 || throw(
        ArgumentError(
            "$what: a rule has one cadence; got " *
                join(("Every($(e.n))" for e in cadences), " and ")
        )
    )
    return (isempty(cadences) ? 1 : only(cadences).n),
        Any[a for a in args if !(a isa Every)]
end

"""
    PottsDynamics.divide(domain, [Every(n)], x => rule, …; when, along = minor_axis(),
        normal = nothing, side = RandomSide(), every = nothing)

The division rule of `@divide`, for models built without the macro.

# Arguments
- `domain`: `cells(kinds…)` or `clusters(kinds…)`.
- `Every(n)` or `every = n`: the cadence; the default checks the rule every MCS.
- `x => rule`: the daughter state rules (`Halve()`, a value, or `kind => k`).
- `when`: the condition, a cell-scope expression. It is required.
- `along`: a named plane: `minor_axis()` (the default), `major_axis()` or `RandomPlane()`
  (also the CorePotts plane types).
- `normal`: in place of `along`, the normal of the plane as a tuple or vector of numbers
  or cell-scope expressions, one per lattice axis. A normal that is the zero vector at run
  time skips the division, and a NaN or ±Inf component fails the run (see `@divide`).
- `side`: which side of the plane the daughter takes: `RandomSide()` (the default, a fair
  coin for each division) or `CanonicalSide()` (the side the normal points to).

# Returns
- A `DivideRule`, for the `divisions` of a [`PottsSystem`](@ref).

See also [`PottsDynamics.transition`](@ref), [`PottsDynamics.remove`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
function divide(
        d::Union{CellDomain, ClusterDomain}, args...;
        when = nothing, along = nothing, normal = nothing, side = CorePotts.RandomSide(),
        every = nothing
    )
    when === nothing && throw(_missing_when("@divide", "cells(a)"))
    side isa Union{CorePotts.RandomSide, CorePotts.CanonicalSide} ||
        throw(ArgumentError("@divide: `side` is `RandomSide()` or `CanonicalSide()`; \
            got $(repr(side))"))
    n, rest = _rule_cadence("@divide", args, every)
    plane = _division_plane_of(along, normal)
    return DivideRule(d, when, plane, side, _state_rules("@divide", rest), n)
end

# The plane of a division rule (D-394): `along`, a named plane (an axis marker,
# `RandomPlane()` or a CorePotts plane type), or `normal`, the normal as a tuple of numbers
# or model expressions (a vector quantity converts); not both. Neither: `minor_axis()`.
_division_plane_of(::Nothing, ::Nothing) = AlongMinor()
_division_plane_of(along, ::Nothing) = _as_along(along)
_division_plane_of(::Nothing, normal) = _as_normal(normal)
function _division_plane_of(along, normal)
    throw(ArgumentError("@divide: a rule gives one plane, `along` (a named plane) or \
        `normal` (a normal vector), not both; got `along = $(_plane_text(along))` and \
        `normal = $(_plane_text(normal))`"))
end
_as_along(a::Union{AlongMinor, AlongMajor, AlongRandom}) = a
_as_along(::CorePotts.AlongMinorAxis) = AlongMinor()
_as_along(::CorePotts.AlongMajorAxis) = AlongMajor()
_as_along(::CorePotts.RandomPlane) = AlongRandom()
function _as_along(a)
    hint = if !(a isa Union{Tuple, AbstractVector})
        "got $(repr(a))"
    elseif isempty(a)
        # `normal = ()` is refused too: name a vector that works
        "a vector is the normal of the plane, given with `normal`, such as \
            `normal = (1.0, 0.0)`"
    else
        "a vector is the normal of the plane: write `normal = $(_plane_text(a))`"
    end
    throw(ArgumentError("@divide: `along` takes a named plane, `minor_axis()`, \
        `major_axis()` or `RandomPlane()`; " * hint))
end
_as_normal(v::AbstractVector) = _as_normal(Tuple(v))
function _as_normal(v)
    v isa Tuple && !isempty(v) && all(_is_scalar_item, v) && return v
    v isa Union{
        AlongMinor, AlongMajor, AlongRandom, CorePotts.AlongMinorAxis,
        CorePotts.AlongMajorAxis, CorePotts.RandomPlane,
    } &&
        throw(ArgumentError("@divide: `normal` takes a vector; a named plane is \
            `along = $(_plane_text(v))`"))
    throw(ArgumentError("@divide: `normal` takes one vector, a tuple or vector quantity \
        of numbers or cell-scope expressions, one per lattice axis, such as \
        `normal = (1.0, 0.0)`, `normal = o` for `@variables o(cell)[1:2]` or \
        `normal = (cos(θ), sin(θ))`; got $(repr(v))"))
end
# a plane as written in a model
_plane_text(::Union{AlongMinor, CorePotts.AlongMinorAxis}) = "minor_axis()"
_plane_text(::Union{AlongMajor, CorePotts.AlongMajorAxis}) = "major_axis()"
_plane_text(::Union{AlongRandom, CorePotts.RandomPlane}) = "RandomPlane()"
_plane_text(v::Tuple) = "(" * join(map(string, v), ", ") * (length(v) == 1 ? ",)" : ")")
_plane_text(v::AbstractVector) = _plane_text(Tuple(v))
_plane_text(v) = repr(v)
# a model expression, not a plain number
_is_expr_item(x) = !(x isa Real) || x isa Num
"""The model expressions of a division plane: its normal's components that are not
numbers."""
function _along_exprs(d::DivideRule)
    d.along isa Tuple || return Any[]
    return Any[x for x in d.along if _is_expr_item(x)]
end

# the state rules `x => value` of a lifecycle rule; vector quantities component-wise (a
# scalar value or `Halve()` applies to every component)
function _state_rules(what, rest)
    rules = Pair{Any, Any}[]
    for a in rest
        a isa Pair ||
            throw(ArgumentError("$what: `$a` is neither a cadence `Every(n)` nor a \
                state rule `x => rule`"))
        x, r = a
        if x isa AbstractVector
            append!(
                rules, [
                    c => (r isa AbstractVector ? r[i] : r)
                        for (i, c) in enumerate(x)
                ]
            )
        else
            push!(rules, x => r)
        end
    end
    return rules
end

"""
    @transition cells(kinds) => kind [Every(n)] when = cond, x => value, …

A transition rule: a live cell of `kinds` (not already of `kind`) for which `when` holds
takes the kind `kind`. It keeps its cell number, its sites, its volume and every other
quantity, except the state rules `x => value`, which set cell or component variables. Each
value is an expression of the cell's state before the transition, with `kind` the new
kind; a value that draws (`rand()`, `randn()`) is drawn for the cell. All values are
computed before any is written.

At another cell (`y[partner]`), a value reads the state before the MCS's rules: the kind,
the generation, `birth`, and the variables that no transition sets, such as those that only
a division sets. Three
reads at another cell are refused when the model is compiled, because their value would
depend on the order in which the cells are processed: a variable that a transition sets
(that cell's transition may set it at the same time), a reference (references to removed
cells are reset at the same time), and a tracker, a contact count or another built-in
quantity (the round's removals and divisions update them at the same time).

`kind` is one kind, not the medium (a cell leaves the lattice with `@remove`). `when` is a
cell-scope condition that may use `mcs` and `rand()`. `Every(n)` (or `every = n`) checks
the rule only at MCS where `mcs % n == 0`; the default is every MCS.

Several rules are tried in order and the first that fires for a cell wins. A cell that
both transitions and divides in one MCS transitions first: both halves take the new kind
and the state rules' values (an `@divide` rule `kind => k` still sets the daughter's
kind). Variables of a component scoped to kinds the cell leaves keep their values; they
are not integrated until the cell returns to one of those kinds.
"""
struct TransitionRule
    domain::CellDomain
    # a kind number, or a kind name resolved against `@kinds` when the model is compiled
    to::Union{Int, Symbol}
    when::Any
    rules::Vector{Pair{Any, Any}}
    every::Int
end

"""
    @remove cells(kinds) [Every(n)] when = cond [, sites => medium]
    @remove cells(kinds) [Every(n)] when = cond, sites => ref [, x[ref] += value, …]

A removal rule: a live cell of `kinds` for which `when` holds leaves the lattice. Its
volume and other trackers drop to zero and its number becomes free. `when` is a
cell-scope condition that may use `mcs` and `rand()`. `Every(n)` (or `every = n`) checks
the rule only at MCS where `mcs % n == 0`; the default is every MCS.

By default the sites go to the medium. With `sites => ref`, a cell reference of the
removed cell (such as a `CellRef` variable), they join the cell `ref` names, which keeps
its kind and adds them to its volume and other trackers. A `ref` that is 0 or names a
dead cell sends the sites to the medium. When `ref` is removed in the same MCS, the sites go
on with it to its destination; a chain is followed over at most 16 links, and the sites
of a cell left in a cycle or a longer chain go to the medium and are counted in
`stats.lifecycle.remove_unresolved` (D-332 P1).

The updates `x[ref] += value` (or `-=`) add the removed cell's `value`, read from its
state before the MCS's lifecycle, to the cell variable `x` of `ref`'s destination. The
updates of all the cells that join one destination are applied in increasing cell
number, so a float sum repeats exactly (D-332 P2). Each update names `ref` itself, and a
rule updates each variable at most once.

Removal comes before transitions and divisions: a removed cell does neither. A
destination that transitions or divides in the same MCS does so after the sites have
joined it and the updates are applied, so its division plane uses the joined sites
(D-344).
"""
struct RemoveRule
    domain::CellDomain
    when::Any
    every::Int
    # the destination of the sites: 0 (the medium) or a cell reference of the removed cell
    to::Any
    # the updates `x[to] => increment` of the destination
    writes::Vector{Pair{Any, Any}}
end
RemoveRule(d::CellDomain, when, every::Integer) =
    RemoveRule(d, when, Int(every), 0, Pair{Any, Any}[])

# the expressions of a removal rule: its condition, its destination and its updates
function _retire_exprs(r::RemoveRule)
    return Any[
        r.when; _retire_ref(r) ? Any[r.to] : Any[]; [x for (x, _) in r.writes];
        [v for (_, v) in r.writes]
    ]
end
# whether the rule hands its sites to a cell (`sites => ref`)
_retire_ref(r::RemoveRule) = !(r.to isa Integer && r.to == 0)

"""
    PottsDynamics.transition(cells(kinds…) => kind, [Every(n)], x => value, …; when,
        every = nothing)

The transition rule of `@transition`, for models built without the macro.

# Arguments
- `cells(kinds…) => kind`: the kinds that change, and the target: a kind number or a
  kind name (`:b`), resolved against the model's `@kinds` when the model is compiled.
- `Every(n)` or `every = n`: the cadence; the default checks the rule every MCS.
- `x => value`: the values set at the transition.
- `when`: the condition, a cell-scope expression. It is required.

# Returns
- A `TransitionRule`, for the `transitions` of a [`PottsSystem`](@ref).

See also [`PottsDynamics.remove`](@ref), [`PottsDynamics.divide`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
function transition(p::Pair, args...; when = nothing, every = nothing)
    when === nothing && throw(_missing_when("@transition", "cells(a) => b"))
    d, to = p
    d isa typeof(cells) && (d = _domain(d))
    d isa CellDomain || throw(
        ArgumentError(
            "@transition: the domain is `cells(kinds…)`; got `$(_domain_text(d))`"
        )
    )
    to isa KindClass && throw(
        ArgumentError(
            "@transition: the target `$(to.name)` is a kind class; a transition takes \
                one kind"
        )
    )
    to isa Union{Integer, Symbol} || throw(
        ArgumentError(
            "@transition: the target is one kind, such as `cells(a) => b`, or a kind \
                name (`:b`); got `$to`"
        )
    )
    to isa Integer && to == 0 && throw(
        ArgumentError(
            "@transition: the target is the medium; a cell leaves the lattice with \
                `@remove cells(…) when = …`"
        )
    )
    n, rest = _rule_cadence("@transition", args, every)
    rules = _state_rules("@transition", rest)
    for (x, r) in rules
        r isa Halve && throw(
            ArgumentError(
                "@transition: `$x => Halve()` halves between daughters; a transition \
                    sets a value, such as `$x => 0.0`"
            )
        )
    end
    return TransitionRule(d, to isa Symbol ? to : Int(to), when, rules, n)
end
function transition(d, args...; kw...)
    throw(
        ArgumentError(
            "@transition takes `cells(kinds…) => kind`; got `$(_domain_text(d))`"
        )
    )
end

"""
    PottsDynamics.remove(cells(kinds…), [Every(n)], [sites => 0 | sites => ref];
        when, every = nothing, writes = [])

The removal rule of `@remove`, for models built without the macro.

# Arguments
- `cells(kinds…)`: the kinds whose cells the rule removes.
- `Every(n)` or `every = n`: the cadence; the default checks the rule every MCS.
- `sites => 0`: the destination of the sites, the medium (the default); `sites => ref`,
  the cell that a cell reference `ref` of the removed cell names.
- `when`: the condition, a cell-scope expression. It is required.
- `writes`: the updates `x[ref] => increment` of the destination (`x[ref] += increment`
  in `@remove`); they need `sites => ref`.

# Returns
- A `RemoveRule`, for the `removals` of a [`PottsSystem`](@ref).

See also [`PottsDynamics.transition`](@ref), [`PottsDynamics.divide`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
function remove(d, args...; when = nothing, every = nothing, writes = Any[])
    when === nothing && throw(_missing_when("@remove", "cells(a)"))
    d isa typeof(cells) && (d = _domain(d))
    d isa CellDomain || throw(
        ArgumentError(
            "@remove: the domain is `cells(kinds…)`; got `$(_domain_text(d))`"
        )
    )
    n, rest = _rule_cadence("@remove", args, every)
    to = nothing
    for a in rest
        if a isa Pair && a.first isa SiteDomain
            to === nothing || throw(
                ArgumentError("@remove: `sites => …` is given twice")
            )
            to = a.second
            to isa Integer && to != 0 && throw(
                ArgumentError(
                    "@remove: the sites go to the medium (`sites => medium`) or to the \
                        cell a reference names (`sites => ref`); got `sites => $to`"
                )
            )
            continue
        end
        throw(
            ArgumentError(
                "@remove: `$a` is neither a cadence `Every(n)` nor `sites => …`; a \
                    removed cell has no state rules (its destination takes updates \
                    `x[ref] += value`)"
            )
        )
    end
    to === nothing && (to = 0)
    ws = Pair{Any, Any}[]
    for w in writes
        w isa Pair || throw(
            ArgumentError("@remove: an update is `x[ref] => increment`; got `$w`")
        )
        push!(ws, w)
    end
    !isempty(ws) && to isa Integer && throw(
        ArgumentError(
            "@remove: the updates `x[ref] += …` change the cell that receives the sites; \
                give it with `sites => ref`"
        )
    )
    return RemoveRule(d, when, n, to, ws)
end

"""
    @create kind [Every(n)] when = cond, at = Sphere(center, r), frozen = :skip,
        x => value, …

A creation rule (D-345): when the model-scope condition `when` holds, one new cell of kind
`kind` takes every site of the lattice domain whose position lies in the closed ball
`Sphere(center, r)` (`Circle` and `HyperSphere` too). `center` (one coordinate per lattice
axis) and `r` are model-scope expressions in the coordinates of `position`: the embedded
lattice coordinates times the lattice spacing. The ball wraps through periodic edges and
is clipped at closed edges. `Every(n)` (or `every = n`) checks the rule only at MCS where
`mcs % n == 0`; the default is every MCS.

The condition and the ball read the state before the MCS's lifecycle. The creations run
in their own round, after the removals, transitions and divisions of the MCS (D-332 P1):
each rule that fires, in declaration order, takes the lowest free cell number that no
event of the MCS used. Its cell variables start at their defaults for `kind`; then the
sites move to it one at a time, and the trackers of the new cell and of each donor stay
exact. A donor (a cell, a collective or the medium) loses volume and keeps everything
else, its target volume too. The sites of a cell in an event of the MCS (a cell that
transitions, divides or is removed, a daughter, or a cell created before) are skipped and
counted in `stats.lifecycle.create_skipped`. `frozen` sets what happens to the frozen
sites in the ball (the sites of `[frozen]` kinds): `frozen = :skip` (the default) keeps
them with their owner and counts them in `create_skipped`; `frozen = :overwrite` gives
them to the new cell too.

After its sites have moved, the new cell takes the state rules `x => value`: cell-scope
expressions of the new cell (so `volume` is its new volume). A cell that took no site is
not born (D-066): `stats.lifecycle.create_empty` counts it. A rule that finds no free cell
number creates nothing and counts in `stats.lifecycle.create_deferred`; the others count in
`stats.lifecycle.creations`.

A model with `@create` cannot have compartment clusters or the `pieces` trackers.
"""
struct CreateRule
    # a kind number, or a kind name resolved against `@kinds` when the model is compiled
    kind::Union{Int, Symbol}
    when::Any
    # the ball: its center, one expression per lattice axis, and its radius
    center::Vector{Any}
    radius::Any
    rules::Vector{Pair{Any, Any}}
    every::Int
    # the frozen sites in the ball: `:skip` (they keep their owner) or `:overwrite`
    frozen::Symbol
end

"""The ball of `@create … at = Sphere(center, r)` with symbolic parts (the macro's form of
`Sphere`, `Circle` and `HyperSphere`)."""
struct _CreateBall
    center::Vector{Any}
    radius::Any
end
# `Sphere(center, r)` in `@create … at = …` (the macro's rewrite)
_create_sphere(center::Union{Tuple, AbstractVector}, r) = _CreateBall(Any[center...], r)
function _create_sphere(center, r)
    throw(
        ArgumentError(
            "@create: the center of `Sphere(center, r)` is a tuple with one coordinate \
                per lattice axis, such as `(x, y)`; got `$center`"
        )
    )
end
_create_ball(b::_CreateBall) = b
_create_ball(s::HyperSphere) = _CreateBall(Any[s.center...], s.r)
function _create_ball(at)
    throw(
        ArgumentError(
            "@create: the site set `at` is a ball, `at = Sphere(center, r)`; got `$at`"
        )
    )
end

"""
    PottsDynamics.create(kind, [Every(n)], x => value, …; when, at, frozen = :skip,
        every = nothing)

The creation rule of `@create`, for models built without the macro.

# Arguments
- `kind`: the kind of the new cell, a kind number or a kind name (`:b`), resolved against
  the model's `@kinds` when the model is compiled.
- `Every(n)` or `every = n`: the cadence; the default checks the rule every MCS.
- `x => value`: the values of the new cell's variables after its sites have moved.
- `when`: the condition, a model-scope expression. It is required.
- `at`: the site set, a `HyperSphere` (`Sphere(Point(…), r)`). It is required.
- `frozen`: the frozen sites in the ball: `:skip` (the default) keeps them with their
  owner, `:overwrite` gives them to the new cell.

# Returns
- A `CreateRule`, for the `creates` of a [`PottsSystem`](@ref).

See also [`PottsDynamics.remove`](@ref), [`PottsDynamics.transition`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
function create(
        k, args...; when = nothing, at = nothing, frozen = :skip, every = nothing
    )
    (frozen === :skip || frozen === :overwrite) || throw(
        ArgumentError(
            "@create: `frozen` is `:skip` (the default) or `:overwrite`; got \
                `$(repr(frozen))`"
        )
    )
    when === nothing && throw(
        ArgumentError(
            "@create: a rule needs its condition `when = …`, such as \
                `@create b when = mcs == 100, at = Sphere((10.0, 10.0), 3.0)`"
        )
    )
    at === nothing && throw(
        ArgumentError(
            "@create: a rule needs its site set `at = Sphere(center, r)`, such as \
                `@create b when = mcs == 100, at = Sphere((10.0, 10.0), 3.0)`"
        )
    )
    k isa KindClass && throw(
        ArgumentError(
            "@create: the kind `$(k.name)` is a kind class; a creation takes one kind"
        )
    )
    k isa Union{Integer, Symbol} || throw(
        ArgumentError("@create: the kind is one kind, such as `@create b …`; got `$k`")
    )
    k isa Integer && k <= 0 && throw(
        ArgumentError("@create: the kind is the medium; a creation takes a cell kind")
    )
    ball = _create_ball(at)
    n, rest = _rule_cadence("@create", args, every)
    rules = _state_rules("@create", rest)
    for (x, r) in rules
        r isa Halve && throw(
            ArgumentError(
                "@create: `$x => Halve()` halves between daughters; a creation sets a \
                    value, such as `$x => 0.0`"
            )
        )
    end
    return CreateRule(
        k isa Symbol ? k : Int(k), when, ball.center, ball.radius, rules, n, frozen
    )
end

# the expressions of a creation rule: its condition, its ball and its values
_create_exprs(r::CreateRule) = Any[r.when; r.center; r.radius; [v for (_, v) in r.rules]]

# a lifecycle rule without its condition
function _missing_when(what, domain)
    return ArgumentError(
        "$what: a rule needs its condition `when = …`, such as \
            `$what $domain when = volume > 50`"
    )
end

_domain_text(d::Pair) = "$(_domain_text(d.first)) => $(d.second)"
_domain_text(d::ClusterDomain) = "clusters(…)"
_domain_text(d) = string(d)

# ---------------------------------------------------------------------------------------
# Lattice and sweep specifications

"""
    LatticeSpec

The lattice of a model, and the lattice that a layout is painted on.

`@lattice Lattice(dims; …)` builds it. A layout reads it only through `size(lat)`,
[`isperiodic`](@ref), [`indomain`](@ref) and [`core_lattice`](@ref).

# Fields
- `dims::NTuple{N, Int}`: the lattice size.
- `boundary`: the boundaries, one for all axes or one per axis (`Periodic()`, `Closed()`,
  …).
- `spacing`: the site spacing, or `nothing`.
- `neighborhood`: the contact neighborhood spec (`Moore(1)`, …).
- `domain`: an irregular domain as a `Bool` mask (evaluated once from a predicate
  `x -> …`), or `nothing`.
- `geometry`: `Square()` or `Hexagonal()`.

See also [`PottsDynamics.lattice`](@ref), [`core_lattice`](@ref).
"""
struct LatticeSpec{N, B, S, R, D, G}
    dims::NTuple{N, Int}
    boundary::B
    spacing::S
    neighborhood::R
    domain::D
    geometry::G                   # `Square()` or `Hexagonal()` (CorePotts)
end
function lattice_spec(
        dims; boundary = Periodic(), neighborhood = Moore(1),
        spacing = nothing, domain = nothing,
        geometry = CorePotts.Square()
    )
    d = Tuple(Int.(dims))
    geometry isa CorePotts.Hexagonal && spacing !== nothing &&
        length(unique(spacing)) > 1 &&
        throw(ArgumentError("a hexagonal lattice has one spacing; pass a single spacing \
            or equal spacings on all axes"))
    return LatticeSpec(
        d, boundary, spacing, neighborhood,
        Lattice(d; boundary, domain, geometry).mask, geometry
    )
end
"""
    core_lattice(lat::LatticeSpec) -> CorePotts.Lattice

Convert a layout [`LatticeSpec`](@ref) into a CorePotts `Lattice`, for `CorePotts.shift`,
`CorePotts.relation` and `CorePotts.embed`.

# Arguments
- `lat::LatticeSpec`: the lattice that a layout is painted on.

# Returns
- `Lattice`: a lattice with the same size, boundaries, domain and geometry.

See also [`LatticeSpec`](@ref), [`AbstractLayout`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
function core_lattice(l::LatticeSpec)
    return Lattice(l.dims; boundary = l.boundary, domain = l.domain, geometry = l.geometry)
end
# by content (the domain is an array)
function Base.:(==)(a::LatticeSpec, b::LatticeSpec)
    return a.dims == b.dims && a.boundary == b.boundary &&
        a.spacing == b.spacing && a.neighborhood == b.neighborhood &&
        a.domain == b.domain && a.geometry == b.geometry
end
function Base.hash(l::LatticeSpec, h::UInt)
    return hash((l.dims, l.boundary, l.spacing, l.neighborhood, l.domain, l.geometry), h)
end

# `ExplicitEuler` is LatticeFields' (`LatticeFields.Problems.ExplicitEuler`). As a
# `field_solver` the window is the MCS (`dt` is refused); as an `ode_solver`, `substeps =
# nothing` is one step.

"""
    Adaptive(alg; kwargs...)

Integrate cell and model ODEs on the host with any SciML ODE algorithm.

Use it as a `PottsProblem`'s `ode_solver`, or as a variable's entry in its `solvers` map.
The algorithm is any OrdinaryDiffEq algorithm (`Tsit5()`, `Rodas5P()`, …), loaded by the
user. One integrator is created on first use and re-initialized per cell and per MCS over
`[mcs, mcs + 1) × mcs_duration`. This gives adaptive and stiff solvers for intracellular
or systemic models, at host speed (a GPU state is copied once per MCS). If an adaptive ODE
substep does not reach a successful return code, the run stops and reports that integrator
return code on the solution's `retcode`. It warns, unless `verbose = false`, and the
warning tells an ODE `ReturnCode.MaxIters` apart from the MCS `maxiters` of PottsDynamics.

Every keyword and algorithm field enters the problem fingerprint, so a checkpoint resumes
only under an equal solver. Values must be at most 8 levels deep and not cyclic: deeper
values throw an `ArgumentError` when the problem is built. An anonymous function or closure
(`isoutofdomain = (u, p, t) -> any(<(0), u)`, `Rodas5P(step_limiter! = …)`) is accepted,
but it has no name that survives the Julia session: its problem's checkpoints load only in
the session that made them. To resume in a new session, pass a named function defined at
the top level, an instance of a callable struct, or a stable wrapper such as
`Returns(false)`.

# Arguments
- `alg`: the ODE algorithm.

# Keywords
- `kwargs...`: passed to `init` (`reltol`, `abstol`, …).

# Fields
- `alg`: the algorithm.
- `kwargs::NamedTuple`: the keywords.

# Examples
```julia
using OrdinaryDiffEq: Rodas5P
prob = PottsProblem(sys, op, (0, 100); ode_solver = Adaptive(Rodas5P(); reltol = 1e-6))
```

See also [`PottsDynamics.RK4`](@ref).
"""
struct Adaptive{A, K}
    alg::A
    kwargs::K
end
Adaptive(alg; kwargs...) = Adaptive(alg, NamedTuple(kwargs))

"""
    PottsDynamics.RK4(; substeps = 1)

The classic fourth-order Runge–Kutta method for cell and model ODEs, with `substeps`
steps per MCS.

Use it as a `PottsProblem`'s `ode_solver`, or as a variable's entry in its `solvers` map.
It is explicit and fourth order. `PottsDynamics.RK4` is not exported, because OrdinaryDiffEq
exports a different `RK4`.

# Keywords
- `substeps::Int = 1`: the number of equal steps per MCS.

# Examples
```julia
prob = PottsProblem(sys, op, (0, 100); ode_solver = PottsDynamics.RK4(; substeps = 4))
```

See also [`Adaptive`](@ref).
"""
Base.@kwdef struct RK4
    substeps::Int = 1
end

"""The sweep protocol: acceptance law, temperature expression, MCS duration and attempts per
site. The solvers are `PottsProblem` keywords, not part of the model."""
struct SweepSpec{O <: AbstractFloat, M <: AbstractFloat}
    law::Symbol
    temperature::Any          # copy scope, or cell scope (`T[kind]`, a cell variable)
    combine::Any              # combines the source and target cells' temperatures
    offset::O                 # `float` of the given value
    mcs_duration::M           # `float` of the given value
    attempts::Int             # copy attempts per mobile site per MCS
    # D-126: the `offset`, `combine`, `mcs_duration` and `attempts` checks live here, in
    # that order, so a hand-built `SweepSpec` passed to `PottsSystem(; sweep)` is checked as
    # `@sweep` checks it
    function SweepSpec(
            law::Symbol, temperature, combine, offset, mcs_duration, attempts = 1
        )
        o = _sweep_offset(offset)
        _sweep_combine(combine)
        md = _sweep_mcs_duration(mcs_duration)
        k = _sweep_attempts(attempts)
        return new{typeof(o), typeof(md)}(law, temperature, combine, o, md, k)
    end
end
# an integer of at least 1; a fraction of an MCS is a `repeat` of `@schedule`
function _sweep_attempts(attempts)
    (attempts isa Integer && !(attempts isa Bool) && attempts >= 1) || throw(
        ArgumentError(
            "`@sweep`: `attempts` must be an integer of at least 1 (copy attempts per \
                mobile site per MCS), got $(repr(attempts))::$(typeof(attempts)); to split \
                one MCS's attempts into n passes, use `@schedule repeat(n, sweep(fraction \
                = 1//n), …)`"
        )
    )
    return Int(attempts)
end
# D-123: a finite real, also after `float` and in `Float64` (the state converts it to its
# float type)
function _sweep_offset(offset)
    o = if offset isa Real && !_is_symbolic(offset)
        try
            float(offset)
        catch e
            e isa Union{InexactError, MethodError, TypeError} || rethrow()
            NaN
        end
    else
        NaN
    end
    (isfinite(o) && isfinite(Float64(o))) || throw(
        ArgumentError(
            "`@sweep`: `offset` must be a finite real number, " *
                "got $(repr(offset))::$(typeof(offset)); pass a finite number (`offset = \
                    0` disables it)"
        )
    )
    return o
end
# D-126: a positive, finite real, also after `float` and in `Float64` (the field clock), so
# a `BigFloat` beyond the `Float64` range is refused; a symbolic parameter does not convert
# and is rejected
function _sweep_mcs_duration(mcs_duration)
    md = if mcs_duration isa Real && !_is_symbolic(mcs_duration)
        try
            float(mcs_duration)
        catch e
            e isa Union{InexactError, MethodError, TypeError} || rethrow()
            NaN
        end
    else
        NaN
    end
    (isfinite(md) && md > 0 && isfinite(Float64(md)) && Float64(md) > 0) || throw(
        ArgumentError(
            "`@sweep`: `mcs_duration` must be a positive, finite real number, " *
                "got $(repr(mcs_duration))::$(typeof(mcs_duration)); it is the time one \
                    MCS stands for (default 1.0)"
        )
    )
    return md
end
# D-123: `combine` is interpolated into the generated temperature code, whose printed form
# the fingerprint hashes, so it must print the same in every session. Test exactly that
# printed form: a compiler-generated name (`var"#…"`: an anonymous function, a closure, a
# local named function, a gensym'd module, or any of these inside a wrapper's type or
# fields) carries a session counter. Module paths such as Pluto's `var"workspace#3"` pass:
# stable within a session, the user's contract across sessions.
_stable_callable(f) = !occursin("var\"#", string(:($f(a, b))))
function _sweep_combine(combine)
    return _stable_callable(combine) || throw(
        ArgumentError(
            "`@sweep`: `combine` must print without a compiler-generated name, " *
                "got $combine: an anonymous function or closure, or a wrapper holding " *
                "one, is named differently in every session, so checkpoints could not be " *
                "matched. Use a top-level named function, `f(a, b) = …` and `combine = f`, \
                    or a callable struct whose fields are values, not anonymous functions"
        )
    )
end
"""
    sweep_spec(law; temperature, combine = min, offset = 0.0, mcs_duration = 1.0,
               attempts = 1)

The `SweepSpec` built by `@sweep Metropolis(; …)` (`law = :metropolis`) or
`@sweep Barker(; …)` (`law = :barker`). `@sweep MetropolisHastings(…)`
(`law = :metropolis_hastings`) is an `ArgumentError`: the Hastings correction is an
algorithm choice, `SequentialCPM(; acceptance = MetropolisHastings())`, not a model law.

- `attempts`, the copy attempts per mobile site in the sweep of one MCS, must be an
  integer of at least 1; anything else is an `ArgumentError`. The other phases still run
  once per MCS. To split one MCS's attempts into passes with other phases between them,
  use `@schedule repeat(n, sweep(fraction = 1//n), …)`.

- `offset` must be finite; NaN and ±Inf are an `ArgumentError`.
- `mcs_duration`, the time one MCS stands for, must be a positive, finite real number; NaN,
  ±Inf, 0, negative values, a `BigFloat` beyond the `Float64` range, non-numbers and a
  symbolic parameter are an `ArgumentError`, so the system does not build. It is stored as
  `float(mcs_duration)`; `offset` as `float(offset)`.
- `combine` must be a named function (`min`, `max`, or `amean(a, b) = (a + b) / 2` defined
  at the top level and passed as `combine = amean`), a composition of named functions
  (`min ∘ max`), or an instance of a callable struct whose fields are values. An anonymous
  function, a closure, a function defined inside another function, or a wrapper holding
  one (`Base.Fix2((a, b) -> a, 1)`, a struct with an anonymous-function field) is an
  `ArgumentError`: its compiler-generated name changes between Julia sessions, so a
  checkpoint written in one session would not load in the next. To carry parameters, use
  a callable struct
  (`struct Mix; w::Float64; end; (m::Mix)(a, b) = m.w * a + (1 - m.w) * b`).

A hand-built `SweepSpec(law, temperature, combine, offset, mcs_duration, attempts = 1)`
checks `offset`, `combine`, `mcs_duration` and `attempts` the same way.
"""
function sweep_spec(
        law::Symbol; temperature, combine = min,
        offset = 0.0, mcs_duration = 1.0, attempts = 1, kwargs...
    )
    law === :metropolis_hastings && throw(
        ArgumentError(
            "`@sweep MetropolisHastings(…)`: the Hastings correction is an algorithm \
                choice, not a model law; write `@sweep Metropolis(…)` and solve with \
                `SequentialCPM(; acceptance = MetropolisHastings())` or \
                `CheckerboardCPM(; acceptance = MetropolisHastings())`"
        )
    )
    isempty(kwargs) || throw(
        ArgumentError(
            "`@sweep`: unknown keyword(s) $(join(("`$k`" for k in keys(kwargs)), ", ")); " *
                "it takes `temperature`, `combine`, `offset`, `mcs_duration` and `attempts`"
        )
    )
    # `offset`, `combine`, `mcs_duration` and `attempts` are checked by the constructor, in
    # that order
    return SweepSpec(law, temperature, combine, offset, mcs_duration, attempts)
end

# ---------------------------------------------------------------------------------------
# Library one-liners (AUTHORING §4): functions returning the same `domain => expr` pairs

"""
`Volume(kinds...; target, strength)` ≡ `cells(kinds...) => strength * (volume - target)^2`.
"""
function Volume(kinds::_KindArg...; target, strength = 1)
    return cells(kinds...) => strength * (B.volume - target)^2
end
"""
`Surface(kinds...; target, strength)` ≡
`cells(kinds...) => strength * (surface - target)^2`.
"""
function Surface(kinds::_KindArg...; target, strength = 1)
    return cells(kinds...) => strength * (B.surface - target)^2
end
"""`Adhesion(J)` ≡ `contacts => J[kind, neighbor_kind]` for a kind table `J`."""
Adhesion(J) = CONTACTS => _index(J, B.kind, B.neighbor_kind)
"""
    Chemotaxis(c; strength, response = identity, kinds = (), when = new != 0)

`copy => -strength * (r(c[target]) - r(c[source]))` with a response `r` applied to each
concentration (`identity`, `saturating(s)` = `c/(s + c)`, `saturating_linear(s)` =
`c/(s c + 1)`, or any function), on the copies where the copy condition `when` holds:
- the default `when = new != 0` acts when the gaining cell is a cell, so a retraction
  (`new == 0`) gets 0;
- `when = true` acts on every copy, retractions included; any other condition selects
  exactly its copies, e.g. `old == 0` for extensions into the medium only, or
  `(kind[new] == A) | (kind[old] == A)` for every copy involving kind `A`;
- `kinds` non-empty additionally requires the gaining cell to be of `kinds`
  (`kind[new] ∈ kinds`), so retractions stay 0 whatever `when` says.
"""
function Chemotaxis(
        c; strength, response::F = identity, kinds = (), when = (B.new != 0)
    ) where {F}
    ks = _flat_kinds(kinds)          # kinds and kind classes, flattened in order
    gate = isempty(ks) ? when : (foldl(|, [_index(B.kind, B.new) == k for k in ks]) & when)
    return COPY => ifelse(
        gate, -strength *
            (response(_index(c, B.target)) - response(_index(c, B.source))), 0.0
    )
end

# whether the cell `c` (a cell expression: `new`, `old`) is of one of the kinds `ks`
_of_kinds(c, ks) = foldl(|, [_index(B.kind, c) == k for k in ks])

"""
    HomophilicAdhesion(a; strength)

The contact energy of a homophilic adhesion molecule (a cadherin), Morpheus's
`HomophilicAdhesion` in full saturation: a contact pair binds as many molecules as the
side with fewer has. Use it in a contact term:

`contacts => HomophilicAdhesion(a; strength = s)` ≡
`contacts => -s * min(a[owner], a[neighbor_owner])`

`a` is a cell variable, read at the two owners. A positive `strength` lowers the energy of
contacts between cells that both express `a`, so cells rich in `a` sort together. Add it
to the kind table `J` with `+`, and use `contacts(; per_length = true)` for an energy per
boundary length, as Morpheus does:

```julia
@variables cad(cell) = 1.0
@energy contacts => J[kind, neighbor_kind] + HomophilicAdhesion(cad; strength = 2.0)
```

Morpheus's documentation gives `E = -s · min(a, a′)`, which this follows; its source adds
`+s · min(a, a′)`, so a Morpheus model that relies on the code has the opposite sign of `s`.
See also [`HeterophilicAdhesion`](@ref), [`AdditiveAdhesion`](@ref).
"""
function HomophilicAdhesion(a; strength)
    return -strength * min(_index(a, B.owner), _index(a, B.neighbor_owner))
end

"""
    HeterophilicAdhesion(a₁, a₂; strength)

The contact energy of a heterophilic adhesion pair (a receptor `a₁` that binds a ligand
`a₂`), Morpheus's `HeterophilicAdhesion` in full saturation: each side's `a₁` binds the
other side's `a₂`. Use it in a contact term:

`contacts => HeterophilicAdhesion(a₁, a₂; strength = s)` ≡
`contacts => -s * (min(a₁[owner], a₂[neighbor_owner]) + min(a₂[owner], a₁[neighbor_owner]))`

`a₁` and `a₂` are cell variables. Cells that express only `a₁` do not bind each other;
a cell with `a₁` binds a cell with `a₂`:

```julia
@variables begin
    receptor(cell) = 0.0
    ligand(cell) = 0.0
end
@energy contacts =>
    J[kind, neighbor_kind] + HeterophilicAdhesion(receptor, ligand; strength = 2.0)
```

The sign follows Morpheus's documentation, as in [`HomophilicAdhesion`](@ref).
"""
function HeterophilicAdhesion(a₁, a₂; strength)
    o, n = B.owner, B.neighbor_owner
    return -strength *
        (min(_index(a₁, o), _index(a₂, n)) + min(_index(a₂, o), _index(a₁, n)))
end

"""
    AdditiveAdhesion(a; strength)

The contact energy of an adhesion molecule that adds up over both sides of a contact,
Morpheus's `AddonAdhesion`: each side contributes its own amount. Use it in a contact term:

`contacts => AdditiveAdhesion(a; strength = s)` ≡
`contacts => -s * (a[owner] + a[neighbor_owner]) / 2`

`a` is a cell variable. Unlike [`HomophilicAdhesion`](@ref), a cell with much `a` also
adheres to a cell with none:

```julia
@variables glue(cell) = 1.0
@energy contacts => J[kind, neighbor_kind] + AdditiveAdhesion(glue; strength = 2.0)
```

It applies to every contact, the cell-medium contacts too: the medium reads `a = 0`, so a
cell next to the medium gets `-s * a[cell] / 2` per pair. Morpheus attaches an
`AddonAdhesion` to one `Contact` pair of kinds. To keep it to cell-cell contacts, filter it:

```julia
@energy contacts => ifelse(
    (owner != 0) & (neighbor_owner != 0), AdditiveAdhesion(glue; strength = 2.0), 0.0
)
```

and use `kind == A` and `neighbor_kind == B` in the test for one pair of kinds.
"""
function AdditiveAdhesion(a; strength)
    return -strength * (_index(a, B.owner) + _index(a, B.neighbor_owner)) / 2
end

"""
    Aspherity(kinds...; target, strength = 1)

A surface constraint whose target is a multiple of the surface of a disk (2D) or ball (3D)
of the cell's own volume, Morpheus's `SurfaceConstraint` with `mode = "aspherity"`:

`Aspherity(kinds...; target = a, strength = λ)` ≡
`cells(kinds...) => λ * (surface(; per_length = true) - a * S(volume))^2`

with `S(V) = 2√(πV)` on a 2D lattice and `S(V) = 4π (3V / 4π)^(2/3)` on a 3D lattice. The
surface is in units of boundary length (`per_length = true`, as Morpheus's node lengths),
so `target = 1` asks for a round cell and `target > 1` for a ruffled or elongated one.
Declare the `@lattice` before the term, which reads the lattice's dimension:

```julia
@lattice Lattice((60, 60); neighborhood = NeighborOrder(2))
@energy begin
    Volume(cell; target = 100.0, strength = 1.0)
    Aspherity(cell; target = 1.2, strength = 0.5)
end
```

The restrictions of `per_length` apply: no 1D lattice, no anisotropic `spacing`.
"""
function Aspherity(kinds::_KindArg...; target, strength = 1)
    d = _build().dim
    d in (2, 3) || throw(
        ArgumentError(
            "`Aspherity` reads the dimension of the model's 2D or 3D lattice; \
                declare `@lattice` before the `@energy` that uses it"
        )
    )
    S = d == 2 ? 2 * sqrt(π * B.volume) : 4 * π * (3 * B.volume / (4 * π))^(2 / 3)
    return cells(kinds...) => strength * (_surface(; per_length = true) - target * S)^2
end
# `AspherityConstraint` was renamed `Aspherity` in v0.5 (D-394)
function _old_aspherity_constraint(args...; kw...)
    throw(
        ArgumentError(
            "@energy: `AspherityConstraint` is `Aspherity` (renamed in v0.5): \
                `Aspherity(kinds…; target = a, strength = λ)`"
        )
    )
end

# `x` read at the cell `c`: every cell quantity used bare in `x` becomes its value at `c`
# (`θ` → `θ[c]`, so `cos(θ)` → `cos(θ[c])`, and `μ[kind]` → `μ[kind[c]]`); parameters and
# numbers stay as they are. A cell quantity that `x` already reads at a cell (`θ[new]`,
# `kind[new]`) is refused: the helper reads `x` at each of the copy's two cells, and
# `θ[new]` would give the losing cell the gaining cell's value.
function _at_cell(who, x, c)
    x isa Num || return x
    _reads_cell_quantity(x) && throw(
        ArgumentError(
            "`$who`: `$x` reads a cell quantity at a cell; write it bare (`θ`, not \
                `θ[new]`; `μ[kind]`, not `μ[kind[new]]`): `$who` reads it at each of the \
                copy's two cells"
        )
    )
    sub = Dict{Any, Any}(
        v => _unwrap(value_at(Symbolics.wrap(v), c)) for v in _bare_cell_quantities(x)
    )
    isempty(sub) && return x
    return Symbolics.wrap(
        Symbolics.substitute(
            _unwrap(x), sub; fold = Val(false), filterer = _outside_population
        )
    )
end
# a vector of numbers stays numbers (so that `normalize((1.0, 1.0))` folds)
function _at_cell(who, v::Union{AbstractVector, Tuple}, c)
    xs = [_at_cell(who, x, c) for x in v]
    return any(x -> x isa Num, xs) ? Num[x for x in xs] : xs
end
# A quantity of a cell: a cell variable, or a built-in that a cell index reads (`kind[c]`,
# `volume[c]`, `surface[c]`, the shape descriptors, …).
function _cell_quantity(x)
    i = info(x)
    i === nothing && return false
    i.role === :cell && return true
    return i.role === :builtin && (
        i.name in (:kind, :volume, :surface, :generation, :birth, :euler, :euler_full) ||
            i.name in _PIECES_NAMES || i.name in _SHAPE_NAMES
    )
end
# the cell quantities that `x` uses bare: not as the array of `y[i]`, not inside a fold
function _bare_cell_quantities(x, out = Set{Any}())
    u = _unwrap(x)
    u isa SymbolicUtils.BasicSymbolic || return out
    _cell_quantity(u) && return push!(out, u)
    iscall(u) || return out
    op = operation(u)
    op === population && return out
    for (j, a) in enumerate(arguments(u))
        (op === value_at && j == 1) || _bare_cell_quantities(a, out)
    end
    return out
end
# `x` holds `y[i]` for a cell quantity `y` (outside a fold)
function _reads_cell_quantity(x)
    u = _unwrap(x)
    (u isa SymbolicUtils.BasicSymbolic && iscall(u)) || return false
    _cell_quantity(u) && return false
    op = operation(u)
    op === population && return false
    op === value_at && _cell_quantity(arguments(u)[1]) && return true
    return any(_reads_cell_quantity, arguments(u))
end

# `v` is a tuple or vector with one component per lattice axis
function _check_axes(who, v)
    (v isa Union{AbstractVector, Tuple} && !isempty(v)) || throw(
        ArgumentError("`$who`: the vector is a tuple or vector of components, got `$v`")
    )
    n = _lattice_dim()
    length(v) == n || throw(
        ArgumentError(
            "`$who`: the vector has $(length(v)) components; the lattice has $n axes"
        )
    )
    return nothing
end
# the copy's cell `c` (`new` or `old`) takes part: of `ks`, or any cell when `ks` is empty
_takes_part(c, ks) = isempty(ks) ? (c != 0) : _of_kinds(c, ks)

"""
    DirectedMotion(d; strength, update_direction = :copy, kinds = ())

Morpheus's `DirectedMotion`: a drive that favors copies that move a cell along the
direction `d`. Each of the copy's two cells `c` (`new`, which gains the target, and `old`,
which loses it) that is not the medium adds

`-strength[c] * dot(u(c), normalize(d[c]))`

where `u(c)` is the direction of the update, by `update_direction` (Morpheus's
`update-direction` in parentheses):

- `:copy` (the default; `source-to-target-norm`): `normalize(direction)`, the copy's
  source→target offset, the same for both cells;
- `:centroid` (`cell-displacement-direction`): `normalize(displacement(c))`, the shift of
  `c`'s centroid;
- `:mass` (`cell-mass-displacement`): `volume[c] * displacement(c)`, with the volume
  before the copy.

So in `:mass` mode ΔE = −μ·V·(d̂·Δc) for each cell. `normalize` of a zero vector is zero,
as in Morpheus: a cell with `d = 0` takes no bias, and in `:centroid` mode a copy that does
not move the centroid gets zero. `d` is a tuple or vector with one component per lattice
axis, and `strength` a number or expression. Each cell quantity in them (a cell variable,
or a cell built-in such as `kind` or `volume`) is read at each cell:
`d = (cos(θ), sin(θ))` reads `θ[new]` for the gaining cell and `θ[old]` for the losing one,
and `strength = μ[kind]` is per kind. Write `θ`, not `θ[new]`, and `μ[kind]`, not
`μ[kind[new]]`. With `kinds`, only cells of those kinds take part
(`kind[c] ∈ kinds` in place of `c != 0`):

```julia
@parameters μ = 20.0
@variables θ(cell) = 0.0
@drive DirectedMotion((1.0, 0.0); strength = μ, kinds = (leader,))    # along +x
@drive DirectedMotion((cos(θ), sin(θ)); strength = 0.5, update_direction = :mass)
```

Morpheus's `protrusion = false`, `retraction = false`, `mode = "oriented"` and
`surface-normal` direction are not built. The raw drive without normalization or volume is
one line by hand: `copy => -μ * (dot(d[new], displacement(new)) + dot(d[old],
displacement(old)))`. For persistent motion, keep `d` as a running mean of the cell's own
displacement in an `@after_mcs` update (AUTHORING §12.2). See also
[`ExternalPotential`](@ref).
"""
function DirectedMotion(d; strength, update_direction::Symbol = :copy, kinds = ())
    who = "DirectedMotion"
    update_direction in (:copy, :centroid, :mass) || throw(
        ArgumentError(
            "`$who`: `update_direction` is `:copy`, `:centroid` or `:mass`, got \
                `$(repr(update_direction))`"
        )
    )
    _check_axes(who, d)
    _at_cell(who, strength, B.new)   # refuses a `strength` that reads `x[new]`
    ks = _flat_kinds(kinds)
    n = _lattice_dim()
    copy_direction = _normalize(Num[_index(B.direction, k) for k in 1:n])
    function u(c)
        update_direction === :copy && return copy_direction
        update_direction === :centroid && return _normalize(_displacement(c))
        return _index(B.volume, c) .* _displacement(c)
    end
    function term(c)
        bias = -_at_cell(who, strength, c) * _dot(u(c), _normalize(_at_cell(who, d, c)))
        return ifelse(_takes_part(c, ks), bias, 0.0)
    end
    return COPY => term(B.new) + term(B.old)
end

"""
    ExternalPotential(λ; kinds = ())

CompuCell3D's `ExternalPotential` in its center-of-mass form: the potential energy
`Σ_cells λ · centroid` of a uniform force, as the drive of its exact change by a copy:

`ExternalPotential(λ)` ≡
`copy => dot(λ[new], displacement(new)) + dot(λ[old], displacement(old))`

`λ` is a tuple or vector with one component per lattice axis. Each cell quantity in a
component (a cell variable, or a cell built-in such as `kind` or `volume`) is read at each
cell (`λ[new]`, `λ[old]`), as CompuCell3D's per-cell `lambdaVec`; a component may be an
expression such as `-g * mass` or `-g * volume` (write `mass`, not `mass[new]`). As in
CompuCell3D, a positive component pushes cells toward lower coordinates on that axis:

```julia
@parameters λx = 5.0
@drive ExternalPotential((λx, 0.0); kinds = (cell,))      # cells drift toward x = 1
```

It is a drive, not an energy, because an energy cannot read `centroid`: `total_energy`
does not include it. CompuCell3D's default pixel-based form (a sum over the target's
face neighbors) is a different law; this is its `CenterOfMassBased` algorithm.
See also [`DirectedMotion`](@ref).
"""
function ExternalPotential(λ; kinds = ())
    who = "ExternalPotential"
    _check_axes(who, λ)
    ks = _flat_kinds(kinds)
    term(c) = _dot(_at_cell(who, λ, c), _displacement(c))
    isempty(ks) && return COPY => term(B.new) + term(B.old)
    return COPY => ifelse(_of_kinds(B.new, ks), term(B.new), 0.0) +
        ifelse(_of_kinds(B.old, ks), term(B.old), 0.0)
end

"""
    Haptotaxis(a; strength, kinds = (), protrusion = true, retraction = true)

Morpheus's `Haptotaxis`: a drive toward high values of a substrate `a` (a site variable or
a field) at the target site. A cell that gains the target gets `-strength * a[target]`,
and a cell that loses it gets `+strength * a[target]`:

`Haptotaxis(a; strength = s)` ≡
`copy => ifelse(new != 0, -s * a[target], 0.0) + ifelse(old != 0, s * a[target], 0.0)`

So a cell moves onto the substrate and resists leaving it, and a copy between two cells
of the same `strength` gets zero. `strength` may be an expression of cell quantities (cell
variables, `kind`, `volume`, …): each is read at the gaining cell in the first term and at
the losing cell in the second (write `s` or `μ[kind]`, not `s[new]` or `μ[kind[new]]`).
`protrusion = false` drops the gaining term and `retraction = false` the losing term. With
`kinds`, only cells of those kinds take part (`kind[new] ∈ kinds` in place of `new != 0`,
and the same for `old`):

```julia
@variables fibronectin(site) = 0.0
@drive Haptotaxis(fibronectin; strength = 10.0, kinds = (cell,))
```

Unlike [`Chemotaxis`](@ref), it does not compare the target with the source.
"""
function Haptotaxis(
        a; strength, kinds = (), protrusion::Bool = true, retraction::Bool = true
    )
    (protrusion || retraction) || throw(
        ArgumentError(
            "`Haptotaxis`: with `protrusion = false` and `retraction = false` it does \
                nothing; drop the term"
        )
    )
    who = "Haptotaxis"
    ks = _flat_kinds(kinds)
    A = _index(a, B.target)
    gain = ifelse(_takes_part(B.new, ks), -_at_cell(who, strength, B.new) * A, 0.0)
    lose = ifelse(_takes_part(B.old, ks), _at_cell(who, strength, B.old) * A, 0.0)
    return COPY => (protrusion && retraction ? gain + lose : protrusion ? gain : lose)
end

"""
    FreezeMotion(kinds...; when = nothing)

Morpheus's `FreezeMotion`: a constraint that refuses every copy that changes a frozen cell,
so the cell neither gains nor loses sites. A cell is frozen when it is of `kinds` and, with
`when`, when `when(c)` holds for it; `when` is a function of the cell, which reads the
cell's quantities at `c`:

`FreezeMotion(kinds...; when = f)` ≡ `!(frozen(new) | frozen(old))`, where
`frozen(c) = (kind[c] ∈ kinds) & f(c)` (`c != 0` in place of the kind test when `kinds` is
empty, so the medium never freezes)

```julia
@constraint FreezeMotion(epithelium)                              # always
@constraint FreezeMotion(epithelium; when = c -> volume[c] > 100) # once grown
@constraint FreezeMotion(; when = c -> mcs >= 500)                # every cell, from MCS 500
```

A `[frozen]` kind (`@kinds medium cell wall[frozen]`) is a static obstacle that the sweep
never moves. `FreezeMotion` freezes ordinary cells, of any kind, and only while `when`
holds.
"""
function FreezeMotion(kinds::_KindArg...; when::F = nothing) where {F}
    ks = _flat_kinds(kinds)
    isempty(ks) && when === nothing && throw(
        ArgumentError(
            "`FreezeMotion()` would freeze every cell; name the kinds, or give `when`"
        )
    )
    (when === nothing || when isa Function) || throw(
        ArgumentError(
            "`FreezeMotion`: `when` is a function of the cell, e.g. \
                `when = c -> volume[c] > 100`; got `$when`"
        )
    )
    function frozen(c)
        k = _takes_part(c, ks)
        return when === nothing ? k : k & when(c)
    end
    return !(frozen(B.new) | frozen(B.old))
end

# ---------------------------------------------------------------------------------------
# Observed quantities

"""`@observed name ~ expr`: a derived quantity, evaluated on saved states (`sol[name]`)."""
observed_var(name::Symbol) = _tag(_sym(name), Entity(:observed, name, nothing, (;)))
"""
An `@observed` entry: the MTK observed equation `name ~ expr` (it is also the inner System's
observed equation).
"""
_observed_eq(var, expr) = Equation(_unwrap(var), _unwrap(expr))

# ---------------------------------------------------------------------------------------
# The phase order (`@schedule`, D-145)

# the axis names, for the names of the face slots (`c_x_low_α`) and messages
const _AXIS_NAMES = (:x, :y, :z)
# a number (a parameter is a `Num`, a `Real` too)
_isnumber(v) = !(_unwrap(v) isa SymbolicUtils.BasicSymbolic) && _unwrap(v) isa Real

"""The canonical phases of one MCS, in their default order (`@schedule`)."""
const SCHEDULE_PHASES = (
    :before_mcs, :sweep, :after_mcs, :fields, :components, :operators, :lifecycle, :end_mcs,
)

"""
    ScheduleRepeat(n, names)

`repeat(n, sweep(fraction = 1//n), names…)` of `@schedule`: the sub-MCS interleave. The
phases `names` (in order, the sweep among them) run `n` times in one MCS; each pass sweeps
`1/n` of the MCS (`CorePotts.Repeat`), and fields inside step `mcs_duration / n` per pass.
"""
struct ScheduleRepeat
    n::Int
    names::Vector{Symbol}
end
Base.:(==)(a::ScheduleRepeat, b::ScheduleRepeat) = a.n == b.n && a.names == b.names
Base.hash(a::ScheduleRepeat, h::UInt) = hash((a.n, a.names), hash(:ScheduleRepeat, h))
function Base.show(io::IO, r::ScheduleRepeat)
    return print(
        io,
        "repeat(",
        r.n,
        ", ",
        join(
            (n === :sweep ? "sweep(fraction = 1//$(r.n))" : string(n) for n in r.names),
            ", "
        ),
        ")"
    )
end

# the phases a sub-MCS repeat may hold: the sweep, the fields, the after-MCS updates, the
# operators and the `@convert_sites` passes (one step of a cell ODE spans a whole MCS)
const _REPEAT_REFUSED = (:before_mcs, :components, :lifecycle, :end_mcs)

"""`repeat(n, sweep(fraction = 1//n), names…)` of `@schedule` (macro time)."""
function schedule_repeat(ex::Expr)
    args = ex.args[2:end]
    (length(args) >= 2 && args[1] isa Integer && args[1] >= 2) || throw(
        ArgumentError(
            "@schedule: `repeat(n, sweep(fraction = 1//n), …)` takes a literal count n ≥ \
                2 first; got `$ex`"
        )
    )
    n = Int(args[1])
    names = Symbol[]
    for a in args[2:end]
        if a isa Expr && a.head === :call && a.args[1] === :sweep
            q = if length(a.args) == 2 && a.args[2] isa Expr &&
                    a.args[2].head === :parameters && length(a.args[2].args) == 1
                a.args[2].args[1]
            elseif length(a.args) == 2
                a.args[2]
            else
                nothing
            end
            kw = if q isa Expr && q.head in (:kw, :(=)) && q.args[1] === :fraction
                q.args[2]
            else
                nothing
            end
            frac = if kw isa Expr && kw.head === :call && kw.args[1] === :// &&
                    length(kw.args) == 3 &&
                    all(x -> x isa Integer, kw.args[2:3])
                kw.args[2] // kw.args[3]
            else
                nothing
            end
            frac == 1 // n || throw(
                ArgumentError(
                    "@schedule: in `repeat($n, …)` the sweep is `sweep(fraction = 1//$n)` \
                        (each pass sweeps 1/$n of the MCS); got `$a`"
                )
            )
            push!(names, :sweep)
        elseif a isa Symbol
            a === :sweep && throw(
                ArgumentError(
                    "@schedule: in `repeat($n, …)` write the sweep as `sweep(fraction = \
                        1//$n)`"
                )
            )
            a in _REPEAT_REFUSED && throw(
                ArgumentError(
                    "@schedule: `$a` cannot be repeated within an MCS (`repeat` holds " *
                        "the sweep, `fields`, `after_mcs`, `operators` and \
                            `@convert_sites` passes)"
                )
            )
            push!(names, a)
        else
            throw(ArgumentError("@schedule: `repeat` lists phase names and \
                `sweep(fraction = 1//$n)`; got `$a`"))
        end
    end
    :sweep in names ||
        throw(ArgumentError("@schedule: `repeat($n, …)` holds the sweep, `sweep(fraction \
            = 1//$n)`"))
    return ScheduleRepeat(n, names)
end

# the names of `@schedule`'s list, a repeat's in its place
function _schedule_flat(listed)
    return Symbol[x for y in listed for x in (y isa ScheduleRepeat ? y.names : (y,))]
end

"""The sub-MCS repeat of a `@schedule` list, or `nothing`."""
function _schedule_repeat(listed)
    rs = [x for x in listed if x isa ScheduleRepeat]
    length(rs) <= 1 || throw(ArgumentError("@schedule: at most one `repeat(…)`"))
    return isempty(rs) ? nothing : only(rs)
end

"""
    _placed_schedule(listed, converts = Symbol[]) -> Vector{Symbol}

The full phase order of `@schedule listed…`: the listed phases in the listed order;
each unlisted phase, in default order, right after the last placed phase that precedes it in
the default order (first if none). The `@convert_sites` passes `converts` are phases
too, by default in declaration order right before `lifecycle`. Checks the names and the
order rules, naming the offender.
"""
function _placed_schedule(listed, converts = Symbol[])
    default = _default_order(converts)
    seen = _schedule_names(listed)
    r = _schedule_repeat(listed)
    for n in seen
        n in default || throw(
            ArgumentError(
                "@schedule: unknown phase `$n`; the phases are $(join(default, ", "))" *
                    (
                    if isempty(converts)
                        ""
                    else
                        " (the `@convert_sites` passes $(join(converts, ", ")) among them)"
                    end
                )
            )
        )
    end
    :end_mcs in seen && last(seen) !== :end_mcs && throw(
        ArgumentError(
            "@schedule: `end_mcs` must be last (the MCS boundary: history, callbacks, \
                saving)"
        )
    )
    seq = copy(seen)
    for (j, ph) in enumerate(default)
        ph in seq && continue
        pos = maximum(
            (findfirst(==(q), seq) for q in default[1:(j - 1)] if q in seq);
            init = 0
        )
        # an unlisted phase never lands inside the repeat: it goes right after it
        if r !== nothing
            lo, hi = findfirst(==(first(r.names)), seq), findfirst(==(last(r.names)), seq)
            lo <= pos < hi && (pos = hi)
        end
        insert!(seq, pos + 1, ph)
    end
    at(n) = findfirst(==(n), seq)
    at(:before_mcs) < at(:sweep) || throw(
        ArgumentError(
            "@schedule: `before_mcs` must come before `sweep` (the before-MCS updates \
                precede the copy sweep)"
        )
    )
    at(:after_mcs) > at(:sweep) || throw(
        ArgumentError(
            "@schedule: `after_mcs` must come after `sweep` (the after-MCS updates follow \
                the copy sweep)"
        )
    )
    if r !== nothing
        for n in r.names
            n in _REPEAT_REFUSED &&
                throw(ArgumentError("@schedule: `$n` cannot be repeated within an MCS"))
        end
        k = at(first(r.names))
        seq[k:(k + length(r.names) - 1)] == r.names || throw(
            ArgumentError(
                "@schedule: an unlisted phase falls inside `$r` in the default placement; \
                    list it before or after the repeat"
            )
        )
    end
    return seq
end

# the canonical phases with the `@convert_sites` passes right before `lifecycle` (D-233)
function _default_order(converts)
    isempty(converts) && return collect(SCHEDULE_PHASES)
    k = findfirst(==(:lifecycle), SCHEDULE_PHASES)
    return Symbol[SCHEDULE_PHASES[1:(k - 1)]..., converts..., SCHEDULE_PHASES[k:end]...]
end

# `@schedule`'s list as names, each once
function _schedule_names(listed)
    seen = Symbol[]
    _schedule_repeat(listed)
    for n in _schedule_flat(listed)
        n isa Symbol || throw(ArgumentError("@schedule lists phase names; got `$n`"))
        n in seen && throw(ArgumentError("@schedule: phase `$n` is listed twice"))
        push!(seen, n)
    end
    return seen
end

# ---------------------------------------------------------------------------------------
# Cell references (D-066, D-075, D-231)

"""
    CellRef

The type of a reference cell variable: `@variables partner(cell)::CellRef` declares a cell
variable holding the slot of another cell (0, the default, is no reference: the medium). A
reference compares with `==` against `id`, another reference or 0, and dereferences as
`x[partner]` (a cell variable), `kind[partner]`, `volume[partner]`, `birth[partner]`,
`alive(partner)`, in chains (`partner[partner[old]]`). A dead referent (volume 0) and the
reference 0 read as the medium: kind 0, volume 0, `birth` 0, `alive` false, every cell
variable at its declared default. Daughters copy references; at an event MCS, before any
slot is reused, every reference to a dead cell is reset to 0.
"""
struct CellRef end

"""`cell_alive(r)`: whether the referent `r` is alive (`volume[r] > 0`; false for 0)."""
cell_alive(r) = throw(ArgumentError("`alive` is symbolic-only"))
Symbolics.@register_symbolic cell_alive(r)::Bool
"""`cluster_sibling(cl, k)`: the alive member of kind `k` of cluster `cl`, or 0."""
cluster_sibling(cl, k) = throw(ArgumentError("`sibling` is symbolic-only"))
Symbolics.@register_symbolic cluster_sibling(cl, k)
"""`as_ref(x)`: the cell id `x` read as a reference (`root(cluster)`)."""
as_ref(x) = throw(ArgumentError("`root` is symbolic-only"))
Symbolics.@register_symbolic as_ref(x)
"""
`outer_value(x)`: inside a population fold, `x` of the enclosing cell (`members(cluster)`).
"""
outer_value(x) = throw(ArgumentError("`members` is symbolic-only"))
Symbolics.@register_symbolic outer_value(x)

function _symarg(x)
    if x isa Num
        return x
    elseif x isa Real
        return Num(x)
    else
        return x
    end
end
function _ref_kind(who, k)
    if k isa Integer && !(k isa Bool) && k >= 1
        return k
    else
        throw(
            ArgumentError(
                "`$who`: the kind is a cell kind (a kind name of `@kinds`, not the medium \
                    or a kind class), got $(repr(k))"
            )
        )
    end
end

"""
    alive(ref)

Whether the cell `ref` refers to is alive (owns a site, `volume[ref] > 0`); `false` for the
reference 0. Read-only.
"""
alive(r) = Symbolics.wrap(cell_alive(_symarg(r)))
"""
    sibling(k), sibling(c, k)

The alive member of kind `k` of the current cell's compartment cluster (the cell itself when
it is of kind `k`), or 0 when the cluster has none; `sibling(c, k)` is the same for cell `c`
(e.g. inside `for c in cells(cytoplasm)`). A reference (cell scope: updates, rules,
`@observed`).
"""
sibling(k) = Symbolics.wrap(cluster_sibling(B.cluster, Num(_ref_kind("sibling", k))))
function sibling(c, k)
    return Symbolics.wrap(
        cluster_sibling(_index(B.cluster, c), Num(_ref_kind("sibling", k)))
    )
end
"""
    root(cluster)

The root of a compartment cluster (`cluster[c]`) as a reference; a lone cell is its own
root. A copy-killed root, which still names its cluster, reads as a dead referent.
"""
root(x) = Symbolics.wrap(as_ref(_symarg(x)))
"""
    members(cluster), members(cluster, k…)

The fold domain of the alive cells of a compartment cluster (of kinds `k…`), the cell itself
included: `sum(volume[m] for m in members(cluster))`, `count(true for m in members(cluster,
nucleus))`. The generator's variable is the member.
"""
struct MembersDomain
    cluster::Any
    kinds::Vector{Int}
end
members(cl, kinds::_KindArg...) = MembersDomain(cl, _flat_kinds(kinds))

"""
    neighbors(r; medium = false, max_neighbors)

The fold domain of the distinct alive cells that touch the cell that reference `r` names
over the contact neighborhood (#172), in increasing cell number. A reference of 0 or of a
dead cell gives no elements. The generator's variable is the neighbor, a reference: `x[n]`,
`kind[n]`, `common_surface_area(id, n)`. Bare names in the body keep naming the enclosing
cell, as in a fold over a neighborhood:
`sum(common_surface_area(id, n) * (u[n] - u) for n in neighbors(id))`.

By default the medium is not an element; `common_surface_area(r, 0)` is the interface with
the medium. With `medium = true` the medium is one more element, the reference 0, first and
only when the cell touches the medium: there `common_surface_area(id, n)` is the interface
with the medium, a cell variable `x[n]` reads 0 and `kind[n]` is the medium kind. So
`sum(common_surface_area(id, n) for n in neighbors(id; medium = true))` is the cell's
perimeter on an unweighted contact neighborhood.

`argmax(common_surface_area(id, n) for n in neighbors(id))` is the neighbor of longest
interface, or 0 when the cell has no neighbor; ties go to the lowest number. With
`medium = true` it may return 0 for the medium, when the interface with the medium is the
longest (or tied for it).

Over an empty set (a cell without neighbors, and without the medium when it is an element),
`sum` and `count` are 0, `mean` is 0, `minimum` is `typemax` (`Inf`), `maximum` is
`typemin` (`-Inf`), `any` is `false`, `all` is `true` and `argmax` is 0; `only` fails the
run unless exactly one element matches.

Porting notes: CompuCell3D's `NeighborTracker` lists the medium as a `None` entry, so a
loop with an `if neighbor:` guard is the default form, and a loop that counts the list
(`len`) or has a medium branch is `medium = true` (or `common_surface_area(id, 0)` for the
medium alone). Morpheus's `NeighborhoodReporter` includes the medium unless
`noflux-cell-medium` is set: its default is `medium = true`.

Between sweeps only: cell updates and cell equations, lifecycle conditions, `@remove`
destinations and values, `@transition` values, division planes, link rules and
`@observed`. Division state rules and `@create` values refuse them: they run in a
lifecycle round, which reads the table from before the round (the parent's row predates
the split, a new cell has no row). In a model with a `@remove … sites => ref` rule,
division planes and `@transition` values refuse them too: a destination that divides or
changes kind in the same MCS does so in a second round, after the join, when its row still
lists the removed cell. The neighbors come from a contact table rebuilt from σ when it is
read (as `integral(x)` is), so they are exact there.
`max_neighbors` (a positive integer; default 16 in 2D, 32 in 3D) is the number of neighbor
cells a cell may have (the medium element does not count); the largest value among a
model's reads applies. A cell with more fails the run with `ReturnCode.Failure` and a
warning that names `max_neighbors`.
"""
struct NeighborsDomain
    anchor::Any
    medium::Bool
    # 0: the lattice default
    max_neighbors::Int
end
function neighbors(
        r; medium::Bool = false, max_neighbors::Union{Integer, Nothing} = nothing
    )
    max_neighbors === nothing || max_neighbors > 0 || throw(
        ArgumentError(
            "`neighbors(…; max_neighbors = $max_neighbors)`: `max_neighbors` is a positive \
                integer"
        )
    )
    return NeighborsDomain(
        _unwrap(_symarg(r)), medium, max_neighbors === nothing ? 0 : Int(max_neighbors)
    )
end
"""
`neighbor_fold(n, anchor, body, cond)`: fold of `body` over the neighbors `n` of the cell
`anchor` names (`neighbors(anchor)`, #172).
"""
neighbor_fold(n, a, b, c) = throw(ArgumentError("`neighbors` is symbolic-only"))
Symbolics.@register_symbolic neighbor_fold(n, a, b, c)
"""`cell_contact(a, b)`: the contact measure of the cells two references name (#172)."""
cell_contact(a, b) = throw(ArgumentError(_GEOMETRY_DEFAULT("common_surface_area(a, b)")))
Symbolics.@register_symbolic cell_contact(a, b)
"""
    common_surface_area(a, b)

The shared interface of the cells that references `a` and `b` name: the sum of the
contact neighborhood's weights over the links `(s, s′)` with `s` in `a` and `s′` in `b`.
On an unweighted neighborhood it is the number of contact links. It is symmetric.
`common_surface_area(a, 0)` is `a`'s interface with the medium, and the value is 0 for
cells that do not touch, a dead referent, or `a == b`. It is read where `neighbors` is
(between sweeps, #172), from the same contact table: a cell keeps at most `max_neighbors`
neighbors (default 16 in 2D, 32 in 3D), and a cell with more fails the run.

In an `interfaces(k1, k2)` energy term, the bare `common_surface_area` (or
`common_surface_area(a, b)`) is the same quantity for the term's pair `a`, `b`, read from
the term's per-pair store (`max_neighbors` default 16; 2D only; an unweighted neighborhood).
Elsewhere in copy-time scopes (energies, drives, constraints, `@on_copy`, the
temperature) the name is refused (D-392). Between sweeps the bare name is refused: write
`common_surface_area(a, b)`.

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
function common_surface_area(a, b)
    Threads.atomic_add!(_FOLDS_BUILT, 1)
    return Symbolics.wrap(cell_contact(_symarg(a), _symarg(b)))
end
function common_surface_area(args...; kws...)
    throw(
        ArgumentError(
            "`common_surface_area` takes two cell references, \
                `common_surface_area(id, n)` (the medium is 0)"
        )
    )
end
"""A bare `common_surface_area` in a model body: in an `interfaces` term the `let` binds the
built-in, which passes through; elsewhere it is this function, refused (#172)."""
function _bare_csa(::typeof(common_surface_area))
    throw(
        ArgumentError(
            "a bare `common_surface_area` is the pair quantity of an `interfaces` term \
                only; between sweeps write `common_surface_area(a, b)` with two cell \
                references, such as `common_surface_area(id, n)` (the medium is 0)"
        )
    )
end
_bare_csa(x) = x

# `fold(body(n) for n in neighbors(r) if cond(n))`
function _neighbor_fold(fold, body, d::NeighborsDomain, cond; kws...)
    op = nameof(fold)
    op in _POPULATION_FOLDS ||
        throw(ArgumentError("`$op` over `neighbors` is not supported; use one \
            of $_POPULATION_FOLDS"))
    opts = _fold_options(op, kws)
    Threads.atomic_add!(_FOLDS_BUILT, 1)
    op in (:argmax, :only) && Threads.atomic_add!(_CHECKED_BUILT, 1)
    name = Symbol(:nb_, _next_number!())
    n = _tag(
        _sym(name), Entity(
            :bound_cell, :n, nothing,
            (; op, kinds = Int[], neighbors = d.max_neighbors, medium = d.medium, opts...)
        )
    )
    b = body(n)
    c = cond === nothing ? true : cond(n)
    _warn_unbound_neighbor_body(b, c, n, op)
    return _picked(neighbor_fold(n, d.anchor, b, c), n, b)
end

# A body that reads a bare cell quantity and never names the neighbor is the enclosing
# cell's value once per neighbor: almost always `x` written for `x[n]` (bare names do not
# name the element in a neighbors fold, unlike a fold over `cells(k)`)
function _warn_unbound_neighbor_body(b, c, n, op)
    nn = _unwrap(n)
    names(y) = (f = Ref(false); _walk(z -> (isequal(z, nn) && (f[] = true)), y); f[])
    (names(b) || names(c)) && return nothing
    bare = Any[
        (info(v).name for v in _bare_vars(b) if info(v).role === :cell)...,
        (k for k in _bare_builtins(b) if k in (:volume, :surface, :kind, :id))...,
    ]
    isempty(bare) && return nothing
    @warn string(
        "`", op, "(… for n in neighbors(…))`: the body reads `", first(bare),
        "` of the enclosing cell and never names the neighbor `n`; in a neighbors fold a ",
        "bare name is the enclosing cell's (write `x[n]` for the neighbor's value)"
    )
    return nothing
end
Base.argmax(f, d::NeighborsDomain) = _neighbor_fold(argmax, f, d, nothing)
Base.only(d::NeighborsDomain) = _neighbor_fold(only, identity, d, nothing)

# `argmax(f, cells(k))`, `only(cells(k))`: Julia's forms over a population, the element
const _Population = Union{CellDomain, SiteDomain, MembersDomain}
Base.argmax(f, d::_Population) = _population(argmax, f, d, nothing)
Base.argmax(f, ::typeof(cells)) = argmax(f, CellDomain(Int[]))
Base.only(d::_Population) = _population(only, identity, d, nothing)
Base.only(::typeof(cells)) = only(CellDomain(Int[]))

# ---------------------------------------------------------------------------------------
# Site conversion (R8 `@convert_sites`, D-233, D-075)

"""The kind a `@convert_sites` target allocates when the entity has no `to` (`Fresh(k)`)."""
struct FreshKind
    kind::Int
end
"""
    Fresh(k)

`to = sibling(k) | Fresh(k)` in a `@convert_sites` block: when the entity has no alive
`to`, the pass allocates a new cell of kind `k` for it on its first conversion (born on its
first site). `to = sibling(k)` alone means the same.
"""
Fresh(k) = FreshKind(_ref_kind("Fresh", k))
"""
A `@convert_sites` target: a reference and the kind of the cell allocated when it is absent.
"""
struct ConvertTarget
    ref::Any
    fresh::Int
end
Base.:|(r::Num, f::FreshKind) = ConvertTarget(_unwrap(r), f.kind)
Base.:|(r::SymbolicUtils.BasicSymbolic, f::FreshKind) = ConvertTarget(r, f.kind)

# The names a `@convert_sites` block binds: its `from` and `to` cells (references, read in
# the entity's scope) and `created` (in its writes: true for the conversion that allocated
# `to`)
const CONVERT_FROM = _tag(_sym(:from), Entity(:builtin, :from, 0, (; reference = true)))
const CONVERT_TO = _tag(_sym(:to), Entity(:builtin, :to, 0, (; reference = true)))
const CONVERT_CREATED = _tag(_sym(:created), Entity(:builtin, :created, false, (;)))

"""A `transfer(x, from => to; per_site)` of a `@convert_sites` block."""
struct ConvertTransfer
    var::Any
    from::Any
    to::Any
    per_site::Any
end
"""
    transfer(x, from => to; per_site)

In a `@convert_sites` block: once per entity and pass, with the pass's conversion count `n`
of the entity, `x[from] -= per_site * n` and `x[to] += per_site * n` (`x` a cell variable;
nothing when `n = 0`): Σ x over the two cells is conserved.

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
function transfer(x, pair::Pair; per_site)
    i = info(x)
    (i !== nothing && i.role === :cell && get(i.options, :reference, false) !== true) ||
        throw(
        ArgumentError(
            "transfer(x, from => to; per_site): `x` is a cell variable (a number), got `$x`"
        )
    )
    return ConvertTransfer(
        _unwrap(x), _unwrap(pair.first), _unwrap(pair.second),
        _unwrap(per_site)
    )
end
function transfer(args...; per_site = nothing)
    throw(
        ArgumentError(
            "`transfer` takes a cell variable, a pair `from => to` and `per_site = …`: " *
                "`transfer(x, from => to, per_site = 1.0)`"
        )
    )
end

"""
    @convert_sites name domain begin from = …; to = …; at = …; p = …; transfer(…); … end

One site conversion pass: a named phase of the MCS (`@schedule`; by default
right before `lifecycle`). For each entity of `domain` (`clusters(k…)`: one per cluster
whose root is of kind `k`; `cells(k…)`: one per alive cell of kind `k`), every site owned by
`from` for which the site condition `at` holds converts to `to` independently, iff
`u < clamp(p, 0, 1)` with `u` the counter-addressed draw at (mcs, site) of the stream
`"Potts.convert.<name>"`;
`p` and `at` read the state at the start of the pass. Defaults: `from` the entity's member
of the domain kind (`sibling(k)`), `at = true`, `p = 1`. `to = sibling(k)` (or
`… | Fresh(k)`) allocates a cell of kind `k` on the entity's first conversion when it has
none. In the writes, `created` is true for the conversion that allocated `to` and false
otherwise.

A compound write (`x[to] += e`, `m += e`) adds `e` once per converted site. The adds of one
pass are an exact fixed-point sum per target, so the result does not depend on the order
of the adds. Every `e` reads the state from before the writes: an `e`
may not read a variable the pass writes (refused at build). The writes are evaluated twice
(an exponent pass and a sum pass); `rand()` is a counter draw, the same in both.
"""
struct ConvertSpec
    name::Symbol
    domain::Union{CellDomain, ClusterDomain}
    from::Any                     # a reference in the entity's (cell) scope
    to::Any
    fresh::Int                    # the kind allocated for an entity without `to` (0: none)
    at::Any                       # the site condition
    p::Any                        # the probability (clamped to [0, 1])
    transfers::Vector{ConvertTransfer}
    # target (a model variable, or `x[ref]`) => increment per conversion
    writes::Vector{Pair{Any, Any}}
end

# `to = sibling(k)`: the kind of the implicit allocation (D-233 ruling 4), else 0
function _implicit_fresh(to)
    x = _unwrap(to)
    (x isa SymbolicUtils.BasicSymbolic && iscall(x) && operation(x) === cluster_sibling) ||
        return 0
    cl, k = arguments(x)
    isequal(_unwrap(cl), _unwrap(B.cluster)) || return 0
    k = _unwrap(k)
    SymbolicUtils.isconst(k) && (k = SymbolicUtils.unwrap_const(k))
    if k isa Integer
        return Int(k)
    elseif k isa Real && isinteger(k)
        return Int(k)
    else
        return 0
    end
end

"""
`@convert_sites` (the macro's call): the pass `name` over `domain` (see `ConvertSpec`).
"""
function convert_pass(
        name::Symbol, domain; from = nothing, to = nothing,
        at = true, p = 1, transfers = Any[], writes = Any[]
    )
    d = _domain(domain)
    d isa Union{CellDomain, ClusterDomain} ||
        throw(ArgumentError("@convert_sites $name: the domain is `clusters(kind…)` or \
            `cells(kind…)`, got `$domain`"))
    0 in d.kinds &&
        throw(ArgumentError("@convert_sites $name: the domain cannot include the medium \
            kind"))
    if from === nothing
        length(d.kinds) == 1 || throw(
            ArgumentError(
                "@convert_sites $name: give `from` (the default, the entity's member " *
                    "of the domain kind, needs a domain of one kind)"
            )
        )
        from = sibling(only(d.kinds))
    end
    to === nothing &&
        throw(ArgumentError("@convert_sites $name: give `to`, e.g. `to = sibling(k)`"))
    fresh = 0
    if to isa ConvertTarget
        fresh = to.fresh
        to = to.ref
    else
        fresh = _implicit_fresh(to)
    end
    for (what, r) in (("from", from), ("to", to))
        _is_ref(_unwrap(r)) || throw(
            ArgumentError(
                "@convert_sites $name: `$what` is a reference to a cell (`sibling(k)`, " *
                    "a `CellRef` variable, `root(cluster)`), got `$r`"
            )
        )
    end
    ts = ConvertTransfer[]
    for t in transfers
        t isa ConvertTransfer ||
            throw(ArgumentError("@convert_sites $name: `$t` is not `transfer(x, from => \
                to, per_site = …)`"))
        push!(ts, t)
    end
    ws = Pair{Any, Any}[]
    for w in writes
        w isa Pair ||
            throw(ArgumentError("@convert_sites $name: a write is `x[to] += …` or \
                `m += …`"))
        push!(ws, _unwrap(w.first) => _unwrap(w.second))
    end
    return ConvertSpec(
        name, d, _unwrap(from), _unwrap(to), fresh, _unwrap(at), _unwrap(p), ts, ws
    )
end

"""Names bound inside `@potts_model` bodies (the modeling vocabulary, not exported)."""
const DSL = (;
    cells, clusters, contacts = CONTACTS, sites = SITES, links, new_contact, connectivity,
    no_extinction = NO_EXTINCTION, Global, Local, ArcOrPair, Simple, connected,
    shell = SHELL,
    pieces = PIECES, distinct = DISTINCT,
    Volume, Surface, Adhesion, Chemotaxis, saturating, saturating_linear,
    HomophilicAdhesion, HeterophilicAdhesion, AdditiveAdhesion, Aspherity,
    AspherityConstraint = _old_aspherity_constraint,
    DirectedMotion, ExternalPotential, Haptotaxis, FreezeMotion,
    principal_axis = _no_principal_axis, major_axis = _major_axis, minor_axis = _minor_axis,
    RandomPlane = _random_plane, RandomSide = CorePotts.RandomSide,
    CanonicalSide = CorePotts.CanonicalSide, Halve, Split = _old_split, ExplicitEuler, RK4,
    Adaptive, Every,
    rand = _rand, randn = _randn, count = _Count(),
    centroid = _centroid, displacement = _displacement, integral = _integral,
    dot = _dot, norm = _norm, normalize = _normalize, geomean, log1p_geomean, mean, var,
    window_mean = _window_mean, lag = _lag,
    CellRef, alive, sibling, root, members, neighbors, common_surface_area, Fresh,
    created = CONVERT_CREATED, transfer,
    minimum_image = _minimum_image, separation = _separation, ismember,
    neighbor = _primed, angles = _angles, prev = _rel_prev, next = _rel_next,
    rank = _rel_rank, linked = _rel_linked, interfaces, axis_distance,
    interface_links = INTERFACE_LINKS,
)

# ---------------------------------------------------------------------------------------
# Parameters object

"""
    PottsParameters

The parameter object of a generated problem: an isbits wrapper of a `NamedTuple` of
scalars and kind tables in the model's scalar type. `p.λ` reads a parameter (generated code
does this); `remake(prob; p = [λ => 2.0])` changes values without changing the type, so
nothing recompiles. The second type parameter is `()` or `(names, fp)`: the computed
parameters (a default that is an expression of other parameters) and a fingerprint of their
names and defaults. SciMLStructures leaves the computed parameters out of its portions and
`SciMLStructures.replace` re-derives them through the derivation registered for this exact
type when a problem of the model is built in the process.
"""
struct PottsParameters{NT <: NamedTuple, D}
    values::NT
    PottsParameters{NT, D}(values::NT) where {NT <: NamedTuple, D} = new{NT, D}(values)
end
function PottsParameters(
        values::NamedTuple, tag::Union{
            Tuple{}, Tuple{Tuple{Vararg{Symbol}}, UInt64},
            Tuple{Tuple{Vararg{Symbol}}, UInt64, Tuple{Tuple{Vararg{Symbol}}, Tuple}},
        } = ()
    )
    return PottsParameters{typeof(values), tag}(values)
end
_computed(::PottsParameters{NT, D}) where {NT, D} = D === () ? () : D[1]
# the MTK metadata in the type, only when a parameter has some: the names declared
# `tunable = false`, and `(name, lo, hi)` of each declared `bounds`
_nontunable(::PottsParameters{NT, D}) where {NT, D} = length(D) == 3 ? D[3][1] : ()
_declared_bounds(::PottsParameters{NT, D}) where {NT, D} = length(D) == 3 ? D[3][2] : ()
"""`p`'s parameter object with the values `nt` (the same computed parameters)."""
function _with_values(::PottsParameters{NT, D}, nt::NamedTuple) where {NT, D}
    return PottsParameters{typeof(nt), D}(nt)
end
@inline Base.getproperty(p::PottsParameters, s::Symbol) = getfield(getfield(p, :values), s)
Base.propertynames(p::PottsParameters) = propertynames(getfield(p, :values))
Base.getindex(p::PottsParameters, s::Symbol) = getfield(getfield(p, :values), s)
Base.NamedTuple(p::PottsParameters) = getfield(p, :values)
function CorePotts.set_parameter(p::PottsParameters, v, i::Symbol)
    return _with_values(p, CorePotts.set_parameter(NamedTuple(p), v, i))
end
Base.:(==)(a::PottsParameters, b::PottsParameters) = NamedTuple(a) == NamedTuple(b)
Base.isequal(a::PottsParameters, b::PottsParameters) = isequal(NamedTuple(a), NamedTuple(b))
Base.hash(p::PottsParameters, h::UInt) = hash(NamedTuple(p), hash(:PottsParameters, h))
Base.show(io::IO, p::PottsParameters) = print(io, "PottsParameters", NamedTuple(p))

# SciMLStructures (P5 C7a-11): `Tunable` is the floating-point scalar parameters in
# declaration order; `Constants` the kind tables (each flattened, column-major) and any
# integer or Bool scalars; computed parameters (D-112) are in neither, and `replace`
# re-derives the ones that read a replaced value. `PottsParameters` is immutable: `replace`
# returns a new object of the same type. Values convert to each entry's own type and are
# never promoted: a Dual is an `ArgumentError` (the object holds plain numbers in the
# problem's scalar type), and so is a value an integer entry cannot hold exactly; a wider
# float (a BigFloat into a Float64 entry) rounds to the entry's type. `remake(prob; p =
# obj)` takes the object as given (D-115).
SciMLStructures.isscimlstructure(::PottsParameters) = true
SciMLStructures.ismutablescimlstructure(::PottsParameters) = false
SciMLStructures.hasportion(::SciMLStructures.Tunable, ::PottsParameters) = true
SciMLStructures.hasportion(::SciMLStructures.Constants, ::PottsParameters) = true
SciMLStructures.hasportion(::SciMLStructures.AbstractPortion, ::PottsParameters) = false

function _portion_keys(::SciMLStructures.Tunable, p)
    nt = NamedTuple(p)
    return Tuple(
        k
            for k in keys(nt)
            if nt[k] isa AbstractFloat && !(k in _computed(p)) && !(k in _nontunable(p))
    )
end
function _portion_keys(::SciMLStructures.Constants, p)
    nt = NamedTuple(p)
    return Tuple(
        k
            for k in keys(nt)
            if (
                nt[k] isa StaticArrays.StaticArray ||
                (nt[k] isa Number && !(nt[k] isa AbstractFloat)) ||
                (nt[k] isa AbstractFloat && k in _nontunable(p))
            ) && !(k in _computed(p))
    )
end
_flat(x::Number) = (x,)
_flat(x) = Tuple(x)

# an absent portion (Caches, Discrete, Initials, Input): SciMLStructures' `(nothing,
# nothing, nothing)`
function SciMLStructures.canonicalize(::SciMLStructures.AbstractPortion, ::PottsParameters)
    return (nothing, nothing, nothing)
end
function SciMLStructures.canonicalize(
        portion::Union{SciMLStructures.Tunable, SciMLStructures.Constants},
        p::PottsParameters
    )
    nt = NamedTuple(p)
    vals = collect(Iterators.flatten(_flat(nt[k]) for k in _portion_keys(portion, p)))
    T = isempty(vals) ? Float64 : mapreduce(typeof, promote_type, vals)
    buf = T[x for x in vals]
    repack(v) = SciMLStructures.replace(portion, p, v)
    return buf, repack, false
end

# a plain number, as a problem's parameter object holds (not a ForwardDiff `Dual` or a
# symbolic `Num`, which are `Real`s too)
_plain_number(v) = false
_plain_number(::AbstractFloat) = true
_plain_number(::Integer) = true
_plain_number(::Rational) = true
_plain_number(::AbstractIrrational) = true

function _cpm_value(::Type{T}, v, k::Symbol) where {T}
    _plain_number(v) || throw(
        ArgumentError(
            "SciMLStructures.replace: parameter `$k` = $v (a $(typeof(v))) is not a " *
                "plain number: a problem's parameter object holds plain numbers in its " *
                "scalar type (no Duals); differentiating through a Potts problem is not \
                    supported in this version"
        )
    )
    try
        return T(v)
    catch e
        e isa InexactError || rethrow()
        throw(ArgumentError("SciMLStructures.replace: parameter `$k` is a $T; $v does not \
            convert to it"))
    end
end
_rebuild(old::Number, k, it) = _cpm_value(typeof(old), popfirst!(it), k)
function _rebuild(old::A, k, it) where {A <: StaticArrays.StaticArray}
    return A(ntuple(_ -> _cpm_value(eltype(A), popfirst!(it), k), length(old)))
end

function SciMLStructures.replace(
        portion::Union{SciMLStructures.Tunable, SciMLStructures.Constants},
        p::PottsParameters,
        v::AbstractVector
    )
    nt = NamedTuple(p)
    ks = _portion_keys(portion, p)
    n = sum((length(_flat(nt[k])) for k in ks); init = 0)
    length(v) == n ||
        throw(ArgumentError("SciMLStructures.replace: $(nameof(typeof(portion))) has $n \
            values; got $(length(v))"))
    it = collect(Any, v)
    vals = map(k -> k in ks ? _rebuild(nt[k], k, it) : nt[k], keys(nt))
    q = _with_values(p, NamedTuple{keys(nt)}(Tuple(vals)))
    for (k, lo, hi) in _declared_bounds(p)            # a declared bound holds here too
        k in ks &&
            _check_bounds(
            Entity(:param, k, nothing, (; bounds = (lo, hi))),
            NamedTuple(q)[k]
        )
    end
    isempty(_computed(p)) && return q
    f = lock(() -> get(_DERIVATIONS, typeof(p), nothing), _DERIVATIONS_LOCK)
    f === nothing && throw(
        ArgumentError(
            "SciMLStructures.replace: the computed parameters $(_computed(p)) are " *
                "re-derived by their model; build the problem in this process (each " *
                "worker) first, or set the values with `remake(prob; p = [name => value])`"
        )
    )
    return f.derive(p, q)
end

# the derivation of computed parameters (D-112) per exact parameter-object type (its `D`
# holds a fingerprint of the computed parameters' names and defaults): `(derive, defaults)`
# with `derive(old, new)` the object `new` with the computed parameters that read a changed
# value re-derived, and `defaults` the raw `(name, default)` list of the computed
# parameters, compared exactly at registration (the collision guard)
const _DERIVATIONS = Dict{Any, Any}()
const _DERIVATIONS_LOCK = ReentrantLock()
