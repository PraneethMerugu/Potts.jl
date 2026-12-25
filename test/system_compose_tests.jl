# Wrap checks, compose, PDESystem conditions, hand-built inner guard, composed components
# and PottsDynamics.component.

@testitem "system container: wrap checks" setup = [SystemContainerSetup] tags = [
    :potts, :system_container,
] begin
    @testset "system container: wrap checks" begin
        @test_throws ArgumentError PottsDynamics.wrap_system(
            :other, complete(inner_all), nothing, ContainerModels.part()
        )
        @test_throws ArgumentError PottsDynamics.wrap_system(
            :allparts, complete(inner_all), ContainerModels.pde(:x), ContainerModels.part()
        )
        # A completed system composed again is complete but not flat
        trap = compose(complete(ContainerModels.inner_top), [decay])
        @test iscomplete(trap) && !isempty(WL_MTKB.get_systems(trap))
        @test_throws ArgumentError PottsDynamics.wrap_system(
            :allparts, trap, nothing,
            ContainerModels.part()
        )
        # an uncompleted system is completed (flattened) by wrap
        w = PottsDynamics.wrap_system(:allparts, inner_all, nothing, ContainerModels.part())
        @test iscomplete(PottsDynamics.inner(w)) &&
            isempty(WL_MTKB.get_systems(PottsDynamics.inner(w))) &&
            issetequal(unknowns(w), unknowns(complete(inner_all)))
        @test PottsDynamics.fields(W_all) isa PDESystem &&
            PottsDynamics.fields(W_empty) === nothing
        # the sweep payload is the inner System's metadata
        @test WL_MTKB.getmetadata(
            PottsDynamics.inner(w), PottsDynamics.PottsSweepSpec, nothing
        ) isa
            PottsDynamics.PottsSweepSpec
        @test WL_MTKB.getmetadata(
            inner_all, PottsDynamics.PottsSweepSpec, nothing
        ) === nothing
    end
end

@testitem "system container: compose equals the raw reference" setup = [
    SystemContainerSetup,
] tags = [
    :potts, :system_container,
] begin
    @testset "system container: compose equals the raw reference" begin
        C, M_, T_ = ContainerCompose.cell(), ContainerCompose.model(),
            ContainerCompose.top()
        part = ContainerModels.part
        bind(n) = [PottsDynamics.FieldBinding(Symbol[], :vol, :volume)]
        wcell = PottsDynamics.wrap_system(
            :cell, C, nothing,
            part(;
                bindings = [
                    PottsDynamics.FieldBinding(Symbol[], :cbar, :c_mean);
                    bind(:cell)
                ]
            )
        )
        wmodel = PottsDynamics.wrap_system(
            :model, M_, nothing, part(; bindings = bind(:model))
        )
        wtop = PottsDynamics.wrap_system(:top, T_, nothing, part())
        function same(W, ref)
            I = PottsDynamics.inner(W)
            isequal(Set(equations(I)), Set(equations(ref))) &&
                issetequal(unknowns(I), unknowns(ref)) &&
                issetequal(parameters(I), parameters(ref)) &&
                length(parameters(I; initial_parameters = true)) ==
                length(parameters(ref; initial_parameters = true))
        end
        ref = complete(compose(ContainerCompose.model(), [ContainerCompose.cell()]))
        Wb = compose(wmodel, wcell)
        @test same(Wb, ref)                                                    # b7
        @test any(isequal(unwrap(Wb.cell.xc)), unknowns(Wb))
        # nested: top ∘ (model ∘ cell)
        nref = complete(
            compose(
                ContainerCompose.top(),
                [compose(ContainerCompose.model(), [ContainerCompose.cell()])]
            )
        )
        Wn = compose(wtop, compose(wmodel, wcell))
        @test same(Wn, nref)                                                   # b8
        @test any(isequal(unwrap(Wn.model.cell.xc)), unknowns(Wn))
        # negative control: unwrapping the flattened inner (not `get_parent`) loses the
        # hierarchy (trap 1)
        flat = PottsDynamics.wrap_system(
            :model,
            complete(
                compose(
                    PottsDynamics.inner(wmodel), [PottsDynamics.inner(wcell)]; name = :model
                )
            ),
            nothing, part()
        )
        @test_throws ArgumentError flat.cell
        # (path, name) bindings, prefixed at compose, resolve to bound inputs of unknowns(W)
        bs = PottsDynamics.getfield(PottsDynamics.getfield(Wn, :part), :bindings)
        @test sort([(b.path, b.name) for b in bs]) ==
            sort(
            [
                (Symbol[:model], :vol), (Symbol[:model, :cell], :cbar),
                (Symbol[:model, :cell], :vol),
            ]
        )
        for b in bs
            r = unwrap(PottsDynamics.resolve(Wn, b))
            @test any(isequal(r), unknowns(Wn)) &&
                PottsDynamics.ModelingToolkitBase.isinput(r)
        end
        inputs = filter(PottsDynamics.ModelingToolkitBase.isinput, unknowns(Wn))
        # every input is bound
        @test issetequal(inputs, [unwrap(PottsDynamics.resolve(Wn, b)) for b in bs])
        @test occursin(
            "binding model.cell.cbar ← c_mean",
            sprint(show, MIME"text/plain"(), Wn)
        )
        # the resolved terms are template-compile inputs
        @test PottsDynamics.ModelingToolkitBase.mtkcompile(
            PottsDynamics.inner(Wn); inputs
        ) isa System
        # Subsystems are lowered into the payload as model-scope components;
        # top-level content of a hand-built System (wmodel's `D(w)`) and component inputs
        # (wcell's `cbar`, `vol`) are refused by name, never dropped
        function loud(f, what, E::Type{<:Exception} = ArgumentError)
            return try
                f()
                false
            catch e
                e isa E && occursin(what, sprint(showerror, e))
            end
        end
        # wmodel's top level; wcell's inputs
        refused = r"payload cannot build|has the input"
        for W in (Wb, Wn, wcell)
            @test loud(() -> mtkcompile(W), refused, PottsDynamics.PottsCompileError)
            @test loud(
                () -> PottsDynamics.ModelingToolkitBase.structural_simplify(W), refused,
                PottsDynamics.PottsCompileError
            )
            @test loud(
                () -> PottsProblem(W, [], (0, 1)), refused, PottsDynamics.PottsCompileError
            )
            @test loud(() -> extend(W, wtop), refused) &&
                loud(() -> extend(PottsModels.GranerGlazier(; name = :gg), W), refused)
        end
        # control: a model built from its payload compiles and extends
        gg = PottsModels.GranerGlazier(; name = :gg)
        @test mtkcompile(gg) isa CompiledPottsSystem && extend(gg, gg) isa PottsSystem
        # a component carrying CPM statements is refused
        cpm = PottsModels.GranerGlazier(; name = :gg)
        @test_throws ArgumentError compose(wtop, cpm)
    end
end

@testitem "system container: a PDESystem's condition is stored, printed and lowered" setup =
    [SystemContainerSetup] tags = [
    :potts, :system_container,
] begin
    @testset "system container: a PDESystem's condition is stored, printed and \
        lowered" begin
        sys = ContainerBcs(; name = :b, with_bcs = true)
        bcs = PottsDynamics.getfield(PottsDynamics.getfield(sys, :part), :bcs)
        @test length(bcs) == 1 && occursin("masked", string(bcs[1]))
        @test occursin("bc      ", sprint(show, MIME"text/plain"(), sys))
        # Lowered. The sites of the border cell after the last sweep hold 5.0
        σ = zeros(Int32, 8, 8)
        σ[1, :] .= 1
        op = [ownership => σ, kind => [:border]]
        u = solve(
            PottsProblem(sys, op, (0, 2); field_solver = ExplicitEuler(substeps = 1)),
            SequentialCPM()
        ).u[end]
        a, own = u.site.c, Array(u.ownership) .== 1
        @test any(own) && all(a[own] .== 5.0) && maximum(a) == 5.0
        @test any(!=(0.0), a[.!own]) && all(a[.!own] .!= 5.0)
        @test any(
            b -> occursin("masked", string(b)), getfield(PottsDynamics.fields(sys), :bcs)
        )
        @test isempty(
            PottsDynamics.getfield(
                PottsDynamics.getfield(ContainerBcs(; name = :n, with_bcs = false), :part),
                :bcs
            )
        )
    end
end

@testitem "system container: a hand-built inner System with other values or extra \
    statements is refused" setup = [SystemContainerSetup] tags = [
    :potts, :system_container,
] begin
    @testset "system container: a hand-built inner System with other values or extra \
        statements is refused" begin
        g = ContainerGuard(; name = :g)
        part = PottsDynamics.getfield(g, :part)
        m = WL_MTKB.getmetadata(PottsDynamics.inner(g), PottsDynamics._BuiltFrom, nothing)
        # the identity path
        @test m[1] === part && m[2][] === PottsDynamics.inner(g)
        ref = PottsDynamics._inner_system(PottsDynamics._staged(:g, part))
        x = only(filter(v -> occursin("x", string(v)), unknowns(ref)))
        λ = only(filter(v -> string(v) == "λ", parameters(ref)))
        @variables z(PottsDynamics.t)
        function rebuilt(; kw...)
            return System(
                equations(ref), PottsDynamics.t, unknowns(ref), parameters(ref); name = :g,
                observed = observed(ref),
                initialization_eqs = WL_MTKB.initialization_equations(ref), kw...
            )
        end
        function c9(f, E::Type{<:Exception} = ArgumentError)
            return try
                f()
                false
            catch e
                e isa E
            end
        end
        @test mtkcompile(PottsDynamics.wrap_system(:g, rebuilt(), nothing, part)) isa
            CompiledPottsSystem
        @test c9(
            () -> mtkcompile(
                PottsDynamics.wrap_system(
                    :g, rebuilt(;
                        initialization_eqs = [x ~ 9.0]
                    ), nothing, part
                )
            ),
            PottsDynamics.PottsCompileError
        )
        @test c9(
            () -> mtkcompile(
                PottsDynamics.wrap_system(
                    :g, rebuilt(; initial_conditions = Dict(x => 7.0, λ => 5.0)),
                    nothing, part
                )
            ),
            PottsDynamics.PottsCompileError
        )
        @test c9(
            () -> mtkcompile(
                PottsDynamics.wrap_system(
                    :g, rebuilt(;
                        observed = [unwrap(z) ~ 2 * x]
                    ), nothing, part
                )
            ),
            PottsDynamics.PottsCompileError
        )
        @test c9(
            () -> extend(
                g,
                PottsDynamics.wrap_system(
                    :g, rebuilt(; initialization_eqs = [x ~ 9.0]), nothing,
                    part
                )
            )
        )
        @variables yd(PottsDynamics.t)
        dsys = System(
            [
                WL_MTKB.Differential(PottsDynamics.t)(yd) ~ -yd,
            ], PottsDynamics.t; name = :dsys
        )
        par = WL_MTKB.get_parent(PottsDynamics.inner(g))
        for derived in (
                complete(WL_MTKB.extend(dsys, par; name = :g)),
                complete(WL_MTKB.extend(par, dsys)),
            )
            @test WL_MTKB.getmetadata(
                derived, PottsDynamics._BuiltFrom, nothing
            ) !== nothing
            msg = try
                mtkcompile(PottsDynamics.wrap_system(:g, derived, nothing, part))
                "built"
            catch e
                sprint(showerror, e)
            end
            @test occursin("yd", msg)
        end
        composed = complete(WL_MTKB.compose(WL_MTKB.toggle_namespacing(par, true), [dsys]))
        @test WL_MTKB.getmetadata(composed, PottsDynamics._BuiltFrom, nothing) !== nothing
        c = mtkcompile(PottsDynamics.wrap_system(:g, composed, nothing, part))
        @test c isa CompiledPottsSystem &&
            any(v -> occursin("dsys₊yd", string(v)), unknowns(getfield(c, :sys)))
    end
end

@testitem "composed systems: compose results compile, solve and extend" setup = [
    SystemContainerSetup,
] tags = [
    :potts, :system_container,
] begin
    @testset "composed systems: compose results compile, solve and extend" begin
        part = ContainerModels.part
        wdec = PottsDynamics.wrap_system(:decay, ComposeSys.decay(), nothing, part())
        W = compose(ContainerGuard(; name = :g), wdec)
        @test any(isequal(unwrap(W.decay.yd)), unknowns(W))
        c = mtkcompile(W)
        @test c isa CompiledPottsSystem
        σ = zeros(Int32, 8, 8)
        σ[2:4, 2:4] .= 1
        p = PottsProblem(
            W, [PottsDynamics.ownership => σ, PottsDynamics.kind => [1]],
            (0, 10); ode_solver = PottsDynamics.RK4(substeps = 4)
        )
        @test :decay₊yd in propertynames(p.u0.model) && :decay₊kd in propertynames(p.p)
        rk4(h) = 1 - h + h^2 / 2 - h^3 / 6 + h^4 / 24
        u = solve(p, SequentialCPM()).u[end]
        @test u.model.decay₊yd[1] ≈ 2.0 * rk4(0.3 / 4)^40 rtol = 1.0e-12
        @test u.model.decay₊yd[1] ≈ 2.0 * exp(-0.3 * 10) rtol = 1.0e-5
        @test u.model.x[1] ≈ rk4(2.0 / 4)^40 rtol = 1.0e-12
        p0 = PottsProblem(
            ContainerGuard(; name = :g), [
                PottsDynamics.ownership => σ, PottsDynamics.kind => [1],
            ], (0, 1)
        )
        @test !(:decay₊yd in propertynames(p0.u0.model))
        w2 = PottsDynamics.wrap_system(:inner2, ComposeSys.inner2(), nothing, part())
        Wn = compose(W, w2)
        pn = PottsProblem(
            Wn, [PottsDynamics.ownership => σ, PottsDynamics.kind => [1]],
            (0, 10); ode_solver = PottsDynamics.RK4(substeps = 4)
        )
        un = solve(pn, SequentialCPM()).u[end]
        @test un.model.decay₊yd[1] ≈ u.model.decay₊yd[1] rtol = 1.0e-12
        @test un.model.inner2₊zz[1] ≈ rk4(0.1 / 4)^40 rtol = 1.0e-12
        Wd = compose(ContainerGuard(; name = :g), compose(wdec, w2))
        @test any(isequal(unwrap(Wd.decay.inner2.zz)), unknowns(Wd))
        pd = PottsProblem(
            Wd, [PottsDynamics.ownership => σ, PottsDynamics.kind => [1]],
            (0, 10); ode_solver = PottsDynamics.RK4(substeps = 4)
        )
        @test solve(pd, SequentialCPM()).u[end].model.decay₊inner2₊zz[1] ≈
            rk4(0.1 / 4)^40 rtol = 1.0e-12
        pk = PottsProblem(
            W, [PottsDynamics.ownership => σ, PottsDynamics.kind => [1], W.decay.yd => 5.0],
            (
                0, 1,
            )
        )
        @test pk.u0.model.decay₊yd[1] == 5.0
        @test occursin(
            "per cell", sprint(
                showerror, try
                    mtkcompile(
                        compose(ContainerGuard(; name = :g), ComposeCell(; name = :cc))
                    )
                catch e
                    e
                end
            )
        )
        for E in (
                extend(ContainerGuard(; name = :g), W), extend(
                    W, ContainerGuard(;
                        name = :g
                    )
                ),
            )
            pe = PottsProblem(
                E, [PottsDynamics.ownership => σ, PottsDynamics.kind => [1]],
                (0, 10); ode_solver = PottsDynamics.RK4(substeps = 4)
            )
            @test :decay₊kd in propertynames(pe.p) && pe.p.decay₊kd == 0.3
            @test solve(pe, SequentialCPM()).u[end].model.decay₊yd[1] ≈
                2.0 * rk4(0.3 / 4)^40 rtol = 1.0e-12
        end
    end
end

@testitem "composed systems: composed content that cannot be compiled is refused by \
    name" setup = [SystemContainerSetup] tags = [
    :potts, :system_container,
] begin
    @testset "composed systems: composed content that cannot be compiled is refused by \
        name" begin
        part = ContainerModels.part
        M = WL_MTKB
        function msg(f, E::Type{<:Exception} = ArgumentError)
            return try
                f()
                "built"
            catch e
                e isa E ? sprint(showerror, e) : "wrong exception $(typeof(e)), expected $E"
            end
        end
        g = ContainerGuard(; name = :g)
        wdec = PottsDynamics.wrap_system(:decay, ComposeSys.decay(), nothing, part())
        @test occursin(
            "@components", msg(
                () -> compose(
                    g, ComposePerCellComp(;
                        name = :pc
                    )
                )
            )
        )
        @test msg(() -> mtkcompile(compose(g, wdec))) == "built"
        @test occursin(
            "kind",
            msg(
                () -> mtkcompile(compose(g, ComposeTable(; name = :tab))),
                PottsDynamics.PottsCompileError
            )
        )
        W = compose(g, wdec)
        @test occursin("`decay`", msg(() -> compose(W, wdec)))
        @test occursin("`decay`", msg(() -> compose(ComposeModelComp(; name = :mc), wdec)))
        two = msg(
            () -> mtkcompile(
                PottsDynamics.wrap_system(
                    :g, complete(
                        M.compose(
                            M.toggle_namespacing(
                                M.get_parent(PottsDynamics.inner(g)), true
                            ),
                            [ComposeSys.decay(), ComposeSys.decay()]
                        )
                    ),
                    nothing,
                    PottsDynamics.getfield(g, :part)
                )
            ), PottsDynamics.PottsCompileError
        )
        @test occursin("`decay`", two)
        dec = ComposeSys.decay()
        yd = dec.yd
        function with(; kw...)
            return PottsDynamics.wrap_system(
                :h,
                System(
                    PottsDynamics.Equation[], PottsDynamics.t; name = :h,
                    systems = [ComposeSys.decay()], kw...
                ),
                nothing,
                part()
            )
        end
        @test msg(() -> mtkcompile(with())) == "built"
        @test occursin(
            "continuous",
            msg(
                () -> mtkcompile(
                    with(;
                        continuous_events = [[yd ~ 1.0] => [yd ~ M.Pre(yd) + 1.0]]
                    )
                ),
                PottsDynamics.PottsCompileError
            )
        )
        @test occursin(
            "discrete",
            msg(
                () -> mtkcompile(with(; discrete_events = [1.0 => [yd ~ M.Pre(yd) + 1.0]])),
                PottsDynamics.PottsCompileError
            )
        )
        @test occursin(
            "tstops",
            msg(() -> mtkcompile(with(; tstops = [0.5])), PottsDynamics.PottsCompileError)
        )
        par = M.get_parent(PottsDynamics.inner(g))
        xg = only(filter(v -> occursin("x", string(v)), unknowns(PottsDynamics.inner(g))))
        ev = System(
            PottsDynamics.Equation[], PottsDynamics.t; name = :ev, discrete_events = [
                1.0 =>
                    [xg ~ M.Pre(xg) + 1.0],
            ]
        )
        @test occursin(
            "discrete", msg(
                () -> mtkcompile(
                    PottsDynamics.wrap_system(
                        :g, complete(M.extend(ev, par; name = :g)), nothing,
                        PottsDynamics.getfield(g, :part)
                    )
                ), PottsDynamics.PottsCompileError
            )
        )
        @test occursin(
            "costs",
            msg(() -> mtkcompile(with(; costs = [2.0])), PottsDynamics.PottsCompileError)
        )
        for (f, what) in (
                (ComposeNeg.noisy, "noise equations"),
                (ComposeNeg.constrained, "constraints"),
                (ComposeNeg.costly, "costs"), (ComposeNeg.poisson, "poissonians"),
            )
            top = msg(
                () -> mtkcompile(
                    PottsDynamics.wrap_system(
                        :h, f(:h; systems = [ComposeSys.decay()]), nothing,
                        part()
                    )
                ),
                PottsDynamics.PottsCompileError
            )
            comp = msg(
                () -> mtkcompile(
                    compose(g, PottsDynamics.wrap_system(:hz, f(:hz), nothing, part()))
                ),
                PottsDynamics.PottsCompileError
            )
            @test occursin(what, top)
            @test occursin(what, comp)
            occursin(what, top) && occursin(what, comp) || @info "C9 guard" what top comp
        end
        @test_throws MethodError PottsDynamics.wrap_system(:x, 1.0, nothing, part())
        @test occursin(
            "spans",
            msg(
                () -> compose(
                    g,
                    PottsDynamics.wrap_system(
                        :decay, ComposeSys.decay(),
                        ContainerModels.pde(:decay), part()
                    )
                )
            )
        )
        @test occursin(
            "spans", msg(
                () -> mtkcompile(
                    PottsDynamics.wrap_system(
                        :h, System(
                            PottsDynamics.Equation[], PottsDynamics.t;
                            name = :h, systems = [ComposeSys.decay()]
                        ),
                        ContainerModels.pde(:h),
                        part()
                    )
                ), PottsDynamics.PottsCompileError
            )
        )
        fsys = getfield(mtkcompile(ComposeField(; name = :wf)), :sys)
        @test PottsDynamics.fields(fsys) !== nothing
        @test msg(
            () -> mtkcompile(
                compose(
                    fsys, PottsDynamics.wrap_system(
                        :decay, ComposeSys.decay(), nothing, part()
                    )
                )
            )
        ) ==
            "built"
        @test occursin(
            "kinds", msg(
                () -> compose(
                    g, PottsDynamics.wrap_system(
                        :decay, ComposeSys.decay(), nothing,
                        part(; kinds = [:medium, :ka, :kb])
                    )
                )
            )
        )
        @test occursin("kinds", msg(() -> compose(g, ComposeFoldOther(; name = :pf))))
        @test occursin(
            "lattice", msg(
                () -> compose(
                    g, PottsDynamics.wrap_system(
                        :decay, ComposeSys.decay(), nothing,
                        part(; lattice = PottsDynamics.lattice_spec((6, 6)))
                    )
                )
            )
        )
        @test occursin(
            "fold",
            msg(
                () -> mtkcompile(compose(g, ComposeFoldSame(; name = :pf))),
                PottsDynamics.PottsCompileError
            )
        )
        pc = ComposePerCellComp(; name = :pc)
        hand = PottsDynamics.wrap_system(
            :g, complete(
                M.compose(
                    M.toggle_namespacing(M.get_parent(PottsDynamics.inner(g)), true),
                    [M.toggle_namespacing(M.get_parent(PottsDynamics.inner(pc)), true)]
                )
            ),
            nothing,
            PottsDynamics.getfield(g, :part)
        )
        @test occursin(
            "@components", msg(() -> mtkcompile(hand), PottsDynamics.PottsCompileError)
        )
        @test occursin(
            "`x`",
            msg(
                () ->
                compose(
                    g, PottsDynamics.wrap_system(:x, ComposeNeg.xsys(), nothing, part())
                )
            )
        )
        @test occursin(
            "input",
            msg(
                () -> mtkcompile(
                    compose(
                        g, PottsDynamics.wrap_system(
                            :vv, ComposeNeg.vsys(), nothing, part()
                        )
                    )
                ),
                PottsDynamics.PottsCompileError
            )
        )
        @test occursin(
            "input",
            msg(
                () -> mtkcompile(
                    compose(
                        g, PottsDynamics.wrap_system(
                            :cell, ContainerCompose.cell(), nothing,
                            part()
                        )
                    )
                ),
                PottsDynamics.PottsCompileError
            )
        )
    end
end

@testitem "PottsDynamics.component composes an MTK System into a model with an \
    energy" setup = [SystemContainerSetup] tags = [
    :potts, :system_container,
] begin
    @testset "PottsDynamics.component composes an MTK System into a model with an \
        energy" begin
        function msg(f, E::Type{<:Exception} = ArgumentError)
            return try
                f()
                "built"
            catch e
                e isa E ? sprint(showerror, e) : "wrong exception $(typeof(e)), expected $E"
            end
        end
        m = DecayWithEnergy(; name = :m)
        @test !isempty(PottsDynamics.hamiltonian(m))
        comp = PottsDynamics.component(:decay, ComposeSys.decay(), m)
        @test isempty(PottsDynamics.hamiltonian(comp)) &&
            PottsDynamics.lattice(comp) == PottsDynamics.lattice(m)
        W = compose(m, comp)
        @test any(isequal(unwrap(W.decay.yd)), unknowns(W)) &&
            !isempty(PottsDynamics.hamiltonian(W))
        σ = zeros(Int32, 8, 8)
        σ[2:4, 2:4] .= 1
        p = PottsProblem(
            W, [PottsDynamics.ownership => σ, PottsDynamics.kind => [1]], (0, 10);
            ode_solver = PottsDynamics.RK4(substeps = 4), seed = 2
        )
        sol = solve(p, SequentialCPM())
        rk4(h) = 1 - h + h^2 / 2 - h^3 / 6 + h^4 / 24
        @test sol.u[end].model.decay₊yd[1] ≈ 2.0 * rk4(0.3 / 4)^40 rtol = 1.0e-12
        @test sol.u[end].model.x[1] ≈ rk4(2.0 / 4)^40 rtol = 1.0e-12
        @test sol.u[end].ownership != σ
        old = msg(
            () -> compose(
                m,
                PottsDynamics.wrap_system(
                    :decay, ComposeSys.decay(), nothing, PottsDynamics.part(m)
                )
            )
        )
        @test occursin("energies", old)
        part = ContainerModels.part
        g = ContainerGuard(; name = :g)
        kinds = msg(
            () -> compose(
                g,
                PottsDynamics.wrap_system(
                    :decay, ComposeSys.decay(), nothing, part(;
                        kinds = [:medium, :ka]
                    )
                )
            )
        )
        lat = msg(
            () -> compose(
                g,
                PottsDynamics.wrap_system(
                    :decay, ComposeSys.decay(), nothing,
                    part(; lattice = PottsDynamics.lattice_spec((6, 6)))
                )
            )
        )
        @test occursin("kinds", kinds)
        @test occursin("lattice", lat)
        @test !startswith(
            msg(() -> PottsDynamics.component(:other, ComposeSys.decay(), m)),
            "not an ArgumentError"
        ) &&
            msg(() -> PottsDynamics.component(:other, ComposeSys.decay(), m)) != "built"
    end
end
