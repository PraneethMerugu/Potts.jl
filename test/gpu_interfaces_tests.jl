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
        @kinds medium cell
        @parameters begin
            λ = 2.0
            V₀ = 18.0
            J[kind, kind] = [0 8; 8 4]
            α[kind] = [0.0, 1.5]
        end
        @lattice Lattice((36, 30); neighborhood = Moore(1))
        @energy begin
            cells(cell) => λ * (volume - V₀)^2
            contacts => J[kind, neighbor_kind]
            interfaces(cell, cell) => -common_surface_area *
                (α[kind[a]] * eccentricity[a] * axis_distance(a, interface_centroid)) *
                (α[kind[b]] * eccentricity[b] * axis_distance(b, interface_centroid))
        end
        @sweep Metropolis(; temperature = 6.0)
    end
    σ = zeros(Int32, 36, 30)
    n = 0
    for j in 0:7, i in 0:(isodd(j) ? 3 : 4)
        n += 1
        x0, y0 = 4 + (isodd(j) ? 3 : 0) + 6i, 4 + 3j
        σ[x0:(x0 + 5), y0:(y0 + 2)] .= n
    end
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
    @testset "the store against a rebuild from σ at each save" begin
        for seed in 1:3
            sol = solve(
                remake(dev; seed), CheckerboardCPM(); backend, saveat = 0:5:20
            )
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
    @testset "the energy and the term's observables against the CPU" begin
        # (total energy, mean eccentricity, cell-cell contact links) after 20 MCS
        # (a solution's saved states are host states)
        function observe(u)
            ε = mean(c -> CorePotts.eccentricity(Float64, u.cell, lat, c), 1:n)
            links = sum(g[1] for (_, _, g) in CorePotts.interface_pairs(Float64, u, ctx))
            return (total_energy(cpu, u), ε, Float64(links))
        end
        run(p, alg, seed, α; kw...) = observe(
            solve(
                remake(p; seed, p = [:α => [0, α]]), alg; save_everystep = false, kw...
            ).u[end]
        )
        N = 64
        cpu_on = [run(cpu, CheckerboardCPM(), s, 1.5) for s in 1:N]
        cpu_off = [run(cpu, CheckerboardCPM(), s, 0.0) for s in (N + 1):(2N)]
        dev_on = [run(dev, CheckerboardCPM(), s, 1.5f0; backend) for s in 101:(100 + N)]
        dev_half = [
            run(dev, CheckerboardCPM(), s, 1.5f0 / sqrt(2.0f0); backend)
                for s in 101:(100 + N)
        ]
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
            # negative control: the term at half strength on the device (the eccentricity
            # and the links; the total energy moves with the term's own scale)
            k == 1 || @test !half.pass
        end
    end
end
