# Models and helpers of test/lifecycle_rules_tests.jl: `@transition` and `@retire`

@testsetup module LifecycleRulesSetup
using Potts, Test
using Potts: CorePotts
using Potts.ModelingToolkitBase: System

const _t = Potts.t
Potts.ModelingToolkitBase.@variables lr_m(_t) = 0.0
Potts.ModelingToolkitBase.@parameters lr_r = 0.25
# a clock that gains `lr_r` per MCS
@named lrclock = System([Potts.D(lr_m) ~ lr_r], _t)

"""`n` square cells of 5 × 5 sites on a 24 × 24 lattice, cell `c` numbered `c`."""
function lr_blocks(n)
    σ = zeros(Int32, 24, 24)
    for c in 1:n
        i0, j0 = 2 + 6 * ((c - 1) % 3), 2 + 6 * ((c - 1) ÷ 3)
        σ[i0:(i0 + 4), j0:(j0 + 4)] .= c
    end
    return σ
end

# Every model holds its cells still: at this temperature every copy raises the energy, so
# the lifecycle alone changes the state.
@potts_model LRSwitch begin
    @kinds medium A B C
    @variables begin
        x(cell) = 1.0
        y(cell) = 0.0
        z(cell) = 0.0
    end
    @lattice Lattice((24, 24))
    @energy begin
        cells => 20.0 * (volume - 25.0)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    # the values are computed before any is written: `y` reads the old `x`
    @transition cells(A) => B when = (mcs == 2) && (id == 1), y => x + 1.0, x => 5.0
    # `kind` in a value is the new kind
    @transition cells(A) => C when = mcs == 2, z => kind
    @transition cells(B, C) => A Every(2) when = mcs >= 5
    @sweep Metropolis(; temperature = 1.0e-9)
end

@potts_model LRRetire begin
    @kinds medium A B
    @variables x(cell) = 1.0
    @lattice Lattice((24, 24))
    @energy begin
        cells => 20.0 * (volume - 25.0)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    # a retirement wins over the transition and the division of the same cell
    @retire cells(A) when = (mcs == 3) && (id == 2)
    @retire cells(B) when = mcs == 1, sites => medium
    @transition cells(A) => B when = (mcs == 3) && (id <= 2), x => 4.0
    @divide cells(A) when = (mcs == 3) && (id == 2), along = (1.0, 0.0)
    @sweep Metropolis(; temperature = 1.0e-9)
end

@potts_model LRBoth begin
    @kinds medium A B
    @variables begin
        x(cell) = 1.0
        w(cell) = 0.0
    end
    @lattice Lattice((24, 24))
    @energy begin
        cells => 20.0 * (volume - 25.0)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @transition cells(A) => B when = mcs == 2, x => 7.0
    @divide cells(A) when = (mcs == 2) && (id == 1), along = (1.0, 0.0), w => 3.0
    @sweep Metropolis(; temperature = 1.0e-9)
end

@potts_model LRDormant begin
    @kinds medium A B
    @components cells(A) ck = lrclock
    @lattice Lattice((24, 24))
    @energy begin
        cells => 20.0 * (volume - 25.0)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @transition cells(A) => B when = (mcs == 2) && (id <= 2)
    @transition cells(B) => A when = (mcs == 5) && (id == 1)
    # on return, a state rule replaces the stored value
    @transition cells(B) => A when = (mcs == 5) && (id == 2), ck.lr_m => 0.0
    @sweep Metropolis(; temperature = 1.0e-9)
end

"""The solution of `prob` by `alg`, saved at every MCS."""
lr_solve(prob, alg) = solve(prob, alg; saveat = 1)

"""The lifecycle counts of solution `sol`."""
lr_counts(sol) = (
    sol.stats.lifecycle.divisions, sol.stats.lifecycle.removals,
    sol.stats.lifecycle.transitions,
)

"""Every CPU lifecycle form: the pipeline (a model in its slice), the staged planner and
the fused planner. Calls `f(label, solve)` with `solve(prob, alg)`."""
function lr_each_form(f)
    f("default", lr_solve)
    on = CorePotts._PIPELINE_ON[]
    CorePotts._FORCE_FUSED_LIFECYCLE[] = true
    CorePotts._PIPELINE_ON[] = false
    try
        for (label, form) in (
                "fused" => CorePotts._FORM_FUSED, "staged" => CorePotts._FORM_STAGED,
            )
            f(
                label, (prob, alg) -> begin
                    integ = init(prob, alg; saveat = 1)
                    integ.lcache.device.form[] = form
                    solve!(integ)
                end
            )
        end
    finally
        CorePotts._FORCE_FUSED_LIFECYCLE[] = false
        CorePotts._PIPELINE_ON[] = on
    end
    return nothing
end

"""The error that `f()` throws, or `nothing`."""
function lr_error(f)
    try
        f()
    catch e
        return e
    end
    return nothing
end
"""Whether `f()` throws a `T` whose message holds `token`."""
function lr_throws(f, T, token)
    e = lr_error(f)
    return e isa T && occursin(token, sprint(showerror, e))
end

export lr_blocks, lr_solve, lr_counts, lr_each_form, lr_error, lr_throws
export LRSwitch, LRRetire, LRBoth, LRDormant

end
