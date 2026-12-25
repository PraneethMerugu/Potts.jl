# Split from test/symbolic_tests.jl

@testitem "relationships: springs and link rules" setup = [SymbolicSetup] tags = [
    :potts, :symbolic,
] begin
    @testset "relationships: springs and link rules" begin
        @potts_model Tissue begin
            @kinds medium leader follower
            @parameters begin
                T = 10.0
                J[kind, kind] = [0 16 16; 16 2 11; 16 11 14]
            end
            @variables age(link) = 0.0
            @relationship bond(cell, cell) capacity = 8
            @lattice Lattice((30, 30); neighborhood = Moore(1))
            @energy contacts => J[kind, neighbor_kind]
            @link bond when = new_contact(a, b) && (kind[a] == leader), every = 100
            @unlink bond when = distance > 100.0
            @sweep Metropolis(; temperature = T)
        end

        σ = zeros(Int32, 60, 30)
        σ[5:10, 12:17] .= 1
        σ[40:45, 12:17] .= 2
        prob = PottsProblem(
            Spring(; name = :spring),
            [ownership => σ, kind => [:blob, :blob], :bond => [(1, 2)]], (0, 1000)
        )
        @test CorePotts.linked(CorePotts.link_store(prob.u0.cell, :bond), 1, 2) &&
            prob.u0.cell.link_rest[1, 1] == 12.0
        # self-check with edge energies (partner centroids move with the copy)
        worst = 0.0
        for (u, prop) in proposal_states(
                remake(prob; tspan = (0, 5)); mcs = (0, 5),
                n = 300
            )
            a = deepcopy(u)
            a.ownership[prop.target] = prop.new
            prob.f.commit!(a, prob.p, prop, ctx_of(prob))
            worst = max(
                worst,
                abs(
                    energy_change(prob, u, prop) -
                        (
                        total_energy(prob, a) - total_energy(prob, u) +
                            PottsDynamics._killing_credit(prob, u, prop, a)
                    )
                )
            )
        end
        @test worst < 1.0e-9
        ds = solve(
            EnsembleProblem(
                prob;
                prob_func = (q, ctx) -> remake(q; seed = ctx.sim_id),
                output_func = (sol, ctx) -> (
                    CorePotts.centroid_distance(
                        Float64, sol.u[end].cell, prob.lattice, 1, 2
                    ),
                    false,
                )
            ),
            CheckerboardCPM(); trajectories = 4, save_start = false
        ).u
        # relaxes from 25 to the rest length
        @test abs(sum(ds) / 4 - 12.0) < 2.5

        σb = zeros(Int32, 30, 30)
        for (c, (i, j)) in enumerate(Iterators.product(1:5:26, 1:5:26))
            σb[i:(i + 4), j:(j + 4)] .= c
        end
        n = maximum(σb)
        kinds = [isodd(c) ? :leader : :follower for c in 1:n]
        tp = PottsProblem(
            Tissue(; name = :tissue), [ownership => σb, kind => kinds], (
                0, 1,
            )
        )
        # the rule ran once, after MCS 0's sweep
        u = solve(tp, SequentialCPM()).u[end]
        g = CorePotts.contact_graph(u.ownership, tp.lattice, tp.contact, n)
        nlinks = 0
        bonds = CorePotts.link_store(u.cell, :bond)
        for a in 1:n, b in (a + 1):n
            touching = b in CorePotts.contact_neighbors(g, a)
            led = isodd(a) || isodd(b)
            @test CorePotts.linked(bonds, a, b) == (touching && led)
            nlinks += CorePotts.linked(bonds, a, b)
        end
        @test nlinks > 20
    end
end

@testitem "several relationships: stores, brute-force ΔH, oracle" setup = [
    SymbolicSetup,
] tags = [
    :potts, :symbolic,
] begin
    @testset "several relationships: stores, brute-force ΔH, oracle" begin
        @potts_model HexChain begin
            @kinds medium blob
            @variables begin
                rest(bond) = 5.0
                len(tether) = 8.0
            end
            @relationship bond(cell, cell) capacity = 2
            @relationship tether(cell, cell) capacity = 2
            @lattice Lattice((36, 16); geometry = Hexagonal(), neighborhood = Hex(1))
            @energy begin
                cells => (volume - 30)^2
                contacts => 6.0
                links(bond) => 0.7 * (distance - rest)^2
                links(tether) => 1.3 * (distance - len)^2
            end
            @sweep Metropolis(; temperature = 8.0)
        end

        @potts_model ChainNoLinks begin
            @kinds medium blob
            @parameters J[kind, kind] = [0 16; 16 2]
            @lattice Lattice((36, 16); boundary = Closed(), neighborhood = Moore(1))
            @energy begin
                cells => (volume - 36)^2
                contacts => J[kind, neighbor_kind]
            end
            @sweep Metropolis(; temperature = 8.0)
        end

        function edge_selfcheck(prob, rel; n = 600)
            sol = solve(
                remake(prob; tspan = (0, 4)), SequentialCPM(; proposal = rel); saveat = [
                    0, 2, 4,
                ]
            )
            lat = prob.lattice
            R = CorePotts.relation(rel, lat)
            rng = Xoshiro(7)
            worst = 0.0
            linked_pairs = 0
            for u in sol.u, _ in 1:n
                t = rand(rng, 1:length(u.ownership))
                x = CorePotts.coordinates(lat, t)
                ins, y = CorePotts.shift(lat, x, R.offsets[rand(rng, 1:length(R))])
                ins || continue
                s = CorePotts.linear_index(lat, y)
                u.ownership[t] == u.ownership[s] && continue
                prop = CorePotts.Proposal(t, s, x, 1, u.ownership[t], u.ownership[s])
                a = deepcopy(u)
                a.ownership[t] = prop.new
                prob.f.commit!(a, prob.p, prop, ctx_of(prob))
                worst = max(
                    worst,
                    abs(
                        energy_change(prob, u, prop) -
                            (
                            total_energy(prob, a) - total_energy(prob, u) +
                                PottsDynamics._killing_credit(prob, u, prop, a)
                        )
                    )
                )
                linked_pairs += any(
                    r -> CorePotts.linked(
                        CorePotts.link_store(u.cell, r), prop.old,
                        prop.new
                    ),
                    (:bond, :tether)
                )
            end
            return worst, linked_pairs
        end

        prob = PottsProblem(
            Chain(; name = :chain), [
                ownership => chain_state(), CHAIN_LINKS...,
            ], (0, 20)
        )
        u0 = prob.u0
        @test keys(u0.cell) ⊇ (:links__bond, :links__tether, :link_rest, :link_len)
        B, Tt = CorePotts.link_store(u0.cell, :bond), CorePotts.link_store(u0.cell, :tether)
        @test CorePotts.linked(B, 1, 2) && CorePotts.linked(B, 3, 4) &&
            !CorePotts.linked(B, 2, 3)
        @test CorePotts.linked(Tt, 2, 3) && CorePotts.linked(Tt, 1, 4) &&
            !CorePotts.linked(Tt, 1, 2)
        # each store its own payload
        @test u0.cell.link_rest[CorePotts.link_slot(B, 2, 1), 2] == 6.0
        @test u0.cell.link_len[CorePotts.link_slot(Tt, 2, 3), 2] == 9.0
        # brute force: copies across bonded and tethered pairs, and cells with partners in
        # both
        for (p, rel) in (
                (prob, Moore(1)),
                (
                    PottsProblem(
                        HexChain(; name = :hex), [
                            ownership => chain_state(), CHAIN_LINKS...,
                        ], (0, 20)
                    ),
                    Hex(1),
                ),
            )
            worst, npairs = edge_selfcheck(p, rel)
            @test worst < 1.0e-9
            @test npairs > 20
        end
        # independent oracle: total energy minus the link-free model is Σ over both stores
        bare = PottsProblem(
            ChainNoLinks(; name = :bare), [ownership => chain_state()], (
                0, 20,
            )
        )
        u = solve(prob, SequentialCPM()).u[end]
        function link_energy(store, k, ℓ)
            return sum(
                k *
                    (CorePotts.centroid_distance(Float64, u.cell, prob.lattice, a, b) - ℓ)^2
                    for (a, b) in store
            )
        end
        oracle = link_energy(((1, 2), (3, 4)), 0.7, 6.0) +
            link_energy(((2, 3), (1, 4)), 1.3, 9.0)
        diff = total_energy(prob, u) - total_energy(bare, u)
        @test diff ≈ oracle rtol = 1.0e-10
        # negative control: one store
        @test !isapprox(diff, link_energy(((1, 2), (3, 4)), 0.7, 6.0); rtol = 1.0e-3)
    end
end

@testitem "several relationships: a copy's ΔH reads partners from every \
    relationship" setup = [SymbolicSetup] tags = [
    :potts, :symbolic,
] begin
    @testset "several relationships: a copy's ΔH reads partners from every \
        relationship" begin
        prob = PottsProblem(
            Chain(; name = :chain), [
                ownership => chain_state(), CHAIN_LINKS...,
            ], (0, 20)
        )
        u = deepcopy(prob.u0)
        ctx = ctx_of(prob)
        lat = prob.lattice
        # a medium site below cell c
        site(c) = CorePotts.linear_index(lat, (6c - 3, 5))
        # cell c's bottom-left site
        target(c) = CorePotts.linear_index(lat, (6c - 3, 6))
        # X: medium invades cell 2 (moves 2's centroid); Y: medium invades cell 3
        X = CorePotts.Proposal(
            target(2), site(2), CorePotts.coordinates(lat, target(2)),
            1, Int32(2), Int32(0)
        )
        Y = CorePotts.Proposal(
            target(3), site(3), CorePotts.coordinates(lat, target(3)),
            1, Int32(3), Int32(0)
        )
        # X's ΔH depends on cell 3, its tether partner: committing Y first changes it
        dX = energy_change(prob, u, X)
        v = deepcopy(u)
        v.ownership[Y.target] = Y.new
        prob.f.commit!(v, prob.p, Y, ctx)
        @test abs(energy_change(prob, v, X) - dX) > 1.0e-3
    end
end

@testitem "several relationships: link rules fire per relationship" setup = [
    SymbolicSetup,
] tags = [
    :potts, :symbolic,
] begin
    @testset "several relationships: link rules fire per relationship" begin
        @potts_model TwoRules begin
            @kinds medium leader follower
            @parameters J[kind, kind] = [0 16 16; 16 2 11; 16 11 14]
            @variables begin
                age(bond) = 1.0
                strength(tether) = 2.0
            end
            @relationship bond(cell, cell) capacity = 8
            @relationship tether(cell, cell) capacity = 8
            @lattice Lattice((30, 30); neighborhood = Moore(1))
            @energy contacts => J[kind, neighbor_kind]
            @link bond when = new_contact(a, b) && kind[a] == leader && kind[b] == leader
            @link tether when = new_contact(a, b) && kind[a] == follower &&
                kind[b] == follower,
                every = 2
            @unlink tether when = strength > 1.5, every = 3
            @sweep Metropolis(; temperature = 10.0)
        end

        σb = zeros(Int32, 30, 30)
        for (c, (i, j)) in enumerate(Iterators.product(1:5:26, 1:5:26))
            σb[i:(i + 4), j:(j + 4)] .= c
        end
        n = maximum(σb)
        kinds = [isodd(c) ? :leader : :follower for c in 1:n]
        tp = PottsProblem(TwoRules(; name = :two), [ownership => σb, kind => kinds], (0, 1))
        u = solve(tp, SequentialCPM()).u[end]            # after MCS 0: every rule ran once
        g = CorePotts.contact_graph(u.ownership, tp.lattice, tp.contact, n)
        B, Tt = CorePotts.link_store(u.cell, :bond), CorePotts.link_store(u.cell, :tether)
        nb = nt = 0
        for a in 1:n, b in (a + 1):n
            touching = b in CorePotts.contact_neighbors(g, a)
            @test CorePotts.linked(B, a, b) == (touching && isodd(a) && isodd(b))
            # linked, then unlinked (strength 2 > 1.5) at MCS 0
            @test !CorePotts.linked(Tt, a, b)
            nb += CorePotts.linked(B, a, b)
        end
        @test nb > 5 && all(==(1.0), u.cell.link_age[B.links .!= 0])
        # the tether rule on its own: at MCS 2 the link rule runs, the unlink rule does not
        # (every 3)
        u2 = solve(remake(tp; tspan = (0, 3)), SequentialCPM()).u[end]
        T2 = CorePotts.link_store(u2.cell, :tether)
        g2 = CorePotts.contact_graph(u2.ownership, tp.lattice, tp.contact, n)
        for a in 1:n, b in (a + 1):n
            touching = b in CorePotts.contact_neighbors(g2, a)
            CorePotts.linked(T2, a, b) && (nt += 1; @test iseven(a) && iseven(b))
        end
        @test nt > 5 && all(==(2.0), u2.cell.link_strength[T2.links .!= 0])
        @test u2.cell.links__bond != u2.cell.links__tether
    end
end

@testitem "several relationships: @extend keeps a base's `x(link)` bound to its \
    relationship" setup = [SymbolicSetup] tags = [
    :potts, :symbolic,
] begin
    @testset "several relationships: @extend keeps a base's `x(link)` bound to its \
        relationship" begin
        @potts_model SpringTether begin
            @extend base = Spring()
            @variables len(tether) = 18.0
            @relationship tether(cell, cell) capacity = 1
            @energy links(tether) => 1.5 * (distance - len)^2
        end

        c = mtkcompile(SpringTether(; name = :st))
        @test [r.name for r in getfield(c, :relationships)] == [:tether, :bond]
        @test [
            PottsDynamics.info(x).name for x in getfield(c, :edge_vars)[:bond]
        ] == [:rest]
        @test [
            PottsDynamics.info(x).name for x in getfield(c, :edge_vars)[:tether]
        ] == [:len]
        σ = zeros(Int32, 60, 30)
        σ[5:10, 12:17] .= 1
        σ[20:25, 12:17] .= 2
        σ[40:45, 12:17] .= 3
        prob = PottsProblem(
            c,
            [
                ownership => σ, kind => [:blob, :blob, :blob],
                :bond => [(1, 2)], :tether => [(2, 3)],
            ],
            (0, 20)
        )
        @test prob.u0.cell.link_rest[1, 1] == 12.0 && prob.u0.cell.link_len[1, 2] == 18.0
        @test selfcheck(prob) < 1.0e-9
        # the rule is per body: one body declaring two relationships still may not use
        # `x(link)`
        @test_throws PottsDynamics.PottsCompileError mtkcompile(AmbiguousEdge(; name = :a))
    end
end

@testitem "programmatic extend: a re-declared link variable keeps the base's \
    relationship" setup = [SymbolicSetup] tags = [
    :potts, :symbolic,
] begin
    @testset "programmatic extend: a re-declared link variable keeps the base's \
        relationship" begin
        base = Spring(; name = :s)                       # `rest(link)`: `bond`
        rest_sym = only(PottsDynamics.Symbolics.@variables rest(PottsDynamics.t))
        function ext(scope; rels = [PottsDynamics.relationship(:tether; capacity = 1)])
            return PottsDynamics.PottsSystem(;
                name = :x,
                kinds = PottsDynamics._p(base, :kinds),
                lattice = PottsDynamics.lattice(base),
                sweep = PottsDynamics._p(base, :sweep), relationships = rels,
                variables = Any[PottsDynamics.variable(rest_sym, scope; default = 9.0)]
            )
        end
        σ = zeros(Int32, 60, 30)
        σ[5:10, 12:17] .= 1
        σ[20:25, 12:17] .= 2
        op = [ownership => σ, kind => [:blob, :blob], :bond => [(1, 2)]]
        for (scope, rels) in (
                (:link, [PottsDynamics.relationship(:tether; capacity = 1)]), (
                    :link, PottsDynamics.RelationshipSpec[],
                ),
                (
                    :link, [
                        PottsDynamics.relationship(:tether),
                        PottsDynamics.relationship(:glue),
                    ],
                ), (
                    :bond, PottsDynamics.RelationshipSpec[],
                ),
            )
            c = mtkcompile(extend(ext(scope; rels), base))
            @test [
                PottsDynamics.info(x).name for x in getfield(c, :edge_vars)[:bond]
            ] == [:rest]
            @test all(
                r -> isempty(getfield(c, :edge_vars)[r]),
                filter(!=(:bond), collect(keys(getfield(c, :edge_vars))))
            )
            prob = PottsProblem(c, op, (0, 5))
            # the extension's default
            @test prob.u0.cell.link_rest[1, 1] == prob.u0.cell.link_rest[1, 2] == 9.0
            @test total_energy(prob) ==
                total_energy(PottsProblem(base, [op; :rest => 9.0], (0, 5)))
        end
        # a nested extension (of an extension) keeps it too
        c = mtkcompile(
            extend(
                ext(:link; rels = PottsDynamics.RelationshipSpec[]),
                extend(ext(:link), base; name = :mid)
            )
        )
        @test [
            PottsDynamics.info(x).name for x in getfield(c, :edge_vars)[:bond]
        ] == [:rest] &&
            isempty(getfield(c, :edge_vars)[:tether])
        # another relationship: rejected when built, naming the variable and both
        # relationships
        @test_throws ArgumentError extend(ext(:tether), base)
        # control: without the base's variable, `rest(tether)` is the extension's own
        c = mtkcompile(ext(:tether))
        @test [
            PottsDynamics.info(x).name for x in getfield(c, :edge_vars)[:tether]
        ] == [:rest]
    end
end

@testitem "extend: a body's implicitly bound link variable takes the base's \
    relationship" setup = [SymbolicSetup] tags = [
    :potts, :symbolic,
] begin
    @testset "extend: a body's implicitly bound link variable takes the base's \
        relationship" begin
        @potts_model EdgeBody begin
            @kinds medium blob
            @variables begin
                rest(link) = 9.0
                len(tether) = 18.0
            end
            @relationship tether(cell, cell) capacity = 1
            @lattice Lattice((60, 30); neighborhood = Moore(1))
            @energy links(tether) => 1.5 * (distance - len)^2
            @sweep Metropolis(; temperature = 10.0)
        end

        # the `@extend` form of the same
        @potts_model EdgeBodyExtend begin
            @extend base = Spring()
            @variables begin
                rest(link) = 9.0
                len(tether) = 18.0
            end
            @relationship tether(cell, cell) capacity = 1
            @energy links(tether) => 1.5 * (distance - len)^2
        end

        σ = zeros(Int32, 60, 30)
        σ[5:10, 12:17] .= 1
        σ[20:25, 12:17] .= 2
        σ[40:45, 12:17] .= 3
        op = [
            ownership => σ, kind => [:blob, :blob, :blob],
            :bond => [(1, 2)], :tether => [(2, 3)],
        ]
        # alone, the body's `rest(link)` is its only relationship's (control)
        body = EdgeBody(; name = :x)
        @test sort(
            [
                PottsDynamics.info(x).name
                    for x in getfield(mtkcompile(body), :edge_vars)[:tether]
            ]
        ) ==
            [:len, :rest]
        # the mark of an implicit binding is not code: settling it keeps the fingerprint
        settled = PottsDynamics.PottsSystem(;
            name = nameof(body), (
                f => PottsDynamics._p(body, f)
                    for f in fieldnames(PottsDynamics.PottsPart)
            )...,
            variables = map(
                PottsDynamics._settle_link_scope, PottsDynamics.declared_variables(body)
            )
        )
        @test any(
            x -> haskey(PottsDynamics.info(x).options, :implicit_relationship),
            PottsDynamics.declared_variables(body)
        )
        @test !any(
            x -> haskey(PottsDynamics.info(x).options, :implicit_relationship),
            PottsDynamics.declared_variables(settled)
        )
        bop = [ownership => σ, kind => [:blob, :blob, :blob], :tether => [(2, 3)]]
        @test PottsProblem(body, bop, (0, 5)).f.fingerprint ==
            PottsProblem(settled, bop, (0, 5)).f.fingerprint
        sys = extend(EdgeBody(; name = :x), Spring(; name = :s))
        c = mtkcompile(sys)
        @test [
            PottsDynamics.info(x).name for x in getfield(c, :edge_vars)[:bond]
        ] == [:rest]
        @test [
            PottsDynamics.info(x).name for x in getfield(c, :edge_vars)[:tether]
        ] == [:len]
        oracle = mtkcompile(EdgeBodyExtend(; name = :x))
        @test [
            PottsDynamics.info(x).name for x in getfield(oracle, :edge_vars)[:bond]
        ] == [:rest]
        p, q = PottsProblem(c, op, (0, 5)), PottsProblem(oracle, op, (0, 5))
        @test p.u0.cell.link_rest[1, 1] == 9.0 && p.u0.cell.link_len[1, 2] == 18.0
        @test total_energy(p) == total_energy(q) == 3264 + 72 + 6
        # an explicit `rest(tether)` is still a move, and rejected
        @test_throws ArgumentError extend(
            RestOnTether(; name = :x) |>
                s -> PottsDynamics.PottsSystem(;
                name = :x,
                kinds = PottsDynamics._p(s, :kinds), lattice = PottsDynamics.lattice(s),
                sweep = PottsDynamics._p(s, :sweep),
                relationships = PottsDynamics._p(s, :relationships),
                variables = Any[
                    PottsDynamics.variable(
                        only(PottsDynamics.Symbolics.@variables rest(PottsDynamics.t)),
                        :tether; default = 5.0
                    )
                ]
            ),
            Spring(; name = :s)
        )
        # once merged, a binding is settled: a second base declaring `rest` elsewhere is an
        # error
        @test_throws ArgumentError extend(
            extend(EdgeBody(; name = :x), Spring(; name = :s)), RestOnTether(; name = :t)
        )
    end
end

@testitem "extend: link variables of bases and changes of scope are checked" setup = [
    SymbolicSetup,
] tags = [
    :potts, :symbolic,
] begin
    @testset "extend: link variables of bases and changes of scope are checked" begin
        @potts_model TwoBasesOneEdgeName begin
            @extend a = Spring()
            @extend b = RestOnTether()
        end

        # an inherited link variable as a cell variable
        @potts_model RestAsCell begin
            @extend base = Spring()
            @variables rest(cell) = 9.0
        end

        @potts_model VolumeGoalBase begin
            @kinds medium blob
            @variables goal(cell) = 36.0
            @lattice Lattice((60, 30); neighborhood = Moore(1))
            @energy cells(blob) => (volume - goal)^2
            @sweep Metropolis(; temperature = 10.0)
        end

        # an inherited cell variable as a link variable
        @potts_model GoalAsEdge begin
            @extend base = VolumeGoalBase()
            @variables goal(link) = 1.0
            @relationship bond(cell, cell) capacity = 1
        end

        @test_throws ArgumentError TwoBasesOneEdgeName(; name = :m)
        @test_throws ArgumentError RestAsCell(; name = :m)
        @test_throws ArgumentError GoalAsEdge(; name = :m)
    end
end

@testitem "several relationships: names are checked" setup = [SymbolicSetup] tags = [
    :potts, :symbolic,
] begin
    @testset "several relationships: names are checked" begin
        @potts_model UnknownRelationship begin
            @kinds medium blob
            @variables rest(bnod) = 1.0
            @relationship bond(cell, cell) capacity = 1
            @lattice Lattice((8, 8); neighborhood = Moore(1))
            @energy links(bond) => distance - rest
            @sweep Metropolis(; temperature = 1.0)
        end

        @potts_model CrossRead begin
            @kinds medium blob
            @variables len(tether) = 1.0
            @relationship bond(cell, cell) capacity = 1
            @relationship tether(cell, cell) capacity = 1
            @lattice Lattice((8, 8); neighborhood = Moore(1))
            @energy links(bond) => distance - len
            @link tether when = len > 0.0
            @sweep Metropolis(; temperature = 1.0)
        end

        @potts_model CellRelationship begin
            @kinds medium blob
            @relationship cell(cell, cell) capacity = 1
            @lattice Lattice((8, 8); neighborhood = Moore(1))
            @energy contacts => 1.0
            @sweep Metropolis(; temperature = 1.0)
        end

        @test_throws PottsDynamics.PottsCompileError mtkcompile(AmbiguousEdge(; name = :a))
        @test_throws PottsDynamics.PottsCompileError mtkcompile(
            UnknownRelationship(; name = :u)
        )
        @test_throws PottsDynamics.PottsCompileError mtkcompile(CrossRead(; name = :c))
        c = Chain(; name = :c)
        @test_throws PottsDynamics.PottsCompileError mtkcompile(
            PottsDynamics.PottsSystem(;
                name = :dup, kinds = [:medium, :blob],
                lattice = PottsDynamics.lattice(c), relationships = [
                    PottsDynamics.relationship(:bond), PottsDynamics.relationship(:bond),
                ],
                sweep = PottsDynamics._p(c, :sweep)
            )
        )
        @test isequal(
            getfield(mtkcompile(Spring(; name = :s)), :edge_vars)[:bond],
            PottsDynamics.declared_variables(Spring(; name = :s))
        )   # `rest(link)`: the only one
        @test_throws PottsDynamics.PottsCompileError mtkcompile(
            CellRelationship(; name = :cr)
        )
    end
end

@testitem "review regressions" setup = [SymbolicSetup] tags = [:potts, :symbolic] begin
    @testset "review regressions" begin
        @potts_model CellVarContacts begin
            @kinds medium A B
            @parameters begin
                λ = 1.0
                T = 8.0
                J[kind, kind] = [0 10 10; 10 2 6; 10 6 2]
            end
            @variables x(cell) = 1.0
            @lattice Lattice((24, 24); neighborhood = Moore(1))
            @neighborhoods near = Moore(1)
            @energy begin
                cells(A, B) => λ * (volume - 25)^2 + 0.3 * (surface - 20)^2
                # bare cell variable: x[owner]
                contacts => J[kind, neighbor_kind] + x
                contacts(near) => 0.5 * x[owner] * x[neighbor_owner]
            end
            @sweep Metropolis(; temperature = T)
        end

        σ, kinds = two_kind_blocks()
        n = length(kinds)
        xs = collect(1.0:n)
        prob = PottsProblem(
            CellVarContacts(; name = :cv), [
                ownership => σ, kind => kinds,
                first(
                    filter(
                        v -> PottsDynamics.info(v).name === :x,
                        PottsDynamics.declared_variables(CellVarContacts(; name = :cv))
                    )
                ) => xs,
            ],
            (0, 3)
        )
        # cell variables mirrored; surface δ fused once
        @test selfcheck(prob) < 1.0e-9
        ex = PottsDynamics.generated_code(CellVarContacts(; name = :cv))
        @test _count_ast(
            ex.delta_H,
            node -> node isa Expr && node.head === :(+=) && node.args[1] === :δs_old
        ) == 1

        # quantities that change with the copy are rejected outside cell terms
        @test_throws PottsDynamics.PottsCompileError mtkcompile(
            PottsDynamics.PottsSystem(;
                name = :bad, kinds = [:medium, :A],
                lattice = PottsDynamics.lattice_spec((8, 8)), energies = [
                    PottsDynamics.energy(
                        PottsDynamics.CONTACTS =>
                            PottsDynamics._index(
                            PottsDynamics.B.volume, PottsDynamics.B.owner
                        )
                    ),
                ],
                sweep = PottsDynamics.sweep_spec(:metropolis; temperature = 1.0)
            )
        )
        @test_throws PottsDynamics.PottsCompileError mtkcompile(
            PottsDynamics.PottsSystem(;
                name = :bad, kinds = [:medium, :A],
                lattice = PottsDynamics.lattice_spec((8, 8)), energies = [
                    PottsDynamics.energy(
                        PottsDynamics.SITES =>
                            0.1 * PottsDynamics._index(
                            PottsDynamics.B.volume, PottsDynamics.B.owner
                        )
                    ),
                ],
                sweep = PottsDynamics.sweep_spec(:metropolis; temperature = 1.0)
            )
        )
        @test_throws PottsDynamics.PottsCompileError mtkcompile(
            PottsDynamics.PottsSystem(;
                name = :bad, kinds = [:medium, :A],
                lattice = PottsDynamics.lattice_spec((8, 8)), energies = [
                    PottsDynamics.energy(
                        PottsDynamics.cells(0) =>
                            PottsDynamics.B.volume
                    ),
                ],
                sweep = PottsDynamics.sweep_spec(:metropolis; temperature = 1.0)
            )
        )
    end
end

@testitem "v0.5 renames: `@neighborhoods` and `links(rel)` build; the old names fail \
    with the new name (D-394)" setup = [SymbolicSetup] tags = [:potts, :symbolic] begin
    @testset "v0.5 renames: @neighborhoods, links(rel)" begin
        # the error of building `ex` in a fresh module (macro expansion unwrapped)
        function build_err(ex)
            mod = Module(:RenameCheck)
            Core.eval(mod, :(using PottsDynamics))
            return try
                Core.eval(mod, ex)
                "built"
            catch err
                while err isa LoadError
                    err = err.error
                end
                sprint(showerror, err)
            end
        end
        model(section, domain) = quote
            @potts_model LinkRename begin
                @kinds medium cell
                @parameters J[kind, kind] = [0 16; 16 2]
                @variables rest(link) = 5.0
                @relationship bond(cell, cell) capacity = 2
                @lattice Lattice((12, 12); neighborhood = Moore(1))
                $(Expr(:macrocall, section, LineNumberNode(0), :(proposal = Moore(1))))
                @energy begin
                    contacts => J[kind, neighbor_kind]
                    $domain(bond) => (distance - rest)^2
                end
                @sweep Metropolis(; temperature = 1.0)
            end
            mtkcompile(@named m = LinkRename())
        end
        @test build_err(model(Symbol("@neighborhoods"), :links)) == "built"
        e = build_err(model(Symbol("@relations"), :links))
        @test occursin("`@relations` is not a section of a model body", e) &&
            occursin("@neighborhoods proposal = Moore(1)", e) || (println(e); false)
        e = build_err(model(Symbol("@neighborhoods"), :edges))
        @test occursin("`edges(bond)` is not an energy domain", e) &&
            occursin("links(bond) =>", e) || (println(e); false)
    end
end

@testitem "link variables: the scope keyword is `link`; the old `x(edge)` is refused \
    (D-394)" tags = [:potts, :symbolic] begin
    using PottsDynamics
    function build_err(decl; rel = :bond)
        mod = Module(:LinkScopeRename)
        Core.eval(mod, :(using PottsDynamics))
        ex = quote
            @potts_model LkRn begin
                @kinds medium A
                @variables $decl
                @relationship $rel(cell, cell) capacity = 2
                @lattice Lattice((16, 16))
                @energy cells => (volume - 9.0)^2
                @sweep Metropolis(; temperature = 1.0)
            end
            mtkcompile(LkRn(; name = :m))
        end
        return try
            Core.eval(mod, ex)
            "built"
        catch err
            while err isa LoadError
                err = err.error
            end
            sprint(showerror, err)
        end
    end
    # `rest(link)` is a link variable of the model's only relationship
    @test build_err(:(rest(link) = 12.0)) == "built"
    e = build_err(:(rest(edge) = 12.0))
    @test occursin("`rest(edge)`", e) && occursin("`rest(link)`", e) || (println(e); false)
    # a relationship may not take the name of a scope keyword
    e = build_err(:(rest(bond) = 12.0); rel = :link)
    @test occursin("variable scope", e) || (println(e); false)
end

@testitem "link variables: messages name the role `link` (D-394, #265)" tags = [
    :potts, :symbolic,
] begin
    using PottsDynamics
    @test PottsDynamics._role_noun(:link) == "a link variable"
    @test PottsDynamics._role_noun(:cell) == "a cell variable"
    @test PottsDynamics._role_noun(:field) == "a field"
    mod = Module(:LinkRoleWord)
    Core.eval(mod, :(using PottsDynamics))
    ex = quote
        @potts_model LkRw begin
            @kinds medium A B
            @variables rest(link) = 12.0
            @relationship bond(cell, cell) capacity = 2
            @lattice Lattice((16, 16))
            @energy cells => (volume - 9.0)^2
            @transition cells(A) => B when = mcs == 2, rest => 1.0
            @sweep Metropolis(; temperature = 1.0)
        end
        mtkcompile(LkRw(; name = :m))
    end
    e = try
        Core.eval(mod, ex)
        "built"
    catch err
        while err isa LoadError
            err = err.error
        end
        sprint(showerror, err)
    end
    # the state rule of `@transition` sets a cell variable; `rest` is a link variable (the
    # message ends with the location, this file, whose name holds "edge")
    @test occursin("`rest` is a link variable", e) && !occursin("is edge", e) ||
        (println(e); false)
end
