# Link and angle terms evaluate a copy's after side with the after-copy `volume`, `surface`
# and moment descriptors of the copy's two cells (#232, D-398), and their population folds
# read a snapshot taken once per MCS (D-041). The energy change of random copies against
# the total energy after the copy minus before (the generated total energy, which reads
# every cell's stored values), and against an independent sum for one term; on square,
# periodic, hexagonal and 3D lattices, with killing copies and cells of one or two sites,
# in Float64 and Float32. The ROCm item is in gpu_link_angle_exact_tests.jl.

@testsetup module LinkExactSetup
using PottsDynamics, Test
using PottsDynamics: CorePotts, PottsCompileError
using Random: Xoshiro

const NMODEL = Ref(0)
# A chain model: cells near 25 sites, an ordered relationship `chain` (unordered when
# `ordered = false`), the energy terms `body` (a `quote` of `domain => energy` lines) and
# the lattice `lattice`
function chain_model(
        body; lattice = :(Lattice((40, 24); boundary = Closed())), extra = (),
        ordered = true
    )
    m = Module()
    Core.eval(m, :(using PottsDynamics))
    name = Symbol(:LinkExact, NMODEL[] += 1)
    return Core.eval(
        m, quote
            @potts_model $name begin
                @kinds medium seg
                @parameters begin
                    k = 1.0
                    V₀ = 25.0
                end
                @variables y(cell) = 0.0
                @relationship chain(cell, cell) ordered = $ordered
                @lattice $lattice
                $(extra...)
                @energy begin
                    cells => (volume - V₀)^2
                    $(body.args...)
                end
                @sweep Metropolis(; temperature = 8.0)
            end
            $name(; name = :x)
        end
    )
end
# The model's compile error, unwrapped, or `nothing`
function refusal(body; kw...)
    try
        mtkcompile(chain_model(body; kw...))
    catch e
        while e isa LoadError
            e = e.error
        end
        return e
    end
    return nothing
end
says(e, words...) = e isa PottsCompileError &&
    all(w -> occursin(w, sprint(showerror, e)), words)

# A chain of six cells in a zigzag (no triple straight), `side` sites a side, shifted by
# `shift` along the first axis (across a periodic seam when it passes the edge); in 3D the
# cells are `side`-cubes
function zigzag(dims; side = 5, shift = 0)
    σ = zeros(Int32, dims)
    for c in 1:6
        x0 = 2 + (c - 1) * side + shift
        y0 = 6 + (iseven(c) ? 2 : 0)
        for i in x0:(x0 + side - 1), j in y0:(y0 + side - 1)
            if length(dims) == 2
                σ[mod1(i, dims[1]), j] = c
            else
                σ[mod1(i, dims[1]), j, 3:(2 + side)] .= c
            end
        end
    end
    return σ
end
const LINKS = [(1, 2), (2, 3), (3, 4), (4, 5), (5, 6)]

function ctx_of(prob)
    return (;
        lattice = prob.lattice, contact = prob.contact, prob.relations...,
        (prob.spacing === nothing ? (;) : (; spacing = prob.spacing))...,
    )
end
function after(prob, u, prop)
    a = deepcopy(u)
    a.ownership[prop.target] = prop.new
    prob.f.commit!(a, prob.p, prop, ctx_of(prob))
    return a
end
# Every copy between two different owners over the lattice's nearest neighbors in `u`
function all_copies(prob, u)
    lat = prob.lattice
    out = Any[]
    R = CorePotts.relation(prob.contact, lat)
    for t in eachindex(u.ownership), off in R.offsets
        x = CorePotts.coordinates(lat, t)
        ins, y = CorePotts.shift(lat, x, off)
        ins || continue
        s = CorePotts.linear_index(lat, y)
        u.ownership[t] == u.ownership[s] && continue
        push!(out, CorePotts.Proposal(t, s, x, 1, u.ownership[t], u.ownership[s]))
    end
    return out
end
# Random copies on the states of a short trajectory
function copies(prob; n = 400, rng = Xoshiro(5))
    sol = solve(
        remake(prob; tspan = (0, 4)), SequentialCPM(; proposal = prob.contact);
        saveat = [0, 2, 4]
    )
    lat = prob.lattice
    R = CorePotts.relation(prob.contact, lat)
    out = Tuple{Any, Any}[]
    for u in sol.u, _ in 1:n
        t = rand(rng, 1:length(u.ownership))
        x = CorePotts.coordinates(lat, t)
        ins, y = CorePotts.shift(lat, x, R.offsets[rand(rng, 1:length(R))])
        ins || continue
        s = CorePotts.linear_index(lat, y)
        u.ownership[t] == u.ownership[s] && continue
        push!(out, (u, CorePotts.Proposal(t, s, x, 1, u.ownership[t], u.ownership[s])))
    end
    return out
end

# The self-check over `pairs` of (state, copy): the largest |ΔH − (H(after) − H(before) +
# killing credit)|, whether every ΔH is finite, and the copies by the link of the copy's
# two cells: `both` (old and new linked to each other), `one` (only one of them in the
# chain)
function selfcheck(prob, pairs)
    worst = 0.0
    finite = true
    both = one = 0
    for (u, prop) in pairs
        a = after(prob, u, prop)
        dH = energy_change(prob, u, prop)
        finite &= isfinite(dH)
        dtot = total_energy(prob, a) - total_energy(prob, u) +
            PottsDynamics._killing_credit(prob, u, prop, a)
        worst = max(worst, abs(dH - dtot))
        S = CorePotts.link_store(u.cell, :chain)
        inchain(c) = c != 0 && CorePotts.link_count(S, c) > 0
        both += inchain(prop.old) && inchain(prop.new) &&
            CorePotts.linked(S, prop.old, prop.new)
        one += inchain(prop.old) ⊻ inchain(prop.new)
    end
    return (; worst, finite, both, one)
end
export chain_model, refusal, says, zigzag, LINKS, ctx_of, after, all_copies, copies,
    selfcheck
end

@testitem "link and angle terms: exact ΔH, after-copy cell values (#232, D-398)" setup = [
    LinkExactSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
    names = (:eccentricity, :orientation, :major_length, :minor_length, :polar_moment)
    @test Set(PottsDynamics._SHAPE_NAMES) == Set(names)
    function problem(
            body; lattice = :(Lattice((40, 24); boundary = Closed())), shift = 0,
            dims = (40, 24), T = Float64
        )
        sys = chain_model(body; lattice)
        op = [ownership => zigzag(dims; shift), :chain => LINKS]
        return PottsProblem(sys, op, (0, 4); T)
    end
    @testset "each descriptor of both link ends" begin
        for n in names
            prob = problem(
                quote
                    links(chain) => k * ($n[a] + $n[b]) * distance
                end
            )
            r = selfcheck(prob, copies(prob))
            @test r.finite
            @test r.worst < 1.0e-8
            @test r.both >= 5 && r.one >= 50
        end
    end
    @testset "a and b read differently, and an angle term" begin
        prob = problem(
            quote
                links(chain) => k * (
                    eccentricity[a] * major_length[b] +
                        eccentricity[b] * major_length[a]
                ) * distance
                angles(chain) => k * (
                    eccentricity[pivot] * curvature^2 +
                        (polar_moment[a] + polar_moment[b]) / 100 * (π - angle)^2
                )
            end
        )
        r = selfcheck(prob, copies(prob))
        @test r.finite && r.worst < 1.0e-8 && r.both > 10
    end
    @testset "volume and surface" begin
        prob = problem(
            quote
                links(chain) => k * (volume[a] * surface[b] + volume[b] * surface[a]) /
                    100 * distance
                angles(chain) => k * volume[pivot] / 25 * curvature^2
            end
        )
        r = selfcheck(prob, copies(prob))
        @test r.finite && r.worst < 1.0e-8 && r.both > 10
    end
    # against a sum written here: Σ over alive links of k (ε_a + ε_b) d_ab, from CorePotts'
    # descriptors and centroids, not the generated total energy
    @testset "an independent oracle" begin
        prob = problem(
            quote
                links(chain) => k * (eccentricity[a] + eccentricity[b]) * distance
            end
        )
        flat = remake(prob; p = [:k => 0.0])
        lat = prob.lattice
        function H(u)
            ε(c) = CorePotts.eccentricity(Float64, u.cell, lat, c)
            alive(c) = u.cell.volume[c] > 0
            return sum(
                (ε(p) + ε(q)) * CorePotts.centroid_distance(Float64, u.cell, lat, p, q)
                    for (p, q) in LINKS if alive(p) && alive(q);
                init = 0.0
            )
        end
        worst = 0.0
        for (u, prop) in copies(prob)
            a = after(prob, u, prop)
            dlink = energy_change(prob, u, prop) - energy_change(flat, u, prop)
            worst = max(worst, abs(dlink - (H(a) - H(u))))
        end
        @test worst < 1.0e-8
    end
    # the moments use anchors and minimum-image offsets: a chain across a periodic seam,
    # and a periodic hexagonal lattice
    @testset "periodic and hexagonal lattices" begin
        body = quote
            links(chain) => k * (eccentricity[a] + eccentricity[b]) * distance
            angles(chain) => k * (minor_length[pivot] + orientation[a]) * curvature^2
        end
        for lattice in (
                :(Lattice((40, 24); neighborhood = Moore(1))),
                :(Lattice((40, 24); geometry = Hexagonal(), neighborhood = Hex(1))),
            )
            prob = problem(body; lattice, shift = 30)
            r = selfcheck(prob, copies(prob))
            @test r.finite && r.worst < 1.0e-8 && r.both > 10
        end
    end
    # 3D: every descriptor but `orientation`, which is 2D only (refused, below)
    lattice3 = :(Lattice((34, 16, 8); boundary = Closed(), neighborhood = Moore(1)))
    @testset "3D" begin
        prob = problem(
            quote
                links(chain) => k * (
                    eccentricity[a] + major_length[b] + minor_length[a] +
                        polar_moment[b] / 100 + eccentricity[b] + major_length[a] +
                        minor_length[b] + polar_moment[a] / 100
                ) * distance
                angles(chain) => k * eccentricity[pivot] * curvature^2
            end;
            lattice = lattice3, dims = (34, 16, 8)
        )
        r = selfcheck(prob, copies(prob; n = 400))
        @test r.finite && r.worst < 1.0e-8 && r.both >= 3
        for body in (
                quote
                    links(chain) => k * (orientation[a] + orientation[b]) * distance
                end,
                quote
                    angles(chain) => k * orientation[pivot] * curvature^2
                end,
            )
            e = refusal(body; lattice = lattice3)
            @test says(e, "`orientation`", "2D lattices only")
        end
    end
    # a copy that empties `old` (its links and triples die with it, D-066) and cells of one
    # and two sites (eccentricity 0 and 1), every copy of the state: no NaN or Inf
    @testset "killing copies and cells of one or two sites" begin
        σ = zeros(Int32, 30, 20)
        σ[2:4, 2:4] .= 1
        σ[5:7, 4:6] .= 2
        σ[8, 7] = 3                                      # one site: a copy can kill it
        σ[9:10, 6] .= 4                                  # two sites
        σ[12:14, 8:10] .= 5
        σ[15:17, 6:8] .= 6
        sys = chain_model(
            quote
                links(chain) => k * (
                    eccentricity[a] + eccentricity[b] + major_length[a] +
                        major_length[b]
                ) * distance
                angles(chain) => k * (eccentricity[pivot] + minor_length[a]) * curvature^2
            end;
            lattice = :(Lattice((30, 20); boundary = Closed()))
        )
        prob = PottsProblem(sys, [ownership => σ, :chain => LINKS], (0, 1))
        u = prob.u0
        @test u.cell.volume[[3, 4]] == [1, 2]
        props = all_copies(prob, u)
        r = selfcheck(prob, [(u, p) for p in props])
        @test r.finite && r.worst < 1.0e-8
        @test count(p -> p.old == 3, props) > 0         # copies that kill cell 3
    end
    # Float32: the generated total energy sums its nonnegative terms one after another, so
    # its rounding error is at most (n − 1) eps |H| for n terms (recursive summation,
    # Higham, Accuracy and Stability, §4.2), and each term is rounded to a few eps of
    # itself (allow 20 eps). ΔH sums fewer, smaller terms. So |ΔH − (H(a) − H(u))| ≤
    # (n + 20) eps (H(u) + H(a)), with n the cells, links and triples. A missing
    # descriptor change (k Δε d ≈ 0.05) is far larger.
    @testset "Float32" begin
        prob = problem(
            quote
                links(chain) => k * (eccentricity[a] + eccentricity[b]) * distance
                angles(chain) => k * major_length[pivot] * curvature^2
            end;
            T = Float32
        )
        n = 6 + length(LINKS) + 4
        worst = 0.0
        for (u, prop) in copies(prob)
            a = after(prob, u, prop)
            Hu, Ha = total_energy(prob, u), total_energy(prob, a)
            dtot = Ha - Hu + PottsDynamics._killing_credit(prob, u, prop, a)
            tol = (n + 20) * eps(Float32) * (abs(Hu) + abs(Ha))
            worst = max(worst, abs(energy_change(prob, u, prop) - dtot) / tol)
        end
        @test worst <= 1
    end
end

@testitem "links: the order of `a` and `b` in terms, rules and updates (D-398)" setup = [
    LinkExactSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
    # each cell its own `y`, so a term that reads `y[a]` and not `y[b]` sees the order
    Y = [1.0, 4.0, 2.0, 8.0, 3.0, 5.0]
    # a chain whose links run from the lower cell and from the higher one: 3 → 1 → 2 → 4 →
    # 6 → 5
    MIXED = [(3, 1), (1, 2), (2, 4), (4, 6), (6, 5)]
    function problem(body; ordered, links = MIXED)
        sys = chain_model(body; ordered)
        op = [ownership => zigzag((40, 24)), :chain => links, :y => Y]
        return PottsProblem(sys, op, (0, 4))
    end
    lat(prob) = prob.lattice
    dist(prob, u, p, q) = CorePotts.centroid_distance(Float64, u.cell, lat(prob), p, q)
    alive(u, c) = u.cell.volume[c] > 0
    # Σ over the alive links (p, q) of f(p, q) d_pq, written here
    function H(prob, u, f)
        return sum(
            f(p, q) * dist(prob, u, p, q) for (p, q) in MIXED if alive(u, p) && alive(u, q);
            init = 0.0
        )
    end
    # the largest error of the link energy of `prob` (its energy with k = 0 taken away),
    # in the total energy and in ΔH, against `H` with `f`
    function oracle(prob, f)
        flat = remake(prob; p = [:k => 0.0])
        total = ΔH = 0.0
        for (u, prop) in copies(prob)
            a = after(prob, u, prop)
            total = max(
                total, abs(total_energy(prob, u) - total_energy(flat, u) - H(prob, u, f))
            )
            d = energy_change(prob, u, prop) - energy_change(flat, u, prop)
            ΔH = max(ΔH, abs(d - (H(prob, a, f) - H(prob, u, f))))
        end
        return (; total, ΔH)
    end
    term = quote
        links(chain) => k * y[a] * distance
    end
    # an unordered relationship: the mean of both orders
    @testset "an unordered relationship" begin
        prob = problem(term; ordered = false)
        r = oracle(prob, (p, q) -> (Y[p] + Y[q]) / 2)
        @test r.total < 1.0e-8
        @test r.ΔH < 1.0e-8
        @test selfcheck(prob, copies(prob)).worst < 1.0e-8
    end
    # a chain: `a` is the predecessor, also where the copy's cell is a link's successor,
    # and where the predecessor has the higher number
    @testset "a chain" begin
        prob = problem(term; ordered = true)
        r = oracle(prob, (p, q) -> Y[p])
        @test r.total < 1.0e-8
        @test r.ΔH < 1.0e-8
        pairs = copies(prob)
        @test selfcheck(prob, pairs).worst < 1.0e-8
        # copies of the head 3 (only a predecessor) and of the tail 5 (only a successor)
        @test count(((_, p),) -> 3 in (p.old, p.new), pairs) > 5
        @test count(((_, p),) -> 5 in (p.old, p.new), pairs) > 5
    end
    # after-copy values on both sides of an uneven chain term
    @testset "a chain, after-copy values" begin
        prob = problem(
            quote
                links(chain) => k * (eccentricity[a] + volume[b] / 25) * distance
            end; ordered = true
        )
        r = selfcheck(prob, copies(prob))
        @test r.finite && r.worst < 1.0e-8
    end
    # rules and link-variable updates: on a chain `a` is the predecessor, as in `@link`; on
    # an unordered relationship the cell with the lower number (a condition is not
    # averaged). One MCS, from links of which two have the predecessor with the higher
    # number, (3, 1) and (6, 5).
    function after_one(extra; ordered)
        sys = chain_model(quote end; ordered, extra)
        op = [ownership => zigzag((40, 24)), :chain => MIXED, :y => Y]
        prob = PottsProblem(sys, op, (0, 1))
        return solve(prob, SequentialCPM(; proposal = prob.contact)).u[end]
    end
    linkset(u) = Set(
        (p, q) for (p, q) in MIXED
            if CorePotts.linked(CorePotts.link_store(u.cell, :chain), p, q)
    )
    @testset "@unlink" begin
        unlink = (:(@unlink chain when = y[a] > y[b]),)
        # y of 3, 1, 2, 4, 6, 5 is 2, 1, 4, 8, 5, 3: 3 → 1, 4 → 6 and 6 → 5 go
        @test linkset(after_one(unlink; ordered = true)) == Set([(1, 2), (2, 4)])
        # a = the lower number: (1, 3) stays, (4, 6) goes, (5, 6) stays
        @test linkset(after_one(unlink; ordered = false)) ==
            Set([(3, 1), (1, 2), (2, 4), (6, 5)])
    end
    @testset "a link-variable update" begin
        update = (:(@variables w(chain) = 0.0), :(@after_mcs w ~ y[a]))
        for ordered in (true, false)
            u = after_one(update; ordered)
            S = CorePotts.link_store(u.cell, :chain)
            for (p, q) in MIXED
                want = ordered ? Y[p] : Y[min(p, q)]
                # both stored ends hold the value
                @test u.cell.link_w[CorePotts.link_slot(S, p, q), p] == want
                @test u.cell.link_w[CorePotts.link_slot(S, q, p), q] == want
            end
        end
    end
    # the same when only a fold over the cells reads `a`: a fold in a rule or update reads
    # the link's ends. n(c) = the cells with a larger y: 5, 2, 4, 0, 3, 1 for cells 1:6.
    n = [count(>(Y[c]), Y) for c in 1:6]
    @testset "a fold that reads `a`" begin
        unlink = (:(@unlink chain when = count(y[c] > y[a] for c in cells) >= 3),)
        # predecessors 3, 1, 2, 4, 6 have n = 4, 5, 2, 0, 1: 3 → 1 and 1 → 2 go
        @test linkset(after_one(unlink; ordered = true)) == Set([(2, 4), (4, 6), (6, 5)])
        # lower numbers 1, 1, 2, 4, 5 have n = 5, 5, 2, 0, 3
        @test linkset(after_one(unlink; ordered = false)) == Set([(2, 4), (4, 6)])
        update = (
            :(@variables w(chain) = 0.0),
            :(@after_mcs w ~ count(y[c] > y[a] for c in cells)),
        )
        for ordered in (true, false)
            u = after_one(update; ordered)
            S = CorePotts.link_store(u.cell, :chain)
            for (p, q) in MIXED
                @test u.cell.link_w[CorePotts.link_slot(S, p, q), p] ==
                    n[ordered ? p : min(p, q)]
            end
        end
    end
    # which terms count as symmetric: those keep their code
    @testset "symmetric terms" begin
        for (E, sym) in (
                (:(k * y[a] * distance), false),
                (:(k * (y[a] + y[b]) * distance), true),
                (:(k * y[a] * y[b] * distance), true),
                (:(k * (y[a] - y[b])^2 * distance), true),
                (:(k * (y[a] - y[b]) * distance), false),
            )
            sys = chain_model(Expr(:block, :(links(chain) => $E)))
            e = only(
                e for e in PottsDynamics._p(sys, :energies)
                    if e.domain isa PottsDynamics.EdgeDomain
            )
            @test PottsDynamics._symmetric_ends(e.expr) == sym
        end
    end
end

@testitem "link and angle terms: population folds are snapshots (D-041, D-398)" setup = [
    LinkExactSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    body = quote
        links(chain) => mean(volume for c in cells) / 25 * (distance - 5)^2
        angles(chain) => maximum(eccentricity for c in cells) * curvature^2
    end
    sys = chain_model(body)
    @test !isempty(getfield(mtkcompile(sys), :energy_snapshots))
    prob = PottsProblem(sys, [ownership => zigzag((40, 24)), :chain => LINKS], (0, 4))
    r = selfcheck(prob, copies(prob))
    @test r.finite && r.worst < 1.0e-8
    # a fold that reads the term's own cell is not a snapshot: refused, as in every term
    for body in (
            quote
                links(chain) => sum(volume[c] * (c == a) for c in cells) * distance
            end,
            quote
                angles(chain) => sum(volume[c] * (c == pivot) for c in cells) * curvature
            end,
        )
        e = refusal(body)
        @test says(e, "computed once per MCS", "must not read the current cell")
    end
end

@testitem "link and angle terms: what stays refused (D-398)" setup = [
    LinkExactSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    # an `@on_copy`-written cell variable, as in cell terms
    oncopy = (:(@on_copy y[new] ~ y[old] + 1.0),)
    e = refusal(
        quote
            links(chain) => y[a] * distance
        end; extra = oncopy
    )
    @test says(e, "an energy reads `y`, which this on-copy update writes")
    # copy-varying cell quantities without an after-copy value
    for (body, n) in (
            (
                quote
                    links(chain) => euler[a] * distance
                end, "euler",
            ),
            (
                quote
                    angles(chain) => cluster_volume[pivot] * curvature
                end, "cluster_volume",
            ),
        )
        e = refusal(body)
        @test e isa PottsDynamics.PottsCompileError &&
            occursin("`$n`", sprint(showerror, e))
    end
    # a fixed cell id: ΔH evaluates only the links and triples of the copy's two cells
    for (body, n) in (
            (
                quote
                    links(chain) => eccentricity[3] * distance
                end, "eccentricity",
            ),
            (
                quote
                    links(chain) => volume[2] * distance
                end, "volume",
            ),
            (
                quote
                    angles(chain) => surface[1] * curvature
                end, "surface",
            ),
        )
        e = refusal(body)
        @test says(e, "reads `$n` of a cell that is not one of the term's own cells")
    end
    @test refusal(
        quote
            links(chain) => eccentricity[a] * distance
        end
    ) === nothing
    # random draws: not in a link term, link rule or link update, so the mean of a term's
    # two orders never draws twice
    e = refusal(
        quote
            links(chain) => rand() * distance
        end
    )
    @test says(e, "`rand()` is only available in updates", "not in a link term")
    e = refusal(quote end; extra = (:(@unlink chain when = rand() < 0.5),))
    @test says(e, "`rand()` is only available in updates", "link rule")
    e = refusal(
        quote end; extra = (:(@variables w(chain) = 0.0), :(@after_mcs w ~ rand()))
    )
    @test says(e, "`rand()` is not available in a link update")
end
