# `per_length_scale` (AUTHORING §12.1, issue #176): the per-length constant of a relation
# against Morpheus's `CPMShape::BoundaryLengthScaling` tables, and its refusals. The model
# tests are in the root test/per_length_tests.jl.

@testitem "per_length_scale: Morpheus's tables and refusals" tags = [
    :corepotts, :per_length,
] begin
    using CorePotts, Test
    @testset "per_length_scale: Morpheus's tables and refusals" begin
        # Morpheus core/cpm_shape.cpp on branch `main` (AUTHORING §12.9), NeighborOrder 1–8,
        # printed to 4 significant figures; the closed form is within 0.042 %
        tables = (
            (Lattice((24, 24)), [1.273, 3.074, 5.62, 11.31, 14.92, 18.74, 26.79, 35.97]),
            (
                Lattice((24, 24); geometry = Hexagonal()),
                [2.206, 6.025, 10.44, 22.11, 28.72, 36.36, 52.26, 61.09],
            ),
            (Lattice((12, 12, 12)), [1.5, 5.742, 9.206, 12.21, 25.62, 40.32, 48.8, 71.3]),
        )
        for (lat, want) in tables
            got = [CorePotts.per_length_scale(NeighborOrder(k), lat) for k in 1:8]
            @test all(isapprox.(got, want; rtol = 5.0e-4))
            # a resolved relation gives the value of its spec
            @test CorePotts.per_length_scale(relation(NeighborOrder(3), lat), lat) ≈ got[3]
        end
        # refusals (D-292: the type and one token)
        sq = Lattice((16, 16))
        msg(f) = try
            f()
            ""
        catch e
            e isa ArgumentError ? e.msg : "not an ArgumentError: $e"
        end
        w = Weighted(Moore(1), o -> 1 / sqrt(sum(abs2, o)))
        @test occursin("unweighted", msg(() -> CorePotts.per_length_scale(w, sq)))
        @test occursin(
            "unweighted", msg(() -> CorePotts.per_length_scale(relation(w, sq), sq))
        )
        s(spec, l = sq) = CorePotts.per_length_scale(spec, l)
        @test occursin("symmetric", msg(() -> s(Stencil([(1, 0)]))))
        @test occursin("1D", msg(() -> s(VonNeumann(1), Lattice((16,)))))
    end
end
