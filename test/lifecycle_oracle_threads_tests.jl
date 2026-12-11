# The lifecycle tracker oracle (#213) on four CPU threads: the matrix of
# lifecycle_oracle_tests.jl, where the lifecycle's launches split their work items over
# the threads. Every tracker equals the recount from σ after each stage.

@testitem "lifecycle oracle on four threads" setup = [
    LifecycleOracleSetup,
] tags = [:multithreaded] begin
    using Potts
    Threads.nthreads() >= 4 ||
        error("This testitem requires at least 4 Julia threads \
            (got $(Threads.nthreads())); run GROUP=Multithreaded with `julia -t 4`")
    @testset "$name, $(lat[1]), $(nameof(typeof(alg))), $T" for (name, T) in (
                (:life, Float64), (:retire, Float64), (:cluster, Float64),
                (:convert, Float64), (:create, Float64), (:declared, Float64),
                (:declared, Float32),
            ),
            lat in LATTICES,
            alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

        check_oracle(name, lat, alg; T, broken = known_broken(name, T))
    end
    @testset "the per-pair store (pending #215)" begin
        @test_broken pair_store_oracle(CheckerboardCPM(; proposal = Moore(1)))
    end
end
