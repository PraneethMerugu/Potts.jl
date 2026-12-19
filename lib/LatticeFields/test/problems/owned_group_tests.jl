# The group layer on a builder program: `advance!` of a `GroupRuntime` equals the
# integrator's step, `ends_in = :slot1` brings an odd count back to slot 1 with the same
# values, and the runtime's host parts allocate nothing (AllocCheck, and `@allocated` of a
# warm `advance!`).

@testsetup module LF_problems_owned_group
using Test, LatticeFields
# imports an earlier file made in the old single Main
using LatticeFields.Solvers: V
include("../host_runner.jl")
include("../fixtures.jl")
include("../shared/problems_owned.jl")
using LatticeFields.Problems: Problems as LFP, FieldProblem, ExplicitEuler, LatticeIndex,
    FieldSlot
using AllocCheck: check_allocs
using CommonSolve: init, step!
using SciMLBase: ReturnCode
include("../shared/export_all.jl")
end

@testitem "GroupRuntime: advance!, ends_in = :slot1, no allocation" setup = [
    LF_problems_owned_group,
] tags = [
    :latticefields, :problems,
] begin
    @testset "GroupRuntime: advance!, ends_in = :slot1, no allocation" begin
        dims = (12, 10)
        u0 = rand(Xoshiro(5), Float32, prod(dims))
        ix = LatticeIndex(;
            variables = [:u => FieldSlot(1:prod(dims), dims)], parameters = [
                :D =>
                    1,
            ]
        )
        prob = FieldProblem(
            euler2(dims), Float64.(u0), (0.0, 0.1), [0.5];
            state = ["u"], kind = :rate, index = ix
        )
        alg = ExplicitEuler(; substeps = 3)
        a, b = init(prob, alg; dt = 0.05), init(prob, alg; dt = 0.05)
        ra = only(a.runtimes)
        @test ra.ends_in === :parity && ra.n == 3
        # a runtime bound to `b`'s store, ending in slot 1
        rb = LFP.bind_group(
            prob.group, alg, b.store, copy(prob.p); n = 3, dt = 0.05, c = 0.0,
            ends_in = :slot1,
            backend = prob.backend, options = prob.options, V = Float64
        )
        @test LFP.advance!(ra, (0.0, 0)) == ReturnCode.Success
        @test LFP.advance!(rb, (0.0, 0)) == ReturnCode.Success
        # odd count: slot 2, or back in slot 1
        @test a.store.cur[1] == 2 && b.store.cur[1] == 1
        @test Array(a.store.flat[2]) == Array(b.store.flat[1])          # the same values
        # the host parts of a step allocate nothing
        @test isempty(check_allocs(LFP._swap!, (typeof(ra.store.cur), typeof(ra.swaps))))
        # The copy back to slot 1 is one host launch (`Exec.launch!`). Its loop is checked
        # statically, as in exec_tests.jl. The thread team's path (ThreadTeams: runtime
        # calls, a job slot made once) is not AllocCheck-clean, and 12 × 10 sites never
        # take it; test/threaded_allocs_tests.jl checks its 0 B at four threads.
        d, s = only(rb.copies)
        @test isempty(
            check_allocs(
                LatticeFields.Exec._host_loop!,
                (typeof(LFP._copy_body!), Int, Tuple{typeof(d), typeof(s)})
            )
        )
        warm(rt) = (LFP.advance!(rt, (0.0, 0)); @allocated LFP.advance!(rt, (0.0, 0)))
        @test warm(ra) == 0 && warm(rb) == 0
        @test_throws ArgumentError LFP.bind_group(
            prob.group, alg, b.store, copy(prob.p); n = 3, dt = 0.05, c = 0.0,
            ends_in = :last, backend = prob.backend, options = prob.options, V = Float64
        )
    end
end

# Past `HOST_GRAIN` sites (128 × 96 = 12,288) the copy back to slot 1 is one host launch,
# which takes the thread team at more than one thread. This suite runs at one thread, so
# here it is the plain loop; test/threaded_allocs_tests.jl checks the team's 0 B at four
# threads. The same values, and a warm `advance!` that allocates nothing.
@testitem "GroupRuntime: ends_in = :slot1 past HOST_GRAIN, no allocation" setup = [
    LF_problems_owned_group,
] tags = [
    :latticefields, :problems,
] begin
    using LatticeFields: Exec
    @testset "GroupRuntime: ends_in = :slot1 past HOST_GRAIN, no allocation" begin
        dims = (128, 96)
        @test prod(dims) > Exec.HOST_GRAIN
        u0 = rand(Xoshiro(6), Float32, prod(dims))
        ix = LatticeIndex(;
            variables = [:u => FieldSlot(1:prod(dims), dims)], parameters = [:D => 1]
        )
        prob = FieldProblem(
            euler2(dims), Float64.(u0), (0.0, 0.1), [0.5];
            state = ["u"], kind = :rate, index = ix
        )
        alg = ExplicitEuler(; substeps = 3)
        a, b = init(prob, alg; dt = 0.05), init(prob, alg; dt = 0.05)
        ra = only(a.runtimes)
        rb = LFP.bind_group(
            prob.group, alg, b.store, copy(prob.p); n = 3, dt = 0.05, c = 0.0,
            ends_in = :slot1,
            backend = prob.backend, options = prob.options, V = Float64
        )
        @test LFP.advance!(ra, (0.0, 0)) == ReturnCode.Success
        @test LFP.advance!(rb, (0.0, 0)) == ReturnCode.Success
        @test a.store.cur[1] == 2 && b.store.cur[1] == 1
        @test Array(a.store.flat[2]) == Array(b.store.flat[1])
        warm(rt) = (LFP.advance!(rt, (0.0, 0)); @allocated LFP.advance!(rt, (0.0, 0)))
        @test warm(rb) == 0
        # `warm` advanced `rb` two more windows; `ra` takes the same two: still equal
        for _ in 1:2
            LFP.advance!(ra, (0.0, 0))
        end
        @test a.store.cur[1] == 2 && Array(a.store.flat[2]) == Array(b.store.flat[1])
    end
end
