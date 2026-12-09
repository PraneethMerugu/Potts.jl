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
    xs = observed ? _statement_exprs(sys) : _statement_exprs_no_observed(sys)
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
# the observed expressions are walked apart: an `@observed` read alone stores no table
function _statement_exprs_no_observed(sys::PottsSystem)
    obs = Set{UInt}(objectid(_unwrap(o.rhs)) for o in _p(sys, :observed))
    return Any[x for x in _statement_exprs(sys) if !(objectid(_unwrap(x)) in obs)]
end

"""
Check the neighbor folds of `sys` at `mtkcompile`: the contact relation is symmetric and
excludes the origin, and the sweep's temperature does not read them.
"""
function _check_neighbor_folds(sys::PottsSystem, contact_spec, lat)
    _neighbor_capacity(sys; observed = true) == 0 && return nothing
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
            "`neighbors(…)` and `common_surface_area(a, b)` read the contact relation, \
                which includes the origin (a site is not its own neighbor)"
        )
    )
    CorePotts.is_symmetric(r) || throw(
        PottsCompileError(
            "`neighbors(…)` and `common_surface_area(a, b)` read the contact relation, \
                which is not symmetric (each offset needs its negation)"
        )
    )
    return nothing
end

"""The contact table's columns for `ncell` cells (`#ct_` scratch only when weighted)."""
function _neighbor_columns(sys::PottsSystem, T, contact_spec, lat, ncell)
    D = _neighbor_capacity(sys)
    D == 0 && return Pair{Symbol, Any}[]
    t = CorePotts.empty_contacts(D, ncell; T)
    weighted = !(CorePotts.weight(CorePotts.relation(contact_spec, lat), 1) isa Integer)
    keep = weighted ? keys(t) :
        (:contact_nbr, :contact_measure, :contact_medium, :contact_overflow)
    return Pair{Symbol, Any}[k => getfield(t, k) for k in keep]
end

# ---------------------------------------------------------------------------------------
# Lowering

# The fold over the neighbors of `anchor`: the slots of its contact row, in order until
# the first empty one (a row is filled from slot 1 with no gap: an insertion claims a slot
# only after reading every earlier one as taken). The body is lowered in the enclosing
# scope, with the bound neighbor `n` a cell id; `common_surface_area(anchor, n)` there
# reads the slot.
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
    bind = copy(env.bind)
    bind[:__neighbor] = (_unwrap(n), _unwrap(anchor), k, a)
    inner = LowerEnv(T, env.mode, bind, env.relname, env.keys)
    st = _refst(env)
    return quote
        let $a = Potts._as_slot($(lower(anchor, env))), $acc = $init, $cnt = 0,
                $(extra...)

            if (0 < $a) & ($a <= size($st.cell.contact_nbr, 2))
                for $k in 1:size($st.cell.contact_nbr, 1)
                    # bounds: k ≤ the rows of contact_nbr; 0 < a ≤ its columns (above)
                    $nsym = @inbounds $st.cell.contact_nbr[$k, $a]
                    $nsym == 0 && break
                    if $(lower(cond, inner))
                        $v = $(lower(body, inner))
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
            # bounds: k and a index the slot the fold reads
            return :($(env.T)(@inbounds $st.cell.contact_measure[$k, $a]))
        end
    end
    return :(
        Potts._contact(
            $(env.T), $st.cell, Potts._as_slot($(lower(x, env))),
            Potts._as_slot($(lower(y, env)))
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
    keep = !(CorePotts.weight(ctx.contact, 1) isa Integer)
    cols = keep ? t :
        (;
            contact_nbr = t.contact_nbr, contact_measure = t.contact_measure,
            contact_medium = t.contact_medium, contact_overflow = t.contact_overflow,
        )
    cell = merge(u.cell, cols)
    st = CorePotts.CPMState(u.ownership, cell, u.site, u.model, u.history)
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
