# Lowering: symbolic expressions → Julia `Expr` reading the CorePotts state.
#
# Generated functions see `st` (CPMState), `p` (parameters NamedTuple), `ctx` (lattice and
# relations) and, per function kind, `prop` or an index. A `LowerEnv` says which built-in
# names are bound in the current mode and to what code; everything else follows the role
# recorded in each symbol's metadata.

const CP = CorePotts

const _FLOAT_OPS = (
    sqrt, cbrt, exp, exp2, exp10, expm1, log, log2, log10, log1p, sin, cos, tan,
    sinh, cosh, tanh, asin, acos, atan, (/), inv, hypot,
)

struct LowerEnv
    T::Type                          # scalar type of the generated code
    mode::Symbol                     # :cell, :site, :contact, :proposal
    bind::Dict{Symbol, Any}          # built-in name (or :__site/:__cell) → code
    relname::Dict{Any, Symbol}       # gather relation spec → ctx field
    # sort keys of the operand code lowered so far (`_code_key`)
    keys::IdDict{Any, String}
end
LowerEnv(T, mode, bind, relname) = LowerEnv(T, mode, bind, relname, IdDict{Any, String}())

const _MODE_NAMES = Dict(
    :cell => "a cell term (`cells(…) => …`)", :site => "a site term or site update",
    :contact => "a contact term (`contacts => …`)",
    :model => "a model-scope expression (model update, observed)",
    :edge => "a link term or link rule (`links(rel) => …`, `@link`)",
    :angle => "an angle term (`angles(rel) => …`)",
    :interface => "an interfaces term (`interfaces(k1, k2) => …`)",
    :edge_update => "a link update (`@before_mcs`/`@after_mcs` writing a link variable)",
    :proposal => "a copy-scoped expression (drive, constraint, on-copy update, temperature)"
)

_unwrap(x) = Symbolics.unwrap(x)

# ---------------------------------------------------------------------------------------
# Canonical order (D-107). Symbolics stores a sum or product as a dictionary and hands its
# operands out in the order of their hashes, which involve function identities (a
# PottsDynamics-registered operator's hash changes with each package build). Everything that
# reaches generated code is therefore put in an order read from the model alone: `lower`
# emits the operands of a commutative `+`/`*` sorted by their code (`_code_key`), and the
# names and slots numbered while compiling (hoisted folds, gather relations,
# integrals) follow `_symkey`, a printed form of a symbolic expression with commutative
# operands sorted. Neither key involves a hash.

"""Generated code `ex` as an S-expression string without line numbers (the sort key of
operands; cheaper than printing Julia syntax, and equal keys mean equal code). `memo` holds
the keys of sub-expressions already keyed (operands of inner sums and products), which are
copied rather than printed again: keying nested sums costs their size, not size × depth."""
function _code_key(ex, memo = nothing)
    ex isa Expr || return sprint(show, ex)
    memo !== nothing && haskey(memo, ex) && return memo[ex]
    io = IOBuffer()
    _code_key!(io, ex, memo)
    k = String(take!(io))
    memo === nothing || (memo[ex] = k)
    return k
end
function _code_key!(io, ex, memo)
    ex isa Expr || return show(io, ex)
    if memo !== nothing
        k = get(memo, ex, nothing)
        k === nothing || return print(io, k)
    end
    print(io, '(', ex.head)
    for a in ex.args
        a isa LineNumberNode && continue
        print(io, ' ')
        _code_key!(io, a, memo)
    end
    print(io, ')')
    return nothing
end

"""
Canonical printed form of symbolic `x`: commutative operands sorted, no hashes. A fold's
bound variable prints by its role and options, so equal folds over different variables print
alike; the sorted names of those variables (`c_3`, numbered in source order when the model
is built) follow as a tie-break, so textually equal but distinct folds keep distinct keys
in an order that does not depend on the walk.
"""
function _symkey(x)
    names = String[]
    k = _symkey!(names, x)
    return isempty(names) ? k : string(k, "|", join(sort!(names), ","))
end
function _symkey!(names, x)
    x = _unwrap(x)
    x isa SymbolicUtils.BasicSymbolic || return _symkey_value(x)
    SymbolicUtils.isconst(x) && return _symkey_value(SymbolicUtils.unwrap_const(x))
    i = info(x)
    if i !== nothing
        i.role in (:bound, :bound_cell, :bound_site) || return string(i.role, ":", i.name)
        push!(names, string(nameof(x)))
        return string(
            i.role, ":", i.name,
            _canonical_checked(
                () -> "the bound variable `$(i.name)` (its neighborhood or options)",
                i.options
            )
        )
    end
    issym(x) && return string("sym:", nameof(x))
    op = operation(x)
    ks = map(a -> _symkey!(names, a), arguments(x))
    (SymbolicUtils.isadd(x) || SymbolicUtils.ismul(x)) && sort!(ks)
    return string(_symop_key(op), "(", join(ks, ","), ")")
end
_symop_key(op::F) where {F <: Function} =
    string(nameof(parentmodule(op)), ".", nameof(op))
_symop_key(op) = _canonical_checked(() -> "the operation `$(_key_string(op))`", op)
# a constant in an expression, printed canonically (an `ArgumentError` naming it if too
# deep, D-130)
_symkey_value(v) = _canonical_checked(() -> "the symbolic constant `$(_key_string(v))`", v)

"""64-bit FNV-1a of a string: a content hash fixed by its definition (names, not order)."""
function _fnv64(s::AbstractString)
    h = 0xcbf29ce484222325
    for b in codeunits(s)
        h = (h ⊻ b) * 0x00000100000001b3
    end
    return h
end

"""Julia code for the value of symbolic `x` in `env`."""
function lower(x, env::LowerEnv)
    x = _unwrap(x)
    x isa SymbolicUtils.BasicSymbolic || return _literal(x, env)
    SymbolicUtils.isconst(x) && return _literal(SymbolicUtils.unwrap_const(x), env)
    i = info(x)
    if i !== nothing && !(i.role in (:bound, :bound_cell, :bound_site))
        return _lower_named(x, i, env)
    end
    if issym(x)
        i === nothing &&
            throw(PottsCompileError("unknown symbol `$x` in $(_MODE_NAMES[env.mode]); \
                declare it in @parameters or @variables"))
        return Symbol(nameof(x))                    # a gather's bound site
    end
    op = operation(x)
    args = arguments(x)
    op === value_at && return _lower_at(args, env)
    op === ismember &&
        return lower(
        _ismember_or(Symbolics.wrap(args[1]), SymbolicUtils.unwrap_const(args[2])), env
    )
    op === gather && return _lower_gather(args, env)
    op === _connected && return _lower_connected(args, env)
    op === population && return _lower_population(args, env)
    op === neighbor_fold && return _lower_neighbor_fold(args, env)
    op === cell_contact && return _lower_cell_contact(args, env)
    op === laplacian && throw(
        PottsCompileError(
            "`laplacian` is a field operator: the field compiler lowers it in a field's " *
                "PDESystem (`@fields`, `PottsDynamics.couple`); it is not available \
                    in $(_MODE_NAMES[env.mode])"
        )
    )
    # cell references (R6, D-066 item 5): liveness, sources, the enclosing cell of a fold
    op === cell_alive && return :(
        PottsDynamics._alive_slot(
            $(_ref_ctx()), $(_refst(env)).cell.volume, $(lower(args[1], env))
        )
    )
    if op === cluster_sibling
        cl, k = lower(args[1], env), lower(args[2], env)
        ctr = _ref_counter(_SIBLING_LABEL)
        ctr === nothing && return :(PottsDynamics._sibling(st.cell, $cl, Int32($k)))
        return :(
            PottsDynamics._sibling_counted(
                st.cell, $cl, Int32($k), $(ctr[1]), $(ctr[2])
            )
        )
    end
    op === as_ref && return :(PottsDynamics._as_slot($(lower(args[1], env))))
    op isa RelationshipQuery && return _lower_relationship_query(op, args, env)
    if op === outer_value
        haskey(env.bind, :__outer) ||
            throw(PottsCompileError("`members(…)` is a fold domain: write `sum(… for m in \
                members(cluster))`"))
        return lower(args[1], env.bind[:__outer])
    end
    if op === axis_distance
        # the distance of the pair's mean contact point from the long axis of `a` or `b`
        # (`_check_interface_term` checks the arguments): an entry of the geometry `g` of
        # CorePotts `interface_at`
        haskey(env.bind, :__interface) || throw(
            PottsCompileError(
                "`axis_distance` is only available in interfaces terms \
                    (`interfaces(k1, k2) => …`), not in $(_MODE_NAMES[env.mode])"
            )
        )
        c = lower(args[1], env)
        g = env.bind[:__interface]
        c === env.bind[:__pair][1] && return :($g[2])
        c === env.bind[:__pair][2] && return :($g[3])
        throw(PottsCompileError("`axis_distance` takes `a` or `b`, got `$(args[1])`"))
    end
    if op === cell_centroid
        haskey(env.bind, :__cell) ||
            throw(PottsCompileError("`centroid(k)` needs a cell: use it in cell updates, \
                division conditions or observed quantities"))
        k = Int(SymbolicUtils.unwrap_const(_unwrap(args[1])))
        return :(
            PottsDynamics._centroid_axis(
                $(env.T), st.cell, ctx.lattice, $(env.bind[:__cell]), $k
            )
        )
    end
    if op === copy_displacement
        env.mode === :proposal ||
            throw(PottsCompileError("`displacement(c, k)` is only available in drives and \
                on-copy updates"))
        k = Int(SymbolicUtils.unwrap_const(_unwrap(args[2])))
        return :(
            PottsDynamics._displacement_axis(
                $(env.T), st.cell, ctx.lattice, prop, $(lower(args[1], env)), $k
            )
        )
    end
    if op === cell_integral
        haskey(env.bind, :__cell) ||
            throw(PottsCompileError("`integral(x)` is per cell: use it in cell updates, \
                division conditions or observed quantities"))
        col = _integral_name(args[1])
        return :($(_cellread(env))(st.cell.$col, $(env.bind[:__cell])))
    end
    # the E7 geometry helpers (D-243)
    if op === cluster_integral_sum
        haskey(env.bind, :__cell) || throw(
            PottsCompileError(
                "`integral(x; over = cluster)` is per cell (the sum over the cell's " *
                    "cluster): use it in cell updates, division conditions or observed \
                        quantities, not in $(_MODE_NAMES[env.mode])"
            )
        )
        y = _unwrap(args[1])
        return :(
            PottsDynamics._over_cluster(
                st.cell, st.cell.$(_integral_name(arguments(y)[1])),
                $(env.bind[:__cell])
            )
        )
    end
    if op === ref_centroid || op === ref_separation
        name = op === ref_centroid ? "centroid(c, k)" : "separation(a, b)"
        # between sweeps (cell, model and site scope: updates, field equations,
        # `@convert_sites` decisions, @observed) and in drives, which read the centroids
        # before the copy (D-330); energies are refused before lowering
        # (`_check_energy_geometry`), and constraints, on-copy updates and the temperature
        # in `mtkcompile` (`_check_copy_geometry`)
        env.mode in (:cell, :model, :site, :proposal) || throw(
            PottsCompileError(
                "`$name` reads cell centroids, which a copy changes: it is available " *
                    "between sweeps (cell and site updates, field equations, division \
                        conditions and rules, @convert_sites, \
                        @observed) and in drives, not in $(_MODE_NAMES[env.mode])"
            )
        )
        k = _literal_axis(op === ref_centroid ? "centroid" : "separation", args[end])
        op === ref_centroid &&
            return :(
            PottsDynamics._ref_centroid_axis(
                $(env.T), st.cell, ctx, $(lower(args[1], env)), $k
            )
        )
        return :(
            PottsDynamics._separation_axis(
                $(env.T), st.cell, ctx,
                $(lower(args[1], env)), $(lower(args[2], env)), $k
            )
        )
    end
    if op === axis_minimum_image
        k = _literal_axis("minimum_image", args[2])
        _PIECES_HEX[] && throw(PottsCompileError(_HEX_MINIMUM_IMAGE))
        return :(
            PottsDynamics._minimum_image_axis(
                $(env.T), ctx.lattice, $(lower(args[1], env)), $k
            )
        )
    end
    if _is_history_op(op)
        mcs = _history_clock(env)
        names = _history_operand(args[1])
        k = Int(SymbolicUtils.unwrap_const(_unwrap(args[2])))
        x = lower(args[1], _history_env(env))
        op === history_lag && return _retarget_history(x, mcs, k, names)
        # `window_mean(x, 1)`: no lags (the operand and context checks above still run)
        k == 0 && return :(zero($x))
        # the sum of the lags 1:k, in the operand's own number type promoted by `+` (a Dual
        # stays a Dual; a `Bool` sums in `Int`)
        acc, j = gensym(:window), gensym(:lag)
        return quote
            $acc = PottsDynamics._window_start($(_retarget_history(x, mcs, 1, names)))
            for $j in 2:$k
                $acc += $(_retarget_history(x, mcs, j, names))
            end
            $acc
        end
    end
    if op === random_uniform
        haskey(env.bind, :__draw) ||
            throw(PottsCompileError("`rand()` is only available in updates, equations, \
                division conditions and rules (not in $(_MODE_NAMES[env.mode]))"))
        key, mcs, entity = env.bind[:__draw]
        n = SymbolicUtils.unwrap_const(_unwrap(args[1]))
        if n < 0
            # a draw of a cell variable's default (`_init_draws_begin`, D-397): the
            # variable's `Potts.init.<name>` stream, the default's own draw index
            haskey(env.bind, :__init_stream) ||
                throw(PottsCompileError("a variable's default that draws `rand()` is \
                    drawn once per cell when the state is built; it cannot be read in \
                    $(_MODE_NAMES[env.mode])"))
            s = env.bind[:__init_stream]
            return :(
                CorePotts.uniform(
                    $(env.T), CorePotts.draw($key, $mcs, $entity, $s, $(-n - 1))[1]
                )
            )
        end
        # The prefix `Potts.` of the stream names (`Potts.draw.`, `Potts.init.`,
        # `Potts.convert.`) is hashed into every draw: it stays as it is although the
        # package is now PottsDynamics (D-411), or each trajectory and record changes.
        stream = CorePotts.stream_id("Potts.draw.$n")
        return :(
            CorePotts.uniform($(env.T), CorePotts.draw($key, $mcs, $entity, $stream)[1])
        )
    end
    (op === random_normal || op === random_normal_above) &&
        return _lower_normal(op, args, env)
    op isa ModelingToolkitBase.Pre && return lower(args[1], env)     # previous value
    # `_nonzero(value_at(_nonzero(v), j))` (`grn.A[j]` of a Bool node): the read is already
    # a Bool
    op === _nonzero && _is_bool_node_read(args[1]) && return lower(args[1], env)
    op === ifelse &&
        return :($(lower(args[1], env)) ? $(lower(args[2], env)) : $(lower(args[3], env)))
    if op === (^) && SymbolicUtils.isconst(_unwrap(args[2]))
        e = SymbolicUtils.unwrap_const(_unwrap(args[2]))
        if e isa Integer || (e isa Real && isinteger(e))
            # products (`LatticeFields.Compile.powi`), not `^`: Base's `Float32 ^ Int` and
            # ROCm's `pow` compute in Float64; a negative power of an integer is in the
            # model's float type
            x = lower(args[1], env)
            e < 0 && (x = :(PottsDynamics._tofloat($(env.T), $x)))
            return :(PottsDynamics.LatticeFields.Compile.powi($x, $(Int(e))))
        end
    end
    # float-valued functions compute in the model's scalar type (no Float64 from Int args)
    if op in _FLOAT_OPS || op === (^)
        return Expr(
            :call, op,
            map(a -> :(PottsDynamics._tofloat($(env.T), $(lower(a, env)))), args)...
        )
    end
    # `+`/`*` as left-associated binary calls: varargs calls above 32 arguments allocate
    # (bitwise the same result: n-ary `+` is itself a left fold), D-014; a scalar sum or
    # product folds its operands in canonical order (D-107)
    if (SymbolicUtils.isadd(x) || SymbolicUtils.ismul(x)) && length(args) >= 2
        codes = map(a -> lower(a, env), args)
        return foldl(
            (a, b) -> Expr(:call, op, a, b),
            codes[sortperm(map(c -> _code_key(c, env.keys), codes))]
        )
    end
    if (op === (+) || op === (*)) && length(args) > 2
        return foldl((a, b) -> Expr(:call, op, a, b), map(a -> lower(a, env), args))
    end
    return Expr(:call, op, map(a -> lower(a, env), args)...)
end

function _literal(v, env)
    v isa Bool && return v
    v isa Integer && return v
    v isa Real && return env.T(v)
    v isa Tuple && return Expr(:tuple, map(x -> _literal(x, env), v)...)
    throw(PottsCompileError("cannot lower constant $v"))
end

# The read of site variable `i` at site `j`. A `Coarse(k)` field holds one value per node
# of its grid: the site reads the node whose block holds it
function _site_read(i::Entity, j)
    L = get(i.options, :lattice_level, nothing)
    return if L === nothing
        # bounds: j is a site index ≤ nsites (compile accepts only site-valued indices)
        :(@inbounds st.site.$(i.name)[$j])
    else
        :(
            @inbounds st.site.$(i.name)[
                PottsDynamics._coarse_site($j, size(st.ownership), $(trailing_zeros(L.k))),
            ]
        )
    end
end
"""
    _coarse_site(j, dims, s) -> Int

The linear index, on the grid coarsened by `2^s` per axis, of the node whose block holds the
site of linear index `j` of a lattice of size `dims` (an axis of size 1 is not coarsened).
"""
@inline function _coarse_site(j::Integer, dims::NTuple{N, Int}, s::Int) where {N}
    r, out, stride = Int(j) - 1, 0, 1
    for d in 1:N
        n = dims[d]
        c, r = r % n, r ÷ n
        n == 1 && continue
        out += (c >> s) * stride
        stride *= n >> s
    end
    return out + 1
end

function _lower_named(x, i::Entity, env::LowerEnv)
    r = i.role
    r === :param && return :(p.$(i.name))
    r === :kindtable &&
        throw(PottsCompileError("kind table `$(i.name)` must be indexed by kinds, e.g. \
            `$(i.name)[kind, neighbor_kind]`"))
    if r === :builtin || r === :delta
        r === :builtin && i.name === :direction &&
            throw(PottsCompileError("`direction` is a vector: write its component \
                `direction[k]` (k = 1, …, N)"))
        r === :builtin && i.name === :position && env.mode === :proposal &&
            throw(PottsCompileError("`position` in $(_MODE_NAMES[env.mode]) needs a site: \
                write `position[target][k]` or `position[source][k]`"))
        key = r === :delta ? Symbol(:δ, i.name) : i.name
        # the pair of an `interfaces` term; the macro binds `common_surface_area` to this
        # built-in in copy-time scopes only (`_copy_scope`), so this is one of them
        r === :builtin && _interface_only(i.name, false) && !haskey(env.bind, key) &&
            throw(_interface_only_error(i.name, _MODE_NAMES[env.mode]))
        haskey(env.bind, key) ||
            throw(PottsCompileError("`$(i.name)` is not available \
                in $(_MODE_NAMES[env.mode])"))
        return env.bind[key]
    end
    if r === :site || r === :field
        haskey(env.bind, :__site) ||
            throw(PottsCompileError("site variable `$(i.name)` needs a site: write \
                `$(i.name)[target]` or `$(i.name)[source]`"))
        return _site_read(i, env.bind[:__site])
    elseif r === :cell
        haskey(env.bind, :__cell) ||
            throw(PottsCompileError("cell variable `$(i.name)` needs a cell: write \
                `$(i.name)[new]` or `$(i.name)[owner[target]]`"))
        return :($(_cellread(env))(st.cell.$(i.name), $(env.bind[:__cell])))
    elseif r === :model
        # bounds: every model column has one entry
        return :(@inbounds st.model.$(i.name)[1])
    elseif r === :link
        haskey(env.bind, :__edge) ||
            throw(PottsCompileError("link variable `$(i.name)` is only available in link \
                terms and link rules"))
        k, a = env.bind[:__edge]
        return :(@inbounds st.cell.$(Symbol(:link_, i.name))[$k, $a])
    elseif r === :contact_count          # a contact fold (D-150): its tracker column
        haskey(env.bind, :__cell) ||
            throw(PottsCompileError("`count(… for _ in contacts)` is per cell: use it in \
                cell updates, division conditions or observed quantities"))
        return :($(env.T)($(_cellread(env))(st.cell.$(i.name), $(env.bind[:__cell]))))
    end
    throw(PottsCompileError("cannot lower `$x` (role $r)"))
end

# The MCS clock of energies (D-399), set while their code is generated: ΔH and the total
# energy have no `mcs` argument, so a lag in an energy reads the state's clock, which the
# MCS boundary advances after the pushes (`_clock_phase`). Between two boundaries it is the
# phases' `mcs`.
const _ENERGY_CLOCK = Base.ScopedValues.ScopedValue{Bool}(false)
const _CLOCK = Symbol("#clock")
# An energy's lags read the local `ˍclock`, which `_bind_clock!` reads from the state once
const _CLOCK_LOCAL = :ˍclock
_clock_read() = _CLOCK_LOCAL
# `body`, an energy function's statements, with `ˍclock` read first if one of them reads it
function _bind_clock!(body)
    _mentions(Expr(:block, body...), _CLOCK_LOCAL) || return body
    # bounds: the clock has one entry
    clock = :(@inbounds $(Expr(:., :(st.history), QuoteNode(_CLOCK)))[1])
    return pushfirst!(body, :($_CLOCK_LOCAL = $clock))
end
_mentions(x, s::Symbol) = x === s || x isa Expr && any(a -> _mentions(a, s), x.args)
# Run `f()` with energy lags reading the state's clock
_with_energy_clock(f::F) where {F} = Base.ScopedValues.with(f, _ENERGY_CLOCK => true)

# The clock a lag reads in `env`: the state's in an energy, the phases' `mcs` elsewhere
function _history_clock(env::LowerEnv)
    env.mode === :proposal && throw(
        PottsCompileError(
            "`lag(x, k)` and `window_mean` are not available in \
                $(_MODE_NAMES[:proposal]): copy-step code reads no history ring; store the \
                lag in a variable updated @before_mcs and read that"
        )
    )
    _ENERGY_CLOCK[] && return _clock_read()
    haskey(env.bind, :mcs) && return env.bind[:mcs]
    throw(
        PottsCompileError(
            "`lag(x, k)` and `window_mean` need the MCS clock: use them in energies, \
                updates, equations, division conditions or link rules (not in \
                $(_MODE_NAMES[env.mode]))"
        )
    )
end

# The environment of a lag's operand: the stored values of the term's cells. A link or
# angle term's after side binds the after-copy values of the copy's two cells, and an
# interfaces term their descriptors (`__after_cell`, `__shape`); a lag reads its ring,
# which a copy does not change (D-399).
function _history_env(env::LowerEnv)
    (haskey(env.bind, :__after_cell) || haskey(env.bind, :__shape)) || return env
    bind = filter(((k, _),) -> k !== :__after_cell && k !== :__shape, env.bind)
    return LowerEnv(env.T, env.mode, bind, env.relname, env.keys)
end

"""
The reads in `ex` of the quantities `names` (their ring names, `_history_ring`) → reads of
their history ring `k` MCS back (`k` a literal or the name of a loop variable). A cell
quantity's read also carries its fill stamp and the generations (`_CellLagView`); a moment
descriptor reads the lagged `volume`, `m1` and `m2`.
"""
function _retarget_history(ex, mcs, k, names)
    ex isa Expr || return ex
    if ex.head === :. && ex.args[2] isa QuoteNode
        name = ex.args[2].value
        if ex.args[1] == :(st.cell)
            ring = _cell_ring(name, names)
            ring === nothing || return _cell_lag_view(ring, name, mcs, k)
        elseif (ex.args[1] == :(st.site) || ex.args[1] == :(st.model)) && name in names
            return :(
                PottsDynamics._LagView(
                    $(Expr(:., :(st.history), QuoteNode(name))), $mcs, $k
                )
            )
        end
    end
    # a moment descriptor `CorePotts.n(T, st.cell, lattice, c)`: of the lagged moments
    if ex.head === :call && length(ex.args) == 5 && ex.args[3] == :(st.cell) &&
            _is_shape_callee(ex.args[1]) && _history_ring(:m1, true) in names
        cell = :(
            (;
                volume = $(_cell_lag_view(_history_ring(:volume, true), :volume, mcs, k)),
                m1 = $(_cell_lag_view(_history_ring(:m1, true), :m1, mcs, k)),
                m2 = $(_cell_lag_view(_history_ring(:m2, true), :m2, mcs, k)),
            )
        )
        return Expr(
            :call, ex.args[1], ex.args[2], cell, ex.args[4],
            _retarget_history(ex.args[5], mcs, k, names)
        )
    end
    return Expr(ex.head, (_retarget_history(a, mcs, k, names) for a in ex.args)...)
end
# the ring of cell column `name` among `names`: a cell variable's own name, a built-in
# column's `#`-name; `nothing` when it is not lagged
function _cell_ring(name::Symbol, names)
    name in names && return name
    b = _history_ring(name, true)
    return b in names ? b : nothing
end
function _cell_lag_view(ring, name, mcs, k)
    h(n) = Expr(:., :(st.history), QuoteNode(n))
    return :(
        PottsDynamics._CellLagView(
            $(h(ring)), $(h(_history_filled(ring))), st.cell.generation, st.cell.$name,
            $mcs, $k
        )
    )
end
_is_shape_callee(f) = f isa Expr && f.head === :. && f.args[1] === :CorePotts &&
    f.args[2] isa QuoteNode && f.args[2].value in _SHAPE_NAMES

# A lag keeps the history of variables and of the cell quantities a copy changes (D-399).
# Its operand may read site, field, cell and model variables, `volume`, `surface` and the
# moment descriptors (each gets a ring; a descriptor reads the rings of `volume`, `m1` and
# `m2`), parameters, constants and the index of an enclosing fold, through arithmetic and
# Base functions. A read `x[i]` may index by the term's cells and sites (`owner`, `a`,
# `pivot`, `neighbor_site`, …). Any other read has no ring and is refused: other built-ins
# (`kind`, `mcs`, `euler`, `centroid(…)`, …), link variables, contact counts, references,
# `integral(…)`, folds over cells and random draws. Returns the ring names.
const _HISTORY_ROLES = (:site, :field, :model, :cell)
const _CONSTANT_ROLES = (:param, :kindtable, :bound, :bound_cell, :bound_site)
# the built-in cell columns a lag keeps, and the indices a lagged read may take
const _HISTORY_BUILTINS = (:volume, :surface)
const _HISTORY_INDICES = (:owner, :neighbor_owner, :a, :b, :pivot, :site, :neighbor_site)
# the operations defined here that only compute with their arguments and the lattice (`x[i]`
# reads; its index is checked as a leaf: a reference or a built-in is refused there)
function _pure_history_op(op)
    return op === _nonzero || op === _intdiv || op === _range_index || op === value_at ||
        op === axis_minimum_image || op === ismember || op isa ModelingToolkitBase.Pre
end
# how a refused operation is written in a model
function _history_op_text(op)
    op === cell_centroid && return "`centroid(…)`"
    (op === gather || op === population) && return "a fold over cells"
    (op === random_uniform || op === random_normal || op === random_normal_above) &&
        return "a random draw"
    return "`$(nameof(op))`"
end
function _history_refusal(what)
    return PottsCompileError("`lag(x, k)` and `window_mean` keep the history of site, \
        field, cell and model variables, `volume`, `surface` and the moment descriptors; \
            $what has none: store it in a variable updated @after_mcs and lag that")
end
# The ring of quantity `n`: a variable's own name; a built-in cell column (`builtin`) is
# named `#n`, so it never meets a variable's ring
_history_ring(n::Symbol, builtin::Bool = false) = builtin ? Symbol("#", n) : n
# the state column a ring keeps
_history_source(r::Symbol) = (s = string(r); startswith(s, "#") ? Symbol(s[2:end]) : r)
function _history_operand(x)
    names = Set{Symbol}()
    _history_walk!(names, _unwrap(x))
    return names
end
# whether `x[e]` reads `x` at the slot that the value `e` names (`_lower_slot`): not a
# reference, which `_lower_deref` reads
function _slot_indexed(x, e)
    i = info(_indexed_array(x))
    return i !== nothing && _derefable(i) && _sort(e) === :unknown && !_plain_index(e) &&
        !_is_ref(e)
end
# the array `x` of a read `x[e]`, without a `Pre` (`Pre(x[i])` arrives as
# `value_at(Pre(x), i)`) or the `_nonzero` of a discrete component's Bool node
function _indexed_array(x)
    x = _unwrap(x)
    while iscall(x) &&
            (operation(x) isa ModelingToolkitBase.Pre || operation(x) === _nonzero)
        x = _unwrap(arguments(x)[1])
    end
    return x
end
function _is_history_index(i)
    j = info(i)
    return j !== nothing && j.role === :builtin && j.name in _HISTORY_INDICES
end
function _history_walk!(names, y)
    y isa SymbolicUtils.BasicSymbolic || return
    i = info(y)
    if i !== nothing
        if i.role === :cell && get(i.options, :reference, false) === true
            throw(_history_refusal("the reference `$(i.name)`"))
        elseif i.role in _HISTORY_ROLES
            push!(names, i.name)
        elseif i.role === :builtin && i.name in _HISTORY_BUILTINS
            push!(names, _history_ring(i.name, true))
        elseif i.role === :builtin && i.name in _SHAPE_NAMES
            foreach(n -> push!(names, _history_ring(n, true)), (:volume, :m1, :m2))
        elseif !(i.role in _CONSTANT_ROLES)
            throw(_history_refusal("`$(i.name)`"))
        end
        return
    end
    if iscall(y)
        op = operation(y)
        args = arguments(y)
        if op === cell_integral || op === cluster_integral_sum
            throw(_history_refusal("`integral(…)`"))
        elseif op === value_at && length(args) == 2 && _is_history_index(args[2])
            # `x[owner]`, `volume[a]`: the index is the term's own cell or site
            return _history_walk!(names, _unwrap(args[1]))
        elseif op === value_at && length(args) == 2 && _slot_indexed(args...)
            # `volume[3]`: read at the slot a value names (`_lower_slot`), which a ring
            # cannot address
            throw(
                _history_refusal(
                    "`$(info(_indexed_array(args[1])).name)[$(args[2])]`, read at a cell \
                        that a value names rather than at one of the term's cells,"
                )
            )
        elseif !_pure_history_op(op) && op isa Function &&
                parentmodule(op) in (@__MODULE__, LatticePDE, CorePotts)
            throw(_history_refusal(_history_op_text(op)))
        end
        foreach(a -> _history_walk!(names, _unwrap(a)), args)
        return
    end
    SymbolicUtils.isconst(y) || throw(_history_refusal("`$y`"))
    return
end

"""
Read-only linear view of the ring-buffer slot holding a lag (`CorePotts.history_slot`).
"""
struct _LagView{R}
    ring::R
    offset::Int
end
@inline function _LagView(ring, mcs, k)
    depth = size(ring, ndims(ring))
    return _LagView(
        ring, (CorePotts.history_slot(depth, Int(mcs), k) - 1) *
            (length(ring) ÷ depth)
    )
end
Base.@propagate_inbounds Base.getindex(v::_LagView, i::Integer) = v.ring[i + v.offset]
Base.eltype(::Type{_LagView{R}}) where {R} = eltype(R)

"""
The lag of a cell quantity: its ring slot, except for a cell made since its ring was last
filled (its generation differs from the ring's fill stamp, `CorePotts.HistoryFill`), whose
lags read its current value. The fill runs right after each phase that makes cells, so
only a read inside that phase (`divide!`, an `@create` rule) sees a new cell's current
value; after it, the value at birth, until the first push (D-399).
"""
struct _CellLagView{R, S, G, C}
    ring::R
    stamp::S
    gen::G
    now::C
    offset::Int
end
@inline function _CellLagView(ring, stamp, gen, now, mcs, k)
    return _CellLagView(ring, stamp, gen, now, _LagView(ring, mcs, k).offset)
end
# a Potts cell column has one entry per cell slot, so `i` is the slot: the caller's bounds
# on `now` cover `stamp` and `gen` (same length, checked by `HistoryFill`) and the ring slot
Base.@propagate_inbounds function Base.getindex(v::_CellLagView, i::Integer)
    return v.stamp[i] == v.gen[i] ? v.ring[i + v.offset] : v.now[i]
end
# a moment column (`m1`, `m2`): row `d` of cell `c`; the caller's bounds on `now[d, c]`
# cover the ring slot's entry (the ring is `now` plus a depth axis) and `stamp[c]`, `gen[c]`
Base.@propagate_inbounds function Base.getindex(v::_CellLagView, d::Integer, c::Integer)
    return if v.stamp[c] == v.gen[c]
        v.ring[(c - 1) * size(v.now, 1) + d + v.offset]
    else
        v.now[d, c]
    end
end
Base.eltype(::Type{<:_CellLagView{R}}) where {R} = eltype(R)

# the first lag of a window sum, promoted as the sum's `+` promotes it
@inline _window_start(x) = x + zero(x)

"""Distinct site expressions `x` of `integral(x)` in the model's statements, as stored
(`_integral_operand`): those read by a statement other than `@observed`, and with
`observed = true` also those read only by `@observed`, after them."""
# Observed-only integrals have no cell column (D-120). The stored ones keep the order of the
# full gather, so models without observed-only integrals keep their layout and fingerprint.
_integrals(sys::PottsSystem; observed = false) = first(_integrals_folds(sys; observed))

# The stored operands and, per operand, the slots of its hoisted folds (`_integral_hoist`).
function _integrals_folds(sys::PottsSystem; observed = false)
    out = Any[]
    folds = Vector{Pair{Symbol, Any}}[]
    head = Any[
        (u.eq.rhs for u in _p(sys, :updates))..., (eq.rhs for eq in _p(sys, :equations))...,
        (d.when for d in _p(sys, :divisions))..., (
            r for d in _p(sys, :divisions)
                for (_, r) in d.rules if !(r isa Halve)
        )...,
        _event_rule_exprs(sys)..., (r.when for r in _p(sys, :link_rules))...,
    ]
    tail = Any[
        _p(sys, :sweep).temperature, (
            x for b in _p(sys, :discrete)
                for x in b.next
        )...,
    ]
    xs = Any[head..., (o.rhs for o in _p(sys, :observed))..., tail...]
    # operands read by a statement other than `@observed`
    stored = Any[]
    for x in Any[head..., tail...]
        _walk(x) do y
            iscall(y) && operation(y) === cell_integral || return
            a = first(_integral_hoist(arguments(y)[1]))
            any(z -> isequal(z, a), stored) || push!(stored, a)
        end
    end
    for x in xs
        new = Any[]
        newfolds = Vector{Pair{Symbol, Any}}[]
        _walk(x) do y
            iscall(y) && operation(y) === cell_integral || return
            a, fs = _integral_hoist(arguments(y)[1])
            any(z -> isequal(z, a), out) || any(z -> isequal(z, a), new) ||
                (push!(new, a); push!(newfolds, fs))
        end
        # canonical within a statement (D-107)
        perm = sortperm(map(_symkey, new))
        append!(out, new[perm])
        append!(folds, newfolds[perm])
    end
    keep = [any(z -> isequal(z, a), stored) for a in out]
    order = observed ? [findall(keep); findall(!, keep)] : findall(keep)
    return out[order], folds[order]
end

"""
Largest lag `k` of `lag(x, k)` (and `n - 1` of `window_mean(x, n)`) per site, cell or model
variable name in the model's statements.
"""
function _history_depths(sys::PottsSystem)
    return _history_depths(
        Any[
            (u.eq.rhs for u in _p(sys, :updates))...,
            (eq.rhs for eq in _p(sys, :equations))...,
            (d.when for d in _p(sys, :divisions))..., (
                r for d in _p(sys, :divisions)
                    for (_, r) in d.rules if !(r isa Halve)
            )...,
            _event_rule_exprs(sys)..., (r.when for r in _p(sys, :link_rules))..., (
                x for b in _p(sys, :discrete)
                    for x in b.next
            )...,
            (e.expr for e in _p(sys, :energies))...,
        ]
    )
end
# Whether an energy of `sys` reads a lag: then the state carries the MCS clock (D-399)
function _energy_lags(sys::PottsSystem)
    return any(_p(sys, :energies)) do e
        _has_op(e.expr, history_lag) || _has_op(e.expr, history_window)
    end
end
# the state part of the lagged quantity with ring `n` (`:site` for fields; a built-in
# column's ring is a cell ring)
function _history_scope(sys::PottsSystem, n::Symbol)
    startswith(string(n), "#") && return :cell
    for x in _p(sys, :variables)
        i = info(x)
        i.name === n && i.role in (:model, :cell) && return i.role
    end
    return :site
end
# the birth stamp of a cell quantity's ring `n` (`CorePotts.HistoryPush`), and its fill
# stamp (`CorePotts.HistoryFill`)
_history_births(n::Symbol) = Symbol("#born_", n)
_history_filled(n::Symbol) = Symbol("#filled_", n)

function _history_depths(xs::Vector{Any})
    depths = Dict{Symbol, Int}()
    for x in xs
        _walk(x) do y
            (iscall(y) && _is_history_op(operation(y))) || return
            k = Int(SymbolicUtils.unwrap_const(_unwrap(arguments(y)[2])))
            k >= 1 || return                     # `window_mean(x, 1)` reads no ring
            deeper(n) = (depths[n] = max(get(depths, n, 0), k))
            _walk(arguments(y)[1]) do z
                i = info(z)
                i === nothing && return
                if i.role in (:site, :field, :model, :cell)
                    deeper(i.name)
                elseif i.role === :builtin && i.name in _HISTORY_BUILTINS
                    deeper(_history_ring(i.name, true))
                elseif i.role === :builtin && i.name in _SHAPE_NAMES
                    foreach(n -> deeper(_history_ring(n, true)), (:volume, :m1, :m2))
                end
            end
        end
    end
    return depths
end

# the axis `k` of a geometry helper: a literal integer, and an axis of the lattice of the
# model being generated (`_check_geometry` refuses it when the model is built; this guards
# every context that check may not reach, so no kernel indexes past the lattice's axes)
function _literal_axis(name, x)
    k = _unwrap(x)
    k isa SymbolicUtils.BasicSymbolic && SymbolicUtils.isconst(k) &&
        (k = SymbolicUtils.unwrap_const(k))
    (k isa Real && !(k isa Bool) && isinteger(k)) ||
        throw(PottsCompileError("`$name`: the axis is a literal axis of the lattice (1, \
            2, …); got `$x`"))
    N = length(_LATTICE_DIMS[])
    N == 0 || 1 <= k <= N ||
        throw(PottsCompileError("`$name`: axis `$k` is not an axis of the $(N)D lattice \
            (a literal 1 to $N)"))
    return Int(k)
end
const _HEX_MINIMUM_IMAGE = "`minimum_image` wraps one lattice axis, which is not a " *
    "displacement on a hexagonal lattice (the nearest image may be a diagonal one); use \
        `separation(a, b)`"

"""Coordinate `k` of the centroid of referent `r` in `centroid(k)`'s convention (embedded,
periodic axes wrapped); 0 when `r` is 0, out of range or dead."""
@inline function _ref_centroid_axis(::Type{T}, cell, ctx, r, k) where {T}
    _alive_slot(ctx, cell.volume, r) || return zero(T)
    return CorePotts.centroid_position(T, cell, ctx.lattice, Int(r))[k]
end

"""Component `k` of the embedded minimum-image `centroid(a) − centroid(b)`; 0 unless both
referents are alive."""
@inline function _separation_axis(::Type{T}, cell, ctx, a, b, k) where {T}
    (_alive_slot(ctx, cell.volume, a) && _alive_slot(ctx, cell.volume, b)) ||
        return zero(T)
    return CorePotts.centroid_separation(T, cell, ctx.lattice, Int(a), Int(b))[k]
end

"""`d` on axis `k`: on a periodic axis of length L, `d − L round(d / L)` (the image nearest
0; a tie |d| = L/2 keeps `d`), on a closed axis `d`."""
@inline function _minimum_image_axis(::Type{T}, lat, d, k) where {T}
    x = _tofloat(T, d)
    lat.periodic[k] || return x
    L = T(lat.dims[k])
    return x - L * round(x / L)
end

"""Column `col` (an integral) summed over the alive members of cell `c`'s compartment
cluster (`c` alone in a model without clusters); 0 for the medium and a dead slot."""
# O(capacity) per cell, so O(capacity²) per refresh; member lists could replace the scan.
@inline function _over_cluster(cell, col, c)
    s = zero(eltype(col))
    _alive_slot(nothing, cell.volume, c) || return s  # (also checks 0 < c ≤ capacity)
    haskey(cell, :cluster) || return col[c]
    cl = cell.cluster[c]
    for m in eachindex(col)
        (cell.volume[m] > 0 && cell.cluster[m] == cl) && (s += col[m])
    end
    return s
end

"""Centroid of cell `c` along axis `k` (0 for the medium and empty slots)."""
@inline function _centroid_axis(::Type{T}, cell, lat, c, k) where {T}
    (c == 0 || cell.volume[c] == 0) && return zero(T)
    return CorePotts.centroid_position(T, cell, lat, Int(c))[k]
end

"""
Centroid displacement of cell `c` along axis `k` by copy `prop` (0 unless `c` is its old or
new cell).
"""
@inline function _displacement_axis(::Type{T}, cell, lat, prop, c, k) where {T}
    (c == 0 || (c != prop.new && c != prop.old)) && return zero(T)
    return CorePotts.embed(
        lat, CorePotts.centroid_shift(
            T, cell, lat, Int(c), prop.x, c == prop.new ? 1 : -1
        )
    )[k]
end

"""Integers (and `Bool`s) in the model's scalar type; other numbers (dual numbers of an
implicit solver's Jacobian, already-typed floats) unchanged."""
@inline _tofloat(::Type{T}, x::Integer) where {T} = T(x)
@inline _tofloat(::Type{T}, x) where {T} = x

"""
Cartesian position of site `i`: the embedded lattice coordinates times the lattice
spacing (on a square lattice with unit spacing, the coordinates themselves).
"""
@inline function _position(::Type{T}, ctx, i) where {T}
    e = CorePotts.embed(ctx.lattice, map(T, CorePotts.coordinates(ctx.lattice, i)))
    return haskey(ctx, :spacing) ? map((x, h) -> x * T(h), e, ctx.spacing) : e
end

"""
Source→target offset of a copy: the coordinate difference of `t` and `s`,
the minimum image along periodic axes (a plain difference along closed ones), embedded and
scaled as `_position`. A function of the two sites alone; the tie |d| = L/2 keeps `d`.
"""
@inline function _direction(::Type{T}, ctx, s, t) where {T}
    lat = ctx.lattice
    d = map(
        _min_image, CorePotts.coordinates(lat, t),
        CorePotts.coordinates(lat, s), lat.dims, lat.periodic
    )
    e = CorePotts.embed(lat, map(T, d))
    return haskey(ctx, :spacing) ? map((x, h) -> x * T(h), e, ctx.spacing) : e
end
@inline function _min_image(a::Int, b::Int, L::Int, periodic::Bool)
    v = a - b
    periodic || return v
    if 2v > L
        return v - L
    elseif 2v < -L
        return v + L
    else
        return v
    end
end

"""The number of completed MCS during a sweep (the sweep's `ctx.mcs`); 0 outside one
(the host hook)."""
@inline _copy_mcs(ctx) = haskey(ctx, :mcs) ? ctx.mcs : 0

# whether `x` is `value_at(position, s)`: the position of site `s` (indexed again by an
# axis)
function _is_site_position(x)
    (
        x isa SymbolicUtils.BasicSymbolic && iscall(x) && operation(x) === value_at &&
            length(arguments(x)) == 2
    ) || return false
    i = info(arguments(x)[1])
    return i !== nothing && i.role === :builtin && i.name === :position
end

# bounds: c ≠ 0 is a cell id from σ or a copy, ≤ capacity = length(a)
"""Value of a cell array at `c`, zero for the medium (`c == 0`)."""
@inline _cellval(a, c) = c == 0 ? zero(eltype(a)) : @inbounds a[c]
# bounds: c ≠ 0 is a cell id from σ or a copy, ≤ capacity
"""Kind of cell `c` (`0` for the medium)."""
@inline _cellkind(st, c) = c == 0 ? Int32(0) : Int32(@inbounds st.cell.kind[c])

"""
Value of a cell array at `c`, zero for the medium (`c == 0`), in a state with at least one
cell slot.

The read takes slot `max(c, 1)` and selects the medium's zero after it, without a branch on
`c` (`_cellval` branches before its load). In the contact loop without branches
(`_contact_pair`), this lets the loads of different neighbors be in flight at once. Code
lowered for a contact pair reads with this: it runs for a pair of two different owners
(`total_energy`) or within a copy, whose old and new owners differ (every sweep skips a
copy of an owner onto itself). Either way one of the owners is a cell id ≥ 1, so the
state has a slot.
"""
@inline function _slotval(a, c)
    # bounds: c is a cell id from σ or a copy, 0 ≤ c ≤ capacity = length(a), and
    # length(a) ≥ 1 (the caller), so slot max(c, 1) is in 1:length(a)
    v = @inbounds a[max(c, one(c))]
    return ifelse(c == zero(c), zero(v), v)
end
"""Kind of cell `c` (`0` for the medium), read as `_slotval` reads."""
@inline _slotkind(st, c) = Int32(_slotval(st.cell.kind, c))

# The reads of cell values and kinds in code lowered with `env`: without a branch in code
# for a contact pair (`_slotval`)
_cellread(env::LowerEnv) =
    env.mode === :contact ? :(PottsDynamics._slotval) : :(PottsDynamics._cellval)
_kindread(env::LowerEnv) =
    env.mode === :contact ? :(PottsDynamics._slotkind) : :(PottsDynamics._cellkind)

# ---------------------------------------------------------------------------------------
# Cell references (R6; D-066 item 5, D-231)

"""Whether `x` is a cell variable declared `::CellRef`."""
function _is_ref_var(x)
    (
        i = info(x);
        i !== nothing && i.role === :cell && get(i.options, :reference, false) === true
    )
end
# a stand-in for a reference's value (the on-copy value ΔH reads, `_oncopy_after`; a
# previous-value snapshot `x__pre`)
function _is_ref_standin(x)
    (
        i = info(x);
        i !== nothing && i.role !== :cell && get(i.options, :reference, false) === true
    )
end

"""
Whether the cell expression `x` is a reference, read as a referent when it indexes a cell
quantity: a `::CellRef` variable (bare, or read at a cell, as `partner[old]`, every hop of a
chain), `sibling(…)` or `root(…)`. Any other cell index (`old`, `owner[s]`, a fold's bound
cell) is read as it is.
"""
function _is_ref(x)
    x = _unwrap(x)
    x isa SymbolicUtils.BasicSymbolic || return false
    _is_ref_var(x) && return true
    _is_ref_standin(x) && return true
    iscall(x) || return false
    op = operation(x)
    (op === cluster_sibling || op === as_ref) && return true
    _is_relationship_query(op, (:prev, :next)) && return true
    op isa ModelingToolkitBase.Pre && return _is_ref(arguments(x)[1])
    # `ifelse(c, a, b)` with a reference in a branch: read as a reference (guarded),
    # whichever branch is taken (a plain cell index such as `id` reads the same through the
    # guard). The other branch must be a cell index too: a site index (`target`) would be
    # read as a slot.
    if op === ifelse
        br = arguments(x)[2:3]
        any(_is_ref, br) || return false
        for b in br
            _is_cell_index(b) || throw(
                PottsCompileError(
                    "`$(Symbolics.wrap(x))`: one branch of this `ifelse` is a " *
                        "reference, so the other must be a cell too (a reference, `old`, " *
                        "`new`, `id`, `owner[s]`, `cluster`, or 0 for none); got \
                            `$(Symbolics.wrap(b))`"
                )
            )
        end
        return true
    end
    if op === value_at && length(arguments(x)) == 2
        a = _unwrap(arguments(x)[1])
        iscall(a) && operation(a) isa ModelingToolkitBase.Pre &&
            (a = _unwrap(arguments(a)[1]))
        return _is_ref_var(a)
    end
    return false
end

# A cell index: a reference, a cell-valued built-in (`old`, `new`, `id`, `owner`,
# `neighbor_owner`, `cluster`), `owner[s]` or `cluster[c]`, a nested `ifelse` of cell
# indices, or the integer 0 (none). Site indices (`target`, `source`, `site`) and numbers
# other than 0 are not.
const _CELL_INDEX_BUILTINS = (:old, :new, :id, :owner, :neighbor_owner, :cluster)
function _is_cell_index(x)
    x = _unwrap(x)
    SymbolicUtils.isconst(x) && (x = SymbolicUtils.unwrap_const(x))
    x isa Real && return !(x isa Bool) && iszero(x)
    x isa SymbolicUtils.BasicSymbolic || return false
    _is_ref(x) && return true
    i = info(x)
    i !== nothing && return i.role === :builtin && i.name in _CELL_INDEX_BUILTINS
    iscall(x) || return false
    op = operation(x)
    op === ifelse && return all(_is_cell_index, arguments(x)[2:3])
    if op === value_at && length(arguments(x)) == 2
        a = info(_unwrap(arguments(x)[1]))
        return a !== nothing && a.role === :builtin && a.name in (:owner, :cluster)
    end
    return false
end

"""The references in `x` that index a cell quantity or are tested with `alive` (each hop of
a chain once), outermost first: the cells a copy's sweep functions read through
references."""
function _ref_reads(x)
    out = Any[]
    _ref_reads!(out, _unwrap(x))
    return out
end
function _ref_reads!(out, y)
    y isa SymbolicUtils.BasicSymbolic || return out
    iscall(y) || return out
    _is_quantity_call(info(y)) && return out
    op = operation(y)
    # a population fold reads every cell's referents, as a fold reads every cell (snapshot
    # or not): its bound cells cannot be lowered outside it
    op === population && return out
    r = if op === value_at && length(arguments(y)) == 2 && _is_ref(arguments(y)[2])
        arguments(y)[2]
    elseif op === cell_alive
        arguments(y)[1]
    else
        nothing
    end
    r === nothing || _push_ref!(out, r)
    foreach(a -> _ref_reads!(out, _unwrap(a)), arguments(y))
    return out
end
# `ifelse(c, a, b)`: each reference branch (both are read); others once
function _push_ref!(out, r)
    r = _unwrap(r)
    if r isa SymbolicUtils.BasicSymbolic && iscall(r) && operation(r) === ifelse
        foreach(b -> _is_ref(b) && _push_ref!(out, b), arguments(r)[2:3])
        return out
    end
    any(z -> isequal(z, r), out) || push!(out, r)
    return out
end
_reads_refs(x) = !isempty(_ref_reads(x))
# whether `x` reads through a reference anywhere, folds included
function _mentions_refs(x)
    found = Ref(false)
    _walk(x) do y
        iscall(y) || return
        op = operation(y)
        (
            (op === value_at && length(arguments(y)) == 2 && _is_ref(arguments(y)[2])) ||
                op === cell_alive
        ) && (found[] = true)
    end
    return found[]
end

# the state referents are read in: `st`, or the state bound as `:__refst` (the killing
# credit reads the readers' referents before the copy, `_vacated_energy_expr`)
_refst(env) = get(env.bind, :__refst, :st)

# Reference diagnostics (E4, E5; `track = (:references,)`): while a tracked problem's code
# is generated, `_REF_SLOTS` maps each term label to its slot of the state's counter
# `st.model[REF_COUNTS]`, and `_REF_TERM` names the term being lowered. Untracked (the
# default), both are `nothing` and the lowered code is unchanged.
const REF_COUNTS = Symbol("#ref_counts")
const _SIBLING_LABEL =
    "sibling(k) found several alive members of kind k (the lowest birth is used)"
const _REF_SLOTS = Base.ScopedValues.ScopedValue{Union{Nothing, Dict{String, Int}}}(nothing)

# Whether the copy-step functions are being generated: there, reads of another cell go
# through `CorePotts.read_cell` with the copy step's context `ctx`; elsewhere with `nothing`
const _COPY_STEP = Base.ScopedValues.ScopedValue{Bool}(false)
_ref_ctx() = _COPY_STEP[] ? :ctx : :nothing
const _REF_TERM = Base.ScopedValues.ScopedValue{Union{Nothing, String}}(nothing)
function _with_ref_term(f, label)
    _REF_SLOTS[] === nothing && return f()
    return Base.ScopedValues.with(f, _REF_TERM => label)
end
# `(counter, slot)` for `label` (default: the term being lowered), or `nothing` (untracked)
function _ref_counter(label = _REF_TERM[])
    slots = _REF_SLOTS[]
    (slots === nothing || label === nothing) && return nothing
    j = get(slots, label, nothing)
    j === nothing && return nothing
    return (Expr(:., :(st.model), QuoteNode(REF_COUNTS)), j)
end

# `x[ref]` for a quantity `x` (Entity `i`) of the referent `ref`
function _lower_deref(i::Entity, ref, env)
    r = lower(ref, env)
    rs = _refst(env)
    ctr = _refst(env) === :st ? _ref_counter() : nothing
    # tracked: a dereference of a dead referent (nonzero, not alive) is counted for its term
    rc = _ref_ctx()
    ctr === nothing ||
        (r = :(PottsDynamics._count_dead($rc, $(ctr[1]), $(ctr[2]), $rs.cell.volume, $r)))
    if i.role === :cell
        return :(
            PottsDynamics._deref(
                $rc, $rs.cell.$(i.name), $rs.cell.volume, $r, $(_ref_default(i, env))
            )
        )
    elseif i.role in (:site, :field)
        throw(PottsCompileError("site variable `$(i.name)` indexed by a reference (a \
            cell); a site variable is read at a site"))
    elseif i.role === :builtin
        n = i.name
        n === :kind && return :(PottsDynamics._deref_kind($rc, $rs.cell, $r))
        n === :volume &&
            return :($(env.T)(PottsDynamics._deref_volume($rc, $rs.cell.volume, $r)))
        n === :birth && return :(PottsDynamics._deref_birth($rc, $rs.cell, $r))
        n === :cluster && return :(PottsDynamics._deref_cluster($rc, $rs.cell, $r))
        n in (:surface, :generation) &&
            return :(
            PottsDynamics._deref(
                $rc, $rs.cell.$n, $rs.cell.volume, $r, zero(eltype($rs.cell.$n))
            )
        )
        if n in (:euler, :euler_full) || n in _PIECES_NAMES
            col = n in _PIECES_NAMES ? _pieces_column(n) : _euler_column(n)
            return :(
                $(env.T)(
                    PottsDynamics._deref(
                        $rc, $rs.cell.$col, $rs.cell.volume, $r,
                        zero(eltype($rs.cell.$col))
                    )
                )
            )
        end
        n in _SHAPE_NAMES && throw(
            PottsCompileError(
                "`$n[…]` cannot be read through a reference: a shape descriptor is \
                    computed from a live cell's moments, not stored; keep it in a cell \
                    variable (`@after_mcs s ~ $n`) and read `s[…]` through the reference"
            )
        )
        throw(PottsCompileError("`$n[…]` cannot be read through a reference"))
    end
    throw(PottsCompileError("cannot index `$(i.name)` by a reference"))
end

# `x[e]` for a quantity `x` (Entity `i`) read as stored at slot `ref = as_ref(e)`: the
# value is the plain read's, alive or dead
function _lower_slot(i::Entity, ref, env)
    r = lower(ref, env)
    rc, cell = _ref_ctx(), :($(_refst(env)).cell)
    i.role === :cell && return :(PottsDynamics._slot_read($rc, $cell.$(i.name), $r))
    n = i.name
    n === :birth && return :(PottsDynamics._slot_birth($rc, $cell, $r))
    col = n in _PIECES_NAMES ? _pieces_column(n) :
        n in (:euler, :euler_full) ? _euler_column(n) : n
    v = :(PottsDynamics._slot_read($rc, $cell.$col, $r))
    return n in (:surface, :generation, :cluster) ? v : :($(env.T)($v))
end

# whether index `x` is read plainly: 0, a cell of the copy or of the bound sites (`old`,
# `new`, `id`, `owner[s]`, a bound cell), or an `ifelse` whose branches are only those
function _plain_index(x)
    x = _unwrap(x)
    SymbolicUtils.isconst(x) && (x = SymbolicUtils.unwrap_const(x))
    x isa Real && return !(x isa Bool) && iszero(x)
    _sort(x) === :cell && return true
    (x isa SymbolicUtils.BasicSymbolic && iscall(x) && operation(x) === ifelse) ||
        return false
    return all(_plain_index, arguments(x)[2:3])
end
# whether `_lower_deref` reads quantity `i` of a referent
_derefable(i::Entity) = i.role === :cell || i.role === :builtin && (
    i.name in (:volume, :surface, :generation, :birth, :cluster, :euler, :euler_full) ||
        i.name in _PIECES_NAMES
)

# the value a dead referent's cell variable reads as: its declared default (0 for a
# reference)
function _ref_default(i::Entity, env)
    get(i.options, :reference, false) === true && return :(Int32(0))
    v = i.default
    v isa Bool && return env.T(v)
    (v isa Real && !_is_symbolic(v)) && return env.T(v)       # a `Num` is a `Real`
    (v isa Union{Num, SymbolicUtils.BasicSymbolic} && _param_only(v)) &&
        return :($(env.T)($(lower(v, env))))
    # kind-conditional (E1): the default for kind 0, the medium
    if v isa Union{Num, SymbolicUtils.BasicSymbolic} && _param_only(v; kind = true)
        kenv = LowerEnv(env.T, :cell, Dict{Symbol, Any}(:kind => :(Int32(0))), env.relname)
        return :($(env.T)($(lower(v, kenv))))
    end
    throw(
        PottsCompileError(
            "cell variable `$(i.name)` is read through a reference, so a dead referent " *
                "reads its declared default; give `$(i.name)` a scalar default (a number \
                    or an expression of parameters)" *
                (
                _default_draws(v) ? "; a default that draws `rand()` is drawn once per \
                    cell when the state is built, so a dead referent has no value to read" :
                    ""
            )
        )
    )
end

# whether a default (scalar, or a vector of entries) draws (D-397)
_default_draws(v::AbstractArray) = any(_default_draws, v)
_default_draws(v) = _is_symbolic(v) && _has_draw(v)
# whether a default reads the built-in `position` (D-397: site defaults)
_reads_position(v::AbstractArray) = any(_reads_position, v)
function _reads_position(v)
    _is_symbolic(v) || return false
    found = Ref(false)
    _walk(v) do y
        i = info(y)
        i !== nothing && i.role === :builtin && i.name === :position && (found[] = true)
    end
    return found[]
end

# The reads of a referent `r`: `ctx` is the copy step's context, whose reads of another
# cell go through `CorePotts.read_cell`, or `nothing` outside the copy step. `read_cell`
# loads without a bounds check: `_alive_slot` checks 0 < r ≤ length(vol) first, and every
# cell column has the capacity's length.
"""Whether slot `r` (a reference) holds an alive cell: `0 < r ≤ capacity` and
`volume[r] > 0`."""
@inline function _alive_slot(ctx, vol, r)
    return (0 < r) & (r <= length(vol)) && CorePotts.read_cell(ctx, vol, r) > 0
end
"""Column `a` of referent `r`, or `d` (the medium's value) when `r` is 0 or dead."""
@inline function _deref(ctx, a, vol, r, d)
    return _alive_slot(ctx, vol, r) ? CorePotts.read_cell(ctx, a, r) : d
end
"""
The cell slot that the number `x` names: `x` as an `Int32` when it is a whole number in
`0:typemax(Int32)`, else 0 (the medium). Branch-free and without a throw, for kernels; the
comparisons are in `x`'s own type.
"""
@inline function _as_slot(x::Real)
    ok = isinteger(x) & (x >= zero(x)) & (x < -oftype(x, typemin(Int32)))
    return ifelse(ok, unsafe_trunc(Int32, x), Int32(0))
end
@inline function _as_slot(x::Integer)
    return ifelse((x >= zero(x)) & (x <= typemax(Int32)), x % Int32, Int32(0))
end
"""Column `a` of slot `r` as stored, alive or dead, or zero when `r` is 0 or outside the
capacity: a plain read of a numbered cell, through `read_cell`."""
@inline function _slot_read(ctx, a, r)
    return (0 < r) & (r <= length(a)) ? CorePotts.read_cell(ctx, a, r) : zero(eltype(a))
end
"""The birth of slot `r` as stored (its slot number without a birth column), or 0 when `r`
is 0 or outside the capacity."""
@inline function _slot_birth(ctx, cell, r)
    haskey(cell, :birth) && return _slot_read(ctx, cell.birth, r)
    return (0 < r) & (r <= length(cell.volume)) ? Int32(r) : Int32(0)
end
@inline function _deref_volume(ctx, vol, r)
    return _alive_slot(ctx, vol, r) ? CorePotts.read_cell(ctx, vol, r) : zero(eltype(vol))
end
@inline function _deref_kind(ctx, cell, r)
    return if _alive_slot(ctx, cell.volume, r)
        Int32(CorePotts.read_cell(ctx, cell.kind, r))
    else
        Int32(0)
    end
end
@inline function _deref_cluster(ctx, cell, r)
    return if _alive_slot(ctx, cell.volume, r)
        CorePotts.read_cell(ctx, cell.cluster, r)
    else
        Int32(0)
    end
end
"""`birth` of cell `c`: its serial with a lifecycle (`cell.birth`), else its slot."""
# (`c` is a cell slot in 1:capacity: the env's cell, `_birth_at` with c ≠ 0, or a referent
# `_alive_slot` checked; every column has the capacity's length)
@inline _birth(cell, c) = haskey(cell, :birth) ? @inbounds(cell.birth[c]) : Int32(c)
@inline _birth_at(cell, c) = c == 0 ? Int32(0) : _birth(cell, c)
@inline function _deref_birth(ctx, cell, r)
    return if _alive_slot(ctx, cell.volume, r)
        haskey(cell, :birth) ? CorePotts.read_cell(ctx, cell.birth, r) : Int32(r)
    else
        Int32(0)
    end
end
"""
The alive member of kind `k` of cluster `cl`, or 0. With several, the one with the lowest
`birth` (the oldest); `_sibling_scan` also says whether there were several.
"""
@inline _sibling(cell, cl, k) = first(_sibling_scan(cell, cl, k))
@inline function _sibling_scan(cell, cl, k)
    best, bb, dup = Int32(0), typemax(Int64), false
    cl == 0 && return best, dup
    for m in 1:length(cell.kind)          # m ∈ 1:capacity: every column has that length
        # bounds: m ∈ 1:capacity, the length of every cell column
        if @inbounds(cell.volume[m]) > 0 && @inbounds(cell.cluster[m]) == cl &&
                @inbounds(cell.kind[m]) == k
            dup |= best != 0
            b = _birth(cell, m) % Int64
            b < bb && ((best, bb) = (Int32(m), b))
        end
    end
    return best, dup
end
# tracked: counts the scans that found several members
@inline function _sibling_counted(cell, cl, k, cnt, j)
    s, dup = _sibling_scan(cell, cl, k)
    dup && CorePotts.bump!(cnt, j)
    return s
end
# tracked (E4): `r`, counted in slot `j` when it names a dead cell (nonzero and not alive)
@inline function _count_dead(ctx, cnt, j, vol, r)
    (r != 0 && !_alive_slot(ctx, vol, r)) && CorePotts.bump!(cnt, j)
    return r
end

# Sort of an index expression: :site or :cell.
function _sort(x)
    x = _unwrap(x)
    i = info(x)
    if i !== nothing
        i.role in (:bound, :bound_site) && return :site
        i.role === :bound_cell && return :cell
        if i.role === :builtin
            i.name in (:source, :target, :site, :neighbor_site) && return :site
            i.name in (:old, :new, :owner, :neighbor_owner, :id, :a, :b, :pivot) &&
                return :cell
            return :unknown
        end
    end
    if x isa SymbolicUtils.BasicSymbolic && iscall(x) && operation(x) === value_at &&
            length(arguments(x)) == 2
        a = info(arguments(x)[1])
        a !== nothing && a.role === :builtin && a.name === :owner && return :cell
    end
    # a fold that picks a site (`argmax(c[n] for n in R(s))`, `only(s for s in sites if …)`)
    if x isa SymbolicUtils.BasicSymbolic && iscall(x) &&
            operation(x) in (gather, population)
        a = arguments(x)
        _element_kind(info(a[1]), a[1], a[end - 1]) === :site && return :site
    end
    return :unknown
end

# `prev`, `next`, `rank` and `linked` read relationship `q.relationship`'s link store in
# the state referents are read in (CorePotts `chains.jl`, `relationships.jl`); `mtkcompile`
# checks the relationship exists and, but for `linked`, is ordered
function _lower_relationship_query(q::RelationshipQuery, args, env)
    store = :((; links = $(_refst(env)).cell.$(CorePotts.adjacency_name(q.relationship))))
    c = map(a -> :(PottsDynamics._as_slot($(lower(a, env)))), args)
    q.what === :prev && return :(CorePotts.chain_prev($store, $(c[1])))
    q.what === :next && return :(CorePotts.chain_next($store, $(c[1])))
    q.what === :rank && return :(CorePotts.chain_rank($store, $(c[1])))
    q.what === :linked && return :(PottsDynamics._linked_slot($store, $(c[1]), $(c[2])))
    throw(PottsCompileError("cannot lower `$q`"))
end
# `linked` of two cell ids (0 or out of range: false)
@inline function _linked_slot(store, a, b)
    n = size(store.links, 2)
    return (0 < a <= n) & (0 < b <= n) && CorePotts.linked(store, a, b)
end

# whether `x` is `value_at(_nonzero(v), …)` (or `value_at(Pre(_nonzero(v)), …)`): a Bool
# node read at an index, which `_lower_at` lowers to a Bool already
function _is_bool_node_read(x)
    x = _unwrap(x)
    (
        x isa SymbolicUtils.BasicSymbolic && iscall(x) && operation(x) === value_at &&
            length(arguments(x)) == 2
    ) || return false
    a = _unwrap(arguments(x)[1])
    iscall(a) && operation(a) isa ModelingToolkitBase.Pre && (a = _unwrap(arguments(a)[1]))
    return iscall(a) && operation(a) === _nonzero
end

# A field operator read in a model statement (`laplacian(c)[target]` under `using
# PottsDynamics.Fields`): an operator is a term of the fields' PDESystem; the model reads
# its value through an aux field
function _operator_read_text(x)
    o = _unwrap(arguments(x)[end])
    n = info(o) === nothing ? "c" : string(info(o).name)
    op = _nopkg(replace(_builtin_text(string(x)), r"\b(\w+)\(t\)" => s"\1"))
    return string(
        "`", op,
        "` is a field operator, a term of the fields' PDESystem; a model statement reads \
            a field, not an ",
        "operator of it: give the PDESystem an aux field `L(t, x, y) ~ ", replace(
            op, Regex("\\b" * n * "\\b") => "$n(t, x, y)"
        ),
        "` (with `L(t, x, y)` among its dependent variables), name it in `@fields $n, L = \
            pdesys`, and read `L[target]`"
    )
end

function _lower_at(args, env)
    x = _unwrap(args[1])
    # `Pre(x[i])` arrives as `value_at(Pre(x), i)`: the previous value is the stored one
    iscall(x) && operation(x) isa ModelingToolkitBase.Pre && (x = _unwrap(arguments(x)[1]))
    # a Bool node of a discrete component (`grn.A[new]`): its slot there, read as a Bool
    iscall(x) && operation(x) === _nonzero && return :(
        PottsDynamics._nonzero(
            $(_lower_at(Any[arguments(x)[1], args[2:end]...], env))
        )
    )
    # `position[s][k]`: component `k` of site `s`'s position
    if _is_site_position(x)
        length(args) == 2 || throw(PottsCompileError("`position[s][k]` takes one axis"))
        return :(
            PottsDynamics._position(
                $(env.T), ctx,
                $(lower(arguments(x)[2], env))
            )[$(lower(args[2], env))]
        )
    end
    i = info(x)
    i === nothing && iscall(x) && _spatial_op(operation(x)) &&
        throw(PottsCompileError(_operator_read_text(x)))
    i === nothing && throw(PottsCompileError("cannot index `$(_standin_var(x))`"))
    # `x[ref]`: the referent's value, the medium's when it is dead or 0 (D-066 item 5)
    i.role !== :kindtable && length(args) == 2 && _is_ref(args[2]) &&
        return _lower_deref(i, args[2], env)
    # `x[e]` with `e` no cell of the copy (a number, a numeric variable's value, a cluster):
    # read as stored at slot `root(e)`. The value is a plain read's: a dead cell's stored
    # value, or 0 (the medium's)
    # for a value that names no cell (outside the capacity, or no whole number: `_as_slot`)
    length(args) == 2 && _slot_indexed(args...) &&
        return _lower_slot(i, as_ref(args[2]), env)
    idx = map(a -> lower(a, env), args[2:end])
    if i.role === :kindtable
        # bounds: kinds are in 0:nk - 1; the problem checks nk entries per kind-table axis
        return :(@inbounds p.$(i.name)[$(map(k -> :(Int($k) + 1), idx)...)])
    end
    length(idx) == 1 || throw(PottsCompileError("`$(i.name)` takes one index"))
    j = only(idx)
    s = _sort(args[2])
    if i.role === :site || i.role === :field
        s === :cell &&
            throw(PottsCompileError("site variable `$(i.name)` indexed by a cell"))
        return _site_read(i, j)
    elseif i.role === :cell
        s === :site &&
            throw(PottsCompileError("cell variable `$(i.name)` indexed by a site; use \
                `$(i.name)[owner[s]]`"))
        return :($(_cellread(env))(st.cell.$(i.name), $j))
    elseif i.role === :builtin
        i.name === :owner && return :(@inbounds st.ownership[$j])
        if i.name === :position
            s === :site &&
                throw(PottsCompileError("`position[$(args[2])]` is a vector: write its \
                    component `position[$(args[2])][k]`"))
            if !haskey(env.bind, :position)
                env.mode === :proposal && throw(
                    PottsCompileError(
                        "`position` in $(_MODE_NAMES[env.mode]) needs a site: " *
                            "write `position[target][k]` or `position[source][k]`"
                    )
                )
                throw(
                    PottsCompileError(
                        "`position` is not available in $(_MODE_NAMES[env.mode])"
                    )
                )
            end
            return :($(env.bind[:position])[$j])
        end
        if i.name === :direction
            haskey(env.bind, :direction) || throw(
                PottsCompileError(
                    "`direction` is not available in $(_MODE_NAMES[env.mode]): it is the " *
                        "copy's source→target offset, read in drives, constraints, " *
                        "on-copy updates and the copy-scope @sweep temperature"
                )
            )
            return :($(env.bind[:direction])[$j])
        end
        if i.name === :kind
            s === :site && return :(CorePotts.owner_kind(st, $j))
            # `kind[old]`/`kind[new]`: bound once
            if haskey(env.bind, :__kind_of)
                for (c, k) in env.bind[:__kind_of]
                    j === c && return k
                end
            end
            s === :cell && return :($(_kindread(env))(st, $j))
            throw(PottsCompileError("`kind[…]` needs a site (`source`, `target`) or a \
                cell (`new`, `owner[s]`)"))
        end
        # a link or angle term after the copy: the value after it (`_after_copy_binds`)
        i.name in (:volume, :surface) && haskey(env.bind, :__after_cell) &&
            return env.bind[:__after_cell](i.name, j)
        i.name === :volume && return :($(env.T)($(_cellread(env))(st.cell.volume, $j)))
        i.name in (:surface, :generation) &&
            return :($(_cellread(env))(st.cell.$(i.name), $j))
        if i.name === :birth
            s === :site &&
                throw(PottsCompileError("`birth[…]` needs a cell (`old`, `new`, a \
                    reference), not a site"))
            return :(PottsDynamics._birth_at(st.cell, $j))
        end
        if i.name in (:euler, :euler_full)
            s === :site &&
                throw(PottsCompileError("`$(i.name)[…]` needs a cell (`old`, `new`, \
                    `owner[s]`), not a site"))
            return :($(env.T)($(_cellread(env))(st.cell.$(_euler_column(i.name)), $j)))
        end
        if i.name in _PIECES_NAMES
            s === :site &&
                throw(PottsCompileError("`$(i.name)[…]` needs a cell (`old`, `new`, \
                    `owner[s]`), not a site"))
            return :($(env.T)($(_cellread(env))(st.cell.$(_pieces_column(i.name)), $j)))
        end
        if i.name === :cluster
            s === :site &&
                throw(PottsCompileError("`cluster[…]` needs a cell; write \
                    `cluster[owner[s]]`"))
            env.mode === :contact && return :(PottsDynamics._slotval(st.cell.cluster, $j))
            return :(CorePotts.cluster_of(st.cell, $j))
        end
        if i.name in _SHAPE_NAMES
            (s === :cell || _is_cell_index(args[2])) ||
                throw(PottsCompileError("`$(i.name)[…]` needs a cell (`old`, `new`, \
                    `owner[s]`, `id`), not `$(args[2])`: a shape descriptor is read \
                    from the moments of a cell of the state"))
            # an `interfaces` term: the value before or after the copy (`_interface_env`)
            haskey(env.bind, :__shape) && return env.bind[:__shape](i.name, j)
            # the medium (0) has no shape: 0
            return :(
                let ˍc = $j
                    ˍc == 0 ? zero($(env.T)) : $(_shape_call(i.name, env.T, :ˍc))
                end
            )
        end
    end
    throw(PottsCompileError("cannot index `$(i.name)`"))
end

"""
What the fold of `body` over the bound variable `n` (Entity `ni`) yields when it picks an
element: `:cell` (a cell id, read as a reference), `:site` (a site index), or `nothing` (a
value). `argmax` yields the element of its domain; `only` the bound element itself or a
cell index (`only(owner[n] for n in …)`), else its body's value.
"""
function _element_kind(ni, n, body)
    op = get(ni.options, :op, nothing)
    elem = op === :argmax || (op === :only && isequal(_unwrap(body), _unwrap(n)))
    elem && return ni.role === :bound_cell ? :cell : :site
    op === :only && _is_cell_index(body) && return :cell
    return nothing
end

# The loop of the folds `argmax`, `only` and `var` (`init`, `step`, `fin` and the extra
# `let` bindings), or `nothing`s for the other folds. `site0`: the gather's anchor site,
# `nothing` over a population.
#  - `argmax`: the first element whose value is largest under `isless` (Julia's `argmax`:
#    ties go to the lowest cell id, site index or relation offset; NaN is largest).
#  - `only`: the value of the one element. No element or several set the status bit
#    `STATUS_FOLD_SIZE` and read 0; so does an `argmax` over nothing. A site fold then reads
#    the gather's anchor (site 1 over `sites`), an index that stays in bounds.
#  - `var`: Welford's update of the mean (`acc`) and the sum of squared deviations (`m2`);
#    `NaN` for fewer than two values, or none with `corrected = false`, as `Statistics.var`.
function _fold_steps(ni, n, body, T, nsym, acc, cnt, v, site0)
    op = ni.options.op
    none = (nothing, nothing, nothing, ())
    op in (:argmax, :only, :var) || return none
    best, m2, d = map(p -> Symbol(p, :_, nsym), (:best, :m2, :d))
    if op === :var
        corr = Int(ni.options.corrected)
        step = quote
            $d = $T($v) - $acc
            $acc += $d / $T($cnt + 1)
            $m2 += $d * ($T($v) - $acc)
        end
        fin = :($cnt <= $corr ? $T(NaN) : $m2 / $T($cnt - $corr))
        return :(zero($T)), step, fin, (:($m2 = zero($T)),)
    end
    elem = _element_kind(ni, n, body)
    # bounds: a site fold's failure value is a site in range (the anchor, or 1)
    failed = elem === :site ? (site0 === nothing ? :(Int32(1)) : :($site0 % Int32)) :
        elem === :cell ? :(Int32(0)) : :(zero($T))
    raise = :(CorePotts.fold_failed!(st.model.$(CorePotts.MODEL_STATUS)))
    # site and cell indices fit in `Int32` (the lattice and cell-capacity limits)
    value = elem === nothing ? :($T($v)) : elem === :site ? :($nsym % Int32) :
        _is_cell_index(body) && op === :only ? :($v % Int32) : :($nsym % Int32)
    if op === :argmax
        # branch-free: on ROCm (LLVM AMDGPU) the form `if cnt == 0 || isless(…)` inside the
        # filter's branch kept the first element
        take = Symbol(:take_, nsym)
        step = quote
            $take = ($cnt == 0) | isless($acc, $T($v))
            $acc = ifelse($take, $T($v), $acc)
            $best = ifelse($take, $value, $best)
        end
        fin = :($cnt == 0 ? ($raise; $failed) : $best)
        return :(zero($T)), step, fin, (:($best = $failed),)
    end
    # `only`
    return failed, :($acc = $value), :($cnt == 1 ? $acc : ($raise; $failed)), ()
end

# Fold over live cells (optionally of some kinds) or over all sites; the body sees the bound
# cell/site as the implicit index (`volume`, `x`, `kind` refer to it).
function _lower_population(args, env)
    n, body, cond = args
    ni = info(n)
    T = env.T
    nsym = Symbol(nameof(_unwrap(n)))
    acc, cnt, flag, v = map(p -> Symbol(p, :_, nsym), (:acc, :cnt, :zero, :v))
    bind = copy(env.bind)
    if ni.role === :bound_cell
        # bounds: the bound cell is a cell id ≤ capacity
        merge!(
            bind, Dict{Symbol, Any}(
                :volume => :($T(@inbounds st.cell.volume[$nsym])),
                :surface => :(@inbounds st.cell.surface[$nsym]), :kind =>
                    :(PottsDynamics._cellkind(st, $nsym)),
                :id => nsym, :generation => :(@inbounds st.cell.generation[$nsym]),
                :__cell =>
                    nsym,
                :birth => :(PottsDynamics._birth(st.cell, $nsym)),
                (n => _shape_call(n, T, nsym) for n in _SHAPE_NAMES)...,
                :euler => :($T(@inbounds st.cell.euler[$nsym])),
                :euler_full =>
                    :($T(@inbounds st.cell.$(_euler_column(:euler_full))[$nsym])),
                (
                    n => :($T(@inbounds st.cell.$(_pieces_column(n))[$nsym]))
                        for n in _PIECES_NAMES
                )...,
                :cluster => :(CorePotts.cluster_of(st.cell, $nsym)),
                :cluster_volume =>
                    :(
                    $T(
                        PottsDynamics._cellval(
                            st.cell.cluster_volume,
                            CorePotts.cluster_of(st.cell, $nsym)
                        )
                    )
                ),
                :cluster_surface =>
                    :(
                    PottsDynamics._cellval(
                        st.cell.cluster_surface,
                        CorePotts.cluster_of(st.cell, $nsym)
                    )
                )
            )
        )
        range = :(1:length(st.cell.kind))
        skip = :(
            (@inbounds st.cell.volume[$nsym]) > 0 &&
                $(_kindtest(:(PottsDynamics._cellkind(st, $nsym)), ni.options.kinds))
        )
    else
        merge!(
            bind, Dict{Symbol, Any}(
                :owner => :(@inbounds st.ownership[$nsym]), :kind =>
                    :(CorePotts.owner_kind(st, $nsym)),
                :__site => nsym, :position => :(PottsDynamics._position($T, ctx, $nsym)),
                :site =>
                    nsym
            )
        )
        range = :(1:length(st.ownership))
        skip = :(CorePotts.in_domain(ctx.lattice, $nsym))
    end
    # `members(cluster)`: the enclosing cell's `cluster`
    bind[:__outer] = env
    inner = LowerEnv(T, env.mode, bind, env.relname, env.keys)
    op = ni.options.op
    init, step, fin, extra = _fold_steps(ni, n, body, T, nsym, acc, cnt, v, nothing)
    init === nothing && (
        (init, step, fin) = if op === :sum
            :(zero($T)), :($acc += $v), acc
        elseif op === :mean
            :(zero($T)), :($acc += $v), :($cnt == 0 ? zero($T) : $acc / $T($cnt))
        elseif op === :minimum
            :(typemax($T)), :($acc = min($acc, $T($v))), acc
        elseif op === :maximum
            :(typemin($T)), :($acc = max($acc, $T($v))), acc
        elseif op === :count
            :(Int32(0)), :($acc += Int32($v)), acc
        elseif op === :any
            false, :($acc |= $v), acc
        elseif op === :all
            true, :($acc &= $v), acc
        end
    )
    return quote
        let $acc = $init, $cnt = 0, $(extra...)
            for $nsym in $range
                if $skip && $(lower(cond, inner))
                    $v = $(lower(body, inner))
                    $step
                    $cnt += 1
                end
            end
            $fin
        end
    end
end

# a gather's offsets: `(length, table)` expressions; the target's shell (`shell(s)`) is a
# fixed offset table of the lattice, not a context relation
function _gather_offsets(spec, env)
    spec isa ShellRelation && return :(length(CorePotts.shell_offsets(ctx.lattice))),
        :(CorePotts.shell_offsets(ctx.lattice))
    rel = spec isa RelationRef ? spec.name : env.relname[spec]
    return :(length(ctx.$rel)), :(ctx.$rel.offsets)
end

function _lower_gather(args, env)
    n, anchor, body, cond = args
    _uses_builtin(anchor, :position) &&
        throw(PottsCompileError("a gather is anchored at a site: use `site` (the current \
            site), `source` or `target`, not `position`"))
    ni = info(n)
    spec = ni.options.relation
    T = env.T
    len, offs = _gather_offsets(spec, env)
    nsym = Symbol(nameof(_unwrap(n)))
    # names derived from the (unique) bound variable: deterministic, so rebuilding a problem
    # yields the same generated function and never recompiles
    acc, cnt, flag, x0, y, k, v, ins, anchor_site = map(
        p -> Symbol(p, :_, nsym), (
            :acc, :cnt, :zero, :x0, :y, :k, :v, :in, :anchor,
        )
    )
    op = ni.options.op
    init, step, fin, extra = _fold_steps(ni, n, body, T, nsym, acc, cnt, v, anchor_site)
    # the anchor is bound by name only for the folds that read it on failure
    picks = init !== nothing
    init === nothing && (
        (init, step, fin) = if op === :sum
            :(zero($T)), :($acc += $v), acc
        elseif op === :prod
            :(one($T)), :($acc *= $v), acc
        elseif op === :mean
            :(zero($T)), :($acc += $v), :($cnt == 0 ? zero($T) : $acc / $T($cnt))
        elseif op === :geomean
            :(zero($T)), :(($v > 0 ? ($acc += log($T($v))) : ($flag = true))),
                :(($cnt == 0 || $flag) ? zero($T) : exp($acc / $T($cnt)))
        elseif op === :log1p_geomean
            :(zero($T)), :($acc += log1p(max(zero($T), $T($v)))),
                :($cnt == 0 ? zero($T) : expm1($acc / $T($cnt)))
        elseif op === :minimum
            :(typemax($T)), :($acc = min($acc, $T($v))), acc
        elseif op === :maximum
            :(typemin($T)), :($acc = max($acc, $T($v))), acc
        elseif op === :count
            :(Int32(0)), :($acc += Int32($v)), acc
        elseif op === :any
            false, :($acc |= $v), acc
        elseif op === :all
            true, :($acc &= $v), acc
        elseif op === :pieces             # a mask of the shell positions, then their pieces
            :(UInt32(0)), :($acc |= UInt32(1) << ($k - 1)),
                :(CorePotts.shell_pieces(ctx.lattice, $acc, $(ni.options.full)))
            # counted at its first occurrence: no earlier site gives it
        elseif op === :distinct
            nothing, nothing, acc
        end
    )
    condc = lower(cond, env)
    bodyc = lower(body, env)
    if op === :distinct
        k2, y2, in2, dup = map(p -> Symbol(p, :_, nsym), (:k2, :y2, :in2, :dup))
        init = :(Int32(0))
        step = quote
            $dup = false
            for $k2 in 1:($k - 1)
                # bounds: k2 < k ≤ length(offs)
                $in2, $y2 = CorePotts.shift(ctx.lattice, $x0, @inbounds $offs[$k2])
                $in2 && (
                    $dup |= let $nsym = CorePotts.linear_index(ctx.lattice, $y2)
                        $condc && ($bodyc == $v)
                    end
                )
            end
            $acc += Int32(!$dup)
        end
    end
    site0 = picks ? anchor_site : lower(anchor, env)
    return quote
        let $((picks ? (:($anchor_site = $(lower(anchor, env))),) : ())...),
                $x0 = CorePotts.coordinates(ctx.lattice, $site0), $acc = $init,
                $cnt = 0, $flag = false, $(extra...)

            for $k in 1:($len)
                $ins, $y = CorePotts.shift(ctx.lattice, $x0, @inbounds $offs[$k])
                if $ins
                    $nsym = CorePotts.linear_index(ctx.lattice, $y)
                    if $condc
                        $v = $bodyc
                        $step
                        $cnt += 1
                    end
                end
            end
            $fin
        end
    end
end

# `connected(c; rule)`: the rule's CorePotts kernel on the copy, for `old` or `new`
function _lower_connected(args, env)
    env.mode === :proposal ||
        throw(PottsCompileError("`connected(…)` and `connectivity(…)` read a copy: use \
            them in @constraint or @drive"))
    who = isequal(_unwrap(args[1]), _unwrap(B.old)) ? :old : :new
    code = Int(SymbolicUtils.unwrap_const(_unwrap(args[2])))
    g = _global_rule(code)
    g === nothing || return _lower_global(who, g)
    code <= 3 && return :(
        CorePotts.local_rule(
            st.ownership, ctx, prop, $(isodd(code)), $(code >= 2)
        )
    )
    code == 4 && return :(CorePotts.arc_or_pair(st.ownership, ctx, prop))
    return :(CorePotts.simple_point(st.ownership, ctx, prop, $who, $(code == 6)))
end

# `Global` inline, in a drive or a constraint: exact on the host algorithms, in the
# window on the checkerboard (an undecided copy reads `false`); the gaining side is local
function _lower_global(who, g)
    if who === :new
        return :(CorePotts.global_gains(st.ownership, ctx, prop, $(_global_adj(g))))
    else
        return :(
            CorePotts.global_keeps(
                st.ownership, ctx, prop, $(_global_vals(g)...), CorePotts.GlobalSearch()
            ) ==
                Int32(0)
        )
    end
end
# `Val(full)` (hex has one adjacency: `:face`), and with it `Val(window)`, `Val(box
# capacity)`
_global_adj(g) = :(Val($(g.adjacency === :full && !_PIECES_HEX[])))
function _global_vals(g)
    W = g.window
    cap = W === nothing ? 0 : prod(n -> min(n, 2W + 1), _LATTICE_DIMS[])
    return (_global_adj(g), :(Val($W)), :(Val($cap)))
end

# ---------------------------------------------------------------------------------------
# Analysis helpers

"""All symbolic leaves and operations of `x` (depth-first), for validation and analysis."""
function _walk(f, x)
    x = _unwrap(x)
    x isa SymbolicUtils.BasicSymbolic || return
    f(x)
    if iscall(x) && !_is_quantity_call(info(x))
        foreach(a -> _walk(f, a), arguments(x))
    end
    return
end

"""Named quantities (by role) referenced in `x`."""
function _uses(x)
    out = Set{Tuple{Symbol, Symbol}}()
    _walk(x) do y
        i = info(y)
        i === nothing || push!(out, (i.role, i.name))
    end
    return out
end
_uses_builtin(x, name) = (:builtin, name) in _uses(x)

"""Gathers in `x`: (bound variable info, anchor)."""
function _gathers(x)
    out = Any[]
    _walk(x) do y
        iscall(y) && operation(y) === gather &&
            push!(out, (info(arguments(y)[1]), arguments(y)[2]))
    end
    return out
end

function _has_op(x, op)
    (
        found = Ref(false);
        _walk(y -> (iscall(y) && operation(y) === op && (found[] = true)), x); found[]
    )
end
# whether `x` reads `connected(…; rule = Global(…))`
function _reads_global(x)
    found = Ref(false)
    _walk(
        y -> (
            iscall(y) && operation(y) === _connected &&
                _global_rule(Int(SymbolicUtils.unwrap_const(_unwrap(arguments(y)[2])))) !==
                nothing && (found[] = true)
        ), x
    )
    return found[]
end
