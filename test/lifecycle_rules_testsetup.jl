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

# a transition value that draws: one uniform number per cell
@potts_model LRDraw begin
    @kinds medium A B
    @variables x(cell) = -1.0
    @lattice Lattice((24, 24))
    @energy begin
        cells => 20.0 * (volume - 25.0)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @transition cells(A) => B when = mcs == 1, x => rand()
    @sweep Metropolis(; temperature = 1.0e-9)
end

# a removal on a cadence: cell 1 meets its condition from MCS 1, and the rule runs at the
# MCS that are multiples of 3; the rule of cadence 1 makes the lifecycle run every MCS
@potts_model LRCadence begin
    @kinds medium A B
    @lattice Lattice((24, 24))
    @energy begin
        cells => 20.0 * (volume - 25.0)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @retire cells(A) Every(3) when = (mcs >= 1) && (id == 1)
    @retire cells(B) when = mcs == 1
    @sweep Metropolis(; temperature = 1.0e-9)
end

# the target as a kind name, resolved when the model compiles
@potts_model LRNamed begin
    @kinds medium A B C
    @lattice Lattice((24, 24))
    @energy begin
        cells => 20.0 * (volume - 25.0)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @transition cells(A) => :C when = mcs == 1
    @sweep Metropolis(; temperature = 1.0e-9)
end

# reads at another cell of the state that only later launches change: the partner's kind
# (which its transition changes), a variable that only its division sets, and its
# generation and serial (its division gives the daughter the next ones)
@potts_model LRPartner begin
    @kinds medium A B
    @variables begin
        partner(cell)::CellRef
        w(cell) = 0.0
        k_seen(cell) = 0.0
        w_seen(cell) = 0.0
        g_seen(cell) = 0.0
        b_seen(cell) = 0.0
    end
    @lattice Lattice((24, 24))
    @energy begin
        cells => 20.0 * (volume - 25.0)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @transition cells(A) => B when = (mcs == 2) && (id <= 2),
        k_seen => kind[partner], w_seen => w[partner], g_seen => generation[partner],
        b_seen => birth[partner]
    @divide cells(A) when = (mcs == 2) && (id <= 2), along = (1.0, 0.0), w => 3.0
    @sweep Metropolis(; temperature = 1.0e-9)
end

# a value that reads the cell's own contact count while its neighbor retires in the same
# MCS (no `surface`, so the default form runs the pipeline)
@potts_model LROwnContacts begin
    @kinds medium A B
    @variables z(cell) = -1.0
    @lattice Lattice((24, 24))
    @energy begin
        cells => 20.0 * (volume - 25.0)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @retire cells(A) when = (mcs == 2) && (id == 2)
    @transition cells(A) => B when = (mcs == 2) && (id == 1),
        z => count(neighbor_kind == medium for _ in contacts)
    @sweep Metropolis(; temperature = 1.0e-9)
end

# pairs of a retiree and a transitioning cell in the same MCS: the transitioning cell reads
# its partner's kind, generation and `birth`
@potts_model LRRacePairs begin
    @kinds medium A B
    @variables begin
        partner(cell)::CellRef
        r(cell) = 0.0
        k_seen(cell) = -1.0
        g_seen(cell) = -1.0
        b_seen(cell) = -1.0
    end
    @lattice Lattice((120, 120))
    @energy begin
        cells => 20.0 * (volume - 25.0)^2
    end
    @retire cells(A) when = (mcs == 2) && (r > 0.5)
    @transition cells(A) => B when = (mcs == 2) && (r < 0.5),
        k_seen => kind[partner], g_seen => generation[partner], b_seen => birth[partner]
    @sweep Metropolis(; temperature = 1.0e-9)
end

"""
The problem of `LRRacePairs` with 144 cells of 5 × 5 sites in 72 pairs `(2j - 1, 2j)`,
partners of each other, and floats of type `T`. In odd pairs the retiree is the lower id,
in even pairs the higher. Returns `(prob, tr)`, `tr` the transitioning cells.
"""
function lr_race_problem(; T = Float64)
    σ = zeros(Int32, 120, 120)
    n = 0
    for bx in 0:11, by in 0:11
        n += 1
        σ[(bx * 10 + 3):(bx * 10 + 7), (by * 10 + 3):(by * 10 + 7)] .= n
    end
    partner = [isodd(c) ? c + 1 : c - 1 for c in 1:n]
    retires = [isodd(cld(c, 2)) == isodd(c) for c in 1:n]
    prob = PottsProblem(
        LRRacePairs(; name = :rp),
        [
            ownership => σ, kind => fill(:A, n), :partner => partner,
            :r => Float64.(retires),
        ], (0, 3); T
    )
    return prob, findall(!, retires)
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

export lr_blocks, lr_solve, lr_counts, lr_each_form
export LRSwitch, LRRetire, LRBoth, LRDormant, LRDraw, LRCadence, LRNamed, LRPartner
export LROwnContacts, LRRacePairs, lr_race_problem

end
