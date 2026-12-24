# Sources: D-159, D-160, D-162, D-164, D-165, D-170; research/mtk-native-plan.md §5, §6, §9.
# Every ModelingToolkit claim the paper and the docs make, each checked against the code
# through the public MTK, Symbolics and SciML interfaces: if a claim below stops being
# true, this file fails.
#
# The claims and their checks (public API only; one testset per claim):
#  C1. "PottsDynamics.jl is built on ModelingToolkit. Every Potts model is a ModelingToolkit
#      `AbstractSystem`" (D-137, D-159). `PottsSystem <:
#      ModelingToolkitBase.AbstractSystem`; every published model and the fixture is one and
#      wraps a complete MTK `System` (`PottsDynamics.inner(sys)`, D-256); none is itself a
#      `ModelingToolkitBase.System` (the forbidden "models are MTK `System`s").
#  C2. "... whose parameters, state variables, equations, observables ... are Symbolics
#      expressions that ModelingToolkit's generic tools can inspect and index" (plan §5;
#      since C4 "complete" holds through the complete System a model wraps,
#      `PottsDynamics.inner(sys)`: MTK's `complete` of the container itself is refused). On every
#      published model MTK's own `equations`, `unknowns`, `parameters`, `observed`, `nameof`
#      work and return Symbolics objects and equal the inner System's; `extend` merges two
#      models; SymbolicIndexingInterface `getu` (an observed algebraic variable included),
#      `getp` and `setp` work on a fixture's problem, solution and integrator.
#  C3. The Hamiltonian, drives and constraints are Symbolics expressions readable through
#      MTK's metadata API (D-160): `PottsDynamics.hamiltonian`, `PottsDynamics.drives`, the payload's
#      `constraints`, and `getmetadata(PottsDynamics.inner(sys), PottsDynamics.PottsSweepSpec,
#      nothing)` on every published model (authored and compiled); a plain `System` has no
#      payload (negative control).
#  C4. "The continuous parts of a model, its cell- and model-scale ODEs, are ModelingToolkit
#      systems compiled by `mtkcompile`; PottsDynamics.jl lowers the simplified equations into its
#      batched kernels" (D-165). `PottsDynamics.ode_system(csys, :cell | :model)` is a scheduled
#      `System` (MTK's mark of an `mtkcompile` result); the algebraic variables are its
#      `observed` equations and not unknowns; they are not stored in the problem's state
#      (PottsDynamics lowers the *simplified* system); the run matches the exact explicit-Euler
#      oracle in every cell. Negative control: the same alias in a plain `System` under
#      `complete` stays an unknown and is not scheduled.
#  C5. "Existing ModelingToolkit models plug in as components", compiled by `mtkcompile`,
#      clocked ones through MTK's discrete pass (plan §5, D-038,
#      `boolean_network_tests.jl`). A continuous component's alias is eliminated (only
#      `mtkcompile`'s unknowns become cell variables) and the component runs as its Euler
#      oracle; a `ShiftIndex` Boolean network ticks as its hand recurrence.
#  C6. "update rules", not events (D-162, D-164). `PottsDynamics.updates(sys)` lists each update as
#  a
#      Symbolics `Equation` in MTK's `Pre` form; `ModelingToolkitBase.discrete_events` and
#      `continuous_events` of `PottsDynamics.inner(sys)` are empty on every published model and the
#      fixture, so nothing may claim that events are MTK callbacks or compiled by MTK.
#  C7. "Entity-local initialization equations are ModelingToolkit initialization systems,
#      solved per cell by MTK's `InitializationProblem`" (D-170).
#      `PottsDynamics.initialization_system(csys, :cell)` is a complete `System` whose
#      `initialization_equations` are the authored ones; the per-cell values PottsDynamics puts in
#      `u0` equal, cell by cell, what MTK's own `InitializationProblem` of that system gives
#      with the cell's inputs (oracle 2: the hand value √volume), and differ between cells
#      of different volume.
#  C8. Fields are not compiled by MTK (D-165; D-159 did not adopt MTK field compilation). A
#      field PDE (`Differential(t)` of the field variable on its left side) is listed by
#      MTK's `equations` of the model's `PDESystem`; no `ode_system` or
#      `initialization_system` holds the field variable or applies the `laplacian`
#      operator, `ode_system(csys, :field)` is an `ArgumentError`, and Merks (field PDEs
#      only) has no ODE system in either scope. The checks read the expression trees
#      (operations and variable names), not printed forms.
#  C9. "The stochastic lattice dynamics ... are compiled from the symbolic Hamiltonian by
#      PottsDynamics.jl's own code generator" (plan §5): `mtkcompile` of a `PottsSystem` is PottsDynamics'
#      method and returns a `CompiledPottsSystem` (not an MTK `System`); MTK's `ODEProblem`
#      and `JumpProblem` refuse every published model, plain and compiled, naming
#      `PottsProblem` (D-137 rule 5: the forbidden "MTK simulates the CPM").

@testsetup module ModelingToolkitClaimsSetup
include(joinpath(@__DIR__, "..", "shared", "common.jl"))
include(joinpath(@__DIR__, "..", "fixtures.jl"))
using PottsDynamics: CorePotts
const CLAIMS_M = PottsDynamics.ModelingToolkitBase
const CLAIMS_S = PottsDynamics.Symbolics
const SII = PottsDynamics.SymbolicIndexingInterface
claims_name(x) = SII.getname(x)
claims_names(xs) = Set{Symbol}(claims_name(x) for x in xs)
byname(xs, n) = only(x for x in xs if claims_name(x) === n)
claims_symbolic(e) = CLAIMS_S.unwrap(e) isa PottsDynamics.SymbolicUtils.BasicSymbolic
# the operations an expression (or both sides of an equation) applies, and the names of the
# variables it reads (`c` for `c(t, x, y)`), from its expression tree
function claims_tree(ex, ops = Set{Any}(), names = Set{Symbol}())
    SU = PottsDynamics.SymbolicUtils
    x = CLAIMS_S.unwrap(ex)
    if x isa CLAIMS_S.Equation
        claims_tree(x.lhs, ops, names)
        claims_tree(x.rhs, ops, names)
    elseif SU.iscall(x)
        op = SU.operation(x)
        push!(ops, op)
        op isa SU.BasicSymbolic && push!(names, nameof(op))
        foreach(a -> claims_tree(a, ops, names), SU.arguments(x))
    elseif SU.issym(x)
        push!(names, nameof(x))
    end
    return (; ops, names)
end
# an equation whose left side is `Differential(t)` of a call of the variable named `n`
# (`D(c(t, x, y))` for `n = :c`)
function claims_rate_of(e, n)
    SU = PottsDynamics.SymbolicUtils
    l = CLAIMS_S.unwrap(e.lhs)
    (SU.iscall(l) && SU.operation(l) isa CLAIMS_S.Differential) || return false
    isequal(SU.operation(l).x, CLAIMS_S.unwrap(PottsDynamics.t)) || return false
    u = only(SU.arguments(l))
    return SU.iscall(u) && SU.operation(u) isa SU.BasicSymbolic &&
        nameof(SU.operation(u)) === n
end
claims_applies(e, f) = f in claims_tree(e).ops
function clear(f, words...)
    return try
        f()
        false
    catch err
        ok = err isa ArgumentError &&
            (isempty(words) || occursin(first(words), sprint(showerror, err)))
        ok || @info "expected an ArgumentError" exception = err
        ok
    end
end
# ---------------------------------------------------------------------------------------
# Fixtures

# a continuous MTK component with an algebraic alias (only `mtkcompile` removes `yal`)
const CLAIMS_DC = let t = PottsDynamics.t
    CLAIMS_M.@variables y(t) = 1.0 yal(t)
    CLAIMS_M.@parameters kc = 0.1
    CLAIMS_M.System([PottsDynamics.D(y) ~ -kc * yal, yal ~ y], t; name = :dc)
end
# a clocked Boolean network (the docs' tutorial 5 network, with the input fixed on)
const GRN = let t = PottsDynamics.t, k = CLAIMS_M.ShiftIndex(PottsDynamics.t, 0)
    CLAIMS_M.@variables A(t)::Bool = false B(t)::Bool = true
    CLAIMS_M.@parameters on::Bool = true
    CLAIMS_M.System([A(k) ~ on & !B(k - 1), B(k) ~ A(k - 1)], t; name = :grn)
end
# every construct a claim is about, in one model: cell and model ODEs with algebraic
# variables, a field PDE, an update, an initialization equation, two components
# the field `c`, a plain MTK PDESystem coupled with `@fields`
function field_pde()
    t, L = PottsDynamics.t, PottsDynamics.LatticePDE
    PottsDynamics.ModelingToolkitBase.@parameters x y Dc = 0.1
    PottsDynamics.ModelingToolkitBase.@variables c(..)
    C = c(t, x, y)
    return PottsDynamics.ModelingToolkitBase.PDESystem(
        [PottsDynamics.D(C) ~ Dc * L.laplacian(C) - 0.1 * C], [c(0, x, y) ~ 0.0],
        L.lattice_domain(t, (x, y), (12, 8)), [t, x, y], [C], [Dc]; name = :claims_field
    )
end
@potts_model All begin
    @kinds medium A
    @parameters begin
        k = 0.1
        r = 0.2
    end
    @variables begin
        x(cell) = 2.0
        xalias(cell) = 0.0
        m(model) = 0.0
        gap(model) = 0.0
        acc(cell) = 0.0
    end
    @components cells(A) dc = CLAIMS_DC
    @components cells(A) grn = GRN
    @lattice Lattice((12, 8))
    @fields field_pde()
    @variables rt(cell), [guess = 1.0]
    @energy cells => (volume - 16.0)^2
    @equations begin
        D(x) ~ -k * xalias
        xalias ~ x
        D(m) ~ r * gap
        gap ~ 1 - m
    end
    @initialization_equations rt^2 ~ volume
    @after_mcs acc ~ Pre(acc) + xalias
    @sweep Metropolis(; temperature = 1.0)
end
# for `extend`
@potts_model Extra begin
    @kinds medium A
    @parameters κ = 0.75
    @lattice Lattice((12, 8))
    @energy cells => κ * volume
    @sweep Metropolis(; temperature = 1.0)
end
# two cells: 16 sites (id 1) and 12 sites (id 2)
const Claimsσ = (s = zeros(Int32, 12, 8); s[3:6, 3:6] .= 1; s[7:10, 3:5] .= 2; s)
const CLAIMS_N = 5
function claims_prob()
    return PottsProblem(
        All(; name = :all), [ownership => Claimsσ, kind => [:A, :A]], (0, CLAIMS_N);
        seed = 3, field_solver = ExplicitEuler(substeps = 2)
    )
end
# every published model (construction only)
const MODELS = [
    ("GranerGlazier", () -> GranerGlazier(; name = :gg)),
    ("WortelAct", () -> WortelAct(; name = :act, lattice = (8, 8))),
    (
        "WortelAct connected",
        () -> WortelAct(; name = :act, lattice = (8, 8), connected = true),
    ),
    ("MerksVasculogenesis", () -> MerksVasculogenesis(; name = :merks, lattice = (8, 8))),
    (
        "MerksVasculogenesis contact-inhibited",
        () -> MerksVasculogenesis(;
            name = :merks, lattice = (8, 8),
            contact_inhibited = true
        ),
    ),
    ("Merks2006", () -> Merks2006(; name = :m6, lattice = (16, 16))),
    ("Merks2006 hard", () -> Merks2006(; name = :m6, lattice = (16, 16), rule = :hard)),
    ("Merks2008", () -> Merks2008(; name = :m8, lattice = (16, 16))),
    (
        "Merks2008 extension only",
        () -> Merks2008(; name = :m8, lattice = (16, 16), mode = :extension_only),
    ),
    ("SingleDivisionFixture", () -> SingleDivisionFixture(; name = :fixture)),
    (
        "OpenVTGrowingMonolayer",
        () -> OpenVTGrowingMonolayer(; name = :openvt, lattice = (24, 24)),
    ),
    ("AkeebInvasion", () -> AkeebInvasion(; name = :akeeb, lattice = (60, 40))),
    ("OpenVTChain", () -> OpenVTChain(; name = :chain)),
    (
        "OpenVTReferenceMonolayer",
        () -> OpenVTReferenceMonolayer(; name = :ref, lattice = (24, 24)),
    ),
]
const ALL = [MODELS; ("All fixture", () -> All(; name = :all))]
include(joinpath(@__DIR__, "..", "shared", "export_visible.jl"))
end

@testitem "modelingtoolkit claims C1: every Potts model is a ModelingToolkit \
    AbstractSystem, not a System" setup = [ModelingToolkitClaimsSetup] tags = [
    :pottsmodels, :acceptance,
] begin
    # --------------------------------------------------------------------------------------
    # C1. Built on ModelingToolkit: every model is an MTK `AbstractSystem`, not a `System`
    @testset "modelingtoolkit claims C1: every Potts model is a ModelingToolkit \
        AbstractSystem, not a System" begin
        @test PottsSystem <: CLAIMS_M.AbstractSystem
        @test !(PottsSystem <: CLAIMS_M.System)
        @testset "$label" for (label, build) in ALL
            sys = build()
            @test sys isa CLAIMS_M.AbstractSystem && sys isa PottsSystem
            @test !(sys isa CLAIMS_M.System)
            cs = PottsDynamics.inner(sys)
            @test cs isa CLAIMS_M.System && CLAIMS_M.iscomplete(cs)
        end
        # control: an MTK System is both, so the detector can tell them apart
        @test CLAIMS_DC isa CLAIMS_M.System && CLAIMS_DC isa CLAIMS_M.AbstractSystem
    end
end

@testitem "modelingtoolkit claims C2: MTK's generic accessors on every published \
    model" setup = [ModelingToolkitClaimsSetup] tags = [
    :pottsmodels, :acceptance,
] begin
    # --------------------------------------------------------------------------------------
    # C2. MTK's generic tools inspect and index a Potts model (and complete its inner
    # System)
    @testset "modelingtoolkit claims C2: MTK's generic accessors on every published \
        model" begin
        @testset "$label" for (label, build) in ALL
            sys = build()
            @test CLAIMS_M.equations(sys) isa AbstractVector{<:CLAIMS_S.Equation}
            @test CLAIMS_M.observed(sys) isa AbstractVector{<:CLAIMS_S.Equation}
            u = CLAIMS_M.unknowns(sys)
            p = CLAIMS_M.parameters(sys)
            @test !isempty(p) || !isempty(u)
            @test all(claims_symbolic, u) && all(claims_symbolic, p)
            @test nameof(sys) isa Symbol
            @test claims_names(CLAIMS_M.unknowns(PottsDynamics.inner(sys))) == claims_names(u)
            @test claims_names(CLAIMS_M.parameters(PottsDynamics.inner(sys))) == claims_names(p)
        end
        sys = All(; name = :all)
        @test Set([:x, :xalias, :m, :gap, :acc, :rt]) ⊆ claims_names(CLAIMS_M.unknowns(sys))
        # the field `c` is in the PDESystem, not among the System's unknowns; `sys.c` names
        # it
        @test !(:c in claims_names(CLAIMS_M.unknowns(sys))) && PottsDynamics.info(sys.c).name === :c
        @test Set([:k, :r, :Dc]) ⊆ claims_names(CLAIMS_M.parameters(sys))
        # `extend` merges two models
        ext = extend(Extra(; name = :extra), sys)
        @test ext isa PottsSystem
        @test :κ in claims_names(CLAIMS_M.parameters(ext)) &&
            :k in claims_names(CLAIMS_M.parameters(ext))
        @test length(PottsDynamics.hamiltonian(ext)) == 2
    end
end

@testitem "modelingtoolkit claims C2: SymbolicIndexingInterface on a problem, a solution \
    and an integrator" setup = [ModelingToolkitClaimsSetup] tags = [
    :pottsmodels, :acceptance,
] begin
    @testset "modelingtoolkit claims C2: SymbolicIndexingInterface on a problem, a \
        solution and an integrator" begin
        prob = claims_prob()
        @test SII.getp(prob, :k)(prob) == 0.1
        sol = solve(prob, SequentialCPM(); saveat = 1)
        xs = SII.getu(sol, :x)(sol)
        @test length(xs) == CLAIMS_N + 1 && all(v -> length(v) == 2, xs)
        # an observed (algebraic) variable is indexed like a stored one
        @test SII.getu(sol, :xalias)(sol) == xs
        @test sol[:xalias] == sol[:x]
        integ = PottsDynamics.SciMLBase.init(prob, SequentialCPM())
        SII.setp(integ, :k)(integ, 0.3)
        @test SII.getp(integ, :k)(integ) == 0.3
    end
end

@testitem "modelingtoolkit claims C3: hamiltonian, drives, constraints and PottsSweepSpec \
    metadata" setup = [ModelingToolkitClaimsSetup] tags = [
    :pottsmodels, :acceptance,
] begin
    # --------------------------------------------------------------------------------------
    # C3. The Hamiltonian as Symbolics expressions, read through MTK's metadata API
    @testset "modelingtoolkit claims C3: hamiltonian, drives, constraints and \
        PottsSweepSpec metadata" begin
        @testset "$label" for (label, build) in ALL
            sys = build()
            H = PottsDynamics.hamiltonian(sys)
            @test H isa AbstractVector && !isempty(H)
            @test all(t -> t isa Pair && claims_symbolic(last(t)), H)
            @test all(claims_symbolic, PottsDynamics.drives(sys))
            @test CLAIMS_M.getmetadata(
                PottsDynamics.inner(sys), PottsDynamics.PottsSweepSpec,
                nothing
            ).constraints isa
                AbstractVector
            for s in (
                    PottsDynamics.inner(sys), mtkcompile(sys),
                    PottsDynamics.inner(getfield(mtkcompile(sys), :sys)),
                )
                @test CLAIMS_M.hasmetadata(s, PottsDynamics.PottsSweepSpec)
                spec = CLAIMS_M.getmetadata(s, PottsDynamics.PottsSweepSpec, nothing)
                @test spec isa PottsDynamics.PottsSweepSpec
                @test length(spec.hamiltonian) == length(H)
                @test all(isequal(last(a), last(b)) for (a, b) in zip(spec.hamiltonian, H))
            end
        end
        sys = All(; name = :all)
        @test claims_names(CLAIMS_S.get_variables(last(only(PottsDynamics.hamiltonian(sys))))) ==
            Set([:volume])
        # N: a plain MTK System carries no sweep payload
        @test !CLAIMS_M.hasmetadata(CLAIMS_DC, PottsDynamics.PottsSweepSpec)
        @test CLAIMS_M.getmetadata(CLAIMS_DC, PottsDynamics.PottsSweepSpec, nothing) === nothing
        @test !CLAIMS_M.hasmetadata(CLAIMS_M.mtkcompile(CLAIMS_DC), PottsDynamics.PottsSweepSpec)
    end
end

@testitem "modelingtoolkit claims C4: cell and model ODEs through mtkcompile" setup = [
    ModelingToolkitClaimsSetup,
] tags = [
    :pottsmodels, :acceptance,
] begin
    # --------------------------------------------------------------------------------------
    # C4. Cell and model ODEs are MTK systems compiled by `mtkcompile`; PottsDynamics lowers the
    # result
    @testset "modelingtoolkit claims C4: cell and model ODEs through mtkcompile" begin
        cs = mtkcompile(All(; name = :all))
        for (scope, diff, alg, par) in ((:cell, :x, :xalias, :k), (:model, :m, :gap, :r))
            o = PottsDynamics.ode_system(cs, scope)
            @test o isa CLAIMS_M.System
            # an `mtkcompile` result
            @test CLAIMS_M.iscomplete(o) && CLAIMS_M.isscheduled(o)
            @test claims_names(CLAIMS_M.unknowns(o)) == Set([diff])
            @test alg in claims_names(o.lhs for o in CLAIMS_M.observed(o))
            @test !(alg in claims_names(CLAIMS_M.unknowns(o)))
            @test par in claims_names(CLAIMS_M.parameters(o))
            @test length(CLAIMS_M.equations(o)) == 1
        end
        # PottsDynamics lowers the simplified system: the eliminated variables are not stored
        prob = claims_prob()
        @test :x in propertynames(prob.u0.cell) && !(:xalias in propertynames(prob.u0.cell))
        @test :m in propertynames(prob.u0.model) && !(:gap in propertynames(prob.u0.model))
        # and the run is the exact explicit-Euler oracle in every cell: x₀·0.9^N, 1 − 0.8^N
        sol = solve(prob, SequentialCPM(); saveat = 1)
        @test all(
            n -> isapprox(sol[:x][n + 1], fill(2.0 * 0.9^n, 2); rtol = 1.0e-12),
            0:CLAIMS_N
        )
        @test all(
            n -> isapprox(sol[:m][n + 1], 1 - 0.8^n; rtol = 1.0e-12, atol = 1.0e-15),
            0:CLAIMS_N
        )
        # N: the oracle can fail (a wrong rate does not match)
        @test !isapprox(sol[:x][end], fill(2.0 * 0.8^CLAIMS_N, 2); rtol = 1.0e-6)
        # N: the scheduled detector can fail: `complete` alone keeps the alias and is not
        # scheduled
        plain = CLAIMS_M.complete(CLAIMS_DC)
        @test !CLAIMS_M.isscheduled(plain) && :yal in claims_names(CLAIMS_M.unknowns(plain))
        @test CLAIMS_M.isscheduled(CLAIMS_M.mtkcompile(CLAIMS_DC))
        # an uncompiled model has no ODE system (the message names mtkcompile)
        @test clear(() -> PottsDynamics.ode_system(All(; name = :all), :cell), "mtkcompile")
    end
end

@testitem "modelingtoolkit claims C5: components, continuous and clocked" setup = [
    ModelingToolkitClaimsSetup,
] tags = [
    :pottsmodels, :acceptance,
] begin
    # --------------------------------------------------------------------------------------
    # C5. MTK models plug in as components, compiled by `mtkcompile` (continuous and
    # clocked)
    @testset "modelingtoolkit claims C5: components, continuous and clocked" begin
        prob = claims_prob()
        names = propertynames(prob.u0.cell)
        # only `mtkcompile(dc)`'s unknowns become cell variables: the alias `yal` is
        # eliminated
        @test claims_names(CLAIMS_M.unknowns(CLAIMS_M.mtkcompile(CLAIMS_DC))) == Set([:y])
        @test :dc₊y in names && !(:dc₊yal in names)
        @test Set([:grn₊A, :grn₊B]) ⊆ Set(names)
        sol = solve(prob, SequentialCPM(); saveat = 1)
        # the continuous component: y₀·(1 − kc)^N under explicit Euler
        @test all(
            n -> isapprox(sol[:dc₊y][n + 1], fill(0.9^n, 2); rtol = 1.0e-12),
            0:CLAIMS_N
        )
        # the clocked network: Aₙ = on ∧ ¬Bₙ₋₁, Bₙ = Aₙ₋₁, one tick per MCS (hand
        # recurrence)
        A, B = false, true
        want = [(A, B)]
        for _ in 1:CLAIMS_N
            A, B = true & !B, A
            push!(want, (A, B))
        end
        @test [Bool.(a) for a in sol[:grn₊A]] == [fill(w[1], 2) for w in want]
        @test [Bool.(b) for b in sol[:grn₊B]] == [fill(w[2], 2) for w in want]
        # N: the sequence is not constant
        @test any(w -> w[1], want) && any(w -> !w[1], want)
        # the equations of both components are listed by MTK's `equations`, namespaced
        eqnames = string.(CLAIMS_M.equations(All(; name = :all)))
        @test any(e -> occursin("dc₊y", e), eqnames) &&
            any(e -> occursin("grn₊A", e), eqnames)
    end
end

@testitem "modelingtoolkit claims C6: update rules, not events" setup = [
    ModelingToolkitClaimsSetup,
] tags = [
    :pottsmodels, :acceptance,
] begin
    # --------------------------------------------------------------------------------------
    # C6. Update rules in MTK's `Pre` form; no event callbacks
    @testset "modelingtoolkit claims C6: update rules, not events" begin
        sys = All(; name = :all)
        for s in (sys, mtkcompile(sys))
            us = PottsDynamics.updates(s)
            @test length(us) == 1
            u = only(us)
            @test u.phase === :after_mcs && u.scope === :cell && u.every == PottsDynamics.Every(1)
            @test u.eq isa CLAIMS_S.Equation
            @test claims_name(u.eq.lhs) === :acc
            r = CLAIMS_S.unwrap(u.eq.rhs)
            # `Pre(acc)` appears in MTK's own operator
            found = Ref(false)
            function walk(e)
                PottsDynamics.SymbolicUtils.iscall(e) &&
                    (
                    PottsDynamics.SymbolicUtils.operation(e) isa CLAIMS_M.Pre &&
                        (found[] = true);
                    foreach(walk, PottsDynamics.SymbolicUtils.arguments(e))
                )
                return nothing
            end
            walk(r)
            @test found[]
        end
        @testset "$label" for (label, build) in ALL
            s = build()
            @test PottsDynamics.updates(s) isa AbstractVector
            @test all(u -> u.eq isa CLAIMS_S.Equation, PottsDynamics.updates(s))
            @test isempty(CLAIMS_M.discrete_events(PottsDynamics.inner(s)))
            @test isempty(CLAIMS_M.continuous_events(PottsDynamics.inner(s)))
        end
    end
end

@testitem "modelingtoolkit claims C7: initialization through InitializationProblem, per \
    cell" setup = [ModelingToolkitClaimsSetup] tags = [
    :pottsmodels, :acceptance,
] begin
    # --------------------------------------------------------------------------------------
    # C7. Entity-local initialization: MTK initialization systems, solved per cell by MTK's
    # `InitializationProblem`
    @testset "modelingtoolkit claims C7: initialization through InitializationProblem, \
        per cell" begin
        cs = mtkcompile(All(; name = :all))
        isys = PottsDynamics.initialization_system(cs, :cell)
        @test isys isa CLAIMS_M.System && CLAIMS_M.iscomplete(isys)
        ieqs = CLAIMS_M.initialization_equations(isys)
        @test length(ieqs) == 1
        @test :rt in claims_names(CLAIMS_M.unknowns(isys))
        @test PottsDynamics.initialization_system(cs, :model) === nothing
        # PottsDynamics' per-cell values
        prob = claims_prob()
        vol = [16.0, 12.0]
        got = Vector{Float64}(Array(prob.u0.cell.rt))
        @test isapprox(got, sqrt.(vol); rtol = 1.0e-9)                 # oracle 2: by hand
        # per cell, not one value
        @test got[1] != got[2]
        # oracle 1: MTK's own InitializationProblem of the same system, given each cell's
        # input
        rt = byname(CLAIMS_M.unknowns(isys), :rt)
        inputs = CLAIMS_M.parameters(isys)
        @test length(inputs) == 1                                   # the cell's volume
        for (i, V) in enumerate(vol)
            ip = CLAIMS_M.InitializationProblem(
                isys, 0.0, Dict(only(inputs) => V); guesses = Dict(
                    rt =>
                        1.0
                )
            )
            s = PottsDynamics.SciMLBase.solve(ip, PottsDynamics.SimpleNonlinearSolve.SimpleNewtonRaphson())
            @test PottsDynamics.SciMLBase.successful_retcode(s)
            @test isapprox(s[rt], got[i]; rtol = 1.0e-9)
        end
        # N: a plain System lists no initialization equations, so the detector can fail
        @test isempty(CLAIMS_M.initialization_equations(CLAIMS_DC))
        @test clear(
            () -> PottsDynamics.initialization_system(All(; name = :all), :cell),
            "mtkcompile"
        )
    end
end

@testitem "modelingtoolkit claims C8: fields are PottsDynamics' own step, not MTK systems" setup = [
    ModelingToolkitClaimsSetup,
] tags = [
    :pottsmodels, :acceptance,
] begin
    # --------------------------------------------------------------------------------------
    # C8. Fields are not compiled by MTK
    @testset "modelingtoolkit claims C8: fields are PottsDynamics' own step, not MTK systems" begin
        sys = All(; name = :all)
        # the field PDE is an equation of the model's PDESystem (`PottsDynamics.fields`), not of the
        # System MTK's `equations` reads (a System has one independent variable) ...
        field_eqs = CLAIMS_M.equations(PottsDynamics.fields(sys))
        @test any(e -> claims_symbolic(e.lhs) && claims_rate_of(e, :c), field_eqs)
        @test any(e -> claims_applies(e, PottsDynamics.LatticePDE.laplacian), field_eqs)
        @test !any(e -> claims_rate_of(e, :c), CLAIMS_M.equations(sys))
        @test !any(e -> :c in claims_tree(e).names, CLAIMS_M.equations(sys))
        # controls: the detectors see the cell ODE `D(x) ~ …` the System does hold, and
        # do not take it for the field
        @test any(e -> claims_rate_of(e, :x), CLAIMS_M.equations(sys))
        @test !any(e -> claims_rate_of(e, :x), field_eqs)
        cs = mtkcompile(sys)
        # ... but no MTK system PottsDynamics builds holds the field variable
        for scope in (:cell, :model)
            o = PottsDynamics.ode_system(cs, scope)
            @test !(:c in claims_names(CLAIMS_M.unknowns(o)))
            @test !(:c in claims_names(CLAIMS_M.parameters(o)))
            @test !any(
                e -> claims_applies(e, PottsDynamics.LatticePDE.laplacian) ||
                    :c in claims_tree(e).names,
                CLAIMS_M.equations(o)
            )
        end
        @test !(
            :c in
                claims_names(CLAIMS_M.unknowns(PottsDynamics.initialization_system(cs, :cell)))
        )
        @test clear(() -> PottsDynamics.ode_system(cs, :field), "field")
        @test clear(() -> PottsDynamics.ode_system(cs, :site))
        # Merks: field PDEs only, so no ODE system in either scope
        for build in (
                () -> MerksVasculogenesis(; name = :merks, lattice = (8, 8)),
                () -> Merks2006(; name = :m6, lattice = (16, 16)),
            )
            s = build()
            @test any(
                e -> claims_applies(e, PottsDynamics.LatticePDE.laplacian),
                CLAIMS_M.equations(PottsDynamics.fields(s))
            )
            c = mtkcompile(s)
            @test PottsDynamics.ode_system(c, :cell) === nothing &&
                PottsDynamics.ode_system(c, :model) === nothing
        end
    end
end

@testitem "modelingtoolkit claims C9: the sweep is PottsDynamics.jl's; ODEProblem and JumpProblem \
    refuse" setup = [ModelingToolkitClaimsSetup] tags = [
    :pottsmodels, :acceptance,
] begin
    # --------------------------------------------------------------------------------------
    # C9. The lattice sweep is compiled by PottsDynamics.jl, not simulated by MTK
    @testset "modelingtoolkit claims C9: the sweep is PottsDynamics.jl's; ODEProblem and \
        JumpProblem refuse" begin
        @test which(CLAIMS_M.mtkcompile, Tuple{PottsSystem}).module === PottsDynamics
        @testset "$label" for (label, build) in ALL
            sys = build()
            c = mtkcompile(sys)
            @test c isa CompiledPottsSystem && !(c isa CLAIMS_M.System)
            for s in (sys, c)
                @test clear(() -> CLAIMS_M.ODEProblem(s, [], (0.0, 1.0)), "PottsProblem")
                @test clear(() -> CLAIMS_M.JumpProblem(s, [], (0.0, 1.0)), "PottsProblem")
            end
        end
        # N: the refusal detector passes on a real MTK problem (it can fail)
        @test !clear(
            () -> CLAIMS_M.ODEProblem(
                CLAIMS_M.mtkcompile(CLAIMS_DC), [], (
                    0.0, 1.0,
                )
            ), "PottsProblem"
        )
    end
end
