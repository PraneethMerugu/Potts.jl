# The cell-scope contact fold (D-150 G1): `count(pred for _ in contacts)` and
# `count(pred for _ in contacts(rel))` in cell scope are the cell's contact pairs (s, s′),
# s in the cell, s′ ∈ R(s) inside the lattice and owned by another cell or the medium, for
# which `pred` holds. `pred` reads the partner's kind `neighbor_kind` (the medium is kind 0)
# and constants, so it is a kind set fixed when the model is built.
#
# Each distinct fold (relation, kind set) is a CorePotts contact-count tracker: an `Int32`
# cell column named by content (`contacts_<relation>_<hash of pred>`), updated by every
# accepted copy (`CorePotts.commit_contact_count!`) and recomputed by the lifecycle
# (`ctx.contact_counts`, a `CorePotts.ContactCounts` among the problem's relations). A model
# that reads no fold generates none of this: its code and fingerprint are unchanged.

"""
The bound variable of a contact fold (`_` in `count(pred for _ in contacts)`): not readable.
"""
const _CONTACT_PARTNER = _tag(
    _sym(:contact_partner),
    Entity(:contact_partner, :_, nothing, (;))
)

"""
    count_contacts(contact_partner, pred, relation)

A contact fold as [`PottsDynamics.updates`](@ref), [`PottsDynamics.hamiltonian`](@ref) and
[`PottsDynamics.drives`](@ref) print it.

The fold is `count(pred for _ in contacts(neighborhood))` in cell scope: the number of the
cell's contact pairs over `relation` whose partner satisfies `pred`. It is symbolic only:
it describes the fold, and a call on numbers throws an `ArgumentError`.

# Arguments
- `contact_partner`: the fold's bound variable.
- `pred`: `true`, or an expression of the partner's kind `neighbor_kind`.
- `relation::Symbol`: the neighborhood's name (`:contact` for `contacts`).

# Returns
- A symbolic term (on symbolic arguments).

See also [`PottsDynamics.updates`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
count_contacts(n, pred, rel) = throw(ArgumentError("`count_contacts` is symbolic-only"))
# `rel::Symbol`, so that a literal `pred = true` still builds the symbolic term
Symbolics.@register_symbolic count_contacts(n, pred, rel::Symbol)

# A fold's tracker symbol (`contacts_<relation>_<hash>`) as its description
# `count_contacts(…)`
function _fold_description(i::Entity)
    return _unwrap(count_contacts(_CONTACT_PARTNER, i.options.pred, i.options.relation))
end

"""
    _contact_fold(fold, body, d::ContactDomain, cond)

`fold(body(_) for _ in contacts(d.relation) if cond(_))` in cell scope: only `count`. The
predicate may read `neighbor_kind` and constants; the result is the cell quantity of the
tracker.
"""
function _contact_fold(fold, body, d::ContactDomain, cond)
    d.per_length && throw(
        ArgumentError(
            "`count(… for _ in contacts(…; per_length = true))`: a pair count has no \
                per-length form; `per_length` applies to `contacts => …` energy terms"
        )
    )
    nameof(fold) === :count || throw(
        ArgumentError(
            "`$(nameof(fold))(… for _ in contacts)`: over a cell's contact pairs only " *
                "`count(pred for _ in contacts)` is available (the number of pairs whose \
                    partner satisfies `pred`)"
        )
    )
    pred = _fold_predicate(body(_CONTACT_PARTNER))
    if cond !== nothing
        c = _fold_predicate(cond(_CONTACT_PARTNER))
        pred = if pred isa Bool
            pred ? c : false
        elseif c isa Bool
            c ? pred : false
        else
            pred & c
        end
    end
    rel = d.relation
    Threads.atomic_add!(_FOLDS_BUILT, 1)
    name = Symbol(:contacts_, rel, :_, string(_fnv64(_symkey(pred)); base = 62))
    return Symbolics.wrap(
        _tag(
            _sym(name), Entity(
                :contact_count, name, nothing, (;
                    relation = rel, pred,
                )
            )
        )
    )
end

# A predicate of a contact fold: `Bool` or a symbolic expression of `neighbor_kind` and
# constants
function _fold_predicate(p)
    p isa Bool && return p
    p isa Num || p isa SymbolicUtils.BasicSymbolic || throw(
        ArgumentError(
            "`count(pred for _ in contacts)`: the predicate must be true or false for \
                each pair, got $(repr(p))"
        )
    )
    _walk(p) do y
        i = info(y)
        if i !== nothing
            (i.role === :builtin && i.name === :neighbor_kind) || throw(
                ArgumentError(
                    "`count(pred for _ in contacts)`: the predicate may read only " *
                        "`neighbor_kind` (the partner's kind; the medium for owner 0) and \
                            constants, not `$(i.name)`"
                )
            )
        elseif SymbolicUtils.issym(y)
            throw(ArgumentError("`count(pred for _ in contacts)`: the predicate reads \
                `$y`; it may read only `neighbor_kind` and constants"))
        end
    end
    return _unwrap(p)
end

"""The kind set of predicate `pred` over the kinds `0:nk-1` (bit `k`: kind `k` counts)."""
function _fold_mask(pred, nk::Integer, name)
    nk <= 64 ||
        throw(PottsCompileError("`count(… for _ in contacts)` supports models with at \
            most 63 cell kinds"))
    m = UInt64(0)
    for k in 0:(nk - 1)
        v = if pred isa Bool
            pred
        else
            _unwrap(
                Symbolics.substitute(
                    pred, Dict{Any, Any}(
                        _unwrap(B.neighbor_kind) =>
                            k
                    ); fold = Val(true)
                )
            )
        end
        v isa SymbolicUtils.BasicSymbolic && SymbolicUtils.isconst(v) &&
            (v = SymbolicUtils.unwrap_const(v))
        v isa Bool || throw(
            PottsCompileError(
                "`count(pred for _ in contacts)` (`$name`): the predicate is not true or " *
                    "false for partner kind $k (it gives `$v`)"
            )
        )
        v && (m |= UInt64(1) << k)
    end
    return m
end

"""
The distinct contact folds read by the statements of `sys`, sorted by name:
`(name, relation, pred)`.
"""
function _contact_folds(sys::PottsSystem)
    found = Dict{Symbol, Entity}()
    for x in _statement_exprs(sys)
        _walk(x) do y
            i = info(y)
            i !== nothing && i.role === :contact_count && (found[i.name] = i)
        end
    end
    return [
        (i.name, i.options.relation, i.options.pred)
            for i in (found[k] for k in sort!(collect(keys(found))))
    ]
end

"""
The contact-count trackers of a compiled model: `(name, relation, mask)` per fold, with
the contact neighborhood `:contact` or a neighborhood declared in `@neighborhoods`.
"""
_contact_trackers(c::CompiledPottsSystem) = getfield(c, :contact_trackers)

"""Relation spec of a fold over `rel` (checked by `_check_contact_folds`)."""
function _fold_spec(rel::Symbol, relations, contact_spec)
    return rel === :contact ? contact_spec : relations[rel]
end

"""
Check the folds of `sys` at `mtkcompile`: their relations are declared, symmetric and
exclude the origin, the kinds fit the mask, and none is read by the sweep's temperature (it
is read between copies, while concurrent copies change the counts). Returns the largest
relation radius (the copy's footprint reads that far: the commit updates the target's
neighbors' counts) and the trackers `(name, relation, mask)`, which `mtkcompile` stores.
"""
function _check_contact_folds(sys::PottsSystem, relations, contact_spec, lat)
    none = (0, Tuple{Symbol, Symbol, UInt64}[])
    _may_have(sys, :folds) || return none
    folds = _contact_folds(sys)
    isempty(folds) && return none
    haskey(relations, :contact_counts) &&
        throw(PottsCompileError("the neighborhood name `contact_counts` is reserved"))
    _walk(_p(sys, :sweep).temperature) do y
        i = info(y)
        i !== nothing && i.role === :contact_count && throw(
            PottsCompileError(
                "`count(… for _ in contacts)` is not available in the @sweep " *
                    "temperature: it is a cell quantity, exact between sweeps, and the \
                        temperature is read during the sweep"
            )
        )
    end
    nk = length(_p(sys, :kinds))
    rad = 0
    trackers = Tuple{Symbol, Symbol, UInt64}[]
    for (name, rel, pred) in folds
        rel === :contact || haskey(relations, rel) || throw(
            PottsCompileError(
                "`count(… for _ in contacts($rel))`: neighborhood `$rel` is not declared \
                    in @neighborhoods"
            )
        )
        r = CorePotts.relation(_fold_spec(rel, relations, contact_spec), lat)
        CorePotts.has_origin(r) && throw(
            PottsCompileError(
                "`count(… for _ in contacts$(rel === :contact ? "" : "($rel)"))`: " *
                    "the neighborhood includes the origin (a site is not its own partner)"
            )
        )
        CorePotts.is_symmetric(r) || throw(
            PottsCompileError(
                "`count(… for _ in contacts$(rel === :contact ? "" : "($rel)"))`: " *
                    "the neighborhood is not symmetric (each offset needs its negation)"
            )
        )
        push!(trackers, (name, rel, _fold_mask(pred, nk, name)))
        rad = max(rad, CorePotts.radius(r))
    end
    return rad, trackers
end

"""The per-copy updates of the model's contact counts (generated `commit!`)."""
function _contact_count_commits(c::CompiledPottsSystem)
    return Any[
        :(
            CorePotts.commit_contact_count!(
                st.cell.$n, st.ownership, st.cell.kind,
                $(r === :contact ? :(ctx.contact) : :(ctx.$r)),
                $m, ctx.lattice, prop
            )
        ) for (n, r, m) in _contact_trackers(c)
    ]
end

"""The initial count columns (`Int32`) of the model's folds, from σ."""
function _contact_count_columns(c::CompiledPottsSystem, σ, kinds, lat, ncell)
    return Pair{Symbol, Any}[
        n => CorePotts.recompute_contact_count(
            σ, kinds, lat,
            _fold_spec(r, getfield(c, :relations), getfield(c, :contact_spec)), m, ncell
        )
            for (n, r, m) in _contact_trackers(c)
    ]
end

"""
`relations` with `contact_counts` (the lifecycle's rebuild list) when the model has folds.
Not specialized on the relations' type: one compiled method serves every model (a model
without folds only returns its argument).
"""
function _with_contact_counts(c::CompiledPottsSystem, @nospecialize(relations::NamedTuple))
    ts = _contact_trackers(c)
    isempty(ts) && return relations
    nk = length(_p(getfield(c, :sys), :kinds))
    cc = CorePotts.ContactCounts(
        Tuple(
            CorePotts.ContactCount(
                n, _fold_spec(r, getfield(c, :relations), getfield(c, :contact_spec)),
                m; kinds = nk
            )
                for (n, r, m) in ts
        )
    )
    return merge(relations, (; contact_counts = cc))
end

"""
`relations` with `contact_pairs`, the per-pair contact store over the `contact` relation,
when the model has an `interfaces` term (D-386). As `_with_contact_counts`, not specialized
on the relations' type.
"""
function _with_contact_pairs(c::CompiledPottsSystem, @nospecialize(relations::NamedTuple))
    isempty(getfield(c, :interface_terms)) && return relations
    return merge(
        relations, (; contact_pairs = CorePotts.ContactPairs(getfield(c, :contact_spec)))
    )
end
# The store's slots per cell: the largest `max_neighbors` of the model's `interfaces` terms
_max_neighbors(c::CompiledPottsSystem) = maximum(
    d.max_neighbors for (d, _) in getfield(c, :interface_terms)
)

# The store's initial columns; a cell with more partners than slots names `max_neighbors`
function _interface_store(c::CompiledPottsSystem, σ, lat, ncell, anchor)
    n = _max_neighbors(c)
    try
        return CorePotts.contact_pair_state(
            σ, lat, getfield(c, :contact_spec), ncell; degree = n, anchor
        )
    catch err
        err isa ArgumentError && occursin("slots of the contact pair store", err.msg) ||
            rethrow()
        throw(
            ArgumentError(
                replace(
                    err.msg, "`degree = $n`" => "`max_neighbors = $n`",
                    "contact_pair_state: pass a larger `degree`" =>
                        "pass a larger `max_neighbors` to `interfaces(…)`"
                )
            )
        )
    end
end

# One walker for every op set: the ops sit in a `Vector{Any}`, so all calls share one
# closure type and one compiled `_walk` (the precompile workload's `PottsProblem` compiles
# it). A closure capturing a function would compile a fresh walk per function: +0.1 s on a
# cold `PottsProblem` (D-137).
const _DRAW_OPS = Any[random_uniform, random_normal, random_normal_above]
const _BOUNDED_DRAW_OPS = Any[random_normal_above]
function _has_any_op(x, ops::Vector{Any})
    found = Ref(false)
    _walk(y -> (iscall(y) && _is_one_of(operation(y), ops) && (found[] = true)), x)
    return found[]
end

_is_one_of(op, ops::Vector{Any}) = any(o -> o === op, ops)

"""Whether `x` draws (`rand()`, `randn()`, `randn(μ, σ; lower_bound)`)."""
_has_draw(x) = _has_any_op(x, _DRAW_OPS)

"""
Every expression of the model's statements, for walks that look for a feature. With
`observed = false` the `@observed` right sides are left out.
"""
function _statement_exprs(sys::PottsSystem; observed::Bool = true)
    obs = observed ? _p(sys, :observed) : ()
    return Any[
        (u.eq.rhs for u in _p(sys, :updates))..., (u.eq.lhs for u in _p(sys, :updates))...,
        (eq.rhs for eq in _p(sys, :equations))..., (d.when for d in _p(sys, :divisions))...,
        (r for d in _p(sys, :divisions) for (_, r) in d.rules if !(r isa Halve))...,
        (x for d in _p(sys, :divisions) for x in _along_exprs(d))...,
        _event_rule_exprs(sys)...,
        (r.when for r in _p(sys, :link_rules))..., (o.rhs for o in obs)...,
        (e.expr for e in _p(sys, :energies))..., (d.expr for d in _p(sys, :drives))...,
        (c.expr for c in _p(sys, :constraints) if c.kind === :expr)...,
        _p(sys, :sweep).temperature,
        (x for b in _p(sys, :discrete) for x in b.next)...,
        (x for v in _p(sys, :converts) for x in _convert_exprs(v))..., _bcs_exprs(sys)...,
    ]
end

"""
Whether the model's state carries a status word: it has a bounded draw or a fold that can
fail (`argmax` over nothing, `only` over no element or several).
"""
function _has_status_word(sys::PottsSystem)
    return _has_bounded_draw(sys) || _has_checked_fold(sys) || _neighbor_capacity(sys) > 0
end

function _has_checked_fold(sys::PottsSystem)
    _may_have(sys, :checked) || return false
    found = Ref(false)
    for x in _statement_exprs(sys)
        _walk(x) do y
            (iscall(y) && operation(y) in (gather, population, neighbor_fold)) || return
            get(info(arguments(y)[1]).options, :op, nothing) in (:argmax, :only) &&
                (found[] = true)
        end
        found[] && return true
    end
    return false
end

"""
Whether the model has a bounded draw (`randn(μ, σ; lower_bound)`).
"""
function _has_bounded_draw(sys::PottsSystem)
    _may_have(sys, :bounded) || return false
    hit(x) = _has_any_op(x, _BOUNDED_DRAW_OPS)
    any(u -> hit(u.eq.rhs), _p(sys, :updates)) && return true
    any(eq -> hit(eq.rhs), _p(sys, :equations)) && return true
    for d in _p(sys, :divisions)
        hit(d.when) && return true
        any(((_, r),) -> !(r isa Halve) && hit(r), d.rules) && return true
    end
    any(hit, _event_rule_exprs(sys)) && return true
    any(r -> hit(r.when), _p(sys, :link_rules)) && return true
    return any(b -> any(hit, b.next), _p(sys, :discrete))
end
