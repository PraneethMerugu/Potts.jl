# The capacity messages (#122): a lifecycle whose divisions do not fit, and a state built
# with too few slots, say how many cell slots the run needs.

@testsetup module CP_capacity
using Test, CorePotts, Logging
using CorePotts: EVENT_NONE, EVENT_DIVIDE_CLUSTER, EVENT_DIVIDE, init_moments,
    init_clusters, with_capacity
include("shared/gg_model.jl")
include("shared/lifecycle.jl")
# the warning's key words and number: exact on the CPU without `RemoveTo`
const EXACT = "(the slots in use plus the daughters requested in the MCS that deferred)"
const NEED4 = Regex("deferred.*Raise `capacity` to at least 4 \\Q$(EXACT)\\E")
const NEED8 = Regex("deferred.*Raise `capacity` to at least 8 \\Q$(EXACT)\\E")
# a lower bound: the warning says so
const LOW = r"deferred.*Raise `capacity` to at least \d+; this count can be low"
include("shared/export_all.jl")
end

@testitem "capacity message: lone divisions name the slots in use plus the \
    daughters" setup = [CP_capacity] tags = [:corepotts, :lifecycle] begin
    @testset "capacity message: lone divisions ($(nameof(typeof(alg))))" for alg in (
            SequentialCPM(), CheckerboardCPM(),
        )
        lat = Lattice((30, 30))
        σ = zeros(Int32, 30, 30)
        σ[3:8, 3:8] .= 1
        σ[15:24, 15:20] .= 2
        # both cells divide at MCS 0: 2 slots in use + 2 daughters = 4 slots
        lc = Lifecycle(divide_at(0))
        run(capacity) = run_lifecycle(σ, [1, 2], lat, lc; capacity, alg)
        # no free slot: both divisions wait
        sol = @test_logs (:warn, NEED4) match_mode = :any run(2)
        @test sol.stats.lifecycle.deferred == 2 && sol.stats.lifecycle.divisions == 0
        # one free slot: cell 1 divides, cell 2 waits; the round still wanted 4 slots
        sol = @test_logs (:warn, NEED4) match_mode = :any run(3)
        @test sol.stats.lifecycle.deferred == 1 && sol.stats.lifecycle.divisions == 1
        # control: the number the message gives is enough
        sol = @test_logs min_level = Logging.Warn run(4)
        @test sol.stats.lifecycle.deferred == 0 && sol.stats.lifecycle.divisions == 2
    end
end

@testitem "capacity message: a cluster division counts every member's \
    daughter" setup = [CP_capacity] tags = [:corepotts, :lifecycle, :compartments] begin
    @testset "capacity message: a cluster ($(nameof(typeof(alg))))" for alg in (
            SequentialCPM(), CheckerboardCPM(),
        )
        # cluster {1, 2, 3} (cytoplasm 1 with nuclei 2 and 3) divides as a unit; lone
        # cell 4 divides alone; the nuclei's own divisions yield to the cluster's. 4 slots
        # in use + 3 member daughters + 1 = 8 slots
        lat = Lattice((40, 40))
        σ = zeros(Int32, 40, 40)
        σ[11:30, 11:24] .= 1
        σ[13:18, 15:20] .= 2
        σ[23:28, 15:20] .= 3
        σ[33:38, 30:37] .= 4
        function tr(st, p, ctx, key, mcs, c)
            mcs == 0 || return EVENT_NONE
            return c == 1 ? EVENT_DIVIDE_CLUSTER : EVENT_DIVIDE
        end
        function run(capacity)
            cell = merge(init_moments(σ, lat, 4), init_clusters(σ, Int32[1, 1, 1, 4], lat))
            st = with_capacity(initial_state(σ, Int32[1, 2, 2, 1]; cell), capacity)
            normal = (st, p, ctx, key, mcs, c) -> (0.0, 1.0)
            f = CPMFunction(
                gg_delta_H; temperature = gg_temperature, constraint = frozen_dynamics,
                lifecycle = Lifecycle(tr; normal, cluster_normal = normal)
            )
            return solve(PottsProblem(f, st, lat, (0, 1), gg_params()), alg)
        end
        # 2 free slots < 3 members: the cluster and cell 4 wait
        sol = @test_logs (:warn, NEED8) match_mode = :any run(6)
        @test sol.stats.lifecycle.deferred == 2
        # 3 free slots: the cluster divides, cell 4 waits
        sol = @test_logs (:warn, NEED8) match_mode = :any run(7)
        @test sol.stats.lifecycle.deferred == 1 && sol.stats.lifecycle.divisions == 3
        # control: 8 slots hold every division
        sol = @test_logs min_level = Logging.Warn run(8)
        @test sol.stats.lifecycle.deferred == 0 && sol.stats.lifecycle.divisions == 4
    end
end

@testitem "capacity message: with_capacity names the smallest capacity" setup = [
    CP_capacity,
] tags = [:corepotts, :lifecycle] begin
    st = initial_state(Int32[1 2; 3 3], [1, 1, 2])
    @test_throws "at least 3" with_capacity(st, 2)
    @test_throws ArgumentError with_capacity(st, 2)
    # control: the number it names is enough
    @test length(with_capacity(st, 3).cell.kind) == 3
end

@testitem "capacity message: with RemoveTo the number is a lower bound" setup = [
    CP_capacity,
] tags = [:corepotts, :lifecycle] begin
    using CorePotts: RemoveTo
    lat = Lattice((30, 30))
    σ = zeros(Int32, 30, 30)
    σ[3:8, 3:8] .= 1
    σ[15:24, 15:20] .= 2
    # a removal rule makes a second round that overwrites the scan's totals
    to(st, p, ctx, key, mcs, c, rule) = Int32(0)
    lc = Lifecycle(divide_at(0); remove = RemoveTo(to))
    sol = @test_logs (:warn, LOW) match_mode = :any run_lifecycle(
        σ, [1, 2], lat, lc; capacity = 2
    )
    @test sol.stats.lifecycle.deferred == 2
    # control: room for both daughters
    sol = @test_logs min_level = Logging.Warn run_lifecycle(
        σ, [1, 2], lat, lc; capacity = 4
    )
    @test sol.stats.lifecycle.divisions == 2
end

@testitem "capacity message: a region wait does not use up the capacity warning" setup = [
    CP_capacity,
] tags = [:corepotts, :lifecycle] begin
    I = CorePotts
    lat = Lattice((30, 30))
    σ = zeros(Int32, 30, 30)
    σ[3:8, 3:8] .= 1
    σ[15:24, 15:20] .= 2
    f = CPMFunction(
        gg_delta_H; commit! = gg_commit!, temperature = gg_temperature,
        constraint = frozen_dynamics, lifecycle = Lifecycle(divide_at(100))
    )
    st = lc_state(σ, [1, 2], lat; capacity = 4)
    integ = init(PottsProblem(f, st, lat, (0, 1), gg_params()), SequentialCPM())
    # the device counts the fold reads (host memory on the CPU)
    acc = integ.lcache.device.dv.acc
    # a wait for regions only: counted, no capacity warning
    acc[I._ACC_DEFERRED] += Int32(1)
    acc[I._ACC_REGIONS] += Int32(1)
    @test_logs min_level = Logging.Warn I._fold_lifecycle!(integ)
    @test integ.stats.lifecycle.deferred == 1
    # a later wait for slots warns, although the run already counted a deferral
    acc[I._ACC_DEFERRED] += Int32(1)
    @test_logs (:warn, r"deferred.*Raise `capacity`") match_mode = :any I._fold_lifecycle!(
        integ
    )
    # once per run
    acc[I._ACC_DEFERRED] += Int32(1)
    @test_logs min_level = Logging.Warn I._fold_lifecycle!(integ)
    # `reinit!` starts a new run, which warns again
    reinit!(integ)
    acc[I._ACC_DEFERRED] += Int32(1)
    @test_logs (:warn, r"deferred.*Raise `capacity`") match_mode = :any I._fold_lifecycle!(
        integ
    )
end


@testitem "capacity message: the count is exact only on the host without RemoveTo" setup = [
    CP_capacity,
] tags = [:corepotts, :lifecycle] begin
    using CorePotts: RemoveTo
    I = CorePotts
    CPU = CorePotts.KernelAbstractions.CPU
    lat = Lattice((30, 30))
    σ = zeros(Int32, 30, 30)
    σ[3:8, 3:8] .= 1
    σ[15:24, 15:20] .= 2
    function records(lc)
        f = CPMFunction(
            gg_delta_H; commit! = gg_commit!, temperature = gg_temperature,
            constraint = frozen_dynamics, lifecycle = lc
        )
        st = lc_state(σ, [1, 2], lat; capacity = 4)
        integ = init(PottsProblem(f, st, lat, (0, 1), gg_params()), SequentialCPM())
        return integ.lcache.device.rec
    end
    to(st, p, ctx, key, mcs, c, rule) = Int32(0)
    # a device backend stands in as an object that is not the host CPU
    struct NotHostBackend end
    plain = records(Lifecycle(divide_at(100)))
    removing = records(Lifecycle(divide_at(100); remove = RemoveTo(to)))
    @test plain.rt === nothing && removing.rt !== nothing
    # the host, no RemoveTo rule: exact
    @test I._capacity_exact(CPU(), plain)
    # a RemoveTo rule: a lower bound, also on the host
    @test !I._capacity_exact(CPU(), removing)
    # any backend that is not the host CPU: a lower bound
    @test !I.Exec.ishost(NotHostBackend())
    @test !I._capacity_exact(NotHostBackend(), plain)
    @test !I._capacity_exact(NotHostBackend(), removing)
end
