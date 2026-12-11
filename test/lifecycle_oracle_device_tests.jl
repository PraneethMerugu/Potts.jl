# The lifecycle tracker oracle (#213) on the device: `CheckerboardCPM` in Float32 (the
# device float; `SequentialCPM` runs on the host only). Each run is compared with the
# recount from its own σ, never with a CPU run (D-359, D-370).

@testitem "lifecycle oracle on the device: cell events and retirement" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :gpu, :device] begin
    using Potts
    backend = PottsDevices.device_backend()
    alg = CheckerboardCPM(; proposal = Moore(1))
    @testset "$name, $(lat[1])" for name in (:life, :retire), lat in LATTICES
        broken = known_broken(name, Float32)
        check_oracle(name, lat, alg; backend, T = Float32, broken)
    end
end

@testitem "lifecycle oracle on the device: clusters and @convert" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :gpu, :device] begin
    using Potts
    backend = PottsDevices.device_backend()
    alg = CheckerboardCPM(; proposal = Moore(1))
    @testset "$name, $(lat[1])" for name in (:cluster, :convert), lat in LATTICES
        broken = known_broken(name, Float32)
        check_oracle(name, lat, alg; backend, T = Float32, broken)
    end
end

@testitem "lifecycle oracle on the device: @create and declared trackers" setup = [
    LifecycleOracleSetup,
] tags = [:potts, :gpu, :device] begin
    using Potts
    backend = PottsDevices.device_backend()
    alg = CheckerboardCPM(; proposal = Moore(1))
    @testset "$name, $(lat[1])" for name in (:create, :declared), lat in LATTICES
        broken = known_broken(name, Float32)
        check_oracle(name, lat, alg; backend, T = Float32, broken)
    end
    # the per-pair store (pending #215; see lifecycle_oracle_tests.jl)
    @test_broken pair_store_oracle(alg; backend, T = Float32)
end
