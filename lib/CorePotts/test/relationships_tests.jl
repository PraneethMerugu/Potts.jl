# Relationships: links, link energies, host rules, lifecycle interaction.

@testsetup module CP_relationships
using Test, CorePotts, StaticArrays, Statistics, Random
using CorePotts: link_delta, empty_links, add_link!, link_slot, remove_link!,
    remove_incident!, init_moments, commit_volume!, commit_moments!, contact_delta,
    volume_delta, EVENT_REMOVE, EVENT_DIVIDE, EVENT_NONE, with_capacity
using SciMLBase: SciMLBase, ReturnCode, remake
using CorePotts: RNGKey, draw, uniform, bounded, stream_id, cell_entity, coordinates,
    linear_index, shift
include("shared/gg_model.jl")
include("shared/geometry.jl")
include("shared/lifecycle.jl")
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "props.jl"))
function brute_link_energy(σ, lat, cell, E)
    H = 0.0
    for a in axes(cell.links, 2), k in axes(cell.links, 1)
        b = cell.links[k, a]
        (b == 0 || b < a) && continue                          # each link once
        μa, _ = brute_geometry(σ, lat, a)
        μb, _ = brute_geometry(σ, lat, b)
        δ = map((x, y, n) -> (d = x - y; d - n * round(d / n)), μa, μb, lat.dims)
        H += E(a, b, k, sqrt(sum(abs2, δ)))
    end
    return H
end

# function barrier
link_delta_allocs(T, cell, ctx, prop, E) = @allocated link_delta(T, cell, ctx, prop, E)
include("shared/export_all.jl")
end

@testitem "relationships: link bookkeeping" setup = [CP_relationships] tags = [
    :corepotts, :relationships,
] begin
    @testset "link bookkeeping" begin
        cell = empty_links(2, 4; rest = Float64)
        @test add_link!(cell, 1, 2; rest = 5.0)
        @test !add_link!(cell, 2, 1)                            # already linked
        @test add_link!(cell, 1, 3; rest = 7.0)
        @test !add_link!(cell, 1, 4)                            # row of 1 is full
        @test linked(cell, 2, 1) && linked(cell, 3, 1) && !linked(cell, 2, 3)
        @test link_count(cell, 1) == 2
        @test cell.link_rest[link_slot(cell, 3, 1), 3] == 7.0
        @test remove_link!(cell, 2, 1) && !linked(cell, 1, 2)
        @test cell.link_rest[link_slot(cell, 1, 3), 1] == 7.0 && link_count(cell, 1) == 1
        remove_incident!(cell, 3)
        @test all(iszero, cell.links)
    end
end

@testitem "relationships: link_delta equals the brute-force energy change" setup = [
    CP_relationships,
] tags = [
    :corepotts, :relationships,
] begin
    @testset "link_delta equals the brute-force energy change" begin
        σ, kinds = blocks((30, 30), 5; gap = 0)
        σ = circshift(σ, (2, 2))
        lat = Lattice((30, 30))
        n = length(kinds)
        cell = merge(init_moments(σ, lat, n), empty_links(4, n; rest = Float64))
        for (a, b) in ((1, 2), (1, 6), (2, 3), (7, 8), (8, 13), (13, 1))
            add_link!(cell, a, b; rest = 4.0 + a)
        end
        st = initial_state(σ, kinds; cell)
        E(a, b, k, d) = 0.7 * (d - st.cell.link_rest[k, a])^2
        ctx = (; lattice = lat, proposal = relation(VonNeumann(1), lat))
        checked = 0
        pair_checked = 0
        for t in 1:nsites(lat), dir in 1:4
            inside, y = shift(lat, coordinates(lat, t), ctx.proposal.offsets[dir])
            s = linear_index(lat, y)
            a, b = st.ownership[t], st.ownership[s]
            (a != b && (link_count(st.cell, a) > 0 || link_count(st.cell, b) > 0)) ||
                continue
            prop = Proposal(t, s, coordinates(lat, t), dir, a, b)
            before = brute_link_energy(st.ownership, lat, st.cell, E)
            dH = link_delta(Float64, st.cell, ctx, prop, E)
            after = deepcopy(st)
            after.ownership[t] = b
            commit_volume!(after, nothing, prop, ctx)
            commit_moments!(after.cell, lat, prop)
            @test dH ≈ brute_link_energy(after.ownership, lat, after.cell, E) -
                before atol = 1.0e-9
            checked += 1
            pair_checked += linked(st.cell, a, b)
            checked >= 200 && break
        end
        @test checked >= 100 && pair_checked >= 5
    end
end

@testitem "relationships: link_delta skips a dead partner" setup = [
    CP_relationships,
] tags = [
    :corepotts, :relationships,
] begin
    @testset "link_delta skips a dead partner" begin
        # cells 1 and 2 alive and linked; cell 3 linked to 1 but owns no site (copy-killed):
        # volume 0, so its centroid is 0/0. Its link must contribute nothing.
        lat = Lattice((40, 30))
        σ = zeros(Int32, 40, 30)
        σ[8:13, 12:17] .= 1
        σ[24:27, 13:16] .= 2
        for T in (Float64, Float32)
            cell = merge(init_moments(σ, lat, 3), empty_links(2, 3; rest = T))
            add_link!(cell, 1, 2; rest = T(12))
            add_link!(cell, 1, 3; rest = T(5))
            st = initial_state(σ, [1, 1, 1]; cell)
            @test st.cell.volume[3] == 0 && linked(st.cell, 1, 3)
            free = deepcopy(st)
            remove_incident!(free.cell, 3)
            E(a, b, k, d) = T(0.7) * (d - st.cell.link_rest[k, a])^2
            Ef(a, b, k, d) = T(0.7) * (d - free.cell.link_rest[k, a])^2
            ctx = (; lattice = lat, proposal = relation(Moore(1), lat))
            checked = 0
            for t in 1:nsites(lat), dir in 1:length(ctx.proposal)
                inside, y = shift(lat, coordinates(lat, t), ctx.proposal.offsets[dir])
                inside || continue
                s = linear_index(lat, y)
                a, b = st.ownership[t], st.ownership[s]
                (a != b && (a == 1 || b == 1)) || continue
                prop = Proposal(t, s, coordinates(lat, t), dir, a, b)
                dH = link_delta(T, st.cell, ctx, prop, E)
                @test dH isa T && isfinite(dH)
                @test dH ≈ link_delta(T, free.cell, ctx, prop, Ef) atol = (
                    T === Float32 ?
                        1.0e-3 : 1.0e-9
                )
                checked += 1
            end
            @test checked > 20
            # device-shaped: no allocation
            prop = Proposal(
                LinearIndices(σ)[14, 14], LinearIndices(σ)[13, 14],
                (14, 14), 1, Int32(0), Int32(1)
            )
            link_delta_allocs(T, st.cell, ctx, prop, E)
            @test link_delta_allocs(T, st.cell, ctx, prop, E) == 0
        end
    end
end

@testitem "relationships: a spring pulls linked cells to its rest length" setup = [
    CP_relationships,
] tags = [
    :corepotts, :relationships,
] begin
    @testset "a spring pulls linked cells to its rest length" begin
        lat = Lattice((60, 30))
        σ = zeros(Int32, 60, 30)
        σ[5:10, 12:17] .= 1
        σ[40:45, 12:17] .= 2
        cell = merge(init_moments(σ, lat, 2), empty_links(1, 2; rest = Float64))
        add_link!(cell, 1, 2; rest = 12.0)
        function dH(st, p, prop, ctx)
            J(a, b) = @inbounds p.J[kindidx(st, a), kindidx(st, b)]
            E(v, c) = p.λ * (v - p.V0)^2
            S(a, b, k, d) = p.k * (d - st.cell.link_rest[k, a])^2
            return contact_delta(st.ownership, ctx, prop, J) +
                volume_delta(st.cell.volume, prop, E) +
                link_delta(Float64, st.cell, ctx, prop, S)
        end
        function commit!(st, p, prop, ctx)
            commit_volume!(st, p, prop, ctx)
            return commit_moments!(st.cell, ctx, prop)
        end
        f = CPMFunction(dH; commit!, temperature = gg_temperature)
        d0 = centroid_distance(Float64, initial_state(σ, [1, 1]; cell).cell, lat, 1, 2)
        prob = PottsProblem(
            f, initial_state(σ, [1, 1]; cell), lat, (0, 1000),
            merge(gg_params(), (; V0 = 36.0, k = 2.0))
        )
        ds = solve(
            EnsembleProblem(
                prob;
                prob_func = (q, ctx) -> remake(q; seed = ctx.sim_id),
                output_func = (sol, ctx) -> (
                    centroid_distance(Float64, sol.u[end].cell, lat, 1, 2), false,
                )
            ),
            CheckerboardCPM(); trajectories = 20, save_start = false
        ).u
        @test d0 ≈ 25.0 atol = 5                             # periodic min image: 35 → 25
        @test stat_accept(ds; mu0 = 12.0, margin = 3.0, alpha = 1.0e-3).pass
        # negative control
        @test !stat_accept(ds; mu0 = 20.0, margin = 3.0, alpha = 1.0e-3).pass
    end
end

@testitem "relationships: host rule links touching cells; lifecycle policies" setup = [
    CP_relationships,
] tags = [
    :corepotts, :relationships,
] begin
    @testset "host rule links touching cells; lifecycle policies" begin
        σ, kinds = blocks((30, 30), 5; gap = 0)
        lat = Lattice((30, 30))
        n = length(kinds)
        vn = relation(VonNeumann(1), lat)
        function link_touching!(cell, st, p, ctx, mcs)
            g = contact_graph(st.ownership, ctx.lattice, vn, length(cell.kind))
            for a in eachindex(cell.kind), b in contact_neighbors(g, a)
                a < b && add_link!(cell, a, b; age = Int32(mcs))
            end
        end
        function remove_first(st, p, ctx, key, mcs, c)
            if mcs == 1 && c == 1
                return EVENT_REMOVE
            elseif mcs == 1 && c == 2
                return EVENT_DIVIDE
            else
                return EVENT_NONE
            end
        end
        st = with_capacity(
            initial_state(
                σ, kinds;
                cell = merge(init_moments(σ, lat, n), empty_links(8, n; age = Int32))
            ), n + 4
        )
        f = CPMFunction(
            gg_delta_H; temperature = gg_temperature, constraint = frozen_dynamics,
            phases = Phases(after_mcs = (HostPhase(link_touching!; every = 100),)),
            lifecycle = Lifecycle(remove_first)
        )
        u = solve(PottsProblem(f, st, lat, (0, 2), gg_params()), SequentialCPM()).u[end]
        g0 = contact_graph(σ, lat, vn, n)
        # untouched pairs stay linked
        for a in 3:n, b in contact_neighbors(g0, a)
            (b == 1 || b == 2) && continue
            @test linked(u.cell, a, b)
        end
        # removed: incident links dropped
        @test link_count(u.cell, 1) == 0
        @test all(b -> !linked(u.cell, b, 1), 1:(n + 4))
        daughter = findfirst(c -> c > n && u.cell.volume[c] > 0, 1:(n + 4))
        @test daughter !== nothing && link_count(u.cell, daughter) == 0
        @test link_count(u.cell, 2) > 0                         # the parent keeps its links
    end

    # -----------------------------------------------------------------------------------
    # Several named relationships: one adjacency per name, payloads per variable

end

@testitem "relationships: named link stores are independent" setup = [
    CP_relationships,
] tags = [
    :corepotts, :relationships,
] begin
    @testset "named link stores are independent" begin
        cell = merge(
            empty_links(2, 4, :bond; rest = Float64),
            empty_links(1, 4, :tether; len = Float64)
        )
        @test keys(cell) == (:links__bond, :link_rest, :links__tether, :link_len)
        @test CorePotts.adjacency_name(:bond) === :links__bond
        B = (; links = cell.links__bond, link_rest = cell.link_rest)
        Tt = (; links = cell.links__tether, link_len = cell.link_len)
        # same pair, both stores
        @test add_link!(B, 1, 2; rest = 5.0) && add_link!(Tt, 1, 2; len = 9.0)
        @test add_link!(B, 1, 3; rest = 7.0)
        # tether row of 1 full
        @test !add_link!(Tt, 1, 3; len = 1.0)
        @test link_count(B, 1) == 2 && link_count(Tt, 1) == 1
        @test CorePotts.link_store(cell, :tether).links === cell.links__tether
        # removal is per store
        @test remove_link!(B, 1, 2) && !linked(B, 1, 2) && linked(Tt, 1, 2)
        @test cell.link_len[link_slot(Tt, 1, 2), 1] == 9.0
        # a new link's payloads not given start at zero (a slot's old value is not
        # inherited)
        @test add_link!(B, 1, 4)
        @test cell.link_rest[link_slot(B, 1, 4), 1] == 0.0
    end
end

@testitem "relationships: link_delta per store: two relationships sum exactly" setup = [
    CP_relationships,
] tags = [
    :corepotts, :relationships,
] begin
    @testset "link_delta per store: two relationships sum exactly" begin
        σ, kinds = blocks((30, 30), 5; gap = 0)
        σ = circshift(σ, (2, 2))
        lat = Lattice((30, 30))
        n = length(kinds)
        cell = merge(
            init_moments(σ, lat, n), empty_links(3, n, :bond; rest = Float64),
            empty_links(3, n, :tether; len = Float64)
        )
        B = (; links = cell.links__bond, link_rest = cell.link_rest)
        Tt = (; links = cell.links__tether, link_len = cell.link_len)
        for (a, b) in ((1, 2), (2, 3), (7, 8), (13, 1))
            add_link!(B, a, b; rest = 4.0 + a)
        end
        # 1, 2, 3, 7, 8, 13 in both
        for (a, b) in ((2, 7), (1, 6), (8, 13), (3, 4))
            add_link!(Tt, a, b; len = 9.0 - a / 4)
        end
        st = initial_state(σ, kinds; cell)
        E1(a, b, k, d) = 0.7 * (d - st.cell.link_rest[k, a])^2
        E2(a, b, k, d) = 1.3 * (d - st.cell.link_len[k, a])^2
        function brute(u)
            return brute_link_energy(
                u.ownership, lat, CorePotts.link_store(u.cell, :bond),
                E1
            ) +
                brute_link_energy(
                u.ownership, lat, CorePotts.link_store(u.cell, :tether),
                E2
            )
        end
        ctx = (; lattice = lat, proposal = relation(VonNeumann(1), lat))
        checked = 0
        both = 0
        one_store_off = 0
        for t in 1:nsites(lat), dir in 1:4
            inside, y = shift(lat, coordinates(lat, t), ctx.proposal.offsets[dir])
            s = linear_index(lat, y)
            a, b = st.ownership[t], st.ownership[s]
            a != b || continue
            (
                link_count(B, a) + link_count(B, b) > 0 &&
                    link_count(Tt, a) + link_count(Tt, b) > 0
            ) || continue
            prop = Proposal(t, s, coordinates(lat, t), dir, a, b)
            dB = link_delta(
                Float64, st.cell, CorePotts.link_store(st.cell, :bond), ctx, prop, E1
            )
            dT = link_delta(
                Float64, st.cell, CorePotts.link_store(st.cell, :tether), ctx, prop, E2
            )
            after = deepcopy(st)
            after.ownership[t] = b
            commit_volume!(after, nothing, prop, ctx)
            commit_moments!(after.cell, lat, prop)
            truth = brute(after) - brute(st)
            @test dB + dT ≈ truth atol = 1.0e-9
            # negative control
            one_store_off += !isapprox(dB, truth; atol = 1.0e-6)
            checked += 1
            both += linked(B, a, b) || linked(Tt, a, b)
            checked >= 200 && break
        end
        @test checked >= 100 && both >= 5 && one_store_off >= checked ÷ 2
    end
end

@testitem "relationships: a chain of two relationships relaxes under checkerboard" setup = [
    CP_relationships,
] tags = [
    :corepotts, :relationships,
] begin
    @testset "a chain of two relationships relaxes under checkerboard" begin
        lat = Lattice((64, 30))
        σ = zeros(Int32, 64, 30)
        σ[5:10, 12:17] .= 1
        σ[30:35, 12:17] .= 2
        σ[55:60, 12:17] .= 3
        cell = merge(
            init_moments(σ, lat, 3), empty_links(1, 3, :bond; rest = Float64),
            empty_links(1, 3, :tether; len = Float64)
        )
        add_link!(
            (; links = cell.links__bond, link_rest = cell.link_rest), 1, 2;
            rest = 12.0
        )
        add_link!(
            (; links = cell.links__tether, link_len = cell.link_len), 2, 3;
            len = 18.0
        )
        function dH(st, p, prop, ctx)
            J(a, b) = @inbounds p.J[kindidx(st, a), kindidx(st, b)]
            E(v, c) = p.λ * (v - p.V0)^2
            S1(a, b, k, d) = p.k * (d - st.cell.link_rest[k, a])^2
            S2(a, b, k, d) = p.k * (d - st.cell.link_len[k, a])^2
            return contact_delta(st.ownership, ctx, prop, J) +
                volume_delta(st.cell.volume, prop, E) +
                link_delta(
                Float64, st.cell, (; links = st.cell.links__bond), ctx, prop, S1
            ) +
                link_delta(
                Float64, st.cell, (; links = st.cell.links__tether), ctx, prop, S2
            )
        end
        function commit!(st, p, prop, ctx)
            commit_volume!(st, p, prop, ctx)
            return commit_moments!(st.cell, ctx, prop)
        end
        f = CPMFunction(dH; commit!, temperature = gg_temperature)
        p = merge(gg_params(), (; V0 = 36.0, k = 2.0))
        prob = PottsProblem(
            f, initial_state(σ, [1, 1, 1]; cell = deepcopy(cell)), lat, (0, 1500), p
        )
        ens = EnsembleProblem(
            prob;
            prob_func = (q, ctx) -> remake(q; seed = ctx.sim_id),
            output_func = (sol, ctx) -> (
                (
                    centroid_distance(Float64, sol.u[end].cell, lat, 1, 2),
                    centroid_distance(Float64, sol.u[end].cell, lat, 2, 3),
                ),
                false,
            )
        )
        for alg in (SequentialCPM(), CheckerboardCPM())
            ds = solve(ens, alg; trajectories = 20, save_start = false).u
            @test stat_accept(first.(ds); mu0 = 12.0, margin = 3.0, alpha = 1.0e-3).pass
            @test stat_accept(last.(ds); mu0 = 18.0, margin = 3.0, alpha = 1.0e-3).pass
            @test !stat_accept(first.(ds); mu0 = 20.0, margin = 3.0, alpha = 1.0e-3).pass
        end
    end
end

@testitem "relationships: lifecycle clears every relationship's links" setup = [
    CP_relationships,
] tags = [
    :corepotts, :relationships,
] begin
    @testset "lifecycle clears every relationship's links" begin
        σ, kinds = blocks((30, 30), 5; gap = 0)
        lat = Lattice((30, 30))
        n = length(kinds)
        vn = relation(VonNeumann(1), lat)
        function link_both!(cell, st, p, ctx, mcs)
            g = contact_graph(st.ownership, ctx.lattice, vn, length(cell.kind))
            for a in eachindex(cell.kind), b in contact_neighbors(g, a)
                a < b || continue
                add_link!(CorePotts.link_store(cell, :bond), a, b)
                add_link!(CorePotts.link_store(cell, :tether), a, b)
            end
        end
        function remove_first(st, p, ctx, key, mcs, c)
            if mcs == 1 && c == 1
                return EVENT_REMOVE
            elseif mcs == 1 && c == 2
                return EVENT_DIVIDE
            else
                return EVENT_NONE
            end
        end
        st = with_capacity(
            initial_state(
                σ, kinds;
                cell = merge(
                    init_moments(σ, lat, n), empty_links(8, n, :bond),
                    empty_links(8, n, :tether)
                )
            ), n + 4
        )
        f = CPMFunction(
            gg_delta_H; temperature = gg_temperature, constraint = frozen_dynamics,
            phases = Phases(after_mcs = (HostPhase(link_both!; every = 100),)),
            lifecycle = Lifecycle(remove_first)
        )
        u = solve(PottsProblem(f, st, lat, (0, 2), gg_params()), SequentialCPM()).u[end]
        daughter = findfirst(c -> c > n && u.cell.volume[c] > 0, 1:(n + 4))
        for r in (:bond, :tether)
            L = CorePotts.link_store(u.cell, r)
            @test link_count(L, 1) == 0 && all(b -> !linked(L, b, 1), 1:(n + 4))
            @test daughter !== nothing && link_count(L, daughter) == 0
            @test link_count(L, 2) > 0 && link_count(L, 3) > 0
        end
    end
end
