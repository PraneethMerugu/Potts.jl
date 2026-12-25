# A read multiplied by a population fold, a lag or an integral is still seen by the checks
# (#297). The checks look at a term without those subterms; replacing one by 0 dropped
# every read it multiplies, so `volume[owner] * mean(volume for c in cells)` compiled in a
# contact term with a ΔH that misses the change of `volume[owner]` at the cell's other
# contacts. The models are D-399's (`LagEnergySetup`) and the chains of D-398
# (`LinkExactSetup`).

@testsetup module PopulationReadsSetup
using PottsDynamics, Test
using PottsDynamics: Symbolics
const FOLD = :(mean(volume for c in cells))
# a product whose other factor is a fold, a difference of folds, a lag, both, and their
# difference (the checks replace folds and lags in two passes: the symbols of the two
# passes must differ, or the difference is 0)
const FACTORS = (
    FOLD, :($FOLD - mean(surface for c in cells)), :(lag(u[owner], 1)),
    :($FOLD * lag(u[owner], 1)), :($FOLD - lag(u[owner], 1)),
)
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "a copy-varying read beside a fold is refused (#297)" setup = [
    LagEnergySetup, PopulationReadsSetup,
] tags = [:potts, :symbolic] begin
    @testset "contact and site terms: $n * $f" for n in (:volume, :surface), f in FACTORS
        @test says(
            lag_refusal(
                quote
                    contacts => 0.1 * $n[owner] * $f * (owner != neighbor_owner)
                end
            ), "`$n` changes with the copy"
        )
        @test says(
            lag_refusal(
                quote
                    sites => 0.1 * $n[owner] * $f
                end
            ), "`$n` changes with the copy"
        )
    end
    # the same reads without the fold: the refusal the fold hid
    @testset "without a fold" begin
        @test says(
            lag_refusal(
                quote
                    contacts => 0.1 * volume[owner] * (owner != neighbor_owner)
                end
            ), "`volume` changes with the copy"
        )
    end
    # a model's own name does not cancel with a symbol that stands for a fold
    @testset "a parameter named as a placeholder" begin
        extra = (:(@parameters __blank₁ = 0.3),)
        for body in (
                quote
                    contacts => 0.1 * volume[owner] * ($FOLD - __blank₁)
                end,
                quote
                    sites => 0.1 * volume[owner] * ($FOLD - __blank₁)
                end,
            )
            @test says(lag_refusal(body; extra), "`volume` changes with the copy")
        end
    end
    # a name the term may not read
    @testset "names" begin
        for (body, n) in (
                quote
                    sites => 0.1 * neighbor_kind * $FOLD
                end => "neighbor_kind",
                quote
                    cells(A) => 0.1 * cluster_volume * $FOLD
                end => "cluster_volume",
            )
            @test says(lag_refusal(body), "`$n` is not available")
        end
    end
    # the folds, lags and static reads that the checks must still accept
    @testset "controls" begin
        for body in (
                quote
                    contacts => 0.1 * u[owner] * $FOLD * (owner != neighbor_owner)
                end,
                quote
                    sites => 0.1 * s * $FOLD * (owner > 0)
                end,
                quote
                    contacts => 0.01 * lag(volume[owner], 1) * $FOLD
                end,
            )
            @test lag_refusal(body) === nothing
        end
    end
end

@testitem "link and angle terms: a read beside a fold is refused (#297)" setup = [
    LinkExactSetup, PopulationReadsSetup,
] tags = [:potts, :symbolic] begin
    @test says(
        refusal(
            quote
                links(chain) => k * euler[a] * $FOLD * distance
            end
        ), "`euler` changes with the copy"
    )
    @test says(
        refusal(
            quote
                angles(chain) => k * euler[pivot] * $FOLD * curvature^2
            end
        ), "euler"
    )
    # `volume` of the term's own cells is exact there (D-398)
    @test refusal(
        quote
            links(chain) => k * volume[a] * $FOLD * distance
        end
    ) === nothing
end

# The accepted products are exact. The fold is a snapshot per MCS (D-041), so ΔH is the
# brute-force difference of the total energy, on states of runs with both algorithms.
@testitem "a read times a fold: exact ΔH in the terms that allow it (#297)" setup = [
    LagEnergySetup, PopulationReadsSetup,
] tags = [:potts, :symbolic] begin
    @testset "$what" for (what, body) in (
            "cells: volume * fold" => quote
                cells(A) => 0.01 * volume * $FOLD + 0.01 * surface * $FOLD
            end,
            "cells: volume * (fold - lag)" => quote
                cells(A) => 0.01 * volume * ($FOLD - lag(u, 1))
            end,
            "contacts and sites: static reads * fold" => quote
                contacts => 0.1 * (u[owner] + u[neighbor_owner]) * $FOLD
                sites => 0.1 * s * $FOLD * (owner > 0)
            end,
        )
        prob = lag_problem(lag_model(body))
        for alg in (SequentialCPM(), CheckerboardCPM())
            _, us = late_states(prob; alg)
            r = selfcheck(prob, copies(prob, us; n = 100))
            @test r.finite && r.worst < 1.0e-8
        end
    end
    # ΔH applies an on-copy write only to the variables the terms read outside their lags:
    # `w`, read only beside a lag, is one of them
    @testset "an on-copy write read beside a lag" begin
        extra = (:(@variables w(site) = 0.0), :(@on_copy w[target] ~ w[target] + 1.0))
        for body in (
                quote
                    sites => 0.1 * w * lag(s, 2) * (owner > 0)
                end,
                quote
                    contacts => 0.1 * w * lag(s, 2) * (owner != neighbor_owner)
                end,
            )
            prob = lag_problem(lag_model(body; extra))
            _, us = late_states(prob)
            @test any(u -> any(>(0), u.site.w), us)
            r = selfcheck(prob, copies(prob, us; n = 100))
            @test r.finite && r.worst < 1.0e-8
        end
    end
    # negative control: with the check bypassed, the refused contact term has a ΔH that
    # the same comparison rejects. The term is written with a cell variable `y` that
    # compiles, and the energies compared are those of `y = volume`
    @testset "negative control" begin
        body = quote
            contacts => 0.1 * y[owner] * $FOLD * (owner != neighbor_owner)
        end
        prob = lag_problem(lag_model(body; extra = (:(@variables y(cell) = 0.0),)))
        _, us = late_states(prob)
        withvolume(u) = (v = deepcopy(u); v.cell.y .= v.cell.volume; v)
        worst = maximum(copies(prob, us; n = 100)) do (u, prop)
            w = withvolume(u)
            a = withvolume(after(prob, w, prop))
            dH = energy_change(prob, w, prop)
            credit = PottsDynamics._killing_credit(prob, w, prop, a)
            abs(dH - (total_energy(prob, a) - total_energy(prob, w) + credit))
        end
        @test worst > 1.0
    end
end

# The value `sol[x]` of an expression has the scope of what it reads outside its folds: a
# cell quantity times a fold is one value per cell
@testitem "an observed product with a fold keeps its scope (#297)" setup = [
    LagEnergySetup, PopulationReadsSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics: B
    using Statistics: mean
    sys = lag_model(:(begin end); extra = (:(@observed m ~ $FOLD),))
    sol, us = late_states(lag_problem(sys))
    for i in (1, lastindex(sol.u))
        vol = Float64.(sol.u[i].cell.volume)
        m = mean(filter(>(0), vol))
        @test sol[sys.m, i] ≈ m
        @test sol[B.volume * sys.m, i] ≈ vol .* m
    end
    # two integrals in a difference do not cancel in the check: one value per cell
    sys2 = lag_model(
        :(begin end); extra = (
            :(@variables q(site) = 2.0), :(@observed i1(cell) ~ integral(s)),
            :(@observed i2(cell) ~ integral(q)),
        )
    )
    sol2, _ = late_states(lag_problem(sys2))
    @test sol2[sys2.i1 - sys2.i2, 3] ≈ sol2[sys2.i1, 3] .- sol2[sys2.i2, 3]
    # a fold and an integral, replaced in two passes, do not cancel either: the site
    # variable they multiply gives the scope
    sys3 = lag_model(
        :(begin end); extra = (:(@observed m ~ $FOLD), :(@observed i1(cell) ~ integral(s)))
    )
    scope(x) = PottsDynamics._observed_scope(
        PottsDynamics._expand_observed(mtkcompile(sys3), x)
    )
    @test scope(sys3.s) === scope(sys3.s * (sys3.m - sys3.i1)) === :site
    @test scope(sys3.m - sys3.i1) === :cell && scope(sys3.m) === :model
end

# A model variable's algebraic equation folds cell quantities; a bare read of a cell
# variable has no value there, with or without a fold beside it
@testitem "algebraic equations: a bare read beside a fold is refused (#297)" setup = [
    LagEnergySetup, PopulationReadsSetup,
] tags = [:potts, :symbolic] begin
    alg(rhs) = lag_refusal(
        :(begin end); extra = (:(@variables q(model) = 0.0), :(@equations q ~ $rhs))
    )
    @test says(alg(:u), "`u` bare")
    @test says(alg(:(u * $FOLD)), "`u` bare")
    # the same for a site variable in a cell variable's equation, beside a fold and an
    # integral (replaced in two passes)
    celleq(rhs) = lag_refusal(
        :(begin end); extra = (:(@variables q(cell) = 0.0), :(@equations q ~ $rhs))
    )
    @test says(celleq(:(s * ($FOLD - integral(s)))), "`s` bare")
    @test celleq(:(u * ($FOLD - integral(s)))) === nothing
    outside(x) = PottsDynamics._bare_vars(PottsDynamics._outside_folds(x))
    sys = lag_model(
        :(begin end); extra = (:(@observed m ~ $FOLD), :(@observed i1(cell) ~ integral(s)))
    )
    x = PottsDynamics._expand_observed(mtkcompile(sys), sys.u * (sys.m - sys.i1))
    @test any(v -> PottsDynamics.info(v).name === :u, outside(x))
    @test alg(:(λ * $FOLD)) === nothing
end
