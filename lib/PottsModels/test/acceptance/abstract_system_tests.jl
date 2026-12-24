# `PottsSystem <: ModelingToolkitBase.AbstractSystem`.
# Decision: D-137 (implements D-075 §0.1); rewritten for the container
# of D-256; amended under D-260).
#
# A `PottsSystem` is an MTK `AbstractSystem` that wraps a complete, flattened
# ModelingToolkitBase `System` (`PottsDynamics.inner(sys)`), a field `PDESystem` or `nothing`
# (`PottsDynamics.fields(sys)`) and the Potts payload. MTK's accessors, the metadata and `sys.x` are
# the inner System's; a model is complete (`complete` returns it); MTK's `extend` merges two
# Potts models, MTK's `compose` adds components and `rename` renames; `toggle_namespacing`
# is refused.
#
# The contract checked here:
#  S. Subtype and fields. `PottsSystem <: AbstractSystem`; its fields are exactly `name`,
#     `inner`, `fields`, `part`; the inner System is complete and flat and carries the model
#     name. The keyword constructor takes `checks` (default true): `checks = false` skips
#     the construction checks (a reserved kind name `a` is accepted), `checks = true` runs
#     them; both rebuild a model with the same fingerprint, and so does `PottsDynamics.wrap_system`.
#     MTK's `T(fields...; checks)` rebuild renames the model (MTK's `@set sys.name`).
#  A. Accessors (ModelingToolkitBase's generic functions), checked against PottsDynamics' own lists:
#     `equations` (the `@equations` as written, plus each component's equations flattened,
#     `dc₊y`), `unknowns` (`PottsDynamics.declared_variables(sys)` in declaration order, plus each
#     component's unknowns, a discrete component's nodes among them; never the lattice
#     ownership, kinds or built-in cell properties; the compiled model's PottsSystem lists
#     the same names once), `parameters` (`PottsDynamics.declared_parameters(sys)`, plus each
#     component's), `observed` (one `name ~ expr` per `@observed` quantity; `observe(prob,
#     lhs) == observe(prob, rhs)`), `nameof`. The sweep payload is the inner System's
#     metadata; MTK's metadata functions on the container read and set it. The `PottsSystem`
#     docstring names the accessors and `PottsDynamics.inner`.
#  N. `sys.x` is MTK's `getproperty` on the complete inner System: the declared symbol
#     itself for parameters, variables of each scope, `@observed` names and names merged by
#     `@extend` (one and two levels); `sys.dc.y` is the flattened component quantity `dc₊y`;
#     an undeclared name is an `ArgumentError`. MTK's namespaced view
#     (`toggle_namespacing(PottsDynamics.inner(sys), true).λ`, `pr₊λ`) and the plain symbol both key
#     the operating point of `PottsProblem`.
#  C. MTK's `extend` merges two models; `show` is PottsDynamics' (text/plain starts with
#     "PottsSystem <name>", names the kinds and the inner System; the two-argument form does
#     not throw); MTK's `complete` returns the model, `toggle_namespacing` is an
#     `ArgumentError`, and `iscomplete(sys)` is true, as for the inner System.
#     `PottsDynamics.lattice(sys)` (public, not exported; D-137 rule 6) returns the lattice.
#  E. MTK's `compose` adds an MTK System to a PottsSystem; a Potts model with CPM statements
#     as a component, or a PottsSystem inside a plain System, is an `ArgumentError` (no
#     recursion, no build); `ODEProblem`/`JumpProblem` (plain and `{iip}`) on a PottsSystem
#     or a compiled one are `ArgumentError`s naming `PottsProblem`; MTK's `extend` between a
#     PottsSystem and a plain `System` is an `ArgumentError` naming `extend` and
#     `@components` either way (D-039).
#  Q. Aqua ambiguities and piracy on PottsDynamics are clean.
#  G. A source scan: no property read `<x>sys.<field>`, `base.<field>`, `$bname.<field>`
#     (and per file `b.`, `m.`, `s.`, see RECEIVERS) of a PottsSystem or PottsPart field
#     name in src/ or ext/ outside comments.
#  P. Generated code is byte-identical and fingerprints are unchanged for every PottsModels
#     model (Float64 and Float32) and a representative fixture set (recorded on 33f681df and
#     unchanged by the container rewrite).

@testsetup module AbstractSystemSetup
include(joinpath(@__DIR__, "..", "shared", "common.jl"))
include(joinpath(@__DIR__, "..", "fixtures.jl"))
using PottsDynamics: CorePotts
using Aqua: Aqua
const SYSTEM_M = PottsDynamics.ModelingToolkitBase
const SII = PottsDynamics.SymbolicIndexingInterface
system_name(x) = SII.getname(x)
system_names(xs) = Symbol[system_name(x) for x in xs]
named(xs, n) = only(filter(x -> PottsDynamics.info(x).name === n, collect(xs)))
# ---------------------------------------------------------------------------------------
# Fixtures
system_two(dims, a, b) = (s = zeros(Int32, dims); s[a...] .= 1; s[b...] .= 2; s)
const OP12 = [
    ownership => system_two((12, 12), (2:4, 2:4), (7:9, 7:9)), kind => [:host, :host],
]
# cell and model variables, a kind table, an ODE, an after-MCS update and an observed sum
@potts_model Cell begin
    @kinds medium host
    @parameters begin
        λ = 2.0
        T = 1.0
        J[kind, kind] = [0.0 4.0; 4.0 2.0]
    end
    @variables begin
        x(cell) = 1.5
        g(model) = 0.0
    end
    @lattice Lattice((12, 12); neighborhood = Moore(1))
    @energy begin
        cells(host) => λ * (volume - 9.0)^2
        contacts => J[kind, neighbor_kind]
    end
    @equations D(x) ~ -0.1 * x
    @after_mcs g ~ g + 1.0
    @observed total ~ sum(x for n in cells)
    @sweep Metropolis(; temperature = T)
end
# an extension that adds a parameter and an energy (for `extend` and its metadata)
@potts_model Extra begin
    @kinds medium host
    @parameters μ = 0.5
    @lattice Lattice((12, 12); neighborhood = Moore(1))
    @energy cells(host) => μ * volume
    @sweep Metropolis(; temperature = 1.0)
end
# continuous MTK components, per cell and per model (`@potts_model` reads the Ref at
# construction)
const DECAY = Ref{Any}(nothing)
const CLOCK = Ref{Any}(nothing)
function system_decay()
    t = PottsDynamics.t
    SYSTEM_M.@variables y(t) = 1.0
    SYSTEM_M.@parameters k = 0.1
    return SYSTEM_M.System([PottsDynamics.D(y) ~ -k * y], t; name = :decay)
end
function system_clock()
    t = PottsDynamics.t
    SYSTEM_M.@variables m(t) = 0.0
    SYSTEM_M.@parameters τ = 20.0
    return SYSTEM_M.System([PottsDynamics.D(m) ~ 1.0 / τ], t; name = :clock)
end
DECAY[] = system_decay()
CLOCK[] = system_clock()
@potts_model Comp begin
    @kinds medium host
    @parameters λ = 2.0
    @variables x(cell) = 1.5
    @components cells(host) dc = DECAY[]
    @components model clk = CLOCK[]
    @lattice Lattice((12, 12))
    @energy cells => λ * (volume - 9.0)^2
    @equations D(x) ~ -0.1 * x
    @sweep Metropolis(; temperature = 1.0)
end
# a discrete (clocked) component, coupled to a cell variable
const NET = Ref{Any}(nothing)
function network()
    t = PottsDynamics.t
    k = SYSTEM_M.ShiftIndex(t, 0)
    SYSTEM_M.@variables A(t)::Bool = false B(t)::Bool = false C(t)::Bool = false
    SYSTEM_M.@parameters wnt::Bool = false
    return SYSTEM_M.System(
        [
            A(k) ~ wnt | (B(k - 1) & !C(k - 1)), B(k) ~ A(k - 1), C(k) ~
                !(A(k - 1) | B(k - 1)),
        ], t;
        name = :grn
    )
end
NET[] = network()
@potts_model Net begin
    @kinds medium host
    @variables input(cell) = 0.0
    @components cells(host) grn = NET[]
    @equations grn.wnt ~ input > 0.5
    @lattice Lattice((12, 12))
    @energy cells => (volume - 9.0)^2
    @sweep Metropolis(; temperature = 1.0e-6)
end
# a relationship with an edge variable, extended once and twice (`@extend` merges names)
@potts_model Spring begin
    @kinds medium host
    @parameters begin
        T = 10.0
        k = 2.0
    end
    @variables rest(link) = 12.0
    @relationship bond(cell, cell) capacity = 1
    @lattice Lattice((30, 20); neighborhood = Moore(1))
    @energy begin
        cells(host) => (volume - 9.0)^2
        contacts => 16.0
        links(bond) => k * (distance - rest)^2
    end
    @link bond when = new_contact(a, b)
    @sweep Metropolis(; temperature = T)
end
@potts_model SpringExt begin
    @extend base = Spring()
    @variables len(tether) = 18.0
    @relationship tether(cell, cell) capacity = 1
    @energy links(tether) => 1.5 * (distance - len)^2
end
@potts_model SpringExt2 begin
    @extend host = base = SpringExt()
    @parameters χ = 0.25
    @energy cells(host) => χ * surface
end
const OP_SPRING = [
    ownership => system_two((30, 20), (3:5, 3:5), (12:14, 3:5)), kind => [:host, :host],
]
# a field with a drive, a frozen kind, per-kind temperature; the field `c` is a plain MTK
# PDESystem whose input `dark` (0/1) is bound at `@fields`
function field_pde()
    t, L = PottsDynamics.t, PottsDynamics.LatticePDE
    PottsDynamics.ModelingToolkitBase.@parameters x y
    PottsDynamics.ModelingToolkitBase.@variables c(..) dark(..)::Bool [input = true]
    C = c(t, x, y)
    return PottsDynamics.ModelingToolkitBase.PDESystem(
        [PottsDynamics.D(C) ~ 0.1 * L.laplacian(C) + 0.02 * dark(t, x, y) - 0.01 * C],
        [c(0, x, y) ~ 0.0], L.lattice_domain(t, (x, y), (16, 16)), [t, x, y],
        [C, dark(t, x, y)], Any[]; name = :system_field
    )
end
@potts_model Field begin
    @kinds medium wall[frozen] dark light
    @parameters begin
        Tk[kind] = [0.0, 0.0, 5.0, 20.0]
        J[kind, kind] = [0 30 16 16; 30 0 30 30; 16 30 2 11; 16 30 11 14]
        χ = 3.0
    end
    @lattice Lattice((16, 16); neighborhood = Moore(1))
    @fields c = field_pde() (:dark => kind == dark)
    @energy begin
        Volume(dark, light; target = 9.0, strength = 1.0)
        Adhesion(J)
    end
    @drive Chemotaxis(c; strength = χ, kinds = (dark,))
    @sweep Metropolis(; temperature = Tk[kind], combine = min)
end
const OP_FIELD = [
    ownership =>
        (s = zeros(Int32, 16, 16); s[:, 1] .= 1; s[4:6, 4:6] .= 2; s[10:12, 10:12] .= 3; s),
    kind => [:wall, :dark, :light],
]
const EULER = (; field_solver = ExplicitEuler(substeps = 2, lower_bound = 0.0))
# divisions, an on-copy write, a site variable, model folds and a constraint
@potts_model Life begin
    @kinds medium A B
    @parameters begin
        T = 5.0
        J[kind, kind] = [0 10 10; 10 2 6; 10 6 2]
    end
    @variables begin
        m(cell) = 8.0
        q(cell) = 5.0
        act(site) = 0.0
        total(model) = 0.0
    end
    @lattice Lattice((24, 24); neighborhood = Moore(1))
    @energy begin
        cells(A, B) => (volume - 9.0)^2
        contacts => J[kind, neighbor_kind]
    end
    @on_copy act[target] ~ 1.0
    @after_mcs total ~ sum(act[s] for s in sites)
    @divide cells(A) when = mcs == 0, m => Halve()
    @divide cells(B) when = mcs == 1000, q => 0.0
    @constraint no_extinction
    @observed big ~ volume > 9
    @sweep Metropolis(; temperature = T)
end
const OP_LIFE = [
    ownership => system_two((24, 24), (3:6, 3:6), (12:15, 12:15)), kind => [:A, :B],
]
# two cell ODEs under RK4 (the fingerprint_compare tool's pair)
@potts_model SystemPair begin
    @kinds medium host
    @parameters k = 0.3
    @variables begin
        y(cell) = 1.0
        s(cell) = 2.0
    end
    @lattice Lattice((12, 12))
    @energy cells => (volume - 9.0)^2
    @equations begin
        D(y) ~ -k * y
        D(s) ~ -0.5 * s
    end
    @sweep Metropolis(; temperature = 1.0)
end
# (label, system builder, operating point, problem keywords, generated_code keywords)
const SYSTEM_GG = graner_glazier_state()
const CASES = [
    (
        "GranerGlazier", () -> GranerGlazier(; name = :gg),
        [ownership => SYSTEM_GG[1], kind => SYSTEM_GG[2]], (;),
    ),
    (
        "WortelAct", () -> WortelAct(; name = :act, lattice = (8, 8)),
        [ownership => system_two((8, 8), (2:3, 2:3), (6:7, 6:7)), kind => [:cell, :cell]],
        (;),
    ),
    (
        "WortelAct connected",
        () -> WortelAct(; name = :act, lattice = (8, 8), connected = true),
        [ownership => system_two((8, 8), (2:3, 2:3), (6:7, 6:7)), kind => [:cell, :cell]],
        (;),
    ),
    (
        "MerksVasculogenesis", () -> MerksVasculogenesis(; name = :merks, lattice = (8, 8)),
        [
            ownership => (s = zeros(Int32, 8, 8); s[3:5, 3:5] .= 1; s), kind =>
                [:endothelial],
        ], EULER,
    ),
    (
        "MerksVasculogenesis contact-inhibited", () -> MerksVasculogenesis(;
            name = :merks, lattice = (8, 8), contact_inhibited = true
        ),
        [
            ownership => (s = zeros(Int32, 8, 8); s[3:5, 3:5] .= 1; s), kind =>
                [:endothelial],
        ], EULER,
    ),
    (
        "SingleDivisionFixture", () -> SingleDivisionFixture(; name = :fixture),
        [
            ownership => (s = zeros(Int32, 12, 8); s[5:8, 4:5] .= 1; s), kind =>
                [:epithelial],
        ], (;),
    ),
    (
        "OpenVTGrowingMonolayer", () -> OpenVTGrowingMonolayer(;
            name = :openvt, lattice = (
                24, 24,
            )
        ),
        openvt_monolayer_state(; lattice = (24, 24)), (; capacity = 64),
    ),
    (
        "AkeebInvasion", () -> AkeebInvasion(; name = :akeeb, lattice = (60, 40)),
        akeeb_state(; lattice = (60, 40)),
        (; capacity = 256),
    ),
    ("fixture cell", () -> Cell(; name = :pr), OP12, (;)),
    ("fixture components", () -> Comp(; name = :pr), OP12, (;)),
    ("fixture discrete component", () -> Net(; name = :net), OP12, (;)),
    ("fixture spring", () -> Spring(; name = :sp), OP_SPRING, (;)),
    ("fixture spring @extend", () -> SpringExt(; name = :ext), OP_SPRING, (;)),
    ("fixture spring @extend²", () -> SpringExt2(; name = :ext2), OP_SPRING, (;)),
    ("fixture field", () -> Field(; name = :fld), OP_FIELD, EULER),
    ("fixture lifecycle", () -> Life(; name = :life), OP_LIFE, (;)),
    (
        "fixture ODE pair RK4", () -> SystemPair(; name = :pair),
        OP12, (; ode_solver = PottsDynamics.RK4()),
    ),
]
problem(sys, op, kw; T = Float64) = PottsProblem(sys, op, (0, 1); T, kw...)
system_fp(sys, op, kw; T = Float64) = problem(sys, op, kw; T).f.fingerprint
# `f()` throws an ArgumentError whose message contains every word
function clear(f, words...)
    err = try
        f()
        nothing
    catch e
        e
    end
    err isa ArgumentError || (
        @info "abstract system: expected an ArgumentError, \
            got $(err === nothing ? "no error" : typeof(err))";
        return false
    )
    return true
end
# `compose(a, b)` gives a clear error. Called only when the method it reaches is not MTK's
# varargs `compose(syss...)`: on a type without its own method that one recurses without end
# (`compose(x, [y])` → `compose(x, [[y]])` → …), as on 33f681df.
function compose_clear(a, b)
    args = if b isa AbstractArray
        Tuple{typeof(a), typeof(b)}
    else
        Tuple{typeof(a), Vector{typeof(b)}}
    end
    m = which(SYSTEM_M.compose, args)
    if m.isva
        @info "abstract system: compose$(args) reaches MTK's varargs compose (unbounded \
            recursion); not called"
        return false
    end
    return clear(() -> SYSTEM_M.compose(a, b), "compose", "@components")
end
struct Key end
struct OtherKey end
# ---------------------------------------------------------------------------------------
# G. No PottsSystem field read by property in src/ or ext/
const FIELDS = (
    "name", "inner", "part", "kinds", "frozen_kinds",
    "kind_classes", "lattice", "parameters", "variables",
    "relations", "energies", "drives", "constraints", "updates",
    "equations", "divisions", "relationships",
    "link_rules", "observed", "components", "discrete", "sweep",
    "structural", "sources", "eqs", "unknowns",
    "ps", "systems", "metadata", "namespacing", "complete",
    "iv", "var_to_name", "description", "bcs", "bindings",
)
# short receivers that hold a PottsSystem on 33f681df, per file (a base in the code
# `@potts_model` generates, the rebuilt model in `_bind_components`, …)
const RECEIVERS = Dict(
    "src/macro.jl" => ["b"], "src/vocabulary.jl" => ["b"], "src/components.jl" => ["m"],
    "src/observed.jl" => ["m"], "src/codegen.jl" => ["s"], "src/compose.jl" => ["s"]
)
function property_reads()
    root = joinpath(pkgdir(PottsDynamics))
    hits = String[]
    for dir in ("src", "ext"), f in sort(readdir(joinpath(root, dir)))
        endswith(f, ".jl") || continue
        extra = join(("\\b" * r for r in get(RECEIVERS, "$dir/$f", String[])), "|")
        rx = Regex(
            "(\\b[A-Za-z_]*sys|\\bbase|\\\$bname" * (isempty(extra) ? "" : "|" * extra) *
                ")\\.(" *
                join(FIELDS, "|") * ")\\b"
        )
        indoc = false
        for (i, line) in enumerate(eachline(joinpath(root, dir, f)))
            s = strip(line)
            if count("\"\"\"", line) == 1
                indoc = !indoc
                continue
            end
            (indoc || startswith(s, "#")) && continue
            code = replace(line, r"\s#\s.*$" => "")          # a trailing comment
            for m in eachmatch(rx, code)
                push!(hits, "$dir/$f:$i: $(m.match)")
            end
        end
    end
    return hits
end
include(joinpath(@__DIR__, "..", "shared", "export_visible.jl"))
end

@testitem "abstract system S: PottsSystem <: AbstractSystem wraps a complete inner \
    System" setup = [AbstractSystemSetup] tags = [
    :pottsmodels, :acceptance,
] begin
    # --------------------------------------------------------------------------------------
    # S. Subtype, the four fields, the constructors
    @testset "abstract system S: PottsSystem <: AbstractSystem wraps a complete inner \
        System" begin
        @test PottsSystem <: SYSTEM_M.AbstractSystem
        @test GranerGlazier(; name = :gg) isa SYSTEM_M.AbstractSystem
        @test fieldnames(PottsSystem) == (:name, :inner, :fields, :part)
        sys = Cell(; name = :pr)
        inner = PottsDynamics.inner(sys)
        @test inner isa SYSTEM_M.System && SYSTEM_M.iscomplete(inner) &&
            isempty(SYSTEM_M.get_systems(inner))
        @test nameof(inner) === :pr && PottsDynamics.fields(sys) === nothing
        # the keyword constructor, with and without the construction checks (a reserved kind
        # `a`)
        part = getfield(sys, :part)
        kw = (f => getfield(part, f) for f in fieldnames(PottsDynamics.PottsPart))
        s2 = PottsSystem(; name = :pr, kw...)
        @test s2 isa PottsSystem && nameof(s2) === :pr &&
            system_fp(s2, OP12, (;)) == system_fp(sys, OP12, (;))
        bad = (;
            (f => getfield(part, f) for f in fieldnames(PottsDynamics.PottsPart))...,
            kinds = [:medium, :a],
        )
        @test PottsSystem(; name = :pr, bad..., checks = false) isa PottsSystem
        @test_throws ArgumentError PottsSystem(; name = :pr, bad..., checks = true)
        @test_throws ArgumentError PottsSystem(; name = :pr, bad...)
        # `PottsDynamics.wrap_system` with the same parts gives the same model
        w = PottsDynamics.wrap_system(:pr, inner, nothing, part)
        @test system_fp(w, OP12, (;)) == system_fp(sys, OP12, (;))
        @test_throws ArgumentError PottsDynamics.wrap_system(:other, inner, nothing, part)
        # MTK rebuilds a system as `T(fields...; checks)` (`@set sys.name = …`): the same
        # model, renamed when the name differs
        fs = [getfield(sys, f) for f in fieldnames(PottsSystem)]
        @test system_fp(PottsSystem(fs...; checks = false), OP12, (;)) ==
            system_fp(sys, OP12, (;))
        @test nameof(PottsSystem(:other, fs[2:end]...; checks = false)) === :other
    end
end

@testitem "abstract system A: equations, unknowns, parameters, observed" setup = [
    AbstractSystemSetup,
] tags = [
    :pottsmodels, :acceptance,
] begin
    # --------------------------------------------------------------------------------------
    # A. Accessors: MTK's, answered by the inner System
    @testset "abstract system A: equations, unknowns, parameters, observed" begin
        E, U, P, O = SYSTEM_M.equations, SYSTEM_M.unknowns, SYSTEM_M.parameters,
            SYSTEM_M.observed
        # a model without ODEs, components or observed quantities
        gg = GranerGlazier(; name = :gg)
        @test E(gg) isa AbstractVector{SYSTEM_M.Equation} && isempty(E(gg))
        @test isempty(U(gg))
        @test Set(system_names(P(gg))) == Set([:λ, :V₀, :T, :J]) && length(P(gg)) == 4
        @test O(gg) isa AbstractVector{SYSTEM_M.Equation} && isempty(O(gg))
        # the declared ones, in every scope
        sys = Cell(; name = :pr)
        x = named(PottsDynamics.declared_variables(sys), :x)
        @test length(E(sys)) == 1 && isequal(only(E(sys)), PottsDynamics.D(x) ~ -0.1 * x)
        @test system_names(U(sys)) == [:x, :g]
        @test all(isequal.(U(sys), PottsDynamics.declared_variables(sys)))
        @test Set(system_names(P(sys))) == Set([:λ, :T, :J]) && length(P(sys)) == 3
        @test all(isequal.(P(sys), PottsDynamics.declared_parameters(sys)))
        obs = O(sys)
        @test obs isa AbstractVector{SYSTEM_M.Equation} && length(obs) == 1 &&
            system_name(only(obs).lhs) === :total
        prob = problem(sys, OP12, (;))
        # x = 1.5 on two cells
        @test observe(prob, only(obs).lhs) == observe(prob, only(obs).rhs) == 3.0
        # site and edge variables are unknowns too; the lattice, built-ins and fields are
        # not (a field and its equation are in the model's PDESystem, `PottsDynamics.fields`)
        @test Set(system_names(U(Life(; name = :life)))) == Set([:m, :q, :act, :total])
        @test isempty(U(Field(; name = :fld))) && isempty(E(Field(; name = :fld)))
        @test length(SYSTEM_M.equations(PottsDynamics.fields(Field(; name = :fld)))) == 1
        @test system_names(U(Spring(; name = :sp))) == [:rest]
        @test Set(system_names(U(SpringExt2(; name = :ext2)))) == Set([:rest, :len])
        @test Set(system_names(P(SpringExt2(; name = :ext2)))) == Set([:T, :k, :χ])
        @test !any(
            n -> n in (:volume, :surface, :kind, :ownership), system_names(
                U(
                    Life(;
                        name = :life
                    )
                )
            )
        )
        @test [system_name(eq.lhs) for eq in O(Life(; name = :life))] == [:big]
    end
end

@testitem "abstract system A: accessors include components namespaced, never twice" setup =
    [AbstractSystemSetup] tags = [
    :pottsmodels, :acceptance,
] begin
    @testset "abstract system A: accessors include components namespaced, never twice" begin
        E, U, P = SYSTEM_M.equations, SYSTEM_M.unknowns, SYSTEM_M.parameters
        sys = Comp(; name = :pr)
        @test Set(system_names(U(sys))) == Set([:x, :dc₊y, :clk₊m]) && length(U(sys)) == 3
        @test Set(system_names(P(sys))) == Set([:λ, :dc₊k, :clk₊τ]) && length(P(sys)) == 3
        @test length(E(sys)) == 3
        @test count(eq -> occursin("dc₊y", string(eq.lhs)), E(sys)) == 1
        @test count(eq -> occursin("clk₊m", string(eq.lhs)), E(sys)) == 1
        # the compiled model's PottsSystem has the components bound: the same names, once
        cs = getfield(mtkcompile(sys), :sys)
        @test Set(system_names(U(cs))) == Set(system_names(U(sys))) &&
            length(U(cs)) == length(U(sys))
        @test Set(system_names(U(cs))) ==
            Set(PottsDynamics.info(v).name for v in PottsDynamics.declared_variables(cs))
        # a discrete component's nodes and parameter
        net = Net(; name = :net)
        @test issubset([:input, :grn₊A, :grn₊B, :grn₊C], system_names(U(net)))
        @test :grn₊wnt in system_names(P(net))
        # the published models have no components: the accessors are PottsDynamics' own lists (the
        # fields are in `PottsDynamics.fields`)
        for (label, build, _, _) in CASES[1:8]
            m = build()
            @test Set(system_names(U(m))) == Set(
                PottsDynamics.info(v).name
                    for v in PottsDynamics.declared_variables(m) if PottsDynamics.info(v).role !== :field
            )
            @test Set(system_names(P(m))) ==
                Set(PottsDynamics.info(v).name for v in PottsDynamics.declared_parameters(m))
        end
    end
end

@testitem "abstract system A: nameof; the metadata is the inner System's" setup = [
    AbstractSystemSetup,
] tags = [
    :pottsmodels, :acceptance,
] begin
    @testset "abstract system A: nameof; the metadata is the inner System's" begin
        sys = Cell(; name = :pr)
        @test nameof(sys) === :pr
        @test SYSTEM_M.getmetadata(PottsDynamics.inner(sys), PottsDynamics.PottsSweepSpec, nothing) isa
            PottsDynamics.PottsSweepSpec
        @test SYSTEM_M.getmetadata(PottsDynamics.inner(sys), Key, :none) === :none
        # MTK's metadata functions on the container read and set the inner System's
        @test SYSTEM_M.getmetadata(sys, Key, :none) === :none
        @test SYSTEM_M.getmetadata(sys, PottsDynamics.PottsSweepSpec, nothing) isa
            PottsDynamics.PottsSweepSpec
        @test SYSTEM_M.getmetadata(SYSTEM_M.setmetadata(sys, Key, 42), Key, :none) == 42
        # documented
        doc = string(Base.Docs.doc(PottsSystem))
        for w in (
                "equations", "unknowns", "parameters", "observed", "nameof",
                "PottsDynamics.inner",
            )
            @test occursin(w, doc)
        end
    end
end

@testitem "abstract system N: sys.x is the declared symbol" setup = [
    AbstractSystemSetup,
] tags = [
    :pottsmodels, :acceptance,
] begin
    # --------------------------------------------------------------------------------------
    # N. `sys.x`: MTK's getproperty on the complete inner System
    @testset "abstract system N: sys.x is the declared symbol" begin
        sys = Cell(; name = :pr)
        for n in (:λ, :J, :x, :g, :total)
            @test system_name(getproperty(sys, n)) === n
        end
        @test isequal(sys.λ, named(PottsDynamics.declared_parameters(sys), :λ)) &&
            isequal(sys.x, named(PottsDynamics.declared_variables(sys), :x))
        @test system_name(GranerGlazier(; name = :gg).V₀) === :V₀
        @test system_name(Life(; name = :life).act) === :act
        @test system_name(Field(; name = :fld).c) === :c
        @test system_name(Spring(; name = :sp).rest) === :rest
        # names merged by @extend, one and two levels
        ext = SpringExt(; name = :ext)
        @test system_name(ext.k) === :k && system_name(ext.rest) === :rest &&
            system_name(ext.len) === :len
        ext2 = SpringExt2(; name = :ext2)
        @test system_name(ext2.k) === :k && system_name(ext2.len) === :len &&
            system_name(ext2.χ) === :χ
        # component members, through the component: the flattened quantity
        comp = Comp(; name = :pr)
        @test system_name(comp.dc.y) === :dc₊y && system_name(comp.dc.k) === :dc₊k &&
            system_name(comp.clk.m) === :clk₊m
        @test any(isequal(PottsDynamics.Symbolics.unwrap(comp.dc.y)), SYSTEM_M.unknowns(comp))
        # an undeclared name
        @test_throws ArgumentError sys.nosuch
        @test_throws ArgumentError comp.dc.nosuch
        # MTK's namespaced view of the inner System
        @test system_name(SYSTEM_M.toggle_namespacing(PottsDynamics.inner(sys), true).λ) === :pr₊λ
        # the symbols key the operating point, and so do the namespaced ones
        prob = PottsProblem(sys, [OP12..., sys.λ => 3.0, sys.x => 2.5], (0, 1))
        @test prob.p.λ == 3.0 && all(==(2.5), prob.u0.cell.x[1:2])
        ns = SYSTEM_M.toggle_namespacing(PottsDynamics.inner(sys), true)
        @test PottsProblem(sys, [OP12..., ns.λ => 4.0], (0, 1)).p.λ == 4.0
    end
end

@testitem "abstract system C: extend and show; MTK's complete and toggle_namespacing on a \
    PottsSystem" setup = [AbstractSystemSetup] tags = [
    :pottsmodels, :acceptance,
] begin
    # --------------------------------------------------------------------------------------
    # C. extend, show, lattice; MTK's complete returns the model, toggle_namespacing is
    #    refused
    @testset "abstract system C: extend and show; MTK's complete and toggle_namespacing \
        on a PottsSystem" begin
        sys = Cell(; name = :pr)
        @test parentmodule(which(show, Tuple{IO, MIME"text/plain", PottsSystem})) === PottsDynamics
        # extend between Potts systems: a PottsSystem with the union of the declarations
        ext = extend(Extra(; name = :extra), sys)
        @test ext isa PottsSystem && nameof(ext) === :extra
        @test Set(system_names(SYSTEM_M.parameters(ext))) == Set([:λ, :T, :J, :μ])
        @test system_fp(ext, OP12, (;)) != system_fp(sys, OP12, (;))
        # MTK's `complete` returns the model, which is complete as its inner System is;
        # MTK's `extend` is the merge above; `toggle_namespacing` is refused
        @test SYSTEM_M.complete(sys) === sys
        @test SYSTEM_M.extend === extend
        @test_throws ArgumentError SYSTEM_M.toggle_namespacing(sys, false)
        @test SYSTEM_M.iscomplete(sys) && SYSTEM_M.iscomplete(PottsDynamics.inner(sys))
        # show
        txt = sprint(show, MIME"text/plain"(), sys)
        @test startswith(txt, "PottsSystem pr")
        @test occursin("kinds: medium, host", txt) && occursin("inner: System pr", txt)
        two = sprint(show, sys)
        @test occursin("pr", two) && length(two) < 10_000
        @test startswith(
            sprint(
                show, MIME"text/plain"(), GranerGlazier(; name = :gg); context = :limit =>
                    true
            ),
            "PottsSystem gg"
        )
    end
end

@testitem "abstract system C: PottsDynamics.lattice, the public lattice accessor" setup = [
    AbstractSystemSetup,
] tags = [
    :pottsmodels, :acceptance,
] begin
    @testset "abstract system C: PottsDynamics.lattice, the public lattice accessor" begin
        @test Base.ispublic(PottsDynamics, :lattice) && !Base.isexported(PottsDynamics, :lattice)
        for (label, build, _, _) in CASES[[1, 4, 9, 12]]
            s = build()
            @test PottsDynamics.lattice(s) === getfield(getfield(s, :part), :lattice)
        end
        @test PottsDynamics.lattice(GranerGlazier(; name = :gg)).dims == (72, 72)
        @test PottsDynamics.lattice(MerksVasculogenesis(; name = :m, lattice = (8, 8))).dims ==
            (8, 8)
    end
end

@testitem "abstract system E: compose, ODEProblem, JumpProblem, extend with a \
    System" setup = [AbstractSystemSetup] tags = [
    :pottsmodels, :acceptance,
] begin
    # --------------------------------------------------------------------------------------
    # E. Loud paths and refusals
    @testset "abstract system E: compose, ODEProblem, JumpProblem, extend with a \
        System" begin
        sys = Cell(; name = :pr)
        other = Extra(; name = :extra)
        mtk = system_decay()
        # MTK's compose adds an MTK System to a PottsSystem; a Potts model with CPM
        # statements as a component, or a PottsSystem inside a plain System, is refused
        # (never recurses, never builds)
        @test SYSTEM_M.compose(sys, [mtk]) isa PottsSystem
        for f in (
                () -> SYSTEM_M.compose(sys, [other]), () -> SYSTEM_M.compose(sys, other),
                () -> SYSTEM_M.compose(mtk, [sys]), () -> SYSTEM_M.compose(mtk, sys),
            )
            # a StackOverflowError (recursion) fails this
            @test_throws ArgumentError f()
        end
        for s in (sys, mtkcompile(sys))
            @test clear(() -> SYSTEM_M.ODEProblem(s, [], (0.0, 1.0)), "PottsProblem")
            @test clear(() -> SYSTEM_M.ODEProblem(s, OP12, (0.0, 1.0)), "PottsProblem")
            @test clear(() -> SYSTEM_M.JumpProblem(s, [], (0.0, 1.0)), "PottsProblem")
        end
        # the curly forms too (SciMLBase's `{iip}` constructors accept any `f`)
        @test clear(() -> SYSTEM_M.ODEProblem{true}(sys, [], (0.0, 1.0)), "PottsProblem")
        @test clear(
            () -> PottsDynamics.SciMLBase.NonlinearProblem{true}(sys, [], (0.0, 1.0)),
            "PottsProblem"
        )
        @test clear(() -> SYSTEM_M.extend(sys, mtk), "extend", "@components")
        @test clear(() -> SYSTEM_M.extend(mtk, sys), "extend", "@components")
        # controls: MTK's own extend and compose still work on plain Systems
        @test SYSTEM_M.extend(system_clock(), mtk) isa SYSTEM_M.System
        @test SYSTEM_M.compose(system_clock(), [mtk]) isa SYSTEM_M.System
    end
end

@testitem "abstract system Q: Aqua ambiguities and piracy (PottsDynamics)" setup = [
    AbstractSystemSetup,
] tags = [
    :pottsmodels, :acceptance,
] begin
    # --------------------------------------------------------------------------------------
    # Q. Aqua on PottsDynamics
    @testset "abstract system Q: Aqua ambiguities and piracy (PottsDynamics)" begin
        Aqua.test_ambiguities(PottsDynamics)
        Aqua.test_piracies(PottsDynamics)
    end
end

@testitem "abstract system G: internal reads use getfield or an accessor" setup = [
    AbstractSystemSetup,
] tags = [
    :pottsmodels, :acceptance,
] begin
    @testset "abstract system G: internal reads use getfield or an accessor" begin
        hits = property_reads()
        isempty(hits) ||
            @info "abstract system: $(length(hits)) property reads of PottsSystem fields, \
                e.g. $(first(hits, 5))"
        @test isempty(hits)
    end
end
