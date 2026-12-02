# `Analysis.welch_test` and `Analysis.welch_test_table` (D-372): the Welch two-sample z of
# per-seed values. Oracles: hand-computed means, sample sds, standard errors and z; the
# `se == 0` branches; the strict `beyond` at the critical value; a Monte Carlo of the
# default critical value under equal laws (positive control) and a shifted law (negative
# control); typed refusals (D-292).

@testsetup module AnalysisCompareSetup
include(joinpath(@__DIR__, "shared", "common.jl"))
using StableRNGs: StableRNG
const CMP_AN = PottsModels.Analysis
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "welch_test: hand-computed statistics and the se == 0 branches" setup = [
    AnalysisCompareSetup,
] tags = [:pottsmodels, :core] begin
    @testset "welch_test: hand-computed statistics and the se == 0 branches" begin
        # ref: mean 2, sd 1; alt: mean 4, sd 2; se = √(1/3 + 4/3) = √(5/3)
        r = CMP_AN.welch_test([1.0, 2.0, 3.0], [2.0, 4.0, 6.0])
        @test keys(r) == (
            :n_ref, :n_alt, :mean_ref, :mean_alt, :sd_ref, :sd_alt, :diff, :se, :z,
            :beyond,
        )
        @test (r.n_ref, r.n_alt) === (3, 3)
        @test (r.mean_ref, r.mean_alt, r.sd_ref, r.sd_alt, r.diff) ==
            (2.0, 4.0, 1.0, 2.0, 2.0)
        @test r.se ≈ sqrt(5 / 3) rtol = 1.0e-15
        @test r.z ≈ 2 / sqrt(5 / 3) rtol = 1.0e-15
        @test r.beyond === false
        # unequal sizes, integer input: ref 1:4 (mean 2.5, var 5/3), alt [10, 12] (mean 11,
        # var 2)
        r = CMP_AN.welch_test(1:4, [10, 12])
        @test r.n_ref == 4 && r.n_alt == 2 && r.mean_ref === 2.5 && r.mean_alt === 11.0
        @test r.se ≈ sqrt((5 / 3) / 4 + 2 / 2) rtol = 1.0e-15
        @test r.z ≈ 8.5 / sqrt((5 / 3) / 4 + 2 / 2) rtol = 1.0e-15
        # the sign: alt below ref gives z < 0
        @test CMP_AN.welch_test([2.0, 4.0, 6.0], [1.0, 2.0, 3.0]).z ≈ -2 / sqrt(5 / 3)
        # a constant sample has sd exactly 0 (no rounding from the mean)
        @test CMP_AN.welch_test(fill(0.1, 7), [0.0, 1.0]).sd_ref === 0.0
        # se == 0: z = 0 when diff == 0, ±Inf (the sign of diff) otherwise
        r0 = CMP_AN.welch_test([1.0, 1.0], [1.0, 1.0])
        @test r0.se == 0 && r0.z === 0.0 && r0.beyond === false
        rp = CMP_AN.welch_test([1.0, 1.0], [2.0, 2.0])
        @test rp.z === Inf && rp.beyond === true
        rm = CMP_AN.welch_test([1.0, 1.0], [0.0, 0.0])
        @test rm.z === -Inf && rm.beyond === true
    end
end

@testitem "welch_test: beyond is strict at the critical value" setup = [
    AnalysisCompareSetup,
] tags = [:pottsmodels, :core] begin
    @testset "welch_test: beyond is strict at the critical value" begin
        ref, alt = [1.0, 2.0, 3.0], [2.0, 4.0, 6.0]
        z = CMP_AN.welch_test(ref, alt).z
        @test CMP_AN.welch_test(ref, alt; z).beyond === false
        @test CMP_AN.welch_test(ref, alt; z = prevfloat(z)).beyond === true
        # |z|: a negative statistic is compared by its magnitude
        @test CMP_AN.welch_test(alt, ref; z = prevfloat(z)).beyond === true
        # the keyword changes only `beyond`
        a, b = CMP_AN.welch_test(ref, alt; z = 1), CMP_AN.welch_test(ref, alt; z = 100)
        @test a.beyond && !b.beyond
        @test all(a[k] == b[k] for k in keys(a) if k !== :beyond)
    end
end

@testitem "welch_test: false alarms and power of the default critical value" setup = [
    AnalysisCompareSetup,
] tags = [:pottsmodels, :core] begin
    @testset "welch_test: false alarms and power of the default critical value" begin
        # 2000 comparisons of 100 N(0, 1) draws per arm. Equal laws: P(|z| > 4.42) ≈ 1e-5
        # per comparison, so 3 or more alarms has probability below 1e-6. Shift 1.2 sd: z is
        # about N(8.5, 1), so a miss has probability about 2.4e-5 per comparison and more
        # than 5 misses below 1e-12.
        rng = StableRNG(372_001)
        alarms = misses = 0
        for _ in 1:2000
            x, y, s = randn(rng, 100), randn(rng, 100), randn(rng, 100) .+ 1.2
            alarms += CMP_AN.welch_test(x, y).beyond
            misses += !CMP_AN.welch_test(x, s).beyond
        end
        @test alarms <= 2
        @test misses <= 5
    end
end

@testitem "welch_test_table: one row per metric, sorted" setup = [
    AnalysisCompareSetup,
] tags = [:pottsmodels, :core] begin
    @testset "welch_test_table: one row per metric, sorted" begin
        ref = Dict("b" => [1.0, 2.0, 3.0], "a" => [0.0, 1.0], "c" => [5.0, 5.0])
        alt = Dict("c" => [5.0, 5.0], "a" => [0.5, 1.5, 2.5], "b" => [2.0, 4.0, 6.0])
        rows = CMP_AN.welch_test_table(ref, alt; z = 1.0)
        @test [r.metric for r in rows] == ["a", "b", "c"]
        for r in rows
            want = CMP_AN.welch_test(ref[r.metric], alt[r.metric]; z = 1.0)
            @test r == merge((; metric = r.metric), want)
        end
        # the default critical value is welch_test's
        x, y = [1.0, 2.0], [1.0, 3.0]
        @test only(CMP_AN.welch_test_table(Dict("x" => x), Dict("x" => y))) ==
            merge((; metric = "x"), CMP_AN.welch_test(x, y))
    end
end

@testitem "welch_test and welch_test_table refuse bad input" setup = [
    AnalysisCompareSetup,
] tags = [:pottsmodels, :core] begin
    @testset "welch_test and welch_test_table refuse bad input" begin
        msg(f) = try
            f()
            ""
        catch e
            e isa ArgumentError ? e.msg : "not an ArgumentError: $(typeof(e))"
        end
        @test occursin("at least 2", msg(() -> CMP_AN.welch_test([1.0], [1.0, 2.0])))
        @test occursin("at least 2", msg(() -> CMP_AN.welch_test([1.0, 2.0], Float64[])))
        @test occursin("non-finite", msg(() -> CMP_AN.welch_test([1.0, NaN], [1.0, 2.0])))
        @test occursin("non-finite", msg(() -> CMP_AN.welch_test([1.0, 2.0], [Inf, 2.0])))
        @test occursin(
            "different metrics",
            msg(
                () -> CMP_AN.welch_test_table(
                    Dict("a" => [1.0, 2.0]), Dict("b" => [1.0, 2.0])
                )
            )
        )
        # a metric's own refusal passes through the table
        @test occursin(
            "at least 2",
            msg(() -> CMP_AN.welch_test_table(Dict("a" => [1.0]), Dict("a" => [1.0, 2.0])))
        )
    end
end
