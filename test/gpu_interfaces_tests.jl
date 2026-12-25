# `interfaces(k, k)` on the device (W5.3d, D-386, #173 PR 3): the lockless CheckerboardCPM
# in Float32, which reads the per-pair contact store and the moments of other cells live
# (D-370). The store against a rebuild from σ at each save, and the statistics of the
# energy and of the term's observables against the CPU (Float64).

@testitem "interfaces on the device: the store and the statistics against the CPU" setup = [
    GpuSetup,
] tags = [:potts, :gpu, :device] begin
    using Statistics: mean
    # the Zajac term on the 36-cell tiling of the tier-2 test (interfaces_kinetics_tests.jl)
    @potts_model DeviceZajac begin
        @structural_parameters begin
            lattice = (36, 30)
            boundary = Periodic()
        end
        @kinds medium cell
        @parameters begin
            λ = 2.0
            V₀ = 18.0
            J[kind, kind] = [0 8; 8 4]
            α[kind] = [0.0, 1.5]
        end
        @lattice Lattice(lattice; boundary, neighborhood = Moore(1))
        @energy begin
            cells(cell) => λ * (volume - V₀)^2
            contacts => J[kind, neighbor_kind]
            interfaces(cell, cell) => -common_surface_area *
                (α[kind[a]] * eccentricity[a] * axis_distance(a, interface_centroid)) *
                (α[kind[b]] * eccentricity[b] * axis_distance(b, interface_centroid))
        end
        @sweep Metropolis(; temperature = 6.0)
    end
    # the same cells without the `interfaces` term: no contact store
    @potts_model DevicePlain begin
        @kinds medium cell
        @parameters J[kind, kind] = [0 8; 8 4]
        @lattice Lattice((36, 30); boundary = Periodic(), neighborhood = Moore(1))
        @energy begin
            cells(cell) => 2.0 * (volume - 18.0)^2
            contacts => J[kind, neighbor_kind]
        end
        @sweep Metropolis(; temperature = 6.0)
    end
    # 6 × 3 bricks in rows offset by half a brick (the tiling of
    # symbolic_interfaces_tests.jl)
    function tiling(dims)
        σ = zeros(Int32, dims)
        c = 0
        for j in 0:(div(dims[2] - 6, 3) - 1), i in 0:(div(dims[1] - 6 - 3isodd(j), 6) - 1)
            c += 1
            x0, y0 = 4 + 3isodd(j) + 6i, 4 + 3j
            σ[x0:(x0 + 5), y0:(y0 + 2)] .= c
        end
        return σ
    end
    σ = tiling((36, 30))
    n = Int(maximum(σ))
    op = [ownership => σ, kind => fill(1, n)]
    cpu = PottsProblem(DeviceZajac(; name = :c), op, (0, 20))
    dev = PottsProblem(DeviceZajac(; name = :d), op, (0, 20); T = Float32)
    lat = cpu.lattice
    ctx = (; lattice = lat, contact = cpu.contact, cpu.relations...)
    backend = PottsDevices.device_backend()
    # a row of the store: (partner, count, sums), in partner order
    function rows(cell)
        P, C, S = Array(cell.pair_cell), Array(cell.pair_count), Array(cell.pair_sum)
        return [
            sort(
                [
                    (P[j, c], C[j, c], S[2j - 1, c], S[2j, c])
                        for j in axes(P, 1) if C[j, c] > 0
                ]
            ) for c in axes(P, 2)
        ]
    end
    @testset "init warns about the default region (#242)" begin
        # the warnings of `f()` about the contact store (a lattice this small also warns
        # about its few blocks)
        function store_warnings(f)
            logs, _ = Test.collect_test_logs(f; min_level = Base.CoreLogging.Warn)
            return count(l -> occursin("per-pair contact store", l.message), logs)
        end
        start(p, alg; kw...) = store_warnings() do
            init(p, alg; save_everystep = false, kw...)
        end
        @test start(dev, CheckerboardCPM(); backend) == 1
        @test start(dev, CheckerboardCPM(; region = 1); backend) == 0
        @test start(dev, CheckerboardCPM(; region = 3); backend) == 0
        @test start(dev, CheckerboardCPM(); backend, verbose = false) == 0
        @test start(cpu, CheckerboardCPM()) == 0
        # a model without an `interfaces` term
        plain = PottsProblem(DevicePlain(; name = :p), op, (0, 20); T = Float32)
        @test start(plain, CheckerboardCPM(); backend) == 0
        # one warning for an ensemble, batched (the default on ROCm) and threaded
        short = remake(dev; tspan = (0, 1))
        for ensemble in ((), (EnsembleThreads(),))
            n = store_warnings() do
                solve(
                    EnsembleProblem(short), CheckerboardCPM(), ensemble...; backend,
                    trajectories = 8, save_everystep = false
                )
            end
            @test n == 1
        end
    end
    @testset "the store against a rebuild from σ at each save" begin
        ens = solve(
            EnsembleProblem(dev; prob_func = (q, ctx) -> remake(q; seed = ctx.sim_id)),
            CheckerboardCPM(); backend, trajectories = 3, saveat = 0:5:20
        )
        for sol in ens.u
            @test Symbol(sol.retcode) === :Success
            @test length(sol.u) == 5
            for u in sol.u
                own = Array(u.ownership)
                @test Array(u.cell.volume)[1:n] == [count(==(c), own) for c in 1:n]
                h = CorePotts.contact_pair_state(
                    own, lat, Moore(1), size(u.cell.pair_cell, 2);
                    degree = size(u.cell.pair_cell, 1), anchor = Array(u.cell.anchor)
                ).cell
                @test rows(u.cell) == rows(h)
            end
            # the run moved the cells: the check is not of the initial state only
            @test Array(sol.u[end].ownership) != σ
        end
    end
    @testset "the energy bookkeeping: exact with region = 3, bounded at the default" begin
        # (accepted ΔH − the trajectory's ΔH) / |trajectory's ΔH| over 20 MCS, and the
        # trajectory's ΔH. A copy changes the moments of its cells and with them every pair
        # of those cells; a concurrent work item about one cell away reads those moments
        # live, and neither copy counts the joint change of a pair they share (D-370). With
        # region = 3 the work items are 21 sites apart. Measured on ROCm (2026-12-10; runs
        # repeat from their seeds), seeds 1:16: on 256² at the default, 0.64 to 1.43 % of
        # the total change (mean −0.98 %), 4.7 to 13 % of the term's own change; with
        # region = 3, 3e-7. On 36 × 30 at the default, up to 10.8 % (seeds 1:3: −10.2,
        # +6.8 and −10.8 %).
        # On a closed lattice the store derives a partner's sums from the anchors
        # (`ContactPairs{R, true}`); the tiling is moved to the corner, so cells touch the
        # lattice's edges from the start.
        function bookkeeping(dims, alg, seeds; boundary = Periodic())
            σb = tiling(dims)
            closed = boundary isa Closed
            closed && (σb = circshift(σb, (-3, -3)))
            ob = [ownership => σb, kind => fill(1, Int(maximum(σb)))]
            host = PottsProblem(
                DeviceZajac(; name = :h, lattice = dims, boundary), ob, (0, 20)
            )
            d = PottsProblem(
                DeviceZajac(; name = :e, lattice = dims, boundary), ob, (0, 20);
                T = Float32, track = (:energy_change,)
            )
            @test CorePotts._closed_pairs(d.relations.contact_pairs) === closed
            sols = solve(
                EnsembleProblem(
                    d; prob_func = (q, ctx) -> remake(q; seed = seeds[ctx.sim_id])
                ),
                alg; backend, trajectories = length(seeds), save_everystep = false
            ).u
            return map(sols) do sol
                own = Array(sol.u[end].ownership)
                edge = count(!=(0), own[[1, end], :]) + count(!=(0), own[:, [1, end]])
                closed && @test edge > 0
                dH = total_energy(host, sol.u[end]) - total_energy(host, sol.u[1])
                ((sol.stats.accepted_energy_change - dH) / abs(dH), dH)
            end
        end
        exact = bookkeeping((256, 256), CheckerboardCPM(; region = 3), 1:3)
        exact_closed = bookkeeping(
            (256, 256), CheckerboardCPM(; region = 3), 1:3; boundary = Closed()
        )
        default = bookkeeping((256, 256), CheckerboardCPM(), 1:3)
        small = bookkeeping((36, 30), CheckerboardCPM(), 1:3)
        @info(
            "interfaces on the device: the energy bookkeeping", exact, exact_closed,
            default, small
        )
        # 3403 cells: a large change, so the relative checks are not trivial
        @test all(x -> abs(x[2]) > 1.0e4, exact) && all(x -> abs(x[2]) > 1.0e4, default)
        @test all(x -> abs(x[2]) > 1.0e4, exact_closed)
        @test all(x -> abs(x[1]) <= 1.0e-4, exact)
        @test all(x -> abs(x[1]) <= 1.0e-4, exact_closed)
        # the documented bound at the default (256², the worst of 16 seeds was 1.43 %)
        @test all(x -> abs(x[1]) <= 0.02, default)
        # D-370's 1 % does not hold at the default on the device
        @test_broken all(x -> abs(x[1]) <= 0.01, small)
    end
    @testset "the energy and the term's observables against the CPU" begin
        # (total energy, mean eccentricity, cell-cell contact links) after 20 MCS
        # (a solution's saved states are host states)
        function observe(u)
            ε = mean(c -> CorePotts.eccentricity(Float64, u.cell, lat, c), 1:n)
            links = sum(g[1] for (_, _, g) in CorePotts.interface_pairs(Float64, u, ctx))
            return (total_energy(cpu, u), ε, Float64(links))
        end
        function run_arm(p, alg, offset, α, n; kw...)
            return solve(
                EnsembleProblem(
                    p;
                    prob_func = (q, ctx) -> remake(
                        q; seed = offset + ctx.sim_id, p = [:α => [0, α]]
                    ),
                    output_func = (sol, ctx) -> (observe(sol.u[end]), false)
                ),
                alg; trajectories = n, save_everystep = false, kw...
            ).u
        end
        N = 64
        cpu_on = run_arm(cpu, CheckerboardCPM(), 0, 1.5, N)
        cpu_off = run_arm(cpu, CheckerboardCPM(), N, 0.0, N)
        dev_on = run_arm(dev, CheckerboardCPM(), 100, 1.5f0, N; backend)
        dev_half = run_arm(dev, CheckerboardCPM(), 100, 1.5f0 / sqrt(2.0f0), N; backend)
        for k in 1:3
            x, y = getindex.(cpu_on, k), getindex.(cpu_off, k)
            effect = abs(mean(x) - mean(y))
            on = stat_accept(getindex.(dev_on, k), x; margin = 0.2 * effect, alpha = 1.0e-3)
            half = stat_accept(
                getindex.(dev_half, k), x; margin = 0.2 * effect, alpha = 1.0e-3
            )
            @info "interfaces, device vs CPU checkerboard" k mean(x) mean(y) mean(
                getindex.(dev_on, k)
            ) mean(getindex.(dev_half, k)) on.pvalue half.pvalue
            @test on.pass
            # negative control: the term at half strength on the device, on the
            # eccentricity and the links. Not on the total energy: the half-strength run
            # shifts it by about 94, about the margin (95), so it cannot resolve there.
            k == 1 || @test !half.pass
        end
    end
end
