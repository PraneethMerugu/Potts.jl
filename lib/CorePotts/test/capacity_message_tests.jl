# The capacity messages (#122): a lifecycle whose divisions do not fit, and a state built
# with too few slots, say how many cell slots the run needs.

@testsetup module CP_capacity
using Test, CorePotts, Logging
include("shared/gg_model.jl")
include("shared/lifecycle.jl")
# the warning's key words and number
const NEED4 = r"deferred.*Raise `capacity` to at least 4\b"
const NEED8 = r"deferred.*Raise `capacity` to at least 8\b"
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
