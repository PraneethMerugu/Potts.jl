# The interface leaves of `interfaces(k, k)` (W5.3d, #173 PR 1, D-386): `interface_frame`
# and `interface_at` against an independent brute force from σ (BigFloat, each cell
# unwrapped about one of its sites) on the shared contact-pair fixtures; the long axis;
# the stable 2D eccentricity (D-381, amended) in Float32 and Float64 near a round cell; an
# end-on contact where the per-link and the mean-point readings differ; zero allocations
# and JET.

@testsetup module CP_interfaces
using Test, CorePotts, Random
using CorePotts: ContactPairs, init_moments, contact_pair_state, commit_volume!,
    commit_moments!, commit_contact_pairs!
using CorePotts: coordinates, linear_index, shift, min_image, eccentricity, orientation
using JET: @test_opt
include("shared/gg_model.jl")
include("shared/contact_pairs.jl")

ishex(lat) = lat.geometry isa Hexagonal
big_embed(lat, v) = ishex(lat) ? [v[1] + v[2] / 2, v[2] * sqrt(big(3)) / 2] : [v[1], v[2]]
big_cross(lat, r, ax) = (p = big_embed(lat, r); abs(p[1] * ax[2] - p[2] * ax[1]))

# The brute-force long axis and eccentricity of each cell of σ, in BigFloat (256 bits):
# the sites unwrapped about the first one, the Cartesian covariance, the axis at
# atan(2C_xy, C_xx − C_yy)/2 and ε = √(1 − λ_min/λ_max). A covariance with equal
# eigenvalues (to 10⁻⁴⁰ of its trace) has the axis (1, 0) and ε = 0.
function if_cells(σ, lat)
    out = Dict{Int, Any}()
    for c in sort!(unique(vec(Int.(σ))))
        c == 0 && continue
        sites = [coordinates(lat, i) for i in 1:nsites(lat) if σ[i] == c]
        ref = first(sites)
        X = [big.(collect(ref .+ min_image(lat, x, ref))) for x in sites]
        μ = sum(X) / length(X)
        E = [big_embed(lat, x - μ) for x in X]
        cxx = sum(e[1]^2 for e in E)
        cxy = sum(e[1] * e[2] for e in E)
        cyy = sum(e[2]^2 for e in E)
        P, Q, τ = cxx - cyy, 2cxy, cxx + cyy
        R = sqrt(P^2 + Q^2)
        axis, ε = if R <= τ * big(10)^-40
            [big(1), big(0)], big(0)
        else
            θ = atan(Q, P) / 2
            λmax, λmin = (τ + R) / 2, (τ - R) / 2
            [cos(θ), sin(θ)], sqrt(1 - λmin / λmax)
        end
        out[c] = (; ref, μ, axis, ε)
    end
    return out
end

# The brute-force pairs of σ over `rel`: `(a, b) => (n, ℓa, ℓb, εa, εb)` for a < b, with n
# the number of links (s, s′), σ(s) = a, σ(s′) = b, and ℓ the distance of the mean link
# midpoint from each cell's long axis through its centroid. With `perlink`, ℓ is the mean
# of the per-link distances instead (the P-Z9 reading, a test reference only).
function if_pairs(σ, lat, rel; perlink = false)
    G = if_cells(σ, lat)
    acc = Dict{Tuple{Int, Int}, Any}()
    for i in 1:nsites(lat)
        a = Int(σ[i])
        a == 0 && continue
        x = coordinates(lat, i)
        for off in rel.offsets
            inside, y = shift(lat, x, off)
            inside || continue
            b = Int(σ[linear_index(lat, y)])
            (b == 0 || b <= a) && continue
            d = big.(collect(min_image(lat, y, x)))
            ga, gb = G[a], G[b]
            ma = big.(collect(ga.ref .+ min_image(lat, x, ga.ref))) + d / 2 - ga.μ
            mb = big.(collect(gb.ref .+ min_image(lat, y, gb.ref))) - d / 2 - gb.μ
            zero_pair = (0, zeros(BigFloat, 2), zeros(BigFloat, 2), big(0), big(0))
            n, sa, sb, la, lb = get(acc, (a, b), zero_pair)
            acc[(a, b)] = (
                n + 1, sa + ma, sb + mb,
                la + big_cross(lat, ma, ga.axis), lb + big_cross(lat, mb, gb.axis),
            )
        end
    end
    return Dict(
        (a, b) => (
            n,
            perlink ? la / n : big_cross(lat, sa / n, G[a].axis),
            perlink ? lb / n : big_cross(lat, sb / n, G[b].axis),
            G[a].ε, G[b].ε,
        ) for ((a, b), (n, sa, sb, la, lb)) in acc
    )
end

# the pair `(a, b)` of a brute-force dictionary, in the order (a, b)
function if_oriented(ref, a, b)
    a < b && return ref[(a, b)]
    n, l1, l2, e1, e2 = ref[(b, a)]
    return (n, l2, l1, e2, e1)
end

# Two symmetric pair energies: Zajac's product (proportional to the count) and one that is
# not proportional to it, so a pair that does not count must be left out by its mode
E_zajac(g) = -g[1] * (0.7 * g[4] * g[2]) * (0.7 * g[5] * g[3])
E_affine(g) = 0.25 + 0.1 * g[1] + g[2] + g[3] + g[4] * g[5] + g[2] * g[3]
total(E, pairs) = sum((E(v) for v in values(pairs)); init = big(0))

# One copy `prop` of state `st` against the brute force of σ (`before`, `if_pairs`) and of
# σ after the copy. Returns the mismatches as strings (empty: all good), the number of
# pairs visited and whether a visited slot of old or new had a count of 0.
function if_check(st, lat, rel, ctx, prop, before; atol = 1.0e-10)
    σ1 = copy(st.ownership)
    σ1[prop.target] = prop.new
    after = if_pairs(σ1, lat, rel)
    bad = String[]
    fr = CorePotts.interface_frame(Float64, st, ctx, prop)
    fr32 = CorePotts.interface_frame(Float32, st, ctx, prop)
    seen = Set{Tuple{Int, Int}}()
    for side in 1:4
        # sides 1 and 2: the row's cell, and its first empty slot (the end of the row)
        rc = side == 1 ? prop.old : prop.new
        stop = rc == 0 ? 1 : something(findfirst(==(0), st.cell.pair_cell[:, rc]), 0)
        for k in 1:CorePotts.interface_slots(fr, side)
            a, b, m, g0, g1 = CorePotts.interface_at(Float64, fr, st.cell, ctx, side, k)
            r32 = CorePotts.interface_at(Float32, fr32, st.cell, ctx, side, k)
            r32[1:3] == (a, b, m) || push!(bad, "Float32 visit $(r32[1:3]) ≠ $((a, b, m))")
            # the end of the row: sides 1 and 2 only, exactly at the first empty slot
            ends = side <= 2 && k == stop
            (m == -1) == ends || push!(bad, "side $side slot $k: mode $m, end $ends")
            m < 0 && break
            m == 0 && continue
            key = minmax(Int(a), Int(b))
            key in seen && push!(bad, "pair $key visited twice")
            push!(seen, key)
            for (bit, g, g32, ref) in ((1, g0, r32[4], before), (2, g1, r32[5], after))
                if m & bit == 0
                    haskey(ref, key) && push!(bad, "pair $key left out ($bit) but counts")
                    g == (Int32(0), 0.0, 0.0, 0.0, 0.0) ||
                        push!(bad, "pair $key: $g not 0")
                    continue
                end
                if !haskey(ref, key)
                    push!(bad, "pair $key counted ($bit) but absent")
                    continue
                end
                want = if_oriented(ref, Int(a), Int(b))
                g[1] == want[1] || push!(bad, "pair $key ($bit): n $(g[1]) ≠ $(want[1])")
                all(i -> abs(g[i] - want[i]) <= atol, 2:5) ||
                    push!(bad, "pair $key ($bit): $g ≠ $(Float64.(want))")
                close32 = all(i -> abs(g32[i] - g[i]) <= 2.0e-5 * (1 + abs(g[i])), 2:5)
                (g32[1] == g[1] && close32) ||
                    push!(bad, "pair $key ($bit): Float32 $g32 ≠ $g")
            end
        end
    end
    # every pair of old or new, before or after, is visited
    for key in union(keys(before), keys(after))
        (prop.old in key || prop.new in key) || continue
        key in seen || push!(bad, "pair $key of the copy not visited")
    end
    # the ΔH of each energy equals the brute-force difference
    for E in (E_zajac, E_affine)
        dH = CorePotts._interface_delta(Float64, st, ctx, prop, (a, b, g) -> E(g))
        want = Float64(total(E, after) - total(E, before))
        isapprox(dH, want; atol = 1.0e-9 * (1 + abs(want))) ||
            push!(bad, "ΔH $(nameof(E)): $dH ≠ $want")
    end
    stale = any(
        c -> c != 0 && any(
            j -> st.cell.pair_cell[j, c] != 0 && st.cell.pair_count[j, c] == 0,
            axes(st.cell.pair_cell, 1)
        ), (prop.old, prop.new)
    )
    return bad, length(seen), stale, after
end

# The copies x: σ(x) → σ(y) for the targets x of every `stride`-th site and each distinct
# owner of a neighbor y over `rel` (the medium included on both sides)
function if_copies(σ, lat, rel; stride = 1)
    props = Proposal{2}[]
    for i in 1:stride:nsites(lat)
        x = coordinates(lat, i)
        seen = Int32[]
        for (k, off) in enumerate(rel.offsets)
            inside, y = shift(lat, x, off)
            inside || continue
            j = linear_index(lat, y)
            w = Int32(σ[j])
            (w == σ[i] || w in seen) && continue
            push!(seen, w)
            push!(props, Proposal(i, j, x, k, Int32(σ[i]), w))
        end
    end
    return props
end

# A fixture state after a few MCS (shapes no longer square, so the cells have axes), with
# its context; `boundary` as in `cp_state` (default: axis 1 periodic)
function if_state(geometry; tmax = 4, boundary = (Periodic(), Closed()))
    hex = geometry isa Hexagonal
    spec = hex ? Hex(1) : Moore(1)
    st, lat = cp_state((30, 24), 5, spec; degree = 16, geometry, boundary)
    prob = cp_problem(st, lat, spec; proposal = spec, tmax)
    u = deepcopy(solve(prob, SequentialCPM(); save_everystep = false).u[end])
    ctx = (; lattice = lat, contact_pairs = relation(ContactPairs(spec), lat))
    return u, lat, relation(spec, lat), ctx
end

# The trackers and the store of σ, from scratch (anchors at the cells' centers)
function if_fresh(σ, kinds, lat, spec)
    n = length(kinds)
    m = init_moments(σ, lat, n)
    ps = contact_pair_state(σ, lat, spec, n; degree = 16, anchor = m.anchor)
    return initial_state(σ, kinds; cell = merge(m, ps.cell), model = ps.model)
end

# Apply an accepted copy as a model's commit does, without the compaction of a sweep
function if_commit!(st, ctx, prop)
    st.ownership[prop.target] = prop.new
    commit_volume!(st, nothing, prop, ctx)
    commit_moments!(st.cell, ctx, prop)
    commit_contact_pairs!(st, ctx, prop)
    return nothing
end

# The 2D eccentricity of D-381 before the amendment: the float eigenvalues, the control
function naive_eccentricity(::Type{T}, lat, cell, c) where {T}
    V, m1, m2 = CorePotts._moments(cell, c, Val(2))
    V > 0 || return zero(T)
    λmax, λmin = CorePotts._extreme_moments(T, lat, V, m1, m2)
    return λmax > 0 ? sqrt(max(1 - λmin / λmax, zero(T))) : zero(T)
end
# The 2D orientation of D-381 before the #225 amendment: atan of the float covariance
function naive_orientation(::Type{T}, lat, cell, c) where {T}
    V, m1, m2 = CorePotts._moments(cell, c, Val(2))
    V > 0 || return zero(T)
    C = CorePotts._cartesian_covariance(T, lat, V, m1, m2)
    return atan(2C[2], C[1] - C[3]) / 2
end
# The reference eccentricity and axis of cell c from its exact integer sums, in BigFloat
function big_axis(lat, cell, c)
    V, m1, m2 = CorePotts._moments(cell, c, Val(2))
    S = big.(CorePotts._scaled_covariance(V, m1, m2))
    a, b, d = if ishex(lat)    # `embed_covariance`
        (S[1] + S[2] + S[3] / 4, sqrt(big(3)) / 2 * (S[2] + S[3] / 2), 3S[3] / 4)
    else
        S
    end
    λmax = (a + d) / 2 + sqrt(((a - d) / 2)^2 + b^2)
    λmin = (a + d) / 2 - sqrt(((a - d) / 2)^2 + b^2)
    θ = atan(2b, a - d) / 2
    return sqrt(1 - λmin / λmax), [cos(θ), sin(θ)]
end

# Near-round cells on a closed 100 × 100 lattice: digitized disks (eccentricity 0 by their
# fourfold symmetry), a disk plus two sites at equal distances on two axes (the moment
# difference P stays 0 and C_xy is one product of first moments, so ε ≈ 3/V), a disk plus
# one site on an axis or off both, and squares with one or two sites added
function near_round(lat)
    cases = Matrix{Int32}[]
    disk(r) = [Int32((x - 50)^2 + (y - 50)^2 <= r^2) for x in 1:100, y in 1:100]
    for r in 4:3:40
        push!(cases, disk(r))
        s = disk(r); s[50 + r + 1, 50] = 1; s[50, 50 + r + 1] = 1; push!(cases, s)
        s = disk(r); s[50 + r + 1, 50] = 1; s[50, 50 - r - 1] = 1; push!(cases, s)
        s = disk(r); s[50 + r + 1, 50] = 1; push!(cases, s)
        # one site off both axes: P and C_xy both small and nonzero (the angle's test)
        s = disk(r); s[50 + r, 53] = 1; push!(cases, s)
    end
    for n in 6:4:60
        s = zeros(Int32, 100, 100); s[11:(10 + n), 11:(10 + n)] .= 1; push!(cases, copy(s))
        s[11 + n, 11 + n ÷ 2] = 1; push!(cases, copy(s))
        s[11 + n ÷ 2, 11 + n] = 1; push!(cases, s)
    end
    return cases
end
cell_of(σ, lat) = merge(init_moments(σ, lat, 1), (; volume = Int32[count(==(1), σ)]))

include("shared/export_all.jl")
end

@testitem "interfaces: the pairs of a copy against a brute force" setup = [
    CP_interfaces,
] tags = [:corepotts, :contact_pairs, :interfaces] begin
    @testset "$(nameof(typeof(g))): every pair before and after, and ΔH" for g in (
            Square(), Hexagonal(),
        )
        # cells straddling the periodic seam of axis 1, anchors off center, medium holes
        st, lat, rel, ctx = if_state(g)
        before = if_pairs(st.ownership, lat, rel)
        props = if_copies(st.ownership, lat, rel; stride = 5)
        @test length(props) > 60
        @test any(p -> p.old == 0, props) && any(p -> p.new == 0, props)
        nvisit = 0
        nbad = 0
        first_bad = String[]
        for prop in props
            bad, n, _, _ = if_check(st, lat, rel, ctx, prop, before)
            nvisit += n
            isempty(bad) || (nbad += 1; isempty(first_bad) && append!(first_bad, bad))
        end
        @test nbad == 0
        @test first_bad == String[]
        @test nvisit > 5 * length(props)
        # control: the energies see the geometry (a copy changes the Zajac energy)
        dHs = [
            CorePotts._interface_delta(Float64, st, ctx, p, (a, b, g) -> E_zajac(g))
                for p in props
        ]
        @test count(!iszero, dHs) > length(props) ÷ 2
    end
    @testset "a copy that kills old" begin
        st, lat, rel, ctx = if_state(Square())
        σ = copy(st.ownership)
        # cell 3 (removed by the fixture) gets one site that touches two cells
        i = findfirst(1:nsites(lat)) do i
            x = coordinates(lat, i)
            σ[i] != 0 || return false
            owners = Set{Int32}()
            for off in rel.offsets
                inside, y = shift(lat, x, off)
                inside && push!(owners, σ[linear_index(lat, y)])
            end
            length(setdiff(owners, (0, σ[i]))) >= 1
        end
        σ[i] = 3
        st = if_fresh(σ, st.cell.kind, lat, Moore(1))
        @test st.cell.volume[3] == 1 && count(!=(0), st.cell.pair_cell[:, 3]) >= 2
        before = if_pairs(σ, lat, rel)
        props = filter(p -> p.target == i, if_copies(σ, lat, rel))
        @test !isempty(props) && all(p -> p.old == 3, props)
        for prop in props
            bad, _, _, after = if_check(st, lat, rel, ctx, prop, before)
            @test bad == String[]
            @test !any(k -> 3 in k, keys(after))
            # every pair of the dying cell counts before and not after
            fr = CorePotts.interface_frame(Float64, st, ctx, prop)
            modes = Int[]
            for side in 1:4, k in 1:CorePotts.interface_slots(fr, side)
                a, b, m, _, _ = CorePotts.interface_at(Float64, fr, st.cell, ctx, side, k)
                # past the end of a row (-1) the slots are empty: nothing of cell 3
                (a == 3 || b == 3) && push!(modes, m)
            end
            @test length(modes) == count(k -> 3 in k, keys(before))
            @test all(==(1), modes)
        end
    end
    @testset "copies in a row: slots of count 0 before the compaction" begin
        st, lat, rel, ctx = if_state(Square())
        before = if_pairs(st.ownership, lat, rel)
        rng = Xoshiro(7)
        nbad = 0
        first_bad = String[]
        nstale = 0
        for _ in 1:150
            props = if_copies(st.ownership, lat, rel; stride = 7)
            prop = props[rand(rng, eachindex(props))]
            # a copy that would empty a cell is left out, to keep the run's cells alive
            prop.old != 0 && st.cell.volume[prop.old] == 1 && continue
            bad, _, stale, after = if_check(st, lat, rel, ctx, prop, before)
            isempty(bad) || (nbad += 1; isempty(first_bad) && append!(first_bad, bad))
            nstale += stale
            if_commit!(st, ctx, prop)
            before = after
        end
        @test nbad == 0
        @test first_bad == String[]
        # the case under test occurred: a row of old or new held a slot of count 0
        @test nstale > 0
        # control: the store is still exact up to the slots of count 0
        @test cp_matches(st, lat, rel)
    end
end

@testitem "interfaces: the long axis" setup = [
    CP_interfaces,
] tags = [:corepotts, :geometry, :interfaces] begin
    @testset "the axis: P < 0 with C_xy ≈ 0, R = 0, and orientation" begin
        lat = Lattice((60, 60); boundary = Closed())
        σ = zeros(Int32, 60, 60)
        σ[20:22, 10:40] .= 1                  # a rod along y: P < 0 and C_xy = 0
        c = cell_of(σ, lat)
        V, m1, m2 = CorePotts._moments(c, 1, Val(2))
        S = CorePotts._scaled_covariance(V, m1, m2)
        P, Q, τ = CorePotts._axis_terms(Float64, lat, S)
        @test P < 0 && Q == 0
        (ax, ε) = CorePotts._cell_axis(Float64, lat, V, m1, m2)
        @test ax == (0.0, 1.0)
        @test ε == eccentricity(Float64, c, lat, 1)
        # the same rod tilted by one site: C_xy small against P
        σ[23, 40] = 1
        c = cell_of(σ, lat)
        (ax, _) = CorePotts._cell_axis(Float64, lat, CorePotts._moments(c, 1, Val(2))...)
        θ = orientation(Float64, c, lat, 1)
        @test abs(ax[1] * sin(θ) - ax[2] * cos(θ)) < 1.0e-14
        @test hypot(ax...) ≈ 1
        @test 0 < abs(ax[1]) < 1.0e-2
        # a square: R = 0, the axis (1, 0) as orientation 0, ε exactly 0
        q = zeros(Int32, 60, 60)
        q[5:14, 5:14] .= 1
        c = cell_of(q, lat)
        @test CorePotts._cell_axis(Float64, lat, CorePotts._moments(c, 1, Val(2))...) ==
            ((1.0, 0.0), 0.0)
        @test orientation(Float64, c, lat, 1) == 0
        @test CorePotts._axis_distance(lat, (0.0, 2.5), (1.0, 0.0)) == 2.5
        # a regular hexagon on a hexagonal lattice: R = 0 exactly (Q is an integer × √3)
        hl = Lattice((40, 40); geometry = Hexagonal(), boundary = Closed())
        h = zeros(Int32, 40, 40)
        for q in -4:4, r in -4:4
            abs(q + r) <= 4 && (h[20 + q, 20 + r] = 1)
        end
        c = cell_of(h, hl)
        @test CorePotts._cell_axis(Float32, hl, CorePotts._moments(c, 1, Val(2))...) ==
            ((1.0f0, 0.0f0), 0.0f0)
        # the axis is orientation's, on the fixture cells (square and hexagonal)
        for g in (Square(), Hexagonal())
            st, lat2, _, _ = if_state(g)
            for k in 1:length(st.cell.kind)
                st.cell.volume[k] > 0 || continue
                (ax, ε) = CorePotts._cell_axis(
                    Float64, lat2, CorePotts._moments(st.cell, k, Val(2))...
                )
                θ = orientation(Float64, st.cell, lat2, k)
                @test abs(ax[1] * sin(θ) - ax[2] * cos(θ)) < 1.0e-12
                @test ε == eccentricity(Float64, st.cell, lat2, k)
                bε, bax = big_axis(lat2, st.cell, k)
                @test abs(ε - bε) < 1.0e-14
                # ordinary cells: the stable form moves Float64 by at most an ulp or so
                @test abs(ε - naive_eccentricity(Float64, lat2, st.cell, k)) <= 1.0e-15
            end
        end
    end
    @testset "the axis near the bound of the terms (2^63): no Float32 overflow" begin
        # P + R reaches 2R, and (2R)² overflows Float32 for R near 2^63; the axis is formed
        # from P/R and Q/R, so it stays finite and of unit length on both branches
        for (P, Q) in ((9.0e18, 5.0e18), (-9.0e18, 5.0e18), (9.2e18, 1.0e17), (0.0, 9.2e18))
            R32 = CorePotts._axis_radius(Float32(P), Float32(Q))
            @test isfinite(R32)
            ax = CorePotts._major_axis(Float32(P), Float32(Q), R32)
            @test all(isfinite, ax)
            @test hypot(Float64.(ax)...) ≈ 1 atol = 1.0e-6
            # against the angle atan(Q, P)/2 in Float64, up to the axis's sign
            θ = atan(Q, P) / 2
            @test abs(ax[1] * sin(θ) - ax[2] * cos(θ)) < 1.0e-6
        end
        # control: the unscaled vector overflows at the first case
        v1 = 9.0f18 + CorePotts._axis_radius(9.0f18, 5.0f18)
        @test isinf(v1 * v1)
    end
    @testset "the axis distance near a round cell: Float32 against BigFloat" begin
        ℓerr32 = 0.0
        r = (3.25, -1.5)                      # a contact point, from the centroid
        lats = (
            Lattice((100, 100); boundary = Closed()),
            Lattice((100, 100); boundary = Closed(), geometry = Hexagonal()),
        )
        for l in lats, σ in near_round(l)
            c = cell_of(σ, l)
            _, bax = big_axis(l, c, 1)
            mom = CorePotts._moments(c, 1, Val(2))
            (ax32, _) = CorePotts._cell_axis(Float32, l, mom...)
            ℓ32 = CorePotts._axis_distance(l, Float32.(r), ax32)
            ℓerr32 = max(ℓerr32, Float64(abs(ℓ32 - big_cross(l, big.(collect(r)), bax))))
        end
        @test ℓerr32 < 1.0e-5
    end
end

@testitem "orientation: the exact 2D form near a round cell (#225)" setup = [
    CP_interfaces,
] tags = [:corepotts, :geometry] begin
    @testset "orientation near a round cell: Float32 and Float64 against BigFloat" begin
        lat = Lattice((100, 100); boundary = Closed())
        hl = Lattice((100, 100); boundary = Closed(), geometry = Hexagonal())
        # the angle distance of two axes (an axis has no sign: θ and θ ± π agree)
        adist(θ, φ) = abs(sin(θ - φ))
        err32 = 0.0
        naive32 = 0.0
        err64 = 0.0
        move64 = 0.0
        axis32 = 0.0
        for l in (lat, hl), σ in near_round(l)
            c = cell_of(σ, l)
            bε, bax = big_axis(l, c, 1)
            bε > 0 || continue                # a round cell: no axis to compare
            bθ = atan(bax[2], bax[1])
            θ32 = orientation(Float32, c, l, 1)
            θ64 = orientation(Float64, c, l, 1)
            @test θ32 isa Float32 && -π / 2 < θ32 <= π / 2
            err32 = max(err32, Float64(adist(big(θ32), bθ)))
            θn = naive_orientation(Float32, l, c, 1)
            naive32 = max(naive32, Float64(adist(big(θn), bθ)))
            err64 = max(err64, Float64(adist(big(θ64), bθ)))
            move64 = max(move64, adist(θ64, naive_orientation(Float64, l, c, 1)))
            # the angle is the axis of `_major_axis`, in Float32 too
            mom = CorePotts._moments(c, 1, Val(2))
            (ax, _) = CorePotts._cell_axis(Float32, l, mom...)
            axis32 = max(axis32, Float64(abs(ax[1] * sin(θ32) - ax[2] * cos(θ32))))
        end
        # measured on these cells (2026-12-09): stable Float32 4.5e-8, Float64 change
        # 9.1e-15
        @test err32 < 2.0e-7
        @test axis32 < 2.0e-7
        @test err64 < 1.0e-14
        @test move64 < 1.0e-13
        # control: the float covariance loses the angle near a round cell in Float32
        # (measured 4.4e-6, 100 times the stable error)
        @test naive32 > 1.0e-6
        # ordinary cells (the contact-pair fixtures after 4 MCS): Float64 moves by an ulp
        for g in (Square(), Hexagonal())
            st, lat2, _, _ = if_state(g)
            for k in 1:length(st.cell.kind)
                st.cell.volume[k] > 0 || continue
                θ = orientation(Float64, st.cell, lat2, k)
                @test adist(θ, naive_orientation(Float64, lat2, st.cell, k)) <= 2.0e-15
            end
        end
        # round cells and the medium: 0
        q = zeros(Int32, 100, 100)
        q[5:14, 5:14] .= 1
        @test orientation(Float32, cell_of(q, lat), lat, 1) === 0.0f0
        @test orientation(Float64, cell_of(q, lat), lat, 1) === 0.0
        # cell_shape reads the same function
        for σ in near_round(lat)[2:4:end]
            c = cell_of(σ, lat)
            @test cell_shape(c, lat, 1).orientation === orientation(Float64, c, lat, 1)
        end
    end
end

@testitem "eccentricity: the stable 2D form near a round cell" setup = [
    CP_interfaces,
] tags = [:corepotts, :geometry] begin
    @testset "eccentricity near a round cell: Float32 and Float64 against BigFloat" begin
        lat = Lattice((100, 100); boundary = Closed())
        hl = Lattice((100, 100); boundary = Closed(), geometry = Hexagonal())
        err32 = 0.0
        rel32 = 0.0
        naive32 = 0.0
        move64 = 0.0
        err64 = 0.0
        smallest = 1.0
        for l in (lat, hl), σ in near_round(l)
            c = cell_of(σ, l)
            bε, _ = big_axis(l, c, 1)
            e32 = eccentricity(Float32, c, l, 1)
            e64 = eccentricity(Float64, c, l, 1)
            @test e32 isa Float32
            err32 = max(err32, Float64(abs(e32 - bε)))
            bε > 1.0e-3 && (rel32 = max(rel32, Float64(abs(e32 - bε) / bε)))
            naive32 = max(naive32, Float64(abs(naive_eccentricity(Float32, l, c, 1) - bε)))
            err64 = max(err64, Float64(abs(e64 - bε)))
            move64 = max(move64, abs(e64 - naive_eccentricity(Float64, l, c, 1)))
            bε > 0 && (smallest = min(smallest, Float64(bε)))
        end
        # the family reaches near-round cells
        @test smallest < 2.0e-3
        # stable: a few units of eps(Float32), relative, everywhere
        @test err32 < 1.0e-6
        @test rel32 < 1.0e-6
        @test err64 < 1.0e-14
        # Float64 moves by at most about 1e-8 against the direct form
        @test move64 < 1.0e-8
        # control: the direct form loses about √eps(Float32) near a round cell
        @test naive32 > 1.0e-5
        # round cells stay exactly 0, in both float types
        q = zeros(Int32, 100, 100)
        q[5:14, 5:14] .= 1
        @test eccentricity(Float32, cell_of(q, lat), lat, 1) === 0.0f0
        @test eccentricity(Float64, cell_of(q, lat), lat, 1) === 0.0
        # cell_shape reads the same function
        for σ in near_round(lat)[1:4:end]
            c = cell_of(σ, lat)
            @test cell_shape(c, lat, 1).eccentricity === eccentricity(Float64, c, lat, 1)
        end
        # a one-site-wide rod: λ_min = 0, ε = 1 (clamped, never above)
        rod = zeros(Int32, 100, 100)
        rod[10:60, 30] .= 1
        for l in (lat, hl), T in (Float32, Float64)
            e = eccentricity(T, cell_of(rod, l), l, 1)
            @test e ≈ 1 && e <= 1
        end
    end
end

@testitem "moment descriptors: finite on a torn read" setup = [
    CP_interfaces,
] tags = [:corepotts, :geometry] begin
    using CorePotts: _moments, _moments_after, _eccentricity, _orientation, _cell_axis,
        _polar_moment, _minor_length, _point_offset, _axis_distance, _axis_terms,
        _scaled_covariance
    # The lockless checkerboard reads a partner's sums while another block commits a copy
    # to them (D-370): volume, m1[1], m2[1], m2[2], m1[2], m2[3], each a plain store. A read
    # can mix the sums before and after that copy, which no cell has. Each leaf that a
    # partner read reaches must then give a finite value (a wrong one is acceptable).
    @testset "the reported read: ε finite, in [0, 1]" begin
        lat = Lattice((10, 10); boundary = Closed())
        # {(0,0), (1,0), (1,1), (2,1), (2,2)} losing (2,2): V after, sums partly before
        V, m1, m2 = 4, (6, 4), (6, 7, 2)
        P, Q, τ = _axis_terms(Float64, lat, _scaled_covariance(V, m1, m2))
        @test τ + sqrt(P^2 + Q^2) < 0                 # no cell has these sums
        for T in (Float32, Float64)
            ε = _eccentricity(T, lat, V, m1, m2)
            @test ε isa T && isfinite(ε) && 0 <= ε <= 1
            (ax, εa) = _cell_axis(T, lat, V, m1, m2)
            @test εa === ε && all(isfinite, ax)
        end
    end
    @testset "every mix of the sums before and after a copy" begin
        # small cells grown at random; each site removed and each free neighbor added
        function grow(rng, dims, n)
            x0 = dims .÷ 2
            sites = [x0]
            while length(sites) < n
                y = rand(rng, sites) .+ ntuple(_ -> rand(rng, -1:1), length(dims))
                y in sites || push!(sites, y)
            end
            return sites
        end
        function mixes(V0, a1, a2, V1, b1, b2)
            f0, f1 = (V0, a1..., a2...), (V1, b1..., b2...)
            N = length(a1)
            return map(0:(2^length(f0) - 1)) do bits
                f = ntuple(i -> (bits >> (i - 1)) & 1 == 1 ? f1[i] : f0[i], length(f0))
                (f[1], f[2:(N + 1)], f[(N + 2):end])
            end
        end
        rng = Xoshiro(173)
        bad = 0                                       # mixes with τ + R < 0 (2D)
        ok = true
        lats = (
            Lattice((12, 12); boundary = Closed()),
            Lattice((12, 12); boundary = Closed(), geometry = Hexagonal()),
            Lattice((8, 8, 8); boundary = Closed()),
        )
        for l in lats, rep in 1:(ndims(l) == 2 ? 25 : 2), n in 1:5
            dims = size(l)
            sites = grow(rng, dims, n)
            σ = zeros(Int32, dims...)
            for s in sites
                σ[s...] = 1
            end
            c = cell_of(σ, l)
            N = ndims(l)
            moves = [(s, -1) for s in sites]
            for s in sites, d in 1:N, h in (-1, 1)
                y = Base.setindex(s, s[d] + h, d)
                y in sites || push!(moves, (y, 1))
            end
            before = _moments(c, 1, Val(N))
            for (x, s) in moves, T in (Float32, Float64)
                after = _moments_after(c, l, 1, x, s)
                for (V, m1, m2) in mixes(before..., after...)
                    ε = _eccentricity(T, l, V, m1, m2)
                    ok &= isfinite(ε) & (0 <= ε <= 1)
                    ok &= isfinite(_polar_moment(T, l, V, m1, m2))
                    ok &= isfinite(_minor_length(T, l, V, m1, m2))
                    N == 2 || continue
                    if V > 0
                        P, Q, τ = _axis_terms(T, l, _scaled_covariance(V, m1, m2))
                        bad += τ + sqrt(P * P + Q * Q) < 0
                    end
                    ok &= isfinite(_orientation(T, l, V, m1, m2))
                    (ax, εa) = _cell_axis(T, l, V, m1, m2)
                    ok &= (εa === ε) & all(isfinite, ax)
                    r = _point_offset(T, 1, (3, -1), V, m1)
                    ok &= all(isfinite, r) & isfinite(_axis_distance(l, r, ax))
                end
            end
        end
        @test ok
        # the family reaches the sums that made the stable form throw
        @test bad > 0
    end
end

@testitem "interfaces: an end-on contact (per-link and mean-point readings)" setup = [
    CP_interfaces,
] tags = [:corepotts, :interfaces] begin
    @testset "the readings agree on a side contact and differ end-on" begin
        # cell 1 lies along x; cell 2 stands along y against cell 1's end (end-on for
        # cell 1: its contact points lie on both sides of its axis); cell 3 lies along
        # cell 1's side
        lat = Lattice((40, 40); boundary = Closed())
        σ = zeros(Int32, 40, 40)
        σ[5:20, 10:12] .= 1
        σ[21:23, 5:17] .= 2
        σ[5:20, 13:15] .= 3
        rel = relation(Moore(1), lat)
        mean = if_pairs(σ, lat, rel)
        link = if_pairs(σ, lat, rel; perlink = true)
        # the side contact: every link on one side of each axis, so the readings agree
        @test all(i -> abs(mean[(1, 3)][i] - link[(1, 3)][i]) < 1.0e-30, 2:3)
        # end-on: cell 1's mean point is on its axis, its links are not (P-Z9)
        @test mean[(1, 2)][2] < 1.0e-30
        @test link[(1, 2)][2] > 0.5
        @test abs(mean[(1, 2)][3] - link[(1, 2)][3]) < 1.0e-30   # cell 2: one side
        # the leaves give the mean-point reading: the copy that adds a site of cell 2
        # below the contact, before the copy
        st = if_fresh(σ, Int32[1, 2, 1], lat, Moore(1))
        ctx = (; lattice = lat, contact_pairs = relation(ContactPairs(Moore(1)), lat))
        x = (24, 11)
        src = linear_index(lat, (23, 11))
        prop = Proposal(linear_index(lat, x), src, x, 1, Int32(0), Int32(2))
        fr = CorePotts.interface_frame(Float64, st, ctx, prop)
        j = findfirst(==(1), st.cell.pair_cell[:, 2])     # cell 1 in cell 2's row
        _, _, m, g0, _ = CorePotts.interface_at(Float64, fr, st.cell, ctx, 2, j)
        @test m == 3
        @test g0[1] == mean[(1, 2)][1]
        @test abs(g0[3] - mean[(1, 2)][2]) < 1.0e-12    # cell 1's distance (b = 1)
        @test abs(g0[2] - mean[(1, 2)][3]) < 1.0e-12    # cell 2's distance (a = 2)
    end
end

@testitem "interfaces: no allocation and inferred" setup = [CP_interfaces] tags = [
    :corepotts, :interfaces, :alloc,
] begin
    E(a, b, g) = -g[1] * g[2] * g[3] * g[4] * g[5]
    function warm_bytes(T, st, ctx, prop)
        CorePotts._interface_delta(T, st, ctx, prop, E)
        return @allocated CorePotts._interface_delta(T, st, ctx, prop, E)
    end
    @testset "$(nameof(typeof(g))), $T" for g in (Square(), Hexagonal()),
            T in (Float32, Float64)
        st, lat, rel, ctx = if_state(g; tmax = 2)
        props = if_copies(st.ownership, lat, rel; stride = 11)
        @test maximum(p -> warm_bytes(T, st, ctx, p), props) == 0
        @test_opt target_modules = (CorePotts,) CorePotts._interface_delta(
            T, st, ctx, first(props), E
        )
        @test_opt target_modules = (CorePotts,) CorePotts.eccentricity(T, st.cell, lat, 1)
    end
end
