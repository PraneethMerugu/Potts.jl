# `LatticeFields.field_frame` of a solution with coordinates (D-410): the grid that
# `fieldplot` draws and its node centers, for a field algorithm and an OrdinaryDiffEq
# solver, a coarse field and a hexagonal lattice.

@testsetup module LP_field_frame
using Test, LatticePDE
using ModelingToolkitBase: @parameters, @variables, @named, PDESystem, t_nounits as t,
    D_nounits as D

# a fine field `c` and a field `m` on the grid coarsened by 4, spacing 0.5
function coarse_problem()
    @parameters x y
    @variables c(..) m(..) [lattice_level = Coarse(4)]
    C, M = c(t, x, y), m(t, x, y)
    dom = lattice_domain(t, (x, y), (16, 8); spacing = 0.5, tspan = (0.0, 1.0))
    @named sys = PDESystem(
        [D(C) ~ laplacian(C), D(M) ~ laplacian(M) + C - M],
        [c(0, x, y) ~ x, m(0, x, y) ~ 0.0], dom, [t, x, y], [C, M], []
    )
    return discretize(sys, LatticeDiscretization(Grid((16, 8)))), c, m, x, y
end
function decay_problem(; geometry)
    @parameters x y
    @variables c(..)
    C = c(t, x, y)
    dom = lattice_domain(t, (x, y), (8, 6); tspan = (0.0, 1.0))
    @named sys = PDESystem(D(C) ~ -C, [c(0, x, y) ~ x], dom, [t, x, y], [C], [])
    return discretize(sys, LatticeDiscretization(Grid((8, 6); geometry)))
end
end

@testitem "field_frame: the grid of a save and its centers" setup = [
    LP_field_frame,
] tags = [:latticepde, :solution] begin
    using .LP_field_frame: coarse_problem
    using LatticePDE, LatticeFields
    using LatticeFields: field_frame
    using OrdinaryDiffEqTsit5: Tsit5
    prob, c, m, x, y = coarse_problem()
    owned = solve(prob, BackwardEuler(); dt = 0.25, saveat = 0.5)
    ode = solve(prob, Tsit5(); saveat = 0.5)
    for sol in (owned, ode)
        for key in (c, :c), i in eachindex(sol.t)
            fr = field_frame(sol, key, i)
            @test fr.values isa Matrix && fr.values == sol[c][i] && fr.t == sol.t[i]
            @test all(fr.centers .≈ (collect(sol[x]), collect(sol[y])))
            @test fr.saves == eachindex(sol.t) && !fr.hexagonal
        end
        # the default is the last save, not another one
        @test field_frame(sol, m).values == sol[m][end] != sol[m][1]
        # a coarse node covers 4 sites of width 0.5
        fr = field_frame(sol, m)
        @test size(fr.values) == (4, 2)
        @test all(fr.centers .≈ ([1.0, 3.0, 5.0, 7.0], [1.0, 3.0]))
        @test_throws ArgumentError field_frame(sol, :nothere)
        @test_throws ArgumentError field_frame(sol, c, length(sol.t) + 1)
    end
    @test LatticePDE.fieldplot === LatticeFields.fieldplot
    @test Base.isexported(LatticePDE, :fieldplot)
    @test Base.isexported(LatticePDE, :fieldplot!)
end

@testitem "field_frame: a hexagonal lattice is marked" setup = [LP_field_frame] tags = [
    :latticepde, :solution,
] begin
    using .LP_field_frame: decay_problem
    using LatticePDE
    using LatticeFields: field_frame
    using LatticeFields.IR: CUBIC, HEX
    for (geometry, hexagonal) in ((CUBIC, false), (HEX, true))
        sol = solve(decay_problem(; geometry), ExplicitEuler(); dt = 0.5)
        @test field_frame(sol, :c).hexagonal == hexagonal
    end
end
