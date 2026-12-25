# D-150: the contact fold `count(pred for _ in contacts)` and `randn()` in the DSL. The
# frozen acceptance file (lib/PottsModels/test/acceptance/openvt_table_s1_tests.jl) checks
# their values; this file checks what the DSL rejects, by name (ruling 5: a Base RNG call
# never silently becomes a build-time constant), and that models without them are unchanged.

@testsetup module DrawsFoldsSetup
using PottsDynamics, Test
using PottsDynamics: CorePotts
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))
using Test, PottsDynamics

using PottsDynamics: CorePotts

# a model whose body is `ex` (an update, energy, …) on a small two-kind lattice
function _df_model(sections::Expr...; extra = false, temperature = :T)
    m = Module()
    Core.eval(m, :(using PottsDynamics))
    Core.eval(
        m, quote
            @potts_model DF begin
                @kinds medium A B
                @parameters begin
                    T = 4.0
                    q = 0.5
                end
                @variables begin
                    x(cell) = 0.0
                    y(site) = 0.0
                    z(model) = 0.0
                end
                @lattice Lattice((12, 12); boundary = Closed(), neighborhood = Moore(1))
                @neighborhoods begin
                    proposal = Moore(1)
                    vn = VonNeumann(1)
                    big = $(extra ? :(Moore(2)) : :(VonNeumann(1)))
                    half = $(extra ? :(Stencil([(1, 0), (0, 1)])) : :(VonNeumann(1)))
                end
                @energy cells(A, B) => (volume - 9)^2
                $(sections...)
                @sweep Metropolis(; temperature = $temperature)
            end
        end
    )
    return Core.eval(m, :(DF(; name = :df)))
end

_df_build(sections::Expr...; kws...) = mtkcompile(_df_model(sections...; kws...))

function _df_state()
    σ = zeros(Int32, 12, 12)
    σ[2:4, 2:4] .= 1
    σ[5:7, 2:4] .= 2
    σ[9:11, 9:11] .= 3
    return [ownership => σ, kind => [:A, :B, :A]]
end

"""The message of the error `f()` throws, unwrapping `LoadError`s and located errors."""
function _df_msg(f)
    try
        f()
    catch e
        while e isa LoadError
            e = e.error
        end
        return sprint(showerror, e)
    end
    return ""
end
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "Base RNG calls in a model are rejected by name" setup = [
    DrawsFoldsSetup,
] tags = [
    :potts, :draws_folds,
] begin
    @testset "Base RNG calls in a model are rejected by name" begin
        for (call, shown) in (
                (:(rand(Int32)), "rand(Int32)"), (:(rand(2)), "rand(2)"),
                (:(randn(3)), "randn(3)"),
                (:(randn(Float32)), "randn(Float32)"), (:(randexp()), "randexp()"), (
                    :(Base.rand()), nothing,
                ),
                (:(Random.randn(2, 3, 4)), "randn(2, 3, 4)"), (
                    :(Random.randexp(2)), "randexp(2)",
                ),
                (:(shuffle([1, 2])), "shuffle([1, 2])"), (
                    :(randn(; lower_bound = 0.0)), "randn(lower_bound = 0.0)",
                ),
                (:(rand(; x = 1)), "rand(x = 1)"),
            )
            ex = :(@after_mcs x ~ $call)
            # `Base.rand()` is the model's `rand()` (a draw, not a constant)
            if shown === nothing
                c = _df_build(ex)
                @test any(
                    u -> PottsDynamics._has_draw(u.eq.rhs),
                    PottsDynamics._p(getfield(c, :sys), :updates)
                )
            else
                msg = _df_msg(() -> _df_build(ex))
                @test occursin("`$shown`", msg)
            end
        end
        # the model's own forms build and draw (`rand(set)` accepts ranges as vectors)
        for call in (
                :(rand()), :(rand(1:3)), :(q * rand(1:6)), :(randn()), :(randn(1.0, 2.0)),
                :(randn(q, 2.0; lower_bound = 0.0)),
            )
            c = _df_build(:(@after_mcs x ~ $call))
            @test any(
                u -> PottsDynamics._has_draw(u.eq.rhs),
                PottsDynamics._p(getfield(c, :sys), :updates)
            )
        end
        # a negative SD is an error when it is a number
        @test occursin(
            "-0.5", _df_msg(
                () -> _df_build(
                    :(
                        @after_mcs x ~
                            randn(1.0, -0.5; lower_bound = 0.0)
                    )
                )
            )
        )
        # a Base-RNG form inside a compound expression is rejected too (not a build constant
        # either)
        @test occursin("rand", _df_msg(() -> _df_build(:(@after_mcs x ~ q * rand(2)))))
        # not a model quantity where draws are not allowed
        @test occursin(
            "randn",
            _df_msg(
                () -> PottsProblem(
                    _df_model(:(@energy cells(A) => randn() * volume)), _df_state(), (0, 1)
                )
            )
        )
    end
end

@testitem "the contact fold's scope and predicate" setup = [DrawsFoldsSetup] tags = [
    :potts, :draws_folds,
] begin
    @testset "the contact fold's scope and predicate" begin
        # fine: cell updates, division conditions, cell observed, a population over cells
        c = _df_build(
            :(
                @after_mcs x ~
                    count(neighbor_kind == medium for _ in contacts) +
                    count(neighbor_kind == B for _ in contacts(vn))
            ),
            :(
                @divide cells(A) when = count(true for _ in contacts) > 100,
                    along = RandomPlane()
            ),
            :(@after_mcs z ~ sum(count(true for _ in contacts) for c in cells(A))),
            :(@observed m ~ count(neighbor_kind == medium for _ in contacts(big)));
            extra = true
        )
        @test length(PottsDynamics._contact_folds(getfield(c, :sys))) == 4
        @test Set(r for (_, r, _) in PottsDynamics._contact_folds(getfield(c, :sys))) ==
            Set([:contact, :vn, :big])
        # the Moore(2) fold's commit reads that far
        @test getfield(c, :footprint).read == 2
        prob = PottsProblem(c, _df_state(), (0, 3); capacity = 8)
        @test haskey(prob.relations, :contact_counts) &&
            length(prob.relations.contact_counts.counts) == 4
        sol = solve(prob, SequentialCPM(; proposal = Moore(1)))
        @test length(sol[:m][end]) == 8
        # `cond` folds into the kind set, and equal kind sets written alike share one
        # tracker
        a = _df_build(
            :(
                @after_mcs x ~
                    count(neighbor_kind == B for _ in contacts) +
                    count(true for _ in contacts if neighbor_kind == B) +
                    count(
                    (neighbor_kind == A) | (neighbor_kind == medium)
                        for _ in contacts(vn)
                )
            )
        )
        @test length(PottsDynamics._contact_folds(getfield(a, :sys))) == 2
        @test sort(last.(PottsDynamics._contact_trackers(a))) ==
            [UInt64(0b011), UInt64(0b100)]
        # rejected, each with a message naming the rule
        for (sections, needle) in (
                (
                    (:(@energy cells(A) => count(true for _ in contacts)),),
                    "not available in a cell term",
                ),
                (
                    (:(@drive copy => count(true for _ in contacts)),),
                    "not available in a drive",
                ),
                (
                    (:(@after_mcs z ~ count(true for _ in contacts)),),
                    "not available in a model update",
                ),
                ((:(@after_mcs y ~ count(true for _ in contacts)),), "site"),
                (
                    (:(@after_mcs x ~ count(neighbor_kind == q for _ in contacts)),),
                    "neighbor_kind",
                ),
                ((:(@after_mcs x ~ count(kind == A for _ in contacts)),), "neighbor_kind"),
                ((:(@after_mcs x ~ sum(1.0 for _ in contacts)),), "count"),
                ((:(@after_mcs x ~ count(true for _ in contacts(nowhere))),), "nowhere"),
                ((:(@after_mcs x ~ count(true for _ in contacts(half))),), "symmetric")
            )
            msg = _df_msg(() -> _df_build(sections...; extra = true))
            @test occursin(needle, msg)
        end
        # not in the sweep's temperature: it is read while copies change the counts (review
        # F2)
        @test occursin(
            "@sweep",
            _df_msg(
                () -> _df_build(;
                    temperature = :(T + count(true for _ in contacts) / 100)
                )
            )
        )
        # `count` stays Base's elsewhere: a population fold and a plain helper
        p = _df_build(:(@after_mcs z ~ count(volume > 5 for c in cells)))
        @test !any(
            u -> occursin("contacts_", string(u.eq.rhs)),
            PottsDynamics._p(getfield(p, :sys), :updates)
        )
        @test PottsDynamics.DSL.count(isodd, [1, 2, 3]) == 2 &&
            nameof(PottsDynamics.DSL.count) === :count
    end
end

@testitem "models without folds or draws generate what they did" setup = [
    DrawsFoldsSetup,
] tags = [
    :potts, :draws_folds,
] begin
    @testset "models without folds or draws generate what they did" begin
        c = _df_build(:(@after_mcs x ~ volume + 1))
        # the constructor records that it built neither, so mtkcompile and PottsProblem skip
        # the walks (review F1)
        @test !PottsDynamics._may_have(getfield(c, :sys), :folds) &&
            !PottsDynamics._may_have(getfield(c, :sys), :bounded)
        @test isempty(PottsDynamics._contact_trackers(c))
        f = _df_build(
            :(
                @after_mcs x ~
                    count(true for _ in contacts) +
                    randn(0.0, 1.0; lower_bound = -1.0)
            )
        )
        @test PottsDynamics._may_have(getfield(f, :sys), :folds) &&
            PottsDynamics._may_have(getfield(f, :sys), :bounded) &&
            length(PottsDynamics._contact_trackers(f)) == 1
        prob = PottsProblem(c, _df_state(), (0, 1))
        @test !haskey(prob.relations, :contact_counts) &&
            !haskey(prob.u0.model, CorePotts.MODEL_STATUS)
        integ = init(prob, SequentialCPM(); save_everystep = false)
        step!(integ)
        @test (@allocated step!(integ)) == 0
        @inferred PottsDynamics.SciMLBase.step!(integ)
        b = PottsProblem(
            _df_build(:(@after_mcs x ~ randn(0.0, 1.0; lower_bound = 5.0))), _df_state(), (
                0, 1,
            )
        )
        @test haskey(b.u0.model, CorePotts.MODEL_STATUS)
        # exhaustion (P ≈ 3·10⁻⁷ per attempt, 64 attempts) fails the run instead of throwing
        b10 = PottsProblem(
            _df_build(:(@after_mcs x ~ randn(0.0, 1.0; lower_bound = 10.0))),
            _df_state(), (0, 4)
        )
        for alg in (SequentialCPM(), CheckerboardCPM())
            sol = @test_logs (:warn, r"exhausted its 64 attempts") solve(
                b10, alg;
                saveat = 1
            )
            @test sol.retcode == PottsDynamics.SciMLBase.ReturnCode.Failure &&
                isnan(sol.u[end].cell.x[1]) && sol.t[end] == 1
        end
    end
end

# `rand(r)` on a range of numbers (#183): arithmetic on one draw, `first(r) + step(r) *
# floor(n u)`, instead of n − 1 nested `ifelse` branches; the element the tuple form picks
# for the same draw (`n u < k`)
@testitem "rand(range): floor lowering, constant size, the tuple's element" setup = [
    DrawsFoldsSetup,
] tags = [
    :potts, :draws_folds,
] begin
    using PottsDynamics: Symbolics, SymbolicUtils
    using Random: Xoshiro
    R = PottsDynamics.DSL.rand
    # the number of nodes of a symbolic expression
    nodes(x) = (
        y = Symbolics.unwrap(x); SymbolicUtils.iscall(y) ?
            1 + sum(nodes, SymbolicUtils.arguments(y); init = 0) : 1
    )
    # the value of the expression with its draws replaced by the value u
    function at(x, u)
        x isa Number && !(x isa Symbolics.Num) && return x
        y = Symbolics.unwrap(x)
        SymbolicUtils.isconst(y) && return SymbolicUtils.unwrap_const(y)
        op = SymbolicUtils.operation(y)
        op === PottsDynamics.random_uniform && return u
        return op(map(a -> at(a, u), SymbolicUtils.arguments(y))...)
    end
    @testset "constant size, one draw" begin
        @test nodes(R(1:10)) == nodes(R(1:10_000)) == nodes(R(1:(2^23)))
        @test nodes(R(-3:5)) == nodes(R(-30:50)) && nodes(R(10:-2:0)) == nodes(R(3000:-3:3))
        @test nodes(R(1:10_000)) < 10 < nodes(R(Tuple(1:10)))
        for r in (1:6, -3:5, Base.OneTo(7), 10:-2:0, 0.0:0.25:1.0, Int32(2):Int32(9))
            x = R(r)
            @test PottsDynamics._has_draw(x)
            @test PottsDynamics._has_op(Symbolics.unwrap(x), PottsDynamics._range_index)
        end
    end
    @testset "the tuple's element for the same draw: $r" for r in (
            1:6, -3:5, Base.OneTo(7), 10:-2:0, 0:3:30, Int32(2):Int32(9), 1:10_000,
            0.0:0.25:1.0,
        )
        x, t = R(r), length(r) <= 64 ? R(Tuple(r)) : nothing
        n = length(r)
        for u in (
                Float32(0x1p-24), 0.5f0 / n, 1.0f0 / n, prevfloat(1.0f0 / n), 0.5f0,
                prevfloat(1.0f0), 1.0e-9, 0.999999999, rand(Xoshiro(183), Float32, 20)...,
            )
            v = at(x, u)
            k = findfirst(k -> n * u < k, 1:n)
            @test v == r[something(k, n)]
            t === nothing || @test v == at(t, u)
        end
        # clamped: `u` outside (0, 1) still names an element
        @test at(x, 1.0) == last(r) && at(x, 0.0) == first(r) && at(x, -1.0) == first(r)
    end
    @testset "Float32 and Float64 indices" begin
        for T in (Float32, Float64), n in (1, 2, 6, 10_000, 2^23)
            ks = map(
                u -> PottsDynamics._range_index(n * u, n), T[1.0e-7, 0.5, prevfloat(T(1))]
            )
            @test eltype(ks) === Int32 && all(k -> 0 <= k < n, ks)
        end
        @test PottsDynamics._range_index(6.0f0, 6) === Int32(5)
        @test PottsDynamics._range_index(NaN32, 6) in Int32(0):Int32(5)
    end
    @testset "one element: no draw; empty or too long: refused" begin
        @test R(5:5) === 5 && R(Base.OneTo(1)) === 1 && R(2.5:1.0:2.5) === 2.5
        @test R(3:-1:3) === 3
        for r in (1:0, Base.OneTo(0), 5:-1:6, 1.0:0.5:0.0)
            @test_throws ArgumentError R(r)
            @test_throws "empty" R(r)
        end
        @test_throws ArgumentError R(1:(2^23 + 1))
        @test_throws "shorter range" R(0:(2^24))
        @test_throws ArgumentError R('a':'c')     # not numbers
        @test_throws "rand(set)" R('a':'c')
    end
end

@testitem "rand(range) in a model: values, uniformity, Float32, zero allocations" setup = [
    DrawsFoldsSetup,
] tags = [
    :potts, :draws_folds,
] begin
    include(joinpath(@__DIR__, "shared", "call_allocs.jl"))
    c = _df_build(
        :(@after_mcs y ~ rand(1:6)), :(@after_mcs x ~ rand(1:10_000)),
        :(@after_mcs z ~ rand(-1.0:0.1:1.0))
    )
    big = _df_build(:(@after_mcs y ~ rand(10:-2:-10)), :(@after_mcs x ~ rand(1:10_000)))
    # a float range: `first + step * k` in T, within a few ulps of an element of the range
    near(v, r) = minimum(e -> abs(v - e), r) <= 4 * eps(typeof(v))
    n = 400
    @testset "$(nameof(typeof(alg))) ($T)" for alg in (SequentialCPM(), CheckerboardCPM()),
            T in (Float64, Float32)
        prob = PottsProblem(c, _df_state(), (0, n); seed = 7, T)
        sol = solve(prob, alg; saveat = 1)
        @test eltype(sol.u[end].site.y) === T && eltype(sol.u[end].cell.x) === T
        ys = reduce(vcat, (vec(Array(u.site.y)) for u in sol.u[2:end]))
        xs = reduce(vcat, (Array(u.cell.x)[1:3] for u in sol.u[2:end]))
        @test all(in(1:6), ys) && all(in(1:10_000), xs)
        # every face with probability 1/6, within 5σ
        m = length(ys)
        sd = sqrt(m * (1 / 6) * (5 / 6))
        @test all(k -> abs(count(==(k), ys) - m / 6) <= 5sd, 1:6)
        # 1:10_000: the mean within 5 standard errors, and the draws spread over the range
        se = sqrt((10_000^2 - 1) / 12 / length(xs))
        @test abs(sum(xs) / length(xs) - 5000.5) <= 5se
        # (1200 draws of 10⁴ values: about 70 repeats)
        @test length(unique(xs)) > 0.8 * length(xs)
        @test minimum(xs) < 500 && maximum(xs) > 9500
        zs = [only(Array(u.model.z)) for u in sol.u[2:end]]
        @test eltype(zs) === T && all(v -> near(v, -1.0:0.1:1.0), zs)
        @test length(unique(zs)) == 21      # 400 draws: P(an element is missing) < 1e-7
        sb = solve(PottsProblem(big, _df_state(), (0, 20); seed = 7, T), alg)
        @test all(in(10:-2:-10), Array(sb.u[end].site.y))
        # warm `step!` allocates nothing
        integ = init(prob, alg; save_everystep = false)
        step!(integ)
        @test (call_allocated(step!, integ)) == 0
    end
    # a lag of a range draw is refused as a draw (D-292), like `rand()`'s
    for ex in (:(window_mean(rand(1:6), 10)), :(lag(rand(1:6), 1)))
        e = try
            _df_build(:(@after_mcs x ~ $ex))
            nothing
        catch err
            err isa LoadError ? err.error : err
        end
        @test e isa PottsDynamics.PottsCompileError
        @test occursin("random draw", sprint(showerror, e))
    end
    # an ODE whose rate draws from a range (once per MCS) integrates
    o = PottsProblem(
        _df_build(:(@equations D(x) ~ rand(1:4) - x)), _df_state(), (0, 3); seed = 2
    )
    xo = Array(solve(o, SequentialCPM()).u[end].cell.x)[1:3]
    @test all(isfinite, xo) && any(!iszero, xo)
end

@testitem "rand(range) on the device (Float32)" setup = [DrawsFoldsSetup] tags = [
    :potts, :device,
] begin
    @testset "rand(range) on the device (Float32)" begin
        if isdefined(@__MODULE__, :PottsDevices) && PottsDevices.on_device()
            backend = PottsDevices.device_backend()
            c = _df_build(
                :(@after_mcs y ~ rand(10:-2:-10)), :(@after_mcs x ~ rand(1:10_000)),
                :(@after_mcs z ~ rand(-1.0:0.1:1.0))
            )
            prob = PottsProblem(c, _df_state(), (0, 5); seed = 3, T = Float32)
            alg = CheckerboardCPM()
            gpu = solve(prob, alg; backend, saveat = 1).u[end]
            cpu = solve(prob, alg; saveat = 1).u[end]
            @test Array(gpu.site.y) == Array(cpu.site.y)
            @test Array(gpu.cell.x) == Array(cpu.cell.x)
            @test all(in(10:-2:-10), Array(gpu.site.y)) &&
                all(in(1:10_000), Array(gpu.cell.x)[1:3])
            # the float range in Float32 on the device (its kernels are scanned for double)
            zg = only(Array(gpu.model.z))
            @test zg isa Float32 &&
                minimum(e -> abs(zg - e), -1.0:0.1:1.0) <= 4 * eps(Float32)
            @test abs(zg - only(Array(cpu.model.z))) <= 4 * eps(Float32)
        else
            @test_skip "device (POTTS_GPU=metal|rocm)"
        end
    end
end
