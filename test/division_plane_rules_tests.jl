# Division planes from cell state and per rule (W2.4): `along = normal(v)` of a cell vector
# `v`, and rules of one domain with different planes and sides, chosen by the kinds of the
# rules or (when rules share kinds) by the rule that fired. As in
# `division_plane_tests.jl`, every model holds its cells still, so the lifecycle alone
# changes the state. Oracles: the split's geometry (the daughter's offset along the plane's
# normal), the W2.3 forms of the same plane, and single-rule models of each plane (the side
# coin is keyed by the cell, so a rule's daughters equal those of a model with that rule
# alone).

@testsetup module DivisionRulesSetup
using Potts, Test
using Potts: CorePotts

# `along = normal(o)` of a cell vector `o`, or the same plane in another form (`form`)
@potts_model DRNormal begin
    @structural_parameters begin
        dims = (40, 40)
        geometry = Square()
        side = CanonicalSide()
        form = :normal
        c₀ = (20.0, 20.0)
        vt = 25.0
        jc = 4.0
    end
    @kinds medium A
    @variables o(cell)[1:length(dims)] = 0.0
    @lattice Lattice(dims; geometry)
    @energy begin
        cells => 20.0 * (volume - vt)^2
        contacts => jc * (kind != neighbor_kind)
    end
    if form === :normal
        @divide cells(A) when = mcs == 1, along = normal(o), side = side
    elseif form === :vector
        @divide cells(A) when = mcs == 1, along = o, side = side
    elseif form === :normalize
        @divide cells(A) when = mcs == 1, along = normal(normalize(o)), side = side
    elseif form === :radial
        @divide cells(A) when = mcs == 1, along = normal(centroid() .- c₀), side = side
    end
    @sweep Metropolis(; temperature = 1.0e-9)
end

# three rules of one domain on different planes and sides, one per kind (`mode = :rules`),
# or one rule of every kind with the plane and side of rule `mode` (`:a`, `:b`, `:c`)
@potts_model DRKinds begin
    @structural_parameters mode = :rules
    @kinds medium A B C
    @lattice Lattice((40, 40))
    @energy begin
        cells => 20.0 * (volume - 25.0)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    if mode === :rules
        @divide cells(A) when = mcs == 1, along = (1.0, 0.0), side = CanonicalSide()
        @divide cells(B) when = mcs == 1, along = (0.0, 1.0)
        @divide cells(C) when = mcs == 1, along = RandomPlane(), side = CanonicalSide()
    elseif mode === :a
        @divide cells(A, B, C) when = mcs == 1, along = (1.0, 0.0), side = CanonicalSide()
    elseif mode === :b
        @divide cells(A, B, C) when = mcs == 1, along = (0.0, 1.0)
    elseif mode === :c
        @divide cells(A, B, C) when = mcs == 1, along = RandomPlane(),
            side = CanonicalSide()
    end
    @sweep Metropolis(; temperature = 1.0e-9)
end

# rules of one kind (so the rule that fired picks the plane): `f == 1` fires rules 1 and 2
# and takes rule 1's plane; `transitions` adds a transition A => B that fires in the
# division MCS of the cells with `f == 2`, so their rule index `2 + M j` names the
# transition `j = 1` too and only `rule % M` gives the division rule; `mode = :single`: one
# rule, rule 3's plane
@potts_model DRRules begin
    @structural_parameters begin
        mode = :rules
        transitions = false
    end
    @kinds medium A B
    @variables begin
        f(cell) = 0.0
        o(cell)[1:2] = 0.0
        tag(cell) = 0.0
    end
    @lattice Lattice((40, 40))
    @energy begin
        cells => 20.0 * (volume - 25.0)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    if transitions
        @transition cells(A) => B when = (mcs == 1) && (f == 2)
    end
    if mode === :rules
        @divide cells(A) when = (mcs == 1) && (f == 1), along = (1.0, 0.0),
            side = CanonicalSide(), tag => 1.0
        @divide cells(A) when = (mcs == 1) && (f >= 1), along = normal(o),
            side = CanonicalSide(), tag => 2.0
        @divide cells(A) when = (mcs == 1) && (f == 0), along = (1.0, 0.0), tag => 3.0
    else
        @divide cells(A) when = mcs == 1, along = (1.0, 0.0)
    end
    @sweep Metropolis(; temperature = 1.0e-9)
end

# compartment clusters (a cytoplasm root of kind P or Q, a nucleus N) that divide on the
# plane of the root's rule: P on (1, 0), Q on (0, 1); `transitions`: every Q root turns P in
# its division MCS (the root's rule index `2 + M j` with `j = 1`), and still divides on Q's
# plane
@potts_model DRClusters begin
    @structural_parameters transitions = false
    @kinds medium P Q N
    @lattice Lattice((40, 40))
    @energy begin
        cells => 20.0 * (volume - 48.0 * (kind != N) - 16.0 * (kind == N))^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    if transitions
        @transition cells(Q) => P when = mcs == 1
    end
    @divide clusters(P) when = mcs == 1, along = (1.0, 0.0), side = CanonicalSide()
    @divide clusters(Q) when = mcs == 1, along = normal((0.0, 1.0)), side = CanonicalSide()
    @sweep Metropolis(; temperature = 1.0e-9)
end

# compartment clusters (as `DRClusters`) that all divide on a plane read from the
# model-scope variable `g` (#201): the normal `(g, 1 - g)`, written `normal((g, 1 - g))`
# (`form = :normal`), as a plain tuple (`form = :tuple`), or as the numbers of `g = gl`
# (`form = :literal`, the oracle); `form = :site` reads the site variable `u` at site 1,
# the normal `(u[1], 1 - u[1])`
@potts_model DRClusterModel begin
    @structural_parameters begin
        form = :normal
        gl = 0.0
    end
    @kinds medium P Q N
    @variables begin
        g(model) = 0.0
        u(site) = 0.0
    end
    @lattice Lattice((40, 40))
    @energy begin
        cells => 20.0 * (volume - 48.0 * (kind != N) - 16.0 * (kind == N))^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    if form === :normal
        @divide clusters(P, Q) when = mcs == 1, along = normal((g, 1.0 - g)),
            side = CanonicalSide()
    elseif form === :tuple
        @divide clusters(P, Q) when = mcs == 1, along = (g, 1.0 - g),
            side = CanonicalSide()
    elseif form === :literal
        @divide clusters(P, Q) when = mcs == 1, along = (gl, 1.0 - gl),
            side = CanonicalSide()
    elseif form === :site
        @divide clusters(P, Q) when = mcs == 1, along = (u[1], 1.0 - u[1]),
            side = CanonicalSide()
    end
    @sweep Metropolis(; temperature = 1.0e-9)
end

"""
`n` clusters of `DRClusters` on a 40 × 40 lattice: a cytoplasm `c` (an 8 × 8 square, kind
P for odd `c`, else Q) around its nucleus `n + c` (the middle 4 × 4). Returns the
ownership, the kinds and the cluster of each cell.
"""
function dr_cluster_blocks(n)
    σ = zeros(Int32, 40, 40)
    for c in 1:n
        i0, j0 = 2 + 10 * ((c - 1) % 4), 2 + 10 * ((c - 1) ÷ 4)
        σ[i0:(i0 + 7), j0:(j0 + 7)] .= c
        σ[(i0 + 2):(i0 + 5), (j0 + 2):(j0 + 5)] .= n + c
    end
    kinds = [[isodd(c) ? :P : :Q for c in 1:n]; fill(:N, n)]
    return σ, kinds, [1:n; 1:n]
end

"""The problem of `sys` on ownership `σ` with the kinds `kinds`; `u` sets cell columns."""
function dr_problem(sys, σ, kinds; T = Float64, seed = 1, u = (), tspan = (0, 2))
    n = length(kinds)
    return PottsProblem(
        sys, [ownership => σ, kind => kinds, u...], tspan; T, seed, capacity = 2n
    )
end

"""
The state after the divisions of MCS 1 of `prob` by `alg` (`m` cells before), with the
parent of each daughter `m + 1:2m` and the mean offset of its sites from the parent's
centroid (before the division) along each axis.
"""
function dr_split(prob, σ, m, alg; kw...)
    u = solve(prob, alg; saveat = 1, kw...).u[end]
    own = Array(u.ownership)
    parents = Int[]
    offsets = NTuple{ndims(σ), Float64}[]
    for d in (m + 1):(2m)
        is = findall(==(Int32(d)), own)
        isempty(is) && continue
        c = Int(σ[first(is)])
        push!(parents, c)
        js = findall(==(c), σ)
        push!(
            offsets,
            ntuple(
                k -> sum(i -> i[k], is) / length(is) - sum(i -> i[k], js) / length(js),
                ndims(σ)
            )
        )
    end
    return u, parents, offsets
end

"""The ownership of `u` at the sites that the cells `cs` own in `σ`."""
dr_sites(u, σ, cs) = Array(u.ownership)[in(cs).(σ)]

"""Per cell `c` of `n`: `f = c % 4`, and `o = e₁` when `f == 3`, else `e₂`."""
dr_rule_state(n) = (
    :f => Float64[c % 4 for c in 1:n],
    :o_1 => Float64[c % 4 == 3 for c in 1:n], :o_2 => Float64[c % 4 != 3 for c in 1:n],
)

const DR_ALGS = (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

export DRNormal, DRKinds, DRRules, DRClusters, DRClusterModel, dr_cluster_blocks,
    dr_problem, dr_split, dr_sites, dr_rule_state, DR_ALGS
end

@testitem "division plane: along = normal(v) of a cell vector (square, hex, 3D)" setup = [
    DivisionPlaneSetup, DivisionRulesSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    # (lattice, the axes of the normals, cells, the daughter's volume)
    cases = (
        ("square", (; dims = (40, 40)), (1, 2), 36, 10),
        ("hex", (; dims = (40, 40), geometry = Hexagonal()), (2, 2), 36, 10),
        ("3D", (; dims = (26, 26, 8), vt = 125.0, jc = 0.5), (1, 3), 16, 50),
    )
    @testset "$lat, $(nameof(typeof(alg)))" for (lat, kw, ks, n, vd) in cases,
            alg in DR_ALGS

        N = length(kw.dims)
        σ = dp_blocks(kw.dims, n)
        # cell c's normal: the axis ks[1] (odd c) or ks[2] (even c)
        k(c) = isodd(c) ? ks[1] : ks[2]
        u0 = Tuple(Symbol(:o_, q) => Float64[k(c) == q for c in 1:n] for q in 1:N)
        prob = dr_problem(DRNormal(; name = :dr, kw...), σ, fill(:A, n); u = u0)
        u, parents, offs = dr_split(prob, σ, n, alg)
        vp = count(==(1), σ) - vd
        @test sort(parents) == 1:n
        @test Array(u.cell.volume)[1:(2n)] == [fill(vp, n); fill(vd, n)]
        # CanonicalSide: each daughter on the side its own cell's normal points to
        for (c, o) in zip(parents, offs)
            @test o[k(c)] > 0 && all(q -> q == k(c) || abs(o[q]) < 1.0e-12, 1:N)
        end
        # oracle: the vector itself (W2.3), and its normalized form
        for form in (:vector, :normalize)
            sys = DRNormal(; name = :dr, form, kw...)
            w = dr_split(dr_problem(sys, σ, fill(:A, n); u = u0), σ, n, alg)[1]
            @test Array(w.ownership) == Array(u.ownership)
        end
        # RandomSide: the same split with W2.3's coin (`along = o` with RandomSide)
        for seed in 1:2
            r = DRNormal(; name = :dr, side = RandomSide(), kw...)
            rv = DRNormal(; name = :dr, side = RandomSide(), form = :vector, kw...)
            ur = dr_split(dr_problem(r, σ, fill(:A, n); u = u0, seed), σ, n, alg)[1]
            uv = dr_split(dr_problem(rv, σ, fill(:A, n); u = u0, seed), σ, n, alg)[1]
            @test Array(ur.ownership) == Array(uv.ownership)
            @test Array(ur.cell.volume)[1:(2n)] == [fill(vp, n); fill(vd, n)]
        end
    end
end

@testitem "division plane: normal(v) on a hex lattice, in Cartesian coordinates" setup = [
    DivisionPlaneSetup, DivisionRulesSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    n = 36
    σ = dp_blocks((40, 40), n)
    # odd cells: e₁, whose plane in the embedded (Cartesian) coordinates is not an axial
    # plane i = const; even cells: an oblique normal
    θ = 0.3
    nrm(c) = isodd(c) ? (1.0, 0.0) : (cos(θ), sin(θ))
    u0 = (:o_1 => [nrm(c)[1] for c in 1:n], :o_2 => [nrm(c)[2] for c in 1:n])
    sys = DRNormal(; name = :dr, geometry = Hexagonal())
    # the oracle: site (i, j) of cell c goes to the daughter when its offset from the
    # centroid, embedded as (a + b / 2, b √3 / 2), points along the normal (CanonicalSide)
    function daughter_side(c, is, x)
        ī, j̄ = sum(i -> i[1], is) / length(is), sum(i -> i[2], is) / length(is)
        a, b = x[1] - ī, x[2] - j̄
        return (a + b / 2) * nrm(c)[1] + (b * sqrt(3) / 2) * nrm(c)[2] > 1.0e-9
    end
    @testset "$(nameof(typeof(alg)))" for alg in DR_ALGS
        u = dr_split(dr_problem(sys, σ, fill(:A, n); u = u0), σ, n, alg)[1]
        own = Array(u.ownership)
        for c in 1:n
            is = findall(==(c), σ)
            moved = [own[i] != c for i in is]
            @test moved == [daughter_side(c, is, i) for i in is]
            @test length(unique(own[is][moved])) == 1
            # e₁ in Cartesian coordinates: 11 of the 25 sites (an axial split takes 10)
            isodd(c) && @test count(moved) == 11
        end
    end
end

@testitem "division plane: normal(v) of the centroid; zero and tiny normals" setup = [
    DivisionPlaneSetup, DivisionRulesSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    n = 36
    σ = dp_blocks((40, 40), n)
    c₀ = (20.0, 20.0)
    @testset "$(nameof(typeof(alg)))" for alg in DR_ALGS
        # a radial plane: each daughter takes the half away from c₀
        prob = dr_problem(DRNormal(; name = :dr, form = :radial, c₀), σ, fill(:A, n))
        u, parents, offs = dr_split(prob, σ, n, alg)
        @test sort(parents) == 1:n
        for (c, o) in zip(parents, offs)
            js = findall(==(c), σ)
            x = ntuple(q -> sum(i -> i[q], js) / length(js) - c₀[q], 2)
            @test o[1] * x[1] + o[2] * x[2] > 0
        end
        # a zero normal skips the division (D-385): no slot, not counted in `divisions` or
        # `empty_daughters`, counted in `zero_normal_skips`; a tiny normal splits as the
        # unit one (exactly zero is the only skip: the tie rule scales with the normal)
        for T in (Float64, Float32)
            o₁ = [c % 3 == 0 ? 0.0 : c % 3 == 1 ? 1.0e-20 : 1.0 for c in 1:n]
            u0 = (:o_1 => o₁, :o_2 => zeros(n))
            sys = DRNormal(; name = :dr)
            prob = dr_problem(sys, σ, fill(:A, n); T, u = u0)
            integ = init(prob, alg; save_start = false)
            step!(integ)
            @test_logs (:warn, r"zero vector") step!(integ)
            u = current_state(integ)
            vol = Array(u.cell.volume)
            zero_cells = [c for c in 1:n if c % 3 == 0]
            cut = setdiff(1:n, zero_cells)
            s = integ.stats.lifecycle
            @test vol[zero_cells] == fill(25, length(zero_cells))
            @test s.zero_normal_skips == length(zero_cells)
            # negative control of D-384's counted empty slot: none now
            @test s.empty_daughters == 0
            @test s.divisions == length(cut)
            # the skipped divisions took no slot: the daughters fill n + 1 : n + |cut|
            @test count(>(0), vol) == n + length(cut)
            @test all(>(0), vol[(n + 1):(n + length(cut))])
            own = Array(u.ownership)
            for c in cut
                is = findall(==(c), σ)
                # the daughter takes the columns i > middle; the middle stays
                @test count(i -> own[i] != c, is) == 10
                i0 = minimum(i -> i[1], is)
                @test all(i -> own[i] == c, filter(i -> i[1] <= i0 + 2, is))
            end
        end
    end
end

@testsetup module DivisionSkipSetup
using Potts, Test
# a division at `when` on `normal(o)` with state rules and a daughter kind; with
# `retry = true` every cell tries to divide from MCS 1 until it has (`tag == 0`), on the
# normal `(o_1 + [mcs ≥ 3], o_2)`, so a cell with `o = 0` divides at MCS 3, after two
# skips; with `transition = true` every cell also turns B at MCS 1
@potts_model DRSkip begin
    @structural_parameters begin
        retry = false
        transition = false
    end
    @kinds medium A B C
    @variables begin
        o(cell)[1:2] = 0.0
        m(cell) = 1.0
        q(cell) = 0.0
        tag(cell) = 0.0
    end
    @lattice Lattice((40, 40))
    @energy begin
        cells => 20.0 * (volume - 25.0)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    if transition
        @transition cells(A) => B when = mcs == 1
    end
    if retry
        @divide cells(A, B) when = (mcs >= 1) && (tag == 0),
            along = normal((o[1] + ifelse(mcs >= 3, 1.0, 0.0), o[2])),
            side = CanonicalSide(),
            m => Split(), q => 7.0, tag => 1.0, kind => C
    else
        @divide cells(A, B) when = mcs == 1, along = normal(o), side = CanonicalSide(),
            m => Split(), q => 7.0, tag => 1.0, kind => C
    end
    @sweep Metropolis(; temperature = 1.0e-9)
end
const SKIP_ALGS = (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))
export DRSkip, SKIP_ALGS
end

@testitem "division plane: a zero normal skips the division and its state rules" setup = [
    DivisionPlaneSetup, DivisionRulesSetup, DivisionSkipSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    n = 36
    σ = dp_blocks((40, 40), n)
    # o = 0 (c % 3 == 0) or e₁, in Float64 and Float32
    o₁ = [c % 3 == 0 ? 0.0 : 1.0 for c in 1:n]
    zc = [c for c in 1:n if c % 3 == 0]
    cut = setdiff(1:n, zc)
    @testset "$(nameof(typeof(alg))) ($T), transition = $tr" for alg in SKIP_ALGS,
            T in (Float64, Float32), tr in (false, true)

        u0 = [ownership => σ, kind => fill(:A, n), :o_1 => o₁, :o_2 => zeros(n)]
        sys = DRSkip(; name = :s, transition = tr)
        prob = PottsProblem(sys, u0, (0, 2); T, capacity = 2n)
        integ = init(prob, alg; save_start = false)
        step!(integ)
        step!(integ)
        u = current_state(integ)
        vol, m, q, tag, k =
            Array.((u.cell.volume, u.cell.m, u.cell.q, u.cell.tag, u.cell.kind))
        s = integ.stats.lifecycle
        @test s.zero_normal_skips == length(zc)
        @test s.divisions == length(cut) && s.empty_daughters == 0
        # no state rule ran on a skipped cell: `m`, `q`, `tag` keep their values
        # (D-384 halved `m` and set `q`: the negative control)
        @test m[zc] == ones(length(zc)) && q[zc] == zeros(length(zc))
        @test tag[zc] == zeros(length(zc))
        @test all(c -> all(==(Int32(c)), Array(u.ownership)[σ .== c]), zc)
        # no slot: the n + |cut| live cells are 1 : n + |cut|
        @test findall(>(0), vol) == 1:(n + length(cut))
        # a transition in the division MCS still runs on a skipped cell
        @test s.transitions == (tr ? n : 0)
        @test k[zc] == fill(tr ? 2 : 1, length(zc))
        # control: a unit normal splits, runs the rules, and the daughter is of kind C
        @test m[cut] == fill(0.5, length(cut)) && q[cut] == fill(7.0, length(cut))
        @test k[(n + 1):(n + length(cut))] == fill(3, length(cut))
    end
end

@testitem "division plane: a skipped division divides in a later MCS; one warning" setup = [
    DivisionPlaneSetup, DivisionRulesSetup, DivisionSkipSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    n = 36
    σ = dp_blocks((40, 40), n)
    o₁ = [c % 3 == 0 ? 0.0 : 1.0 for c in 1:n]
    zc = [c for c in 1:n if c % 3 == 0]
    @testset "$(nameof(typeof(alg))) ($T)" for alg in SKIP_ALGS, T in (Float64, Float32)
        u0 = [ownership => σ, kind => fill(:A, n), :o_1 => o₁, :o_2 => zeros(n)]
        prob = PottsProblem(DRSkip(; name = :s, retry = true), u0, (0, 5); T, capacity = 2n)
        # the zero cells skip at MCS 1 and 2 (one warning for the solve), then divide
        sol = @test_logs (:warn, r"zero vector") solve(prob, alg; saveat = 5)
        s = sol.stats.lifecycle
        @test s.zero_normal_skips == 2 * length(zc)
        @test s.divisions == n && s.empty_daughters == 0
        u = sol.u[end]
        vol, m, tag = Array.((u.cell.volume, u.cell.m, u.cell.tag))
        # (the daughters grow back toward the target volume after MCS 3)
        @test count(>(0), vol) == 2n
        # every cell divided once (D-384 gave the zero cells an empty daughter at MCS 1,
        # with `tag => 1`, so they never divided: the negative control)
        @test m[1:(2n)] == fill(0.5, 2n) && tag[1:(2n)] == ones(2n)
        own = Array(u.ownership)
        @test all(c -> 0 < count(==(Int32(c)), own) < 25, zc)
        # a second solve warns again (once per solve)
        @test_logs (:warn, r"zero vector") solve(prob, alg; saveat = 5)
    end
end

@testitem "division plane: a NaN or Inf normal fails the run with a typed error" setup = [
    DivisionPlaneSetup, DivisionRulesSetup, DivisionSkipSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    using Potts: CorePotts
    n = 36
    σ = dp_blocks((40, 40), n)
    @testset "$(nameof(typeof(alg))) ($T), $bad" for alg in SKIP_ALGS,
            T in (Float64, Float32), bad in (NaN, Inf, -Inf)

        # three cells with a bad component, the others e₁
        o₂ = [c in (4, 9, 20) ? bad : 0.0 for c in 1:n]
        u0 = [ownership => σ, kind => fill(:A, n), :o_1 => ones(n), :o_2 => o₂]
        prob = PottsProblem(DRSkip(; name = :s), u0, (0, 3); T, capacity = 2n)
        integ = init(prob, alg; save_start = false)
        step!(integ)
        # on the CPU the error comes in the MCS of the division
        err = try
            step!(integ)
            nothing
        catch e
            e
        end
        @test err isa CorePotts.DivisionNormalError
        @test err.divisions == 3 && err.t == 1
        @test occursin("NaN or ±Inf", sprint(showerror, err))
        # the bad divisions took no slot and ran no rule
        u = current_state(integ)
        vol, m = Array(u.cell.volume), Array(u.cell.m)
        @test vol[[4, 9, 20]] == fill(25, 3) && m[[4, 9, 20]] == ones(3)
        @test count(>(0), vol) == 2n - 3
        # solve throws it too; control: finite normals run through
        @test_throws CorePotts.DivisionNormalError solve(prob, alg)
        good = [ownership => σ, kind => fill(:A, n), :o_1 => ones(n), :o_2 => zeros(n)]
        sol = solve(PottsProblem(DRSkip(; name = :s), good, (0, 3); T, capacity = 2n), alg)
        @test sol.stats.lifecycle.divisions == n
    end
end

@testitem "division plane: a zero cluster normal skips the cluster division" setup = [
    DivisionRulesSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    # P clusters divide on (1, 0); a Q cluster whose root has `fire = 1` divides on
    # normal(o) of the root, here 0, so it is skipped. The nuclei N have their own
    # `cells(N)` division on normal(o) of the nucleus.
    @potts_model DRClusterSkip begin
        @kinds medium P Q N
        @variables begin
            o(cell)[1:2] = 0.0
            fire(cell) = 0.0
        end
        @lattice Lattice((40, 40))
        @energy begin
            cells => 20.0 * (volume - 48.0 * (kind != N) - 16.0 * (kind == N))^2
            contacts => 4.0 * (kind != neighbor_kind)
        end
        @divide clusters(P) when = mcs == 1, along = (1.0, 0.0), side = CanonicalSide()
        @divide clusters(Q) when = (mcs == 1) && (fire > 0.5), along = normal(o),
            side = CanonicalSide()
        @divide cells(N) when = mcs == 1, along = normal(o), side = CanonicalSide()
        @sweep Metropolis(; temperature = 1.0e-9)
    end
    n = 16
    σ, kinds, cl = dr_cluster_blocks(n)
    nP = count(isodd, 1:n)
    # Q clusters (even c): the root fires when c % 4 == 2 (a skipped cluster division);
    # otherwise the cluster does not divide and its nucleus divides by its own rule
    fires(c) = c % 4 == 2
    # the nucleus n + c: o = (0, 1), except the nuclei of P clusters and those of the
    # quiet Q clusters with c % 8 == 0, whose o = 0
    own_split(c) = iseven(c) && (fires(c) || c % 8 == 4)
    skipped = [c for c in 1:n if fires(c)]
    quiet_split = [c for c in 1:n if iseven(c) && !fires(c) && own_split(c)]
    quiet_zero = [c for c in 1:n if iseven(c) && !fires(c) && !own_split(c)]
    o₂ = [c > n && own_split(c - n) ? 1.0 : 0.0 for c in 1:(2n)]
    fire = [c <= n && fires(c) ? 1.0 : 0.0 for c in 1:(2n)]
    @testset "$(nameof(typeof(alg))) ($T)" for alg in DR_ALGS, T in (Float64, Float32)
        prob = PottsProblem(
            DRClusterSkip(; name = :dr),
            [ownership => σ, kind => kinds, cluster => cl, :o_2 => o₂, :fire => fire],
            (0, 2); T, capacity = 4n
        )
        integ = init(prob, alg; save_start = false)
        step!(integ)
        @test_logs (:warn, r"zero vector") step!(integ)
        u = current_state(integ)
        s = integ.stats.lifecycle
        # one skip per skipped cluster, at its root, and one per quiet-cluster nucleus
        # with a zero normal (its own division, in the count); not the yielding P nuclei
        @test s.zero_normal_skips == length(skipped) + length(quiet_zero)
        # a P cluster divides with both members; a skipped Q cluster claims its nucleus,
        # which does not divide although its own normal is (0, 1) (maintainer ruling
        # 2026-12-09; the negative control: a member division here would make a
        # binucleate cell); a quiet Q cluster's nucleus divides by its own rule
        @test s.divisions == 2nP + length(quiet_split)
        @test s.empty_daughters == 0 && s.deferred == 0
        vol, own = Array(u.cell.volume), Array(u.ownership)
        @test findall(>(0), vol) == 1:(2n + 2nP + length(quiet_split))
        for c in 1:n
            iseven(c) || continue
            # every Q cytoplasm keeps its sites; only a quiet cluster's nucleus with a
            # nonzero normal splits
            @test count(==(Int32(c)), own) == count(==(c), σ)
            k = count(==(Int32(n + c)), own)
            @test c in quiet_split ? k < count(==(n + c), σ) : k == count(==(n + c), σ)
        end
    end
end

@testitem "division plane: rules of one domain, a plane and side per kind" setup = [
    DivisionPlaneSetup, DivisionRulesSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    n = 36
    σ = dp_blocks((40, 40), n)
    kinds = [(:A, :B, :C)[1 + (c - 1) % 3] for c in 1:n]
    cells_of(k) = [c for c in 1:n if kinds[c] === k]
    @testset "$(nameof(typeof(alg)))" for alg in DR_ALGS
        flips = Bool[]
        for seed in 1:4
            prob = dr_problem(DRKinds(; name = :dr), σ, kinds; seed)
            u, parents, offs = dr_split(prob, σ, n, alg)
            @test sort(parents) == 1:n
            @test count(>(0), Array(u.cell.volume)) == 2n
            # A: (1, 0), the side it points to; B: (0, 1), a random side
            for (c, o) in zip(parents, offs)
                kinds[c] === :A && @test o[1] > 0 && abs(o[2]) < 1.0e-12
                kinds[c] === :B && @test abs(o[2]) > 0.5 && abs(o[1]) < 1.0e-12
                kinds[c] === :B && push!(flips, o[2] < 0)
            end
            # oracle: each kind's sites as in the model of its rule alone
            for (mode, k) in ((:a, :A), (:b, :B), (:c, :C))
                single = dr_problem(DRKinds(; name = :dr, mode), σ, kinds; seed)
                w = dr_split(single, σ, n, alg)
                @test dr_sites(u, σ, cells_of(k)) == dr_sites(w[1], σ, cells_of(k))
            end
        end
        @test any(flips) && !all(flips)
    end
end

@testitem "division plane: rules of one kind, the plane of the rule that fired" setup = [
    DivisionPlaneSetup, DivisionRulesSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    n = 36
    σ = dp_blocks((40, 40), n)
    st = dr_rule_state(n)
    f(c) = c % 4
    @testset "$(nameof(typeof(alg))), transitions = $tr" for alg in DR_ALGS,
            tr in (false, true)

        flips = Bool[]
        for seed in 1:4
            sys = DRRules(; name = :dr, transitions = tr)
            prob = dr_problem(sys, σ, fill(:A, n); u = st, seed)
            u, parents, offs = dr_split(prob, σ, n, alg)
            @test sort(parents) == 1:n
            @test count(>(0), Array(u.cell.volume)) == 2n
            for (c, o) in zip(parents, offs)
                # f = 1 fires rules 1 and 2 and takes rule 1's plane (1, 0), not its
                # o = (0, 1); f = 2: o = (0, 1); f = 3: o = (1, 0); f = 0: (1, 0) on a
                # random side
                k = f(c) == 2 ? 2 : 1
                @test abs(o[k]) > 0.5 && abs(o[3 - k]) < 1.0e-12
                f(c) == 0 ? push!(flips, o[1] < 0) : @test o[k] > 0
            end
            # the daughter state rules of the rule that fired, also for the cells that
            # transition in the division MCS (f = 2: the rule index 2 + M)
            tag = Array(u.cell.tag)
            @test tag[1:n] == [(3.0, 1.0, 2.0, 2.0)[f(c) + 1] for c in 1:n]
            # with transitions, the cells with f = 2 and their daughters are of kind B
            kd = Array(u.cell.kind)
            moved = [c for c in 1:n if tr && f(c) == 2]
            @test kd[1:n] == [c in moved ? 2 : 1 for c in 1:n]
            @test count(==(2), kd[1:(2n)]) == 2 * length(moved)
            # oracle: rule 3's cells as in the model of its rule alone (the same coin)
            single = DRRules(; name = :dr, transitions = tr, mode = :single)
            w = dr_split(dr_problem(single, σ, fill(:A, n); u = st, seed), σ, n, alg)[1]
            zero_f = [c for c in 1:n if f(c) == 0]
            @test dr_sites(u, σ, zero_f) == dr_sites(w, σ, zero_f)
        end
        @test any(flips) && !all(flips)
    end
end

@testitem "division plane: cluster rules on the plane of the root's rule" setup = [
    DivisionRulesSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    n = 16
    σ, kinds, cl = dr_cluster_blocks(n)
    m = 2n
    @testset "$(nameof(typeof(alg))), transitions = $tr" for alg in DR_ALGS,
            tr in (false, true)

        prob = PottsProblem(
            DRClusters(; name = :dr, transitions = tr),
            [ownership => σ, kind => kinds, cluster => cl], (0, 2); capacity = 2m
        )
        u, parents, offs = dr_split(prob, σ, m, alg)
        @test sort(parents) == 1:m
        # every member of a P cluster splits on (1, 0), of a Q cluster on (0, 1), through
        # the cluster centroid (also the member's own centroid here)
        for (c, o) in zip(parents, offs)
            r = cl[c]
            k = isodd(r) ? 1 : 2
            @test o[k] > 0 && abs(o[3 - k]) < 1.0e-12
        end
        # with transitions every Q root turned P (both halves), yet split on Q's plane
        kd = Array(u.cell.kind)
        @test count(==(1), kd) == (tr ? 2n : n) && count(==(2), kd) == (tr ? 0 : n)
        @test count(==(3), kd) == 2n
    end
end

@testitem "division plane: a cluster plane reads a model-scope variable" setup = [
    DivisionRulesSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    # #201: `along` of a `clusters(…)` rule reads `g(model)`, the normal `(g, 1 - g)`, or
    # the site variable `u` at site 1 (a cell rule's `along` reads both)
    n = 16
    σ, kinds, cl = dr_cluster_blocks(n)
    m = 2n
    model_split(sys, T, alg; u = ()) = dr_split(
        PottsProblem(
            sys, [ownership => σ, kind => kinds, cluster => cl, u...], (0, 2);
            T, capacity = 2m
        ), σ, m, alg
    )
    @testset "$(nameof(typeof(alg))) ($T), $form" for alg in DR_ALGS,
            T in (Float64, Float32), form in (:normal, :tuple, :site)

        owns = map((0.0, 1.0)) do g
            sys = DRClusterModel(; name = :dr, form)
            u0 = form === :site ? (:u => [i == 1 ? g : 0.0 for i in 1:40, _ in 1:40],) :
                (:g => g,)
            u, parents, offs = model_split(sys, T, alg; u = u0)
            @test sort(parents) == 1:m
            # g = 0: every member splits on (0, 1); g = 1: on (1, 0)
            k = g == 0 ? 2 : 1
            for o in offs
                @test o[k] > 0 && abs(o[3 - k]) < 1.0e-12
            end
            # the oracle: the same plane written as numbers
            lit, _, _ = model_split(
                DRClusterModel(; name = :dr, form = :literal, gl = g), T, alg
            )
            @test Array(u.ownership) == Array(lit.ownership)
            return Array(u.ownership)
        end
        # the effect control: g changes the split
        @test owns[1] != owns[2]
    end
end

@testitem "division plane: refusals of normal(v)" setup = [
    DivisionRulesSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    @potts_model DRBad begin
        @structural_parameters what = :components
        @kinds medium A
        @variables begin
            o(cell)[1:2] = 0.0
            partner(cell)::CellRef
        end
        @lattice Lattice(what === :components ? (12, 12, 6) : (12, 12))
        @energy cells => (volume - 9.0)^2
        if what === :components
            @divide cells(A) when = mcs == 1, along = normal(o)
        elseif what === :daughter
            @divide cells(A) when = mcs == 1, along = normal((1.0 * daughter, 0.0))
        elseif what === :zero
            @divide cells(A) when = mcs == 1, along = normal((0.0, 0.0))
        elseif what === :ref
            @divide cells(A) when = mcs == 1,
                along = normal((ifelse(alive(partner), 1.0, 0.0), 1.0))
        elseif what === :scalar
            @divide cells(A) when = mcs == 1, along = normal(1.0)
        elseif what === :none
            @divide cells(A) when = mcs == 1, along = normal()
        elseif what === :two
            @divide cells(A) when = mcs == 1, along = normal(o, o)
        end
        @sweep Metropolis(; temperature = 1.0)
    end
    # compile refusals: the plane's components are checked as any `along` vector's
    for (what, token) in (
            (:components, "components"), (:daughter, "daughter"), (:zero, "zero"),
            (:ref, "cell_alive"),
        )
        sys = DRBad(; name = :b, what)
        @test_throws Potts.PottsCompileError mtkcompile(sys)
        @test_throws token mtkcompile(sys)
    end
    # construction refusals: normal(v) takes one vector
    for what in (:scalar, :none, :two)
        @test_throws ArgumentError DRBad(; name = :b, what)
        @test_throws "normal(v)" DRBad(; name = :b, what)
    end
end

@testitem "division plane rules: warm MCSs allocate nothing more; step! is stable" setup = [
    DivisionPlaneSetup, DivisionRulesSetup,
] tags = [:potts, :qa] begin
    using Potts, JET
    using Potts: CorePotts
    n = 36
    σ = dp_blocks((40, 40), n)
    kinds = [(:A, :B, :C)[1 + (c - 1) % 3] for c in 1:n]
    st = dr_rule_state(n)
    As = fill(:A, n)
    @testset "$(nameof(typeof(alg))) ($T)" for alg in DR_ALGS, T in (Float64, Float32)
        tspan = (0, 4)
        base, _ = dp_warm_allocated(dp_problem(DPSide(; name = :dp), σ, n; T, tspan), alg)
        for prob in (
                dr_problem(DRKinds(; name = :dr), σ, kinds; T, tspan),
                dr_problem(DRRules(; name = :dr), σ, As; T, u = st, tspan),
                dr_problem(
                    DRRules(; name = :dr, transitions = true), σ, As; T, u = st, tspan
                ),
                dr_problem(
                    DRNormal(; name = :dr, side = RandomSide()), σ, As;
                    T, u = (:o_1 => ones(n),), tspan
                ),
            )
            bytes, integ = dp_warm_allocated(prob, alg)
            # the divisions ran in the measured MCSs
            @test integ.stats.lifecycle.divisions == n
            # the division MCS allocates what a fixed plane's does; the other MCSs nothing
            @test bytes == base
            Base.JLOptions().check_bounds == 1 || @test bytes[[1, 3, 4]] == zeros(Int, 3)
            @test_opt target_modules = (CorePotts, Potts) step!(integ)
        end
        # a cluster plane that reads a model-scope variable (#201) allocates what a fixed
        # cluster plane does
        σc, kc, cl = dr_cluster_blocks(16)
        cprob(sys; u = ()) = PottsProblem(
            sys, [ownership => σc, kind => kc, cluster => cl, u...], tspan;
            T, capacity = 64
        )
        cbase, _ = dp_warm_allocated(cprob(DRClusters(; name = :dr)), alg)
        bytes, integ = dp_warm_allocated(
            cprob(DRClusterModel(; name = :dr); u = (:g => 0.3,)), alg
        )
        @test integ.stats.lifecycle.divisions == 32
        @test bytes == cbase
        Base.JLOptions().check_bounds == 1 || @test bytes[[1, 3, 4]] == zeros(Int, 3)
        @test_opt target_modules = (CorePotts, Potts) step!(integ)
    end
end

@testitem "division plane rules on the device (Float32)" setup = [
    GpuSetup, DivisionPlaneSetup, DivisionRulesSetup,
] tags = [:potts, :gpu, :device] begin
    using Potts
    backend = PottsDevices.device_backend()
    alg = CheckerboardCPM(; proposal = Moore(1))
    n = 36
    σ = dp_blocks((40, 40), n)
    kinds = [(:A, :B, :C)[1 + (c - 1) % 3] for c in 1:n]
    As = fill(:A, n)
    # normals with no site within rounding of the plane (see the W2.3 device item)
    o = (
        :o_1 => Float32[isodd(c) ? 1 : cos(0.3f0) for c in 1:n],
        :o_2 => Float32[isodd(c) ? 0 : sin(0.3f0) for c in 1:n],
    )
    # (problem, the cells whose sites must match: the C cells' RandomPlane may split a
    # near tie differently on the device)
    T = Float32
    st = dr_rule_state(n)
    cases = (
        (dr_problem(DRNormal(; name = :dr, side = RandomSide()), σ, As; T, u = o), 1:n),
        (dr_problem(DRKinds(; name = :dr), σ, kinds; T), findall(!=(:C), kinds)),
        (dr_problem(DRRules(; name = :dr), σ, As; T, u = st), 1:n),
        (dr_problem(DRRules(; name = :dr, transitions = true), σ, As; T, u = st), 1:n),
    )
    for (prob, cs) in cases
        gpu = solve(prob, alg; backend, saveat = 1).u[end]
        cpu = solve(prob, alg; saveat = 1).u[end]
        @test dr_sites(gpu, σ, cs) == dr_sites(cpu, σ, cs)
        vol = Array(gpu.cell.volume)
        @test count(>(0), vol) == 2n && sum(vol) == 25n
        hasproperty(cpu.cell, :tag) && @test Array(gpu.cell.tag) == Array(cpu.cell.tag)
    end
    # zero and tiny normals (o₁ = 0, 1e-20, 1 by c % 3): a zero normal skips the division
    # (no slot; D-385) and a tiny one splits as the unit one, on the device as on the CPU
    o₁ = Float32[c % 3 == 0 ? 0 : c % 3 == 1 ? 1.0f-20 : 1 for c in 1:n]
    prob = dr_problem(
        DRNormal(; name = :dr), σ, As; T, u = (:o_1 => o₁, :o_2 => zeros(Float32, n))
    )
    ends = map((backend, nothing)) do b
        integ = b === nothing ? init(prob, alg; save_start = false) :
            init(prob, alg; backend = b, save_start = false)
        step!(integ)
        step!(integ)
        u = current_state(integ)
        return u, integ.stats.lifecycle
    end
    (gpu, sg), (cpu, sc) = ends
    nz = count(c -> c % 3 == 0, 1:n)
    @test sg.zero_normal_skips == sc.zero_normal_skips == nz
    @test sg.empty_daughters == sc.empty_daughters == 0
    @test sg.divisions == sc.divisions == n - nz
    @test Array(gpu.ownership) == Array(cpu.ownership)
    @test Array(gpu.cell.volume) == Array(cpu.cell.volume)
    @test count(>(0), Array(gpu.cell.volume)) == 2n - nz
    # a NaN or Inf component fails the device run at its next host read point (the end of
    # solve)
    for x in (NaN32, Inf32)
        o₂ = Float32[c == 5 ? x : 0 for c in 1:n]
        u_bad = (:o_1 => ones(Float32, n), :o_2 => o₂)
        bad = dr_problem(DRNormal(; name = :dr), σ, As; T, u = u_bad)
        @test_throws Potts.CorePotts.DivisionNormalError solve(
            bad, alg; backend, saveat = 1
        )
    end
    # a zero cluster normal skips the cluster division (Q clusters: normal(o) of the
    # root, here 0) and its members do not divide by their own rules, as on the CPU
    σs, ks, cls = dr_cluster_blocks(16)
    @potts_model DRClusterSkipDev begin
        @kinds medium P Q N
        @variables o(cell)[1:2] = 0.0
        @lattice Lattice((40, 40))
        @energy begin
            cells => 20.0 * (volume - 48.0 * (kind != N) - 16.0 * (kind == N))^2
            contacts => 4.0 * (kind != neighbor_kind)
        end
        @divide clusters(P) when = mcs == 1, along = (1.0, 0.0), side = CanonicalSide()
        @divide clusters(Q) when = mcs == 1, along = normal(o), side = CanonicalSide()
        @divide cells(N) when = mcs == 1, along = (0.0, 1.0), side = CanonicalSide()
        @sweep Metropolis(; temperature = 1.0e-9)
    end
    probc = PottsProblem(
        DRClusterSkipDev(; name = :dr), [ownership => σs, kind => ks, cluster => cls],
        (0, 2); T = Float32, capacity = 64
    )
    gpu = solve(probc, alg; backend, saveat = 1)
    cpu = solve(probc, alg; saveat = 1)
    @test Array(gpu.u[end].ownership) == Array(cpu.u[end].ownership)
    sg, sc = gpu.stats.lifecycle, cpu.stats.lifecycle
    # the 8 Q clusters are skipped at their roots and claim their nuclei (no division)
    @test sg.zero_normal_skips == sc.zero_normal_skips == 8
    @test sg.divisions == sc.divisions == 2 * 8
    # a cluster plane that reads a model-scope variable (#201): g = 0 splits on (0, 1),
    # g = 1 on (1, 0), on the device as on the CPU
    σm, km, clm = dr_cluster_blocks(16)
    for form in (:normal, :tuple)
        owns = map((0.0f0, 1.0f0)) do g
            prob = PottsProblem(
                DRClusterModel(; name = :dr, form),
                [ownership => σm, kind => km, cluster => clm, :g => g], (0, 2);
                T = Float32, capacity = 64
            )
            gpu = solve(prob, alg; backend, saveat = 1)
            cpu = solve(prob, alg; saveat = 1)
            @test Array(gpu.u[end].ownership) == Array(cpu.u[end].ownership)
            @test gpu.stats.lifecycle.divisions == cpu.stats.lifecycle.divisions == 32
            return Array(gpu.u[end].ownership)
        end
        @test owns[1] != owns[2]
    end
    # cluster rules on two planes
    σc, kc, cl = dr_cluster_blocks(16)
    for tr in (false, true)
        prob = PottsProblem(
            DRClusters(; name = :dr, transitions = tr),
            [ownership => σc, kind => kc, cluster => cl], (0, 2); T = Float32, capacity = 64
        )
        gpu = solve(prob, alg; backend, saveat = 1).u[end]
        cpu = solve(prob, alg; saveat = 1).u[end]
        @test Array(gpu.ownership) == Array(cpu.ownership)
        @test count(>(0), Array(gpu.cell.volume)) == 64
    end
end
