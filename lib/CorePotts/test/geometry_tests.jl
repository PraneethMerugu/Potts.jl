# Moment trackers, shape descriptors and site trackers.

@testsetup module CP_geometry
using Test, CorePotts, StaticArrays, Statistics, Random
using CorePotts: min_image, init_moments, centroid_shift, recompute_site_min!,
    recompute_site_sum, commit_volume!, commit_site_sum!, commit_site_min!
using SciMLBase: SciMLBase, ReturnCode, remake
using CorePotts: RNGKey, draw, uniform, bounded, stream_id, cell_entity, coordinates,
    linear_index, shift
include("shared/gg_model.jl")
include("shared/geometry.jl")
include("shared/export_all.jl")
end

@testitem "geometry" setup = [CP_geometry] tags = [:corepotts, :geometry] begin
    @testset "geometry" begin
        @testset "minimum image" begin
            l = Lattice((10, 9); boundary = (Periodic(), Periodic()))
            @test min_image(l, (6, 1), (1, 1)) == (5, 0)          # tie at +n/2 stays +
            @test min_image(l, (1, 1), (6, 1)) == (5, 0)          # −n/2 resolves to +
            @test min_image(l, (7, 1), (1, 1)) == (-4, 0)
            @test min_image(l, (1, 6), (1, 1)) == (0, -4)         # odd axis: range −4:4
            @test min_image(l, (1, 5), (1, 1)) == (0, 4)
            c = Lattice((10, 10); boundary = Closed())
            @test min_image(c, (10, 1), (1, 1)) == (9, 0)         # closed axes never wrap
        end

        @testset "minimum image equals the floor-division wrap ($(length(dims))-D, \
            $(boundary))" for dims in ((10, 7), (64, 33), (8, 9, 1), (2, 31, 16)),
                boundary in (Periodic(), Closed(), :mixed)
            # oracle: the wrap by floor division, for any offset
            wrap(δ, n, p) = p ? δ - n * fld(δ + cld(n, 2) - 1, n) : δ
            N = length(dims)
            b = boundary === :mixed ? ntuple(d -> isodd(d) ? Periodic() : Closed(), N) :
                boundary
            l = Lattice(dims; boundary = b)
            rng = Xoshiro(17)
            site() = ntuple(d -> rand(rng, 1:dims[d]), N)
            # random sites; the corners give the offsets ±(n - 1), and the anchor 0 of a
            # padded, empty cell slot gives ±n
            o, z = ntuple(_ -> 1, N), ntuple(_ -> 0, N)
            pairs = [(site(), site()) for _ in 1:2000]
            push!(pairs, (dims, o), (o, dims), (dims, z), (z, dims))
            @test all(pairs) do (x, a)
                δ = min_image(l, x, a)
                δ == ntuple(d -> wrap(x[d] - a[d], dims[d], l.periodic[d]), N) &&
                    all(d -> !l.periodic[d] || -dims[d] < 2δ[d] <= dims[d], 1:N)
            end
        end

        @testset "trackers match brute force after runs \
            ($(length(dims))-D, $(nameof(typeof(alg))))" for (
                dims, alg,
            ) in (
                ((40, 40), SequentialCPM()), ((40, 40), CheckerboardCPM()),
                ((14, 14, 14), SequentialCPM()), ((14, 14, 14), CheckerboardCPM()),
            )
            σ, kinds = blocks(dims, length(dims) == 2 ? 6 : 4)
            σ = circshift(σ, ntuple(_ -> 3, length(dims)))      # cells straddle the seams
            lat = Lattice(dims)
            p = merge(gg_params(), (; V0 = length(dims) == 2 ? 36.0 : 64.0))
            mprob = PottsProblem(GM, moment_state(σ, kinds, lat), lat, (0, 40), p)
            u = solve(mprob, alg).u[end]
            @test u.ownership != σ
            for c in eachindex(kinds)
                u.cell.volume[c] > 0 || continue
                μ, C = brute_geometry(u.ownership, lat, c)
                @test all(isapprox.(centroid(u.cell, lat, c), μ; atol = 1.0e-9))
                @test all(
                    isapprox.(
                        covariance(Float64, u.cell, c, Val(length(dims))),
                        upper(C, length(dims)); atol = 1.0e-9
                    )
                )
                λ = sort(eigvals(Symmetric(C)); rev = true)
                @test all(
                    isapprox.(principal_moments(upper(C, length(dims))), λ; atol = 1.0e-9)
                )
            end
            # sums stay small: re-centring keeps every mean offset within RECENTER
            @test all(abs.(u.cell.m1) .<= 2 .* max.(u.cell.volume', 1))
        end

        @testset "shape descriptors" begin
            lat = Lattice((60, 60))
            σ = zeros(Int32, 60, 60)
            σ[11:30, 21:25] .= 1                                   # 20 × 5 rectangle
            cell = merge(init_moments(σ, lat, 1), (; volume = Int32[100]))
            s = cell_shape(cell, lat, 1)
            @test covariance(Float64, cell, 1, Val(2)) ==
                ((20^2 - 1) / 12, 0.0, (5^2 - 1) / 12)
            @test s.elongation ≈ sqrt((20^2 - 1) / (5^2 - 1))
            @test s.major_length ≈ 4sqrt((20^2 - 1) / 12)
            @test abs(s.orientation) < 1.0e-12                       # along x
            @test cell_shape(merge(cell, (; anchor = cell.anchor)), lat, 1).eccentricity ≈
                sqrt(1 - (5^2 - 1) / (20^2 - 1))
            σ2 = permutedims(σ)                                    # along y
            cell2 = merge(init_moments(σ2, lat, 1), (; volume = Int32[100]))
            @test cell_shape(cell2, lat, 1).orientation ≈ π / 2
            # 3D box a × b × c: semiaxes √(5(n²−1)/12)
            l3 = Lattice((30, 30, 30))
            σ3 = zeros(Int32, 30, 30, 30)
            # straddles nothing, closed-free
            σ3[1:12, 1:6, 1:3] .= 1
            # now straddles every seam
            σ3 = circshift(σ3, (-4, -2, -1))
            cell3 = merge(init_moments(σ3, l3, 1), (; volume = Int32[216]))
            s3 = cell_shape(cell3, l3, 1)
            @test all(isapprox.(s3.semiaxes, sqrt.(5 .* ((12, 6, 3) .^ 2 .- 1) ./ 12)))
            @test major_length(Float64, cell3, l3, 1) ≈ s3.major_length
            @test s3.elongation ≈ sqrt((12^2 - 1) / (3^2 - 1))
            @test all(
                isapprox.(
                    centroid(cell3, l3, 1), mod.(
                        (6.5, 3.5, 2.0) .- (4, 2, 1) .-
                            1, 30
                    ) .+ 1
                )
            )
        end

        @testset "major_length_after equals the committed length" begin
            # every add/remove of a boundary site, on cells that straddle periodic seams, in
            # 2D (square and hex) and 3D
            for (lat, σ) in (
                    (
                        Lattice((24, 20)),
                        circshift(
                            (
                                s = zeros(Int32, 24, 20); s[1:9, 1:4] .= 1;
                                s[3:5, 5:7] .= 1; s
                            ), (
                                -3, -2,
                            )
                        ),
                    ),
                    (
                        Lattice((24, 24); geometry = Hexagonal()),
                        (s = zeros(Int32, 24, 24); s[5:12, 6:9] .= 1; s),
                    ),
                    (
                        Lattice((12, 12, 12)),
                        circshift(
                            (s = zeros(Int32, 12, 12, 12); s[1:6, 1:3, 1:2] .= 1; s), (
                                -2, -1, -1,
                            )
                        ),
                    ),
                )
                N = ndims(σ)
                V = count(==(1), σ)
                base = merge(init_moments(σ, lat, 1), (; volume = Int32[V]))
                for i in CartesianIndices(σ)
                    x = Tuple(i)
                    s = σ[i] == 1 ? -1 : 1
                    s == 1 && !any(
                        o -> (y = mod1.(x .+ o, size(σ)); σ[y...] == 1),
                        [ntuple(k -> k == d ? e : 0, N) for d in 1:N for e in (-1, 1)]
                    ) && continue
                    s == -1 && V == 1 && continue
                    σ2 = copy(σ)
                    σ2[i] = s == 1 ? 1 : 0
                    after = merge(init_moments(σ2, lat, 1), (; volume = Int32[V + s]))
                    @test major_length_after(Float64, base, lat, 1, x, s) ≈
                        major_length(Float64, after, lat, 1) atol = 1.0e-9
                end
            end
            # a first site: length zero
            lat = Lattice((8, 8))
            empty = merge(init_moments(zeros(Int32, 8, 8), lat, 1), (; volume = Int32[0]))
            @test major_length_after(Float64, empty, lat, 1, (3, 3), 1) == 0 &&
                major_length(Float64, empty, lat, 1) == 0
        end

        @testset "centroid_shift equals the committed centroid change" begin
            σ, kinds = blocks((30, 30), 5; gap = 0)
            σ = circshift(σ, (2, 2))
            lat = Lattice((30, 30))
            st = moment_state(σ, kinds, lat)
            ctx = (;
                lattice = lat, proposal = relation(VonNeumann(1), lat),
                contact = relation(Moore(1), lat),
            )
            n = 0
            for t in 1:nsites(lat), dir in 1:4
                inside, y = shift(lat, coordinates(lat, t), ctx.proposal.offsets[dir])
                s = linear_index(lat, y)
                a, b = st.ownership[t], st.ownership[s]
                (a != b && a != 0 && b != 0) || continue
                prop = Proposal(t, s, coordinates(lat, t), dir, a, b)
                δa = centroid_shift(Float64, st.cell, lat, a, prop.x, -1)
                δb = centroid_shift(Float64, st.cell, lat, b, prop.x, +1)
                ca, cb = centroid(st.cell, lat, a), centroid(st.cell, lat, b)
                after = deepcopy(st)
                after.ownership[t] = b
                gm_commit!(after, nothing, prop, ctx)
                function wrapdiff(u, v)
                    return map(
                        (x, y, m) -> mod(x - y + m / 2, m) - m / 2, u, v,
                        lat.dims
                    )
                end
                @test all(
                    isapprox.(
                        wrapdiff(centroid(after.cell, lat, a), ca), δa;
                        atol = 1.0e-12
                    )
                )
                @test all(
                    isapprox.(
                        wrapdiff(centroid(after.cell, lat, b), cb), δb;
                        atol = 1.0e-12
                    )
                )
                (n += 1) >= 60 && break
            end
            @test n >= 30
        end

        @testset "site sum and minimum trackers" begin
            σ, kinds = blocks((30, 30), 5)
            lat = Lattice((30, 30))
            v = Float64[i + 0.5j for i in 1:30, j in 1:30]
            vmin = fill(Inf, length(kinds))
            recompute_site_min!(vmin, falses(length(kinds)), σ, v; all = true)
            st = initial_state(
                σ, kinds;
                cell = (;
                    vsum = recompute_site_sum(σ, v, length(kinds)),
                    vmin, stale = falses(length(kinds)),
                )
            )
            function commit!(st, p, prop, ctx)
                commit_volume!(st, p, prop, ctx)
                commit_site_sum!(st.cell.vsum, prop, v[prop.target])
                return commit_site_min!(st.cell.vmin, st.cell.stale, prop, v[prop.target])
            end
            f = CPMFunction(gg_delta_H; commit!, temperature = gg_temperature)
            u = solve(
                PottsProblem(f, st, lat, (0, 10), gg_params()),
                SequentialCPM()
            ).u[end]
            @test u.cell.vsum ≈ recompute_site_sum(u.ownership, v, length(kinds))
            truth = recompute_site_min!(
                fill(Inf, length(kinds)), falses(length(kinds)), u.ownership, v; all = true
            )
            # exact unless stale
            @test all(u.cell.vmin[.!u.cell.stale] .== truth[.!u.cell.stale])
            # stale ⇒ lower bound
            @test all(u.cell.vmin .<= truth)
            recompute_site_min!(u.cell.vmin, u.cell.stale, u.ownership, v)
            @test u.cell.vmin == truth

            # structured (vector-valued) owner sums use the same tracker with any additive
            # type. The site values reach the commit through `p`: under CheckerboardCPM the
            # commit runs in a kernel, which takes plain data or `p`, not a captured array
            # (D-403)
            w = [SVector(Float64(i), Float64(j), 1.0) for i in 1:30, j in 1:30]
            st2 = initial_state(
                σ, kinds; cell = (;
                    wsum = recompute_site_sum(σ, w, length(kinds)),
                )
            )
            function c2!(st, p, prop, ctx)
                commit_volume!(st, p, prop, ctx)
                return commit_site_sum!(st.cell.wsum, prop, p.w[prop.target])
            end
            f2 = CPMFunction(gg_delta_H; commit! = c2!, temperature = gg_temperature)
            u2 = solve(
                PottsProblem(f2, st2, lat, (0, 10), merge(gg_params(), (; w))),
                CheckerboardCPM()
            ).u[end]
            @test u2.cell.wsum ≈ recompute_site_sum(u2.ownership, w, length(kinds))
            @test getindex.(u2.cell.wsum, 3) == u2.cell.volume
        end
    end
end

# The moments' re-centering without checks (`_recenter!`, PR #323): its floor division and
# wrap (`_fld`, `_mod1`, by a divisor ≥ 1) against Base's, and the re-centering against a
# plain-loop reference with `fld`, `mod1` and the pair loops, on periodic, closed and mixed
# axes in 1D, 2D and 3D, with negative means and means at exact multiples of 2V.
@testitem "geometry: unchecked floor division and the re-centering" setup = [
    CP_geometry,
] tags = [:corepotts, :geometry] begin
    using CorePotts: _fld, _mod1, _recenter!, npairs
    @testset "_fld and _mod1 equal fld and mod1 ($T)" for T in (Int32, Int64)
        as = T[-50:50; typemin(T) + 1; typemax(T)]
        for b in T(1):T(7), a in as
            @test _fld(a, b) === fld(a, b)
            @test _mod1(a, b) === mod1(a, b)
        end
    end

    # the reference: main's `_recenter!` before PR #323, as plain loops
    function ref_recenter!(cell, dims, per, c, V)
        N = length(dims)
        V > 0 || return nothing
        shift = [fld(2 * cell.m1[d, c] + V, 2V) for d in 1:N]
        any(s -> abs(s) >= 2, shift) || return nothing       # RECENTER = 2
        if haskey(cell, :pair_sum)
            for j in axes(cell.pair_cell, 1)
                cell.pair_cell[j, c] == 0 && break
                n = Int(cell.pair_count[j, c])
                for e in 1:N
                    cell.pair_sum[(j - 1) * N + e, c] -= (2 * n * shift[e]) % Int32
                end
            end
        end
        p = 0
        for d in 1:N, e in d:N
            p += 1
            cell.m2[p, c] += -shift[d] * cell.m1[e, c] - shift[e] * cell.m1[d, c] +
                V * shift[d] * shift[e]
        end
        for d in 1:N
            cell.m1[d, c] -= V * shift[d]
            a = cell.anchor[d, c] + shift[d]
            cell.anchor[d, c] = per[d] ? mod1(a, dims[d]) : a
        end
        return nothing
    end

    rng = Xoshiro(323)
    # the means: random (negative too), on the rounding ties (2m1 + V an exact multiple
    # of 2V, an even V) and at multiples of V
    function means(V, n)
        h = V ÷ 2
        return [
            rand(rng, (-3 * V * n):(3 * V * n)); [k * V - h for k in -6:6];
            [k * V for k in -6:6]; [-h, h, -V, V, 0];
        ]
    end
    @testset "_recenter! equals the reference ($(N)-D, $kind)" for N in 1:3,
            kind in (:periodic, :closed, :mixed)
        ntrials = 0
        nmoved = 0
        for trial in 1:400
            dims = ntuple(_ -> rand(rng, 1:40), N)
            per = ntuple(d -> kind === :periodic || (kind === :mixed && isodd(d)), N)
            l = CorePotts.Lattice{N}(dims, per)
            V = rand(rng, (Int32(1), Int32(2), Int32(4), rand(rng, Int32(1):Int32(500))))
            ms = means(Int(V), maximum(dims))
            S = 3                                      # pair-sum slots, two in use
            m1 = reshape(Int64[rand(rng, ms) for _ in 1:N], N, 1)
            m2 = reshape(Int64.(rand(rng, (-10^6):(10^6), npairs(N))), npairs(N), 1)
            anchor = reshape(Int32[rand(rng, 1:dims[d]) for d in 1:N], N, 1)
            pairs = (;
                pair_cell = reshape(Int32[2, 3, 0], S, 1),
                pair_count = reshape(Int32.(rand(rng, 1:9, S)), S, 1),
                pair_sum = reshape(Int32.(rand(rng, -500:500, N * S)), N * S, 1),
            )
            for with_pairs in (false, true)
                base = (; anchor, m1, m2)
                with_pairs && (base = merge(base, pairs))
                a = map(copy, base)
                b = map(copy, base)
                ref_recenter!(a, dims, per, 1, V)
                _recenter!(b, l, 1, V)
                ntrials += 1
                nmoved += a.m1 != base.m1
                @test a == b
            end
        end
        # the cases move anchors, not only keep them
        @test nmoved > ntrials ÷ 4
    end
end
