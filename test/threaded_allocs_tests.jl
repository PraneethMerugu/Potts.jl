# A warm `step!` allocates nothing at several threads (#240; D-404). On KernelAbstractions
# 0.9 every threaded CPU launch spawned tasks, which allocated (the lifecycle's scan count:
# 2,368 B a step at 4 threads). KernelAbstractions 0.10 runs a CPU launch on the calling
# thread or on its thread team (ThreadTeams), chosen per launch (`host_schedule`,
# KernelAbstractions 0.10.9 `src/pocl/compiler/execution.jl`): a launch of more than 8192
# work items always takes the team at 2 or more compute units, and a smaller launch of
# more than one workgroup takes it when its serial time estimate is at least 4 µs. A zero
# counts only on a launch that took the team, so each item states how it gets there.

# The checkerboard sweep: one work item per block, so a phase of more than 8192 blocks runs
# on the team every time, whatever its timing. 768² has 9216 blocks per phase (5184 at
# 576²), and runs 3.5 times faster at 4 threads than at 1 (D-404).
@testitem "a warm CheckerboardCPM step allocates nothing at four threads" tags = [
    :multithreaded,
] begin
    Threads.nthreads() >= 4 ||
        error("This testitem requires at least 4 Julia threads \
            (got $(Threads.nthreads())); run GROUP=Multithreaded with `julia -t 4`")
    using Potts, Test
    using Potts: CorePotts
    include(joinpath(@__DIR__, "shared", "call_allocs.jl"))
    @potts_model ThreadedCB begin
        @kinds medium dark light
        @parameters begin
            T = 10.0
            J[kind, kind] = [0 16 16; 16 2 11; 16 11 14]
        end
        @lattice Lattice((768, 768); neighborhood = Moore(1))
        @energy begin
            cells => (volume - 25)^2
            contacts => J[kind, neighbor_kind]
        end
        @sweep Metropolis(; temperature = T)
    end
    # 5² cells with a 1-site medium gap
    n = 768 ÷ 6
    σ = zeros(Int32, 768, 768)
    for i in 0:(n - 1), j in 0:(n - 1)
        σ[6i .+ (1:5), 6j .+ (1:5)] .= n * i + j + 1
    end
    kinds = [isodd(c) ? :dark : :light for c in 1:(n * n)]
    prob = PottsProblem(
        ThreadedCB(; name = :cb), [ownership => σ, kind => kinds], (0, 100); seed = 1
    )
    integ = init(
        prob, CheckerboardCPM(); save_start = false, save_end = false,
        save_everystep = false
    )
    # control: every phase launch has more work items than KernelAbstractions runs serially
    @test CorePotts.nblocks(integ.cache.layout) > 8192
    # Warm up and measure in one function call, so in one world: the first steps define a
    # method, and the first launch of a kernel in a newer world fills KernelAbstractions'
    # lookup cache for it (456 B, once; D-403), which a later top-level statement would
    # measure.
    function warm_bytes(integ)
        for _ in 1:3
            step!(integ)
        end
        return [call_allocated(step!, integ) for _ in 1:3]
    end
    @test warm_bytes(integ) == [0, 0, 0]
end

# The lifecycle launches (the second instance of #240): no division fires, so every step
# runs the quiet round, the scan's count. A CPU lifecycle launch has 2 work items per
# workgroup and the count one workgroup per tile (about √capacity tiles), so it never
# passes 8192 items. At capacity 64 the count is one workgroup and runs on the calling
# thread; at 4096 (64 workgroups) and 65536 (256) it took the team at 4 threads (a sample
# profile of warm steps shows the count's `run_team` and its chunks on the workers; D-404).
@testitem "a warm quiet lifecycle step allocates nothing at four threads" tags = [
    :multithreaded,
] begin
    Threads.nthreads() >= 4 ||
        error("This testitem requires at least 4 Julia threads \
            (got $(Threads.nthreads())); run GROUP=Multithreaded with `julia -t 4`")
    using Potts, Test
    include(joinpath(@__DIR__, "shared", "call_allocs.jl"))
    @potts_model ThreadedLife begin
        @kinds medium A
        @lattice Lattice((32, 32); neighborhood = Moore(1))
        @sweep Metropolis(; temperature = 10.0)
        @energy begin
            cells(A) => (volume - 25)^2
            contacts => 4.0 * (kind != neighbor_kind)
        end
        @divide cells(A) when = volume > 1000000
    end
    @potts_model ThreadedNoLife begin
        @kinds medium A
        @lattice Lattice((32, 32); neighborhood = Moore(1))
        @sweep Metropolis(; temperature = 10.0)
        @energy begin
            cells(A) => (volume - 25)^2
            contacts => 4.0 * (kind != neighbor_kind)
        end
    end
    σ = zeros(Int32, 32, 32)
    for (c, (i, j)) in enumerate(((8, 8), (8, 24), (24, 8), (24, 24)))
        σ[i .+ (0:4), j .+ (0:4)] .= c
    end
    op = [ownership => σ, kind => fill(:A, 4)]
    function warm(M, alg, capacity)
        prob = PottsProblem(M(; name = :l), op, (0, 100); seed = 1, capacity)
        integ = init(
            prob, alg; save_start = false, save_end = false, save_everystep = false
        )
        for _ in 1:3
            step!(integ)
        end
        return integ
    end
    function launches(integ)
        n = integ.stats.launches
        step!(integ)
        return integ.stats.launches - n
    end
    @testset "$(nameof(typeof(alg))), capacity $capacity" for alg in (
                SequentialCPM(), CheckerboardCPM(),
            ), capacity in (64, 4096, 65536)
        integ = warm(ThreadedLife, alg, capacity)
        # control: the lifecycle round launches every step
        @test launches(integ) > launches(warm(ThreadedNoLife, alg, capacity))
        @test [call_allocated(step!, integ) for _ in 1:3] == [0, 0, 0]
        @test integ.stats.lifecycle.divisions == 0
    end
end
