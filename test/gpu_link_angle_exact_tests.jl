# Link and angle terms with after-copy cell values on the device (#232, D-398): the
# lockless CheckerboardCPM in Float32, its summed ΔH of the committed copies against the
# change of the host's Float64 total energy. The CPU oracle is link_angle_exact_tests.jl.

@testitem "link and angle terms on the device: exact ΔH bookkeeping (D-398)" setup = [
    GpuSetup,
] tags = [:potts, :gpu, :device] begin
    # chains of six cells in rows; the cells start at 25 sites and grow towards 30, so the
    # descriptors, volumes and surfaces of the linked cells change through the run. The
    # link term reads `volume[a]` alone too, so `a` is the predecessor (D-398).
    @potts_model DeviceLinkExact begin
        @kinds medium seg
        @parameters begin
            k = 10.0
            V₀ = 30.0
        end
        @relationship chain(cell, cell) ordered = true
        @lattice Lattice((64, 64); boundary = Closed(), neighborhood = Moore(1))
        @energy begin
            cells => (volume - V₀)^2
            contacts => 4.0
            links(chain) => k * (eccentricity[a] + eccentricity[b]) * distance +
                (volume[a] + volume[b]) / 30 * (distance - 5)^2 + volume[a] / 30 * distance
            angles(chain) => k * (major_length[pivot] / 10 + surface[a] / 100) * curvature^2
        end
        @sweep Metropolis(; temperature = 6.0)
    end
    # four rows of zigzag chains of six 5 × 5 cells
    function rows()
        σ = zeros(Int32, 64, 64)
        links = Tuple{Int, Int}[]
        c = 0
        for r in 0:3, i in 1:6
            c += 1
            x0, y0 = 4 + 5(i - 1), 4 + 15r + (iseven(i) ? 2 : 0)
            σ[x0:(x0 + 4), y0:(y0 + 4)] .= c
            i > 1 && push!(links, (c - 1, c))
        end
        return σ, links
    end
    σ, links = rows()
    op = [ownership => σ, :chain => links]
    host = PottsProblem(DeviceLinkExact(; name = :h), op, (0, 20))
    dev = PottsProblem(
        DeviceLinkExact(; name = :d), op, (0, 20); T = Float32, track = (:energy_change,)
    )
    backend = PottsDevices.device_backend()
    # region = 3: concurrent work items are 21 sites apart, more than any link or triple
    # spans, so no two copies in flight share a link or a triple (D-370)
    ens = solve(
        EnsembleProblem(dev; prob_func = (q, ctx) -> remake(q; seed = ctx.sim_id)),
        CheckerboardCPM(; region = 3); backend, trajectories = 3, save_everystep = false
    )
    for (seed, sol) in enumerate(ens.u)
        @test Symbol(sol.retcode) === :Success
        dH = total_energy(host, sol.u[end]) - total_energy(host, sol.u[1])
        rel = (sol.stats.accepted_energy_change - dH) / abs(dH)
        @info "link and angle terms on the device: the energy bookkeeping" seed dH rel
        # the run changes the energy by far more than round-off (|dH| was 85 to 273 over
        # seeds 1:8 on ROCm)
        @test abs(dH) > 50
        # Float32 ΔH summed over the accepted copies against the Float64 host totals:
        # |rel| was at most 6.9e-7 (about 6 eps(Float32)) over seeds 1:8 on ROCm. The
        # bound leaves a factor of about 14; a link or angle term evaluated without the
        # after-copy values is off by O(1) per copy on the CPU oracle (8.6 to 394 for the
        # descriptor terms on main), far above it.
        @test abs(rel) <= 1.0e-5
    end
end
