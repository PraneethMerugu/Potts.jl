# Units: dimensional analysis of `@potts_model`s whose parameters or variables carry
# `[unit = …]` metadata, on ModelingToolkitBase's DynamicQuantities unit inference.
# PottsDynamics' symbolic operations get their unit rules here; `mtkcompile` calls
# `_check_units`.
module PottsDynamicQuantitiesExt

using DynamicQuantities: DynamicQuantities as DQ
using ModelingToolkitBase: ModelingToolkitBase as MTK, get_unit, VariableUnit,
    ValidationError
using PottsDynamics: PottsDynamics, PottsSystem, Halve, info
using Symbolics: Symbolics
using SymbolicUtils: SymbolicUtils
using TermInterface: TermInterface

const UNITLESS = DQ.Quantity(1.0)
_isunitless(u) = iszero(DQ.dimension(u))
_same(a, b) = DQ.dimension(a) == DQ.dimension(b)

# unit rules for PottsDynamics' symbolic operations
function MTK.get_unit(
        ::Union{typeof(PottsDynamics.history_lag), typeof(PottsDynamics.cell_integral)},
        args
    )
    return get_unit(args[1])
end
function MTK.get_unit(
        ::Union{
            typeof(PottsDynamics.cell_centroid), typeof(PottsDynamics.copy_displacement),
            typeof(PottsDynamics.random_uniform),
        }, args
    )
    return UNITLESS
end                    # lattice units
MTK.get_unit(::typeof(PottsDynamics.gather), args) = _fold_unit(args[1], args[3])
MTK.get_unit(::typeof(PottsDynamics.population), args) = _fold_unit(args[1], args[2])

# a fresh symbol of type `T` whose unit is `u`
function _with_unit(u, ::Type{T}) where {T}
    return SymbolicUtils.setmetadata(
        Symbolics.unwrap(Symbolics.variable(gensym(:pre); T)),
        VariableUnit, u
    )
end

function _fold_unit(n, body)
    op = info(n).options.op
    op in (:count, :any, :all) && return UNITLESS
    u = get_unit(body)
    op in (:prod, :geomean_shifted) && !_isunitless(u) &&
        throw(ValidationError(", `$op` of a quantity with units [$u]."))
    return u
end

function _hasunit(x)
    return SymbolicUtils.getmetadata(Symbolics.unwrap(x), VariableUnit, nothing) !== nothing
end

# A literal zero takes any unit: `ifelse(c, x, 0)`, `max(x, 0)`, `min(0, x)` have x's unit.
_iszeroconst(x) = SymbolicUtils.isconst(x) && iszero(SymbolicUtils.unwrap_const(x))
# The rewrite before MTK's `get_unit` (PottsDynamics' own unit rules for operations that MTK
# owns, so the extension adds no method to MTK's function for MTK's types, which would be
# piracy): `Pre(x)` has x's unit, so it is a fresh symbol with that unit (not `x` itself,
# which would cancel in `x - Pre(x)`); a logic operation (`&`, `|`, `!`, `xor`) takes
# dimensionless operands and is dimensionless, so it is its first operand once each is
# checked.
const _LOGIC_OPS = (&, |, !, xor)
function _zero_free(x)
    x = Symbolics.unwrap(x)
    x isa SymbolicUtils.BasicSymbolic && SymbolicUtils.iscall(x) || return x
    op = SymbolicUtils.operation(x)
    args = map(_zero_free, SymbolicUtils.arguments(x))
    op isa MTK.Pre && return _with_unit(get_unit(args[1]), SymbolicUtils.symtype(x))
    if any(f -> op === f, _LOGIC_OPS)
        for a in args
            u = get_unit(a)
            _isunitless(u) || throw(ValidationError(", in $op, [$u] is not dimensionless."))
        end
        return args[1]
    end
    # keep the condition (it must be unitless)
    if op === ifelse && length(args) == 3
        _iszeroconst(args[3]) && (args = [args[1], args[2], args[2]])
        _iszeroconst(args[2]) && (args = [args[1], args[3], args[3]])
    elseif (op === max || op === min) && length(args) == 2
        _iszeroconst(args[2]) && return args[1]
        _iszeroconst(args[1]) && return args[2]
    elseif op in (<, <=, >, >=, ==, !=) && length(args) == 2     # `clock >= 0`
        _iszeroconst(args[2]) && (args = [args[1], args[1]])
        _iszeroconst(args[1]) && (args = [args[2], args[2]])
    end
    return TermInterface.maketerm(typeof(x), op, args, TermInterface.metadata(x))
end

function _unit(label, x)
    try
        return get_unit(_zero_free(x))
    catch err
        msg = if err isa ValidationError
            err.message
        elseif err isa DQ.DimensionError
            ": $(err.q1) and $(err.q2) are not dimensionally compatible."
        else
            nothing
        end
        msg === nothing && rethrow()
        throw(PottsDynamics.PottsCompileError("units: in $label$msg"))
    end
end

# a literal zero on the right side takes the unit of the left (`clock => 0.0`)
_literal_zero(x) = (x isa Number && iszero(x)) || _iszeroconst(Symbolics.unwrap(x))

function _require(label, u, want, what)
    _same(u, want) ||
        throw(PottsDynamics.PottsCompileError("units: in $label, $what has units [$u], \
            expected [$want]"))
    return nothing
end

function PottsDynamics._check_units(sys::PottsSystem)
    any(_hasunit, PottsDynamics._p(sys, :parameters)) ||
        any(_hasunit, PottsDynamics._p(sys, :variables)) ||
        return nothing
    # H: every energy term, drive and the temperature share one unit
    terms = Any[
        (PottsDynamics._describe(e), e.expr) for e in PottsDynamics._p(sys, :energies)
    ]
    append!(
        terms, [
            (PottsDynamics._describe(d), d.expr) for d in PottsDynamics._p(sys, :drives)
        ]
    )
    push!(terms, ("@sweep temperature", PottsDynamics._p(sys, :sweep).temperature))
    first_term = nothing
    for (label, x) in terms
        u = _unit(label, x)
        SymbolicUtils._iszero(Symbolics.unwrap(x)) && continue
        if first_term === nothing
            first_term = (label, u)
        else
            _same(u, first_term[2]) || throw(
                PottsDynamics.PottsCompileError(
                    "units: the terms of H disagree: [$(first_term[2])] \
                        in $(first_term[1]), [$u] in $label"
                )
            )
        end
    end
    for u in PottsDynamics._p(sys, :updates)
        label = PottsDynamics._describe(u)
        _literal_zero(u.eq.rhs) ||
            _require(label, _unit(label, u.eq.rhs), _unit(label, u.eq.lhs), "the right \
                side")
    end
    # `D(x) ~ rhs`: the clock is the MCS (`mcs_duration` is a plain number), so a rate has
    # x's units per unit of time in whatever time unit its parameters use: [rhs]/[x] must be
    # dimensionless or a pure inverse time
    for eq in PottsDynamics._p(sys, :equations)
        label = PottsDynamics._describe(eq)
        r = _unit(label, eq.rhs)
        _literal_zero(eq.rhs) && continue
        x = SymbolicUtils.arguments(Symbolics.unwrap(eq.lhs))[1]
        q = DQ.dimension(r / _unit(label, x))
        pertime = q.time == -1 &&
            all(f -> f === :time || iszero(getfield(q, f)), fieldnames(typeof(q)))
        (iszero(q) || pertime) ||
            throw(PottsDynamics.PottsCompileError("units: in $label, the rate has units \
                [$r]; expected [$(_unit(label, x))] per unit of time"))
    end
    for c in PottsDynamics._p(sys, :constraints)
        c.kind === :expr &&
            _require(
            PottsDynamics._describe(c), _unit(PottsDynamics._describe(c), c.expr), UNITLESS,
            "the condition"
        )
    end
    for d in PottsDynamics._p(sys, :divisions)
        label = PottsDynamics._describe(d)
        _require(label, _unit(label, d.when), UNITLESS, "the condition")
        for (x, r) in d.rules
            r isa Halve || _literal_zero(r) ||
                _require(label, _unit(label, r), _unit(label, x), "the rule \
                    for $(info(x).name)")
        end
    end
    for o in PottsDynamics._p(sys, :observed)
        _unit(PottsDynamics._describe(o), o.rhs)
    end
    return nothing
end

end
