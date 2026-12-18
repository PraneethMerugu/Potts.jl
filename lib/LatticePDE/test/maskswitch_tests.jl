# Review F4 b2 (#3): a moving mask set that switches on over a quiet state. Tsit5 and
# Rodas5P take long steps over a zero state, and a set `(t > 0.3) & (k == 1)` was never
# applied (the masked sites ended at 0.0, the owned run at 2.0). A comparison of `t` with
# parameters and constants is now a continuous callback at its root (`MaskEvent`): the
# switch is exact, and the run equals the owned one. A predicate whose switch has no event
# (here `t > q`, an input) is refused on an OrdinaryDiffEq solver unless `dtmax` or `tstops`
# is given. Negative control at 70400aba: the masked sites end at 0.0 under both solvers;
# the unlocated predicate is not refused.

@testsetup module LP_maskswitch
using Test, LatticePDE
using ModelingToolkitBase: ModelingToolkitBase as MTKB, @parameters, @variables,
    Differential, PDESystem,
    System, mtkcompile, ODEProblem, unknowns, parameters, ShiftIndex,
    Shift, Pre,
    t_nounits as t, D_nounits as D
using Symbolics: Symbolics, Num, Equation, unwrap, simplify, substitute, get_variables
using SymbolicUtils: SymbolicUtils, iscall, operation, arguments, unwrap_const
using DomainSets: Interval
using SciMLBase: SciMLBase
using LatticeFields: LatticeFields, Problems as LFP
include("shared/preamble.jl")
include("shared/discretize.jl")
include("shared/maskswitch.jl")
include("shared/export_all.jl")
end

@testitem "review b2 #3: a mask set switching on over a quiet state under Tsit5 and \
    Rodas5P" setup = [LP_maskswitch] tags = [
    :latticepde, :maskswitch,
] begin
    @testset "review b2 #3: a mask set switching on over a quiet state under Tsit5 and \
        Rodas5P" begin
        for (name, pred) in (
                ("t > 0.3", (t > 0.3) & (mke == 1)), ("t > mt0", (t > mt0) & (mke == 1)),
                ("0.3 < t", (0.3 < t) & (mke == 1)),
            )
            sys = PDESystem(
                [D(mce) ~ mD * laplacian(mce) - 0.5 * mce], [
                    mc(0, x, y) ~ 0.0, mce ~ masked(pred, 2.0),
                ], mdom,
                [t, x, y], [mce, mke], [mD, mt0]; name = :ms
            )
            p = discretize(
                sys, LatticeDiscretization(Grid((8, 8)); T = Float64); inputs = [
                    mke =>
                        MK,
                ]
            )
            o = solve(p, ExplicitEuler(); dt = 1.0e-4, saveat = [0.2, 1.0])
            for alg in (Tsit5(), Rodas5P())
                s = solve(p, alg; abstol = 1.0e-9, reltol = 1.0e-9, saveat = [0.2, 1.0])
                # (off before the switch)
                @test unique(s.u[end][vec(MK .== 1)]) == [2.0] && all(iszero, s(0.2))
                e = maximum(abs, s.u[end] .- o.u[end])
                @test e < 1.0e-3 ||
                    (
                    println("b2 #3 ", name, " ", nameof(typeof(alg)), " vs owned ", e);
                    false
                )
            end
        end
        # a switch the solver cannot locate (`t` against an input): refused, unless the step
        # is bounded
        sys = PDESystem(
            [D(mce) ~ mD * laplacian(mce) - 0.5 * mce], [
                mc(0, x, y) ~ 0.0, mce ~ masked(t > mqe, 2.0),
            ], mdom,
            [t, x, y], [mce, mqe], [mD]; name = :mu
        )
        p = discretize(
            sys, LatticeDiscretization(Grid((8, 8)); T = Float64); inputs = [
                mqe =>
                    fill(0.3, 8, 8),
            ]
        )
        @test_throws ArgumentError solve(p, Tsit5())
        o = solve(p, ExplicitEuler(); dt = 1.0e-3)
        # (the owned run applies it)
        @test unique(o.u[end]) == [2.0]
        s = solve(p, Tsit5(); dtmax = 0.01)
        @test unique(s.u[end]) == [2.0]
        @test unique(solve(p, Tsit5(); tstops = [0.3, 0.31]).u[end]) == [2.0]
    end
end

# The host mask launch clamps the sites it marks (`_mask_fuse`, as on a device; #323 Rank
# 3): at each window's start the masked field takes its value where the moved mask holds,
# with the same values as the mask launch followed by the separate clamp, for linear and
# Cartesian launches, and after `rebind!` changes the value. Negative control: the same
# launches with no clamp at all differ.
@testitem "a host mask launch clamps its sites: linear, Cartesian, rebind!" setup = [
    LP_maskswitch,
] tags = [:latticepde, :maskswitch] begin
    @testset "a host mask launch clamps its sites: linear, Cartesian, rebind!" begin
        sys = PDESystem(
            [D(mce) ~ mD * laplacian(mce) - 0.5 * mce],
            [mc(0, x, y) ~ 0.0, mce ~ masked(mke == 1, mt0)], mdom,
            [t, x, y], [mce, mke], [mD, mt0]; name = :hm
        )
        fp = LFP.field_problem(
            discretize(
                sys, LatticeDiscretization(Grid((8, 8)); T = Float64);
                inputs = [mke => MK]
            )
        )
        alg = ExplicitEuler(; substeps = 3)
        CO = LatticeFields.Compile.CompileOptions
        # a runtime on a store of its own, its launches indexed by `index`
        function bound(index)
            fs = fieldnames(CO)
            opts = CO(; NamedTuple{fs}(map(f -> getfield(fp.options, f), fs))..., index)
            return LFP.bind_group(
                fp.group, alg, init(fp, alg; dt = 0.05).store, copy(fp.p); n = 3,
                dt = 0.05, c = 0.0, backend = fp.backend, options = opts, V = Float64
            )
        end
        # `rt` with the mask launches unfused and the clamps `clamps` after them
        function unfused(rt, clamps)
            ms = ntuple(
                k -> LFP.BoundStep(
                    rt.backend, rt.program, rt.init, rt.store, rt.p;
                    cur = LFP._cur(rt.store, rt.swaps, k, rt.all_state), c = rt.c
                ), 2
            )
            return LFP.GroupRuntime(
                (
                    f === :masks ? ms : f === :stepclamps ? clamps : getfield(rt, f)
                        for f in fieldnames(typeof(rt))
                )...
            )
        end
        iv = findfirst(==(0.3), fp.p)                  # mt0, the masked value
        for index in (:linear, :cartesian)
            a, b0, c0 = bound(index), bound(index), bound(index)
            b, c = unfused(b0, b0.clamps), unfused(c0, ())
            nd = a.masks[1].launches[1].launch.params[3]
            @test index === :linear ? nd isa Int : nd isa Tuple
            @test isempty(a.stepclamps) && length(b.stepclamps) == 1
            k, u = LFP.fieldid(a.program, "mk"), LFP.fieldid(a.program, "mc")
            field(r) = copy(LFP.array(r.store, u, :cur))
            same, differs = true, false
            for w in 1:6
                if w == 4
                    # a new masked value: the driver writes the shared vector, then rebinds
                    for r in (a, b0, c0)
                        r.p[iv] = 3.5
                        LFP.rebind!(r, r.p)
                    end
                    b, c = unfused(b0, b0.clamps), unfused(c0, ())
                end
                K = Int32[(i + w) % 4 == 0 ? 1 : 0 for i in 1:8, j in 1:8]   # moves
                for r in (a, b, c)
                    copyto!(LFP.array(r.store, k, :cur), K)
                    LFP.advance!(r, (0.05 * (w - 1), w - 1))
                end
                same &= field(a) == field(b) &&
                    all(==(w >= 4 ? 3.5 : 0.3), field(a)[vec(K .== 1)])
                differs |= field(a) != field(c)
            end
            @test same
            @test differs                                   # negative control
        end
    end
end
