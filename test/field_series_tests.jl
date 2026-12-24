# `field_series(sol, :c)` and `site_centers(sol)` on a coupled run (`PottsSolution`): the
# time-first view of the field over the saved MCS, and the site centers of the lattice, at
# which the field's PDESystem has its nodes.

@testitem "field_series of a coupled run is the stacked snapshots" setup = [
    CoupleSetup,
] tags = [:potts, :fields_couple] begin
    using PottsDynamics.LatticeFields.Problems: FieldSeries, field_series
    m = CpFields(; name = :m)
    for T in (Float64, Float32)
        sol = cp_run(m, ExplicitEuler(); T)
        s = field_series(sol, :c)
        @test s isa FieldSeries{T}
        @test size(s) == (length(sol.t), 24, 20) == (5, 24, 20)
        # every save, against the states themselves and the named read
        @test Array(s) == permutedims(stack(u.site.c for u in sol.u), (3, 1, 2))
        @test all(i -> s[i, :, :] == sol[:c][i] == sol[:c, i], eachindex(sol.t))
        @test s[5, 3, 4] == sol[:c][5][3, 4]
        # (the field changes over the saves, so a view of one save fails above)
        @test maximum(s[5, :, :]) > maximum(s[2, :, :]) > 0
        # by the model's variable and the PDESystem's own
        @test field_series(sol, m.c) == field_series(sol, CpPDE.c) == s
    end
    # a name that is no quantity, and a quantity that is no field
    sol = cp_run(m, ExplicitEuler())
    @test_throws "nofield" field_series(sol, :nofield)
    @test_throws ArgumentError field_series(sol, :nofield)
    @test_throws ArgumentError field_series(sol, :mcs)
end

@testitem "site_centers of a coupled run are the field's nodes" setup = [
    CoupleSetup,
] tags = [:potts, :fields_couple] begin
    using PottsDynamics.LatticeFields.Problems: site_centers
    using PottsDynamics: LatticePDE
    m = CpFields(; name = :m)
    prob = PottsProblem(m, cp_op(), (0, 3); field_solver = ExplicitEuler(), seed = 3)
    sol = solve(prob, SequentialCPM(); saveat = 3)
    @test site_centers(sol) == (0.5:1.0:23.5, 0.5:1.0:19.5)
    # the same field under LatticePDE's own discretization
    integ = init(prob, SequentialCPM())
    fp = LatticePDE.discretize(
        PottsDynamics.fields(m),
        LatticePDE.LatticeDiscretization(LatticePDE.Grid((24, 20)); T = Float64);
        inputs = collect(PottsDynamics.field_inputs(integ))
    )
    fsol = LatticePDE.solve(fp, ExplicitEuler(); dt = 1.0)
    @test all(map(≈, site_centers(sol), site_centers(fsol)))
end
