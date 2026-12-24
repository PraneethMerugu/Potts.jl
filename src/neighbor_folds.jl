# Between-sweep neighbor folds (#172, W5.3b): `fold(body(n) for n in neighbors(r) if
# cond(n))` and `common_surface_area(a, b)` read a contact table, the columns of
# `CorePotts.empty_contacts`, rebuilt from σ by `CorePotts.ContactPhase(:contact)`. The
# table is one more item of the integral refresh (`_phases_parts`): it is rebuilt after each
# σ-moving entry when a later entry of the MCS reads it, at the MCS boundary and at init, so
# every read sees the σ it is read at. It runs between sweeps only, one lockless launch on
# every backend (D-389). A model that reads neither name has no table, no phase and no
# status bit, so its generated code is unchanged. A model that reads them only in
# `@observed` stores no table: `getu` rebuilds one from the saved σ.

"""The default `max_neighbors` on a lattice of `dims` dimensions."""
_default_max_neighbors(dims::Integer) = dims >= 3 ? 32 : 16

# whether `y` is a neighbor fold or a contact read
_is_neighbor_op(y) = iscall(y) && operation(y) in (neighbor_fold, cell_contact)
function _reads_neighbors(x)
    f = Ref(false)
    _walk(y -> (_is_neighbor_op(y) && (f[] = true)), x)
    return f[]
end

"""
The contact table a model reads, as its `max_neighbors` (the largest value a read names, or
the lattice default; 0 when no statement reads the table). With `observed = false`, reads in
`@observed` alone do not count: such a model stores no table.
"""
function _neighbor_capacity(sys::PottsSystem; observed::Bool = false)
    _may_have(sys, :folds) || return 0
    xs = _statement_exprs(sys; observed)
    found = Ref(false)
    cap = Ref(0)
    for x in xs
        _walk(x) do y
            _is_neighbor_op(y) || return
            found[] = true
            operation(y) === neighbor_fold || return
            cap[] = max(cap[], info(arguments(y)[1]).options.neighbors)
        end
    end
    found[] || return 0
    return cap[] == 0 ? _default_max_neighbors(length(_p(sys, :lattice).dims)) : cap[]
end

"""The cell-state columns of the contact table a model that reads `neighbors` stores."""
const _NEIGHBOR_COLUMNS = (
    :contact_nbr, :contact_measure, :contact_medium, :contact_overflow,
)

"""
Check the neighbor folds of `sys` at `mtkcompile`: the contact relation is symmetric and
excludes the origin; the sweep's temperature, division state rules and `@create` values do
not read them; and no cell variable takes the name of a table column.
"""
function _check_neighbor_folds(sys::PottsSystem, contact_spec, lat)
    _neighbor_capacity(sys; observed = true) == 0 && return nothing
    # a lifecycle round reads the table refreshed before it: a division state rule runs
    # after the split (the parent's row predates it, the daughter slot's row is empty)
    for d in _p(sys, :divisions), (_, r) in d.rules
        r isa Halve || !_reads_neighbors(r) || throw(_lifecycle_value_error("a division \
            state rule", "the rule runs after the split: the parent's row lists the \
            neighbors before it, and the daughter's row is empty until the next refresh"))
    end
    for r in _p(sys, :creates), (_, v) in r.rules
        _reads_neighbors(v) && throw(_lifecycle_value_error("a @create value", "the new \
            cell has no row until the next refresh"))
    end
    _check_replay_reads(sys)
    if _neighbor_capacity(sys) > 0
        for x in _p(sys, :variables)
            i = info(x)
            i.role === :cell && i.name in _NEIGHBOR_COLUMNS && throw(
                PottsCompileError(
                    "the cell variable `$(i.name)` takes the name of a contact-table \
                        column, which a model that reads `neighbors(…)` or \
                        `common_surface_area(a, b)` stores in the cell state \
                        ($(join(_NEIGHBOR_COLUMNS, ", "))): rename the variable"
                )
            )
        end
    end
    _reads_neighbors(_p(sys, :sweep).temperature) && throw(
        PottsCompileError(
            "`neighbors(…)` and `common_surface_area(a, b)` are not available in the " *
                "@sweep temperature: they are read between sweeps, and the temperature is \
                    read during the sweep"
        )
    )
    r = CorePotts.relation(contact_spec, lat)
    CorePotts.has_origin(r) && throw(
        PottsCompileError(
            "`neighbors(…)` and `common_surface_area(a, b)` read the contact \
                neighborhood, which includes the origin (a site is not its own neighbor)"
        )
    )
    CorePotts.is_symmetric(r) || throw(
        PottsCompileError(
            "`neighbors(…)` and `common_surface_area(a, b)` read the contact \
                neighborhood, which is not symmetric (each offset needs its negation)"
        )
    )
    return nothing
end

function _lifecycle_value_error(what, why)
    return PottsCompileError(
        "`neighbors(…)` and `common_surface_area(a, b)` are not available in $what: it \
            runs in a lifecycle round, which reads the contact table from before the \
            round, and $why. Lifecycle conditions and `@remove` destinations may read \
            them, and so may division planes and `@transition` values in a model without \
            a `@remove … sites => ref` rule"
    )
end

# A `@remove … sites => ref` rule is the one source of a replay round: a destination with
# its own division or transition is held and replays it in a second round of the MCS
# (`CorePotts.RemoveTo`), after the first round's joins, with the table from before the
# first round. Its row still lists the removed cell, so its plane and its transition
# values would read a dead cell (as the medium).
function _check_replay_reads(sys::PottsSystem)
    rs = _p(sys, :removals)
    j = findfirst(_retire_ref, rs)
    j === nothing && return nothing
    rule = "@remove $(_domain_string(rs[j].domain, _p(sys, :kinds))) … sites => …"
    why = "this model has a replay round: a cell that takes a removed cell's sites \
        (`$rule`) and divides or changes kind in the same MCS does so in a second \
        lifecycle round, after the join, and its row still lists the removed cell"
    for d in _p(sys, :divisions)
        any(_reads_neighbors, _along_exprs(d)) || continue
        _located(sys, d) do
            throw(_lifecycle_value_error("a division plane", why))
        end
    end
    for r in _p(sys, :transitions), (_, v) in r.rules
        _reads_neighbors(v) || continue
        _located(sys, r) do
            throw(_lifecycle_value_error("a @transition value", why))
        end
    end
    return nothing
end

# the columns of contact table `t` that `ContactPhase` over relation `rel` reads in a state
# of number type T: the `#ct_` scratch only when it sums in integer units (a weighted
# relation in a float table, or Float16)
function _contact_columns(t, ::Type{T}, rel) where {T}
    CorePotts.contact_scratch(T, rel) && return t
    return NamedTuple{_NEIGHBOR_COLUMNS}(map(k -> getfield(t, k), _NEIGHBOR_COLUMNS))
end

"""The contact table's columns for `ncell` cells (`#ct_` scratch only when it is used)."""
function _neighbor_columns(sys::PottsSystem, T, contact_spec, lat, ncell)
    D = _neighbor_capacity(sys)
    D == 0 && return Pair{Symbol, Any}[]
    t = CorePotts.empty_contacts(D, ncell; T)
    cols = _contact_columns(t, T, CorePotts.relation(contact_spec, lat))
    return Pair{Symbol, Any}[k => v for (k, v) in pairs(cols)]
end

# ---------------------------------------------------------------------------------------
# Lowering

# The fold over the neighbors of `anchor`: the slots of its contact row, in order until
# the first empty one (a row is filled from slot 1 with no gap: an insertion claims a slot
# only after reading every earlier one as taken). The body is lowered in the enclosing
# scope, with the bound neighbor `n` a cell id; `common_surface_area(anchor, n)` there
# reads the slot. With `medium = true` the medium (`n = 0`) comes first, when the anchor
# touches it, and `common_surface_area(anchor, n)` there reads the medium column.
function _lower_neighbor_fold(args, env)
    n, anchor, body, cond = args
    env.mode in (:proposal, :contact, :angle) && throw(_neighbor_scope_error(env))
    ni = info(n)
    T = env.T
    nsym = Symbol(nameof(_unwrap(n)))
    acc, cnt, v, k, a = map(p -> Symbol(p, :_, nsym), (:acc, :cnt, :v, :k, :a))
    op = ni.options.op
    init, step, fin, extra = _fold_steps(ni, n, body, T, nsym, acc, cnt, v, nothing)
    # an `argmax` over no neighbors is 0 (no cell): a cell without neighbors is a valid
    # state, so it does not fail the run as an `argmax` over an empty population does
    op === :argmax && (fin = :($cnt == 0 ? Int32(0) : $(Symbol(:best_, nsym))))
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
    # the environment of the body at slot `kk` of the row (`nothing`: the medium)
    function inner(kk)
        bind = copy(env.bind)
        bind[:__neighbor] = (_unwrap(n), _unwrap(anchor), kk, a)
        return LowerEnv(T, env.mode, bind, env.relname, env.keys)
    end
    st = _refst(env)
    med = if get(ni.options, :medium, false) === true
        im = inner(nothing)
        quote
            # bounds: 0 < a ≤ the columns of contact_nbr = length(contact_medium) (above)
            if @inbounds $st.cell.contact_medium[$a] > 0
                let $nsym = Int32(0)
                    if $(lower(cond, im))
                        $v = $(lower(body, im))
                        $step
                        $cnt += 1
                    end
                end
            end
        end
    else
        nothing
    end
    ik = inner(k)
    return quote
        let $a = PottsDynamics._as_slot($(lower(anchor, env))), $acc = $init, $cnt = 0,
                $(extra...)

            if (0 < $a) & ($a <= size($st.cell.contact_nbr, 2))
                $med
                for $k in 1:size($st.cell.contact_nbr, 1)
                    # bounds: k ≤ the rows of contact_nbr; 0 < a ≤ its columns (above)
                    $nsym = @inbounds $st.cell.contact_nbr[$k, $a]
                    $nsym == 0 && break
                    if $(lower(cond, ik))
                        $v = $(lower(body, ik))
                        $step
                        $cnt += 1
                    end
                end
            end
            $fin
        end
    end
end

function _neighbor_scope_error(env)
    return PottsCompileError(
        "`neighbors(…)` and `common_surface_area(a, b)` are read between sweeps (cell \
            updates and equations, lifecycle rules, link rules, @observed), not in \
            $(_MODE_NAMES[env.mode])"
    )
end

# `common_surface_area(a, b)`: inside a fold over `neighbors(a)`,
# `common_surface_area(a, n)` (either order) reads the bound neighbor's slot; elsewhere a
# search of `a`'s row
function _lower_cell_contact(args, env)
    env.mode in (:proposal, :contact, :angle) && throw(_neighbor_scope_error(env))
    x, y = _unwrap(args[1]), _unwrap(args[2])
    st = _refst(env)
    if haskey(env.bind, :__neighbor)
        n, anchor, k, a = env.bind[:__neighbor]
        if (isequal(x, anchor) && isequal(y, n)) || (isequal(y, anchor) && isequal(x, n))
            # bounds: k and a index the slot the fold reads (k === nothing: the medium,
            # a ≤ length(contact_medium))
            k === nothing && return :($(env.T)(@inbounds $st.cell.contact_medium[$a]))
            return :($(env.T)(@inbounds $st.cell.contact_measure[$k, $a]))
        end
    end
    return :(
        PottsDynamics._contact(
            $(env.T), $st.cell, PottsDynamics._as_slot($(lower(x, env))),
            PottsDynamics._as_slot($(lower(y, env)))
        )
    )
end

"""
The contact measure of slots `a` and `b` in the contact table of `cell`, in `T`: a slot
outside the capacity reads as the medium (0), `common_surface_area(0, b)` is
`common_surface_area(b, 0)`, and equal slots or two media give 0.
"""
@inline function _contact(::Type{T}, cell, a::Int32, b::Int32) where {T}
    m = length(cell.contact_medium)
    a = ifelse((0 < a) & (a <= m), a, Int32(0))
    b = ifelse((0 < b) & (b <= m), b, Int32(0))
    a, b = ifelse(a == 0, (b, a), (a, b))
    (a == 0) | (a == b) && return zero(T)
    return T(CorePotts.contact_measure(cell, a, b))
end

# ---------------------------------------------------------------------------------------
# Observed

"""
A copy of state `u` with a contact table of `D` slots per cell rebuilt from its σ on the
host, for `@observed` reads of `neighbors` and `common_surface_area` (`u` is left
unchanged).
"""
function _fresh_contacts(::Type{T}, u, ctx, D) where {T}
    t = CorePotts.empty_contacts(D, length(u.cell.kind); T)
    cell = merge(u.cell, _contact_columns(t, T, ctx.contact))
    # without the status word: an overflow throws below and leaves the saved state as it was
    model = NamedTuple{filter(!=(CorePotts.MODEL_STATUS), keys(u.model))}(u.model)
    st = CorePotts.CPMState(u.ownership, cell, u.site, model, u.history)
    key = CorePotts.RNGKey(0)
    CorePotts.ContactPhase(:contact)(st, nothing, ctx, key, 0, CorePotts.CPU())
    any(>(0), cell.contact_overflow) && throw(
        ArgumentError(
            "an @observed `neighbors(…)` read: a cell touches more than \
                `max_neighbors = $D` cells; give a larger `max_neighbors`"
        )
    )
    return st
end
