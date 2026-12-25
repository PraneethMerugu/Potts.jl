# The opt-in vocabulary `using PottsDynamics.Fields`. Checks:
# `using PottsDynamics, PottsDynamics.Fields` leaves no name ambiguous; every exported name
# is the binding of its source (MTKBase, LatticePDE, PottsDynamics); a name it shares with
# LatticePDE, ModelingToolkitBase, SciMLBase or the OrdinaryDiffEq solver packages of this
# environment is the same binding; `using PottsDynamics` alone brings in no `t`, `x`, `y`,
# `z`. Negative control at the base 4ca38af7: `PottsDynamics.Fields` does not exist.

@testsetup module FieldVocabularySetup
using PottsDynamics, Test
using PottsDynamics: CorePotts
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))
using OrdinaryDiffEqTsit5: OrdinaryDiffEqTsit5

using OrdinaryDiffEqRosenbrock: OrdinaryDiffEqRosenbrock

fv_exports() = [n for n in names(PottsDynamics.Fields) if n !== :Fields]

function fv_ambiguous(mods...)
    m = Module()
    foreach(p -> Core.eval(m, Expr(:using, Expr(:., p...))), mods)
    return [
        n for n in fv_exports() if (
                try
                    Core.eval(m, n)
                    false
            catch e
                    e isa UndefVarError
            end
            )
    ]
end
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "using PottsDynamics.Fields" setup = [FieldVocabularySetup] tags = [
    :potts,
    :field_vocabulary,
] begin
    @testset "using PottsDynamics.Fields" begin
        ex = fv_exports()
        @test issetequal(
            ex, [
                :PDESystem, :Differential, Symbol("@variables"), Symbol("@parameters"),
                :Interval, :laplacian, :Δ, :DivKGrad,
                :Advect, :Upwind1, :value_at, :ismember, :masked, :step_index,
                :lattice_domain, :pdesystem, :t, :x, :y, :z,
            ]
        )
        # no ambiguity with PottsDynamics, and with LatticePDE as well
        @test isempty(fv_ambiguous([:PottsDynamics], [:PottsDynamics, :Fields])) ||
            (println(fv_ambiguous([:PottsDynamics], [:PottsDynamics, :Fields])); false)
        @test isempty(
            fv_ambiguous(
                [:PottsDynamics], [:PottsDynamics, :Fields], [:PottsDynamics, :LatticePDE]
            )
        )
        # the bindings of their sources
        MB, LP = PottsDynamics.ModelingToolkitBase, PottsDynamics.LatticePDE
        @test PottsDynamics.Fields.t === PottsDynamics.t &&
            isequal(PottsDynamics.Fields.t, MB.t_nounits)
        @test all(
            n ->
            getfield(PottsDynamics.Fields, n) === getfield(PottsDynamics.FIELD_NAMES, n), (
                :x, :y, :z,
            )
        )
        @test PottsDynamics.Fields.PDESystem === MB.PDESystem &&
            PottsDynamics.Fields.Differential === MB.Differential
        @test all(
            n -> getfield(PottsDynamics.Fields, n) === getfield(LP, n),
            (
                :Interval, :laplacian, :Δ, :DivKGrad, :Advect, :Upwind1, :value_at,
                :ismember, :masked, :step_index, :lattice_domain, :pdesystem,
            )
        )
        # the names clash check: a name another package exports is the same binding.
        # ModelingToolkit and OrdinaryDiffEq are not in this environment; a one-off check
        # with both loaded found no clash and no ambiguity (2026-11-10 and e4-mtk.log)
        for M in (
                LP, MB, PottsDynamics.SciMLBase, OrdinaryDiffEqTsit5,
                OrdinaryDiffEqRosenbrock, PottsDynamics,
            )
            clash = [
                n
                    for n in ex
                    if Base.isexported(M, n) && isdefined(M, n) &&
                    getfield(M, n) !== getfield(PottsDynamics.Fields, n)
            ]
            @test isempty(clash) || (println(M, ": ", clash); false)
        end
        # opt-in: `using PottsDynamics` alone has no `t`, `x`, `y`, `z`
        m = Module()
        Core.eval(m, :(using PottsDynamics))
        @test !any(
            n -> (
                try
                    Core.eval(m, n)
                    true
                catch
                    false
                end
            ), (:t, :x, :y, :z)
        )
    end
end
