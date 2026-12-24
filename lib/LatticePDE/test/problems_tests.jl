# Problems from `discretize`: the owned FieldProblem (ExplicitEuler, ExplicitMap) and
# the SciML ODEProblem, solved through `solve`; analytic oracles (Fourier decay, steady
# profiles, conservation), symbolic indexing of solutions and integrators, the stability
# bound, the parameter checks of `remake`/`setp`, and negative controls for each claim.

@testsetup module LP_problems
using Test, LatticePDE
using ModelingToolkitBase: ModelingToolkitBase as MTKB, @parameters, @variables,
    Differential, PDESystem,
    System, mtkcompile, ODEProblem, unknowns, parameters, ShiftIndex,
    Shift, Pre,
    t_nounits as t, D_nounits as D
using Symbolics: Symbolics, Num, Equation, unwrap, simplify, substitute, get_variables
using SymbolicUtils: SymbolicUtils, iscall, operation, arguments, unwrap_const
using DomainSets: Interval
using SciMLBase: SciMLBase
using LatticeFields: LatticeFields, Problems as LFP
include("shared/preamble.jl")
include("shared/discretize.jl")
include("shared/problems.jl")
include("shared/export_all.jl")
end

@testitem "Fourier mode decay through solve (owned and ODE)" setup = [LP_problems] tags = [
    :latticepde, :problems,
] begin
    @testset "Fourier mode decay through solve (owned and ODE)" begin
        n, m, kx, ky = 16, 8, 1, 2
        per = [c(t, x, 0) ~ c(t, x, 1), c(t, 0, y) ~ c(t, 1, y)]
        sys = psys(
            [D(ce) ~ Dr * laplacian(ce) - kr * ce],
            [c(0, x, y) ~ cos(2π * kx * x) * cos(2π * ky * y); per], [Dr, kr]
        )
        prob = owned(sys, n, m)
        # D Σ 4/h² + |k|
        @test prob isa LFP.FieldProblem && prob.stability(prob.p) ≈ 4 * (n^2 + m^2)
        xc, yc = ((1:n) .- 0.5) ./ n, ((1:m) .- 0.5) ./ m
        mode = [cos(2π * kx * a) * cos(2π * ky * b) for a in xc, b in yc]
        # discrete eigenvalue
        λ = 4n^2 * sin(π * kx / n)^2 + 4m^2 * sin(π * ky / m)^2
        dt = 0.25 / (n^2 + m^2) / 2
        sol = solve(prob, ExplicitEuler(); dt, saveat = 10dt)
        # dt is inside the bound
        @test first(substep_counts(sol)) == 1
        for (i, ti) in enumerate(sol.t)
            k = round(Int, ti / dt)
            @test maximum(abs, sol[c(t, x, y), i] .- (1 - dt * λ)^k .* mode) < 1.0e-12
        end
        # negative control: the continuous rate misses the discrete oracle
        @test maximum(
            abs, sol[c(t, x, y), 2] .-
                exp(-4π^2 * (kx^2 + ky^2) * sol.t[2]) .* mode
        ) > 1.0e-2
        # the ODE path: Tsit5 at tight tolerance follows the semi-discrete exp(−λ t)
        ode = discretize(sys, LatticeDiscretization(Grid((n, m)); T = Float64))
        @test ode isa ODEProblem
        os = SciMLBase.solve(
            ode, Tsit5(); abstol = 1.0e-12, reltol = 1.0e-12, saveat = 0.25
        )
        @test all(
            i -> maximum(abs, os[c(t, x, y), i] .- exp(-λ * os.t[i]) .* mode) <
                1.0e-9, eachindex(os.t)
        )
        @test size(os[:c, end]) == (n, m)
        # the right side allocates nothing warm
        du, u = similar(ode.u0), copy(ode.u0)
        ode.f(du, u, ode.p, 0.0)
        @test (@allocated ode.f(du, u, ode.p, 0.0)) == 0
        # f(mode) = −λ mode
        @test maximum(abs, fgrid(du, n, m) .+ λ .* mode) < 1.0e-9
    end
end

@testitem "steady profiles and conservation through solve" setup = [LP_problems] tags = [
    :latticepde, :problems,
] begin
    @testset "steady profiles and conservation through solve" begin
        n = 8
        # linear steady profile between two Dirichlet faces (y periodic): cell-centered FV
        # is exact
        lin = psys(
            [D(ce) ~ laplacian(ce)],
            [c(0, x, y) ~ 0.0, c(t, 0, y) ~ 1.0, c(t, 1, y) ~ gr, c(t, x, 0) ~ c(t, x, 1)],
            [gr]; T = 4.0
        )
        sol = solve(owned(lin, n, 2), ExplicitEuler(); dt = 1 / 4n^2 / 2)
        xc = ((1:n) .- 0.5) ./ n
        @test maximum(abs, sol[c(t, x, y), end][:, 1] .- (1 .- xc)) < 1.0e-9
        # the reaction-diffusion steady state D c″ = k c with c(0) = 1, c′(1) = 0 (discrete
        # oracle)
        rd = psys(
            [D(ce) ~ Dr * laplacian(ce) - kr * ce],
            [
                c(0, x, y) ~ 0.0, c(t, 0, y) ~ 1.0,
                Differential(x)(c(t, 1, y)) ~ 0.0, c(t, x, 0) ~ c(t, x, 1),
            ], [Dr, kr]; T = 6.0
        )
        pr = remake(owned(rd, n, 2); p = [kr => 4.0])
        sr = solve(pr, ExplicitEuler(); dt = 1.0e-3)
        # −D Δ_h + k, ghost rows
        A = zeros(n, n)
        for i in 1:n
            A[i, i] = 2n^2 + 4.0
            i > 1 && (A[i, i - 1] = -n^2)
            i < n && (A[i, i + 1] = -n^2)
        end
        # Dirichlet ghost −c + 2
        A[1, 1] += n^2
        A[n, n] -= n^2                                                # no-flux ghost c
        b = zeros(n)
        b[1] = 2n^2
        @test maximum(abs, sr[:c, end][:, 1] .- A \ b) < 1.0e-9
        # (negative control: continuous)
        @test maximum(abs, sr[:c, end][:, 1] .- (cosh.(2 .* (1 .- xc)) ./ cosh(2))) > 1.0e-4
        # conservation: periodic and no-flux faces keep Σ c to roundoff; a Dirichlet face
        # does not
        function cons(bcs)
            s = solve(
                owned(
                    psys(
                        [D(ce) ~ laplacian(ce)], [c(0, x, y) ~ x + y^2; bcs], Num[];
                        T = 0.05
                    ), 8, 6
                ),
                ExplicitEuler()
                ; dt = 1.0e-3
            )
            return (sum(s[:c, 1]), sum(s[:c, end]))
        end
        m0, m1 = cons(
            [
                c(t, x, 0) ~ c(t, x, 1), Differential(x)(c(t, 0, y)) ~ 0.0,
                Differential(x)(c(t, 1, y)) ~ 0.0,
            ]
        )
        @test abs(m1 - m0) < 1.0e-12 * abs(m0)
        m0, m1 = cons([c(t, x, 0) ~ c(t, x, 1), c(t, 0, y) ~ 0.0])
        @test abs(m1 - m0) > 1.0e-3 * abs(m0)
    end
end

@testitem "stability bound and substeps (§6.2)" setup = [LP_problems] tags = [
    :latticepde, :problems,
] begin
    @testset "stability bound and substeps (§6.2)" begin
        n = 32
        S = LatticePDE.Problems.substeps
        sys = psys(
            [D(ce) ~ Dr * laplacian(ce) - kr * ce], [
                c(0, x, y) ~ 1.0; c(t, 0, y) ~ 0.0;
                c(t, 1, y) ~ 0.0;
                c(t, x, 0) ~ c(t, x, 1)
            ],
            [Dr, kr]; T = 0.1
        )
        base = owned(sys, n)
        # D Σ 4/h² at the defaults
        @test base.stability(base.p) ≈ 8n^2
        prob = remake(base, p = [kr => 3.0])
        # recomputed at the new values
        @test prob.stability(prob.p) ≈ 8n^2 + 3
        @test S(prob, ExplicitEuler(); dt = 0.01) == ceil(Int, 0.01 * (8n^2 + 3) / 1.8)
        # a user count above the bound is kept
        @test S(prob, ExplicitEuler(; substeps = 100); dt = 0.01) == 100
        # a user count is a minimum: below the bound, the bound's count (on
        # f9a77dd3 the count 1 was used as given)
        @test S(prob, ExplicitEuler(; substeps = 1); dt = 0.01) ==
            ceil(Int, 0.01 * (8n^2 + 3) / 1.8)
        sol = solve(prob, ExplicitEuler(); dt = 0.01)
        @test SciMLBase.successful_retcode(sol)
        @test all(isfinite, sol[:c, end]) && 0 <= minimum(sol[:c, end]) &&
            maximum(sol[:c, end]) < 1
        # regression: D 1 → 4 through remake raises the substeps; the run stays finite
        p4 = remake(base, p = [Dr => 4.0])
        s4 = solve(p4, ExplicitEuler(); dt = 0.01)
        @test first(substep_counts(s4)) == ceil(Int, 0.01 * 32n^2 / 1.8) &&
            SciMLBase.successful_retcode(s4) &&
            all(isfinite, s4[:c, end])
        # … and through setp on an integrator
        integ = init(base, ExplicitEuler(); dt = 0.01)
        m1 = integ.substeps
        setp(integ, Dr)(integ, 4.0)
        @test integ.substeps == first(substep_counts(s4)) > m1
        si = solve!(integ)
        @test SciMLBase.successful_retcode(si) && all(isfinite, si[:c, end])
        # negative control: one substep per dt (the bound ignored, forced on the integrator)
        # blows up, and the retcode says so
        integ = init(
            remake(prob; tspan = (0.0, 4.0)), ExplicitEuler(); dt = 0.01,
            saveat = 0.1
        )
        integ.substeps = 1
        bad = solve!(integ)
        @test bad.retcode == SciMLBase.ReturnCode.Unstable && !all(isfinite, bad.u[end])
        # the solve stopped there
        @test bad.t[end] < 4.0
        # a parameter without a value: no bound, so automatic substeps are refused until it
        # has one
        @parameters Dn
        nd = owned(
            psys(
                [D(ce) ~ Dn * laplacian(ce)],
                [c(0, x, y) ~ 1.0; c(t, 0, y) ~ 0.0; c(t, x, 0) ~ c(t, x, 1)],
                [Dn]; T = 0.1
            ),
            16
        )
        @test isnan(nd.stability(nd.p))
        @test_throws ArgumentError solve(nd, ExplicitEuler(); dt = 0.01)
        snd = solve(remake(nd; p = [Dn => 1.0]), ExplicitEuler(); dt = 0.01)
        @test first(substep_counts(snd)) == ceil(Int, 0.01 * 8 * 16^2 / 1.8) &&
            all(isfinite, snd[:c, end])
        # rate terms the bound cannot see (nonlinear, advection) need a user count
        nl = owned(psys([D(ce) ~ laplacian(ce) - ce^3], [c(0, x, y) ~ 0.0], Num[]), 8)
        @test isnan(nl.stability(nl.p))
        @test_throws ArgumentError solve(nl, ExplicitEuler(); dt = 0.01)
        @test SciMLBase.successful_retcode(
            solve(nl, ExplicitEuler(; substeps = 4); dt = 0.01)
        )
        adv = discretize(
            psys(
                [D(ce) ~ -Advect(Upwind1())(ve, ce)], [
                    c(0, x, y) ~ x;
                    c(t, x, 0) ~ c(t, x, 1)
                ], Num[];
                dvs = [ce, ve]
            ), LatticeDiscretization(Grid((8, 4)); T = Float64);
            inputs = ["vel[1]" => 1.0, "vel[2]" => 0.0]
        )
        @test_throws ArgumentError solve(adv, ExplicitEuler(); dt = 0.01)
        @test SciMLBase.successful_retcode(
            solve(adv, ExplicitEuler(; substeps = 2); dt = 0.01)
        )
    end
end

@testitem "bound: kind-gated terms, cross coupling, array coefficients" setup = [
    LP_problems,
] tags = [
    :latticepde, :problems,
] begin
    @testset "bound: kind-gated terms, cross coupling, array coefficients" begin
        n = 16
        S = LatticePDE.Problems.substeps
        @parameters ε = 0.5 α = 1.0 D2 = 1.0 kc = 0.0 a = 100.0 Dk[1:3] = [1.0, 2.0, 3.0]
        per = [c(t, x, 0) ~ c(t, x, 1), c(t, 0, y) ~ c(t, 1, y)]
        per2 = [per; o(t, x, 0) ~ o(t, x, 1); o(t, 0, y) ~ o(t, 1, y)]
        s4 = 4 * 2n^2                                                 # Σ_d 4/h_d²
        # kind-gated decay (the CPM coupling): the input `kind` is not a second field, and
        # the indicator is bounded by 1
        for gate in (ismember(ke, (1,)), ke == 1)
            g = owned(
                psys(
                    [D(ce) ~ Dr * laplacian(ce) + α * ismember(ke, (2,)) - ε * ce * gate], [
                        c(0, x, y) ~
                            1.0;
                        per
                    ],
                    [Dr, ε, α]; T = 0.1, dvs = [ce, ke]
                ), n; inputs = [ke => 0]
            )
            @test g.stability(g.p) ≈ s4 + 0.5
            @test S(g, ExplicitEuler(); dt = 0.01) == ceil(Int, 0.01 * (s4 + 0.5) / 1.8)
        end
        # negative control: a decay rate that reads a second state field is nonlinear, so
        # refused
        nl = owned(
            psys(
                [D(ce) ~ Dr * laplacian(ce) - ε * ce * oe, D(oe) ~ laplacian(oe)], [
                    c(0, x, y) ~
                        1.0;
                    o(0, x, y) ~
                        1.0;
                    per2
                ],
                [Dr, ε]; T = 0.1, dvs = [ce, oe]
            ), n
        )
        @test isnan(nl.stability(nl.p))
        @test_throws ArgumentError S(nl, ExplicitEuler(); dt = 0.01)
        # cross-diffusion one way (`o` does not read `c`): the Jacobian is block triangular,
        # its eigenvalues those of each row's own block, so the bound is the Gershgorin row
        # sum with no dominance test (before the fix, 9afaac05: refused)
        x1 = owned(
            psys(
                [D(ce) ~ Dr * laplacian(ce) + D2 * laplacian(oe), D(oe) ~ laplacian(oe)], [
                    c(0, x, y) ~
                        1.0;
                    o(0, x, y) ~
                        cos(
                        2π *
                            x
                    );
                    per2
                ],
                [Dr, D2]; T = 0.1, dvs = [ce, oe]
            ), n
        )
        @test x1.stability(x1.p) ≈ 2 * s4                             # |Dr| s4 + |D2| s4
        s1 = solve(x1, ExplicitEuler(); dt = 0.01)
        @test SciMLBase.successful_retcode(s1) &&
            first(substep_counts(s1)) == ceil(Int, 0.01 * 2 * s4 / 1.8)
        # a loop of cross-diffusion (`o` reads `c` back): no throw from the bound; the rows
        # are not diagonally dominant, so automatic substeps are refused and a user count
        # runs
        xd = owned(
            psys(
                [
                    D(ce) ~ Dr * laplacian(ce) + D2 * laplacian(oe),
                    D(oe) ~ laplacian(oe) + 0.1 * laplacian(ce),
                ], [
                    c(0, x, y) ~ 1.0;
                    o(0, x, y) ~ cos(2π * x);
                    per2
                ],
                [Dr, D2]; T = 0.1, dvs = [ce, oe]
            ), n
        )
        @test isnan(xd.stability(xd.p))
        @test_throws ArgumentError solve(xd, ExplicitEuler(); dt = 0.01)
        px = remake(xd; p = [D2 => 50.0])
        sx = solve(px, ExplicitEuler(; substeps = 50); dt = 0.01)
        # the count is a minimum: raised to the bound over the terms it sees (Gershgorin row
        # sum)
        @test SciMLBase.successful_retcode(sx) &&
            first(substep_counts(sx)) ==
            max(
                50, ceil(
                    Int, 0.01 * LatticePDE.bound_parts(px.stability, px.p).ρ /
                    1.8
                )
            ) > 50
        # … with a decay strong enough for dominance the bound is the Gershgorin row sum:
        # |Dr| s4 + |k| + |D2| s4 for the c row
        # (a loop: `o` reads `c` back through a small reaction it dominates by its decay)
        xk = owned(
            psys(
                [
                    D(ce) ~ Dr * laplacian(ce) + D2 * laplacian(oe) - kc * ce,
                    D(oe) ~ laplacian(oe) - kc * oe + 0.5 * ce,
                ],
                [c(0, x, y) ~ 1.0; o(0, x, y) ~ cos(2π * x); per2], [Dr, D2, kc]; T = 0.1,
                dvs = [
                    ce, oe,
                ]
            ), n
        )
        pk = remake(xk; p = [D2 => 0.5, kc => 3000.0])
        @test pk.stability(pk.p) ≈ s4 + 3000 + 0.5 * s4
        @test SciMLBase.successful_retcode(solve(pk, ExplicitEuler(); dt = 0.01))
        @test isnan(xk.stability(xk.p))                               # kc = 0: not dominant
        # a rotation c' = a o, o' = −a c (imaginary spectrum): refused under automatic
        # substeps; forced to one substep, Euler grows the norm (the case the refusal
        # guards)
        rot = owned(
            psys(
                [D(ce) ~ a * oe, D(oe) ~ -a * ce], [c(0, x, y) ~ 1.0, o(0, x, y) ~ 0.0],
                [a];
                T = 0.1, dvs = [ce, oe]
            ), 4
        )
        @test isnan(rot.stability(rot.p))
        err = try
            solve(rot, ExplicitEuler(); dt = 0.01)
            ""
        catch e
            sprint(showerror, e)
        end
        @test occursin("substeps", err)
        @test maximum(abs, solve(rot, ExplicitEuler(; substeps = 1); dt = 0.01).u[end]) > 10
        # negative control: a decaying, dominant coupling (c' = −a c + o/2) keeps automatic
        # substeps
        dom = owned(
            psys(
                [D(ce) ~ -a * ce + 0.5 * oe, D(oe) ~ -a * oe], [
                    c(0, x, y) ~ 1.0, o(0, x, y) ~ 1.0,
                ], [a];
                T = 0.1, dvs = [ce, oe]
            ), 4
        )
        @test dom.stability(dom.p) ≈ 100.5
        # indicators are 0 or 1 per site, and a coefficient need not be largest at 1:
        # kind = 0 everywhere makes `1 − χ` = 1, so the rate is k = 1000 on every site
        @parameters kk = 1000.0 bb = 990.0 ee = 1000.0
        for (rhs, ρ) in (
                (Dr * laplacian(ce) - kk * (1 - ismember(ke, (1,))) * ce, 512 + 1000),
                (Dr * laplacian(ce) - (kk - bb * ismember(ke, (1,))) * ce, 512 + 1000),
                (Dr * laplacian(ce) - (kk - bb * (ke == 1)) * ce, 512 + 1000),
                (Dr * laplacian(ce) - kk * ce, 512 + 1000),
            )                 # control: no indicator
            g = owned(
                psys(
                    [D(ce) ~ rhs], [c(0, x, y) ~ 1.0; per],
                    [Dr, kk, bb]; T = 0.1, dvs = [ce, ke]
                ),
                8;
                inputs = [ke => 0]
            )
            @test g.stability(g.p) ≈ ρ
            sg = solve(g, ExplicitEuler(); dt = 0.01, saveat = 0.05)
            @test SciMLBase.successful_retcode(sg) && maximum(abs, sg.u[end]) <= 1
        end
        # a gated rotation: the cross coefficient e (1 − χ) is e at χ = 0, so the rows are
        # not dominant and automatic substeps are refused
        grot = owned(
            psys(
                [
                    D(ce) ~ -a * ce + ee * (1 - ismember(ke, (1,))) * oe,
                    D(oe) ~ -a * oe - ee * (1 - ismember(ke, (1,))) * ce,
                ],
                [c(0, x, y) ~ 1.0; o(0, x, y) ~ 0.0; per2], [a, ee]; T = 0.1, dvs = [
                    ce, oe, ke,
                ]
            ), 4; inputs = [ke => 0]
        )
        @test isnan(grot.stability(grot.p))
        @test_throws ArgumentError solve(grot, ExplicitEuler(); dt = 0.01)
        # an `ifelse` gate that reads no field is bounded arm by arm: the
        # decaying arm never certifies the rotation of the other, never active at the same
        # time
        @parameters t0 = 1000.0 kr = 4.0
        gr = owned(
            psys(
                [
                    D(ce) ~ ifelse(t >= t0, -10 * ce, -kr * oe),
                    D(oe) ~ ifelse(t >= t0, -10 * oe, kr * ce),
                ],
                [c(0, x, y) ~ 1.0, o(0, x, y) ~ 0.0], [t0, kr]; T = 0.1, dvs = [ce, oe]
            ), 4
        )
        @test isnan(gr.stability(gr.p))
        @test_throws ArgumentError solve(gr, ExplicitEuler(); dt = 0.01)
        # control: both arms dominant: accepted, and the bound is the worst arm (10 + 1)
        gd = owned(
            psys(
                [
                    D(ce) ~ ifelse(t >= t0, -10 * ce - oe, -10 * ce + oe),
                    D(oe) ~ ifelse(t >= t0, -10 * oe, -5 * oe),
                ],
                [c(0, x, y) ~ 1.0, o(0, x, y) ~ 1.0], [t0]; T = 0.1, dvs = [ce, oe]
            ), 4
        )
        @test gd.stability(gd.p) ≈ 11
        @test SciMLBase.successful_retcode(solve(gd, ExplicitEuler(); dt = 0.01))
        # an aux field in an arm: `K ~ −1000 c` is an unknown of the states,
        # so the arm's term `K` is not a source (formerly: ρ = Dr·Σ4/h², one substep, silent
        # divergence); the bound follows it through its definition, the arm `−1000 c`: ρ =
        # Dr·Σ4/h² + 1000 (base b41b73c1: no bound) (the bound is checked on the symbolic
        # form; the owned problem reads K of another field. Formerly an owned `K ~ −1000 c`
        # read in c's rate was refused as a read cycle)
        sa = psys(
            [D(ce) ~ Dr * laplacian(ce) + ifelse(t >= t0, Ke, 0.0), Ke ~ -1000 * ce], [
                c(0, x, y) ~
                    1.0;
                per
            ], [
                Dr, t0,
            ];
            T = 0.1, dvs = [ce, Ke]
        )
        cfa = symbolic_discretize(
            sa, LatticeDiscretization(Grid((4, 4)); T = Float64);
            update = LatticePDE.euler_update
        )
        @test stability_bound(cfa, sa)([1.0, 0.0]) ≈ 4 * 2 * 16 + 1000
        ga = owned(
            psys(
                [
                    D(ce) ~ Dr * laplacian(ce) + ifelse(t >= t0, Ke, 0.0), D(oe) ~ -oe, Ke ~
                        -1000 *
                        oe,
                ],
                [c(0, x, y) ~ 1.0; o(0, x, y) ~ 1.0; per2], [Dr, t0]; T = 0.1, dvs = [
                    ce, oe, Ke,
                ]
            ), 4
        )
        ga = remake(ga; p = [t0 => 0.0])
        # (`o` does not read `c` back: one way, so the arm's `−1000` needs no dominance;
        # before the fix, 9afaac05: no bound)
        @test ga.stability(ga.p) ≈ 4 * 2 * 16 + 1000
        @test SciMLBase.successful_retcode(solve(ga, ExplicitEuler(); dt = 0.01))
        # … and a condition reading an aux field is not a gate; the bound follows the switch
        # through K's definition by its Jacobian entries: `∂/∂c` is −1 or 0, and the
        # condition's `o` enters through its arms only (0): ρ = Dr·Σ4/h² + 1 (base b41b73c1:
        # no bound)
        gc = owned(
            psys(
                [
                    D(ce) ~ Dr * laplacian(ce) + ifelse(Ke >= 0, -ce, 0.0), D(oe) ~ -oe,
                    Ke ~
                        oe -
                        1,
                ],
                [c(0, x, y) ~ 1.0; o(0, x, y) ~ 1.0; per2], [Dr]; T = 0.1, dvs = [
                    ce, oe, Ke,
                ]
            ), 4
        )
        @test gc.stability(gc.p) ≈ 4 * 2 * 16 + 1
        # an array-element coefficient is bounded at its entry (it was refused):
        # ρ = Dk[2] · 4 Σ_d 1/h² = 2 · 512 on 8×8 (h = 1/8); with no tables given there is
        # no bound
        ae = owned(
            psys([D(ce) ~ Dk[2] * laplacian(ce)], [c(0, x, y) ~ 1.0; per], [Dk]; T = 0.1),
            8
        )
        @test ae.stability(LatticePDE.Problems.with_tables(ae.p, ae.tables)) ≈ 1024
        @test isnan(ae.stability(ae.p))
        # the automatic count
        s_ae = solve(ae, ExplicitEuler(); dt = 0.01)
        @test SciMLBase.successful_retcode(s_ae) &&
            first(substep_counts(s_ae)) == ceil(Int, 0.01 * 1024 / 1.8)
    end
end

@testitem "setp is atomic; init checks the faces" setup = [LP_problems] tags = [
    :latticepde, :problems,
] begin
    @testset "setp is atomic; init checks the faces" begin
        per = [c(t, x, 0) ~ c(t, x, 1), c(t, 0, y) ~ c(t, 1, y)]
        prob = owned(
            psys(
                [D(ce) ~ Dr * laplacian(ce)], [c(0, x, y) ~ cos(2π * x); per], [Dr];
                T = 0.1
            ), 32
        )
        integ = init(prob, ExplicitEuler(); dt = 0.01)
        m = integ.substeps
        @test_throws ArgumentError setp(integ, Dr)(integ, NaN)        # no bound at NaN
        @test integ.p == [1.0] && integ.substeps == m                 # unchanged
        s = solve!(integ)
        @test SciMLBase.successful_retcode(s) && all(isfinite, s[:c, end])
        # a direct write to integ.p is not a parameter update (documented): the run is
        # unchanged
        i2 = init(prob, ExplicitEuler(); dt = 0.01)
        i2.p[1] = 4.0
        s2 = solve!(i2)
        # (the last grid, both spellings)
        @test s2[:c][end] == s2[:c, end] && s2[:c][end] ≈ s[:c, end]
        # a degenerate face on a problem set through setp: refused at init with the face
        # message
        rsys = psys(
            [D(ce) ~ laplacian(ce)], [
                c(0, x, y) ~ 0.0, c(t, 0, y) + βr * Differential(x)(c(t, 0, y)) ~ 1.0,
                c(t, x, 0) ~ c(t, x, 1),
            ],
            [βr]
        )
        rp = owned(rsys, 4)
        ri = init(rp, ExplicitEuler(); dt = 1.0e-3)
        @test_throws ArgumentError setp(ri, βr)(ri, 0.125)
        # restored after the face check
        @test ri.p == [-0.5]
        setp(rp, βr)(rp, 0.125)
        @test_throws ArgumentError init(rp, ExplicitEuler(; substeps = 4); dt = 1.0e-3)
    end
end

@testitem "symbolic indexing: solutions, integrators, problems" setup = [
    LP_problems,
] tags = [
    :latticepde, :problems,
] begin
    @testset "symbolic indexing: solutions, integrators, problems" begin
        n, m = 6, 4
        sys = psys(
            [D(ce) ~ Dr * laplacian(ce) - kr * ce],
            [c(0, x, y) ~ x; c(t, x, 0) ~ c(t, x, 1)], [Dr, kr]; T = 0.01
        )
        prob = owned(sys, n, m)
        sol = solve(prob, ExplicitEuler(); dt = 1.0e-3, saveat = 5.0e-3)
        @test sol.t ≈ [0.0, 0.005, 0.01]
        @test sol[c(t, x, y)] == sol[:c] && size(sol[:c, 2]) == (n, m) &&
            sol[:c, 2] == sol[:c, 2]
        # cell-centered initial value
        @test sol[:c, 1] ≈ repeat(((1:n) .- 0.5) ./ n, 1, m)
        @test getp(sol, Dr)(sol) == 1.0 && getp(sol, kr)(sol) == 0.0
        # negative control: not a field
        @test_throws ["Invalid symbol", "getsym"] sol[o(t, x, y)]
        @test getsym(prob, :c)(prob) == fgrid(prob.u0, n, m)
        integ = init(prob, ExplicitEuler(); dt = 1.0e-3, save_everystep = false)
        @test integ[c(t, x, y)] == sol[:c, 1]
        # setsym writes the current state
        integ[c(t, x, y)] = fill(2.0, n, m)
        step!(integ)
        # flat field: no flux, no decay
        @test integ[:c] ≈ fill(2.0, n, m)
        setp(integ, kr)(integ, 10.0)                                  # rebinds the launches
        step!(integ)
        @test integ[:c] ≈ fill(2.0 * (1 - 1.0e-2), n, m)                # c ← c (1 − dt k)
        # warm step: no allocation
        @test (@allocated step!(integ)) == 0
    end
end

@testitem "parameter updates re-check degenerate Robin faces" setup = [LP_problems] tags = [
    :latticepde, :problems,
] begin
    @testset "parameter updates re-check degenerate Robin faces" begin
        # h = 1/4: β = −h/2 at the low face
        n = 4
        sys = psys(
            [D(ce) ~ laplacian(ce)], [
                c(0, x, y) ~ 0.0, c(t, 0, y) + βr * Differential(x)(c(t, 0, y)) ~ 1.0,
                c(t, x, 0) ~ c(t, x, 1),
            ],
            [βr]
        )
        prob = owned(sys, n)                                          # default −0.5: fine
        # α/2 + β/h = 1/2 − 1/2 = 0
        @test_throws ArgumentError remake(prob; p = [βr => 0.125])
        @test remake(prob; p = [βr => 0.25]) isa LFP.FieldProblem
        # relative tolerance
        @test_throws ArgumentError remake(prob; p = [βr => 0.125 * (1 + 1.0e-9)])
        # near-degenerate (βr = 0.1249): the face stiffens the boundary row; the
        # bound sees it, so the run stays finite
        near = remake(prob; p = [βr => 0.1249])
        @test near.stability(near.p) > 100 * prob.stability(prob.p)
        sn = solve(near, ExplicitEuler(); dt = 1.0e-2)
        @test SciMLBase.successful_retcode(sn) && maximum(abs, sn.u[end]) < 10
        integ = init(prob, ExplicitEuler(); dt = 1.0e-3)
        @test_throws ArgumentError setp(integ, βr)(integ, 0.125)
        ode = discretize(sys, LatticeDiscretization(Grid((n, n)); T = Float64))
        @test_throws ArgumentError ode.f(similar(ode.u0), ode.u0, [0.125], 0.0)
        # negative control: fine
        ode.f(similar(ode.u0), ode.u0, [0.25], 0.0)
        # A part of a row that is not finite (the degenerate face's excess) never
        # drops the row from the seen bound, which keeps the diffusion Σ 4/h² = 128
        # (bda31989: the row summed to Inf and counted 0, so an explicit count stayed as
        # given)
        r = LatticePDE.bound_parts(prob.stability, [0.125])
        @test !isfinite(r.ρ) && r.seen >= 128
        # control: a finite face
        @test LatticePDE.bound_parts(prob.stability, [0.25]).seen >= 128
    end
end

@testitem "discrete maps: ExplicitMap" setup = [LP_problems] tags = [
    :latticepde,
    :problems,
] begin
    @testset "discrete maps: ExplicitMap" begin
        @parameters dx [lattice_spacing = 1]
        @variables N(..)
        Ne = N(t, x, y)
        sys = psys(
            [Shift(t, 1)(Ne) ~ (N(t, x + dx, y) + N(t, x - dx, y)) / 2], [N(0, x, y) ~ x],
            [dx];
            T = 3.0, dvs = [Ne]
        )
        # a map: a DiscreteProblem
        prob = discretize(sys, LatticeDiscretization(Grid((8, 2)); T = Float64))
        @test prob isa SciMLBase.DiscreteProblem && LFP.field_problem(prob).kind == :map
        sol = solve(prob, ExplicitMap(); saveat = 1)
        u = sol[Ne, 1][:, 1]
        for k in 1:3
            # reads 0 outside
            u = [((i < 8 ? u[i + 1] : 0.0) + (i > 1 ? u[i - 1] : 0.0)) / 2 for i in 1:8]
            @test sol[Ne, k + 1][:, 1] ≈ u
        end
        # a map is not a rate
        @test_throws ArgumentError solve(prob, ExplicitEuler(); dt = 1.0)
    end
end

@testitem "refusals" setup = [LP_problems] tags = [:latticepde, :problems] begin
    @testset "refusals" begin
        sys = psys([D(ce) ~ laplacian(ce)], [c(0, x, y) ~ 0.0], Num[])
        @test_throws ArgumentError LatticeDiscretization(Grid((4, 4)); problem = :linear)
        # a span that is not a whole number of windows ends by one shortened window
        s3 = solve(owned(sys, 4), ExplicitEuler(); dt = 0.3)
        @test s3.retcode == SciMLBase.ReturnCode.Success && s3.t[end] ≈ 1.0
        @test_throws ArgumentError solve(owned(sys, 4), ExplicitMap())
        # no initial value
        @test_throws ArgumentError owned(
            psys([D(ce) ~ laplacian(ce)], Equation[], Num[]),
            4
        )
        # (a masked condition discretizes to the one problem; base, with `problem = :ode`:
        # refused)
        @test discretize(
            psys(
                [D(ce) ~ laplacian(ce)], [c(0, x, y) ~ 0.0, ce ~ masked(ke == 3, 0.0)],
                Num[];
                dvs = [ce, ke]
            ), LatticeDiscretization(Grid((4, 4)); T = Float64)
        ) isa SciMLBase.ODEProblem
    end
end

# The one operator allowlist (`lowers_call`, which PottsDynamics `@equations`
# asks too), and `Advect` with a velocity written as a vector of terms (`[ux, 0.0]`), equal
# to the same velocity given as an array input. Base (c2583722): no `lowers_call`; the
# vector velocity refused ("`Advect` takes the velocity array field").
@testitem "one allowlist; Advect with a vector velocity" setup = [LP_problems] tags = [
    :latticepde, :problems,
] begin
    @testset "one allowlist; Advect with a vector velocity" begin
        for f in (
                +, -, *, /, ^, min, max, abs, sqrt, exp, log,
                ifelse, ==, !=, <, <=, >, >=, !, &, |,
                sin, cos, tan, tanh, sinh, cosh, cbrt, exp2, log2,
                log10, expm1, log1p, atan, floor, ceil, round,
            )
            @test LatticePDE.lowers_call(f)
        end
        @test !any(
            LatticePDE.lowers_call, (
                laplacian, value_at, ismember, masked, sum, getindex,
            )
        )       # control: terms of their own
        @parameters uxv = 0.3
        vsys = psys(
            [D(ce) ~ -Advect(Upwind1())([uxv, 0.0], ce)],
            [c(0, x, y) ~ 0.0, c(t, x, 0) ~ c(t, x, 1)], [uxv]
        )
        asys = psys(
            [D(ce) ~ -Advect(Upwind1())(ve, ce)],
            [c(0, x, y) ~ 0.0, c(t, x, 0) ~ c(t, x, 1)], Num[]; dvs = [ce, ve]
        )
        u0 = vec([sin(π * i / 8) for i in 1:8, j in 1:4])
        alg = ExplicitEuler(; substeps = 2)
        sv = solve(remake(owned(vsys, 8, 4); u0), alg; dt = 0.1)
        sa = solve(
            remake(owned(asys, 8, 4; inputs = [ve[1] => 0.3, ve[2] => 0.0]); u0),
            alg; dt = 0.1
        )
        @test sv.u[end] == sa.u[end] && sv.u[end] != u0
        # a constant velocity vector (before the fix: refused, its route `[ux, uy]`)
        csys = psys(
            [D(ce) ~ -Advect(Upwind1())([0.3, 0.0], ce)],
            [c(0, x, y) ~ 0.0, c(t, x, 0) ~ c(t, x, 1)], Num[]
        )
        @test solve(remake(owned(csys, 8, 4); u0), alg; dt = 0.1).u[end] == sv.u[end]
        # the velocity's length is checked against the grid's axes
        @test_throws ArgumentError owned(
            psys([D(ce) ~ -Advect(Upwind1())([uxv], ce)], [c(0, x, y) ~ 0.0], [uxv]), 8, 4
        )
    end
end

# `discretize(…; u0, p, tspan)` on both problem kinds equals the
# `remake` route; any other keyword is an `ArgumentError` naming it. Base (c2583722): the
# keywords were a `MethodError` (`discretize` took `inputs` only).
@testitem "discretize keywords" setup = [LP_problems] tags = [:latticepde, :problems] begin
    @testset "discretize keywords" begin
        pidx(prob, s) = LatticePDE.Problems.SII.parameter_index(prob, s)
        withp(p, i, v) = (q = collect(promote_type(eltype(p), typeof(v)), p); q[i] = v; q)
        function emsg(f)
            return try
                f()
                ""
            catch e
                sprint(showerror, e)
            end
        end
        @parameters kd = 1.0 Dd = 0.1
        @parameters Td[1:2] = [0.5, 1.0]
        sys = psys(
            [D(ce) ~ Dd * laplacian(ce) - kd * ce - value_at(Td, ke) * ce],
            [c(0, x, y) ~ 1.0], [kd, Dd, Td]; dvs = [ce, ke]
        )
        K = fill(Int32(1), 4, 4)
        # (one problem; the field algorithm and an OrdinaryDiffEq solver both step it)
        disc = LatticeDiscretization(Grid((4, 4)); T = Float64)
        base = discretize(sys, disc; inputs = [ke => K])
        i = pidx(base.f.sys, kd)
        a = discretize(
            sys, disc; inputs = [ke => K], p = [kd => 2], u0 = [ce => 0.5], tspan = (0, 2)
        )
        r = remake(
            base; p = withp(base.p.values, i, 2.0), u0 = fill(0.5, 16), tspan = (
                0.0, 2.0,
            )
        )
        @test a.p == r.p && collect(a.u0) == collect(r.u0) &&
            a.tspan == r.tspan == (0.0, 2.0)
        for (sa, sr) in (
                (solve(a, ExplicitEuler(); dt = 0.1), solve(r, ExplicitEuler(); dt = 0.1)),
                (
                    solve(a, Tsit5(); abstol = 1.0e-10, reltol = 1.0e-10),
                    solve(r, Tsit5(); abstol = 1.0e-10, reltol = 1.0e-10),
                ),
            )
            @test sa.u[end] == sr.u[end] && sa.t[end] == 2.0
        end
        # a flat `u0`, a parameter vector and an array `u0` per field
        v = discretize(
            sys, disc; inputs = [ke => K], p = collect(a.p.values),
            u0 = fill(0.5, 16), tspan = (0, 2)
        )
        @test v.p == a.p && collect(v.u0) == collect(a.u0)
        @test collect(
            discretize(
                sys, disc; inputs = [ke => K], u0 = [
                    ce =>
                        fill(0.25, 4, 4),
                ]
            ).u0
        ) == fill(0.25, 16)
        # a table through `p` (the owned problem keeps it; `remake` gives the same)
        disc = LatticeDiscretization(Grid((4, 4)); T = Float64)
        pt = discretize(sys, disc; inputs = [ke => K], p = [Td => [0.25, 1.0]])
        @test getp(pt, Td)(pt) == [0.25, 1.0] &&
            getp(pt, Td)(pt) == getp(
            remake(
                discretize(sys, disc; inputs = [ke => K]);
                p = [Td => [0.25, 1.0]]
            ), Td
        )(pt)
        # … and a `remake` of the problem gives it a new table (base: on the ODE path
        # refused, "an ODE problem's tables are fixed")
        o = discretize(
            sys, LatticeDiscretization(Grid((4, 4)); T = Float64); inputs = [ke => K],
            p = [Td => [0.25, 1.0]]
        )
        @test o.ps[Td] == [0.25, 1.0] &&
            remake(o; p = [Td => [0.5, 1.0]]).ps[Td] == [0.5, 1.0]
        # A Dual in `u0` promotes the state (base: `MethodError: no method matching
        # Float64(::Dual)`); an input in `u0` says it is an input and prints its name as
        # written
        dU = discretize(
            sys, disc; inputs = [ke => K], u0 = [
                ce =>
                    ForwardDiff.Dual(0.5, 1.0),
            ]
        )
        @test eltype(dU.u0) <: ForwardDiff.Dual && ForwardDiff.value(dU.u0[1]) == 0.5
        err = emsg(() -> discretize(sys, disc; inputs = [ke => K], u0 = [ke => 1]))
        @test occursin("`kindₛ`", err)
        # any other keyword names itself (base: a `MethodError`); `jac` and `sparse` are
        # keywords
        @test discretize(sys, disc; inputs = [ke => K], jac = true).f.jac isa
            LFP.LatticeJacobian
        err = emsg(() -> discretize(sys, disc; inputs = [ke => K], saveat = 0.1))
        @test occursin("saveat", err)
        # misshapen values are named
        @test occursin(
            "3", emsg(
                () -> discretize(
                    sys, disc; inputs = [ke => K], u0 = [
                        1.0, 2, 3,
                    ]
                )
            )
        )
        @test occursin(
            "nope", emsg(
                () -> discretize(
                    sys, disc; inputs = [ke => K], u0 = [
                        :nope =>
                            1.0,
                    ]
                )
            )
        )
        @test occursin(
            "tspan",
            emsg(() -> discretize(sys, disc; inputs = [ke => K], tspan = 3))
        )
    end
end

# A system whose only equations are aux fields
# `K ~ rhs` has one group with no state, evaluated once per window (0 substeps); the aux
# fields of any system are evaluated at each save, before the copy, and at each `integ[K]`
# read, so a saved or read `K` is `rhs` of the state at that time. Base (743ab0a0): `sol[K]`
# was "Invalid symbol K(t, x, y) for `getsym`" and an aux-only solve saved empty states;
# `integ[K]` failed the same way, also for a system with states.
@testitem "aux fields in B (aux-only systems, sol[K], integ[K])" setup = [
    LP_problems,
] tags = [
    :latticepde, :problems,
] begin
    @testset "aux fields in B (aux-only systems, sol[K], integ[K])" begin
        function emsg(f)
            return try
                f()
                ""
            catch e
                sprint(showerror, e)
            end
        end
        @parameters Kb = 2.0 Da = 0.1 ka = 1.0
        xc = ((1:4) .- 0.5) ./ 4
        # aux only: `:auto` gives the owned problem; `K` at every save (saves every second
        # window)
        sys = psys([Ke ~ Kb + t + x], Equation[], [Kb]; dvs = [Ke])
        p = discretize(sys, LatticeDiscretization(Grid((4, 4)); T = Float64))
        # (one problem with no state)
        @test p isa SciMLBase.ODEProblem && isempty(p.u0)
        sol = solve(p, ExplicitEuler(); dt = 0.25, saveat = 0.5)
        @test sol.retcode == SciMLBase.ReturnCode.Success && sol.t == [0.0, 0.5, 1.0]
        @test LatticePDE.Problems.substep_counts(sol) == [0]          # no state: no substep
        # the aux field is not state
        @test all(isempty, sol.u)
        for (i, ti) in enumerate(sol.t)
            @test sol[Ke, i] ≈ [2.0 + ti + a for a in xc, _ in 1:4] &&
                sol[Ke, i] == sol[Ke, i]
        end
        @test sol[:K] == sol[Ke]                                         # by name too
        ig = init(p, ExplicitEuler(); dt = 0.25)
        step!(ig)
        @test ig[Ke] ≈ [2.25 + a for a in xc, _ in 1:4]                  # read at t = 0.25
        # FieldGroups: `default` sets the window (a pair names no state field: refused
        # naming it)
        @test solve(
            p, FieldGroups(; default = ExplicitEuler()); dt = 0.25,
            saveat = 0.5
        )[Ke] ==
            sol[Ke]
        @test occursin(
            "FieldGroups: `K", emsg(
                () -> solve(
                    p, FieldGroups(
                        Ke =>
                            ExplicitEuler()
                    ); dt = 0.25
                )
            )
        )
        # with states: `K ~ 2c + t` is saved from the saved state at the save time (two
        # substeps per window, so the substep's own aux value, computed from the state
        # before it, would lag)
        sys2 = psys(
            [D(ce) ~ Da * laplacian(ce) - ka * ce, Ke ~ 2ce + t],
            [c(0, x, y) ~ 1.0 + x], [Da, ka]; dvs = [ce, Ke]
        )
        p2 = owned(sys2, 4)
        s2 = solve(p2, ExplicitEuler(); dt = 0.25, saveat = 0.5)
        @test first(substep_counts(s2)) == 2 && s2.t == [0.0, 0.5, 1.0]
        for i in eachindex(s2.t)
            @test s2[Ke, i] ≈ 2 .* s2[ce, i] .+ s2.t[i] rtol = 1.0e-14
        end
        ig2 = init(p2, ExplicitEuler(); dt = 0.25)
        step!(ig2)
        @test ig2[Ke] ≈ 2 .* ig2[ce] .+ 0.25 rtol = 1.0e-14
        # an aux field is not written: the error names it (base: "Invalid symbol")
        @test occursin("`K` is an aux field", emsg(() -> (ig2[Ke] = zeros(4, 4))))
        # … and an unknown name lists it among the names
        @test occursin("`K`", emsg(() -> ig2[:nope]))
        # the `:ode` path: `:auto` gives the ODEProblem for a system with states, and
        # `K` is an observed quantity, `rhs` at the state and time read: `sol[K]` at every
        # save and `integ[K]`, equal to the owned path at t0 (base 8f658abd: "Invalid symbol
        # K(t, x, y)")
        po = discretize(sys2, LatticeDiscretization(Grid((4, 4)); T = Float64))
        @test po isa ODEProblem
        so = SciMLBase.solve(po, Tsit5(); abstol = 1.0e-10, reltol = 1.0e-10, saveat = 0.5)
        @test so.t == [0.0, 0.5, 1.0]
        for i in eachindex(so.t)
            @test so[Ke, i] ≈ 2 .* so[ce, i] .+ so.t[i] rtol = 1.0e-14
            @test so[Ke, i] == so[Ke, i] && size(so[:K, i]) == (4, 4)
        end
        @test so[ce, 1] == s2[ce, 1]
        # the owned path at t0
        @test so[Ke, 1] ≈ s2[Ke, 1] rtol = 1.0e-14
        io = init(po, Tsit5(); abstol = 1.0e-10, reltol = 1.0e-10)
        # a write of `K` on the ODE path is refused in the user's words (before the fix,
        # e0347d1a: "Invalid symbol K(t, x, y) for `setsym`")
        e = emsg(() -> (io[Ke] = zeros(16)))
        @test occursin("`K` is an aux field (`K ~ rhs`)", e) &&
            occursin("cannot be written", e) && !occursin("Invalid symbol", e)
        @test io[Ke] ≈ 2 .* io[ce] .+ io.t rtol = 1.0e-14                 # at t0
        step!(io)
        @test io.t > 0
        @test io[Ke] ≈ 2 .* io[ce] .+ io.t rtol = 1.0e-14
        @test SciMLBase.successful_retcode(SciMLBase.solve!(io))
    end
end
