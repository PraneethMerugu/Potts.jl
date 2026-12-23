# The part of the plotting contract that needs no Makie (D-410): `fieldplot` is a stub whose
# `MethodError` names a backend, and `field_frame` gives the grid of a save with its node
# centers. LatticePDE's tests cover solutions with coordinates, coarse and hexagonal grids.

@testsetup module LF_problems_frames
using Test, LatticeFields
include("../host_runner.jl")
include("../fixtures.jl")
include("../shared/problems_owned.jl")
using CommonSolve: solve
include("../shared/export_all.jl")
end

@testitem "fieldplot without Makie: the error names a backend" tags = [
    :latticefields, :problems,
] begin
    using LatticeFields
    message(f) = try
        f()
        ""
    catch e
        e isa MethodError || rethrow()
        sprint(showerror, e)
    end
    for f in (fieldplot, fieldplot!)
        # no fallback method: the recipe's own method would overwrite it
        @test isempty(methods(f))
        @test occursin("CairoMakie", message(() -> f(1, :c)))
        @test occursin("CairoMakie", message(() -> f(1, :c; index = 2)))
    end
    @test !occursin("CairoMakie", message(() -> sin("a")))
end

@testitem "field_frame of a FieldSolution" setup = [LF_problems_frames] tags = [
    :latticefields, :problems,
] begin
    using LatticeFields: field_frame
    dims = (10, 8)
    ix = LatticeIndex(;
        variables = [:u => FieldSlot(1:prod(dims), dims)], parameters = [:D => 1]
    )
    prob = FieldProblem(
        euler2(dims; storage = LatticeFields.IR.F64), rand(Xoshiro(17), prod(dims)),
        (0.0, 0.2), [0.5]; state = ["u"], kind = :rate, index = ix
    )
    sol = solve(prob, ExplicitEuler(; substeps = 1); dt = 0.05, saveat = 0.1)
    n = length(sol.t)
    @test n == 3
    fr = field_frame(sol, :u, 2)
    @test fr.values == sol[:u, 2] && fr.values != sol[:u, 3]
    @test fr.t == sol.t[2] && fr.saves == 1:n && !fr.hexagonal
    # no coordinates: the centers count the nodes
    @test fr.centers == (1.0:10.0, 1.0:8.0)
    @test field_frame(sol, :u).values == sol[:u, n]
    # the grid is a copy: a write does not reach the solution
    fr.values .= -1
    @test all(>=(0), sol[:u, 2])
    @test_throws "1:3" field_frame(sol, :u, 0)
    @test_throws "1:3" field_frame(sol, :u, 4)
    @test_throws ArgumentError field_frame(sol, :nothere)
end

@testitem "frame_centers and frame_index" tags = [:latticefields, :problems] begin
    using LatticeFields: frame_centers, frame_index
    sites = (0.25:0.5:7.75, 0.25:0.5:3.75)
    @test frame_centers(sites, (16, 8)) == (collect(sites[1]), collect(sites[2]))
    # a node of a coarse grid is at the mean of its block's sites, on either axis alone
    block(r, k) = [sum(r[(j - k + 1):j]) / k for j in k:k:length(r)]
    @test all(frame_centers(sites, (4, 2)) .≈ (block(sites[1], 4), block(sites[2], 4)))
    @test all(frame_centers(sites, (16, 1)) .≈ (collect(sites[1]), [2.0]))
    # an axis whose blocks are not equal, and a source with no coordinates, count nodes
    @test frame_centers(sites, (5, 8)) == (1.0:5.0, collect(sites[2]))
    @test frame_centers(nothing, (3, 2)) == (1.0:3.0, 1.0:2.0)
    @test frame_centers(sites, (3,)) == (1.0:3.0,)
    @test frame_index(nothing, 4) === 4 && frame_index(2, 4) === 2
    for (i, n) in ((nothing, 0), (1, 0), (0, 4), (5, 4))
        @test_throws ArgumentError frame_index(i, n)
    end
end
