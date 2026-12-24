# The lifecycle tracker oracle (#213) on four CPU threads: the matrix of
# lifecycle_oracle_tests.jl, where the lifecycle's launches split their work items over
# the threads. Every tracker equals the recount from σ after each stage.

@testitem "lifecycle oracle on four threads" setup = [
    LifecycleOracleSetup,
] tags = [:multithreaded] begin
    using PottsDynamics
    Threads.nthreads() >= 4 ||
        error("This testitem requires at least 4 Julia threads \
            (got $(Threads.nthreads())); run GROUP=Multithreaded with `julia -t 4`")
    algs = (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))
    @testset "$name, $(lat[1]), $(nameof(typeof(alg))), $T" for (name, T) in (
                (:life, Float64), (:deferred, Float64), (:retire, Float64),
                (:cluster, Float64), (:convert, Float64), (:chain, Float64),
                (:create, Float64), (:declared, Float64), (:declared, Float32),
                (:declared_int, Float64),
            ),
            lat in LATTICES, alg in algs

        check_oracle(name, lat, alg; T, broken = known_broken(name, T))
    end
    @testset "the per-pair store without the lifecycle, $(lat[1])" for lat in LATTICES
        res = store_run(lat, algs[2])
        @test any(!=(0), res.cells[end].pair_cell)
        @test all(s -> s.pairs === true && isempty(failing(s)), res.stages)
    end
    # the per-pair store under the lifecycle (pending #215; see lifecycle_oracle_tests.jl;
    # the CorePotts fixture in Float32, whose site minima are exact)
    @testset "the per-pair store, $name, $(lat[1]) (pending #215)" for (name, lat, T) in (
            (:life, LATTICES[1], Float64), (:declared, LATTICES[3], Float32),
        )
        r = pair_store_oracle(name, lat, algs[2]; T)
        @test r === true || r === :refused
        @test_broken r === true
    end
end
