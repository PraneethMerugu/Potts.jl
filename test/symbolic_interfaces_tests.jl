# `interfaces(k, k)` energies (W5.3d, D-386, #173 PR 2): the DSL domain on the per-pair
# contact store. ΔH equals the change of the total energy, which is recomputed from σ;
# `common_surface_area * J` equals the cell-cell part of `contacts => J`; the refusals.

@testsetup module InterfacesSetup
using PottsDynamics, Test
using PottsDynamics: CorePotts

# a tiling of 6 × 3 rectangles in rows offset by half a cell, so every cell is elongated
# and touches up to 6 cells
function tiling(dims = (36, 30); w = 6, h = 3)
    σ = zeros(Int32, dims)
    c = 0
    for j in 0:(div(dims[2] - 6, h) - 1)
        off = isodd(j) ? div(w, 2) : 0
        for i in 0:(div(dims[1] - 6 - off, w) - 1)
            c += 1
            x0, y0 = 4 + off + w * i, 4 + h * j
            σ[x0:(x0 + w - 1), y0:(y0 + h - 1)] .= c
        end
    end
    return σ
end
tiling_op(σ = tiling(); kinds = nothing) = [
    ownership => σ,
    kind => something(kinds, fill(1, Int(maximum(σ)))),
]

# the error `f` throws, or `nothing`
function refusal(f)
    try
        f()
    catch e
        return e
    end
    return nothing
end
refusal_text(f) = (e = refusal(f); e === nothing ? "" : sprint(showerror, e))

# The Zajac term as Model 12 writes it (reference spelling)
@potts_model ZajacI begin
    @structural_parameters begin
        lattice = (36, 30)
        geometry = Square()
        boundary = Periodic()
    end
    @kinds medium cell
    @parameters begin
        λ = 2.0
        V₀ = 18.0
        T = 6.0
        J[kind, kind] = [0 8; 8 4]
        α[kind] = [0.0, 1.5]
    end
    @lattice Lattice(lattice; geometry, boundary, neighborhood = Moore(1))
    @energy begin
        cells(cell) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
        interfaces(cell, cell) => -common_surface_area *
            (α[kind[a]] * eccentricity[a] * axis_distance(a, interface_centroid)) *
            (α[kind[b]] * eccentricity[b] * axis_distance(b, interface_centroid))
    end
    @sweep Metropolis(; temperature = T)
end

# the same model without the term
@potts_model ZajacNone begin
    @kinds medium cell
    @parameters begin
        λ = 2.0
        V₀ = 18.0
        T = 6.0
        J[kind, kind] = [0 8; 8 4]
    end
    @lattice Lattice((36, 30); neighborhood = Moore(1))
    @energy begin
        cells(cell) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @sweep Metropolis(; temperature = T)
end

# an alignment term (every descriptor after the copy) and a cell variable of both cells
@potts_model AlignI begin
    @kinds medium cell
    @parameters begin
        λ = 2.0
        V₀ = 18.0
        μ = 3.0
        J[kind, kind] = [0 8; 8 4]
    end
    @variables w(cell) = 1.0
    @lattice Lattice((36, 30); neighborhood = Moore(1))
    @energy begin
        cells(cell) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
        interfaces(cell, cell) => -μ * common_surface_area * w[a] * w[b] *
            cos(2 * (orientation[a] - orientation[b])) +
            0.1 * (major_length[a] - minor_length[b]) * polar_moment[a] / 50
    end
    @sweep Metropolis(; temperature = 6.0)
end

# two kinds, a term that is not symmetric in `a` and `b`, filtered in one order
# (`interfaces(A, B)`) and in both (`interfaces(cell, cell)` with a class)
@potts_model AsymI begin
    @kinds medium A B
    @parameters begin
        λ = 2.0
        V₀ = 18.0
        J[kind, kind] = [0 8 8; 8 4 5; 8 5 4]
        β[kind] = [0.0, 1.0, -2.0]
    end
    @lattice Lattice((36, 30); neighborhood = Moore(1))
    @energy begin
        cells(A, B) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
        interfaces(A, B) => common_surface_area *
            (eccentricity[a] + 2 * axis_distance(b, interface_centroid))
        interfaces(B, B) => β[kind[a]] * axis_distance(a, interface_centroid) *
            eccentricity[b]
    end
    @sweep Metropolis(; temperature = 6.0)
end

# AsymI without its interfaces terms
@potts_model AsymBase begin
    @kinds medium A B
    @parameters begin
        λ = 2.0
        V₀ = 18.0
        J[kind, kind] = [0 8 8; 8 4 5; 8 5 4]
    end
    @lattice Lattice((36, 30); neighborhood = Moore(1))
    @energy begin
        cells(A, B) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @sweep Metropolis(; temperature = 6.0)
end

# `common_surface_area * Jc` against the cell-cell part of `contacts => J`
@potts_model ContactsJ begin
    @kinds medium cell
    @parameters begin
        J[kind, kind] = [0 0; 0 3]
        J0[kind, kind] = [0 7; 7 0]
    end
    @lattice Lattice((36, 30); neighborhood = Moore(1))
    @energy begin
        cells(cell) => 2.0 * (volume - 18)^2
        contacts => J[kind, neighbor_kind] + J0[kind, neighbor_kind]
    end
    @sweep Metropolis(; temperature = 6.0)
end
@potts_model InterfacesJ begin
    @structural_parameters call = false
    @kinds medium cell
    @parameters begin
        Jc = 3.0
        J0[kind, kind] = [0 7; 7 0]
    end
    @lattice Lattice((36, 30); neighborhood = Moore(1))
    @energy begin
        cells(cell) => 2.0 * (volume - 18)^2
        contacts => J0[kind, neighbor_kind]
        interfaces(cell, cell) => Jc * (
            call ? common_surface_area(a, b) :
                common_surface_area
        )
    end
    @sweep Metropolis(; temperature = 6.0)
end

include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "interfaces: ΔH equals the change of the total energy" setup = [
    InterfacesSetup,
    SymbolicSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics, Test
    using PottsDynamics: CorePotts
    @testset "interfaces: ΔH equals the change of the total energy" begin
        for geometry in (Square(), Hexagonal())
            p = PottsProblem(
                ZajacI(; name = :z, geometry), tiling_op(), (0, 10); seed = 3
            )
            # the term is not 0 on the tiling (negative control of a vacuous check)
            p0 = PottsProblem(
                ZajacI(; name = :z, geometry), [tiling_op()..., :α => [0.0, 0.0]], (0, 10)
            )
            @test total_energy(p, p.u0) < total_energy(p0, p.u0) - 1
            @test selfcheck(p; n = 400) < 1.0e-9
            # no periodic axis: the partner's sums follow from the anchors (CorePotts
            # `_partner_slot`), and the rows end at their first empty slot
            pc = PottsProblem(
                ZajacI(; name = :z, geometry, boundary = Closed()), tiling_op(), (0, 10);
                seed = 3
            )
            @test !any(pc.lattice.periodic)
            @test CorePotts._closed_pairs(pc.relations.contact_pairs)
            @test !CorePotts._closed_pairs(p.relations.contact_pairs)
            @test selfcheck(pc; n = 400) < 1.0e-9
        end
        # descriptors after the copy (orientation, lengths, polar moment) and cell
        # variables of both cells
        n = Int(maximum(tiling()))
        p = PottsProblem(
            AlignI(; name = :al), [tiling_op()..., :w => 0.5 .+ (1:n) ./ n], (0, 10);
            seed = 5
        )
        @test selfcheck(p; n = 400) < 1.0e-9
        # kinds filtered in one order and in both, a term not symmetric in a and b
        σ = tiling()
        ks = [isodd(c) ? :A : :B for c in 1:Int(maximum(σ))]
        p = PottsProblem(AsymI(; name = :as), tiling_op(σ; kinds = ks), (0, 10); seed = 7)
        @test selfcheck(p; n = 400) < 1.0e-9
        # the filter by brute force over the pairs: an A-B pair once, with `a` the A cell;
        # a B-B pair as the mean of its two orders (the term is not symmetric)
        pb = PottsProblem(AsymBase(; name = :ab), tiling_op(σ; kinds = ks), (0, 10))
        u = solve(p, SequentialCPM()).u[end]
        H = 0.0
        nab = nbb = 0
        for (a, b, g) in CorePotts.interface_pairs(Float64, u, ctx_of(p))
            n, ℓa, ℓb, εa, εb = g
            ka, kb = u.cell.kind[a], u.cell.kind[b]
            if ka != kb
                nab += 1
                H += ka == 1 ? n * (εa + 2ℓb) : n * (εb + 2ℓa)
            elseif ka == 2
                nbb += 1
                H += (-2 * ℓa * εb - 2 * ℓb * εa) / 2
            end
        end
        @test nab > 10 && nbb > 5
        @test total_energy(p, u) - total_energy(pb, u) ≈ H rtol = 1.0e-12
    end
end

@testitem "interfaces: common_surface_area * J equals the cell-cell contacts" setup = [
    InterfacesSetup,
    SymbolicSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics, Test
    using PottsDynamics: CorePotts
    @testset "interfaces: common_surface_area * J equals the cell-cell contacts" begin
        pc = PottsProblem(ContactsJ(; name = :c), tiling_op(), (0, 10); seed = 1)
        pi = PottsProblem(InterfacesJ(; name = :i), tiling_op(), (0, 10); seed = 1)
        pk = PottsProblem(
            InterfacesJ(; name = :k, call = true), tiling_op(), (0, 10); seed = 1
        )
        worst = 0.0
        # states of the interfaces model: they hold the store, and the contact model
        # reads only its own columns
        for (u, prop) in proposal_states(pi; mcs = (0, 5, 10), n = 300)
            for q in (pi, pk)
                worst = max(
                    worst, abs(energy_change(pc, u, prop) - energy_change(q, u, prop)),
                    abs(total_energy(pc, u) - total_energy(q, u))
                )
            end
        end
        @test worst < 1.0e-9
        # the cell-cell part is not 0 (negative control)
        pz = PottsProblem(
            ContactsJ(; name = :c), [tiling_op()..., :J => [0 0; 0 0]], (0, 10)
        )
        @test total_energy(pc, pc.u0) - total_energy(pz, pz.u0) > 100
    end
end

@testitem "interfaces: α = 0 runs the trajectory of the model without the term" setup = [
    InterfacesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics, Test
    using PottsDynamics: CorePotts
    @testset "interfaces: α = 0 runs the trajectory of the model without the term" begin
        pz = PottsProblem(
            ZajacI(; name = :z), [tiling_op()..., :α => [0.0, 0.0]], (0, 20); seed = 9
        )
        pn = PottsProblem(ZajacNone(; name = :n), tiling_op(), (0, 20); seed = 9)
        σz = Array(solve(pz, SequentialCPM()).u[end].ownership)
        σn = Array(solve(pn, SequentialCPM()).u[end].ownership)
        @test σz == σn
        # control: with the term the trajectory differs
        pa = PottsProblem(ZajacI(; name = :a), tiling_op(), (0, 20); seed = 9)
        @test Array(solve(pa, SequentialCPM()).u[end].ownership) != σn
    end
end

@testitem "interfaces: the store, its capacity and zero warm allocations" setup = [
    InterfacesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics, Test
    using PottsDynamics: CorePotts
    @testset "interfaces: the store, its capacity and zero warm allocations" begin
        p = PottsProblem(ZajacI(; name = :z), tiling_op(), (0, 5); seed = 2)
        @test p.u0.cell.pair_cell isa Matrix{Int32} && size(p.u0.cell.pair_cell, 1) == 16
        @test haskey(p.relations, :contact_pairs)
        integ = init(p, SequentialCPM(); save_everystep = false)
        step!(integ)
        step!(integ)
        @test (@allocated step!(integ)) == 0
        # the store after a run is the store of its σ (`init` rebuilds and checks it)
        u = solve(p, SequentialCPM()).u[end]
        h = CorePotts.contact_pair_state(
            Array(u.ownership), p.lattice, Moore(1), size(u.cell.pair_cell, 2);
            degree = 16, anchor = Array(u.cell.anchor)
        ).cell
        for c in axes(h.pair_cell, 2)
            row(cell) = sort(
                [
                    (cell.pair_cell[j, c], cell.pair_count[j, c])
                        for j in axes(cell.pair_cell, 1) if cell.pair_count[j, c] > 0
                ]
            )
            @test row(u.cell) == row(h)
        end
        # a cell with more partners than `max_neighbors` at the start: the message names
        # the DSL keyword
        @potts_model Narrow begin
            @kinds medium cell
            @lattice Lattice((36, 30); neighborhood = Moore(1))
            @energy interfaces(cell, cell; max_neighbors = 2) => common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        msg = refusal_text(() -> PottsProblem(Narrow(; name = :n), tiling_op(), (0, 5)))
        @test occursin("max_neighbors = 2", msg) && occursin("interfaces", msg)
        @test !occursin("degree", msg)
    end
end

@testitem "interfaces: CheckerboardCPM on the CPU commits the exact ΔH" setup = [
    InterfacesSetup,
    SymbolicSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics, Test
    using PottsDynamics: CorePotts
    # At every committed copy, the ΔH that CheckerboardCPM commits against the brute-force
    # change of the total energy, which recomputes every pair from σ. The kernel logs each
    # committed copy and its ΔH (`CopyLog`, plain data, D-403); the host replays the copies
    # of each MCS and checks them (`cb_replay`). On one Julia thread (`cb_replay` refuses
    # more) the items of a phase run one after another on the calling task and see each
    # other's copies, the store included (D-370: exact on one thread).
    include(joinpath(@__DIR__, "shared", "cb_copy_log.jl"))
    function after(prob, u, prop)
        a = deepcopy(u)
        a.ownership[prop.target] = prop.new
        prob.f.commit!(a, prob.p, prop, ctx_of(prob))
        return a
    end
    # On a closed lattice the store derives a partner's sums from the anchors
    # (`ContactPairs{R, true}`); the tiling is moved to the corner, so cells touch the
    # lattice's edges from the start.
    @testset "interfaces: CheckerboardCPM on the CPU commits the exact ΔH" begin
        for geometry in (Square(), Hexagonal()), boundary in (Periodic(), Closed())
            closed = boundary isa Closed
            op = closed ? tiling_op(circshift(tiling(), (-3, -3))) : tiling_op()
            prob = PottsProblem(
                ZajacI(; name = :z, geometry, boundary), op, (0, 4); seed = 2
            )
            @test CorePotts._closed_pairs(prob.relations.contact_pairs) === closed
            clog = CopyLog(4 * length(prob.u0.ownership))
            f = prob.f
            checked = CorePotts.CPMFunction(
                f.delta_H; f.commit!, f.constraint, f.temperature, f.bias, f.phases,
                f.lifecycle, f.acceptance, f.attempts, f.footprint, f.fingerprint, f.sys,
                track = clog, f.connectivity
            )
            r = cb_replay(remake(prob; f = checked), clog, 4, after)
            sol = r.sol
            @test Symbol(r.retcode) === :Success
            @test r.faithful
            @test r.ncopies > 200
            @test r.worst < 1.0e-9
            # the store after the run is the store of its σ
            u = sol.u[end]
            h = CorePotts.contact_pair_state(
                Array(u.ownership), prob.lattice, Moore(1), size(u.cell.pair_cell, 2);
                degree = 16, anchor = Array(u.cell.anchor)
            ).cell
            row(cell, c) = sort(
                [
                    (cell.pair_cell[j, c], cell.pair_count[j, c])
                        for j in axes(cell.pair_cell, 1) if cell.pair_count[j, c] > 0
                ]
            )
            @test all(c -> row(u.cell, c) == row(h, c), axes(h.pair_cell, 2))
            # the tracked sum reconciles with the energy of the trajectory
            tracked = remake(prob; track = (:energy_change,))
            sol = solve(tracked, CheckerboardCPM())
            @test sol.stats.accepted_energy_change ≈
                total_energy(prob, sol.u[end]) - total_energy(prob, sol.u[1]) atol = 1.0e-6
        end
    end
end

@testitem "interfaces: the threaded checkerboard keeps the store and the energy" setup = [
    InterfacesSetup,
] tags = [:multithreaded] begin
    using PottsDynamics, Test
    using PottsDynamics: CorePotts
    Threads.nthreads() >= 4 ||
        error("This testitem requires at least 4 Julia threads \
            (got $(Threads.nthreads())); run GROUP=Multithreaded with `julia -t 4`")
    # 3403 cells on 256²: 32 × 32 = 1024 blocks per phase, many CPU workgroups (D-403), so
    # the threads run concurrently and read the store and the moments live (D-370: exact
    # only on one thread, otherwise within 1 % of the energy change). Measured 2026-12-10,
    # with workgroups of 256: the accepted ΔH within 2e-12 of the change.
    σ = tiling((256, 256))
    n = Int(maximum(σ))
    prob = PottsProblem(
        ZajacI(; name = :z, lattice = (256, 256)), tiling_op(σ), (0, 20);
        track = (:energy_change,)
    )
    row(cell, c) = sort(
        [
            (cell.pair_cell[j, c], cell.pair_count[j, c])
                for j in axes(cell.pair_cell, 1) if cell.pair_count[j, c] > 0
        ]
    )
    @testset "interfaces: the threaded checkerboard" begin
        ens = solve(
            EnsembleProblem(prob; prob_func = (q, ctx) -> remake(q; seed = ctx.sim_id)),
            CheckerboardCPM(); trajectories = 3, saveat = 0:5:20
        )
        for sol in ens.u
            @test Symbol(sol.retcode) === :Success
            @test length(sol.u) == 5
            for u in sol.u
                own = Array(u.ownership)
                volume = zeros(Int, n)
                foreach(s -> s > 0 && (volume[s] += 1), own)
                @test u.cell.volume[1:n] == volume
                h = CorePotts.contact_pair_state(
                    own, prob.lattice, Moore(1), size(u.cell.pair_cell, 2);
                    degree = 16, anchor = Array(u.cell.anchor)
                ).cell
                @test all(c -> row(u.cell, c) == row(h, c), axes(h.pair_cell, 2))
            end
            dH = total_energy(prob, sol.u[end]) - total_energy(prob, sol.u[1])
            @test abs(dH) > 1000
            @test isapprox(sol.stats.accepted_energy_change, dH; rtol = 0.01)
        end
    end
end

@testitem "interfaces: the per-link reading (P-Z9) as a reference, end-on" setup = [
    InterfacesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics, Test
    using PottsDynamics: CorePotts
    using LinearAlgebra: Symmetric, eigen
    # D-386: the mean contact point is the default; the per-link reading (P-Z9) is a
    # reference only. Both readings by a whole-cell traversal of σ, independent of the
    # store and of the moment trackers: for each pair, its links (each unordered pair of
    # Moore neighbors once), each link's contact point (the midpoint of its two sites), and
    # each cell's centroid, long axis and eccentricity from its sites. The mean-point
    # reading takes r sin θ at the mean of the pair's contact points; the per-link reading
    # averages r sin θ over the links.
    @potts_model ZajacEnd begin
        @kinds medium cell
        @parameters begin
            α = 1.0
            J[kind, kind] = [0 8; 8 4]
        end
        @lattice Lattice((40, 40); boundary = Closed(), neighborhood = Moore(1))
        @energy begin
            cells(cell) => 2.0 * (volume - 48)^2
            contacts => J[kind, neighbor_kind]
            interfaces(cell, cell) => -common_surface_area *
                (α * eccentricity[a] * axis_distance(a, interface_centroid)) *
                (α * eccentricity[b] * axis_distance(b, interface_centroid))
        end
        @sweep Metropolis(; temperature = 4.0)
    end
    function shape(σ, c)
        xs = [collect(Float64.(Tuple(I))) for I in findall(==(c), σ)]
        m = sum(xs) / length(xs)
        e = eigen(Symmetric(sum((x - m) * (x - m)' for x in xs)))
        λmin, λmax = e.values
        ε = λmax > 0 ? sqrt(max(1 - λmin / λmax, 0.0)) : 0.0
        return m, e.vectors[:, 2], ε
    end
    # pair => (links, the two readings' energies)
    function readings(σ; α = 1.0)
        ids = sort(setdiff(unique(σ), 0))
        sh = Dict(c => shape(σ, c) for c in ids)
        P = Dict{Tuple{Int, Int}, Vector{NTuple{2, Float64}}}()
        for I in CartesianIndices(σ), d in ((1, 0), (0, 1), (1, 1), (1, -1))
            J = I + CartesianIndex(d)
            checkbounds(Bool, σ, J) || continue
            a, b = Int(σ[I]), Int(σ[J])
            (a == 0 || b == 0 || a == b) && continue
            key = minmax(a, b)
            push!(get!(P, key, NTuple{2, Float64}[]), (Tuple(I) .+ Tuple(J)) ./ 2)
        end
        dist(c, p) = (
            (m, ax, _) = sh[c]; abs((p[1] - m[1]) * ax[2] - (p[2] - m[2]) * ax[1])
        )
        return Dict(
            key => begin
                (a, b), n = key, length(ps)
                pm = (sum(first, ps), sum(last, ps)) ./ n
                w = -n * α^2 * sh[a][3] * sh[b][3]
                mean_point = w * dist(a, pm) * dist(b, pm)
                da = sum(p -> dist(a, p), ps) / n
                db = sum(p -> dist(b, p), ps) / n
                per_link = w * da * db
                (n, mean_point, per_link)
            end for (key, ps) in P
        )
    end
    @testset "the per-link reading (P-Z9) as a reference, end-on" begin
        # cell 1 lies along x; cell 2 stands along y against cell 1's end (end-on for
        # cell 1); cell 3 lies along cell 1's side
        σ = zeros(Int32, 40, 40)
        σ[5:20, 10:12] .= 1
        σ[21:23, 5:20] .= 2
        σ[5:20, 13:15] .= 3
        p = PottsProblem(
            ZajacEnd(; name = :e), [ownership => σ, kind => fill(1, 3)], (0, 30); seed = 4
        )
        p0 = remake(p; p = [:α => 0.0])
        r = readings(σ)
        # the store's link counts are the traversal's, for the three pairs
        cell = p.u0.cell
        store = Dict(
            (c, Int(cell.pair_cell[j, c])) => Int(cell.pair_count[j, c])
                for c in 1:3 for j in axes(cell.pair_cell, 1)
                if cell.pair_count[j, c] > 0 && cell.pair_cell[j, c] > c
        )
        @test length(store) == 3
        @test store == Dict((Int(a), Int(b)) => Int(x[1]) for ((a, b), x) in r)
        # the side contact: the readings agree; end-on: the mean point lies on cell 1's
        # axis, so the default gives the pair no energy, while the per-link reading does
        @test r[(1, 3)][2] ≈ r[(1, 3)][3] rtol = 1.0e-12
        @test abs(r[(1, 2)][2]) < 1.0e-9
        @test r[(1, 2)][3] < -1
        # the DSL total is the traversal's mean-point reading, along a SequentialCPM run
        sol = solve(p, SequentialCPM(); saveat = 0:10:30)
        # (the mean-point total, how far the per-link total lies from it)
        totals = map(sol.u) do u
            q = readings(Array(u.ownership))
            Em = sum(x -> x[2], values(q))
            @test total_energy(p, u) - total_energy(p0, u) ≈ Em rtol = 1.0e-9 atol = 1.0e-9
            (Em, abs(sum(x -> x[3], values(q)) - Em))
        end
        Em, gaps = first.(totals), last.(totals)
        @test gaps[1] > 1
        @info "P-Z9: the mean-point total and |per-link − mean-point| along the run" Em gaps
    end
end

@testitem "interfaces: a full row during a run and the symmetric fast path" setup = [
    InterfacesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics, Test
    using PottsDynamics: CorePotts
    @testset "interfaces: a full row during a run" begin
        # each cell of the tiling touches at most 6 cells, so the start state fits 6
        # slots; at a high temperature a cell soon touches a 7th within one MCS
        @potts_model Six begin
            @kinds medium cell
            @parameters V₀ = 18.0
            @lattice Lattice((36, 30); neighborhood = Moore(1))
            @energy begin
                cells(cell) => 0.1 * (volume - V₀)^2
                interfaces(cell, cell; max_neighbors = 6) => common_surface_area
            end
            @sweep Metropolis(; temperature = 50.0)
        end
        p = PottsProblem(Six(; name = :s), tiling_op(), (0, 200); seed = 3)
        sol = @test_logs (:warn, r"max_neighbors") match_mode = :any solve(
            p, SequentialCPM(); save_everystep = false
        )
        @test sol.retcode == PottsDynamics.SciMLBase.ReturnCode.Failure
        # control: with room for every partner the same run succeeds
        @potts_model Roomy begin
            @kinds medium cell
            @parameters V₀ = 18.0
            @lattice Lattice((36, 30); neighborhood = Moore(1))
            @energy begin
                cells(cell) => 0.1 * (volume - V₀)^2
                interfaces(cell, cell; max_neighbors = 36) => common_surface_area
            end
            @sweep Metropolis(; temperature = 50.0)
        end
        p36 = PottsProblem(Roomy(; name = :r), tiling_op(), (0, 200); seed = 3)
        @test solve(p36, SequentialCPM(); save_everystep = false).retcode ==
            PottsDynamics.SciMLBase.ReturnCode.Success
    end
    @testset "interfaces: the symmetric term has no mean of two orders" begin
        # `(E(a, b) + E(b, a)) / 2`, the form of a term that is not symmetric
        mean2(x) = x isa Expr && (
            (
                x.head === :call && length(x.args) == 3 && x.args[1] === :/ &&
                    x.args[3] == 2 && x.args[2] isa Expr && x.args[2].head === :call &&
                    x.args[2].args[1] === :+
            ) || any(mean2, x.args)
        )
        @test !mean2(PottsDynamics.generated_code(ZajacI(; name = :z)).delta_H)
        # control: the term that is not symmetric has it
        @test mean2(PottsDynamics.generated_code(AsymI(; name = :a)).delta_H)
    end
end

@testitem "interfaces: refusals" setup = [InterfacesSetup] tags = [:potts, :symbolic] begin
    using PottsDynamics, Test
    using PottsDynamics: CorePotts
    @testset "interfaces: refusals" begin
        op = tiling_op()
        build(M; kw...) = PottsProblem(M(; name = :m, kw...), op, (0, 2))
        compile_error(f) = refusal(f) isa PottsDynamics.PottsCompileError
        # 3D
        @potts_model I3 begin
            @kinds medium cell
            @lattice Lattice((8, 8, 8))
            @energy interfaces(cell, cell) => common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        e = refusal(
            () -> PottsProblem(
                I3(; name = :m), [ownership => zeros(Int32, 8, 8, 8)], (0, 1)
            )
        )
        @test e isa PottsDynamics.PottsCompileError
        @test occursin("2D lattices only", sprint(showerror, e))
        # the medium kind
        @potts_model IMed begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(medium, cell) => common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        @test occursin("medium kind", refusal_text(() -> build(IMed)))
        # a quantity the copy changes
        @potts_model IVol begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => volume[a] * common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        @test occursin("which a copy changes", refusal_text(() -> build(IVol)))
        # a built-in of another domain
        @potts_model IOld begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => eccentricity[old] * common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        msg = refusal_text(() -> build(IOld))
        @test occursin("not available in an interfaces term", msg)
        # `axis_distance` of another point or cell, `interface_centroid` alone
        @potts_model IAx begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => axis_distance(a, b)
            @sweep Metropolis(; temperature = 6.0)
        end
        msg = refusal_text(() -> build(IAx))
        @test occursin("axis_distance(a, interface_centroid)", msg)
        @potts_model IC begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => 2 * interface_centroid
            @sweep Metropolis(; temperature = 6.0)
        end
        @test occursin("mean contact point", refusal_text(() -> build(IC)))
        # the interfaces names outside an interfaces term
        @potts_model IOut begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy cells(cell) => axis_distance(id, id)
            @sweep Metropolis(; temperature = 6.0)
        end
        @test compile_error(() -> build(IOut))
        msg = refusal_text(() -> build(IOut))
        @test occursin("only available in interfaces terms", msg)
        # `common_surface_area` of another pair
        @potts_model ICall begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => common_surface_area(a, a)
            @sweep Metropolis(; temperature = 6.0)
        end
        @test occursin("common_surface_area(a, b)", refusal_text(() -> build(ICall)))
        # `interface_links`: reserved for a per-link reading (D-386)
        @potts_model ILinks begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => sum(1 for l in interface_links)
            @sweep Metropolis(; temperature = 6.0)
        end
        e = refusal(() -> build(ILinks))
        @test e isa PottsDynamics.PottsCompileError
        @test occursin("D-386", sprint(showerror, e)) &&
            occursin("interface_links", sprint(showerror, e))
        # names that would collide with the store
        @potts_model IRes begin
            @kinds medium cell
            @variables pair_count(cell) = 0.0
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        msg = refusal_text(() -> build(IRes))
        @test occursin("columns of the per-pair contact store", msg)
        @potts_model IRel begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @neighborhoods contact_pairs = Moore(2)
            @energy interfaces(cell, cell) => common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        @test occursin("`contact_pairs` is reserved", refusal_text(() -> build(IRel)))
        # a weighted contact relation
        @potts_model IW begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @neighborhoods contact = Weighted(Moore(1), o -> 1 / sqrt(sum(abs2, o)))
            @energy interfaces(cell, cell) => common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        @test occursin("weighted", refusal_text(() -> build(IW)))
        # cell division: the store is not rebuilt
        @potts_model IDiv begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => common_surface_area
            @divide cells(cell) when = volume > 40
            @sweep Metropolis(; temperature = 6.0)
        end
        msg = refusal_text(() -> build(IDiv))
        @test occursin("@divide", msg) && occursin("not rebuilt", msg)
        # a kind change by `@transition` (a lifecycle phase too; #215 lifts this)
        @potts_model ITr begin
            @kinds medium cell other
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => common_surface_area
            @transition cells(cell) => other when = mcs == 2
            @sweep Metropolis(; temperature = 6.0)
        end
        msg = refusal_text(() -> build(ITr))
        @test occursin("@transition", msg) && occursin("not rebuilt", msg)
        # `interface_links` indexed or in arithmetic: the same refusal
        @potts_model ILinksIdx begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => interface_links[1] * common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        @potts_model ILinksMul begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => 2 * interface_links
            @sweep Metropolis(; temperature = 6.0)
        end
        for M in (ILinksIdx, ILinksMul)
            e = refusal(() -> build(M))
            @test e isa PottsDynamics.PottsCompileError &&
                occursin("D-386", sprint(showerror, e))
        end
        # the pair's names outside an interfaces term
        @potts_model ICsaOut begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy cells(cell) => common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        @potts_model ICsaEdge begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy contacts => common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        @potts_model ICentOut begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy cells(cell) => 2 * interface_centroid
            @sweep Metropolis(; temperature = 6.0)
        end
        @potts_model ICsaDrive begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy contacts => 1.0
            @drive copy => 0.1 * common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        @potts_model ICsaCons begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy contacts => 1.0
            @constraint common_surface_area > 0
            @sweep Metropolis(; temperature = 6.0)
        end
        @potts_model ICsaCopy begin
            @kinds medium cell
            @variables y(cell) = 0.0
            @lattice Lattice((36, 30))
            @energy contacts => 1.0
            @on_copy y[new] ~ common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        @potts_model ICsaTemp begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy contacts => 1.0
            @sweep Metropolis(; temperature = 6.0 + common_surface_area)
        end
        # the copy-time scopes: energy terms, drives, constraints, @on_copy, the
        # temperature
        for (M, n) in (
                (ICsaOut, "common_surface_area"), (ICsaEdge, "common_surface_area"),
                (ICsaDrive, "common_surface_area"), (ICsaCons, "common_surface_area"),
                (ICsaCopy, "common_surface_area"), (ICsaTemp, "common_surface_area"),
                (ICentOut, "interface_centroid"),
            )
            e = refusal(() -> build(M))
            @test e isa PottsDynamics.PottsCompileError
            @test occursin("`$n` is bound only in interfaces terms", sprint(showerror, e))
        end
        # between sweeps the name is the between-sweep `common_surface_area(a, b)` (#172,
        # D-392): the model builds and the value is the interface with the medium
        @potts_model ICsaObs begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy contacts => 1.0
            @observed begin
                n(cell) ~ common_surface_area(id, 0)
                m(cell) ~
                    sum(common_surface_area(id, k) for k in neighbors(id; medium = true))
            end
            @sweep Metropolis(; temperature = 6.0)
        end
        @test refusal(() -> build(ICsaObs)) === nothing
        obs = ICsaObs(; name = :m)
        σo = zeros(Int32, 36, 30)
        σo[10:14, 10:14] .= 1
        po = PottsProblem(obs, [ownership => σo, kind => [1]], (0, 2))
        sol = solve(po, SequentialCPM())
        @test sol[obs.n][end][1] > 0 && sol[obs.n][end] == sol[obs.m][end]
        # `max_neighbors` below 1
        @test refusal(
            () -> PottsDynamics.interfaces(1, 1; max_neighbors = 0)
        ) isa ArgumentError
        # control: the reference model builds
        @test refusal(() -> build(ZajacI)) === nothing
    end
end
