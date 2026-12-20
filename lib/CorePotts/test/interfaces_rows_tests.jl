# The interface leaves on lattices with and without periodic axes, the end of a row, and
# a cell that gains its first site (`interface_at`, D-386). With the store resolved
# against a lattice without a periodic axis (`ContactPairs{R, true}`) the partner's count
# and sums follow from the slot of `old` or `new` and the anchors, with no read of the
# partner's row; any other store reads the partner's row. Each case against the
# brute force of `interfaces_tests.jl` (`if_check`).

@testitem "interfaces: closed, periodic and mixed lattices against a brute force" setup = [
    CP_interfaces,
] tags = [:corepotts, :contact_pairs, :interfaces] begin
    @testset "$(nameof(typeof(g))), $b" for g in (Square(), Hexagonal()), b in (
                Closed(), (Closed(), Periodic()), Periodic(),
            )
        st, lat, rel, ctx = if_state(g; boundary = b)
        before = if_pairs(st.ownership, lat, rel)
        props = if_copies(st.ownership, lat, rel; stride = 7)
        @test length(props) > 40
        nbad = 0
        first_bad = String[]
        for prop in props
            bad, _, _, _ = if_check(st, lat, rel, ctx, prop, before)
            isempty(bad) || (nbad += 1; isempty(first_bad) && append!(first_bad, bad))
        end
        @test nbad == 0
        @test first_bad == String[]
    end
    @testset "copies in a row on a closed lattice: slots of count 0, anchors moving" begin
        st, lat, rel, ctx = if_state(Square(); boundary = Closed())
        before = if_pairs(st.ownership, lat, rel)
        rng = Xoshiro(17)
        nbad = 0
        first_bad = String[]
        nstale = 0
        for _ in 1:150
            props = if_copies(st.ownership, lat, rel; stride = 7)
            prop = props[rand(rng, eachindex(props))]
            prop.old != 0 && st.cell.volume[prop.old] == 1 && continue
            bad, _, stale, after = if_check(st, lat, rel, ctx, prop, before)
            isempty(bad) || (nbad += 1; isempty(first_bad) && append!(first_bad, bad))
            nstale += stale
            # the host commit re-centers the anchors at every copy (`commit_moments!`)
            if_commit!(st, ctx, prop)
            before = after
        end
        @test nbad == 0
        @test first_bad == String[]
        @test nstale > 0
        @test cp_matches(st, lat, rel)
    end
end

@testitem "interfaces: without a periodic axis the partner's row is not read" setup = [
    CP_interfaces,
] tags = [:corepotts, :contact_pairs, :interfaces] begin
    # The slots of every cell but `old` and `new` overwritten: with the store resolved
    # without a periodic axis the pairs of a copy do not change; with one, or with a store
    # not resolved against the lattice, they do (the partner's row is read)
    function moved(b; resolved = true)
        st, lat, rel, ctx = if_state(Square(); boundary = b)
        resolved || (ctx = merge(ctx, (; contact_pairs = ContactPairs(rel))))
        props = filter(p -> p.old != 0 && p.new != 0, if_copies(st.ownership, lat, rel))
        nmoved = 0
        for prop in props[1:5:end]
            visits(s) = begin
                fr = CorePotts.interface_frame(Float64, s, ctx, prop)
                [
                    CorePotts.interface_at(Float64, fr, s.cell, ctx, side, k)
                        for side in 1:4 for k in 1:CorePotts.interface_slots(fr, side)
                ]
            end
            u = deepcopy(st)
            for c in axes(u.cell.pair_cell, 2)
                c in (prop.old, prop.new) && continue
                u.cell.pair_count[:, c] .+= Int32(3)
                u.cell.pair_sum[:, c] .+= Int32(1000)
            end
            nmoved += visits(u) != visits(st)
        end
        return nmoved, length(props[1:5:end])
    end
    n, total = moved(Closed())
    @test total > 50
    @test n == 0
    # control: with a periodic axis, or a store built from the resolved relation
    # (`ContactPairs(r)`, the scan), the overwritten rows change the pairs
    for (b, resolved) in (
            ((Periodic(), Closed()), true), (Periodic(), true), (Closed(), false),
        )
        n, total = moved(b; resolved)
        @test n > total ÷ 2
    end
end

@testitem "interfaces: the store is typed by whether the lattice is closed" setup = [
    CP_interfaces,
] tags = [:corepotts, :contact_pairs, :interfaces] begin
    closed(c) = CorePotts._closed_pairs(c)
    @testset "resolution" begin
        for (b, want) in (
                (Closed(), true), ((Closed(), Periodic()), false),
                ((Periodic(), Closed()), false), (Periodic(), false),
            )
            lat = Lattice((12, 10); boundary = b)
            c = relation(ContactPairs(Moore(1)), lat)
            @test c isa ContactPairs
            @test closed(c) === want
            # resolving a resolved store again keeps its type
            @test typeof(relation(c, lat)) === typeof(c)
            # built from a resolved relation: the scan, on every lattice
            @test closed(ContactPairs(c.relation)) === false
            @test closed(ContactPairs(Moore(1))) === false
        end
    end
    @testset "$(nameof(typeof(g))), closed: the scan equals the derivation" for g in
        (Square(), Hexagonal())
        st, lat, rel, ctx = if_state(g; boundary = Closed())
        @test closed(ctx.contact_pairs)
        cscan = merge(ctx, (; contact_pairs = ContactPairs(ctx.contact_pairs.relation)))
        @test !closed(cscan.contact_pairs)
        before = if_pairs(st.ownership, lat, rel)
        props = if_copies(st.ownership, lat, rel; stride = 7)
        @test length(props) > 40
        visits(c, prop) = begin
            fr = CorePotts.interface_frame(Float64, st, c, prop)
            [
                CorePotts.interface_at(Float64, fr, st.cell, c, side, k)
                    for side in 1:4 for k in 1:CorePotts.interface_slots(fr, side)
            ]
        end
        @test all(p -> visits(ctx, p) == visits(cscan, p), props)
        nbad = 0
        for prop in props
            bad, _, _, _ = if_check(st, lat, rel, cscan, prop, before)
            nbad += !isempty(bad)
        end
        @test nbad == 0
    end
end

@testitem "interfaces: the end of a row (mode -1)" setup = [
    CP_interfaces,
] tags = [:corepotts, :contact_pairs, :interfaces] begin
    @testset "sides 1 and 2 end at the first empty slot; sides 3 and 4 still run" begin
        st, lat, rel, ctx = if_state(Square(); boundary = Closed())
        props = if_copies(st.ownership, lat, rel; stride = 3)
        nend = nmedium = 0
        for prop in props
            fr = CorePotts.interface_frame(Float64, st, ctx, prop)
            for side in 1:2
                c = side == 1 ? prop.old : prop.new
                ids = c == 0 ? Int32[] : st.cell.pair_cell[:, c]
                stop = something(findfirst(==(0), ids), c == 0 ? 1 : 0)
                ms = [
                    CorePotts.interface_at(Float64, fr, st.cell, ctx, side, k)[3]
                        for k in 1:CorePotts.interface_slots(fr, side)
                ]
                # -1 exactly from the first empty slot on (the medium: from slot 1)
                @test all(k -> (ms[k] == -1) == (stop != 0 && k >= stop), eachindex(ms))
                nend += stop != 0
                nmedium += c == 0
            end
            for side in 3:4, k in 1:CorePotts.interface_slots(fr, side)
                @test CorePotts.interface_at(Float64, fr, st.cell, ctx, side, k)[3] >= 0
            end
        end
        @test nend > length(props) && nmedium > 10
        # the break ends only the side: ΔH equals the sum over every slot without it
        E(a, b, g) = 0.25 + 0.1 * g[1] + g[2] * g[3] + g[4] * g[5]
        function full_delta(prop)
            fr = CorePotts.interface_frame(Float64, st, ctx, prop)
            dH = 0.0
            for side in 1:4, k in 1:CorePotts.interface_slots(fr, side)
                a, b, m, g0, g1 = CorePotts.interface_at(Float64, fr, st.cell, ctx, side, k)
                m > 0 || continue
                m & 2 == 0 || (dH += E(a, b, g1))
                m & 1 == 0 || (dH -= E(a, b, g0))
            end
            return dH
        end
        delta(p) = CorePotts._interface_delta(Float64, st, ctx, p, E)
        @test all(p -> delta(p) == full_delta(p), props)
        @test count(p -> full_delta(p) != 0, props) > length(props) ÷ 2
    end
    @testset "a slot of count 0 before the end of the row is visited" begin
        st, lat, rel, ctx = if_state(Square(); boundary = Closed())
        rng = Xoshiro(23)
        nseen = 0
        for _ in 1:300
            props = if_copies(st.ownership, lat, rel; stride = 5)
            prop = props[rand(rng, eachindex(props))]
            prop.old != 0 && st.cell.volume[prop.old] == 1 && continue
            fr = CorePotts.interface_frame(Float64, st, ctx, prop)
            for (side, c) in ((1, prop.old), (2, prop.new))
                c == 0 && continue
                ids, cnt = st.cell.pair_cell[:, c], st.cell.pair_count[:, c]
                stop = something(findfirst(==(0), ids), length(ids) + 1)
                # a slot of count 0 with a filled slot after it
                for k in 1:(stop - 2)
                    cnt[k] == 0 || continue
                    nseen += 1
                    mode(j) = CorePotts.interface_at(Float64, fr, st.cell, ctx, side, j)[3]
                    @test mode(k) >= 0
                    @test mode(stop - 1) >= 0      # the last filled slot
                end
            end
            if_commit!(st, ctx, prop)
        end
        # the case under test occurred
        @test nseen > 0
    end
end

@testitem "interfaces: a cell that gains its first site" setup = [
    CP_interfaces,
] tags = [:corepotts, :contact_pairs, :interfaces] begin
    # cells 3 and 8 have no sites (`cp_state`). A copy into an empty cell anchors it at
    # the target; the copies after it grow it and its row fills
    @testset "$b" for b in (Closed(), (Periodic(), Closed()))
        st, lat, rel, ctx = if_state(Square(); boundary = b)
        @test st.cell.volume[3] == 0 && all(==(0), st.cell.pair_cell[:, 3])
        σ = st.ownership
        # a target with two cells or more among its neighbors (multi-link pairs)
        i = findfirst(1:nsites(lat)) do i
            σ[i] == 0 && return false
            x = coordinates(lat, i)
            owners = Int32[]
            for off in rel.offsets
                inside, y = shift(lat, x, off)
                inside && push!(owners, σ[linear_index(lat, y)])
            end
            length(setdiff(owners, (0, σ[i]))) >= 2 && st.cell.volume[σ[i]] > 1
        end
        x = coordinates(lat, i)
        prop = Proposal(i, i, x, 1, Int32(σ[i]), Int32(3))
        before = if_pairs(σ, lat, rel)
        bad, n, _, after = if_check(st, lat, rel, ctx, prop, before)
        @test bad == String[]
        @test n >= 3
        if_commit!(st, ctx, prop)
        @test st.cell.anchor[:, 3] == collect(x)
        @test cp_matches(st, lat, rel)
        # copies into cell 3 from its new site, then copies of its pairs
        before = after
        nbad = n3 = 0
        rng = Xoshiro(31)
        for _ in 1:80
            props = filter(
                p -> (p.new == 3 || p.old == 3) &&
                    !(p.old != 0 && st.cell.volume[p.old] == 1),
                if_copies(st.ownership, lat, rel)
            )
            isempty(props) && break
            prop = props[rand(rng, eachindex(props))]
            bad, _, _, after = if_check(st, lat, rel, ctx, prop, before)
            nbad += !isempty(bad)
            n3 += 1
            if_commit!(st, ctx, prop)
            before = after
        end
        @test n3 > 40
        @test nbad == 0
        @test st.cell.volume[3] > 1
        @test cp_matches(st, lat, rel)
    end
end

@testitem "interfaces: the loads of the store, lockless and one copy at a time" setup = [
    CP_interfaces,
] tags = [:corepotts, :contact_pairs, :interfaces] begin
    using InteractiveUtils: code_llvm
    # The copy step reads the store with `unordered` atomic loads on the lockless
    # checkerboard (`ctx.lockless`) and with plain loads when one copy runs at a time
    # (contact_pairs.jl, "Lockless reads"); never with `monotonic` loads, which the commit
    # keeps. The public queries have no context and load `unordered`. The load changes no
    # value: both contexts read the same pairs.
    # Int32 loads only: Julia loads the arrays' pointers with `unordered` loads itself
    loads(ir, order) = count(
        l -> occursin(Regex("= load atomic i32, .*\\b$order\\b"), l), split(ir, '\n')
    )
    ir(f, types) = sprint(io -> code_llvm(io, f, types; debuginfo = :none))
    @testset "$b" for b in (Closed(), Periodic())
        st, lat, rel, ctx = if_state(Square(); boundary = b)
        lctx = merge(ctx, (; lockless = true))
        props = filter(p -> p.old != 0 && p.new != 0, if_copies(st.ownership, lat, rel))
        fr = CorePotts.interface_frame(Float64, st, ctx, first(props))
        # side and k at run time: one function holds all four sides
        at(c) = ir(
            CorePotts.interface_at,
            (Type{Float64}, typeof(fr), typeof(st.cell), typeof(c), Int, Int),
        )
        one_copy, lockless = at(ctx), at(lctx)
        @test !occursin("load atomic i32", one_copy)
        @test loads(lockless, "unordered") > 0
        @test loads(lockless, "monotonic") == 0
        # the public queries
        q(f, a...) = ir(f, typeof.(a))
        for s in (
                q(CorePotts.pair_slot, st.cell, Int32(1), Int32(2)),
                q(CorePotts.pair_contacts, st.cell, Int32(1), Int32(2)),
            )
            @test loads(s, "unordered") > 0 && loads(s, "monotonic") == 0
        end
        pp = ir(
            CorePotts.pair_point, (Type{Float64}, typeof(st.cell), typeof(lat), Int, Int)
        )
        @test loads(pp, "unordered") > 0 && loads(pp, "monotonic") == 0
        visits(c, prop) = begin
            f = CorePotts.interface_frame(Float64, st, c, prop)
            [
                CorePotts.interface_at(Float64, f, st.cell, c, side, k)
                    for side in 1:4 for k in 1:CorePotts.interface_slots(f, side)
            ]
        end
        @test length(props) > 40
        @test all(p -> visits(ctx, p) == visits(lctx, p), props)
    end
end
