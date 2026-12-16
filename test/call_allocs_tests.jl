# The self-test of the zero-allocation helpers (D-403): `call_allocated`
# (test/shared/call_allocs.jl) and PottsModels' `own_allocated`
# (lib/PottsModels/test/shared/own_allocs.jl) count only the allocations made under the
# measured call. They must not count less than `@allocated` does for the call itself: for a
# call that allocates one `Vector{Float32}(undef, 100)` and takes a CheckerboardCPM step
# (CPU kernel launches), each gives the bytes of the vector alone. `@allocated` gives at
# least that; with no other task allocating meanwhile it gives exactly that, so its minimum
# over a few calls is that.

@testitem "call_allocated counts what @allocated counts" tags = [:potts, :qa] begin
    using Potts, Test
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
        op = Potts.layout(
            Potts.Tiling((4, 4); region = (5:20, 5:20), spacing = 2, kinds = [:A]), sys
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
