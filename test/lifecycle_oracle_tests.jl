# The lifecycle tracker oracle (#213; frozen acceptance tests of the tracker work, #214 and
# #215, D-392): after each lifecycle stage, every tracker equals a recount from σ and the
# cell columns. The models refuse every copy (a null sweep), so only the lifecycle and the
# conversion passes move σ.
#
# Trackers: volume, moments, the contact counts, the surface, both Euler columns, both
# pieces columns, the cluster totals (and root labels), the declared site sums and minima
# (CorePotts: the DSL declares neither), the per-pair contact store. Events: division and
# cluster division with re-rooting; removal to the medium; retirement into a cell with a
# chain, a cycle and the held second round; kind-masked transitions; a division that waits
# for a free slot and walks in a later MCS; `@create`; `@convert_sites`
# into an existing target, into a fresh slot, with a deferred slot, and over cells with a
# chain and a cycle. Square, hexagonal and 3D lattices (the 3D one closed on an axis);
# `SequentialCPM` and `CheckerboardCPM`. This file runs on one thread (the PottsDynamics group);
# lifecycle_oracle_threads_tests.jl on four, and lifecycle_oracle_device_tests.jl on a
# device. The recount (shared/lifecycle_oracle_recount.jl) is independent of the tracker
# code.
#
# Known failures on `main` are `@test_broken` (`known_broken`; none since the #252 fix).
# Pending: the per-pair contact store under the lifecycle and the conversion passes
# (refused until #215).

@testitem "lifecycle oracle: the recount detects a wrong tracker" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using PottsDynamics
    # Negative controls of the oracle itself: a state after the first event rounds holds
    # the oracle, and each tracker column off at one live cell (a flag flipped, a number
    # off by one; the cluster totals at the cell's root) fails it, as does a root label
    # of 0 or a root that is not its own root. Three fixtures on the three lattices; the
    # declared fixture in Float32 (since the #252 fix its Float64 minima are exact too).
    cols = Dict(
        :volume => (:volume,), :moments => (:m1, :m2, :anchor), :surface => (:surface,),
        :euler => (:euler,), :euler_full => (:euler_full,),
        :pieces => (:pieces, :largest_piece),
        :pieces_full => (:pieces_full, :largest_piece_full),
        :clusters => (:cluster_volume, :cluster_surface, :no_root, :root_not_own),
        :sums => (:vsum,), :mins => (:vmin, :vstale),
    )
    function off!(cell, col, c)
        if col === :no_root
            cell.cluster[c] = 0
        elseif col === :root_not_own
            # a root with another live member stops being its own root
            ids = eachindex(cell.cluster)
            member(m, r) = m != r && cell.volume[m] > 0 && cell.cluster[m] == r
            r = findfirst(r -> cell.cluster[r] == r && any(m -> member(m, r), ids), ids)
            m = findfirst(m -> member(m, r), ids)
            cell.cluster[r] = m
        else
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
        end
        return cell
    end
    for (name, lat, T) in (
            (:life, LATTICES[1], Float64), (:cluster, LATTICES[3], Float64),
            (:declared, LATTICES[2], Float32),
        )
        fx = fixture(name, lat; T)
        integ = init(fx.prob, SequentialCPM(); save_start = false, save_end = false)
        for _ in 1:3
            step!(integ)
        end
        u = current_state(integ)
        g = geo(fx.prob.lattice)
        @test all(k -> oracle(u, g; fx.oracle...)[k] === true, fx.trackers)
        c = findfirst(>(0), u.cell.volume)
        ccols = get(fx.oracle, :contact_names, nothing)
        ccols === nothing && (ccols = dsl_contact_columns(u.cell))
        names = merge(cols, Dict(:contacts => ccols))
        @testset "$name, $(lat[1]): $k ($col)" for k in fx.trackers, col in names[k]
            w = (; u.ownership, cell = off!(map(copy, u.cell), col, c), u.site)
            @test oracle(w, g; fx.oracle...)[k] === false
        end
    end
end

@testitem "lifecycle oracle: division, removal and kind-masked transitions" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using PottsDynamics
    @testset "$(lat[1]), $(nameof(typeof(alg)))" for lat in LATTICES,
            alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

        check_oracle(:life, lat, alg; broken = known_broken(:life, Float64))
    end
end

@testitem "lifecycle oracle: a division that waits for a free slot" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using PottsDynamics
    @testset "$(lat[1]), $(nameof(typeof(alg)))" for lat in LATTICES,
            alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

        check_oracle(:deferred, lat, alg; broken = known_broken(:deferred, Float64))
    end
end

@testitem "lifecycle oracle: retirement into a cell (chains, cycles, held round)" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using PottsDynamics
    @testset "$(lat[1]), $(nameof(typeof(alg)))" for lat in LATTICES,
            alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

        check_oracle(:retire, lat, alg; broken = known_broken(:retire, Float64))
    end
end

@testitem "lifecycle oracle: cluster division and re-rooting" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using PottsDynamics
    @testset "$(lat[1]), $(nameof(typeof(alg)))" for lat in LATTICES,
            alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

        check_oracle(:cluster, lat, alg; broken = known_broken(:cluster, Float64))
    end
end

@testitem "lifecycle oracle: @convert_sites into existing, fresh and deferred targets" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using PottsDynamics
    @testset "$(lat[1]), $(nameof(typeof(alg)))" for lat in LATTICES,
            alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

        check_oracle(:convert, lat, alg; broken = known_broken(:convert, Float64))
    end
end

@testitem "lifecycle oracle: @convert_sites over cells with a chain and a cycle" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using PottsDynamics
    @testset "$(lat[1]), $(nameof(typeof(alg)))" for lat in LATTICES,
            alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

        check_oracle(:chain, lat, alg; broken = known_broken(:chain, Float64))
    end
end

@testitem "lifecycle oracle: @create" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using PottsDynamics
    @testset "$(lat[1]), $(nameof(typeof(alg)))" for lat in LATTICES,
            alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

        check_oracle(:create, lat, alg; broken = known_broken(:create, Float64))
    end
end

@testitem "lifecycle oracle: declared site sums and minima (CorePotts)" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using PottsDynamics
    # Float64 and Float32 site values, and Int64 (`:declared_int`, Float64 problem)
    @testset "$(lat[1]), $(nameof(typeof(alg))), $name, $T" for lat in LATTICES,
            alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1))),
            (name, T) in (
                (:declared, Float64), (:declared, Float32), (:declared_int, Float64),
            )

        check_oracle(name, lat, alg; T, broken = known_broken(name, T))
    end
end

@testitem "lifecycle oracle: the per-pair contact store without the lifecycle" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using PottsDynamics
    # The store (D-383) built at `init`, with no lifecycle rule, equals the store of σ
    # (`same_store`), with every other tracker; and each defect of `store_defects` fails
    # `same_store`.
    @testset "$(lat[1]), $(nameof(typeof(alg)))" for lat in LATTICES,
            alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

        res = store_run(lat, alg)
        @test null_sweep(res, ())
        @test any(!=(0), res.cells[end].pair_cell)
        @test all(s -> s.pairs === true && isempty(failing(s)), res.stages)
        alg isa SequentialCPM || continue
        g = geo(cp_lattice(lat[2]))
        @test same_store(res.cells[end], res.sigma[end], g)
        @testset "$label" for (label, w) in store_defects(res.cells[end], length(g.dims))
            @test !same_store(w, res.sigma[end], g)
        end
    end
end

@testitem "lifecycle oracle: the per-pair store with events (pending #215)" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :lifecycle_oracle] begin
    using PottsDynamics
    # The store is refused under the lifecycle and the conversion passes today ("not
    # rebuilt"): `pair_store_oracle` returns `:refused`, and any other error fails. Once
    # #215 lifts the refusal it runs the fixtures' events with the store and compares the
    # store rows with the rows of σ (`same_store`), with every other tracker; then turn
    # `@test_broken` into `@test`. The DSL refuses `interfaces` off 2D lattices
    # (src/compile.jl `_check_interface_term`): the 3D case is the CorePotts fixture, in
    # Float32 (since the #252 fix its Float64 site minima are exact too).
    L2 = LATTICES[1:2]
    @testset "$name, $(lat[1]), $(nameof(typeof(alg)))" for (name, lats, T) in (
                (:life, L2, Float64), (:create, L2, Float64), (:convert, L2, Float64),
                (:declared, LATTICES, Float32),
            ),
            lat in lats, alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

        r = pair_store_oracle(name, lat, alg; T)
        @test r === true || r === :refused
        @test_broken r === true
    end
end
