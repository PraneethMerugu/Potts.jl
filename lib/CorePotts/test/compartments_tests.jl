# Compartments (D-036).

@testsetup module CP_compartments
using Test, CorePotts, StaticArrays, Statistics, Random
using CorePotts: init_clusters, recompute_cluster_volume, recompute_cluster_surface,
    cluster_surface_change, cluster_volume_delta, cluster_surface_delta,
    commit_cluster_volume!, commit_cluster_surface!, contact_measure, EVENT_DIVIDE_CLUSTER,
    EVENT_NONE, init_moments, with_capacity, EVENT_DIVIDE, EVENT_REMOVE
using SciMLBase: SciMLBase, ReturnCode, remake
using CorePotts: RNGKey, draw, uniform, bounded, stream_id, cell_entity, coordinates,
    linear_index, shift
include("shared/gg_model.jl")
include("shared/geometry.jl")
include("shared/lifecycle.jl")
include("shared/compartments.jl")
include("shared/export_all.jl")
end

@testitem "compartments" setup = [CP_compartments] tags = [:corepotts, :compartments] begin
    @testset "compartments" begin
        @testset "cluster bookkeeping" begin
            lat = Lattice((10, 10))
            σ = zeros(Int32, 10, 10)
            σ[2:4, 2:4] .= 1
            σ[3, 3] = 2
            σ[7:8, 7:8] .= 3
            c = init_clusters(σ, [5, 5, 1, 9], lat; relation = VonNeumann(1))
            # lowest live member; dead slot 4 alone
            @test c.cluster == Int32[1, 1, 3, 4]
            @test c.cluster_volume == Int32[9, 0, 4, 0]
            @test c.cluster_surface ≈ [12.0, 0.0, 8.0, 0.0]     # the nucleus is internal
            @test same_cluster(c, 1, 2) && !same_cluster(c, 1, 3) && !same_cluster(c, 1, 0)
        end

        @testset "cluster deltas equal brute-force energy differences" begin
            lat = Lattice((12, 12))
            r = relation(Moore(1), lat)
            ctx = (; lattice = lat, surface = r)
            rng = Random.Xoshiro(7)
            EC(v, k) = 0.7 * (v - 20.0)^2
            ES(s, k) = 0.3 * (s - 15.0)^2
            worst = 0.0
            for trial in 1:400
                σ = Int32.(rand(rng, 0:5, 12, 12))
                cluster = rand(rng, 1:5, 5)
                cell = init_clusters(σ, cluster, lat; relation = r)
                x = (rand(rng, 1:12), rand(rng, 1:12))
                t = linear_index(lat, x)
                new = Int32(rand(rng, 0:5))
                new == σ[t] && continue
                prop = Proposal(t, t, x, 1, σ[t], new)
                function H(σ)
                    cv = recompute_cluster_volume(σ, cell.cluster)
                    cs = recompute_cluster_surface(σ, cell.cluster, lat, r)
                    return sum(
                        k -> if cell.cluster[k] == k
                            EC(cv[k], k) + ES(cs[k], k)
                        else
                            0.0
                        end, 1:5
                    )
                end
                σ2 = copy(σ)
                σ2[t] = new
                δ = cluster_surface_change(σ, cell, ctx, prop)
                dH = cluster_volume_delta(cell, prop, EC) +
                    cluster_surface_delta(cell, prop, δ, ES)
                worst = max(worst, abs(dH - (H(σ2) - H(σ))))
                commit_cluster_volume!(cell, prop)
                commit_cluster_surface!(cell, prop, δ)
                @test cell.cluster_volume == recompute_cluster_volume(σ2, cell.cluster)
                @test cell.cluster_surface ≈
                    recompute_cluster_surface(σ2, cell.cluster, lat, r)
            end
            @test worst < 1.0e-9
        end

        @testset "compartments stay together; trackers exact \
            ($(nameof(typeof(alg))))" for alg in (
                SequentialCPM(), CheckerboardCPM(),
            )
            σ, kinds, cluster = compartment_cells((48, 48), 8, 4)
            lat = Lattice((48, 48))
            n = length(kinds)
            function run(Jint)
                f, p = compartment_model(; λs = 0.05, Jint)
                st = initial_state(
                    σ, kinds;
                    cell = init_clusters(σ, cluster, lat; relation = Moore(1))
                )
                return solve(
                    PottsProblem(
                        f, st, lat, (0, 150), p; relations = (; surface = Moore(1))
                    ), alg
                ).u[end]
            end
            m = n ÷ 2
            # nuclei's interface shared with their own cytoplasm
            function internal_fraction(u)
                g = contact_graph(u.ownership, lat, relation(VonNeumann(1), lat), n)
                internal = sum(c -> contact_measure(g, c, c - m), (m + 1):n)
                total = sum(
                    c -> contact_measure(g, c, 0) +
                        sum(
                        b -> contact_measure(g, c, b), contact_neighbors(g, c);
                        init = 0
                    ),
                    (m + 1):n
                )
                return internal / total
            end
            u = run(2.0)
            @test u.cell.cluster_volume ==
                recompute_cluster_volume(u.ownership, u.cell.cluster)
            @test u.cell.cluster_surface ≈
                recompute_cluster_surface(u.ownership, u.cell.cluster, lat, Moore(1))
            # internal contacts no better than homotypic ones
            control = run(14.0)
            @info "nucleus interface with its own cytoplasm" alg internal =
                internal_fraction(u) control = internal_fraction(control)
            @test internal_fraction(u) > 0.9
            @test internal_fraction(u) > internal_fraction(control) + 0.1
        end

        @testset "clusters divide as a unit" begin
            lat = Lattice((40, 40))
            σ = zeros(Int32, 40, 40)
            σ[11:30, 15:22] .= 1
            σ[18:23, 17:20] .= 2   # elongated in x
            cluster = Int32[1, 1]
            tr(st, p, ctx, key, mcs, c) = mcs == 0 ? EVENT_DIVIDE_CLUSTER : EVENT_NONE
            function half!(st, p, ctx, key, mcs, parent, daughter)
                st.cell.mass[daughter] = st.cell.mass[parent] /= 2
                return nothing
            end
            cell = merge(
                init_moments(σ, lat, 2), init_clusters(σ, cluster, lat), (;
                    mass = [8.0, 2.0],
                )
            )
            st = with_capacity(initial_state(σ, Int32[1, 2]; cell), 6)
            @test st.cell.cluster == Int32[1, 1, 3, 4, 5, 6]
            f = CPMFunction(
                gg_delta_H; temperature = gg_temperature, constraint = frozen_dynamics,
                lifecycle = Lifecycle(tr; divide! = half!)
            )
            sol = solve(PottsProblem(f, st, lat, (0, 1), gg_params()), SequentialCPM())
            u = sol.u[end]
            @test sol.stats.lifecycle.divisions == 2
            # one plane through the cluster
            @test u.cell.volume[1:4] == Int32[68, 12, 68, 12]
            # daughters form cluster 3
            @test u.cell.cluster[1:4] == Int32[1, 1, 3, 3]
            @test u.cell.cluster_volume[[1, 3]] == Int32[80, 80]
            @test u.cell.mass[1:4] == [4.0, 1.0, 4.0, 1.0]
            function side(c)
                return unique(
                    coordinates(lat, i)[1] > 20.5
                        for i in 1:nsites(lat) if u.ownership[i] == c
                )
            end
            @test length(side(3)) == 1 && side(3) == side(4) != side(1) == side(2)

            # `EVENT_DIVIDE`: compartments divide on their own and daughters stay in the
            # cluster
            f2 = CPMFunction(
                gg_delta_H; temperature = gg_temperature, constraint = frozen_dynamics,
                lifecycle = Lifecycle(
                    (st, p, ctx, key, mcs, c) -> if mcs == 0 && c == 2
                        EVENT_DIVIDE
                    else
                        EVENT_NONE
                    end
                )
            )
            u2 = solve(
                PottsProblem(f2, st, lat, (0, 1), gg_params()),
                SequentialCPM()
            ).u[end]
            @test u2.cell.cluster[1:3] == Int32[1, 1, 1]

            # removing the root re-roots the cluster
            f3 = CPMFunction(
                gg_delta_H; temperature = gg_temperature, constraint = frozen_dynamics,
                lifecycle = Lifecycle(
                    (st, p, ctx, key, mcs, c) -> if mcs == 0 && c == 1
                        EVENT_REMOVE
                    else
                        EVENT_NONE
                    end
                )
            )
            u3 = solve(
                PottsProblem(f3, st, lat, (0, 1), gg_params()),
                SequentialCPM()
            ).u[end]
            @test u3.cell.cluster[1:2] == Int32[1, 2] && u3.cell.cluster_volume[2] == 24
            # a dead root keeps naming its cluster: its id is never handed to a daughter
            σd = zeros(Int32, 40, 40)
            σd[3:8, 3:8] .= 2
            σd[11:30, 15:22] .= 3
            σd[18:23, 17:20] .= 4
            cd = merge(
                init_moments(σd, lat, 4), init_clusters(σd, Int32[1, 2, 3, 4], lat), (;
                    mass = ones(4),
                )
            )
            std = with_capacity(initial_state(σd, Int32[1, 2, 1, 2]; cell = cd), 8)
            # cell 1 (the root of {1, 2}) has died
            std.cell.cluster[1:4] .= Int32[1, 1, 3, 3]
            std.cell.cluster_volume .= recompute_cluster_volume(σd, std.cell.cluster)
            fd = CPMFunction(
                gg_delta_H; temperature = gg_temperature, constraint = frozen_dynamics,
                lifecycle = Lifecycle(
                    (st, p, ctx, key, mcs, c) -> if mcs == 0 && c == 3
                        EVENT_DIVIDE_CLUSTER
                    else
                        EVENT_NONE
                    end
                )
            )
            ud = solve(
                PottsProblem(fd, std, lat, (0, 1), gg_params()),
                SequentialCPM()
            ).u[end]
            # re-rooted at its surviving member
            @test ud.cell.cluster[2] == 2
            @test ud.cell.cluster[3] == ud.cell.cluster[4] == 3
            daughters = findall(c -> c > 4 && ud.cell.volume[c] > 0, 1:8)
            @test length(daughters) == 2 &&
                all(c -> ud.cell.cluster[c] == daughters[1], daughters)
            @test !(ud.cell.cluster[2] in ud.cell.cluster[daughters])

            # a live root stays the root when a lower id is reused (the cluster keeps its
            # kind)
            σr = zeros(Int32, 40, 40)
            σr[11:30, 15:22] .= 2
            σr[18:23, 17:20] .= 3   # slot 1 empty
            cr = merge(init_moments(σr, lat, 3), init_clusters(σr, Int32[1, 2, 2], lat))
            str = with_capacity(initial_state(σr, Int32[1, 1, 2]; cell = cr), 4)
            @test str.cell.cluster[1:3] == Int32[1, 2, 2]
            fr = CPMFunction(
                gg_delta_H; temperature = gg_temperature, constraint = frozen_dynamics,
                lifecycle = Lifecycle(
                    (st, p, ctx, key, mcs, c) -> if mcs == 0 && c == 3
                        EVENT_DIVIDE
                    else
                        EVENT_NONE
                    end
                )
            )
            ur = solve(
                PottsProblem(fr, str, lat, (0, 1), gg_params()),
                SequentialCPM()
            ).u[end]
            @test ur.cell.volume[1] > 0 && ur.cell.cluster[1:3] == Int32[2, 2, 2]

            # init: the root is the lowest member of a preferred kind
            @test init_clusters(
                σr, Int32[1, 2, 2], lat; kind = Int32[1, 2, 1], prefer = (1,)
            ).cluster ==
                Int32[1, 3, 3]
        end

        @testset "cells and clusters divide in one lifecycle pass \
            ($(nameof(typeof(alg))))" for alg in (
                SequentialCPM(), CheckerboardCPM(),
            )
            # cluster {1, 2} elongated in x; lone cell 3; cluster {4, 5}
            lat = Lattice((40, 40))
            σ = zeros(Int32, 40, 40)
            σ[11:30, 15:22] .= 1
            σ[18:23, 17:20] .= 2
            σ[3:8, 30:37] .= 3
            σ[33:38, 28:37] .= 4
            σ[34:37, 30:35] .= 5
            cell = merge(
                init_moments(σ, lat, 5), init_clusters(σ, Int32[1, 1, 3, 4, 4], lat),
                (; alone = zeros(5), together = zeros(5))
            )
            st = with_capacity(initial_state(σ, Int32[1, 2, 2, 1, 2]; cell), 10)
            function alone!(st, p, ctx, key, mcs, parent, daughter)
                st.cell.alone[parent] = st.cell.alone[daughter] = 1.0
                return nothing
            end
            function together!(st, p, ctx, key, mcs, parent, daughter)
                st.cell.together[parent] = st.cell.together[daughter] = 1.0
                return nothing
            end
            function run(tr)
                return solve(
                    PottsProblem(
                        CPMFunction(
                            gg_delta_H; temperature = gg_temperature,
                            constraint = frozen_dynamics,
                            lifecycle = Lifecycle(
                                tr; normal = (st, p, ctx, key, mcs, c) -> (0.0, 1.0),
                                divide! = alone!,
                                cluster_normal = AlongMinorAxis(),
                                cluster_divide! = together!
                            )
                        ), st, lat, (0, 1), gg_params()
                    ), alg
                )
            end
            # root 1 divides its cluster (member 2's own EVENT_DIVIDE yields to it); 3 and 5
            # alone
            function tr(st, p, ctx, key, mcs, c)
                if mcs != 0
                    return EVENT_NONE
                elseif c == 1
                    return EVENT_DIVIDE_CLUSTER
                elseif c in (2, 3, 5)
                    return EVENT_DIVIDE
                else
                    return EVENT_NONE
                end
            end
            sol = run(tr)
            u = sol.u[end]
            @test sol.stats.lifecycle.divisions == 4
            # daughters lowest-first: the cluster first (1 → 6, 2 → 7), then cells (3 → 8, 5
            # → 9)
            @test count(>(0), u.cell.volume) == 9 && u.cell.volume[10] == 0
            @test u.cell.cluster[1:9] == Int32[1, 1, 3, 4, 4, 6, 6, 8, 4]
            # one plane (x) through the cluster
            @test u.cell.volume[[1, 2, 6, 7]] == Int32[68, 12, 68, 12]
            # each cell along its own (y) plane
            @test u.cell.volume[[3, 8, 5, 9]] == Int32[24, 24, 12, 12]
            function ys(c)
                return unique(
                    coordinates(lat, i)[2]
                        for i in 1:nsites(lat) if u.ownership[i] == c
                )
            end
            @test maximum(ys(3)) < minimum(ys(8)) && maximum(ys(5)) < minimum(ys(9))
            # each division ran its own domain's rule
            @test findall(==(1.0), u.cell.alone) == [3, 5, 8, 9]
            @test findall(==(1.0), u.cell.together) == [1, 2, 6, 7]
            # trackers exact after the mixed division (brute force from σ)
            @test u.cell.volume == Int32[count(==(c), u.ownership) for c in 1:10]
            @test u.cell.cluster_volume ==
                recompute_cluster_volume(u.ownership, u.cell.cluster)
            @test same_moments(u, lat, 10, alg)

            # negative controls: a non-root's EVENT_DIVIDE_CLUSTER (5) is ignored; without
            # its root's cluster event, member 2 divides alone and its daughter stays in
            # cluster 1
            function tr2(st, p, ctx, key, mcs, c)
                if mcs != 0
                    return EVENT_NONE
                elseif c == 2
                    return EVENT_DIVIDE
                elseif c == 4
                    return EVENT_NONE
                elseif c == 5
                    return EVENT_DIVIDE_CLUSTER
                else
                    return EVENT_NONE
                end
            end
            sol2 = run(tr2)
            u2 = sol2.u[end]
            @test sol2.stats.lifecycle.divisions == 1
            @test u2.cell.cluster[[1, 2, 6]] == Int32[1, 1, 1] && u2.cell.volume[1] == 136
            @test findall(==(1.0), u2.cell.alone) == [2, 6] &&
                !any(==(1.0), u2.cell.together)
        end

        @testset "capacity-limited mixed division ($(nameof(typeof(alg))))" for alg in (
                SequentialCPM(), CheckerboardCPM(),
            )
            # cluster {1, 2, 3}: cytoplasm 1 with nuclei 2 and 3 side by side in x; lone
            # cell 4. Root 1 divides its cluster, nuclei 2 and 3 and lone cell 4 divide
            # alone; every plane is normal to y, through y = 17.5 for the cluster and each
            # nucleus
            lat = Lattice((40, 40))
            σ = zeros(Int32, 40, 40)
            σ[11:30, 11:24] .= 1
            σ[13:18, 15:20] .= 2
            σ[23:28, 15:20] .= 3
            σ[33:38, 30:37] .= 4
            function tr(st, p, ctx, key, mcs, c)
                if mcs != 0
                    return EVENT_NONE
                elseif c == 1
                    return EVENT_DIVIDE_CLUSTER
                else
                    return EVENT_DIVIDE
                end
            end
            function run(capacity)
                cell = merge(
                    init_moments(σ, lat, 4),
                    init_clusters(σ, Int32[1, 1, 1, 4], lat)
                )
                st = with_capacity(initial_state(σ, Int32[1, 2, 2, 1]; cell), capacity)
                f = CPMFunction(
                    gg_delta_H; temperature = gg_temperature, constraint = frozen_dynamics,
                    lifecycle = Lifecycle(
                        tr; normal = (st, p, ctx, key, mcs, c) -> (0.0, 1.0),
                        cluster_normal = (st, p, ctx, key, mcs, c) -> (0.0, 1.0)
                    )
                )
                return solve(PottsProblem(f, st, lat, (0, 1), gg_params()), alg)
            end
            brute(u, cap) = Int32[count(==(c), u.ownership) for c in 1:cap]

            sol = @test_logs (:warn, r"deferred") match_mode = :any run(6)
            u = sol.u[end]
            # root 1 and lone cell 4
            @test sol.stats.lifecycle.deferred == 2
            # 2 free slots < 3 members: the cluster waits whole, and its nuclei's own
            # divisions yield to it; lone cell 4 lies after root 1 in slot order, so it
            # waits too (the deferrals are one cell-id prefix)
            @test sol.stats.lifecycle.divisions == 0
            @test u.cell.volume == Int32[208, 36, 36, 48, 0, 0]
            @test u.cell.cluster[1:4] == Int32[1, 1, 1, 4]
            @test u.cell.volume == brute(u, 6)
            @test u.cell.cluster_volume ==
                recompute_cluster_volume(u.ownership, u.cell.cluster)
            @test u.cell.cluster_volume[1] == 280
            @test same_moments(u, lat, 6, alg)

            # control, 3 free slots: the cluster fits and takes precedence over its members'
            # own events (1 → 5, 2 → 6, 3 → 7, one cluster plane); now only lone cell 4 is
            # deferred
            solc = @test_logs (:warn, r"deferred") match_mode = :any run(7)
            uc = solc.u[end]
            @test solc.stats.lifecycle.divisions == 3
            @test solc.stats.lifecycle.deferred == 1
            @test uc.cell.volume == Int32[104, 18, 18, 48, 104, 18, 18]
            @test uc.cell.cluster == Int32[1, 1, 1, 4, 5, 5, 5]
            @test uc.cell.volume == brute(uc, 7)
            @test uc.cell.cluster_volume ==
                recompute_cluster_volume(uc.ownership, uc.cell.cluster)
        end

        @testset "EVENT_DIVIDE_CLUSTER needs cluster state" begin
            lat = Lattice((20, 20))
            σ = zeros(Int32, 20, 20)
            σ[5:10, 5:10] .= 1
            st = with_capacity(
                initial_state(σ, Int32[1]; cell = init_moments(σ, lat, 1)),
                2
            )
            f = CPMFunction(
                gg_delta_H; temperature = gg_temperature, constraint = frozen_dynamics,
                lifecycle = Lifecycle((st, p, ctx, key, mcs, c) -> EVENT_DIVIDE_CLUSTER)
            )
            @test_throws ArgumentError solve(
                PottsProblem(f, st, lat, (0, 1), gg_params()),
                SequentialCPM()
            )
        end
    end
end

@testitem "compartments: branch-free medium reads and cluster surface change" setup = [
    CP_compartments,
] tags = [:corepotts, :compartments] begin
    using JET: @test_opt
    using CorePotts: cluster_of, Weighted
    # An array whose reads are bounds-checked also under `@inbounds`: a read outside it
    # throws whatever `--check-bounds` is
    struct StrictArray{T, N} <: AbstractArray{T, N}
        a::Array{T, N}
    end
    Base.size(v::StrictArray) = size(v.a)
    Base.IndexStyle(::Type{<:StrictArray}) = IndexLinear()
    Base.getindex(v::StrictArray, i::Int) = (checkbounds(v.a, i); v.a[i])
    # the loop before the change: a pair that does not interact is skipped
    function skip_reference(σ, cell, ctx, prop, ::Type{T}) where {T}
        r = ctx.surface
        a, b = cluster_of(cell, prop.old), cluster_of(cell, prop.new)
        δa = δb = zero(T)
        a == b && return δa, δb
        for k in 1:length(r)
            inside, y = shift(ctx.lattice, prop.x, r.offsets[k])
            inside || continue
            n = cluster_of(cell, σ[linear_index(ctx.lattice, y)])
            w = T(CorePotts.weight(r, k))
            δa += ifelse(n == a, w, -w)
            δb += ifelse(n == b, -w, w)
        end
        return δa, δb
    end
    surface_bytes(σ, cell, ctx, prop, T) =
        @allocated cluster_surface_change(σ, cell, ctx, prop; T)
    @testset "branch-free medium reads and cluster surface change" begin
        @testset "cluster_of reads no slot outside the column" begin
            cell = (; cluster = StrictArray(Int32[1, 1, 3]))
            @test cluster_of(cell, 0) === Int32(0)
            @test cluster_of(cell, Int32(0)) === Int32(0)
            @test cluster_of(cell, 2) === Int32(1)
            @test cluster_of(cell, Int32(3)) === Int32(3)
            # a state without cell slots: only the medium, and no read
            empty = (; cluster = StrictArray(Int32[]))
            @test cluster_of(empty, 0) === Int32(0)
            @test cluster_of(empty, Int32(0)) === Int32(0)
            @test !same_cluster(empty, 0, 0)
            @test_throws BoundsError cluster_of(cell, 4)       # negative control
            @test_opt cluster_of(cell, Int32(2))
        end
        @testset "_slot_cluster: no branch, for a column with a slot" begin
            slot = CorePotts._slot_cluster
            a = StrictArray(Int32[1, 1, 3])
            @test slot(a, 0) === Int32(0) && slot(a, Int32(0)) === Int32(0)
            @test slot(a, 2) === Int32(1) && slot(a, Int32(3)) === Int32(3)
            @test_throws BoundsError slot(a, 4)                 # negative control
            # it needs the slot: `cluster_surface_change` returns before its loop when
            # the state has none (a == b == 0)
            @test_throws BoundsError slot(StrictArray(Int32[]), 0)
            @test_opt slot(a, Int32(2))
        end

        lattices = (
            "square, closed" => Lattice((6, 5); boundary = Closed()),
            "square, closed × periodic" =>
                Lattice((6, 5); boundary = (Closed(), Periodic())),
            "square, periodic" => Lattice((6, 6)),
            "hexagonal, closed" =>
                Lattice((6, 6); geometry = Hexagonal(), boundary = Closed()),
            "3D, closed" => Lattice((4, 4, 3); boundary = Closed()),
        )
        @testset "$label, $(nameof(typeof(spec))), $T" for (label, lat) in lattices,
                spec in (
                    Moore(1), VonNeumann(1), Weighted(Moore(1), o -> 1 / sum(abs2, o)),
                ),
                T in (Float32, Float64)

            r = relation(spec, lat)
            ctx = (; lattice = lat, surface = r)
            rng = Random.Xoshiro(11)
            tried = exact = brute = 0
            for trial in 1:300
                σ = Int32.(rand(rng, 0:4, lat.dims...))
                c0 = init_clusters(σ, rand(rng, 1:4, 4), lat; relation = r, T)
                cell = merge(c0, (; cluster = StrictArray(c0.cluster)))
                t = rand(rng, 1:nsites(lat))
                new = Int32(rand(rng, 0:4))
                new == σ[t] && continue
                prop = Proposal(t, t, coordinates(lat, t), 1, σ[t], new)
                tried += 1
                δ = cluster_surface_change(StrictArray(σ), cell, ctx, prop; T)
                exact += δ === skip_reference(σ, cell, ctx, prop, T)
                # brute force: the surfaces of the two clusters before and after the copy
                # (the medium has no surface term: its change is not read)
                σ2 = copy(σ)
                σ2[t] = new
                s1 = recompute_cluster_surface(σ, cell.cluster.a, lat, r; T = Float64)
                s2 = recompute_cluster_surface(σ2, cell.cluster.a, lat, r; T = Float64)
                a, b = cluster_of(cell, prop.old), cluster_of(cell, prop.new)
                ok(δ, k) =
                    k == 0 || isapprox(δ, a == b ? 0.0 : s2[k] - s1[k]; atol = 1.0e-4)
                brute += ok(δ[1], a) && ok(δ[2], b)
            end
            # every trial agrees with both oracles: bitwise with the loop that skips the
            # pairs, and with the brute-force surfaces
            @test tried > 200 && exact == tried && brute == tried
            σ = Int32.(rand(rng, 0:4, lat.dims...))
            cell = init_clusters(σ, Int32[1, 1, 3, 4], lat; relation = r, T)
            prop = Proposal(1, 1, coordinates(lat, 1), 1, σ[1], Int32(σ[1] == 3 ? 4 : 3))
            surface_bytes(σ, cell, ctx, prop, T)
            @test surface_bytes(σ, cell, ctx, prop, T) == 0
            @test_opt cluster_surface_change(σ, cell, ctx, prop; T)
        end

        @testset "all medium, no cell slots" begin
            lat = Lattice((5, 5); boundary = Closed())
            r = relation(Moore(1), lat)
            σ = StrictArray(zeros(Int32, 5, 5))
            cell = (; cluster = StrictArray(Int32[]))
            ctx = (; lattice = lat, surface = r)
            for t in (1, 7, 25)
                prop = Proposal(t, t, coordinates(lat, t), 1, Int32(0), Int32(0))
                @test cluster_surface_change(σ, cell, ctx, prop; T = Float32) ===
                    (0.0f0, 0.0f0)
            end
        end
    end
end
