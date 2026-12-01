# Compartment clusters in the lifecycle pipeline on four CPU threads: the slot launches
# (trigger, prepare, mark, rewrite) split the slots into one block per workgroup, and each
# thread runs its own blocks. Random models with and without a dead root must equal the
# serial reference of CorePotts' cluster items (`lib/CorePotts/test/shared`) after every
# MCS, with every tracker equal to a recount.

@testsetup module LifecycleClustersThreadsSetup
include(
    joinpath(@__DIR__, "..", "lib", "CorePotts", "test", "shared", "lifecycle_clusters.jl")
)
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "lifecycle clusters: the serial reference on four threads" setup = [
    LifecycleClustersThreadsSetup,
] tags = [:multithreaded] begin
    Threads.nthreads() >= 4 ||
        error("This testitem requires at least 4 Julia threads \
            (got $(Threads.nthreads())); run GROUP=Multithreaded with `julia -t 4`")
    rng = Xoshiro(2028)
    r = (0.03, 0.05, 0.03, 0.05, 0.25, 0.1)
    cases = (
        (Lattice((40, 40)), 30, 8, 10, Float64),
        (Lattice((64, 64)), 120, 30, 40, Int32),
    )
    for (lat, n, ncl, spare, S) in cases, dead_root in (false, true)
        prob = cl_problem(rng, lat; n, ncl, spare, r, S, dead_root)
        res = cl_compare(prob, 12)
        # one workgroup per thread: the slots split into blocks
        @test res.integ.lcache.device.items >= 4
        @test res.same
        @test res.recount
        @test res.stats == res.rstats
        @test res.stats.divisions > 0
        @test res.cover.clusters > 0 && res.cover.reroots > 0
    end
end
