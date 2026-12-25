# The self-test of the zero-allocation helpers (D-403): `call_allocated`
# (test/shared/call_allocs.jl) and PottsModels' `own_allocated`
# (lib/PottsModels/test/shared/own_allocs.jl) count the allocations made by the measured
# call or by our code on any thread. They must not count less than `@allocated` does for
# the call itself: for a call that allocates one `Vector{Float32}(undef, 100)` and takes a
# CheckerboardCPM step (CPU kernel launches), each gives the bytes of the vector alone.
# `@allocated` gives at least that; with no other task allocating meanwhile it gives
# exactly that, so its minimum over a few calls is that.

@testitem "call_allocated counts what @allocated counts" tags = [:potts, :qa] begin
    using PottsDynamics, Test
    include(
        joinpath(@__DIR__, "..", "lib", "PottsModels", "test", "shared", "own_allocs.jl")
    )
    @potts_model CallAllocs begin
        @kinds medium A
        @parameters T = 5.0
        @lattice Lattice((24, 24); neighborhood = Moore(1))
        @energy begin
            cells => (volume - 20.0)^2
            contacts => 4.0 * (kind != neighbor_kind)
        end
        @sweep Metropolis(; temperature = T)
    end
    # in a function, so the integrator and the calls are locals, not globals of the item
    function measure()
        sys = CallAllocs(; name = :ca)
        op = PottsDynamics.layout(
            PottsDynamics.Tiling((4, 4); region = (5:20, 5:20), spacing = 2, kinds = [:A]),
            sys
        )
        integ = init(
            PottsProblem(sys, op, (0, 1000); seed = 1), CheckerboardCPM();
            save_everystep = false
        )
        step!(integ)
        step!(integ)
        # the vector is stored, so the compiler cannot drop it
        sink = Ref{Any}(nothing)
        vector() = (sink[] = Vector{Float32}(undef, 100); nothing)
        vector()
        vector_bytes = @allocated vector()
        # a step with the vector: the step allocates nothing, so the call costs the vector
        call() = (vector(); step!(integ); nothing)
        call()
        helper = [call_allocated(call) for _ in 1:5]
        own = [own_allocated(call) for _ in 1:5]
        raw = [(@allocated call()) for _ in 1:5]
        # a call that allocates nothing
        quiet() = (step!(integ); nothing)
        quiet()
        return (; vector_bytes, helper, own, raw, quiet = call_allocated(quiet))
    end
    m = measure()
    @test m.vector_bytes > 0
    @test all(==(m.vector_bytes), m.helper)
    @test all(==(m.vector_bytes), m.own)
    @test all(>=(m.vector_bytes), m.raw)
    @test minimum(m.raw) == m.vector_bytes
    @test m.quiet == 0
end

# The call's own work on other threads (D-403): `call_allocated` also keeps the allocations
# whose stack has a frame of our packages, so the chunks of a threaded host loop (thread
# team workers, LatticeFields' `_host_threaded!`) and a task the call spawns count as
# `@allocated` counts them. `_measured_call` alone would drop them: the frame filter of the
# first version, kept here as `call_only` to show that each arm runs off the calling task.
# Each arm is measured against the same call with a body that allocates nothing, so what
# is compared is the body's bytes: `Profile.Allocs` reports an object's own size, and
# `@allocated` its size in the GC, which rounds some objects up (the `Task` of a spawn: 304
# against 320 B on Julia 1.13).
@testitem "call_allocated counts the call's work on other threads" tags = [
    :multithreaded,
] begin
    Threads.nthreads() >= 2 ||
        error("This testitem requires at least 2 Julia threads \
            (got $(Threads.nthreads())); run GROUP=Multithreaded with `julia -t 4`")
    using PottsDynamics, Test
    using PottsDynamics: LatticeFields
    include(joinpath(@__DIR__, "shared", "call_allocs.jl"))
    cpu = PottsDynamics.CorePotts.KernelAbstractions.CPU()
    # (a) a threaded host loop whose body allocates: n past the grain, so it runs in
    # chunks on the thread team's workers
    n = 4 * LatticeFields.Exec.HOST_GRAIN
    out = Vector{Any}(undef, n)
    body(i, out) = (out[i] = Vector{Float32}(undef, 4); nothing)
    body0(i, out) = (out[i] = nothing; nothing)
    hostloop(out) = LatticeFields.Exec.host_launch!(body, length(out), (out,))
    hostloop0(out) = LatticeFields.Exec.host_launch!(body0, length(out), (out,))
    # (b) a task, spawned in the call, that runs our code, which allocates
    sink = Ref{Any}(nothing)
    work() = (sink[] = Vector{Float32}(undef, 100); nothing)
    work0() = nothing
    spawned(b) = wait(Threads.@spawn LatticeFields.Exec._compile_job!(b, work))
    spawned0(b) = wait(Threads.@spawn LatticeFields.Exec._compile_job!(b, work0))
    # the bytes under `_measured_call` alone, of the last profiled call
    call_only() = sum(
        a -> any(fr -> fr.func === :_measured_call, a.stacktrace) ? a.size : 0,
        Profile.Allocs.fetch().allocs; init = 0
    )
    function measure(f, args...)
        f(args...)
        f(args...)
        helper = [call_allocated(f, args...) for _ in 1:5]
        raw = [(@allocated f(args...)) for _ in 1:5]
        Profile.Allocs.clear()
        Profile.Allocs.@profile sample_rate = 1 _measured_call(f, args...)
        only_call = call_only()
        Profile.Allocs.clear()
        return (; helper, raw = minimum(raw), only_call)
    end
    @testset "$label" for (label, f, f0, args) in (
            ("a threaded host loop", hostloop, hostloop0, (out,)),
            ("a spawned task", spawned, spawned0, (cpu,)),
        )
        m = measure(f, args...)
        m0 = measure(f0, args...)
        @test all(==(first(m.helper)), m.helper)
        @test all(==(first(m0.helper)), m0.helper)
        body_raw = m.raw - m0.raw
        @test body_raw > 0
        @test first(m.helper) - first(m0.helper) == body_raw
        # the arm runs off the calling task: `_measured_call` alone misses the body
        @test m.only_call - m0.only_call < body_raw
    end
end
