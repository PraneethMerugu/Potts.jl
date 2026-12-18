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

# The host field step of a coupled model (#323 Rank 3): the mask launch clamps the sites it
# marks (`_mask_fuse`, as on a device), and an odd substep count copies slot 2 back to
# slot 1 (`ends_in = :slot1`) by one host launch, so both take the thread team past
# `HOST_GRAIN` sites. At 100² (10,000 sites) a warm step allocates nothing and equals a
# hand step: the mask clamped at the window's start, then three FTCS substeps, each
# storing the masked value.
@testitem "a warm masked field step allocates nothing at four threads" tags = [
    :multithreaded,
] begin
    Threads.nthreads() >= 4 ||
        error("This testitem requires at least 4 Julia threads \
            (got $(Threads.nthreads())); run GROUP=Multithreaded with `julia -t 4`")
    using Potts, Test
    using Potts: CorePotts, LatticeFields
    include(joinpath(@__DIR__, "shared", "call_allocs.jl"))
    include(joinpath(@__DIR__, "shared", "field_pde.jl"))
    using .FieldPDE: FieldPDE
    tc, tka = FieldPDE.@variables tmc(..) tmk(..)::Bool [input = true]
    tv = only(FieldPDE.@parameters tmv = 1.0)
    X = (FieldPDE.t, FieldPDE.x, FieldPDE.y)
    sys = FieldPDE.pdesys(
        [FieldPDE.Dt(tc(X...)) ~ 0.2 * FieldPDE.laplacian(tc(X...))],
        [tc(0, X[2], X[3]) ~ 0.0, tc(X...) ~ FieldPDE.masked(tka(X...), tv)],
        (100, 100), [tc(X...), tka(X...)], [tv]
    )
    @potts_model ThreadedMask begin
        @kinds medium A
        @lattice Lattice((100, 100); boundary = Closed())
        @energy cells(A) => (volume - 25.0)^2
        @fields sys (tka => kind == A)
        @sweep Metropolis(; temperature = 20.0)
    end
    # 5² cells on a 10-site pitch
    σ = zeros(Int32, 100, 100)
    for i in 0:9, j in 0:9
        σ[10i .+ (3:7), 10j .+ (3:7)] .= 10i + j + 1
    end
    prob = PottsProblem(
        ThreadedMask(; name = :m), [ownership => σ, kind => fill(:A, 100)], (0, 100);
        seed = 3, field_solver = ExplicitEuler(substeps = 3)
    )
    integ = init(
        prob, SequentialCPM(); save_start = false, save_end = false,
        save_everystep = false
    )
    rt = CorePotts._runtime(integ.ctx.__fields1)
    # the clamp is in the mask launch; the copy back to slot 1 runs every step
    @test isempty(rt.stepclamps)
    @test rt.ends_in === :slot1 && rt.n == 3 && !isempty(rt.copies)
    @test length(first(first(rt.copies))) > LatticeFields.Exec.HOST_GRAIN
    # one window: the masked value at the sites of `m`, then three FTCS substeps (closed
    # boundary), each storing the value there
    function hand(c0, m)
        c = ifelse.(m, 1.0, c0)
        for _ in 1:3
            new = similar(c)
            for j in 1:100, i in 1:100
                lap = 0.0
                for (a, b) in ((i + 1, j), (i - 1, j), (i, j + 1), (i, j - 1))
                    (1 <= a <= 100 && 1 <= b <= 100) && (lap += c[a, b] - c[i, j])
                end
                new[i, j] = c[i, j] + 1 / 3 * (0.2 * lap)
            end
            c = ifelse.(m, 1.0, new)
        end
        return c
    end
    function warm_bytes(integ)
        for _ in 1:3
            step!(integ)
        end
        return [call_allocated(step!, integ) for _ in 1:3]
    end
    @test warm_bytes(integ) == [0, 0, 0]
    c0 = copy(current_state(integ).site.tmc)
    step!(integ)
    m = current_state(integ).ownership .!= 0
    # control: the mask moved onto sites that did not hold the value
    @test any(m .& (c0 .!= 1.0))
    @test maximum(abs.(current_state(integ).site.tmc .- hand(c0, m))) < 1.0e-14
end
