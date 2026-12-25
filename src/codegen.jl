# Code generation: a `CompiledPottsSystem` and a scalar type → the functions of a
# `CorePotts.CPMFunction` (RuntimeGeneratedFunctions, `drop_expr`'d so they are isbits and
# GPU-safe), plus the brute-force `total_energy` used for self-verification.

"""
Compile a function expression to a RuntimeGeneratedFunction without its expression, whose
body is inlined at every call (`InlineRGF`).
"""
function _rgf(ex)
    log = _GENERATED[]
    log === nothing || push!(log, ex)
    # the inline meta goes in after the log push, so the recorded expression, the
    # fingerprint (D-016) and `generated_code` do not change
    g = RuntimeGeneratedFunctions.drop_expr(
        RuntimeGeneratedFunctions.RuntimeGeneratedFunction(
            @__MODULE__, @__MODULE__, _with_inline_meta(ex)
        )
    )
    return InlineRGF(g)
end

# A generated function whose body is inlined where it is called (D-403). A call that is not
# inlined builds the function's argument tuple on the stack twice, and the CPU backend
# (PoCL) counts that stack as private memory per work item: the checkerboard's block
# kernel then needed over 4 KiB per item, which keeps KernelAbstractions' launches off
# Julia's threads. Both parts are needed: the inline meta lets the body inline into the
# RuntimeGeneratedFunction's call method, and the `@inline` at the call inlines that method
# into the caller. Isbits and of size 0, as the function it wraps.
struct InlineRGF{G} <: Function
    g::G
end
@inline (w::InlineRGF)(args::Vararg{Any, N}) where {N} = @inline w.g(args...)

function _with_inline_meta(ex::Expr)
    ex.head in (:->, :function) || error("_rgf: not a function expression: $(ex.head)")
    return Expr(ex.head, ex.args[1], Expr(:block, Expr(:meta, :inline), ex.args[2]))
end

# The expressions compiled while building one problem (D-016 fingerprints, `generated_code`)
const _GENERATED = Base.ScopedValues.ScopedValue{Union{Nothing, Vector{Any}}}(nothing)

"""
Run `f()` and return `(result, exprs)`: every function expression compiled by `_rgf` in it.
"""
function _recording(f)
    log = Any[]
    r = Base.ScopedValues.with(f, _GENERATED => log)
    return r, log
end

"""Hash of generated code, independent of line numbers and the install path."""
function _code_hash(exprs, h::UInt = zero(UInt))
    return foldl(
        (h, ex) -> hash(string(_commutative_order!(_strip_lines!(deepcopy(ex)))), h), exprs;
        init = h
    )
end

# Symbolics orders the terms of a sum or product by hashes that involve function identities,
# so the operand order of generated `+`/`*` calls can differ between builds of the same
# source, and so can their grouping into nested binary calls. The fingerprint reads them
# flattened across same-operator nesting and in a canonical order (by printed operand): the
# same model on another checkout or build fingerprints alike (order and grouping change
# rounding only, not the model).
function _commutative_order!(ex)
    ex isa Expr || return ex
    foreach(_commutative_order!, ex.args)
    if ex.head === :call && length(ex.args) > 2 &&
            any(f -> ex.args[1] === f, (:+, :*, +, *))
        op = ex.args[1]
        flat = Any[]
        for a in @view ex.args[2:end]
            if a isa Expr && a.head === :call && length(a.args) > 2 && a.args[1] === op
                append!(flat, @view a.args[2:end])
            else
                push!(flat, a)
            end
        end
        sort!(flat; by = string)
        resize!(ex.args, 1)
        append!(ex.args, flat)
    end
    return ex
end

# Every line number out of an expression, including those macro calls carry (`@inbounds`
# records the generating file's path, which would tie the fingerprint to the checkout).
function _strip_lines!(ex)
    ex isa Expr || return ex
    Base.remove_linenums!(ex)
    ex.head === :macrocall && length(ex.args) >= 2 && ex.args[2] isa LineNumberNode &&
        (ex.args[2] = nothing)
    foreach(_strip_lines!, ex.args)
    return ex
end

# `key`: the RNG key in scope (functions of the MCS phases and lifecycle); enables `rand()`.
_draws(key, mcs, entity) = key === nothing ? () : (:__draw => (key, mcs, entity),)

# A cell's draws are addressed by id and generation (INTERNALS §1.4), so a reused id never
# replays the randomness of the cell that held it before.
_cell_entity(c) = :(CorePotts.cell_entity($c, @inbounds st.cell.generation[$c]))

function _cell_env(
        T, c, relname; kind = :(PottsDynamics._cellkind(st, $c)),
        mcs = nothing, key = nothing, extra = ()
    )
    # bounds: c is a cell id ≤ capacity (the compiler accepts only cell-valued indices)
    return LowerEnv(
        T, :cell,
        Dict{Symbol, Any}(
            _draws(key, mcs, _cell_entity(c))..., :volume =>
                :($T(@inbounds st.cell.volume[$c])),
            :surface => :(@inbounds st.cell.surface[$c]), :kind => kind, :id => c,
            :generation => :(@inbounds st.cell.generation[$c]), :__cell => c,
            :birth => :(PottsDynamics._birth(st.cell, $c)),
            (n => _shape_call(n, T, c) for n in _SHAPE_NAMES)...,
            :euler => :($T(@inbounds st.cell.euler[$c])), :euler_full =>
                :($T(@inbounds st.cell.$(_EULER_FULL[])[$c])),
            (
                n => :($T(@inbounds st.cell.$(_pieces_column(n))[$c]))
                    for n in _PIECES_NAMES
            )...,
            :cluster => :(CorePotts.cluster_of(st.cell, $c)),
            :cluster_volume =>
                :(
                $T(
                    PottsDynamics._cellval(
                        st.cell.cluster_volume,
                        CorePotts.cluster_of(st.cell, $c)
                    )
                )
            ),
            :cluster_surface =>
                :(
                PottsDynamics._cellval(
                    st.cell.cluster_surface,
                    CorePotts.cluster_of(st.cell, $c)
                )
            ),
            (mcs === nothing ? () : (:mcs => mcs,))..., extra...
        ),
        relname
    )
end

# Shape descriptor `n` (`_SHAPE_NAMES`) of cell `c`, a nonzero cell id: as stored, or with
# site `x` added (`dv = +1`) or removed (`dv = -1`)
_shape_call(n, T, c) = :(CorePotts.$n($T, st.cell, ctx.lattice, $c))
function _shape_call(n, T, c, x, dv)
    return :(CorePotts.$(Symbol(n, :_after))($T, st.cell, ctx.lattice, $c, $x, $dv))
end

# A cluster named by its root `r` (cluster terms): its trackers, the root's kind and
# variables.
function _cluster_env(T, r, relname; δ = nothing)
    # bounds: r is a cluster root, a cell id ≤ capacity
    return LowerEnv(
        T, :cell,
        Dict{Symbol, Any}(
            :cluster_volume => :($T(@inbounds st.cell.cluster_volume[$r])),
            :cluster_surface => :(@inbounds st.cell.cluster_surface[$r]), :kind =>
                :(PottsDynamics._cellkind(st, $r)),
            :id => r, :__cell => r, (δ === nothing ? () : (:δcluster_surface => δ,))...
        ),
        relname
    )
end

function _site_env(T, i, relname; mcs = nothing, key = nothing)
    return LowerEnv(
        T, :site,
        Dict{Symbol, Any}(
            # bounds: i is a site index ≤ nsites = length(st.ownership)
            _draws(key, mcs, i)..., :owner => :(@inbounds st.ownership[$i]),
            :kind => :(CorePotts.owner_kind(st, $i)), :__site => i,
            :position => :(PottsDynamics._position($T, ctx, $i)), :site => i,
            (mcs === nothing ? () : (:mcs => mcs,))...
        ),
        relname
    )
end

# The lattice of the model being generated, for the lowering: the Euler and pieces columns
# its adjacency reads and its lattice size
function _with_model_scope(f, c::CompiledPottsSystem)
    return Base.ScopedValues.with(
        f, _EULER_FULL => getfield(c, :euler_full_column),
        _PIECES_HEX => getfield(c, :pieces_hex),
        _LATTICE_DIMS => Tuple(_p(getfield(c, :sys), :lattice).dims)
    )
end

# The column `euler(; adjacency = :full)` reads in the model being generated: `:euler` on a
# hexagonal lattice (one self-dual adjacency, D-192 Q4), else `:euler_full`
const _EULER_FULL = Base.ScopedValues.ScopedValue{Symbol}(:euler_full)
_euler_column(name::Symbol) = name === :euler_full ? _EULER_FULL[] : name

# The model being generated is on a hexagonal lattice (`pieces(; adjacency = :full)`
# reads the `:face` columns, `Global(; adjacency = :full)` is `:face`), and its lattice size
# (the window's box capacity)
const _PIECES_HEX = Base.ScopedValues.ScopedValue{Bool}(false)
const _LATTICE_DIMS = Base.ScopedValues.ScopedValue{Tuple}(())
function _pieces_column(name::Symbol)
    if !_PIECES_HEX[]
        return name
    elseif name === :pieces_full
        return :pieces
    elseif name === :largest_piece_full
        return :largest_piece
    else
        return name
    end
end

# the MCS duration of system `sys` (`@sweep`'s `mcs_duration`), as the run clock: Float64
_mcs_duration(sys) = Float64(_p(sys, :sweep).mcs_duration)
# the copy scope of compiled system `c` with relation names `rn`
_copy_env(T, c, rn) = _proposal_env(T, rn, _mcs_duration(getfield(c, :sys)))

# `dt`: the MCS duration (`mcs_duration` of `@sweep`), the clock of copy-scope `time`
function _proposal_env(T, relname, dt::Float64)
    return LowerEnv(
        T, :proposal,
        Dict{Symbol, Any}(
            :source => :source,
            :target => :target, :old => :old, :new => :new, :__kind_of =>
                (:old => :k_old, :new => :k_new),
            :local_components =>
                :(Int32(CorePotts.local_components(st.ownership, ctx, prop))),
            :ring_arcs => :(Int32(CorePotts.ring_arcs(st.ownership, ctx, prop))),
            :ring_cells => :(Int32(CorePotts.ring_cells(st.ownership, ctx, prop))),
            :ring_medium => :(Int32(CorePotts.ring_medium(st.ownership, ctx, prop))),
            # D-188: functions of (source, target) and of the sweep's MCS alone; code is
            # emitted only where a model reads them (`direction[k]`, `position[s][k]`,
            # `mcs`, `time`). `time` is `mcs × mcs_duration`, as the ODE clock at a step's
            # start (P6.4a)
            :direction => :(PottsDynamics._direction($T, ctx, source, target)), :mcs =>
                :(PottsDynamics._copy_mcs(ctx)),
            :time => :($T(PottsDynamics._copy_mcs(ctx)) * $(T(dt)))
        ),
        relname
    )
end

# a contact pair (s, s′): owners `a`, `n`, their kinds, the relation weight, and the sites
# (site variables `x ≡ x[site]`, `x′ ≡ x[neighbor_site]`)
function _contact_env(T, a, ka, n, kn, w, site, neighbor_site, relname; extra = ())
    return LowerEnv(
        T, :contact,
        Dict{Symbol, Any}(
            :kind => ka, :neighbor_kind => kn, :owner => a, :neighbor_owner => n, :weight =>
                w,
            :__site => site, :site => site, :neighbor_site => neighbor_site, :__cell => a,
            extra...
        ), relname
    )
end

# (`after`: the bindings of `_after_copy_binds`, for the link energy after a copy; `edge`:
# the slot `(k, c)` that holds the link variables, by default `a`'s)
function _edge_env(
        T, a, b, k, d, relname; mcs = nothing, mode = :edge, after = (), edge = (k, a)
    )
    return LowerEnv(
        T, mode,
        Dict{Symbol, Any}(
            :a => a, :b => b, :distance => d, :__edge => edge,
            (mcs === nothing ? () : (:mcs => mcs,))..., after...
        ), relname
    )
end

# An angle term's environment: the triple `a – pivot – b` and its geometry (`after` as for
# `_edge_env`)
function _angle_env(T, p, q, n, θ, κ, relname; after = ())
    return LowerEnv(
        T, :angle,
        Dict{Symbol, Any}(
            :a => p, :b => n, :pivot => q, :angle => θ, :curvature => κ, after...
        ),
        relname
    )
end
# A link or angle term after a copy (D-398): a cell value of the copy's two cells `old` and
# `new` is its value after the copy, of any other cell its stored value, which the copy
# does not change. The moment descriptors of `old` and `new` come from the locals
# `_interface_prelude` binds once per copy (their names are added to `shapes`); `volume` is
# `V ∓ 1`, `surface` adds the copy's surface changes `δs_old`, `δs_new` (computed in the ΔH
# body whenever a term reads `surface`). The medium (0) has no shape: 0. `used[]` is set
# when the term reads any of them.
function _after_copy_binds(T, shapes, used)
    shape = function (n, j)
        push!(shapes, n)
        used[] = true
        o, w = _interface_shape_local(n, :old), _interface_shape_local(n, :new)
        stored = _shape_call(n, T, :ˍc)
        return :(
            let ˍc = $j
                ˍc == 0 ? zero($T) : ˍc == old ? $o : ˍc == new ? $w : $stored
            end
        )
    end
    cellval = function (n, j)
        used[] = true
        n === :volume && return :(
            let ˍc = $j
                $T(PottsDynamics._cellval(st.cell.volume, ˍc)) +
                    (ˍc == old ? -one($T) : ˍc == new ? one($T) : zero($T))
            end
        )
        return :(
            let ˍc = $j
                PottsDynamics._cellval(st.cell.surface, ˍc) +
                    (ˍc == old ? δs_old : ˍc == new ? δs_new : zero(δs_old))
            end
        )
    end
    return (:__shape => shape, :__after_cell => cellval)
end
# An `interfaces` term's environment (D-386): the pair `(ia, ib)` of CorePotts
# `interface_at` or `interface_pairs` (`swap`: `a` is `ib`), its kinds `ˍka`, `ˍkb`, and its
# geometry `ˍg = (n, ℓa, ℓb, εa, εb)`. A moment descriptor of `a` or `b` is its value
# before the copy, or after it (`after`): `eccentricity` from `ˍg`, the others of `old` and
# `new` from the locals `_interface_prelude` binds (their names are added to `shapes`).
function _interface_env(T, rn; after::Bool, swap::Bool = false, shapes = nothing)
    a, b = swap ? (:ib, :ia) : (:ia, :ib)
    shape = function (n, j)
        n === :eccentricity && j === :ia && return :(ˍg[4])
        n === :eccentricity && j === :ib && return :(ˍg[5])
        stored = _shape_call(n, T, :ˍc)
        val = if after
            shapes === nothing || push!(shapes, n)
            o, w = _interface_shape_local(n, :old), _interface_shape_local(n, :new)
            :(ˍc == old ? $o : ˍc == new ? $w : $stored)
        else
            stored
        end
        # the medium (0) has no shape: 0
        return :(
            let ˍc = $j
                ˍc == 0 ? zero($T) : $val
            end
        )
    end
    return LowerEnv(
        T, :interface,
        Dict{Symbol, Any}(
            :a => a, :b => b, :common_surface_area => :($T(ˍg[1])),
            :__interface => :ˍg, :__pair => (:ia, :ib),
            :__kind_of => [(:ia, :ˍka), (:ib, :ˍkb)], :__shape => shape,
        ),
        rn
    )
end
_interface_shape_local(n, side) = Symbol(:ˍ, n, :_, side)
# The descriptors `shapes` of `old` and `new` after the copy, once per copy
function _interface_prelude(T, shapes)
    return Any[
        :(
            $(_interface_shape_local(n, side)) = $side == 0 ? zero($T) :
                $(_shape_call(n, T, side, :(prop.x), dv))
        ) for n in sort!(collect(shapes)) for (side, dv) in ((:old, -1), (:new, 1))
    ]
end
# The energy of one pair `(ia, ib)` with kinds `ˍka`, `ˍkb` and geometry `ˍg`, summed over
# the model's `interfaces` terms. A pair that matches a term's kinds in one order is
# evaluated in that order; in both orders, the mean of the two (once when the term is
# symmetric in `a` and `b`).
function _interface_pair_energy(c::CompiledPottsSystem, T, rn; after::Bool, shapes)
    swapped = Dict(_unwrap(B.a) => _unwrap(B.b), _unwrap(B.b) => _unwrap(B.a))
    terms = Any[]
    for (d, E) in getfield(c, :interface_terms)
        Ka, Kb = d.kinds_a, d.kinds_b
        fw = :($(_kindtest(:ˍka, Ka)) && $(_kindtest(:ˍkb, Kb)))
        rv = :($(_kindtest(:ˍkb, Ka)) && $(_kindtest(:ˍka, Kb)))
        ef = lower(E, _interface_env(T, rn; after, shapes))
        sym = isequal(
            _unwrap(Symbolics.substitute(_unwrap(E), swapped; fold = Val(false))),
            _unwrap(E)
        )
        push!(
            terms, if sym
                :(($(Ka == Kb ? fw : :($fw || $rv))) ? $ef : zero($T))
            else
                er = lower(E, _interface_env(T, rn; after, swap = true, shapes))
                if Ka == Kb
                    :($fw ? ($ef + $er) / 2 : zero($T))
                else
                    quote
                        ˍfw = $fw
                        ˍrv = $rv
                        ˍfw & ˍrv ? ($ef + $er) / 2 : ˍfw ? $ef : ˍrv ? $er : zero($T)
                    end
                end
            end
        )
    end
    return length(terms) == 1 ? only(terms) : Expr(:call, :+, terms...)
end

# Angle energies grouped by relationship, in declaration order.
function _angle_energies(c::CompiledPottsSystem)
    return [
        (r.name, sum(E for (q, E) in getfield(c, :angle_terms) if q === r.name))
            for r in getfield(c, :relationships)
            if any(t -> first(t) === r.name, getfield(c, :angle_terms))
    ]
end

# Relationship `r`'s link store in cell state `cell` (CorePotts `relationships.jl`): a
# NamedTuple view of its adjacency and, with `payloads`, its link-variable columns.
_adjacency(r::Symbol, cell = :(st.cell)) = :($cell.$(CorePotts.adjacency_name(r)))
function _link_store(
        c::CompiledPottsSystem, r::Symbol, cell = :(st.cell);
        payloads::Bool = false
    )
    cols = Any[Expr(:kw, :links, _adjacency(r, cell))]
    payloads && for x in getfield(c, :edge_vars)[r]
        n = Symbol(:link_, info(x).name)
        push!(cols, Expr(:kw, n, :($cell.$n)))
    end
    return Expr(:tuple, Expr(:parameters, cols...))
end
# Edge energies grouped by relationship, in declaration order.
function _edge_energies(c::CompiledPottsSystem)
    return [
        (r.name, sum(E for (q, E) in getfield(c, :edge_terms) if q === r.name))
            for r in getfield(c, :relationships)
            if any(t -> first(t) === r.name, getfield(c, :edge_terms))
    ]
end

# ---------------------------------------------------------------------------------------
# One shell read per generated function

# CorePotts kernels that read the target's shell from their first argument, σ or a
# `CorePotts.ShellRead`
const _SHELL_KERNELS = (
    :local_rule, :arc_or_pair, :simple_point, :euler_change, :local_components, :ring_arcs,
    :ring_cells, :ring_medium,
)
# what each CorePotts shell-reading call is, as the model names it (`_shell_quantities`)
const _SHELL_QUANTITY = Dict(
    :local_rule => "Local", :arc_or_pair => "ArcOrPair", :simple_point => "Simple",
    :euler_change => "euler", :local_components => "local_components",
    :ring_arcs => "ring_arcs",
    :ring_cells => "ring_cells", :ring_medium => "ring_medium",
    :shell_pieces => "pieces(…, shell(…))",
    :global_keeps => "Global", :global_gains => "Global", :global_defer => "Global",
    :pieces_after! => "pieces/largest_piece", :pieces_defer => "pieces/largest_piece"
)
"""
The model-facing names of the shell-based quantities the expressions `exs` read, sorted.
"""
function _shell_quantities(exs)
    acc = Set{String}()
    walk(x) = x isa Expr ? (_shell_quantity!(acc, x); foreach(walk, x.args)) : nothing
    foreach(walk, exs)
    return sort!(collect(acc))
end
function _shell_quantity!(acc, x::Expr)
    x.head === :call && x.args[1] isa Expr && x.args[1].head === :. &&
        x.args[1].args[1] === :CorePotts || return
    q = x.args[1].args[2]
    q isa QuoteNode && haskey(_SHELL_QUANTITY, q.value) &&
        push!(acc, _SHELL_QUANTITY[q.value])
    return
end
function _is_shell_call(x)
    return x isa Expr && x.head === :call && length(x.args) >= 4 && x.args[1] isa Expr &&
        x.args[1].head === :. && x.args[1].args[1] === :CorePotts &&
        x.args[1].args[2] in QuoteNode.(_SHELL_KERNELS) && x.args[2] == :(st.ownership)
end
function _count_shell_calls(x)
    if x isa Expr
        return Int(_is_shell_call(x)) +
            sum(_count_shell_calls, x.args; init = 0)
    else
        return 0
    end
end
function _on_shell(x)
    if x isa Expr
        if _is_shell_call(x)
            return Expr(:call, x.args[1], :shell_read, map(_on_shell, x.args[3:end])...)
        else
            return Expr(x.head, map(_on_shell, x.args)...)
        end
    else
        return x
    end
end

"""
`f` with every shell kernel reading one `CorePotts.read_shell` bound at its top, when two
or more kernels read the shell; otherwise `f` unchanged (a single read is already one
read, and the generated code of models with no or one shell kernel stays as it was).
"""
function _share_shell(f::Expr)
    args, body = f.args
    _count_shell_calls(body) >= 2 || return f
    return Expr(
        :->,
        args,
        Expr(
            :block, :(shell_read = CorePotts.read_shell(st.ownership, ctx, prop)),
            _on_shell(body)
        )
    )
end

function _kindtest(k, kinds)
    if isempty(kinds)
        return true
    else
        return foldl(
            (a, b) -> :($a || $b),
            [:($k == $x) for x in kinds]
        )
    end
end

const _PROP_LOCALS = quote
    old = prop.old
    new = prop.new
    target = prop.target
    source = prop.source
    k_old = PottsDynamics._cellkind(st, old)  # `kind[old]`/`kind[new]` read these (D-014)
    k_new = PottsDynamics._cellkind(st, new)
end

# ---------------------------------------------------------------------------------------
# delta_H

# Operations a pair-only subexpression may use: those that cannot throw, so evaluating one
# outside the branch that used it is safe (`log`, `sqrt` and powers stay in their branch)
const _HOIST_SAFE = (+, -, *, /, exp, max, min, abs, ifelse)

# Code that may run for a contact pair whose term is then discarded (`_contact_pair`): a
# neighbor outside the lattice (read at the target itself), the copy's own cell (`n == new`,
# `n == old`), or the medium on both sides. Its reads are valid there (cell ids in
# `0:capacity`, sites in `1:nsites`, kinds in `0:nk - 1`), so it is safe when nothing in it
# can throw or write: generated code of these forms only, with these calls. Anything else
# (`sqrt`, `log`, a real power, integer division, a fold that sets a status bit, cell
# references, registered functions) keeps the contact loop's branches. A fold over cells
# that the sweep reads from its snapshot (`st.model`) is a plain read.
const _SPECULATION_SAFE_OPS = (
    +, -, *, /, exp, max, min, abs, ifelse, ==, !=, <, <=, >, >=, !, &, |, xor, isless,
    zero, one,
)
const _SPECULATION_SAFE_NAMES = (
    :+, :-, :*, :/, :exp, :max, :min, :abs, :ifelse, :(==), :!=, :<, :<=, :>, :>=, :!,
    :&, :|, :xor, :isless, :zero, :one, :size, :(:),
)
# qualified helpers (`PottsDynamics._cellval`, …): reads with a bounds proof for every cell
# id in `0:capacity` and site in `1:nsites`, and conversions that cannot throw
const _SPECULATION_SAFE_HELPERS = (
    "PottsDynamics._cellval", "PottsDynamics._cellkind", "PottsDynamics._slotval",
    "PottsDynamics._slotkind", "PottsDynamics._tofloat", "PottsDynamics._nonzero",
    "PottsDynamics._coarse_site", "PottsDynamics._LagView", "PottsDynamics._CellLagView",
    "PottsDynamics._window_start",
    "PottsDynamics.LatticeFields.Compile.powi", "CorePotts.cluster_of",
    "CorePotts.same_cluster", "CorePotts.owner_kind", "CorePotts.weight",
)
function _speculation_safe(ex)
    ex isa Union{Symbol, Number, QuoteNode, LineNumberNode, Nothing, Type} && return true
    ex isa Expr || return false
    h, a = ex.head, ex.args
    h in (:block, :let, :if, :elseif, :&&, :||, :tuple, :ref, :for) &&
        return all(_speculation_safe, a)
    h === :. && return length(a) == 2 && a[2] isa QuoteNode && _speculation_safe(a[1])
    h === :(=) && return a[1] isa Symbol && _speculation_safe(a[2])
    h === :macrocall &&
        return a[1] === Symbol("@inbounds") && all(_speculation_safe, a[2:end])
    h === :call || return false
    f = a[1]
    # `Int(k)` of a kind (a kind table's index): `k_new`, `k_old`, `k_n` or a kind read
    f === :Int && return length(a) == 2 && _is_kind_code(a[2])
    ok = if f isa Symbol
        f in _SPECULATION_SAFE_NAMES
    elseif f isa Type
        # a conversion to a float type (the model's scalar type) cannot throw
        f <: AbstractFloat
    elseif f isa Expr
        f.head === :. && string(f) in _SPECULATION_SAFE_HELPERS
    else
        any(g -> f === g, _SPECULATION_SAFE_OPS)
    end
    return ok && all(_speculation_safe, a[2:end])
end

_is_kind_code(x) = x isa Integer || x in (:k_new, :k_old, :k_n) || (
    x isa Expr && x.head === :call && x.args[1] isa Expr &&
        string(x.args[1]) in
        ("PottsDynamics._cellkind", "PottsDynamics._slotkind", "CorePotts.owner_kind") &&
        all(_speculation_safe, x.args[2:end])
)

# `x` with the subexpressions in `sub` replaced, outside the operands of `lag` and
# `window_mean`: an operand names the ring the lag reads (D-399)
function _replace_live(x, sub)
    return Symbolics.substitute(x, sub; fold = Val(false), filterer = _outside_history)
end

# A pair-only expression: parameters, constants, the bond weight and site values at the two
# sites (`value_at(x, site)`, `value_at(x, neighbor_site)`) and their lags, combined by
# `_HOIST_SAFE` operations
function _pair_only(x)
    x = _unwrap(x)
    x isa SymbolicUtils.BasicSymbolic || return true
    SymbolicUtils.isconst(x) && return true
    i = info(x)
    if i !== nothing
        i.role === :param && return true
        return i.role === :builtin && i.name in (:site, :neighbor_site, :weight)
    end
    issym(x) && return false
    op = operation(x)
    if op === value_at && length(arguments(x)) == 2
        v, w = arguments(x)
        return role(v) in (:site, :field) && _pair_only(w)
    end
    # a lag reads the ring of its operand's sites (D-399)
    _is_history_op(op) && return _pair_only(arguments(x)[1])
    any(f -> op === f, _HOIST_SAFE) || return false
    return all(_pair_only, arguments(x))
end

# The pair-only call subtrees of the contact energies `Ea` (new owner) and `E` (old owner),
# children before parents, each bound to a fresh name: returns both energies with those
# subtrees replaced, and `[(name, subtree with its children replaced)]` in binding order.
# The names are fixed (`__pair_<relation>_<k>`), so the generated code hashes the same every
# build. A lag is bound whole or not at all: its operand names the ring it reads, so no
# part of it is replaced (D-399).
function _hoist_pair_terms(Ea, E, rel::Symbol)
    found = Any[]
    seen = Set{Any}()
    function visit(x)
        x = _unwrap(x)
        # a tagged quantity (`site(t)`, `cue(t)`: MTK-native calls since C3) is a leaf, as a
        # plain symbol is: only its uses are bound
        (x isa SymbolicUtils.BasicSymbolic && iscall(x) && info(x) === nothing) ||
            return nothing
        _is_history_op(operation(x)) || foreach(visit, arguments(x))
        _pair_only(x) && !(x in seen) && (push!(seen, x); push!(found, x))
        return nothing
    end
    visit(Ea)
    visit(E)
    isempty(found) && return Ea, E, Tuple{Any, Any}[]
    sub = Dict{Any, Any}()
    binds = Tuple{Any, Any}[]
    for (k, x) in enumerate(found)
        v = _tag(_sym(Symbol(:__pair_, rel, :_, k)), Entity(:bound, :pair, nothing, (;)))
        keep = isempty(sub) || _is_history_op(operation(x))
        push!(binds, (v, keep ? x : _replace_live(x, sub)))
        sub[x] = _unwrap(v)
    end
    return _replace_live(_unwrap(Ea), sub), _replace_live(_unwrap(E), sub), binds
end

# Whether contact energy code `ex` branches (`if`, `&&`, `||`, `ifelse`) or reads a cell
# column (a cell value, kind or cluster): the forms whose loads or branches the contact
# loop without `if ins` hides behind those of other neighbors (`_contact_pair`)
const _CELL_READS = (
    "PottsDynamics._slotval", "PottsDynamics._slotkind", "PottsDynamics._cellval",
    "PottsDynamics._cellkind",
    "CorePotts.cluster_of", "CorePotts.same_cluster", "CorePotts._slot_cluster",
)
function _has_branch_or_cellread(ex)
    ex isa Expr || return false
    ex.head in (:if, :elseif, :&&, :||) && return true
    if ex.head === :call
        f = ex.args[1]
        (f === :ifelse || f === ifelse) && return true
        f isa Expr && string(f) in _CELL_READS && return true
    end
    return any(_has_branch_or_cellread, ex.args)
end

# The body of the contact loop for neighbor `kk` (`ins`, `sn` from
# `CorePotts.neighbor_index`). A pair adds `Enew` unless the neighbor is the new owner and
# subtracts `Eold` unless it is the old owner. The loop runs within a copy (`old != new`),
# so the state has a cell slot and the cell values are read without a branch on the cell
# id (`_slotval`).
#
# When every term is `_speculation_safe` (`spec`), the terms are added with `ifelse`, which
# adds 0 for a term that does not apply, instead of `&&`. The sums are exact: `dH` and the
# surface changes start at +0 and are never -0, so adding or subtracting 0 leaves them
# unchanged (the sum is bit for bit the one with branches), and `ifelse` discards a NaN or
# Inf of a term that does not apply.
#
# The loop also drops its `if ins` (`drop_ins`) when a term branches or reads a cell
# column, or the surface change is fused: a neighbor that does not interact reads the target
# itself (`sn == target`) with weight 0, so the loads of all neighbors can be in flight at
# once (a branch and its dependent loads cost a memory round trip each on a GPU). For a
# plain kind table (`J[kind, neighbor_kind]`) the work saved is less than the reads of a
# neighbor that does not interact, measured on the CPU: those keep `if ins`.
function _contact_pair(spec::Bool, R, Enew, Eold, pairbinds, surfacc)
    spec || return quote
        if ins
            # bounds: sn is an inside neighbor of the copy's target, ≤ nsites
            n = @inbounds st.ownership[sn]
            w = CorePotts.weight($R, kk)
            k_n = PottsDynamics._slotkind(st, n)
            $(pairbinds...)
            n != new && (dH += $Enew)
            n != old && (dH -= $Eold)
            $surfacc
        end
    end
    drop_ins = surfacc !== nothing || _has_branch_or_cellread(Enew) ||
        _has_branch_or_cellread(Eold)
    drop_ins || return quote
        if ins
            # bounds: sn is an inside neighbor of the copy's target, ≤ nsites
            n = @inbounds st.ownership[sn]
            w = CorePotts.weight($R, kk)
            k_n = PottsDynamics._slotkind(st, n)
            $(pairbinds...)
            ˍenew = $Enew
            ˍeold = $Eold
            dH += ifelse(n != new, ˍenew, zero(ˍenew))
            dH -= ifelse(n != old, ˍeold, zero(ˍeold))
        end
    end
    return quote
        # bounds: sn is an inside neighbor of the copy's target, or the target itself when
        # the pair does not interact (`neighbor_index`), ≤ nsites
        n = @inbounds st.ownership[sn]
        ˍw = CorePotts.weight($R, kk)
        w = ifelse(ins, ˍw, zero(ˍw))
        k_n = PottsDynamics._slotkind(st, n)
        $(pairbinds...)
        ˍenew = $Enew
        ˍeold = $Eold
        dH += ifelse(ins & (n != new), ˍenew, zero(ˍenew))
        dH -= ifelse(ins & (n != old), ˍeold, zero(ˍeold))
        $surfacc
    end
end

function _delta_H_expr(c::CompiledPottsSystem, T; drives::Bool = true)
    # a lag in an energy reads the state's MCS clock (D-399)
    _ENERGY_CLOCK[] || return _with_energy_clock(() -> _delta_H_expr(c, T; drives))
    rn = getfield(c, :gather_names)
    body = Any[_PROP_LOCALS, :(dH = zero($T))]
    # the host energy change (`energy_change`, no drives) may be asked about a state without
    # cell slots. It has only the medium, so every proposal keeps the owner and changes
    # nothing; the contact reads assume a cell slot (`_slotval`), so return before them.
    # A sweep never runs ΔH there (it skips `old == new`)
    drives || pushfirst!(body, :(isempty(st.cell.kind) && return zero($T)))
    surf_rel = getfield(c, :uses_surface) ? :surface : nothing
    fused_surface = false
    if getfield(c, :uses_surface)
        push!(
            body, :(δs_old = zero(eltype(st.cell.surface))),
            :(δs_new = zero(eltype(st.cell.surface)))
        )
    end
    # on-copy writes the energies read (D-045): the state after the copy has them applied
    after, oc_binds, oc_vals = _oncopy_after(c, T, rn)
    append!(body, oc_vals)
    # contact pairs around the target: site values stay with the copy except those written
    # at the target, which the after-copy pairs read (`x[site]` at `site = target`)
    contact_after = Dict{Any, Any}(
        _unwrap(value_at(Symbolics.wrap(x), B.site)) => v
            for (x, v) in after[:target]
    )
    for (rel, E) in _sorted(getfield(c, :contact_terms))
        R = rel === :contact ? :(ctx.contact) : :(ctx.$rel)
        ctxname = rel === :contact ? :contact : rel
        Ea = if isempty(contact_after)
            E
        else
            # a lag reads the ring, not the copy's writes (D-399)
            _replace_live(E, contact_after)
        end
        # the pair-only parts (no kind, owner or cell value) are the same for the old and
        # the new owner: bound once per neighbor, before the energy's branches (found by
        # profiling)
        Ea, E, pair = _hoist_pair_terms(Ea, E, rel)
        newenv = _contact_env(
            T, :new, :k_new, :n, :k_n, :w, :target, :sn, rn; extra = oc_binds
        )
        Enew = lower(Ea, newenv)
        Eold = lower(E, _contact_env(T, :old, :k_old, :n, :k_n, :w, :target, :sn, rn))
        pairbinds = [:($(nameof(_unwrap(v))) = $(lower(x, newenv))) for (v, x) in pair]
        fuse = getfield(c, :uses_surface) && !fused_surface &&
            _same_relation(c, ctxname, :surface)
        fused_surface |= fuse
        surfacc = if fuse
            quote
                ws = eltype(st.cell.surface)(w)
                δs_old += ifelse(n == old, ws, -ws)
                δs_new += ifelse(n == new, -ws, ws)
            end
        else
            nothing
        end
        # a target at least the relation's radius from every face takes its neighbors as
        # `target + linear offset`, without the wrap arithmetic (found by profiling the
        # kernel)
        # fixed names: the code's hash must not change between builds
        inner = Symbol(:__interior_, rel)
        spec = all(_speculation_safe, (Enew, Eold, pairbinds...))
        push!(
            body, quote
                $inner = CorePotts.interior(ctx.lattice, prop.x, $R)
                for kk in 1:length($R)
                    ins, sn = CorePotts.neighbor_index(
                        ctx.lattice, prop.x, prop.target, $R, kk, $inner
                    )
                    $(_contact_pair(spec, R, Enew, Eold, pairbinds, surfacc))
                end
            end
        )
    end
    if getfield(c, :uses_surface) && !fused_surface
        push!(
            body,
            :(
                (δs_old, δs_new) = CorePotts.surface_change(
                    st.ownership, ctx, prop; T = eltype(st.cell.surface)
                )
            )
        )
    end
    # Euler characteristics: exact Int32 changes of the two cells, from the shell
    getfield(c, :uses_euler) &&
        push!(
        body,
        :(
            (δe_old, δe_new) = CorePotts.euler_change(
                st.ownership, ctx, prop,
                Val(:face)
            )
        )
    )
    getfield(c, :uses_euler_full) &&
        push!(
        body,
        :(
            (δf_old, δf_new) = CorePotts.euler_change(
                st.ownership, ctx, prop,
                Val(:full)
            )
        )
    )
    # cell-scope pieces: the exact after-values of both cells, kept for the commit
    append!(body, _pieces_prelude(c))
    # cell terms, grouped by kind filter
    groups = Dict{Vector{Int}, Any}()
    for (kinds, E) in getfield(c, :cell_terms)
        groups[kinds] = haskey(groups, kinds) ? groups[kinds] + E : E
    end
    for (side, dv, k, δs, δe, δf) in (
            (:old, -1, :k_old, :δs_old, :δe_old, :δf_old),
            (:new, +1, :k_new, :δs_new, :δe_new, :δf_new),
        )
        terms = Any[]
        for (kinds, E) in _sorted(groups)
            ΔE = _cell_delta(E, dv; after = after[side])
            _nops(ΔE) == 0 && isequal(_unwrap(ΔE), 0) && continue
            env = _cell_env(
                T, side,
                rn;
                kind = k,
                extra = (
                    :δsurface => δs, :δeuler => :($T($δe)),
                    :δeuler_full => :($T($(getfield(c, :uses_euler_full) ? δf : δe))),
                    (
                        Symbol(:δ, n) => _shape_call(n, T, side, :(prop.x), dv)
                            for n in _SHAPE_NAMES
                    )...,
                    _pieces_binds(c, T, side)..., oc_binds...,
                )
            )
            push!(
                terms,
                :(
                    $(_kindtest(k, kinds)) &&
                        (
                        dH += $(
                            _with_ref_term(() -> lower(ΔE, env), _term_label(c, kinds))
                        )
                    )
                )
            )
        end
        isempty(terms) || push!(body, Expr(:&&, :($side != 0), Expr(:block, terms...)))
    end
    append!(body, _cluster_delta_code(c, T))
    # link and angle terms: the energy before the copy with stored cell values, after it
    # with the values after it of `old` and `new` (D-398; a term that reads none of them
    # lowers once, as before)
    links = Any[]
    link_shapes = Set{Symbol}()
    function after_code(E, env::F) where {F}
        used = Ref(false)
        Ea = lower(E, env(_after_copy_binds(T, link_shapes, used)))
        return used[] ? Ea : nothing
    end
    for (r, E) in _edge_energies(c)
        # `ea` is the copy's cell, `eb` its partner. On a chain, a term that is not
        # symmetric reads `a` as the predecessor: `eb` when `ek` is the slot of `ea`'s
        # predecessor, 1 (D-398).
        ends = _ordered_ends(c, r, E)
        la, lb = ends ? (:ˍla, :ˍlb) : (:ea, :eb)
        order = ends ? Any[:((ˍla, ˍlb) = ek == 1 ? (eb, ea) : (ea, eb))] : Any[]
        Ecode = lower(E, _edge_env(T, la, lb, :ek, :ed, rn; edge = (:ek, :ea)))
        Eafter = something(
            after_code(
                E, a -> _edge_env(T, la, lb, :ek, :ed, rn; after = a, edge = (:ek, :ea))
            ),
            Ecode
        )
        # `CorePotts.link_delta` with the edge energy inline, not as a closure (a closure
        # here becomes an opaque closure, which a downstream package cannot precompile)
        push!(
            links, quote
                dH += let ˍfr = CorePotts.link_frame($T, st.cell, ctx.lattice, prop),
                        ˍstore = $(_link_store(c, r)), ˍdH = zero($T)

                    for ˍside in 1:2, ek in 1:CorePotts.maxdegree(ˍstore)
                        (ea, eb, ˍm, ˍd0, ˍd1) = CorePotts.link_at(
                            $T, ˍfr, st.cell, ctx, ˍstore, ˍside, ek
                        )
                        ˍm == 0 && continue
                        $(order...)
                        ˍe0 = let ed = ˍd0
                            $Ecode
                        end
                        ˍdH += ˍm == 1 ? -ˍe0 : (
                                let ed = ˍd1
                                    $Eafter
                            end
                            ) - ˍe0
                    end
                    ˍdH
                end
            end
        )
    end
    # one frame for every angle relationship
    isempty(_angle_energies(c)) ||
        push!(links, :(ˍafr = CorePotts.link_frame($T, st.cell, ctx.lattice, prop)))
    for (r, E) in _angle_energies(c)
        Ecode = lower(E, _angle_env(T, :ap, :aq, :an, :aθ, :aκ, rn))
        Eafter = something(
            after_code(E, a -> _angle_env(T, :ap, :aq, :an, :aθ, :aκ, rn; after = a)),
            Ecode
        )
        # every triple containing `old` or `new`, with both centroid shifts (CorePotts
        # `angle_at`); the energy inline, as for edges
        push!(
            links, quote
                dH += let ˍfr = ˍafr, ˍstore = $(_link_store(c, r)), ˍdH = zero($T)

                    for ˍj in 1:6
                        (aq, ap, an, ˍm, ˍg0, ˍg1) = CorePotts.angle_at(
                            $T, ˍfr, st.cell, ctx, ˍstore, ˍj
                        )
                        ˍm == 0 && continue
                        ˍe0 = let (aθ, aκ) = ˍg0
                            $Ecode
                        end
                        ˍdH += ˍm == 1 ? -ˍe0 : (
                                let (aθ, aκ) = ˍg1
                                    $Eafter
                            end
                            ) - ˍe0
                    end
                    ˍdH
                end
            end
        )
    end
    # the descriptors of `old` and `new` after the copy, once per copy, for the link and
    # angle terms that read them
    append!(body, _interface_prelude(T, link_shapes), links)
    if !isempty(getfield(c, :interface_terms))
        # every cell pair whose geometry the copy changes, before and after it (CorePotts
        # `interface_at`, D-386); the energy inline, as for edges
        shapes = Set{Symbol}()
        Eafter = _interface_pair_energy(c, T, rn; after = true, shapes)
        Ebefore = _interface_pair_energy(c, T, rn; after = false, shapes = nothing)
        push!(
            body, quote
                dH += let ˍifr = CorePotts.interface_frame($T, st, ctx, prop),
                        ˍdH = zero($T)

                    $(_interface_prelude(T, shapes)...)
                    # two loops: the end of a row (mode -1) ends only its side's loop
                    for ˍside in 1:4
                        for ˍik in 1:CorePotts.interface_slots(ˍifr, ˍside)
                            (ia, ib, ˍm, ˍg0, ˍg1) = CorePotts.interface_at(
                                $T, ˍifr, st.cell, ctx, ˍside, ˍik
                            )
                            ˍm < 0 && break
                            ˍm == 0 && continue
                            ˍka = PottsDynamics._cellkind(st, ia)
                            ˍkb = PottsDynamics._cellkind(st, ib)
                            ˍm & 1 == 0 || (
                                ˍdH -= let ˍg = ˍg0
                                    $Ebefore
                                end
                            )
                            ˍm & 2 == 0 || (
                                ˍdH += let ˍg = ˍg1
                                    $Eafter
                                end
                            )
                        end
                    end
                    ˍdH
                end
            end
        )
    end
    for E in getfield(c, :site_terms)
        Eafter = lower(
            isempty(after[:target]) ? E : _replace_live(E, after[:target]),
            LowerEnv(
                T, :site,
                Dict{Symbol, Any}(
                    :owner => :new, :kind => :k_new, :__site => :target,
                    :position => :(PottsDynamics._position($T, ctx, target)),
                    :site => :target, oc_binds...
                ),
                rn
            )
        )
        before = lower(
            E, LowerEnv(
                T, :site,
                Dict{Symbol, Any}(
                    :owner => :old, :kind => :k_old, :__site => :target,
                    :position => :(PottsDynamics._position($T, ctx, target)),
                    :site => :target
                ),
                rn
            )
        )
        push!(body, :(dH += $Eafter - $before))
    end
    drives && getfield(c, :drive) !== nothing && push!(
        body,
        :(
            dH += $(
                _with_ref_term(
                    () -> lower(getfield(c, :drive), _copy_env(T, c, rn)),
                    "@drive"
                )
            )
        )
    )
    push!(body, :(return $T(dH)))
    _bind_clock!(body)
    return _share_shell(:((st, p, prop, ctx) -> $(Expr(:block, body...))))
end

function _group_terms(terms)
    (
        g = Dict{Vector{Int}, Any}();
        foreach(((k, E),) -> (g[k] = haskey(g, k) ? g[k] + E : E), terms); g
    )
end

# Cell-scope pieces: one `pieces_after!` per adjacency read, slot 1 for the first.
# Nothing for a model that reads neither (its code is unchanged).
function _pieces_slots(c::CompiledPottsSystem)
    fulls = Bool[
        f
            for (u, f) in (
                (getfield(c, :uses_pieces), false), (
                    getfield(c, :uses_pieces_full), true,
                ),
            ) if u
    ]
    return [(full, slot) for (slot, full) in enumerate(fulls)]
end
function _pieces_prelude(c::CompiledPottsSystem)
    out = Any[]
    for (full, slot) in _pieces_slots(c)
        P, L = full ? (:pieces_full, :largest_piece_full) : (:pieces, :largest_piece)
        vars = if full
            (:pf_old, :lf_old, :pf_new, :lf_new)
        else
            (:pa_old, :la_old, :pa_new, :la_new)
        end
        push!(
            out, :(
                $(Expr(:tuple, vars...)) = CorePotts.pieces_after!(
                    st.ownership, ctx, prop, st.cell.$P, st.cell.$L,
                    st.cell.volume, Val($full), $slot
                )
            )
        )
    end
    return out
end
# the after-values a cell term reads, for side `side` (`:full` on hex is the face pair)
function _pieces_binds(c::CompiledPottsSystem, T, side)
    (getfield(c, :uses_pieces) || getfield(c, :uses_pieces_full)) || return ()
    o = side === :old
    face = o ? (:pa_old, :la_old) : (:pa_new, :la_new)
    full = if getfield(c, :uses_pieces_full)
        o ? (:pf_old, :lf_old) : (:pf_new, :lf_new)
    else
        face
    end
    return (
        :δpieces => :($T($(face[1]))), :δlargest_piece => :($T($(face[2]))),
        :δpieces_full => :($T($(full[1]))), :δlargest_piece_full => :($T($(full[2]))),
    )
end

# Cluster terms: the target moves from the cluster of `old` to that of `new` (nothing
# changes when both are the same cluster).
function _cluster_delta_code(c::CompiledPottsSystem, T)
    isempty(getfield(c, :cluster_terms)) && return Any[]
    rn = getfield(c, :gather_names)
    body = Any[
        :(cl_old = CorePotts.cluster_of(st.cell, old)),
        :(cl_new = CorePotts.cluster_of(st.cell, new)),
    ]
    getfield(c, :uses_cluster_surface) && push!(
        body,
        :(
            δc = CorePotts.cluster_surface_change(
                st.ownership, st.cell, ctx, prop; T = eltype(st.cell.cluster_surface)
            )
        )
    )
    sides = Any[]
    for (side, dv, δ) in ((:cl_old, -1, :(δc[1])), (:cl_new, +1, :(δc[2])))
        terms = Any[]
        for (kinds, E) in _sorted(_group_terms(getfield(c, :cluster_terms)))
            ΔE = _cell_delta(E, dv)
            env = _cluster_env(
                T, side, rn; δ = if getfield(c, :uses_cluster_surface)
                    δ
                else
                    nothing
                end
            )
            push!(
                terms, :(
                    $(_kindtest(:(PottsDynamics._cellkind(st, $side)), kinds)) &&
                        (dH += $(lower(ΔE, env)))
                )
            )
        end
        push!(sides, Expr(:&&, :($side != 0), Expr(:block, terms...)))
    end
    push!(body, Expr(:if, :(cl_old != cl_new), Expr(:block, sides...)))
    return body
end

# Deterministic iteration over Dicts used in codegen (the generated code must not depend on
# hash order, or rebuilding a model would produce a new function type).
_sorted(d::AbstractDict) = sort!(collect(d); by = x -> string(first(x)))

function _same_relation(c::CompiledPottsSystem, a::Symbol, b::Symbol)
    return a === b || isequal(
        if a === :contact
            getfield(c, :contact_spec)
        else
            get(getfield(c, :relations), a, nothing)
        end,
        if b === :contact
            getfield(c, :contact_spec)
        else
            get(getfield(c, :relations), b, nothing)
        end
    )
end

"""
On-copy updates whose targets the energies read, as after-copy stand-ins: `after[side]`
maps a cell variable written at `new`/`old` (or a site variable written at `target`) to a
local holding its on-copy value, computed as `commit!` will. A site variable cleared on
ownership change (and not written) is its default after the copy.
"""
function _oncopy_after(c::CompiledPottsSystem, T, rn)
    after = Dict(
        :new => Dict{Any, Any}(), :old => Dict{Any, Any}(), :target =>
            Dict{Any, Any}()
    )
    binds = Pair{Symbol, Any}[]
    vals = Any[]
    # the variables the terms read outside their lags: a lag reads the ring, which a copy
    # does not write (D-399)
    read = Set{Symbol}(
        n
            for E in Any[
                last.(getfield(c, :cell_terms))..., getfield(c, :site_terms)..., values(
                    getfield(
                        c, :contact_terms
                    )
                )...,
            ]
            for (r, n) in _uses(_strip_history(E)) if r in SCOPES
    )
    # `commit!` resets these before the writes
    for x in _p(getfield(c, :sys), :variables)
        i = info(x)
        (
            i.role in (:site, :field) && i.name in read &&
                get(i.options, :clear_on_ownership_change, false) === true
        ) || continue
        after[:target][_unwrap(x)] = _reset_value(T, i.default)
    end
    for (j, u) in enumerate(get(getfield(c, :updates), (:on_copy, :proposal), Update[]))
        x, idx = arguments(_unwrap(u.eq.lhs))
        i = info(x)
        i.name in read || continue
        side = _oncopy_side(i, idx)
        side === nothing && continue                 # rejected by mtkcompile
        name = Symbol(:__oncopy_, j)
        # a written reference stays a reference (R6): `q[partner]` with `partner[new]`
        # written reads the referent through the guarded dereference, as `H` does after the
        # copy
        opts = _is_ref_var(x) ? (; reference = true) : (;)
        after[side][_unwrap(x)] = _unwrap(
            _tag(_sym(name), Entity(:builtin, name, nothing, opts))
        )
        push!(binds, name => Symbol(:v_oncopy_, j))
        ex = _with_ref_term(() -> lower(u.eq.rhs, _copy_env(T, c, rn)), _update_label(u))
        push!(vals, :($(Symbol(:v_oncopy_, j)) = $ex))
    end
    return after, binds, vals
end

"""
Where an on-copy write `x[idx]` lands for the energies: `:new`, `:old`, `:target` or
`nothing`.
"""
function _oncopy_side(i::Entity, idx)
    ii = info(idx)
    (ii === nothing || ii.role !== :builtin) && return nothing
    i.role === :cell && ii.name in (:new, :old) && return ii.name
    i.role in (:site, :field) && ii.name === :target && return :target
    return nothing
end

# ---------------------------------------------------------------------------------------
# commit!, constraint, temperature

# `copy = false`: the trackers' commits and the resets alone, without the `@on_copy`
# writes (a site that `@create` moves is not a copy)
function _commit_expr(c::CompiledPottsSystem, T; copy::Bool = true)
    rn = getfield(c, :gather_names)
    env = _copy_env(T, c, rn)
    body = Any[_PROP_LOCALS]
    vals = Any[]
    neighbors = Any[]
    writes = Any[]
    us = copy ? get(getfield(c, :updates), (:on_copy, :proposal), Update[]) : Update[]
    sums = _oncopy_sum_columns(us)
    for (j, u) in enumerate(us)
        # the commit may run in parallel (checkerboard): no whole-cell search there
        _reads_global(u.eq.rhs) &&
            throw(ArgumentError("@on_copy: `connected(…; rule = Global())` reads the \
                whole cell; use it in @constraint or @drive"))
        if _neighbor_write(u) !== nothing
            commit = _with_ref_term(() -> _neighbor_commit(u, env), _update_label(u))
            push!(neighbors, commit)
            continue
        end
        v = Symbol(:v_, j)
        ex = _with_ref_term(() -> lower(u.eq.rhs, env), _update_label(u))
        x, idx = arguments(_unwrap(u.eq.lhs))
        xi = info(x)
        self = _oncopy_adds(u.eq.rhs, x, idx, sums)
        if self !== nothing
            # a self-reading write of a column that holds a sum: the lockless checkerboard
            # adds the change (`CorePotts.oncopy_cell!`), so concurrent copies to one cell
            # all count. Any other cell write is a plain store (`_write`): last writer wins
            # (D-391)
            a, jj, pre = :(st.cell.$(xi.name)), Symbol(:j_, j), Symbol(:pre_, j)
            push!(vals, :($jj = $(lower(idx, env))))
            # bounds: jj ≠ 0 is a cell of the copy (compile checks the index), ≤ capacity
            push!(vals, :($pre = $jj == 0 ? zero(eltype($a)) : (@inbounds $a[$jj])))
            # one load of the cell (#229): the value reads `pre`, so `v - pre` is this
            # copy's change even when another copy adds between the loads. The read is
            # replaced in the lowered code, so sums keep their operand order (D-107)
            push!(vals, :($v = $(_bind_read(ex, lower(self, env), pre))))
            push!(writes, :(CorePotts.oncopy_cell!($a, $jj, $v, $pre, ctx)))
        else
            push!(vals, :($v = $ex))
            push!(writes, _write(_unwrap(u.eq.lhs), v, env))
        end
    end
    append!(body, vals)
    # neighbor writes, before any other write: each reads the state before the copy's
    # writes (mtkcompile checks the reads, `_check_neighbor_writes`)
    append!(body, neighbors)
    getfield(c, :uses_surface) &&
        push!(
        body,
        :(
            δs = CorePotts.surface_change(
                st.ownership, ctx, prop;
                T = eltype(st.cell.surface)
            )
        )
    )
    push!(body, :(CorePotts.commit_volume!(st, p, prop, ctx)))
    # contact folds (D-150; none: no code)
    append!(body, _contact_count_commits(c))
    getfield(c, :uses_surface) &&
        push!(body, :(CorePotts.commit_surface!(st.cell.surface, prop, δs)))
    # recomputed, as `surface_change` is: the checkerboard commits in a separate launch from
    # ΔH, so reusing ΔH's value would need a per-copy buffer (not done)
    getfield(c, :uses_euler) && push!(
        body,
        :(
            CorePotts.commit_euler!(
                st.cell.euler, prop,
                CorePotts.euler_change(st.ownership, ctx, prop, Val(:face))
            )
        )
    )
    getfield(c, :uses_euler_full) && push!(
        body,
        :(
            CorePotts.commit_euler!(
                st.cell.euler_full, prop,
                CorePotts.euler_change(st.ownership, ctx, prop, Val(:full))
            )
        )
    )
    for (full, slot) in _pieces_slots(c)            # the after-values ΔH stored
        P, L = full ? (:pieces_full, :largest_piece_full) : (:pieces, :largest_piece)
        push!(body, :(CorePotts.commit_pieces!(st.cell.$P, st.cell.$L, prop, ctx, $slot)))
    end
    getfield(c, :needs_moments) &&
        push!(body, :(CorePotts.commit_moments!(st.cell, ctx, prop)))
    # the per-pair contact store of `interfaces` terms: its sums are relative to the moment
    # anchors, so after the moments
    isempty(getfield(c, :interface_terms)) ||
        push!(body, :(CorePotts.commit_contact_pairs!(st, ctx, prop)))
    getfield(c, :uses_cluster_surface) && push!(
        body, :(
            CorePotts.commit_cluster_surface!(
                st.cell, prop,
                CorePotts.cluster_surface_change(
                    st.ownership, st.cell, ctx, prop; T = eltype(st.cell.cluster_surface)
                )
            )
        )
    )
    getfield(c, :uses_clusters) &&
        push!(body, :(CorePotts.commit_cluster_volume!(st.cell, prop)))
    # `clear_on_ownership_change`: the target's value resets to the default, before the
    # on-copy writes (which may set it again)
    for x in _p(getfield(c, :sys), :variables)
        i = info(x)
        get(i.options, :clear_on_ownership_change, false) === true || continue
        v = _reset_value(T, i.default)
        push!(body, :(@inbounds st.site.$(i.name)[target] = $v))
    end
    append!(body, writes)
    push!(body, :(return nothing))
    return _share_shell(:((st, p, prop, ctx) -> $(Expr(:block, body...))))
end

"""
The names of the cell columns that hold a sum among the on-copy updates `us`: a write
`x[idx] ~ rhs` for which `_oncopy_sum_read` finds the self-read. On the lockless
checkerboard every self-reading write of such a column adds its change (`_oncopy_adds`).
"""
function _oncopy_sum_columns(us)
    out = Set{Symbol}()
    for u in us
        _neighbor_write(u) === nothing || continue
        x, idx = arguments(_unwrap(u.eq.lhs))
        _oncopy_sum_read(u.eq.rhs, x, idx) === nothing || push!(out, info(x).name)
    end
    return out
end

"""
The bare self-read of the on-copy write `x[idx] ~ rhs` when the write is a sum, else
`nothing` (D-391, amended 2026-12-10, #236).

The write is a sum when `x` is a cell variable that is not a `CellRef`, and `rhs` is a
`+` call with the written cell's own value as one bare term, read through the same index
in no other term. That value is `x[idx]` with the left side's index, or `Pre(x)[idx]`,
the read of `x[idx] += e`. These forms are sums:
- `n[new] += e` and `n[new] ~ n[new] + e`, with any number of other terms, which may read
  the column at another index (`n[new] + n[old]`);
- `n[new] -= e` and `n[new] ~ n[new] - e`. Symbolics stores `a - e` as the sum
  `a + (-1)e`, so the self-read stays a bare term with coefficient 1.
These forms are not: `e - n[new]` (the term `(-1)n[new]` is a product), `2n[new] + e`,
`n[new] *= f`, `n[new] /= f`, `max(n[new], m)`, `min`, `ifelse(c, n[new], v)`, and
`n[new] + n[new] * f` (a second read). Only reads through the same index count: a read
that reaches the same cell another way (a `CellRef`, a cluster root) is not detected.
"""
function _oncopy_sum_read(rhs, x, idx)
    xi = info(x)
    (xi.role === :cell && !_is_ref_var(x)) || return nothing
    rhs = _unwrap(rhs)
    (iscall(rhs) && operation(rhs) === (+)) || return nothing
    terms = arguments(rhs)
    bare = filter(t -> _is_self_read(t, x, idx), terms)
    length(bare) == 1 || return nothing
    # the bare term is the only term that reads the cell
    count(t -> _reads_self(t, x, idx), terms) == 1 || return nothing
    return only(bare)
end

"""
A self-read through which the on-copy write `x[idx] ~ rhs` adds its change on the
lockless checkerboard (`CorePotts.oncopy_cell!`), or `nothing` when the write is a plain
store. `sums` names the columns that hold a sum (`_oncopy_sum_columns`).

The rule is per column (D-391; maintainer rulings of 2026-12-09, #236, and 2026-12-10).
A write adds when `x` is a cell variable that is not a `CellRef`, its column holds a sum,
and `rhs` reads the written cell, `x[idx]` or `Pre(x)[idx]`, anywhere. Every other cell
write is a plain store, last writer wins:
- in a column with no sum, every write: `*=`, `/=`, `max`, `min`, `ifelse`, `e - n[new]`,
  `2n[new] + e`. Concurrent copies into one cell leave a value that one of them wrote, and
  the others' updates are lost;
- a write that does not read the written cell (`n[new] ~ e`, `n[new] ~ n[old]`), also in
  a column with a sum, where it can erase a concurrent add;
- every write of a reference: the sum of two concurrent changes to a cell id is not a
  cell id (#208).
In a column with a sum, a write that is not itself a sum adds `v - pre`, its change to
first order. For "update, then add" (`c[old] *= f` with a concurrent `c[old] += x`) that
is exact: `p0 f + x`. Two concurrent updates leave an error of order `(Δ/p)²`: two
`*= f` from `p0` give `p0(2f - 1)` for `p0 f²`, off by `p0 (1 - f)²`. `SequentialCPM`
commits one copy at a time, so every form is exact there.
"""
function _oncopy_adds(rhs, x, idx, sums)
    xi = info(x)
    (xi.role === :cell && !_is_ref_var(x) && xi.name in sums) || return nothing
    found = Ref{Any}(nothing)
    _walk(rhs) do y
        found[] === nothing && _is_self_read(y, x, idx) && (found[] = y)
        return
    end
    return found[]
end

# whether `y` reads `x[idx]`: `value_at(x, idx)`, `value_at(Pre(x), idx)` (`x[idx] += e`
# reads the value before this copy's writes) or `Pre(value_at(x, idx))`
function _is_self_read(y, x, idx)
    y = _unwrap(y)
    y isa SymbolicUtils.BasicSymbolic || return false
    _is_pre(y) && (y = _unwrap(only(arguments(y))))
    (iscall(y) && operation(y) === value_at && length(arguments(y)) == 2) || return false
    col, i = arguments(y)
    _is_pre(col) && (col = only(arguments(col)))
    return isequal(col, x) && isequal(i, idx)
end
_is_pre(y) =
    iscall(y) && operation(y) isa ModelingToolkitBase.Pre && length(arguments(y)) == 1

function _reads_self(t, x, idx)
    found = Ref(false)
    _walk(y -> (found[] = found[] || _is_self_read(y, x, idx)), t)
    return found[]
end

# Lowered code `code` with the subexpression `read` (the lowered self-read of an additive
# on-copy write) replaced by the symbol `pre`, at every occurrence: each loads the same
# cell in the same copy. `_oncopy_adds` found the read in the right side, so it occurs at
# least once
function _bind_read(code, read, pre)
    out, n = _replace_code(code, read, pre)
    n >= 1 || error("internal: an additive on-copy write does not read `$read` in `$code`")
    return out
end
function _replace_code(code, read, by)
    code == read && return by, 1
    code isa Expr || return code, 0
    args = similar(code.args)
    n = 0
    for (k, a) in enumerate(code.args)
        args[k], m = _replace_code(a, read, by)
        n += m
    end
    return Expr(code.head, args...), n
end

# Write `v` into the target of an on-copy update `x[i] ~ …` (a cell index may be the
# medium, 0: then there is nothing to write). On the lockless checkerboard a cell write is
# a plain store of one aligned scalar: concurrent copies into one cell leave the value of
# the last writer, never a mix of two (`_oncopy_adds` names the writes that add instead).
function _write(lhs, v, env)
    x, i = arguments(lhs)
    xi = info(x)
    j = lower(i, env)
    if xi.role === :cell
        a = :(st.cell.$(xi.name))
        # bounds: j ≠ 0 is a cell of the copy (compile checks the index), ≤ capacity
        return :(($j) != 0 && (@inbounds $a[$j] = convert(eltype($a), $v)))
    elseif xi.role in (:site, :field)
        # a `Coarse(k)` field's node holds a block of sites: one copy cannot set it
        haskey(xi.options, :lattice_level) && throw(
            PottsCompileError(
                "@on_copy cannot assign `$(xi.name)`, which has `lattice_level " *
                    "= $(xi.options.lattice_level)`: a node of its grid holds a block of " *
                    "sites, so one site's copy has no node of its own; write the change as \
                        a source in its equation (a term of `kind` or another site read, \
                        folded over the block)"
            )
        )
        a = :(st.site.$(xi.name))
        return :(@inbounds $a[$j] = convert(eltype($a), $v))
    end
    throw(PottsCompileError("@on_copy can assign site or cell variables, not `$(xi.name)`"))
end

# A neighbor write `x[n] ~ rhs for n in R(target) if cond` (D-051 Q7): a loop over the
# relation's offsets from the target that writes `x` at each site of the lattice where
# `cond` holds. The checkerboard's spacing counts the relation's radius as the write
# distance (`Footprint(; write)`), so no other work item reads or writes these sites
# meanwhile. The offsets reach distinct sites, none of them the target: `CorePotts.relation`
# refuses a relation that aliases on a short periodic axis (shorter than 2w + 1) at build.
# `rhs` is evaluated once per written site, its parts that do not read `n` included.
function _neighbor_commit(u, env)
    w = _neighbor_write(u)
    nsym = Symbol(nameof(_unwrap(w.n)))
    len, offs = _gather_offsets(w.relation, env)
    x0, y, k, ins = map(p -> Symbol(p, :_, nsym), (:x0, :y, :k, :in))
    a = :(st.site.$(info(w.x).name))
    condc = lower(w.cond, env)
    rhs = lower(u.eq.rhs, env)
    return quote
        let $x0 = CorePotts.coordinates(ctx.lattice, $(lower(w.anchor, env)))
            for $k in 1:($len)
                # bounds: k ≤ the length of the offset table
                $ins, $y = CorePotts.shift(ctx.lattice, $x0, @inbounds $offs[$k])
                if $ins
                    $nsym = CorePotts.linear_index(ctx.lattice, $y)
                    # bounds: `shift` returned a site inside the lattice
                    $condc && (@inbounds $a[$nsym] = convert(eltype($a), $rhs))
                end
            end
        end
    end
end

function _constraint_expr(c::CompiledPottsSystem, T)
    # the `Global` veto runs after the draw (`_post_expr`)
    cons = filter(!_is_global_veto, getfield(c, :constraints))
    isempty(cons) && return nothing
    env = _copy_env(T, c, getfield(c, :gather_names))
    tests = Any[]
    for k in cons
        if k.kind === :expr
            push!(tests, lower(k.expr, env))
            # evaluated only for a losing cell of `kinds`
        elseif k.kind === :connectivity
            push!(
                tests, :(
                    old == 0 || !$(_kindtest(:k_old, k.kinds)) ||
                        $(lower(k.expr, env))
                )
            )
            # a rule that tests the gaining cell too (`Simple()`), against the same kinds
            k.gain === nothing || push!(
                tests, :(
                    new == 0 || !$(_kindtest(:k_new, k.kinds)) ||
                        $(lower(k.gain, env))
                )
            )
        elseif k.kind === :no_extinction
            push!(tests, :(CorePotts.forbid_extinction(st.cell.volume, prop)))
        end
    end
    test = foldl((a, b) -> :($a && $b), tests)
    return _share_shell(
        :((st, p, prop, ctx) -> $(Expr(:block, _PROP_LOCALS, :(return $test))))
    )
end

# ---------------------------------------------------------------------------------------
# Whole-cell connectivity: the `Global` veto after the acceptance draw, and the copies
# the checkerboard runs serially (exact floods)

# the rule code of a connectivity constraint (`_connected(old, code)`), or `nothing`
function _connectivity_code(k::Constraint)
    return if k.kind === :connectivity
        Int(SymbolicUtils.unwrap_const(_unwrap(arguments(_unwrap(k.expr))[2])))
    else
        nothing
    end
end
function _is_global_veto(k::Constraint)
    (code = _connectivity_code(k); code !== nothing && code >= 7)
end

# `Global` rules read inline (drives, `:expr` constraints, a copy-scope temperature):
# `(who, rule)` for each
function _inline_globals(c::CompiledPottsSystem)
    out = Tuple{Symbol, Global}[]
    xs = Any[
        getfield(c, :drive), (
            k.expr
                for k in getfield(c, :constraints) if k.kind === :expr
        )..., _p(getfield(c, :sys), :sweep).temperature,
    ]
    for x in xs
        x === nothing && continue
        _walk(x) do y
            (iscall(y) && operation(y) === _connected) || return
            a = arguments(y)
            g = _global_rule(Int(SymbolicUtils.unwrap_const(_unwrap(a[2]))))
            g === nothing ||
                push!(out, (isequal(_unwrap(a[1]), _unwrap(B.old)) ? :old : :new, g))
        end
    end
    return out
end

"""The `post` hook: `(st, p, prop, ctx, stage) -> Int32` (0 pass, 1 for want of window, 2
refused) over every `Global` veto, each cell against its kind filter; `nothing` without
one."""
function _post_expr(c::CompiledPottsSystem, T)
    vetoes = filter(_is_global_veto, getfield(c, :constraints))
    isempty(vetoes) && return nothing
    body = Any[_PROP_LOCALS, :(code = Int32(0))]
    # the gaining side first: local and exact
    for k in vetoes
        g = _global_rule(_connectivity_code(k))
        push!(
            body, :(
                new != 0 && $(_kindtest(:k_new, k.kinds)) &&
                    !CorePotts.global_gains(st.ownership, ctx, prop, $(_global_adj(g))) &&
                    return Int32(2)
            )
        )
    end
    for k in vetoes
        g = _global_rule(_connectivity_code(k))
        push!(
            body, :(
                old != 0 && $(_kindtest(:k_old, k.kinds)) &&
                    (
                    code = max(
                        code,
                        CorePotts.global_keeps(
                            st.ownership, ctx, prop, $(_global_vals(g)...), stage
                        )
                    )
                )
            )
        )
    end
    push!(body, :(return code))
    return :((st, p, prop, ctx, stage) -> $(Expr(:block, body...)))
end

"""The `defer` hook: `(st, p, prop, ctx) -> Bool`, whether the copy needs the exact floods
(cell-scope pieces off their fast path, an inline `Global` of `old` without window whose
local
test fails); `nothing` when the model has neither."""
function _defer_expr(c::CompiledPottsSystem, T)
    tests = Any[]
    for (full, _) in _pieces_slots(c)
        P = full ? :pieces_full : :pieces
        push!(
            tests, :(
                CorePotts.pieces_defer(
                    st.ownership, ctx, prop, st.cell.$P, st.cell.volume, Val($full)
                )
            )
        )
    end
    for (who, g) in unique(_inline_globals(c))
        who === :old && g.window === nothing &&
            push!(
            tests,
            :(CorePotts.global_defer(st.ownership, ctx, prop, $(_global_adj(g))))
        )
    end
    isempty(tests) && return nothing
    return :(
        (st, p, prop, ctx) -> $(
            Expr(
                :block, _PROP_LOCALS, :(return $(foldl((a, b) -> :($a || $b), tests)))
            )
        )
    )
end

"""
The model's `CorePotts.ConnectivityHooks`, or `nothing` (no `Global`, no cell-scope pieces).
"""
function _connectivity_hooks(c::CompiledPottsSystem, T)
    vetoes = filter(_is_global_veto, getfield(c, :constraints))
    inline = _inline_globals(c)
    slots = length(_pieces_slots(c))
    isempty(vetoes) && isempty(inline) && slots == 0 && return nothing
    pe = _post_expr(c, T)
    de = _defer_expr(c, T)
    windows = Int[
        g.window
            for g in (
                Any[_global_rule(_connectivity_code(k)) for k in vetoes]...,
                last.(inline)...,
            )
            if g.window !== nothing
    ]
    return CorePotts.ConnectivityHooks(;
        post = pe === nothing ? nothing : _rgf(pe), defer = if de === nothing
            nothing
        else
            _rgf(de)
        end,
        uses_global = !isempty(vetoes) || !isempty(inline),
        exact_veto = any(
            k -> _global_rule(_connectivity_code(k)).window === nothing,
            vetoes
        ), after_slots = slots,
        window = isempty(windows) ? 0 : maximum(windows)
    )
end

# The copy temperature: a copy-scope expression, or a cell-scope one evaluated for the
# gaining and losing cells and combined (`combine`, default `min`); the medium never
# contributes (CompuCell3D/Morpheus convention).
function _temperature_expr(c::CompiledPottsSystem, T)
    sw = _p(getfield(c, :sys), :sweep)
    rn = getfield(c, :gather_names)
    if _observed_scope(sw.temperature) === :cell
        tn = lower(sw.temperature, _cell_env(T, :new, rn; kind = :k_new))
        to = lower(sw.temperature, _cell_env(T, :old, rn; kind = :k_old))
        return :(
            (st, p, prop, ctx) -> $(
                Expr(
                    :block, _PROP_LOCALS, quote
                        new == 0 && return $T($to)
                        old == 0 && return $T($tn)
                        return $T($(sw.combine)($tn, $to))
                    end
                )
            )
        )
    end
    return _share_shell(
        :(
            (st, p, prop, ctx) -> $(
                Expr(
                    :block, _PROP_LOCALS,
                    :(return $T($(lower(sw.temperature, _copy_env(T, c, rn)))))
                )
            )
        )
    )
end

# ---------------------------------------------------------------------------------------
# Phases: synchronous updates, field equations, per-cell ODEs

"""The phases recomputing every stored `integral(x)` (or every one, with `observed = true`):
the hoisted folds (`_integral_hoist`), then one `CellReduce` per integral (the site
expression `x` summed over each cell)."""
function _integral_phases(c::CompiledPottsSystem, T; observed = false)
    reduces, folds = _integral_reduces(c, T; observed)
    return _integral_refresh(
        T, getfield(c, :gather_names), reduces, folds, eachindex(reduces)
    )
end

# One `CellReduce` per stored integral operand (with `observed = true`, also those read only
# by `@observed`, D-120), and the slots of each one's hoisted folds.
function _integral_reduces(c::CompiledPottsSystem, T; observed = false)
    env = _site_env(T, :i, getfield(c, :gather_names); mcs = :mcs, key = :key)
    ints, folds = _integrals_folds(getfield(c, :sys); observed)
    return Any[
            CorePotts.CellReduce(
                (:cell, _integral_name(x)),
                _rgf(:((st, p, ctx, key, mcs, i) -> $(lower(x, env))))
            )
            for x in ints
        ],
        folds
end

# The refresh of the integrals `js`: their hoisted folds (one model phase, each fold once),
# then their reductions.
function _integral_refresh(T, rn, reduces, folds, js)
    # the contact table (#172) first: hoisted folds and integrands may read it
    js = sort(collect(js); by = j -> !(reduces[j] isa CorePotts.ContactPhase))
    slots = Pair{Symbol, Any}[]
    for j in js, sl in folds[j]
        any(q -> q.first === sl.first, slots) || push!(slots, sl)
    end
    return Any[
        (isempty(slots) ? () : (_slots_phase(T, slots, rn),))..., (
            reduces[j]
                for j in js
        )...,
    ]
end

# Indices (into `_integrals(sys)`) of the integrals `integral(x)` read in the expressions
# `xs`.
function _integrals_read(xs, ints, jt = 0)
    out = Int[]
    for x in xs
        jt == 0 || jt in out || !_reads_neighbors(x) || push!(out, jt)
        _walk(x) do y
            iscall(y) && operation(y) === cell_integral || return
            a = _integral_operand(arguments(y)[1])
            j = findfirst(z -> isequal(z, a), ints)
            j === nothing || j in out || push!(out, j)
        end
    end
    return out
end

# Names the stage writes (its updates' left sides).
_stage_writes(stage) = Set{Symbol}(_update_name(u) for u in stage.updates)

function _phases(c::CompiledPottsSystem, T, values, spec::SolverSpec)
    return first(_phases_parts(c, T, values, spec))
end

"""The model's MCS phase order: its `@schedule` placed, or the default order."""
function _phase_order(sys::PottsSystem)
    if isempty(_p(sys, :schedule))
        return _default_order(_convert_names(sys))
    else
        return _placed_schedule(_p(sys, :schedule), _convert_names(sys))
    end
end

# The phases, and the last cell update phase with the columns it writes and its expression
# (`(; phase, writes, expr)`, or `nothing`): a candidate to run with the lifecycle trigger
# (`_fuse_before`)
#
# The phases are built per canonical schedule phase (D-145): `before_mcs` and `after_mcs`
# (the update blocks), `fields` (the PDE steps), `components` (cell and model ODEs, discrete
# components, links), `operators` (none yet), `end_mcs` (the boundary refresh and history);
# the sweep carries the energy snapshots just before it and the post-sweep integral refresh
# just after it. The MCS order lists them as `@schedule` places them, adjacent phases merged
# into one tuple: the default order is `(before, SweepPhase(), after, LifecyclePhase(),
# end)` with today's tuples, so a model without `@schedule` compiles to today's `step!`.
function _phases_parts(c::CompiledPottsSystem, T, values, spec::SolverSpec)
    rn = getfield(c, :gather_names)
    cand = nothing
    reduces, folds = _integral_reduces(c, T)
    s = getfield(c, :sys)
    ints = _integrals(s)
    # the contact table of `neighbors` and `contact` (#172): one more refresh item, after
    # the integrals, whose refresh rebuilds the table from σ; no update dirties it
    table = _neighbor_capacity(s) > 0
    if table
        ints = Any[ints...; nothing]
        reduces = Any[reduces...; CorePotts.ContactPhase(:contact)]
        folds = Any[folds...; [Pair{Symbol, Any}[]]]
    end
    jt = length(ints)
    rd(xs) = _integrals_read(xs, ints, table ? jt : 0)
    refresh(js) = _integral_refresh(T, rn, reduces, folds, js)
    order = _phase_order(s)
    groups = Dict{Symbol, Vector{Any}}(n => Any[] for n in order)
    # Integrals (D-042, D-120): fresh at every MCS boundary (and at init); the sweep and a
    # lifecycle with divisions move σ, and an update writing an integral's operand dirties
    # it. One rule on the placed order (D-145): after each σ-moving entry, the integrals
    # read before the next one are refreshed at once, except those an update block in
    # between dirties (the block refreshes them itself: before the stage that reads them,
    # and at its end for the entries after it); any integral still stale is refreshed just
    # before an entry that reads it. In the default order this is exactly the earlier
    # placement: the refresh at the head of the after-MCS phases, the per-stage and
    # end-of-block refreshes, and none elsewhere.
    all_ints = Set{Int}(eachindex(ints))
    pde(eq) = _field_lhs(eq) !== nothing
    # every lifecycle rule moves σ or a cell's kind
    hasdiv = _has_lifecycle_rules(s)
    # what each non-block entry reads (the uncompiled ticks: the compiled ones read their
    # population folds through slots)
    reads = Dict{Symbol, Vector{Int}}(n => Int[] for n in order)
    reads[:fields] = rd(
        Any[eq.rhs for eq in _p(s, :equations) if pde(eq)]
    )
    reads[:components] = rd(
        Any[
            (eq.rhs for eq in _p(s, :equations) if !pde(eq))...,
            (r.when for r in _p(s, :link_rules))..., (
                x for b in _p(s, :discrete)
                    for x in b.next
            )...,
        ]
    )
    reads[:sweep] = rd(Any[_p(s, :sweep).temperature])
    hasdiv && (
        reads[:lifecycle] = rd(
            Any[
                (d.when for d in _p(s, :divisions))...,
                (r for d in _p(s, :divisions) for (_, r) in d.rules if !(r isa Halve))...,
                (x for d in _p(s, :divisions) for x in _along_exprs(d))...,
                _event_rule_exprs(s)...,
            ]
        )
    )
    # a `@convert_sites` pass reads the integrals in its expressions, and moves σ (R8,
    # D-233)
    convs = Dict{Symbol, ConvertSpec}(v.name => v for v in _p(s, :converts))
    for (n, v) in convs
        reads[n] = rd(_convert_exprs(v))
    end
    blocks = (:before_mcs, :after_mcs)
    function block_reads(n)
        return rd(
            Any[u.eq.rhs for u in _p(s, :updates) if u.phase === n]
        )
    end
    # an operand's reads include those of its hoisted folds
    operands = [
        x === nothing ? Set{Symbol}() : Set(
                n for y in Iterators.flatten(((x,), last.(folds[j])))
                for (n, pre, _) in _reads(y) if !pre
            ) for (j, x) in enumerate(ints)
    ]
    function written(phase)
        return Set{Symbol}(
            _update_name(u)
                for u in _p(s, :updates) if u.phase === phase
        )
    end
    function dirtied(phase)
        return [
            j
                for j in eachindex(ints)
                if !isempty(intersect(operands[j], written(phase)))
        ]
    end
    moves(n) = n === :sweep || (n === :lifecycle && hasdiv) || haskey(convs, n)
    # the entries after position k up to the next σ-moving one (that one included) or
    # `end_mcs`
    function ahead(k)
        out = Symbol[]
        for n in order[(k + 1):end]
            n === :end_mcs && break
            push!(out, n)
            moves(n) && break
        end
        return out
    end
    # update blocks (D-042): snapshots of previous values, then the ordered stages, each
    # after its hoisted population folds; `stale` in, `stale` out. Run once to plan (`build
    # = false`, nothing compiled) and once to build, in the compile order of the default
    # layout.
    function run_block!(phase, stale, later, build)
        dst = groups[phase]
        dirty = dirtied(phase)
        if build
            for (scope, n) in getfield(c, :pre_snapshots)[phase]
                push!(dst, CorePotts.CopyPhase((scope, Symbol(n, :__pre)) => (scope, n)))
            end
        end
        for stage in getfield(c, :schedule)[phase]
            for j in rd(
                    Any[
                        (u.eq.rhs for u in stage.updates)...,
                        (x for (_, x) in stage.pops)...,
                    ]
                )
                j in stale || continue
                build && append!(
                    dst,
                    if stage.every == 1
                        refresh((j,))
                    else
                        [_Gated(stage.every, ph) for ph in refresh((j,))]
                    end
                )
                stage.every == 1 && delete!(stale, j)      # a gated refresh leaves it stale
            end
            if build
                if !isempty(stage.pops)
                    ph = _slots_phase(T, stage.pops, rn)
                    push!(dst, stage.every == 1 ? ph : _Gated(stage.every, ph))
                end
                if stage.scope === :site
                    append!(dst, _site_update_phases(c, T, stage.updates, stage.every, rn))
                elseif stage.scope === :model
                    push!(
                        dst,
                        CorePotts.ModelPhase(
                            _rgf(
                                _model_update_expr(
                                    c, T, stage.updates, stage.every, rn
                                )
                            )
                        )
                    )
                elseif stage.scope === :link
                    append!(dst, _edge_update_phases(c, T, stage.updates, stage.every, rn))
                else
                    ex = _cell_update_expr(c, T, stage.updates, stage.every, rn)
                    ph = CorePotts.CellPhase(_rgf(ex))
                    push!(dst, ph)
                    phase === :after_mcs &&
                        (cand = (; phase = ph, writes = _stage_writes(stage), expr = ex))
                end
            end
            w = _stage_writes(stage)
            foreach(j -> isempty(intersect(operands[j], w)) || push!(stale, j), dirty)
        end
        # what reads the integrals after the block, up to the next σ-moving entry
        js = [j for j in sort!(collect(stale)) if j in later]
        build && append!(dst, refresh(js))
        setdiff!(stale, js)
        return stale
    end
    # plan: the refreshes before (`pre`) and after (`post`) each non-block entry, and each
    # block's incoming stale set and later reads
    pre = Dict{Symbol, Vector{Int}}()
    post = Dict{Symbol, Vector{Int}}()
    binit = Dict{Symbol, Set{Int}}()
    blater = Dict{Symbol, Set{Int}}()
    stale = Set{Int}()                                 # the boundary refresh is fresh
    for (k, n) in enumerate(order)
        if n in blocks
            binit[n] = copy(stale)
            blater[n] = Set{Int}(j for m in ahead(k) if !(m in blocks) for j in reads[m])
            stale = run_block!(n, stale, blater[n], false)
            continue
        end
        pre[n] = sort!([j for j in stale if j in reads[n]])
        setdiff!(stale, pre[n])
        if moves(n)
            stale = copy(all_ints)
            seg = ahead(k)
            R = Set{Int}(j for m in seg for j in (m in blocks ? block_reads(m) : reads[m]))
            D = Set{Int}(j for m in seg if m in blocks for j in dirtied(m))
            post[n] = sort!([j for j in R if j in stale && !(j in D)])
            setdiff!(stale, post[n])
        end
        n === :end_mcs && (stale = Set{Int}())
    end
    # build, in the compile order of the default layout (the fingerprint hashes the
    # generated code in compile order): the post-sweep refresh, the blocks, the energy
    # snapshots, the fields, the components, the boundary; then the refreshes only a
    # schedule adds
    postsweep = refresh(post[:sweep])
    for n in blocks
        run_block!(n, copy(binit[n]), blater[n], true)
    end
    # energy snapshots (D-041): after the before-MCS updates, constant during the sweep
    snapshots = if isempty(getfield(c, :energy_snapshots))
        ()
    else
        (_slots_phase(T, getfield(c, :energy_snapshots), rn),)
    end
    # fields after the synchronous updates (MTK equations advance with the MCS clock): the
    # CPM inputs, then one field phase per solver group (fields.jl)
    dt = Float64(_p(getfield(c, :sys), :sweep).mcs_duration)   # the run clock is Float64
    fsteps, clamps = _field_phases(c, T, spec)
    append!(groups[:fields], fsteps)
    # cell then model ODEs (model ODEs see the cells' new values; D-077 N3), one phase per
    # solver (`_ode_groups`; one group unless `solvers` sets a variable apart), after the
    # population folds their rates read. Several groups in a scope, or cell ODEs that read
    # another cell's unknowns (`_ode_scratch`), write scratch `x__ode`, published after the
    # scope's last group, so every rate reads the pre-step state (Jacobi).
    comps = groups[:components]
    isempty(getfield(c, :cell_ode_pops)) ||
        push!(comps, _slots_phase(T, getfield(c, :cell_ode_pops), rn))
    for scope in (:cell, :model)
        ogroups = _ode_groups(
            if scope === :cell
                getfield(c, :cell_odes)
            else
                getfield(c, :model_odes)
            end, spec
        )
        scratch = _ode_scratch(c, spec, scope)
        for (solver, odes) in ogroups
            # a host phase right after another one finds the queue idle (the previous one
            # synchronized and only copied since): it skips its sync (D-101)
            sync = isempty(comps) || !(last(comps) isa _AdaptiveODE)
            phase = if solver isa Adaptive
                _adaptive_phase(c, T, dt, scope, odes, solver; scratch, sync)
            elseif scope === :cell
                CorePotts.CellPhase(_rgf(_cell_ode_expr(c, T, dt, odes, solver; scratch)))
            else
                CorePotts.ModelPhase(_rgf(_model_ode_expr(c, T, dt, odes, solver; scratch)))
            end
            push!(comps, phase)
        end
        scratch || continue
        for (x, _) in (scope === :cell ? getfield(c, :cell_odes) : getfield(c, :model_odes))
            n = info(x).name
            push!(comps, CorePotts.CopyPhase((scope, n) => (scope, _ode_scratch_name(n))))
        end
    end
    append!(comps, _discrete_phases(c, T))
    append!(comps, _link_phases(c, T))
    # at the MCS boundary (after the lifecycle): integrals, then history rings take the
    # values
    boundary = refresh(eachindex(ints))
    finish = groups[:end_mcs]
    append!(finish, boundary)
    for (n, _) in sort!(collect(_history_depths(getfield(c, :sys))); by = first)
        scope = _history_scope(getfield(c, :sys), n)
        births = scope === :cell ? _history_births(n) : nothing
        push!(finish, CorePotts.HistoryPush(n => (scope, _history_source(n)); births))
    end
    # the clock that energies read their lags at, after the pushes (D-399)
    clock = _energy_lags(getfield(c, :sys)) ? Any[_clock_phase(1)] : Any[]
    append!(finish, clock)
    # each phase that makes cells fills the new cells' rings (D-399)
    fills = _history_fills(getfield(c, :sys))
    lifefills = isempty(_p(s, :divisions)) && isempty(_p(s, :creates)) ? Any[] : fills
    # the `@convert_sites` passes (R8, D-233), compiled last (a model without them compiles
    # as before)
    for v in _p(s, :converts)
        push!(groups[v.name], _convert_pass(c, T, v))
    end
    # the refreshes only a non-default order needs (empty in the default order)
    prerefresh = Dict{Symbol, Vector{Any}}(
        n => refresh(js)
            for (n, js) in pre if !isempty(js)
    )
    postlife = if haskey(post, :lifecycle) && !isempty(post[:lifecycle])
        refresh(post[:lifecycle])
    else
        Any[]
    end
    postconv = Dict{Symbol, Vector{Any}}(
        n => (
            if haskey(post, n) && !isempty(post[n])
                refresh(post[n])
            else
                Any[]
            end
        ) for n in keys(convs)
    )
    # masked clamps hold on a fresh initial state (D-145), after its inputs and before its
    # derived quantities (a checkpoint restore and `anneal` run `at_init` without them:
    # `CorePotts.derived`)
    # the MCS order: entries of adjacent groups merged into one tuple
    entries = Any[]
    rsched = _schedule_repeat(_p(s, :schedule))
    rspan = 0:-1
    for n in order
        rsched !== nothing && n === first(rsched.names) && (rspan = (length(entries) + 1):0)
        append!(entries, get(prerefresh, n, Any[]))
        if n === :sweep
            append!(entries, snapshots)
            push!(entries, CorePotts.SweepPhase())
            append!(entries, postsweep)
        elseif n === :lifecycle
            push!(entries, CorePotts.LifecyclePhase())
            append!(entries, postlife)
            append!(entries, lifefills)
        elseif haskey(convs, n)
            append!(entries, groups[n])
            append!(entries, postconv[n])
            append!(entries, fills)
        else
            append!(entries, groups[n])
        end
        rsched !== nothing && n === last(rsched.names) &&
            (rspan = first(rspan):length(entries))
    end
    # the sub-MCS repeat (`@schedule repeat(n, sweep(fraction = 1//n), …)`): its entries,
    # with the refreshes they carry, become one `CorePotts.Repeat` entry
    if rsched !== nothing
        inner, run = Any[], Any[]
        for e in entries[rspan]
            if e isa CorePotts.SweepPhase
                (push!(inner, Tuple(run), e); run = Any[])
            else
                push!(run, e)
            end
        end
        push!(inner, Tuple(run))
        log = _GENERATED[]
        log === nothing || push!(log, Expr(:schedule_repeat, rsched.n, rsched.names...))
        entries = Any[
            entries[1:(first(rspan) - 1)];
            CorePotts.Repeat(rsched.n, Tuple(inner));
            entries[(last(rspan) + 1):end]
        ]
    end
    mcs = Any[]
    run = Any[]
    for e in entries
        if e isa Union{CorePotts.SweepPhase, CorePotts.LifecyclePhase, CorePotts.Repeat}
            push!(mcs, Tuple(run), e)
            run = Any[]
        else
            push!(run, e)
        end
    end
    push!(mcs, Tuple(run))
    extra = Any[(ph for (_, v) in sort!(collect(prerefresh); by = first) for ph in v)...]
    before = Any[groups[:before_mcs]..., snapshots...]
    after = Any[
        postsweep..., groups[:after_mcs]..., groups[:fields]..., comps...,
        groups[:operators]...,
        (
            ph for v in _p(s, :converts)
                for ph in (groups[v.name]..., postconv[v.name]..., fills...)
        )..., postlife..., lifefills..., extra...,
    ]
    # a new run starts the clock at its first MCS
    start = isempty(clock) ? () : (_clock_phase(0),)
    phases = CorePotts.Phases(;
        before_mcs = Tuple(before), after_mcs = Tuple(after), end_mcs = Tuple(finish),
        at_init = (clamps..., boundary..., snapshots..., start...), mcs = Tuple(mcs)
    )
    return phases, cand
end

# The MCS clock of energy lags (D-399): `st.history.#clock` set to `mcs + shift`. At the
# boundary (`shift = 1`) it becomes the next MCS's `mcs`; at the start of a run (`0`) the
# first MCS's.
function _clock_phase(shift::Int)
    ring = Expr(:., :(st.history), QuoteNode(_CLOCK))
    # bounds: the clock has one entry
    return CorePotts.ModelPhase(
        _rgf(
            :(
                (st, p, ctx, key, mcs) -> begin
                    @inbounds $ring[1] = mcs + $shift
                    return nothing
                end
            )
        )
    )
end
# The fills of the cell rings of `sys` (`CorePotts.HistoryFill`), run after each phase that
# makes cells: a new cell's lags read its value at birth until its first push (D-399)
function _history_fills(sys::PottsSystem)
    return Any[
        CorePotts.HistoryFill(
            n => (:cell, _history_source(n)); filled = _history_filled(n)
        )
            for (n, _) in sort!(collect(_history_depths(sys)); by = first)
            if _history_scope(sys, n) === :cell
    ]
end

# D-101: when the phase right before the lifecycle in the MCS order is a cell
# update (`cand`) and the trigger reads the columns it writes only at the trigger's own
# cell, the update moves into the lifecycle as `Lifecycle.before`: on a device, update and
# trigger of a cell then run in one work item, one launch for both. Same code, same order
# (an MCS the lifecycle does not check runs `before` as its own launch); the expressions
# and so the fingerprint are unchanged.
function _fuse_before(c::CompiledPottsSystem, T, phases, lc, cand)
    (lc === nothing || cand === nothing || lc.before !== nothing) && return phases, lc
    mcs = phases.mcs
    k = findfirst(e -> e isa CorePotts.LifecyclePhase, mcs)
    (
        k > 1 && mcs[k - 1] isa Tuple && !isempty(mcs[k - 1]) &&
            last(mcs[k - 1]) === cand.phase
    ) || return phases, lc
    # the body
    _reads_own_only(_trigger_expr(c, T).args[2], cand.writes) || return phases, lc
    fused = CorePotts.Lifecycle(
        lc.trigger, lc.normal, lc.cluster_normal, lc.kind, lc.divide!, lc.cluster_divide!,
        lc.trackers, lc.every, lc.rules, cand.phase.f!, lc.release, lc.owner_changed,
        lc.daughter_kind, lc.transition!, lc.remove, lc.create
    )
    after = phases.after_mcs
    j = findlast(x -> x === cand.phase, after)
    after = (after[1:(j - 1)]..., after[(j + 1):end]...)
    mcs = ntuple(i -> i == k - 1 ? Base.front(mcs[i]) : mcs[i], length(mcs))
    return CorePotts.Phases(phases.before_mcs, after, phases.end_mcs, phases.at_init, mcs),
        fused
end

# Whether generated cell code `ex` (of cell `c`) reads the cell columns `writes` only at its
# own cell: as `st.cell.x[c]` or `PottsDynamics._cellval(st.cell.x, c)`. Any other use of
# such a column, of the whole cell state (except a `_CELL_HELPER_READS` helper that reads
# none of them) or of the whole state (except `PottsDynamics._cellkind(st, c)` with `kind`
# unwritten) is not.
function _reads_own_only(ex, writes)
    ok = Ref(true)
    function column(x)
        if x isa Expr && x.head === :. && length(x.args) == 2 && x.args[1] == :(st.cell) &&
                x.args[2] isa QuoteNode
            return x.args[2].value
        else
            return nothing
        end
    end
    own(col, i) = column(col) !== nothing && i === :c
    function visit(x)
        ok[] || return
        x === :st && (ok[] = false; return)                 # the whole state
        x isa Expr || return
        if x == :(st.cell)
            ok[] = false                                    # the whole cell state
        elseif (n = column(x)) !== nothing
            n in writes && (ok[] = false)                   # a written column, not at `c`
        elseif x.head === :. && x.args[1] === :st && x.args[2] isa QuoteNode
            # σ, site, model, history: never written
            return
        elseif x.head === :ref && length(x.args) == 2 && own(x.args[1], x.args[2])
            return
        elseif x.head === :call &&
                string(x.args[1]) in ("PottsDynamics._cellval", "PottsDynamics._slotval") &&
                length(x.args) == 3 &&
                own(x.args[2], x.args[3])
            return
        elseif x.head === :call &&
                string(x.args[1]) in
                ("PottsDynamics._cellkind", "PottsDynamics._slotkind") &&
                length(x.args) == 3 && x.args[2] === :st
            :kind in writes && (ok[] = false)
            visit(x.args[3])
        elseif x.head === :call && haskey(_CELL_HELPER_READS, string(x.args[1]))
            for a in x.args[2:end]
                if a == :(st.cell)
                    isempty(intersect(_CELL_HELPER_READS[string(x.args[1])], writes)) ||
                        (ok[] = false)
                else
                    visit(a)
                end
            end
        else
            foreach(visit, x.args)
        end
        return
    end
    visit(ex)
    return ok[]
end

"""
The element type of the model slot of the hoisted fold `x`: `Int32` for a fold that picks
a cell or a site (`argmax`, `only(cells(k))`), else the scalar type `T`.
"""
function _slot_type(T, x)
    x = _unwrap(x)
    (x isa SymbolicUtils.BasicSymbolic && iscall(x)) || return T
    operation(x) in (gather, population) || return T
    a = arguments(x)
    return _element_kind(info(a[1]), a[1], a[end - 1]) === nothing ? T : Int32
end

"""
One model phase computing the population folds `slots` (`name => fold`) into `st.model`.
"""
function _slots_phase(T, slots, rn)
    env = _model_env(T, rn; key = :key)
    # bounds: every model column has one entry
    body = [
        :(@inbounds st.model.$(n)[1] = $(_slot_type(T, x))($(lower(x, env))))
            for (n, x) in slots
    ]
    return CorePotts.ModelPhase(
        _rgf(:((st, p, ctx, key, mcs) -> $(Expr(:block, body..., :(return nothing)))))
    )
end

# The cell ODEs `odes` of one solver (`D(x) ~ f` on cell variables, component equations;
# all of them unless `solvers` sets some apart) advance together, per cell, over one MCS of
# length `dt` with that fixed-step `solver` (a batched system over the cell dimension: one
# work item per cell, CPU or GPU). The state is read into locals `y_i`, the right-hand sides
# see them (and `time`), and the result is written back: to the variables, or with `scratch`
# (several solver groups, or reads of other cells' unknowns: `_ode_scratch`) to `x__ode`,
# where an empty cell slot copies its value through so the whole-array publish is exact.
function _cell_ode_expr(c::CompiledPottsSystem, T, dt, odes, solver; scratch = false)
    rn = getfield(c, :gather_names)
    ys, locals, bind = _ode_locals(odes)
    env = _cell_env(T, :c, rn; mcs = :mcs, key = :key, extra = (bind..., :time => :tt))
    names = [info(x).name for (x, _) in odes]
    outs = scratch ? _ode_scratch_name.(names) : names
    body = _ode_steps(
        solver, T, dt, ys,
        [lower(_substitute_locals(rate, locals), env) for (_, rate) in odes]
    )
    live = if scratch
        # bounds: the cell phase runs over c ∈ 1:capacity, every cell column's length
        :(
            if !(@inbounds st.cell.volume[c] > 0)
                $(
                    [
                        :(@inbounds st.cell.$(outs[i])[c] = st.cell.$(names[i])[c])
                            for i in eachindex(ys)
                    ]...
                )
                return nothing
            end
        )
    else
        :(@inbounds st.cell.volume[c] > 0 || return nothing)
    end
    return :(
        (st, p, ctx, key, mcs, c) -> begin
            $live
            $(
                [
                    :($(ys[i]) = $T(@inbounds st.cell.$(names[i])[c]))
                        for i in eachindex(ys)
                ]...
            )
            $body
            $([:(@inbounds st.cell.$(outs[i])[c] = $(ys[i])) for i in eachindex(ys)]...)
            return nothing
        end
    )
end

# Model ODEs (`D(x) ~ rhs` on model variables): the same fixed-step solver, one work item.
function _model_ode_expr(c::CompiledPottsSystem, T, dt, odes, solver; scratch = false)
    ys, locals, bind = _ode_locals(odes)
    env = _model_env(
        T, getfield(c, :gather_names); key = :key, extra = (
            bind..., :time => :tt,
        )
    )
    names = [info(x).name for (x, _) in odes]
    outs = scratch ? _ode_scratch_name.(names) : names
    body = _ode_steps(
        solver, T, dt, ys,
        [lower(_substitute_locals(rate, locals, :model), env) for (_, rate) in odes]
    )
    return :(
        (st, p, ctx, key, mcs) -> begin
            # bounds: every model column has one entry
            $(
                [
                    :($(ys[i]) = $T(@inbounds st.model.$(names[i])[1]))
                        for i in eachindex(ys)
                ]...
            )
            $body
            $([:(@inbounds st.model.$(outs[i])[1] = $(ys[i])) for i in eachindex(ys)]...)
            return nothing
        end
    )
end

# Adaptive host integration (`ode_solver = Adaptive(alg)`, or a `solvers` entry): an
# in-place SciML right-hand side `f!(du, u, (st, p, ctx, mcs, c), t)` from the same lowered
# rates of the ODEs `odes` of that solver, and a phase that keeps one integrator (created on
# first use) and re-initializes it per cell / per MCS.
function _adaptive_phase(
        c::CompiledPottsSystem, T, dt, scope, odes, solver; scratch = false, sync = true
    )
    ys, locals, bind = _ode_locals(odes)
    env = if scope === :cell
        _cell_env(
            T, :c, getfield(c, :gather_names); mcs = :mcs, extra = (bind..., :time => :tt)
        )
    else
        _model_env(T, getfield(c, :gather_names); extra = (bind..., :time => :tt))
    end
    rates = [lower(_substitute_locals(rate, locals, scope), env) for (_, rate) in odes]
    f = _rgf(
        :(
            (du, u, P, tt) -> begin
                (st, p, ctx, mcs, c) = P
                $([:($(ys[i]) = u[$i]) for i in eachindex(ys)]...)
                $([:(du[$i] = $(rates[i])) for i in eachindex(ys)]...)
                return nothing
            end
        )
    )
    names = [info(x).name for (x, _) in odes]
    return _AdaptiveODE(
        f, solver.alg, solver.kwargs, names,
        scratch ? _ode_scratch_name.(names) : names, scope, T,
        Float64(dt), _state_reads(rates), sync, Dict{UInt, Tuple{WeakRef, Any}}(),
        ReentrantLock()
    )
end

# The state leaves generated host code reads (D-092): `nothing` when it uses the state in a
# way this scan does not follow (then the caller copies everything), else the leaves as
# `(; ownership, cell, site, model, history)` (Bool and tuples of names). It follows
# `st.ownership`, `st.<part>.<name>`, `alias.<name>` for `alias` bound to `st.cell` (a
# `HostPhase` body's `cell`), the cell helpers below given the whole cell state, and
# `PottsDynamics._cellkind` / `CorePotts.owner_kind`. `length`/`size` of a leaf read only
# its shape (not a read).
const _CELL_HELPER_READS = Dict{String, Tuple{Vararg{Symbol}}}(
    "CorePotts.centroid_distance" => (:volume, :anchor, :m1), "CorePotts.centroid" =>
        (:volume, :anchor, :m1),
    "CorePotts.centroid_position" => (:volume, :anchor, :m1),
    "PottsDynamics._centroid_axis" =>
        (:volume, :anchor, :m1),
    "PottsDynamics._displacement_axis" => (:volume, :anchor, :m1),
    ("CorePotts.$n" => (:volume, :m1, :m2) for n in _SHAPE_NAMES)...,
    "CorePotts.cluster_of" => (:cluster,)
)
# (the reference helpers `PottsDynamics._deref_*`, `_sibling`, `_birth` are not listed: code
# calling them reads the whole cell state, conservatively)
function _state_reads(exprs; alias::Union{Nothing, Symbol} = nothing)
    σ = Ref(false)
    whole = Ref(false)
    parts = Dict(p => Set{Symbol}() for p in (:cell, :site, :model, :history))
    iscell(x) = x == :(st.cell) || (alias !== nothing && x === alias)
    function leaf(x)                  # (part, name) of a leaf access, or nothing
        x isa Expr && x.head === :. && length(x.args) == 2 && x.args[2] isa QuoteNode ||
            return nothing
        a, n = x.args[1], x.args[2].value
        a === :st && n === :ownership && return (:ownership, :ownership)
        iscell(a) && return (:cell, n)
        a isa Expr && a.head === :. && a.args[1] === :st && a.args[2] isa QuoteNode &&
            a.args[2].value in keys(parts) &&
            return (a.args[2].value, n)
        return nothing
    end
    function visit(x)
        whole[] && return
        if x === :st || (alias !== nothing && x === alias)
            whole[] = true
        elseif x isa Expr
            l = leaf(x)
            if l !== nothing
                l[1] === :ownership ? (σ[] = true) : push!(parts[l[1]], l[2])
            elseif iscell(x)
                whole[] = true
            elseif x.head === :. && any(p -> x == Expr(:., :st, QuoteNode(p)), keys(parts))
                whole[] = true                          # a whole part passed somewhere
            elseif x.head === :call && x.args[1] in (:length, :size) &&
                    length(x.args) >= 2 && leaf(x.args[2]) !== nothing
                foreach(visit, x.args[3:end])           # the shape only
            elseif x.head === :call &&
                    string(x.args[1]) in (
                    "PottsDynamics._cellkind", "PottsDynamics._slotkind",
                    "CorePotts.owner_kind",
                ) &&
                    length(x.args) >= 2 && x.args[2] === :st
                push!(parts[:cell], :kind)
                string(x.args[1]) == "CorePotts.owner_kind" && (σ[] = true)
                foreach(visit, x.args[3:end])
            elseif x.head === :call && haskey(_CELL_HELPER_READS, string(x.args[1]))
                for a in x.args[2:end]
                    if iscell(a)
                        union!(parts[:cell], _CELL_HELPER_READS[string(x.args[1])])
                    else
                        visit(a)
                    end
                end
            else
                foreach(visit, x.args)
            end
        end
        return
    end
    foreach(visit, exprs)
    whole[] && return nothing
    sorted(p) = Tuple(sort!(collect(parts[p])))
    return (;
        ownership = σ[], cell = sorted(:cell), site = sorted(:site),
        model = sorted(:model), history = sorted(:history),
    )
end

# One SciML integrator per trajectory, keyed by the identity of its live state array (held
# weakly; ensembles run trajectories concurrently through the same phase object), rebuilt if
# the parameter-tuple type changes (another algorithm, backend or relation set).
struct _AdaptiveODE{F, A, K, R}
    f::F
    alg::A
    kwargs::K
    names::Vector{Symbol}
    outs::Vector{Symbol}         # where the results go: `names`, or their `x__ode` scratch
    scope::Symbol
    T::Type
    dt::Float64
    # the state leaves the rates read (`_state_reads`; `nothing`: all)
    reads::R
    # synchronize first (`false`: right after another host phase, which synchronized and
    # enqueued nothing but its copies)
    sync::Bool
    integrators::Dict{UInt, Tuple{WeakRef, Any}}
    lock::ReentrantLock
end

# an adaptive solve runs on the host: an ensemble with one does not batch
# (`EnsembleBatched`)
CorePotts._batch_phase_kind(::_AdaptiveODE) = :refuse

function (ph::_AdaptiveODE)(st, p, ctx, key, mcs, backend)
    return CorePotts.run_phase(ph, st, p, ctx, key, mcs, backend, nothing)
end

# `stats`: the integrator's `PottsStats`, counting the host copies (D-085)
function CorePotts.run_phase(ph::_AdaptiveODE, st, p, ctx, key, mcs, backend, stats)
    ph.sync && CorePotts.sync!(stats, backend)
    owner = st.ownership                                   # identifies the trajectory
    cpu = backend isa KernelAbstractions.CPU
    host = cpu ? st : _adaptive_host_state(ph, stats, backend, st)
    # PottsDynamics' parameters are isbits: nothing to copy
    hp = cpu ? p : CorePotts.adapt_host(stats, p)
    hctx = merge(ctx, (; lattice = CorePotts.host_lattice(stats, ctx.lattice)))
    part = ph.scope === :cell ? host.cell : host.model
    arrays = [getfield(part, n) for n in ph.names]
    outs = [getfield(part, n) for n in ph.outs]
    u = zeros(ph.T, length(arrays))
    t0 = mcs * ph.dt
    function advance!(P, c)
        integ = lock(() -> _cached_integrator(ph.integrators, owner), ph.lock)
        if integ === nothing || typeof(integ.p) !== typeof(P)
            prob = SciMLBase.ODEProblem{true}(ph.f, copy(u), (t0, t0 + ph.dt), P)
            integ = SciMLBase.init(
                prob, ph.alg; save_everystep = false, save_start = false, ph.kwargs...
            )
            lock(() -> _cache_integrator!(ph.integrators, owner, integ), ph.lock)
        else
            # before `reinit!`: its initial-dt guess evaluates the rate
            integ.p = P
            SciMLBase.reinit!(
                integ, u; t0, tf = t0 + ph.dt, erase_sol = true, reset_dt = true
            )
        end
        SciMLBase.solve!(integ)
        if !SciMLBase.successful_retcode(integ.sol)
            LatticeFields.Exec.VERBOSE[] &&
                @warn "Adaptive ODE integration failed at MCS $mcs" *
                (c == 0 ? "" : " (cell $c)") * ": retcode $(integ.sol.retcode)"
            stats !== nothing && (stats.ode_code = integ.sol.retcode)
            return nothing
        end
        return integ.u
    end
    ok = true
    if ph.scope === :cell
        for c in 1:length(host.cell.kind)
            if !(host.cell.volume[c] > 0)
                ph.outs != ph.names && foreach(((o, a),) -> o[c] = a[c], zip(outs, arrays))
                continue
            end
            for (i, a) in enumerate(arrays)
                u[i] = a[c]
            end
            v = advance!((host, hp, hctx, mcs, c), c)
            if v === nothing
                ok = false
                break
            end
            for (i, o) in enumerate(outs)
                o[c] = v[i]
            end
        end
    else
        for (i, a) in enumerate(arrays)
            u[i] = a[1]
        end
        v = advance!((host, hp, hctx, mcs, 0), 0)
        if v === nothing
            ok = false
        else
            for (i, o) in enumerate(outs)
                o[1] = v[i]
            end
        end
    end
    if ok && !cpu
        dst = ph.scope === :cell ? st.cell : st.model
        foreach(
            n -> CorePotts.counted_copy!(stats, getfield(dst, n), getfield(part, n)),
            ph.outs
        )
    end
    return 0
end

# The host state of an adaptive solve on a device (D-092): the unknowns, the leaves the
# rates read and, for cell ODEs, `volume` (dead cells are skipped) come down; scratch
# outputs are host buffers (every entry is written); every other leaf stays on the device,
# unread.
function _adaptive_host_state(ph::_AdaptiveODE, stats, backend, st)
    r = ph.reads
    r === nothing && return CorePotts.snapshot(stats, backend, st)
    cell, model = if ph.scope === :cell
        ((r.cell..., ph.names..., :volume), r.model)
    else
        (r.cell, (r.model..., ph.names...))
    end
    host = CorePotts.host_leaves(
        stats, st; ownership = r.ownership, cell = unique(cell),
        model = unique(model), r.site, r.history
    )
    # not copied down
    fresh = Tuple(n for n in ph.outs if !(n in (ph.scope === :cell ? cell : model)))
    isempty(fresh) && return host
    function bufs(nt)
        return merge(
            nt,
            NamedTuple{fresh}(map(n -> CorePotts.host_buffer(getfield(nt, n)), fresh))
        )
    end
    if ph.scope === :cell
        return CorePotts.CPMState(
            host.ownership, bufs(host.cell), host.site, host.model, host.history
        )
    else
        return CorePotts.CPMState(
            host.ownership, host.cell, host.site, bufs(host.model), host.history
        )
    end
end

function _cached_integrator(cache, owner)
    e = get(cache, objectid(owner), nothing)
    return e !== nothing && e[1].value === owner ? e[2] : nothing
end
function _cache_integrator!(cache, owner, integ)
    filter!(kv -> kv[2][1].value !== nothing, cache)            # drop finished trajectories
    cache[objectid(owner)] = (WeakRef(owner), integ)
    return integ
end

# The ODE unknowns as local values `y_i` inside the step (Jacobi: every rate sees the state
# at the start of the stage).
function _ode_locals(odes)
    ys = [Symbol(:y_, i) for i in eachindex(odes)]
    locals = Dict{Any, Any}()
    bind = Dict{Symbol, Any}()
    for (i, (x, _)) in enumerate(odes)
        s = _tag(_sym(Symbol(:__y, i)), Entity(:builtin, Symbol(:__y, i), nothing, (;)))
        locals[_unwrap(x)] = _unwrap(s)
        bind[Symbol(:__y, i)] = ys[i]
    end
    return ys, locals, bind
end

# The ODE locals replace the current entity's unknowns, but not inside population folds nor
# as the variable of an indexed read: `sum(h for c in cells)` and `h[j]` read the cells'
# stored values (the state at the start of the MCS step, D-029, held over the whole step
# through scratch `x__ode`), not `ncells` copies of this cell's local. The index of
# a read is this cell's expression, so it does see the locals (`w[ifelse(h > 0, id, j)]`
# follows the stepped `h`; `_index_reads!`). A literal `h[id]` is this cell's own
# unknown, so it is the local (`_own_read`). (Model unknowns are one value everywhere, so
# model ODEs substitute inside folds too.)
function _substitute_locals(rate, locals, scope = :cell)
    scope === :model && return Symbolics.substitute(rate, locals; fold = Val(false))
    subs = Dict{Any, Any}(locals)
    foreach(((x, l),) -> subs[_own_read(x)] = l, collect(locals))
    return _substitute_cell(rate, subs)
end

# The indexed reads `value_at(x, i)` outside population folds whose index `i` holds a local
# map to `value_at(x, i′)` (`_index_reads!`); one substitution then applies them with the
# locals. A rate without such reads substitutes exactly as before (same code).
function _substitute_cell(x, subs)
    x = _unwrap(x)
    reads = _index_reads!(Dict{Any, Any}(), x, subs)
    return Symbolics.substitute(
        x, isempty(reads) ? subs : merge(subs, reads); fold = Val(false),
        filterer = _outside_populations
    )
end
function _outside_populations(ex)
    return !(
        iscall(ex) && (
            operation(ex) === population ||
                operation(ex) === value_at && length(arguments(ex)) == 2
        )
    ) &&
        SymbolicUtils.default_substitute_filter(ex)
end

function _index_reads!(out, x, subs)
    (x isa SymbolicUtils.BasicSymbolic && iscall(x)) || return out
    (haskey(subs, x) || operation(x) === population) && return out
    if operation(x) === value_at && length(arguments(x)) == 2
        v, i = arguments(x)
        j = _substitute_cell(i, subs)
        isequal(j, i) || (out[x] = _unwrap(value_at(Symbolics.wrap(v), Symbolics.wrap(j))))
        return out
    end
    foreach(a -> _index_reads!(out, a, subs), arguments(x))
    return out
end

# `substeps` fixed steps of a fixed-step `solver` over one MCS (`dt`), on locals `ys`. The
# rates are expanded in place: each rate evaluation (Euler's stage, RK4's four) is the rates
# in a `let` binding `tt` and `ys`, plain code of the phase (D-103, D-104). There is no
# closure path: a `rhs` closure inside a RuntimeGeneratedFunction body is lowered by Julia
# 1.12 to an opaque closure, built on every call with its captures (`st`, `p`, `ctx`, `c`)
# on the heap whenever the compiler does not inline the rate (a gather's loop, a long sum,
# an `ifelse` chain, a Hill term, a population fold): 48–640 B per cell per MCS on the CPU,
# and a Metal compile failure (`jl_new_opaque_closure_jlcall`).
function _ode_steps(solver, T, dt, ys, rates)
    n = length(ys)
    substeps = something(solver.substeps, 1)
    h = :($T($dt / $substeps))
    bindings(t, args) = Expr(:block, :(tt = $t), [:($(ys[i]) = $(args[i])) for i in 1:n]...)
    call(t, args...) = Expr(:let, bindings(t, args), :(($(rates...),)))
    lowerclip = solver isa ExplicitEuler ? solver.lower_bound : nothing
    clip(v) = lowerclip === nothing ? v : :(max($v, $T($lowerclip)))
    step = if solver isa RK4
        k(j) = [Symbol(:k, j, :_, i) for i in 1:n]
        quote
            ($(k(1)...),) = $(call(:tt, ys...))
            ($(k(2)...),) = $(
                call(
                    :(tt + h / 2), [
                        :($(ys[i]) + h / 2 * $(k(1)[i]))
                            for i in 1:n
                    ]...
                )
            )
            ($(k(3)...),) = $(
                call(
                    :(tt + h / 2), [
                        :($(ys[i]) + h / 2 * $(k(2)[i]))
                            for i in 1:n
                    ]...
                )
            )
            (
                $(k(4)...),
            ) = $(call(:(tt + h), [:($(ys[i]) + h * $(k(3)[i])) for i in 1:n]...))
            ($(ys...),) = (
                $(
                    [
                        clip(
                            :(
                                $(ys[i]) +
                                    h / 6 *
                                    (
                                    $(k(1)[i]) + 2 * $(k(2)[i]) + 2 * $(k(3)[i]) +
                                        $(k(4)[i])
                                )
                            )
                        ) for i in 1:n
                    ]...
                ),
            )
        end
    else
        quote
            ($(Symbol.(:k1_, 1:n)...),) = $(call(:tt, ys...))
            ($(ys...),) = ($([clip(:($(ys[i]) + h * $(Symbol(:k1_, i)))) for i in 1:n]...),)
        end
    end
    return quote
        h = $h
        for s in 1:($substeps)
            tt = $T(mcs) * $T($dt) + $T(s - 1) * h
            $step
        end
    end
end

# Discrete components (D-065 Q9): one fused phase per clock and scope, after the ODEs
# and before the links and the lifecycle. Every new value is computed from the pre-tick
# state before any slot is written (Jacobi; a same-step read `x(k)` arrives already
# substituted by `mtkcompile`), for live cells of each component's kinds. With several
# phases (cell and model scope, or several clocks that may tick at the same MCS) every phase
# first writes scratch slots `x__tick`, and the slots are published only after all of them
# ran, so no block ever reads another's post-tick value. A model with a single phase writes
# its slots directly.
function _tick_groups(c::CompiledPottsSystem)
    return unique((b.scope, b.every, b.offset) for b in getfield(c, :discrete))
end
function _tick_scratch(c::CompiledPottsSystem)
    return length(_tick_groups(c)) > 1 || _reads_other_cells_slots(c)
end

# A cell-scope tick that reads a discrete slot of another cell (`x[j]`, a gather, a fold
# that is not hoisted, a link partner) must not see cells that already ticked: it needs
# scratch slots even in a single phase. Reads of the cell's own slots do not.
function _reads_other_cells_slots(c::CompiledPottsSystem)
    slots = Set{Symbol}(
        info(x).name for b in getfield(c, :discrete) if b.scope === :cell
            for x in b.slots
    )
    isempty(slots) && return false
    hit = Ref(false)
    function reads_slot(y)
        found = Ref(false)
        _walk_all(
            z -> (
                i = info(z);
                i !== nothing && i.role === :cell && i.name in slots && (found[] = true)
            ),
            y
        )
        return found[]
    end
    for b in getfield(c, :discrete), x in b.next
        b.scope === :cell || continue
        _walk_all(x) do y
            hit[] && return
            iscall(y) && operation(y) in (value_at, gather, population) && reads_slot(y) &&
                (hit[] = true)
        end
    end
    return hit[]
end
_tick_scratch_name(n::Symbol) = Symbol(n, :__tick)

# MTK clock ticks at `t = offset + k·every` MCS happen after MCS `t - 1`: `mcs % every ==
# mod(offset - 1, every)`
function _clocked(every, offset, ph)
    return every == 1 && offset == 0 ? ph : _Gated(every, mod(offset - 1, every), ph)
end

function _discrete_phases(c::CompiledPottsSystem, T)
    isempty(getfield(c, :discrete)) && return Any[]
    rn = getfield(c, :gather_names)
    scratch = _tick_scratch(c)
    computes = Any[]
    commits = Any[]
    for key in _tick_groups(c)
        scope, every, offset = key
        bs = [b for b in getfield(c, :discrete) if (b.scope, b.every, b.offset) == key]
        if scope === :cell
            used = Set(n for b in bs for x in b.next for (r, n) in _uses(x) if r === :model)
            pops = [s for s in getfield(c, :discrete_pops) if s.first in used]
            isempty(pops) ||
                push!(computes, _clocked(every, offset, _slots_phase(T, pops, rn)))
            push!(
                computes,
                _clocked(
                    every, offset, CorePotts.CellPhase(
                        _rgf(
                            _tick_expr(
                                bs, T, rn, :cell; scratch
                            )
                        )
                    )
                )
            )
        else
            push!(
                computes,
                _clocked(
                    every, offset, CorePotts.ModelPhase(
                        _rgf(
                            _tick_expr(
                                bs, T, rn, :model; scratch
                            )
                        )
                    )
                )
            )
        end
        scratch || continue
        for b in bs, x in b.slots
            n = info(x).name
            push!(
                commits,
                _clocked(
                    every, offset, CorePotts.CopyPhase(
                        (scope, n) =>
                            (scope, _tick_scratch_name(n))
                    )
                )
            )
        end
    end
    return Any[computes..., commits...]
end

function _tick_expr(bs, T, rn, scope; scratch = false)
    env = if scope === :cell
        _cell_env(T, :c, rn; mcs = :mcs, key = :key)
    else
        _model_env(T, rn; key = :key)
    end
    arr(n) = scope === :cell ? :(st.cell.$n) : :(st.model.$n)
    idx = scope === :cell ? :c : 1
    dst(n) = arr(scratch ? _tick_scratch_name(n) : n)
    body = Any[]
    if scope === :cell
        # a dead cell does not tick (its scratch keeps its value, so publishing leaves it
        # unchanged)
        keep = if scratch
            [
                :(@inbounds $(dst(info(x).name))[c] = $(arr(info(x).name))[c])
                    for b in bs
                    for x in b.slots
            ]
        else
            Any[]
        end
        push!(
            body, :(
                @inbounds st.cell.volume[c] > 0 ||
                    $(Expr(:block, keep..., :(return nothing)))
            )
        )
        any(b -> !isempty(b.kinds), bs) &&
            push!(body, :(kc = PottsDynamics._cellkind(st, c)))
    end
    writes = Any[]
    for (i, b) in enumerate(bs)
        gated = scope === :cell && !isempty(b.kinds)
        g = Symbol(:g_, i)
        gated && push!(body, :($g = $(_kindtest(:kc, b.kinds))))
        for (j, (x, r)) in enumerate(zip(b.slots, b.next))
            v = Symbol(:v_, i, :_, j)
            n = info(x).name
            a = arr(n)
            new = :(convert(eltype($a), $(lower(r, env))))
            # another kind keeps its value (the component is not instantiated there)
            push!(body, :($v = $(gated ? :($g ? $new : (@inbounds $a[$idx])) : new)))
            push!(writes, :(@inbounds $(dst(n))[$idx] = $v))
        end
    end
    args = scope === :cell ? :((st, p, ctx, key, mcs, c)) : :((st, p, ctx, key, mcs))
    return :($args -> $(Expr(:block, body..., writes..., :(return nothing))))
end

# `@link`/`@unlink` rules: host phases over the contact graph / existing links.
# D-066 boundary (c): each `@link`/`@unlink` host phase first drops every link of a dead
# cell (volume 0, killed by copies), before any condition is evaluated or link created, so
# a stale degree or `linked` never blocks creation and no 0/0 centroid reaches `distance`.
function _drop_dead_links()
    return quote
        for ea in 1:length(cell.kind)
            cell.volume[ea] == 0 && CorePotts.remove_incident!(store, ea)
        end
    end
end

_ordered(c::CompiledPottsSystem, r::Symbol) =
    any(x -> x.name === r && x.ordered, getfield(c, :relationships))
# Whether the link energy `E` of relationship `r` is a chain term that is not symmetric in
# `a` and `b`, so that the order of a link's cells matters (an unordered relationship's
# terms are symmetrized at compile time)
function _ordered_ends(c::CompiledPottsSystem, r::Symbol, E)
    return _ordered(c, r) && !_symmetric_ends(c, E)
end
# The test that visits each link of a loop over `ea` and its slots `ek` once: from its lower
# cell, or (`ends`, a chain term that is not symmetric) from its predecessor `a`, whose slot
# 2 holds the successor `b` (D-398)
_link_once(ends::Bool) = ends ? :(ek == 2 && eb != 0) : :(eb > ea)

function _link_phases(c::CompiledPottsSystem, T)
    rn = getfield(c, :gather_names)
    out = Any[]
    for r in getfield(c, :link_rules)
        store = _link_store(c, r.relationship, :cell; payloads = true)
        defaults = [
            Expr(:kw, info(x).name, T(info(x).default))
                for x in getfield(c, :edge_vars)[r.relationship]
        ]
        body = if r.action === :unlink
            cond = lower(r.when, _edge_env(T, :ea, :eb, :ek, :ed, rn; mcs = :mcs))
            once = _link_once(_ordered_ends(c, r.relationship, r.when))
            quote
                store = $store
                $(_drop_dead_links())
                for ea in 1:length(cell.kind), ek in 1:size(store.links, 1)
                    eb = store.links[ek, ea]
                    $once || continue
                    ed = CorePotts.centroid_distance($T, cell, ctx.lattice, ea, eb)
                    $cond && CorePotts.remove_link!(store, ea, eb)
                end
            end
        else
            ab = lower(
                r.when,
                LowerEnv(
                    T, :edge, Dict{Symbol, Any}(
                        :a => :ea, :b => :eb, :distance =>
                            :ed, :mcs => :mcs
                    ), rn
                )
            )
            ba = lower(
                r.when,
                LowerEnv(
                    T, :edge, Dict{Symbol, Any}(
                        :a => :eb, :b => :ea, :distance =>
                            :ed, :mcs => :mcs
                    ), rn
                )
            )
            ordered = _ordered(c, r.relationship)
            add = if ordered
                # an ordered link runs from the end the condition holds for (`a`) to
                # the other; a link that would branch the chain or close a cycle is not made
                :(
                    (
                        $ab && CorePotts.add_chain_link!(store, ea, eb; $(defaults...))
                    ) || (
                        $ba && CorePotts.add_chain_link!(store, eb, ea; $(defaults...))
                    )
                )
            else
                :(($ab || $ba) && CorePotts.add_link!(store, ea, eb; $(defaults...)))
            end
            quote
                store = $store
                $(_drop_dead_links())
                g = CorePotts.contact_graph(
                    st.ownership, ctx.lattice, ctx.contact,
                    length(cell.kind)
                )
                for ea in 1:length(cell.kind)
                    cell.volume[ea] > 0 || continue
                    for eb in CorePotts.contact_neighbors(g, ea)
                        eb > ea || continue
                        CorePotts.linked(store, ea, eb) && continue
                        ed = CorePotts.centroid_distance($T, cell, ctx.lattice, ea, eb)
                        $add
                    end
                end
            end
        end
        f = _rgf(:((cell, st, p, ctx, mcs) -> $(Expr(:block, body, :(return nothing)))))
        # D-092: the body writes only its relationship's columns; it reads what the scan
        # finds
        writes = (
            CorePotts.adjacency_name(r.relationship),
            (
                Symbol(:link_, info(x).name)
                    for x in getfield(c, :edge_vars)[r.relationship]
            )...,
        )
        rd = _state_reads((body,); alias = :cell)
        reads = if rd === nothing || !all(isempty, (rd.site, rd.model, rd.history))
            nothing
        else
            Tuple(
                n
                    for n in ((rd.ownership ? (:ownership,) : ())..., rd.cell...)
                    if !(n in writes)
            )
        end
        push!(out, CorePotts.HostPhase(f; every = r.every, reads, writes))
    end
    return out
end

function _site_update_phases(c, T, us, every, rn)
    env = _site_env(T, :i, rn; mcs = :mcs, key = :key)
    names = [info(_unwrap(u.eq.lhs)).name for u in us]
    buffered = any(in(getfield(c, :scratch)), names)
    vals = [
        :(
            $(Symbol(:v_, j)) = $(
                _with_ref_term(() -> lower(u.eq.rhs, env), _update_label(u))
            )
        )
            for (j, u) in enumerate(us)
    ]
    writes = [
        begin
            dst = buffered ? Symbol(n, :__next) : n
            # bounds: the site phase runs over i ∈ 1:nsites, every site column's length
            :(@inbounds st.site.$dst[i] = $(Symbol(:v_, j)))
        end
            for (j, n) in enumerate(names)
    ]
    gate = every == 1 ? nothing : :(mcs % $every == 0 || return nothing)
    f = _rgf(
        :(
            (st, p, ctx, key, mcs, i) -> $(
                Expr(
                    :block, gate, vals..., writes..., :(return nothing)
                )
            )
        )
    )
    phases = Any[CorePotts.SitePhase(f)]
    if buffered
        for n in names
            copier = CorePotts.CopyPhase((:site, n) => (:site, Symbol(n, :__next)))
            push!(phases, every == 1 ? copier : _Gated(every, copier))
        end
    end
    return phases
end

"""
A phase that runs only after MCS `mcs` with `mcs % every == offset`: `Every(n)` (offset 0,
MCS 0, n, …) and the clocks of discrete components (`_clocked`).
"""
struct _Gated{P}
    every::Int
    offset::Int
    phase::P
end
_Gated(every::Integer, phase) = _Gated(every, 0, phase)
# a gated phase runs once per replica in a batch, unless the phase it gates refuses one
function CorePotts._batch_phase_kind(g::_Gated)
    return CorePotts._batch_phase_kind(g.phase) === :refuse ? :refuse : :replica
end
function (g::_Gated{P})(st, p, ctx, key, mcs, backend) where {P}
    return CorePotts.run_phase(g, st, p, ctx, key, mcs, backend, nothing)
end
function CorePotts.run_phase(g::_Gated{P}, st, p, ctx, key, mcs, backend, stats) where {P}
    return if mcs % g.every == g.offset
        CorePotts.run_phase(g.phase, st, p, ctx, key, mcs, backend, stats)
    else
        0
    end
end

function _model_env(T, rn; mcs = :mcs, key = nothing, extra = ())
    return LowerEnv(
        T, :model,
        Dict{Symbol, Any}(:mcs => mcs, _draws(key, mcs, 0)..., extra...), rn
    )
end

function _model_update_expr(c, T, us, every, rn)
    env = _model_env(T, rn; key = :key)
    vals = [
        :(
            $(Symbol(:v_, j)) = $(
                _with_ref_term(() -> lower(u.eq.rhs, env), _update_label(u))
            )
        )
            for (j, u) in enumerate(us)
    ]
    # bounds: every model column has one entry
    writes = [
        :(@inbounds st.model.$(info(_unwrap(u.eq.lhs)).name)[1] = $(Symbol(:v_, j)))
            for (j, u) in enumerate(us)
    ]
    gate = every == 1 ? nothing : :(mcs % $every == 0 || return nothing)
    return :(
        (st, p, ctx, key, mcs) -> $(
            Expr(
                :block, gate, vals..., writes..., :(return nothing)
            )
        )
    )
end

function _cell_update_expr(c, T, us, every, rn)
    env = _cell_env(T, :c, rn; mcs = :mcs, key = :key)
    vals = [
        :(
            $(Symbol(:v_, j)) = $(
                _with_ref_term(() -> lower(u.eq.rhs, env), _update_label(u))
            )
        )
            for (j, u) in enumerate(us)
    ]
    # bounds: the cell phase runs over c ∈ 1:capacity, every cell column's length
    writes = [
        :(@inbounds st.cell.$(info(_unwrap(u.eq.lhs)).name)[c] = $(Symbol(:v_, j)))
            for (j, u) in enumerate(us)
    ]
    gate = every == 1 ? nothing : :(mcs % $every == 0 || return nothing)
    return :(
        (st, p, ctx, key, mcs, c) -> $(
            Expr(
                :block, gate,
                :(@inbounds st.cell.volume[c] > 0 || return nothing), vals..., writes...,
                :(return nothing)
            )
        )
    )
end

# Edge-scope updates of one stage (D-169): once per existing link `(ea, eb)` of the written
# variables' relationship, run by one end `ea` (one work item per cell): the lower-numbered
# end, or on a chain whose updates read `a` and `b` unevenly the predecessor (D-398). It
# runs in the environment of `links(rel)` and `@unlink` (`a`, `b`, `distance`, parameters,
# `mcs`, the relationship's link variables at slot `ek` of `ea`'s row). Every new value of
# the link is computed before any is written, and each is written at both stored ends (`ek`
# in `ea`'s row, its partner slot in `eb`'s): each slot is written and read by one work item
# only, so the cells run in parallel. Links are neither created nor removed; empty slots and
# links with a dead end (volume 0, whose centroid is 0/0: `link_delta` skips them too) are
# left as they are. One phase per relationship of the stage, in declaration order (an edge
# update reads only its own relationship's variables, so they are independent).
function _edge_update_phases(c, T, us, every, rn)
    function rel(u)
        return only(
            r
                for (r, vs) in getfield(c, :edge_vars)
                if any(x -> info(x).name === _update_name(u), vs)
        )
    end
    return Any[
        CorePotts.CellPhase(
            _rgf(
                _edge_update_expr(
                    c, T, r.name, filter(u -> rel(u) === r.name, us), every, rn
                )
            )
        )
            for r in getfield(c, :relationships) if any(u -> rel(u) === r.name, us)
    ]
end
function _edge_update_expr(c, T, r::Symbol, us, every, rn)
    names = [info(_unwrap(u.eq.lhs)).name for u in us]
    env = _edge_env(T, :ea, :eb, :ek, :ed, rn; mcs = :mcs, mode = :edge_update)
    vals = [
        :(
            $(Symbol(:v_, j)) = $(
                _with_ref_term(() -> lower(u.eq.rhs, env), _update_label(u))
            )
        )
            for (j, u) in enumerate(us)
    ]
    writes = [
        begin
            col = :(st.cell.$(Symbol(:link_, n)))
            # bounds: ek, kb ≤ maxdegree rows; ea, eb are linked cell ids ≤ capacity
            :(
                @inbounds (
                    $col[ek, ea] = $(Symbol(:v_, j));
                    $col[kb, eb] = $(Symbol(:v_, j))
                )
            )
        end
            for (j, n) in enumerate(names)
    ]
    gate = every == 1 ? nothing : :(mcs % $every == 0 || return nothing)
    once = _link_once(any(u -> _ordered_ends(c, r, u.eq.rhs), us))
    return :(
        (st, p, ctx, key, mcs, c) -> $(
            Expr(
                :block, gate,
                :(@inbounds st.cell.volume[c] > 0 || return nothing),
                :(store = $(_link_store(c, r))),
                :(ea = c),
                :(
                    for ek in 1:size(store.links, 1)
                        eb = @inbounds store.links[ek, ea]
                        # empty (0) or counted from `eb`
                        $once || continue
                        @inbounds st.cell.volume[eb] > 0 || continue
                        ed = CorePotts.centroid_distance($T, st.cell, ctx.lattice, ea, eb)
                        $(vals...)
                        # ≥ 1: links are stored at both ends
                        kb = CorePotts.link_slot(store, eb, ea)
                        $(writes...)
                    end
                ),
                :(return nothing)
            )
        )
    )
end

const _INDICATOR_OPS = (==, !=, <, <=, >, >=, !, &, |, xor)
# operations a parameter-only expression may use (evaluated on the host from `p`)
const _HOST_OPS = (
    _FLOAT_OPS..., +, -, *, ^, abs, min, max, ifelse, _intdiv, _INDICATOR_OPS...,
)

"""Whether `x` reads only parameters and constants through plain arithmetic (`kind = true`:
and the built-in `kind`, a kind-conditional cell-variable default, E1)."""
function _param_only(x; kind = false)
    ok = Ref(true)
    _walk(x) do y
        i = info(y)
        if i !== nothing
            (i.role === :param || (kind && i.role === :builtin && i.name === :kind)) ||
                (ok[] = false)
        elseif iscall(y)
            operation(y) in _HOST_OPS || (ok[] = false)
        else
            SymbolicUtils.isconst(y) || (ok[] = false)
        end
    end
    return ok[]
end

# ---------------------------------------------------------------------------------------
# Lifecycle

# Rule cadences. Every lifecycle rule has its own `Every(n)`: it is checked at MCS
# where `mcs % n == 0`. The whole lifecycle pass runs every `g = gcd(n…)` MCS
# (`Lifecycle.every`: the other MCS skip the trigger kernel and its host sync), and a rule
# whose `n` is not `g` is gated inside the trigger by `_cadence_gate`. A model whose rules
# share one cadence (the default `Every(1)` included) generates no modulo gate at all.
# `@transition`, `@remove` and `@create` rules take the same path (`_lifecycle_rules`).
_lifecycle_every(rules) = isempty(rules) ? 1 : gcd((r.every for r in rules)...)
_cadence_gate(n, g) = n == g ? nothing : :(mcs % $n == 0)
_gated(gate, test) = gate === nothing ? test : :($gate && $test)

# Two rules of one domain that can fire for the same cell (their kinds overlap): only the
# rule that fired may run its daughter state rule, so the trigger reports which one it was
# (`CorePotts.ruled_event`) and the state rules take its index. The first matching rule
# (in model order) wins, its division and its state. Models without such overlaps generate
# plain events and kind-gated state rules (no rule index at all).
function _overlapping_rules(divisions)
    for (i, a) in enumerate(divisions), b in divisions[(i + 1):end]
        typeof(a.domain) == typeof(b.domain) && _kinds_overlap(a.domain, b.domain) &&
            return true
    end
    return false
end

# The lifecycle rules of a model, each with its cadence: removals, transitions,
# divisions, creations
function _lifecycle_rules(c::CompiledPottsSystem)
    s = getfield(c, :sys)
    return Any[
        _p(s, :removals); _p(s, :transitions); getfield(c, :divisions); _p(s, :creates)
    ]
end

# Rule indices. With `@transition` rules every event names its rules (`ruled_event`): the
# index `i + M * j` holds the division rule `i` and the transition rule `j` that fired (0:
# none), with `M` the number of division rules plus one. Without transitions `M = 0` and the
# index is the division rule's alone (only when divisions overlap).
_rule_base(c::CompiledPottsSystem) =
    isempty(_p(getfield(c, :sys), :transitions)) ? 0 : length(getfield(c, :divisions)) + 1
_ruled(c::CompiledPottsSystem) =
    _rule_base(c) > 0 || _overlapping_rules(getfield(c, :divisions)) || _ref_retire(c)
# whether a removal hands its sites to a cell (`sites => ref`): its removals then name
# the rule that fired (`CorePotts.ruled_event(EVENT_REMOVE, j)`), read by the destination
_ref_retire(c::CompiledPottsSystem) = any(_retire_ref, _p(getfield(c, :sys), :removals))
# the test that division rule `i` fired, in a function of the rule index `rule`
_division_fired(i, M) = M == 0 ? :(rule == $i) : :(rule % $M == $i)

# The trigger: the event of cell `c`. A removal wins; otherwise the first transition and
# the first division that fire, a division with its transition (`transitioning`). Every
# condition reads the state before the lifecycle.
function _trigger_expr(c::CompiledPottsSystem, T)
    rn = getfield(c, :gather_names)
    s = getfield(c, :sys)
    env = _cell_env(T, :c, rn; mcs = :mcs, key = :key)
    g = _lifecycle_every(_lifecycle_rules(c))
    ruled = _ruled(c)
    M = _rule_base(c)
    kindtest(d) = _kindtest(:(PottsDynamics._cellkind(st, c)), d.kinds)
    refs = _ref_retire(c)
    retires = map(enumerate(_p(s, :removals))) do (j, r)
        e = refs ? :(CorePotts.ruled_event(CorePotts.EVENT_REMOVE, Int32($j))) :
            :(CorePotts.EVENT_REMOVE)
        _gated(
            _cadence_gate(r.every, g),
            :($(kindtest(r.domain)) && $(lower(r.when, env)) && return $e)
        )
    end
    transitions = map(enumerate(_p(s, :transitions))) do (j, r)
        _gated(
            _cadence_gate(r.every, g),
            :(
                tj == 0 && PottsDynamics._cellkind(st, c) != $(_transition_target(s, r)) &&
                    $(kindtest(r.domain)) &&
                    $(lower(r.when, env)) && (tj = Int32($j))
            )
        )
    end
    function event(e, i)
        ruled || return e
        M == 0 && return :(CorePotts.ruled_event($e, $i))
        return :(
            CorePotts.ruled_event(
                tj > 0 ? CorePotts.transitioning($e) : $e, Int32($i) + Int32($M) * tj
            )
        )
    end
    # each rule divides by its own domain: cells(k…) → the cell alone, clusters(k…) →
    # the whole cluster of the root (only the root's rule fires; compile.jl keeps kinds
    # disjoint)
    tests = map(enumerate(getfield(c, :divisions))) do (i, d)
        gate = _cadence_gate(d.every, g)
        if d.domain isa ClusterDomain
            _gated(
                gate, :(
                    CorePotts.cluster_of(st.cell, c) == c &&
                        $(_kindtest(:(PottsDynamics._cellkind(st, c)), d.domain.kinds)) &&
                        $(lower(d.when, env)) &&
                        return $(event(:(CorePotts.EVENT_DIVIDE_CLUSTER), i))
                )
            )
        else
            _gated(
                gate, :(
                    $(_kindtest(:(PottsDynamics._cellkind(st, c)), d.domain.kinds)) &&
                        $(lower(d.when, env)) &&
                        return $(event(:(CorePotts.EVENT_DIVIDE), i))
                )
            )
        end
    end
    body = if M == 0
        Any[retires..., tests..., :(return CorePotts.EVENT_NONE)]
    else
        Any[
            retires..., :(tj = Int32(0)), transitions..., tests...,
            :(
                return tj > 0 ?
                    CorePotts.ruled_event(CorePotts.EVENT_TRANSITION, Int32($M) * tj) :
                    CorePotts.EVENT_NONE
            ),
        ]
    end
    return :((st, p, ctx, key, mcs, c) -> $(Expr(:block, body...)))
end

function _lifecycle(c::CompiledPottsSystem, T)
    _has_lifecycle_rules(getfield(c, :sys)) || return nothing
    rn = getfield(c, :gather_names)
    # compiled first (`generated_code` reads it so)
    trigger = _rgf(_trigger_expr(c, T))
    g = _lifecycle_every(_lifecycle_rules(c))
    ruled = _ruled(c)
    ids = eachindex(getfield(c, :divisions))
    cellids = filter(i -> getfield(c, :divisions)[i].domain isa CellDomain, ids)
    clusterids = filter(i -> getfield(c, :divisions)[i].domain isa ClusterDomain, ids)
    return CorePotts.Lifecycle(
        trigger; normal = _division_normal(c, cellids, T, ruled),
        cluster_normal = _division_normal(c, clusterids, T, ruled),
        divide! = _division_rules(c, cellids, T, :parent, ruled),
        cluster_divide! = _division_rules(
            c, clusterids, T, :(CorePotts.cluster_of(st.cell, parent)), ruled
        ),
        every = g, rules = ruled, release = _release(c),
        owner_changed = _ownership_hook(c, T),
        daughter_kind = _daughter_kind_rule(c, T, ruled), kind = _transition_kind(c),
        transition! = _transition_rules(c, T), remove = _retire_to(c, T),
        create = _create_cells(c, T)
    )
end

# `@create` (D-345): the `CorePotts.CreateCells` of the model's creation rules, else
# `nothing`. Per rule `j`: the trigger's decision and ball (model scope, on the state
# before the round), the cell defaults of a new cell of kind `k` (`init!`), its rule values
# (`set!`, in the new cell's scope, after its sites moved; every value is computed before
# any is written) and the commit of one moved site (the model's commit without `@on_copy`)
function _create_cells(c::CompiledPottsSystem, T)
    sys = getfield(c, :sys)
    rs = _p(sys, :creates)
    isempty(rs) && return nothing
    rn = getfield(c, :gather_names)
    g = _lifecycle_every(_lifecycle_rules(c))
    menv = _model_env(T, rn; key = :key)
    N = length(_p(sys, :lattice).dims)
    zc = Expr(:tuple, (:(zero($T)) for _ in 1:N)...)
    fires = Any[]
    sets = Any[]
    kinds = Int32[]
    for (j, r) in enumerate(rs)
        k = _create_kind(sys, r)
        push!(kinds, Int32(k))
        center = Expr(:tuple, (:($T($(lower(x, menv)))) for x in r.center)...)
        test = _gated(_cadence_gate(r.every, g), lower(r.when, menv))
        radius = :($T($(lower(r.radius, menv))))
        push!(fires, :(j == $j && $test && return (true, $center, $radius)))
        isempty(r.rules) && continue
        env = _cell_env(T, :d, rn; kind = :(Int32($k)), mcs = :mcs, key = :key)
        vals = Any[]
        writes = Any[]
        for (q, (x, v)) in enumerate(r.rules)
            tmp = Symbol(:v, q)
            push!(vals, :($tmp = $(lower(v, env))))
            # bounds: d is a cell id ≤ capacity (the lifecycle's free slot)
            push!(writes, :(@inbounds st.cell.$(info(x).name)[d] = $tmp))
        end
        push!(sets, :(j == $j && $(Expr(:block, vals..., writes..., :(return nothing)))))
    end
    trigger = _rgf(
        :(
            (st, p, ctx, key, mcs, j) -> begin
                $(fires...)
                return (false, $zc, zero($T))
            end
        )
    )
    inits = _cell_default_inits(c, T)
    init! = if isempty(inits)
        CorePotts.no_create_init
    else
        _rgf(:((st, p, ctx, key, mcs, d, k) -> $(Expr(:block, inits..., nothing))))
    end
    set! = if isempty(sets)
        CorePotts.no_create_set
    else
        _rgf(:((st, p, ctx, key, mcs, d, j) -> $(Expr(:block, sets..., nothing))))
    end
    return CorePotts.CreateCells(
        trigger; kinds = Tuple(kinds),
        skip_frozen = Tuple(r.frozen === :skip for r in rs), init!, set!,
        commit! = _rgf(_commit_expr(c, T; copy = false))
    )
end

# `@remove … sites => ref` (D-332 P1, P2): the destination of a removed cell `c` by the
# removal rule `j` that fired (`rule`; 0, the medium, for `sites => medium`), the
# values of its updates (`value!`, into row `k` of the buffers `vals`, read at `c` before
# the lifecycle) and the updates of the destination `t` (`add!`, in cell order)
function _retire_to(c::CompiledPottsSystem, T)
    _ref_retire(c) || return nothing
    rn = getfield(c, :gather_names)
    env = _cell_env(T, :c, rn; mcs = :mcs, key = :key)
    rs = _p(getfield(c, :sys), :removals)
    names = unique(
        Symbol[info(arguments(_unwrap(x))[1]).name for r in rs for (x, _) in r.writes]
    )
    to = Any[]
    vals = Any[]
    adds = Any[]
    for (j, r) in enumerate(rs)
        _retire_ref(r) || continue
        push!(to, :(rule == $j && return Int32($(lower(r.to, env)))))
        isempty(r.writes) && continue
        vs = Any[]
        as = Any[]
        for (x, v) in r.writes
            n = info(arguments(_unwrap(x))[1]).name
            # bounds: k ≤ the buffers' length, the capacity (the walk's event rows)
            set = :(@inbounds vals.$n[k] = convert(eltype(vals.$n), $(lower(v, env))))
            # bounds: t is a live cell id ≤ capacity (the pipeline's destination check)
            add = :(@inbounds st.cell.$n[t] = st.cell.$n[t] + vals.$n[k])
            push!(vs, set)
            push!(as, add)
        end
        push!(vals, :(rule == $j && return $(Expr(:block, vs..., nothing))))
        push!(adds, :(rule == $j && return $(Expr(:block, as..., nothing))))
    end
    fn(args, b) = isempty(b) ? nothing : _rgf(:($args -> $(Expr(:block, b..., nothing))))
    value! = fn(:((st, p, ctx, key, mcs, c, vals, k, rule)), vals)
    add! = fn(:((st, p, ctx, key, mcs, t, vals, k, rule)), adds)
    dest = Expr(:block, to..., :(return Int32(0)))
    return CorePotts.RemoveTo(
        _rgf(:((st, p, ctx, key, mcs, c, rule) -> $dest));
        value! = something(value!, CorePotts.no_remove_value),
        add! = something(add!, CorePotts.no_remove_add), columns = Tuple(names)
    )
end

# The new kind of a transitioning cell: the target of the transition rule that fired
_transition_kind(c::CompiledPottsSystem) = _transition_fn(r -> nothing, c, :kind)
# The state rules of the transition rule that fired, for cell `c` (`kind` is the new kind).
# Every value is computed before any is written.
function _transition_rules(c::CompiledPottsSystem, T)
    rn = getfield(c, :gather_names)
    return _transition_fn(c, :rules) do r
        to = _transition_target(getfield(c, :sys), r)
        env = _cell_env(T, :c, rn; kind = :(Int32($to)), mcs = :mcs, key = :key)
        isempty(r.rules) && return nothing
        vals = Any[]
        writes = Any[]
        for (k, (x, v)) in enumerate(r.rules)
            name = info(x).name
            tmp = Symbol(:v, k)
            push!(vals, :($tmp = $(lower(v, env))))
            # bounds: c is a live cell id ≤ capacity (the lifecycle calls it per cell)
            push!(writes, :(@inbounds st.cell.$name[c] = $tmp))
        end
        return Expr(:block, vals..., writes...)
    end
end
# A function of the transition rule `j = rule ÷ M` that fired: per rule, `body(r)` (`what =
# :rules`, a block run for rule `r`) or its target (`what = :kind`)
function _transition_fn(body, c::CompiledPottsSystem, what)
    M = _rule_base(c)
    M == 0 && return what === :kind ? CorePotts.keep_kind : CorePotts.no_transition_rule
    branches = Any[]
    for (j, r) in enumerate(_p(getfield(c, :sys), :transitions))
        if what === :kind
            to = _transition_target(getfield(c, :sys), r)
            push!(branches, :(j == $j && return Int32($to)))
        else
            b = body(r)
            b === nothing || push!(branches, :(j == $j && $b))
        end
    end
    what === :rules && isempty(branches) && return CorePotts.no_transition_rule
    tail = what === :kind ? :(return @inbounds st.cell.kind[c]) : :(return nothing)
    return _rgf(
        :(
            (st, p, ctx, key, mcs, c, rule) -> begin
                j = rule ÷ Int32($M)
                $(branches...)
                $tail
            end
        )
    )
end

# `kind => expr` in `@divide`: the daughter's kind, not a state rule of both cells
function _is_kind_target(x)
    i = info(x)
    return i !== nothing && i.role === :builtin && i.name === :kind
end

# The daughter's kind: the `kind => expr` of the rule that fired (gated as the state rules
# are, by the parent's kind or the cluster root's kind, or by the rule index), evaluated
# for the parent `c` whose kind after any transition is `k`; else `k`.
function _daughter_kind_rule(c::CompiledPottsSystem, T, ruled)
    rn = getfield(c, :gather_names)
    env = _cell_env(T, :c, rn; kind = :k, mcs = :mcs, key = :key)
    tests = Any[]
    for (i, d) in enumerate(getfield(c, :divisions))
        for (x, r) in d.rules
            _is_kind_target(x) || continue
            who = d.domain isa ClusterDomain ? :(CorePotts.cluster_of(st.cell, c)) : :c
            test = if ruled
                _division_fired(i, _rule_base(c))
            else
                _kindtest(:(PottsDynamics._cellkind(st, $who)), d.domain.kinds)
            end
            push!(tests, :($test && return $(lower(r, env)) % Int32))
        end
    end
    isempty(tests) && return CorePotts.parent_kind
    args = if ruled
        :((st, p, ctx, key, mcs, c, k, rule))
    else
        :((st, p, ctx, key, mcs, c, k))
    end
    return _rgf(:($args -> $(Expr(:block, tests..., :(return k % Int32)))))
end

# ---------------------------------------------------------------------------------------
# Site conversion passes (R8 `@convert_sites`, D-233): the model's functions of a
# `CorePotts.ConvertPass` (its kernels are CorePotts')

function _convert_pass(c::CompiledPottsSystem, T, v::ConvertSpec)
    return _with_ref_term(() -> _convert_pass_fns(c, T, v), _convert_label(v))
end

# The cell variables of a new slot `d` of kind `k` at their declared defaults (E1), and
# so its previous-value snapshot (`x__pre`) and its tick scratch (`x__tick`) where it has
# them: statements of a function of `st`, `d` and `k` (`@convert_sites`, `@create`)
function _cell_default_inits(c::CompiledPottsSystem, T)
    rn = getfield(c, :gather_names)
    kenv = LowerEnv(T, :cell, Dict{Symbol, Any}(:kind => :k), rn)
    pre = Set{Symbol}(
        n
            for (scope, n) in Iterators.flatten(values(getfield(c, :pre_snapshots)))
            if scope === :cell
    )
    tick = if _tick_scratch(c)
        Set{Symbol}(
            info(x).name for b in getfield(c, :discrete) if b.scope === :cell
                for x in b.slots
        )
    else
        Set{Symbol}()
    end
    inits = Any[]
    for x in _p(getfield(c, :sys), :variables)
        i = info(x)
        i.role === :cell || continue
        val = if get(i.options, :reference, false) === true
            :(Int32($(Int(i.default))))
        elseif i.default isa Real && !_is_symbolic(i.default)
            T(i.default)
        else
            :($T($(lower(i.default, kenv))))
        end
        cols = Symbol[i.name]
        i.name in pre && push!(cols, Symbol(i.name, :__pre))
        i.name in tick && push!(cols, _tick_scratch_name(i.name))
        if length(cols) == 1
            # d ∈ 1:capacity (a free slot)
            push!(inits, :(@inbounds st.cell.$(i.name)[d] = $val))
        else
            v0 = Symbol(:init_, i.name)
            # d ∈ 1:capacity
            push!(inits, :($v0 = $val), (:(@inbounds st.cell.$n[d] = $v0) for n in cols)...)
        end
    end
    return inits
end

function _convert_pass_fns(c::CompiledPottsSystem, T, v::ConvertSpec)
    rn = getfield(c, :gather_names)
    # the entity (a live cell): its `from` and `to` in its own (cell) scope
    cenv = _cell_env(T, :c, rn; mcs = :mcs, key = :key)
    root = v.domain isa ClusterDomain ? :(CorePotts.cluster_of(st.cell, c) == c) : true
    entity = _rgf(
        :(
            (st, p, ctx, key, mcs, c) -> begin
                (
                    $(_kindtest(:(PottsDynamics._cellkind(st, c)), v.domain.kinds)) &&
                        $root
                ) ||
                    return (false, Int32(0), Int32(0))
                return (true, Int32($(lower(v.from, cenv))), Int32($(lower(v.to, cenv))))
            end
        )
    )
    # the decision of a candidate site `i` of `from`, on the state at the start of the pass
    senv = _site_env(T, :i, rn; mcs = :mcs, key = :key)
    senv.bind[:from] = :from
    senv.bind[:to] = :to
    # the draw address is the contract (D-233 ruling 8)
    stream = CorePotts.stream_id("Potts.convert.$(v.name)")
    # `track = (:references,)`: NaN p counted
    nan = _ref_counter(_convert_nan_label(v))
    decide = _rgf(
        :(
            (st, p, ctx, key, mcs, i, from, to) -> begin
                $(v.at === true ? nothing : :($(lower(v.at, senv)) || return false))
                q = $T($(lower(v.p, senv)))
                $(
                    nan === nothing ? nothing :
                        :(isnan(q) && CorePotts.bump!($(nan[1]), $(nan[2])))
                )
                u = CorePotts.uniform($T, CorePotts.draw(key, mcs, i, $stream)[1])
                # A NaN `p` converts nothing: `clamp` keeps NaN, and `u < NaN` is false
                # (D-233 ruling 6). Do not rewrite this test as `!(u >= q)`, which would
                # convert every candidate of a NaN `p`.
                return u < clamp(q, zero($T), one($T))
            end
        )
    )
    # a slot the pass allocates for kind `k`: every cell variable at its declared default
    # for that kind (E1; nothing is copied from the slot's dead predecessor)
    inits = _cell_default_inits(c, T)
    init! = _rgf(
        :(
            (st, p, ctx, key, mcs, d, k) -> begin
                $(inits...)
                return nothing
            end
        )
    )
    # `transfer(x, from => to; per_site)`: once per entity `r` with `n` conversions
    transfer! = nothing
    if !isempty(v.transfers)
        tenv = _cell_env(T, :r, rn; mcs = :mcs, key = :key)
        tenv.bind[:from] = :from
        tenv.bind[:to] = :to
        body = Any[]
        for (j, t) in enumerate(v.transfers)
            a = Symbol(:a_, j)
            x = info(t.var).name
            push!(
                body, :($a = $T($(lower(t.per_site, tenv))) * $T(n)),
                :(CorePotts.atomic_add!(st.cell.$x, $(lower(t.from, tenv)), -$a)),
                :(CorePotts.atomic_add!(st.cell.$x, $(lower(t.to, tenv)), $a))
            )
        end
        transfer! = _rgf(
            :(
                (st, p, ctx, key, mcs, r, from, to, n) -> begin
                    $(body...)
                    return nothing
                end
            )
        )
    end
    # the compound writes, once per conversion: exact sums over the pass (CorePotts
    # runs `writes!` in an exponent and a fixed-point pass), so they do not depend on the
    # order
    writes! = nothing
    wcols = ()
    if !isempty(v.writes)
        wenv = _site_env(T, :i, rn; mcs = :mcs, key = :key)
        wenv.bind[:from] = :from
        wenv.bind[:to] = :to
        wenv.bind[:created] = :created
        vals = Any[]
        adds = Any[]
        cols = Tuple{Symbol, Symbol}[]
        for (j, (lhs, d)) in enumerate(v.writes)
            w = Symbol(:w_, j)
            push!(vals, :($w = $T($(lower(d, wenv)))))
            i = info(lhs)
            if i !== nothing
                push!(adds, :(CorePotts.cv_write!(acc, Val($j), st.model.$(i.name), 1, $w)))
                push!(cols, (:model, i.name))
            else
                x = info(arguments(lhs)[1]).name
                push!(
                    adds,
                    :(
                        CorePotts.cv_write!(
                            acc, Val($j), st.cell.$x, $(lower(arguments(lhs)[2], wenv)), $w
                        )
                    )
                )
                push!(cols, (:cell, x))
            end
        end
        wcols = Tuple(cols)
        writes! = _rgf(
            :(
                (st, p, ctx, key, mcs, i, from, to, created, acc) -> begin
                    $(vals...)
                    $(adds...)
                    return nothing
                end
            )
        )
    end
    links = Tuple(CorePotts.adjacency_name(r.name) for r in getfield(c, :relationships))
    return CorePotts.ConvertPass(
        entity, decide; init!, transfer!, writes!, owner_changed = _ownership_hook(c, T),
        release = _release(c), fresh = v.fresh, links, wcols, name = v.name
    )
end

# The ownership hook (R8, D-075 clarify): at every site whose owner changes outside a copy
# (the lifecycle, a `@convert_sites` pass), each site variable declared
# `clear_on_ownership_change` resets to its default (as a copy's commit resets it);
# `nothing` for a model without such variables. `@on_copy` updates never run there. the
# value a `clear_on_ownership_change` site variable resets to: its numeric default, else 0
# (a `Num` is a `Real`: a symbolic default is no number here)
_reset_value(T, d) = (d isa Real && !_is_symbolic(d)) ? T(d) : zero(T)

function _ownership_hook(c::CompiledPottsSystem, T)
    resets = Any[]
    for x in _p(getfield(c, :sys), :variables)
        i = info(x)
        (
            i.role in (:site, :field) &&
                get(i.options, :clear_on_ownership_change, false) === true
        ) || continue
        v = _reset_value(T, i.default)
        # i ∈ 1:nsites (the launch range)
        push!(resets, :(@inbounds st.site.$(i.name)[i] = $v))
    end
    isempty(resets) && return nothing
    return _rgf(
        :(
            (st, i) -> begin
                $(resets...)
                return nothing
            end
        )
    )
end

# Reference diagnostics (E4/E5, `track = (:references,)`): the terms whose dereferences of
# dead referents are counted, each one slot of `st.model[REF_COUNTS]`, and the slot of
# `sibling` scans that found several members
function _term_label(c::CompiledPottsSystem, kinds)
    return if isempty(kinds)
        "@energy cells"
    else
        "@energy \
            cells($(join((_p(getfield(c, :sys), :kinds)[k + 1] for k in kinds), ", ")))"
    end
end
function _update_label(u)
    l = _unwrap(u.eq.lhs)
    i = info(l)
    i === nothing && iscall(l) &&
        (operation(l) === value_at && length(arguments(l)) == 2) &&
        (i = info(arguments(l)[1]))     # `x[new]` on copy
    return "update of `$(i === nothing ? l : i.name)`"
end
function _ref_count_labels(c::CompiledPottsSystem)
    labels = String[
        _term_label(c, ks)
            for (ks, _) in _sorted(_group_terms(getfield(c, :cell_terms)))
    ]
    append!(
        labels,
        ("@drive", "@constraint", "@sweep temperature", _lifecycle_label(getfield(c, :sys)))
    )
    for (_, us) in _sorted(getfield(c, :updates)), u in us
        push!(labels, _update_label(u))
    end
    push!(labels, _SIBLING_LABEL)
    # `@convert_sites` passes (D-233 ruling 6): their dereferences of dead referents, and
    # their NaN p
    for v in _p(getfield(c, :sys), :converts)
        push!(labels, _convert_label(v), _convert_nan_label(v))
    end
    return unique!(labels)
end
_convert_label(v::ConvertSpec) = "@convert_sites $(v.name)"
# the label of the lifecycle's code: the sections of its rules ("@divide" without any)
function _lifecycle_label(sys::PottsSystem)
    secs = String[]
    isempty(_p(sys, :removals)) || push!(secs, "@remove")
    isempty(_p(sys, :transitions)) || push!(secs, "@transition")
    isempty(_p(sys, :creates)) || push!(secs, "@create")
    (isempty(secs) || !isempty(_p(sys, :divisions))) && push!(secs, "@divide")
    return join(secs, " or ")
end
function _convert_nan_label(v::ConvertSpec)
    return "@convert_sites $(v.name): p was NaN (it converts nothing)"
end
function _ref_count_slots(c::CompiledPottsSystem)
    return Dict(l => j for (j, l) in enumerate(_ref_count_labels(c)))
end

# The model's `CellRef` columns, in declaration order (R6)
function _ref_columns(c::CompiledPottsSystem)
    return Symbol[info(x).name for x in _p(getfield(c, :sys), :variables) if _is_ref_var(x)]
end

# D-066 item 5 (a): `Lifecycle.release`, the reset of a live cell's references to dead cells
# (at every checked MCS, before the trigger and any id allocation); `nothing` for a model
# without references
function _release(c::CompiledPottsSystem)
    refs = _ref_columns(c)
    isempty(refs) && return nothing
    resets = [
        quote
            # bounds: the release runs over c ∈ 1:capacity (the launch range)
            r = @inbounds st.cell.$n[c]
            (r != 0 && !PottsDynamics._alive_slot(nothing, st.cell.volume, r)) &&
                (@inbounds st.cell.$n[c] = zero(r))
        end
            for n in refs
    ]
    # c ∈ 1:capacity (the launch range)
    return _rgf(
        :(
            (st, c) -> begin
                @inbounds(st.cell.volume[c]) > 0 || return nothing
                $(resets...)
                return nothing
            end
        )
    )
end

# The plane and side of one domain's divisions (the rules `ids` of the model). Rules that
# share one plane and side give that plane: a CorePotts functor or a function of the cell,
# wrapped in `CorePotts.SidedPlane` for `RandomSide()` (the default). Otherwise one function
# branches on the rule that fired, in declaration order: on its kinds, which identify it
# when no two rules of a domain share a kind (the root's kind, for a cluster division), else
# (`ruled`) on the rule index (a `CorePotts.RuledPlane`). A `RandomSide()` rule draws the
# coin of `SidedPlane` (`CorePotts.random_side`).
function _division_normal(c::CompiledPottsSystem, ids, T, ruled)
    divisions = getfield(c, :divisions)[ids]
    isempty(divisions) && return CorePotts.AlongMinorAxis{T}()
    if length(unique(_plane_key, divisions)) == 1
        normal = _division_plane(c, divisions[1].along, T)
        divisions[1].side isa CorePotts.RandomSide || return normal
        return CorePotts.SidedPlane(normal, CorePotts.RandomSide())
    end
    branches = map(ids) do i
        d = getfield(c, :divisions)[i]
        n = _plane_expr(c, d.along, T)
        v = d.side isa CorePotts.RandomSide ?
            :(CorePotts.random_side($n, st, key, mcs, c)) : n
        test = if ruled
            _division_fired(i, _rule_base(c))
        else
            _kindtest(:(PottsDynamics._cellkind(st, c)), d.domain.kinds)
        end
        return test, v
    end
    # the last rule is the fallback (a division event names one of the rules), so every
    # path returns the same tuple type
    body = last(branches)[2]
    for (test, v) in reverse(branches[1:(end - 1)])
        body = Expr(:if, test, v, body)
    end
    ruled || return _rgf(:((st, p, ctx, key, mcs, c) -> $body))
    return CorePotts.RuledPlane(_rgf(:((st, p, ctx, key, mcs, c, rule) -> $body)))
end
# rules of one key divide on the same plane and side
_plane_key(d) = (d.along isa Tuple ? ("tuple", d.along) : typeof(d.along), d.side)
_division_plane(c, ::AlongMinor, T) = CorePotts.AlongMinorAxis{T}()
_division_plane(c, ::AlongMajor, T) = CorePotts.AlongMajorAxis{T}()
_division_plane(c, ::AlongRandom, T) = CorePotts.RandomPlane{T}()
_division_plane(c, along::Tuple, T) =
    _rgf(:((st, p, ctx, key, mcs, c) -> $(_plane_expr(c, along, T))))
# The normal of a plane in a function of `(st, p, ctx, key, mcs, c)`: a CorePotts functor's
# call; or a normal vector: numbers (as written), or cell-scope expressions of the dividing
# cell (the root, for a cluster division) before the division
_plane_expr(c, ::AlongMinor, T) = :(CorePotts.AlongMinorAxis{$T}()(st, p, ctx, key, mcs, c))
_plane_expr(c, ::AlongMajor, T) = :(CorePotts.AlongMajorAxis{$T}()(st, p, ctx, key, mcs, c))
_plane_expr(c, ::AlongRandom, T) = :(CorePotts.RandomPlane{$T}()(st, p, ctx, key, mcs, c))
function _plane_expr(c, along::Tuple, T)
    all(v -> v isa Real && !(v isa Num), along) &&
        return Expr(:tuple, map(v -> T(v), along)...)
    env = _cell_env(T, :c, getfield(c, :gather_names); mcs = :mcs, key = :key)
    return Expr(:tuple, map(v -> :($T($(lower(v, env)))), along)...)
end

# A division state rule's environment: the parent's, with `daughter` (1) bound
_division_env(T, rn) = _cell_env(
    T, :parent, rn; mcs = :mcs, key = :key, extra = (:daughter => :(Int32(1)),)
)
# The two values of a division state rule evaluated for each cell. A rule reading `daughter`
# reads each cell's own state (its trackers, id and draws; `daughter` is 1 for the cell
# that keeps the parent's id, 2 for the new cell). Otherwise a drawing rule (D-150) reads
# the parent, and only its draws are keyed by each cell's id and generation (the new
# cell's generation is already incremented).
function _division_values(r, T, rn)
    vp = lower(r, _division_env(T, rn))
    vd = if _uses_builtin(r, :daughter)
        lower(
            r, _cell_env(
                T, :daughter, rn; mcs = :mcs, key = :key,
                extra = (:daughter => :(Int32(2)),)
            )
        )
    else
        lower(
            r, _cell_env(
                T, :parent, rn; mcs = :mcs, key = :key,
                extra = (:__draw => (:key, :mcs, _cell_entity(:daughter)),)
            )
        )
    end
    return vp, vd
end

# daughter state rules of one domain (the rules `ids` of the model). Each runs for the rule
# that fired: gated by its kinds (the parent's kind for cell divisions, the kind of the
# parent's cluster root `who` for cluster divisions), which identify the rule when no two
# rules of a domain share a kind; else (`ruled`) by the firing rule's index `rule`.
function _division_rules(c::CompiledPottsSystem, ids, T, who, ruled)
    rn = getfield(c, :gather_names)
    rules = Any[]
    for i in ids
        d = getfield(c, :divisions)[i]
        block = Any[]
        for (x, r) in d.rules
            _is_kind_target(x) && continue
            name = info(x).name
            role(x) === :cell ||
                throw(ArgumentError("division rules set cell variables; `$name` \
                    is $(_role_noun(role(x)))"))
            if r isa Halve
                # bounds: parent and daughter are cell ids ≤ capacity
                push!(
                    block, :(@inbounds st.cell.$name[parent] /= 2),
                    :(@inbounds st.cell.$name[daughter] = st.cell.$name[parent])
                )
            elseif _uses_builtin(r, :daughter) || _has_draw(r)
                vp, vd = _division_values(r, T, rn)
                push!(
                    block, :(vp = $vp), :(vd = $vd),
                    :(@inbounds st.cell.$name[parent] = vp),
                    :(@inbounds st.cell.$name[daughter] = vd)
                )
            else
                v = lower(r, _division_env(T, rn))
                push!(
                    block, :(v = $v), :(@inbounds st.cell.$name[parent] = v),
                    :(@inbounds st.cell.$name[daughter] = v)
                )
            end
        end
        test = if ruled
            _division_fired(i, _rule_base(c))
        else
            _kindtest(:(PottsDynamics._cellkind(st, $who)), d.domain.kinds)
        end
        isempty(block) || push!(rules, Expr(:&&, test, Expr(:block, block...)))
    end
    isempty(rules) && return CorePotts.no_divide_rule
    args = if ruled
        :((st, p, ctx, key, mcs, parent, daughter, rule))
    else
        :((st, p, ctx, key, mcs, parent, daughter))
    end
    return _rgf(:($args -> $(Expr(:block, rules..., :(return nothing)))))
end

# ---------------------------------------------------------------------------------------
# Total energy (host, brute force): the self-check of the derived ΔH. A dead cell leaves H
# (D-066 item 4, D-083): cell terms sum over alive cells, cluster terms over roots of
# clusters with an alive member, link terms over links with two alive ends.

# the cell terms of one model, summed per kind group
function _cell_term_groups(c::CompiledPottsSystem)
    groups = Dict{Vector{Int}, Any}()
    for (kinds, E) in getfield(c, :cell_terms)
        groups[kinds] = haskey(groups, kinds) ? groups[kinds] + E : E
    end
    return _sorted(groups)
end

# `live[r]`: cluster root `r` has an alive member (one pass over the slots)
function _live_roots_expr()
    return quote
        live = falses(length(st.cell.kind))
        for m in 1:length(st.cell.kind)
            rm = st.cell.cluster[m]
            (rm > 0 && st.cell.volume[m] > 0) && (live[rm] = true)
        end
    end
end

# (angle, curvature) of the centroids of the alive cells `p – q – n` (an angle term's total)
function _chain_triple_geometry(::Type{T}, cell, l, p, q, n) where {T}
    cp = CorePotts.centroid(T, cell, l, p)
    cq = CorePotts.centroid(T, cell, l, q)
    cn = CorePotts.centroid(T, cell, l, n)
    return (
        CorePotts.pivot_angle(T, l, cp, cq, cn),
        CorePotts.menger_curvature(T, l, cp, cq, cn),
    )
end

function _total_energy_expr(c::CompiledPottsSystem, T)
    # a lag in an energy reads the state's MCS clock (D-399)
    _ENERGY_CLOCK[] || return _with_energy_clock(() -> _total_energy_expr(c, T))
    rn = getfield(c, :gather_names)
    body = Any[:(H = zero($T))]
    for (kinds, E) in _cell_term_groups(c)
        env = _cell_env(T, :c, rn; kind = :k)
        push!(
            body, quote
                # alive cells only: a dead cell leaves H
                for c in 1:length(st.cell.kind)
                    st.cell.volume[c] > 0 || continue
                    k = PottsDynamics._cellkind(st, c)
                    $(_kindtest(:k, kinds)) && (H += $(lower(E, env)))
                end
            end
        )
    end
    cterms = _sorted(_group_terms(getfield(c, :cluster_terms)))
    isempty(cterms) || push!(body, _live_roots_expr())
    for (kinds, E) in cterms
        e = lower(E, _cluster_env(T, :r, rn))
        push!(
            body, quote
                # roots of clusters with an alive member
                for r in 1:length(st.cell.kind)
                    (st.cell.cluster[r] == r && live[r]) || continue
                    $(_kindtest(:(PottsDynamics._cellkind(st, r)), kinds)) && (H += $e)
                end
            end
        )
    end
    for (rel, E) in _sorted(getfield(c, :contact_terms))
        R = rel === :contact ? :(ctx.contact) : :(ctx.$rel)
        e = lower(E, _contact_env(T, :a, :ka, :n, :kn, :w, :i, :j, rn))
        push!(
            body, quote
                for i in 1:length(st.ownership)
                    a = st.ownership[i]
                    ka = PottsDynamics._cellkind(st, a)
                    x = CorePotts.coordinates(ctx.lattice, i)
                    for kk in 1:length($R)
                        ins, y = CorePotts.shift(ctx.lattice, x, $R.offsets[kk])
                        ins || continue
                        j = CorePotts.linear_index(ctx.lattice, y)
                        n = st.ownership[j]
                        n == a && continue
                        w = CorePotts.weight($R, kk)
                        kn = PottsDynamics._cellkind(st, n)
                        H += $e / 2
                    end
                end
            end
        )
    end
    for (r, E) in _edge_energies(c)
        Ecode = lower(E, _edge_env(T, :ea, :eb, :ek, :ed, rn))
        L = _adjacency(r)
        once = _link_once(_ordered_ends(c, r, E))
        push!(
            body, quote
                for ea in 1:length(st.cell.kind), ek in 1:size($L, 1)
                    eb = $L[ek, ea]
                    $once || continue
                    # both ends alive (D-066 item 5)
                    (st.cell.volume[ea] > 0 && st.cell.volume[eb] > 0) || continue
                    ed = CorePotts.centroid_distance($T, st.cell, ctx.lattice, ea, eb)
                    H += $Ecode
                end
            end
        )
    end
    for (r, E) in _angle_energies(c)
        Ecode = lower(E, _angle_env(T, :ap, :aq, :an, :aθ, :aκ, rn))
        L = _adjacency(r)
        push!(
            body, quote
                for aq in 1:length(st.cell.kind)
                    ap, an = $L[1, aq], $L[2, aq]
                    (ap != 0 && an != 0) || continue
                    # every member alive (D-066 item 5)
                    (
                        st.cell.volume[ap] > 0 && st.cell.volume[aq] > 0 &&
                            st.cell.volume[an] > 0
                    ) || continue
                    aθ, aκ = PottsDynamics._chain_triple_geometry(
                        $T, st.cell, ctx.lattice, ap, aq, an
                    )
                    H += $Ecode
                end
            end
        )
    end
    if !isempty(getfield(c, :interface_terms))
        # every touching cell pair once, from σ (not from the live store)
        e = _interface_pair_energy(c, T, rn; after = false, shapes = nothing)
        push!(
            body, quote
                for (ia, ib, ˍg) in CorePotts.interface_pairs($T, st, ctx)
                    ˍka = PottsDynamics._cellkind(st, ia)
                    ˍkb = PottsDynamics._cellkind(st, ib)
                    H += $e
                end
            end
        )
    end
    for E in getfield(c, :site_terms)
        e = lower(E, _site_env(T, :i, rn))
        push!(
            body, :(
                for i in 1:length(st.ownership)
                    H += $e
                end
            )
        )
    end
    push!(body, :(return H))
    _bind_clock!(body)
    return :((st, p, ctx) -> $(Expr(:block, body...)))
end

# The energy that leaves H when slot `o` dies, evaluated in `st` (the state after its
# death): o's cell terms, plus its cluster's terms when that cluster has no alive member
# left. A killing copy's ΔH pays the cell (and cluster) term change to the empty state,
# while H drops the dead cell, so ΔH == H(after) − H(before) + this (D-083; edges carry no
# credit). Host, internal: for the self-check helpers (`PottsDynamics._killing_credit`).
function _vacated_energy_expr(c::CompiledPottsSystem, T)
    # a lag in an energy reads the state's MCS clock (D-399)
    _ENERGY_CLOCK[] || return _with_energy_clock(() -> _vacated_energy_expr(c, T))
    rn = getfield(c, :gather_names)
    body = Any[:(H = zero($T))]
    groups = _cell_term_groups(c)
    refs = _cell_terms_read_refs(c)
    # with references (R6): the dead cell's term reads its referents before the copy (`sr`),
    # as ΔH does
    own = refs ? (:__refst => :sr,) : ()
    for (kinds, E) in groups
        push!(
            body,
            :(
                $(_kindtest(:(PottsDynamics._cellkind(st, c)), kinds)) &&
                    (H += $(lower(E, _cell_env(T, :c, rn; extra = own))))
            )
        )
    end
    if refs
        # every other alive cell m: E_m(its values after; referents before) − E_m(after). ΔH
        # saw no reader of the dead cell, which now reads the medium in H (D-231 item 2)
        terms = Any[]
        for (kinds, E) in groups
            _reads_refs(E) || continue
            before = lower(E, _cell_env(T, :m, rn; kind = :km, extra = (:__refst => :sr,)))
            after = lower(E, _cell_env(T, :m, rn; kind = :km))
            push!(terms, :($(_kindtest(:km, kinds)) && (H += $before - $after)))
        end
        push!(
            body, quote
                for m in 1:length(st.cell.kind)
                    (m == c || st.cell.volume[m] == 0) && continue
                    km = PottsDynamics._cellkind(st, m)
                    $(terms...)
                end
            end
        )
    end
    cterms = _sorted(_group_terms(getfield(c, :cluster_terms)))
    if !isempty(cterms)
        push!(body, :(r = st.cell.cluster[c]), _live_roots_expr())
        for (kinds, E) in cterms
            e = lower(E, _cluster_env(T, :r, rn))
            push!(
                body, :(
                    (
                        r > 0 && !live[r] &&
                            $(_kindtest(:(PottsDynamics._cellkind(st, r)), kinds))
                    ) && (H += $e)
                )
            )
        end
    end
    push!(body, :(return H))
    _bind_clock!(body)
    return if refs
        :((st, sr, p, ctx, c) -> $(Expr(:block, body...)))
    else
        :((st, p, ctx, c) -> $(Expr(:block, body...)))
    end
end

# whether a cell term of the model reads through a reference (R6)
function _cell_terms_read_refs(c::CompiledPottsSystem)
    return any(((_, E),) -> _reads_refs(E), getfield(c, :cell_terms))
end

# `PottsModelInfo.cache` key of the compiled `_vacated_energy_expr`
struct _VacatedEnergy end

"""
    PottsDynamics._killing_credit(prob, u, prop, a)

Self-check credit of copy `prop` from state `u` to state `a`: the energy that leaves
`H` with the cell the copy kills (`prop.old` owned one site), or zero when it kills none, so
that `energy_change(prob, u, prop) == total_energy(prob, a) − total_energy(prob, u) +
credit` for every copy. Internal, host.

With cell terms reading references, ΔH reads every referent before the
copy, so the credit is `E_cell(o, empty state; referents in u)` plus, over every other cell
`c` alive in `a`, `E_c(c's values in a; referents in u) − E_c(a)`: the readers of the dead
cell.
"""
function _killing_credit(prob, u, prop, a)
    o = prop.old
    info = prob.f.sys
    (o == 0 || u.cell.volume[o] != 1) && return zero(info.T)
    f = lock(_OBSERVED_LOCK) do
        get!(
            () -> _rgf(_vacated_energy_expr(info.csys, info.T)), info.cache,
            _VacatedEnergy()
        )
    end
    _cell_terms_read_refs(info.csys) && return f(a, u, prob.p, _host_ctx(prob), o)
    return f(a, prob.p, _host_ctx(prob), o)
end
