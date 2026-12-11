# The lifecycle tracker oracle (#213; frozen acceptance tests of the tracker work, #214 and
# #215, D-392): after each lifecycle stage, every tracker equals a recount from σ and the
# cell columns. The models refuse every copy (a null sweep), so only the lifecycle moves σ.
#
# Trackers: volume, moments, the contact counts, the surface, both Euler columns, both
# pieces columns, the cluster totals (and root labels), the declared site sums and minima
# (CorePotts: the DSL declares neither). Events: division and cluster division with
# re-rooting; removal to the medium; retirement into a cell with a chain, a cycle and the
# held second round; kind-masked transitions; `@create`; `@convert` into an existing
# target, into a fresh slot and with a deferred slot. Square, hexagonal and 3D lattices;
# `SequentialCPM` and `CheckerboardCPM`. This file runs on one thread (the Potts group);
# lifecycle_oracle_threads_tests.jl on four, and lifecycle_oracle_device_tests.jl on a
# device. The recount (lifecycle_oracle_testsetup.jl) is independent of the tracker code.
#
# Known failures on `main` are `@test_broken` (`known_broken`). Pending items: the per-pair
# contact store under the lifecycle (#215 lifts its refusal) and the refusal of tracker
# reads in `@transition` (ruling Q2).

@testitem "lifecycle oracle: the recount detects a wrong tracker" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using Potts
    # Negative controls of the oracle itself: a state after a division round holds the
    # oracle, and each tracker column off at one live cell (a flag flipped, a number off
    # by one; the cluster columns at the cell's root) fails it. The declared fixture in
    # Float32, whose minima are exact (`known_broken`).
    cols = Dict(
        :volume => (:volume,), :moments => (:m1, :m2, :anchor), :surface => (:surface,),
        :euler => (:euler,), :euler_full => (:euler_full,),
        :pieces => (:pieces, :largest_piece),
        :pieces_full => (:pieces_full, :largest_piece_full),
        :clusters => (:cluster_volume, :cluster_surface), :sums => (:vsum,),
        :mins => (:vmin, :vstale),
    )
    function off!(cell, col, c)
        x = cell[col]
        if eltype(x) === Bool
            x[c] = !x[c]
        elseif col in (:cluster_volume, :cluster_surface)
            x[cell.cluster[c]] += one(eltype(x))
        elseif ndims(x) == 1
            x[c] += one(eltype(x))
        else
            x[1, c] += one(eltype(x))
        end
        return cell
    end
    for (name, T) in ((:life, Float64), (:cluster, Float64), (:declared, Float32))
        fx = fixture(name, LATTICES[1]; T)
        integ = init(fx.prob, SequentialCPM(); save_start = false, save_end = false)
        for _ in 1:3
            step!(integ)
        end
        u = current_state(integ)
        g = geo(fx.prob.lattice)
        cc = contact_columns(fx.prob)
        @test all(k -> oracle(u, g, cc; fx.oracle...)[k] === true, fx.trackers)
        c = findfirst(>(0), u.cell.volume)
        names = merge(cols, Dict(:contacts => map(x -> x.name, cc)))
        @testset "$name: $k ($col)" for k in fx.trackers, col in names[k]
            w = (; u.ownership, cell = off!(map(copy, u.cell), col, c), u.site)
            @test oracle(w, g, cc; fx.oracle...)[k] === false
        end
    end
end

@testitem "lifecycle oracle: division, removal and kind-masked transitions" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using Potts
    @testset "$(lat[1]), $(nameof(typeof(alg)))" for lat in LATTICES,
            alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

        check_oracle(:life, lat, alg; broken = known_broken(:life, Float64))
    end
end

@testitem "lifecycle oracle: retirement into a cell (chains, cycles, held round)" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using Potts
    @testset "$(lat[1]), $(nameof(typeof(alg)))" for lat in LATTICES,
            alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

        check_oracle(:retire, lat, alg; broken = known_broken(:retire, Float64))
    end
end

@testitem "lifecycle oracle: cluster division and re-rooting" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using Potts
    @testset "$(lat[1]), $(nameof(typeof(alg)))" for lat in LATTICES,
            alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

        check_oracle(:cluster, lat, alg; broken = known_broken(:cluster, Float64))
    end
end

@testitem "lifecycle oracle: @convert into existing, fresh and deferred targets" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using Potts
    @testset "$(lat[1]), $(nameof(typeof(alg)))" for lat in LATTICES,
            alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

        check_oracle(:convert, lat, alg; broken = known_broken(:convert, Float64))
    end
end

@testitem "lifecycle oracle: @create" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using Potts
    @testset "$(lat[1]), $(nameof(typeof(alg)))" for lat in LATTICES,
            alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

        check_oracle(:create, lat, alg; broken = known_broken(:create, Float64))
    end
end

@testitem "lifecycle oracle: declared site sums and minima (CorePotts)" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using Potts
    @testset "$(lat[1]), $(nameof(typeof(alg))), $T" for lat in LATTICES,
            alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1))),
            T in (Float64, Float32)

        check_oracle(:declared, lat, alg; T, broken = known_broken(:declared, T))
    end
end

@testitem "lifecycle oracle: the per-pair contact store (pending #215)" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using Potts
    # The store (D-383) is refused under the lifecycle today ("not rebuilt"), so the
    # oracle returns false. Once #215 lifts the refusal it runs division, removal and a
    # kind change and compares the store rows with the rows of σ as sets (`same_store`),
    # with every other tracker; then turn `@test_broken` into `@test`.
    @testset "$(nameof(typeof(geometry))), $(nameof(typeof(alg)))" for geometry in (
                Square(), Hexagonal(),
            ),
            alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

        @test_broken pair_store_oracle(alg; geometry)
    end
end

@testitem "lifecycle oracle: a @transition that reads a tracker aggregate is refused \
    (pending, ruling Q2)" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using Potts
    # Ruling Q2 (2026-12-10): `@transition` rules may not read tracker aggregates; the
    # compiler refuses them. Neither the refusal nor a DSL read of an interface tracker
    # exists yet (`transition_tracker_read_refused`).
    @test_broken transition_tracker_read_refused()
end
