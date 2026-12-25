# Defaults evaluated per entity when the state is built (D-397): `rand()` and `rand(set)` in
# a cell variable's default, drawn once per cell at the address `draw(RNGKey(seed, replica,
# repeat), 0, cell_entity(id, 1), stream_id("Potts.init.<x>"), k)`, and `position` in a
# site variable's default. Their law against an oracle written with `CorePotts.draw`, their
# reproducibility, the model's draw numbers they leave alone, the `remake` contract (the
# remade problem's parameters and key, the drawn columns drawn again at another key) and
# the refusals.

@testsetup module RandomDefaultsSetup
using PottsDynamics, Test
using PottsDynamics: CorePotts
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))
using Statistics: mean, cor

# every site its own cell: `n` cells of kinds alternating A, B
function rd_op(nx, ny; kinds = [isodd(c) ? :A : :B for c in 1:(nx * ny)])
    return Any[ownership => reshape(Int32.(1:(nx * ny)), nx, ny), kind => kinds]
end

@potts_model RandDefaults begin
    @kinds medium A B
    @parameters pp = 0.5
    @variables begin
        u(cell) = rand()
        r(cell) = rand(0:74)
        # the Akeeb clock: kind-conditional, two draws in source order
        c(cell) = ifelse(kind == A, ifelse(rand() <= pp, rand(0:74), -1.0), -1.0)
        w(cell) = rand(0:9) + rand()
        z(cell) = 1.0
    end
    @lattice Lattice((200, 100))
    @energy cells => (volume - 1.0)^2
    @sweep Metropolis(; temperature = 1.0)
end

# the oracle: draw `k` of variable `x`'s default for cell `id`
function rd_u(x, id, k; seed = 0, replica = 0, repeat = 0)
    key = CorePotts.RNGKey(seed, replica, repeat)
    s = CorePotts.stream_id("Potts.init.$x")
    w = CorePotts.draw(key, 0, CorePotts.cell_entity(id, 1), s, k)[1]
    return CorePotts.uniform(Float64, w)
end
rd_index(u, n) = min(floor(Int, n * u), n - 1)

# chi-square statistic of `xs` (integers 0:(n - 1)) against the uniform law, and its
# 1 - 1e-3 quantile (Wilson-Hilferty)
function rd_chisq(xs, n)
    e = length(xs) / n
    stat = sum((count(==(j), xs) - e)^2 / e for j in 0:(n - 1))
    df = n - 1
    q = df * (1 - 2 / (9df) + 3.090232306167813 * sqrt(2 / (9df)))^3
    return stat, q
end

# a rule's draws, with an unused random default (`with = :default`), without it
# (`:none`), or with one more rule draw before it (`:rule`, the negative control)
@potts_model RandNumbering begin
    @structural_parameters with = :default
    @kinds medium A
    @variables begin
        x(cell) = with === :default ? rand() : 0.5
        y(cell) = 0.0
        e(cell) = 0.0
    end
    @lattice Lattice((16, 16))
    @energy cells => (volume - 16.0)^2
    if with === :rule
        @after_mcs e ~ rand()
    end
    @after_mcs y ~ rand()
    @divide cells(A) when = (volume >= 20) && (rand() < 0.2), along = RandomPlane()
    @sweep Metropolis(; temperature = 4.0)
end

# `position` in site defaults, on the lattice `lat`
@potts_model PosDefaults begin
    @structural_parameters begin
        geometry = Square()
        spacing = nothing
    end
    @kinds medium A
    @parameters a0 = 0.5
    @variables begin
        px(site) = 2position[1] + a0
        cue(site) = position[2] - 1.0
        plain(site) = 3.0
    end
    @lattice Lattice((12, 8); geometry, spacing)
    @energy cells => (volume - 4.0)^2
    @sweep Metropolis(; temperature = 1.0)
end
@potts_model PosDefaults3 begin
    @kinds medium A
    @variables pz(site) = position[3] + position[1]
    @lattice Lattice((6, 5, 4))
    @energy cells => (volume - 4.0)^2
    @sweep Metropolis(; temperature = 1.0)
end

# the `remake` contract: a drawn column with a lag ring and a previous-value snapshot, a
# parameter default, a parameter the at-init phases read
@potts_model RandRemake begin
    @kinds medium A B
    @parameters begin
        c0 = 3.0
        pp = 0.5
    end
    @variables begin
        clock(cell) = ifelse(kind == A, ifelse(rand() <= pp, rand(0:74), -1.0), -1.0)
        u(cell) = rand()
        w(cell) = 2c0
        lu(cell) = 0.0
        n(cell) = 0.0
    end
    @lattice Lattice((24, 24))
    @energy cells => (volume - 16.0)^2
    @after_mcs begin
        lu ~ lag(u, 2)
        n ~ Pre(n) + u
        u ~ Pre(u) + 0.0
    end
    @sweep Metropolis(; temperature = 2.0)
end
function rr_op(; kinds = [1, 2, 1, 2, 1, 2, 1, 2, 1])
    σ = zeros(Int32, 24, 24)
    for (c, (i, j)) in enumerate(Iterators.product(0:2, 0:2))
        σ[(2 + 7i):(5 + 7i), (2 + 7j):(5 + 7j)] .= c
    end
    return Any[ownership => σ, kind => kinds]
end

# a `Float32` problem reads its parameters in `Float32` (`a0 = 0.1` is not representable)
@potts_model RandF32 begin
    @kinds medium A B
    @parameters begin
        a0 = 0.1
        pp = 0.3
    end
    @variables begin
        x(cell) = rand() * a0
        c(cell) = ifelse(rand() <= pp, rand(0:74), -1.0)
    end
    @lattice Lattice((200, 100))
    @energy cells => (volume - 1.0)^2
    @sweep Metropolis(; temperature = 1.0)
end

# drawn ODE variables: their solver scratch (`__ode`, with two solver groups)
@potts_model RandODE begin
    @kinds medium A B
    @parameters k0 = 0.2
    @variables begin
        y(cell) = rand() + 1.0
        s(cell) = rand()
    end
    @lattice Lattice((24, 24))
    @energy cells => (volume - 16.0)^2
    @equations begin
        D(y) ~ -k0 * s
        D(s) ~ y - s
    end
    @sweep Metropolis(; temperature = 2.0)
end

# a kind table, `id`, and a vector variable in random defaults
@potts_model RandReads begin
    @kinds medium A B
    @parameters g[kind] = [0.0, 2.0, 5.0]
    @variables begin
        v(cell) = g[kind] * rand()
        q(cell) = id + rand()
        pv(cell)[1:2] = [rand(), 2rand()]
    end
    @lattice Lattice((24, 24))
    @energy cells => (volume - 16.0)^2
    @sweep Metropolis(; temperature = 2.0)
end

# every array of two states, equal (NaN equal to NaN)
function rd_same(a, b)
    Array(a.ownership) == Array(b.ownership) || return false
    for part in (:cell, :site, :model, :history)
        x, y = getproperty(a, part), getproperty(b, part)
        propertynames(x) == propertynames(y) || return false
        for k in propertynames(x)
            isequal(collect(getproperty(x, k)), collect(getproperty(y, k))) || return false
        end
    end
    return true
end

function rd_compile_error(f, words)
    return try
        f()
        false
    catch err
        e = err isa LoadError ? err.error : err
        msg = sprint(showerror, e)
        ok = e isa PottsDynamics.PottsCompileError && occursin(words, msg)
        ok || @info "expected a PottsCompileError with \"$words\"" exception = e
        ok
    end
end
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "random cell defaults: the address and the law" setup = [
    RandomDefaultsSetup,
] tags = [:potts, :symbolic] begin
    @testset "random cell defaults: the address and the law" begin
        op = rd_op(200, 100)
        prob = PottsProblem(RandDefaults(; name = :rd), op, (0, 1); seed = 11)
        n = 20_000
        kinds = [isodd(id) ? 1 : 2 for id in 1:n]
        u, r, c, w, z = (
            Array(getproperty(prob.u0.cell, x))[1:n] for x in (:u, :r, :c, :w, :z)
        )
        # every value is the oracle's
        @test u == [rd_u(:u, id, 0; seed = 11) for id in 1:n]
        @test r == [rd_index(rd_u(:r, id, 0; seed = 11), 75) for id in 1:n]
        @test c == [
            kinds[id] == 1 && rd_u(:c, id, 0; seed = 11) <= 0.5 ?
                rd_index(rd_u(:c, id, 1; seed = 11), 75) : -1.0
                for id in 1:n
        ]
        @test w == [
            rd_index(rd_u(:w, id, 0; seed = 11), 10) + rd_u(:w, id, 1; seed = 11)
                for id in 1:n
        ]
        @test all(==(1.0), z)
        # the law: uniform on (0, 1) (50 bins) and on 0:74
        s, q = rd_chisq([floor(Int, 50x) for x in u], 50)
        @test s < q
        s, q = rd_chisq(Int.(r), 75)
        @test s < q
        # kind-conditional: B cells keep -1; A cells are clocked with probability pp
        @test all(==(-1.0), c[kinds .== 2])
        a = c[kinds .== 1]
        @test abs(mean(a .>= 0) - 0.5) < 4 * sqrt(0.25 / length(a))
        s, q = rd_chisq(Int.(a[a .>= 0]), 75)
        @test s < q
        # two defaults, and two draws in one default, are uncorrelated
        @test abs(cor(u, r)) < 4 / sqrt(n)
        @test abs(cor(floor.(w), w .- floor.(w))) < 4 / sqrt(n)
        @test 0 < minimum(u) && maximum(u) < 1
        @test sort(unique(r)) == 0:74
        # the columns given in the operating point are not drawn
        given = PottsProblem(
            RandDefaults(; name = :rd), [op; :u => 0.25], (0, 1); seed = 11
        )
        @test all(==(0.25), Array(given.u0.cell.u)[1:n])
        @test Array(given.u0.cell.r) == Array(prob.u0.cell.r)
        @test given.drawn == [:r, :c, :w] && prob.drawn == [:u, :r, :c, :w]
    end
end

@testitem "random cell defaults: one column per key, Float32 rounds it" setup = [
    RandomDefaultsSetup,
] tags = [:potts, :symbolic] begin
    @testset "random cell defaults: one column per key, Float32 rounds it" begin
        op = rd_op(200, 100)
        sys = RandDefaults(; name = :rd)
        col(; T = Float64, kw...) = Array(PottsProblem(sys, op, (0, 1); T, kw...).u0.cell.c)
        base = col(; seed = 4, replica = 2, repeat = 1)
        @test col(; seed = 4, replica = 2, repeat = 1) == base
        @test col(; seed = 5, replica = 2, repeat = 1) != base
        @test col(; seed = 4, replica = 3, repeat = 1) != base
        @test col(; seed = 4, replica = 2, repeat = 2) != base
        @test col(; T = Float32, seed = 4, replica = 2, repeat = 1) == Float32.(base)
        u64 = Array(PottsProblem(sys, op, (0, 1); seed = 4).u0.cell.u)
        u32 = Array(PottsProblem(sys, op, (0, 1); seed = 4, T = Float32).u0.cell.u)
        @test eltype(u32) === Float32 && u32 == Float32.(u64)
    end
end

@testitem "random cell defaults leave the model's draw numbers" setup = [
    RandomDefaultsSetup,
] tags = [:potts, :symbolic] begin
    @testset "random cell defaults leave the model's draw numbers" begin
        σ = zeros(Int32, 16, 16)
        σ[3:6, 3:6] .= 1
        σ[9:12, 9:12] .= 2
        op = [ownership => σ, kind => [1, 1]]
        run(with) = solve(
            PottsProblem(
                RandNumbering(; name = :n, with), op, (0, 30); seed = 3, capacity = 8
            ),
            SequentialCPM()
        ).u[end]
        a, b, c = run(:default), run(:none), run(:rule)
        @test Array(a.ownership) == Array(b.ownership)
        @test Array(a.cell.y) == Array(b.cell.y)
        @test Array(a.cell.kind) == Array(b.cell.kind)
        # the negative control: a draw that does take a number moves the others
        @test Array(c.cell.y) != Array(b.cell.y)
    end
end

@testitem "position in a site default" setup = [RandomDefaultsSetup] tags = [
    :potts, :symbolic,
] begin
    @testset "position in a site default" begin
        σ = zeros(Int32, 12, 8)
        σ[3:4, 3:4] .= 1
        for (geometry, spacing) in (
                (Square(), nothing), (Hexagonal(), nothing), (Square(), (0.5, 0.25)),
            )
            prob = PottsProblem(
                PosDefaults(; name = :pd, geometry, spacing), [ownership => σ], (0, 1)
            )
            h = spacing === nothing ? (1.0, 1.0) : spacing
            # the embedding, written here: square (i, j); hexagonal (axial coordinates)
            # (i + j/2, j√3/2)
            embed(i, j) = geometry isa Hexagonal ? (i + j / 2, j * sqrt(3) / 2) : (i, j)
            for I in CartesianIndices((12, 8))
                e = Float64.(embed(Tuple(I)...)) .* h
                @test prob.u0.site.px[I] == 2e[1] + 0.5
                @test prob.u0.site.cue[I] == e[2] - 1.0
            end
            @test all(==(3.0), prob.u0.site.plain)
        end
        # a parameter given in the operating point
        op = [ownership => σ, :a0 => 2.0]
        prob = PottsProblem(PosDefaults(; name = :pd), op, (0, 1))
        @test prob.u0.site.px[3, 1] == 8.0
        # 3D, and given in the operating point
        σ3 = zeros(Int32, 6, 5, 4)
        σ3[2:3, 2:3, 2:3] .= 1
        p3 = PottsProblem(PosDefaults3(; name = :p3), [ownership => σ3], (0, 1))
        @test p3.u0.site.pz == [Float64(k + i) for i in 1:6, j in 1:5, k in 1:4]
        g = PottsProblem(PosDefaults3(; name = :p3), [ownership => σ3, :pz => 1.0], (0, 1))
        @test all(==(1.0), g.u0.site.pz)
    end
end

@testitem "remake builds the state with the remade problem's p and key" setup = [
    RandomDefaultsSetup,
] tags = [:potts, :symbolic] begin
    @testset "remake builds the state with the remade problem's p and key" begin
        sys = RandRemake(; name = :rr)
        prob = PottsProblem(sys, rr_op(), (0, 4); seed = 1)
        # a default that reads a parameter takes the new value
        q = remake(prob; u0 = rr_op(), p = [:c0 => 5.0])
        @test all(==(10.0), Array(q.u0.cell.w)[1:9])
        # a new key draws the new state's columns at that key
        q = remake(prob; u0 = rr_op(), seed = 9, p = [:pp => 0.9])
        fresh = PottsProblem(sys, [rr_op(); :pp => 0.9], (0, 4); seed = 9)
        @test rd_same(q.u0, fresh.u0)
        @test q.drawn == [:clock, :u]
        # a state given as a state is not drawn again
        s = remake(prob; u0 = deepcopy(prob.u0), seed = 2)
        @test s.drawn == Symbol[]
        @test rd_same(s.u0, prob.u0)
        @test rd_same(remake(s; seed = 3).u0, s.u0)
    end
end

@testitem "remake at another key draws the drawn columns again" setup = [
    RandomDefaultsSetup,
] tags = [:potts, :symbolic] begin
    @testset "remake at another key draws the drawn columns again" begin
        sys = RandRemake(; name = :rr)
        prob = PottsProblem(sys, rr_op(), (0, 4); seed = 1)
        # the state of a fresh build at the new key, field by field (snapshots, rings)
        for kw in ((; seed = 7), (; replica = 3), (; repeat = 2), (; seed = 7, replica = 1))
            q = remake(prob; kw...)
            fresh = PottsProblem(sys, rr_op(), (0, 4); seed = 1, kw...)
            @test rd_same(q.u0, fresh.u0)
            @test q.drawn == prob.drawn
            @test solve(q, SequentialCPM()).u[end].cell.n ==
                solve(fresh, SequentialCPM()).u[end].cell.n
        end
        # the problem's own state is not changed
        @test rd_same(prob.u0, PottsProblem(sys, rr_op(), (0, 4); seed = 1).u0)
        # a column given in the operating point is never drawn again
        given = PottsProblem(sys, [rr_op(); :clock => fill(5.0, 9)], (0, 4); seed = 1)
        @test given.drawn == [:u]
        g = remake(given; seed = 8)
        @test Array(g.u0.cell.clock)[1:9] == fill(5.0, 9)
        @test Array(g.u0.cell.u) != Array(given.u0.cell.u)
        # `p` alone keeps the state; the same key draws nothing
        @test remake(prob; p = [:pp => 0.1]).u0.cell.clock == prob.u0.cell.clock
        @test remake(prob; seed = 1).u0.cell.u == prob.u0.cell.u
    end
end

@testitem "ensembles of a model with random defaults" setup = [RandomDefaultsSetup] tags = [
    :potts, :symbolic,
] begin
    @testset "ensembles of a model with random defaults" begin
        sys = RandRemake(; name = :rr)
        prob = PottsProblem(sys, rr_op(), (0, 2); seed = 1)
        clocks(ens) = [Array(s.prob.u0.cell.u)[1:9] for s in ens.u]
        # replicas (the default `prob_func`): each its own draws
        ens = solve(
            EnsembleProblem(prob), SequentialCPM(), EnsembleSerial(); trajectories = 4
        )
        @test length(unique(clocks(ens))) == 4
        # a `prob_func` that changes the seed: trajectory i is the problem at seed 10 + i
        bys = solve(
            EnsembleProblem(
                prob; prob_func = (p, ctx) -> remake(p; seed = 10 + ctx.sim_id)
            ),
            SequentialCPM(), EnsembleSerial(); trajectories = 4
        )
        @test length(unique(clocks(bys))) == 4
        for i in 1:4
            fresh = PottsProblem(sys, rr_op(), (0, 2); seed = 10 + i)
            @test clocks(bys)[i] == Array(fresh.u0.cell.u)[1:9]
        end
        # two problems with the same seed draw the same values
        @test rd_same(
            PottsProblem(sys, rr_op(), (0, 2); seed = 5).u0,
            PottsProblem(sys, rr_op(), (0, 2); seed = 5).u0
        )
    end
end

@testitem "random defaults: a Float32 problem's remake equals a fresh build" setup = [
    RandomDefaultsSetup,
] tags = [:potts, :symbolic] begin
    @testset "random defaults: a Float32 problem's remake equals a fresh build" begin
        op = rd_op(200, 100)
        sys = RandF32(; name = :f32)
        n = 20_000
        fresh(seed) = PottsProblem(sys, op, (0, 1); seed, T = Float32)
        prob = fresh(1)
        for q in (remake(prob; seed = 2), remake(prob; u0 = op, seed = 2))
            @test rd_same(q.u0, fresh(2).u0)
        end
        # the column is drawn with the parameter in `Float32` (`Float64(0.1f0)`), as the
        # problem holds it
        x = Array(fresh(2).u0.cell.x)[1:n]
        u = [rd_u(:x, id, 0; seed = 2) for id in 1:n]
        @test x == Float32.(u .* Float64(0.1f0))
        # negative control: with the raw 0.1 some values round otherwise
        @test x != Float32.(u .* 0.1)
        @test eltype(x) === Float32
        # the constructor's operating point reused, with a parameter written as an
        # expression: evaluated from the raw values and rounded once, as the constructor
        # does (`Float32(0.3 / 11)` is not `0.3f0 / 11`), so accepted
        a0 = only(
            x for x in PottsDynamics._p(sys, :parameters)
                if PottsDynamics.info(x).name === :a0
        )
        ope = [op; :a0 => 0.3; :pp => a0 / 11]
        pe = PottsProblem(sys, ope, (0, 1); seed = 1, T = Float32)
        @test pe.p.pp === Float32(0.3 / 11) && pe.p.pp != 0.3f0 / 11
        for q in (remake(pe; u0 = ope), remake(pe; u0 = ope, seed = 2))
            @test rd_same(
                q.u0, PottsProblem(sys, ope, (0, 1); seed = q.seed, T = Float32).u0
            )
        end
        # the parameter the expression reads changed by the remake: refused
        opd = [op; :pp => a0 / 11]
        pd = PottsProblem(sys, opd, (0, 1); seed = 1, T = Float32)
        @test rd_same(remake(pd; u0 = opd).u0, pd.u0)
        @test_throws "as an expression of `a0`" remake(pd; u0 = opd, p = [:a0 => 0.5])
        # a kind table's entry given as an expression: evaluated as the constructor does
        @potts_model RDTableF32 begin
            @kinds medium A B
            @parameters begin
                a0 = 0.3
                g[kind] = [0.0, 2.0, 5.0]
            end
            @variables v(cell) = g[kind] * rand()
            @lattice Lattice((24, 24))
            @energy cells => (volume - 16.0)^2
            @sweep Metropolis(; temperature = 2.0)
        end
        tsys = RDTableF32(; name = :tf)
        ta0 = only(
            x for x in PottsDynamics._p(tsys, :parameters)
                if PottsDynamics.info(x).name === :a0
        )
        opt = [rr_op(); :g => [:A => ta0 / 11]]
        pt = PottsProblem(tsys, opt, (0, 1); seed = 1, T = Float32)
        @test pt.p.g[2] === Float32(0.3 / 11)
        for q in (remake(pt; u0 = opt), remake(pt; u0 = opt, seed = 2))
            @test rd_same(
                q.u0, PottsProblem(tsys, opt, (0, 1); seed = q.seed, T = Float32).u0
            )
        end
        for T in (Float32, Float64)
            pt = PottsProblem(tsys, opt, (0, 1); seed = 1, T)
            # `p` changes another entry of the table: the given entry is compared alone
            opb = [rr_op(); :g => [:A => ta0 / 11, :B => 7.0]]
            fb = PottsProblem(tsys, opb, (0, 1); seed = 1, T)
            q = remake(pt; u0 = opt, p = [:g => [:B => 7.0]])
            @test q.p.g === fb.p.g
            @test rd_same(q.u0, fb.u0)
            # negative controls: `p` changes the given entry, or the parameter it reads
            @test_throws "a value other than" remake(pt; u0 = opt, p = [:g => [:A => 1.0]])
            @test_throws "as an expression of `a0`" remake(
                pt; u0 = opt, p = [:a0 => 0.5]
            )
        end
    end
end

@testitem "defaults read a Float32 problem's parameters in Float64 math (D-401)" setup = [
    RandomDefaultsSetup,
] tags = [:potts, :symbolic] begin
    @testset "defaults read a Float32 problem's parameters in Float64 math (D-401)" begin
        # each kind of value a state is built from, reading parameters that are not exact
        # in Float32: a scalar default, a literal times a parameter, arithmetic among
        # parameters, a kind-conditional default, a kind table, a computed parameter, an
        # operating-point expression, an initialization condition (D-170), model and site
        # defaults, a link payload, a drawn default (redrawn at another key). Each reads the
        # parameters in `T`, widened to Float64, computes in Float64 and rounds once
        @potts_model RDF32All begin
            @kinds medium A B
            @parameters begin
                c0 = 0.73
                a0 = 0.239
                b0 = 0.105
                d0 = 0.166
                k0 = c0 / 7
                g[kind] = [0.0, 0.33, 0.65]
            end
            @variables begin
                w(cell) = c0 / 11
                lit(cell) = 0.1 * a0
                s(cell) = 1 - b0 - d0
                dr(cell) = rand() * (1 - b0 - d0)
                kc(cell) = ifelse(kind == A, c0 / 13, c0 / 17)
                kt(cell) = g[kind] / 3
                kp(cell) = k0 / 11
                z(cell) = 0.0
                yi(cell)
                m(model) = c0 / 11
                sv(site) = c0 / 11
                rest(bond) = 12.0
            end
            @relationship bond(cell, cell) capacity = 2
            @lattice Lattice((24, 24); neighborhood = Moore(1))
            @energy begin
                cells => (volume - 16.0)^2
                links(bond) => 0.01 * (distance - rest)^2
            end
            @initialization_equations yi ~ c0 / 11
            @sweep Metropolis(; temperature = 2.0)
        end
        sys = RDF32All(; name = :all)
        c0 = only(
            x for x in PottsDynamics._p(sys, :parameters)
                if PottsDynamics.info(x).name === :c0
        )
        op = [rr_op(); :bond => [(1, 2)]; :z => c0 / 11; :rest => c0 / 11]
        kinds = [1, 2, 1, 2, 1, 2, 1, 2, 1]
        col(prob, x) = Array(getproperty(prob.u0.cell, x))[1:9]
        function payload(prob)
            cell = prob.u0.cell
            k = CorePotts.link_slot(CorePotts.link_store(cell, :bond), 1, 2)
            return Array(cell.link_rest)[k, 1]
        end
        for T in (Float32, Float64)
            prob = PottsProblem(sys, op, (0, 1); seed = 1, T)
            # the parameters: the raw values rounded once (D-117), computed ones included
            @test prob.p.c0 === T(0.73) && prob.p.a0 === T(0.239)
            @test prob.p.b0 === T(0.105) && prob.p.d0 === T(0.166)
            @test prob.p.k0 === T(0.73 / 7)
            # what an initial value reads: those values in Float64
            c, a = Float64(prob.p.c0), Float64(prob.p.a0)
            b, d = Float64(prob.p.b0), Float64(prob.p.d0)
            @test col(prob, :w) == fill(T(c / 11), 9)
            @test eltype(col(prob, :w)) === T
            @test col(prob, :lit) == fill(T(0.1 * a), 9)
            # (in Float64 the sum's order can move the last bit; in Float32 both orders
            # round to one value)
            @test allequal(col(prob, :s))
            @test col(prob, :s)[1] in (T(1 - b - d), T(1 - d - b))
            @test col(prob, :kc) == [k == 1 ? T(c / 13) : T(c / 17) for k in kinds]
            @test col(prob, :kt) == [T(Float64(prob.p.g[k + 1]) / 3) for k in kinds]
            @test col(prob, :kp) == fill(T(Float64(prob.p.k0) / 11), 9)
            @test col(prob, :z) == fill(T(c / 11), 9)
            # the initialization solves in Float64 and rounds the solution once (in
            # Float64, to the solver's tolerance)
            if T === Float32
                @test col(prob, :yi) == fill(T(c / 11), 9)
            else
                @test col(prob, :yi) ≈ fill(c / 11, 9) rtol = 1.0e-12
            end
            @test prob.u0.model.m == [T(c / 11)]
            @test all(==(T(c / 11)), prob.u0.site.sv)
            @test payload(prob) === T(c / 11)
            # `remake(prob; u0 = op)` builds the same state, at this key and another
            @test rd_same(remake(prob; u0 = op).u0, prob.u0)
            @test rd_same(
                remake(prob; u0 = op, seed = 2).u0,
                PottsProblem(sys, op, (0, 1); seed = 2, T).u0
            )
            # a redraw at another key (`dr` again, from the state as built) equals a build
            # there: the drawn default reads the same Float64 values
            @test rd_same(
                remake(prob; seed = 2).u0, PottsProblem(sys, op, (0, 1); seed = 2, T).u0
            )
        end
        # negative controls, in Float32: each value differs from the value computed from
        # the raw parameters and rounded once (the constructor before D-401), so every case
        # separates the rules
        c, a = Float64(0.73f0), Float64(0.239f0)
        b, d = Float64(0.105f0), Float64(0.166f0)
        k0, g = Float64(Float32(0.73 / 7)), Float64.(Float32[0.33, 0.65])
        @test Float32(c / 11) != Float32(0.73 / 11)
        @test Float32(0.1 * a) != Float32(0.1 * 0.239)
        @test Float32(1 - b - d) != Float32(1 - 0.105 - 0.166)
        @test Float32(c / 13) != Float32(0.73 / 13) && Float32(c / 17) != Float32(0.73 / 17)
        @test all(Float32.(g ./ 3) .!= Float32.([0.33, 0.65] ./ 3))
        @test Float32(k0 / 11) != Float32(0.73 / 7 / 11)
        # Arithmetic among parameters also differs from Float32 math in every order it can
        # fold in (the constant first, either parameter first, or the parameters' sum
        # first), as the problems built before this rule's Float64 math computed it; the
        # literal is not made a Float32
        b32, d32 = 0.105f0, 0.166f0
        for f in (1 - b32 - d32, 1 - d32 - b32, 1 - (b32 + d32), (-b32 - d32) + 1)
            @test Float32(1 - b - d) != f
        end
        @test Float32(0.1 * a) != 0.1f0 * 0.239f0
    end
end

@testitem "random defaults: remake with another solver" setup = [
    RandomDefaultsSetup,
] tags = [:potts, :symbolic] begin
    @testset "random defaults: remake with another solver" begin
        sys = RandODE(; name = :ro)
        prob = PottsProblem(sys, rr_op(), (0, 3); seed = 1)
        for kw in (
                (; ode_solver = PottsDynamics.RK4()),
                (; solvers = [:s => PottsDynamics.RK4()]),
            )
            fresh = PottsProblem(sys, rr_op(), (0, 3); seed = 2, kw...)
            for q in (
                    remake(prob; seed = 2, kw...),
                    remake(prob; u0 = rr_op(), seed = 2, kw...),
                )
                @test rd_same(q.u0, fresh.u0)
                a = solve(q, SequentialCPM()).u[end]
                @test rd_same(a, solve(fresh, SequentialCPM()).u[end])
            end
        end
        # two solver groups: the ODE scratch columns are drawn again with their variables
        split = PottsProblem(
            sys, rr_op(), (0, 3); seed = 1, solvers = [:s => PottsDynamics.RK4()]
        )
        @test haskey(split.u0.cell, :s__ode) && haskey(split.u0.cell, :y__ode)
        r = remake(split; seed = 5)
        f5 = PottsProblem(
            sys, rr_op(), (0, 3); seed = 5, solvers = [:s => PottsDynamics.RK4()]
        )
        @test rd_same(r.u0, f5.u0)
        @test Array(r.u0.cell.s__ode) == Array(r.u0.cell.s) != Array(split.u0.cell.s)
        @test Array(r.u0.cell.y__ode) == Array(r.u0.cell.y)
    end
end

@testitem "random defaults: remake with another field solver" setup = [
    RandomDefaultsSetup, ImplicitSetup,
] tags = [:potts, :symbolic] begin
    @testset "random defaults: remake with another field solver" begin
        # `init = :steady` starts the field at its steady state (an at-init phase that a
        # plain `BackwardEuler` does not have): a remade problem at a new key with that
        # solver runs the remade functions' at-init phases, as a fresh build does
        @potts_model RandSteady begin
            @kinds medium A[frozen]
            @variables u(cell) = rand()
            @lattice Lattice((12, 10); boundary = Closed())
            @energy cells(A) => (volume - 4.0)^2
            @fields FsPDE.steady() (FsPDE.kA => kind == A)
            @sweep Metropolis(; temperature = 1.0)
        end
        op = fi_op((12, 10))
        sys = RandSteady(; name = :rs)
        prob = PottsProblem(sys, op, (0, 3); seed = 1, field_solver = BackwardEuler())
        start = BackwardEuler(; init = :steady)
        fresh = PottsProblem(sys, op, (0, 3); seed = 2, field_solver = start)
        # the steady start changes the field (the case is not vacuous)
        @test Array(fresh.u0.site.c) != Array(prob.u0.site.c)
        q = remake(prob; u0 = op, seed = 2, field_solver = start)
        @test rd_same(q.u0, fresh.u0)
        # without `u0`: the field put back as built, then the steady solve, as a new state
        @test rd_same(remake(prob; seed = 2, field_solver = start).u0, fresh.u0)
    end
end

@testitem "random defaults: a redraw with an integral and an energy snapshot" setup = [
    RandomDefaultsSetup,
] tags = [:potts, :symbolic] begin
    @testset "random defaults: a redraw with an integral and an energy snapshot" begin
        # the energy reads a population fold of the drawn column (its snapshot, D-041) and
        # an update reads a cell integral: both refreshed at init from the kept state
        @potts_model RDIntegral begin
            @kinds medium A B
            @variables begin
                u(cell) = rand()
                w(site) = position[1] / 24
                mass(cell) = 0.0
            end
            @lattice Lattice((24, 24))
            @energy cells => (volume - 16.0 * u / mean(u for c in cells))^2
            @after_mcs mass ~ integral(w) + u
            @sweep Metropolis(; temperature = 2.0)
        end
        sys = RDIntegral(; name = :ri)
        prob = PottsProblem(sys, rr_op(), (0, 4); seed = 1)
        fresh = PottsProblem(sys, rr_op(), (0, 4); seed = 2)
        q = remake(prob; seed = 2)
        @test Array(q.u0.cell.u) != Array(prob.u0.cell.u)
        @test rd_same(q.u0, fresh.u0)
        run(pr) = solve(pr, SequentialCPM()).u[end]
        @test rd_same(run(q), run(fresh))
    end
end

@testitem "random defaults: a redraw starts from the status words of a build" setup = [
    RandomDefaultsSetup,
] tags = [:potts, :symbolic] begin
    @testset "random defaults: a redraw starts from the status words of a build" begin
        # an energy snapshot (D-041) with a checked fold over the drawn column: `only`
        # fails at init (the status word's fold bit) at a key with two cells at 0, not at
        # a key with one; a redraw must not keep the old key's bit
        @potts_model RDOnly begin
            @kinds medium A[frozen]
            @variables flag(cell) = rand(0:2)
            @lattice Lattice((24, 24); boundary = Closed())
            @energy cells(A) => (volume - 9.0)^2 +
                1.0e-6 * only(volume for c in cells if flag == 0)
            @sweep Metropolis(; temperature = 1.0)
        end
        σ = zeros(Int32, 24, 24)
        for (c, (i, j)) in enumerate(Iterators.product(0:2, 0:1))
            x, y = 2 + 6i, 2 + 6j
            σ[x:(x + 2), y:(y + 2)] .= c
        end
        op = [ownership => σ, kind => fill(:A, 6)]
        sys = RDOnly(; name = :ro)
        build(seed) = PottsProblem(sys, op, (0, 2); seed)
        zeros_at(seed) = count(==(0), Array(build(seed).u0.cell.flag)[1:6])
        s1 = findfirst(s -> zeros_at(s) == 2, 1:200)
        s2 = findfirst(s -> zeros_at(s) == 1, 1:200)
        status(u) = Array(u.model[CorePotts.MODEL_STATUS])[1]
        p1, f2 = build(s1), build(s2)
        @test status(p1.u0) & CorePotts.STATUS_FOLD_SIZE != 0
        @test status(f2.u0) == 0
        q = remake(p1; seed = s2)
        @test status(q.u0) == 0
        @test rd_same(q.u0, f2.u0)
        a, b = solve(q, SequentialCPM()), solve(f2, SequentialCPM())
        @test Symbol(a.retcode) === Symbol(b.retcode) === :Success
        @test rd_same(a.u[end], b.u[end])
    end
end

@testitem "random defaults: a redraw runs the initialization as a build does" setup =
    [RandomDefaultsSetup, ImplicitSetup] tags = [:potts, :symbolic] begin
    using OrdinaryDiffEqTsit5: Tsit5
    const SII = PottsDynamics.SymbolicIndexingInterface
    # a discretization of `FsPDE.secrete()` on 24 × 24 sites (`Dt(c) ~ Δc - 0.2c + kA`, zero
    # flux); a masked model is refused under it
    struct SecreteFD <: PottsDynamics.SciMLBase.AbstractDiscretization end
    struct SecreteIndex
        ins::Vector{Symbol}
    end
    struct SecreteParams
        ins::Dict{Symbol, Any}
    end
    SII.is_variable(::SecreteIndex, s) = s === :c
    SII.variable_index(::SecreteIndex, s) = s === :c ? (1:576) : nothing
    SII.variable_symbols(::SecreteIndex) = [:c]
    SII.is_parameter(ix::SecreteIndex, s) = s in ix.ins
    SII.parameter_index(ix::SecreteIndex, s) = s in ix.ins ? s : nothing
    SII.parameter_symbols(ix::SecreteIndex) = ix.ins
    SII.is_independent_variable(::SecreteIndex, s) = s === :t
    SII.independent_variable_symbols(::SecreteIndex) = [:t]
    SII.is_observed(::SecreteIndex, s) = false
    SII.is_time_dependent(::SecreteIndex) = true
    SII.constant_structure(::SecreteIndex) = true
    SII.all_variable_symbols(::SecreteIndex) = [:c]
    SII.all_symbols(ix::SecreteIndex) = [:c; ix.ins; :t]
    SII.default_values(::SecreteIndex) = Dict()
    SII.parameter_values(p::SecreteParams, i::Symbol) = p.ins[i]
    SII.set_parameter!(p::SecreteParams, v, i::Symbol) = (p.ins[i] = copy(v); v)
    function secrete_rhs!(du, u, p, t)
        c, dc, k = reshape(u, 24, 24), reshape(du, 24, 24), reshape(p.ins[:kA], 24, 24)
        for j in 1:24, i in 1:24
            x = c[i, j]
            lap = (i > 1 ? c[i - 1, j] : x) + (i < 24 ? c[i + 1, j] : x) +
                (j > 1 ? c[i, j - 1] : x) + (j < 24 ? c[i, j + 1] : x) - 4x
            dc[i, j] = lap - 0.2x + k[i, j]
        end
        return nothing
    end
    function PottsDynamics.SciMLBase.discretize(
            ::PottsDynamics.ModelingToolkitBase.PDESystem, ::SecreteFD; inputs
        )
        ins = Dict{Symbol, Any}(Symbol(k) => copy(v) for (k, v) in inputs)
        ix = SecreteIndex(collect(keys(ins)))
        f = PottsDynamics.SciMLBase.ODEFunction{true}(secrete_rhs!; sys = ix)
        return PottsDynamics.SciMLBase.ODEProblem(
            f, zeros(576), (0.0, 1.0), SecreteParams(ins)
        )
    end
    # the message of an `ArgumentError` thrown by `f()`
    function arg_msg(f)
        return try
            f()
            "built"
        catch e
            e isa ArgumentError ? sprint(showerror, e) : "wrong exception $(typeof(e))"
        end
    end
    @testset "random defaults: a redraw runs the initialization as a build does" begin
        # six cells of kind A on the fields' lattice
        function six(dims, side, step)
            σ = zeros(Int32, dims)
            for (c, (i, j)) in enumerate(Iterators.product(0:2, 0:1))
                x, y = 2 + step * i, 2 + step * j
                σ[x:(x + side - 1), y:(y + side - 1)] .= c
            end
            return [ownership => σ, kind => fill(:A, 6)]
        end
        same_run(a, b) = rd_same(
            solve(a, SequentialCPM()).u[end], solve(b, SequentialCPM()).u[end]
        )
        # a steady start, with and without a field input that reads the drawn column
        @potts_model RDSteady begin
            @structural_parameters reads = true
            @kinds medium A[frozen]
            @variables u(cell) = rand()
            @lattice Lattice((12, 10); boundary = Closed())
            @energy cells(A) => (volume - 4.0)^2
            if reads
                @fields FsPDE.steady() (FsPDE.kA => u[owner] > 0.5)
            else
                @fields FsPDE.steady() (FsPDE.kA => kind == A)
            end
            @sweep Metropolis(; temperature = 1.0)
        end
        op = six((12, 10), 2, 4)
        start = BackwardEuler(; init = :steady)
        plain = BackwardEuler()
        for reads in (true, false)
            sys = RDSteady(; name = :rs, reads)
            bs(seed; replica = 0, field_solver = start) = PottsProblem(
                sys, op, (0, 3); seed, replica, field_solver
            )
            prob = bs(1)
            @test rd_same(remake(prob; seed = 2).u0, bs(2).u0)
            # a problem remade with `u0 = op` keeps its own built state for a redraw
            r = remake(remake(prob; u0 = op); seed = 2)
            @test rd_same(r.u0, bs(2).u0)
            @test same_run(r, bs(2))
            @test rd_same(remake(prob; replica = 2).u0, bs(1; replica = 2).u0)
            # the steady start dropped or added by the remade solver
            @test Array(bs(2).u0.site.c) != Array(bs(2; field_solver = plain).u0.site.c)
            @test rd_same(
                remake(prob; seed = 2, field_solver = plain).u0,
                bs(2; field_solver = plain).u0
            )
            @test rd_same(
                remake(bs(1; field_solver = plain); seed = 2, field_solver = start).u0,
                bs(2).u0
            )
        end
        # a masked condition (`c ~ masked(kA, 1.0)`) whose input reads the drawn column, and
        # controls: the input reads no drawn column, or the field has no masked condition
        @potts_model RDMasked begin
            @structural_parameters case = :mask
            @kinds medium A[frozen]
            @variables u(cell) = rand()
            @lattice Lattice((24, 24); boundary = Closed())
            @energy cells(A) => (volume - 4.0)^2
            if case === :mask
                @fields FsPDE.move() (FsPDE.kA => u[owner] > 0.5)
            elseif case === :kind
                @fields FsPDE.move() (FsPDE.kA => kind == A)
            else
                @fields FsPDE.secrete() (FsPDE.kA => u[owner] > 0.5)
            end
            @sweep Metropolis(; temperature = 1.0)
        end
        opm = six((24, 24), 3, 6)
        ee = ExplicitEuler()
        bm(case, seed; replica = 0, field_solver = ee) = PottsProblem(
            RDMasked(; name = :rm, case), opm, (0, 3); seed, replica, field_solver
        )
        # the masked sites differ between the keys (the `:mask` case is not vacuous)
        @test Array(bm(:mask, 1).u0.site.c) != Array(bm(:mask, 2).u0.site.c)
        for case in (:mask, :kind, :secrete)
            p1, p2 = bm(case, 1), bm(case, 2)
            q = remake(p1; seed = 2)
            @test Array(q.u0.cell.u) != Array(p1.u0.cell.u)
            @test rd_same(q.u0, p2.u0)
            @test same_run(q, p2)
        end
        # a problem remade with `u0 = op` keeps its own built state for a redraw; a chain of
        # redraws with a run between them
        pm = bm(:mask, 1)
        r = remake(remake(pm; u0 = opm); seed = 2)
        @test rd_same(r.u0, bm(:mask, 2).u0)
        @test same_run(r, bm(:mask, 2))
        q = remake(pm; seed = 2)
        solve(q, SequentialCPM())
        r = remake(q; seed = 3)
        @test rd_same(r.u0, bm(:mask, 3).u0)
        @test same_run(r, bm(:mask, 3))
        # the default ensemble (a replica per trajectory) of the masked, drawn model
        ens = solve(
            EnsembleProblem(bm(:mask, 1)), SequentialCPM(), EnsembleSerial();
            trajectories = 3
        )
        for s in ens.u
            @test rd_same(s.prob.u0, bm(:mask, 1; replica = s.prob.replica).u0)
        end
        @test length(unique(Array(s.prob.u0.site.c) for s in ens.u)) == 3
        # new functions: another field solver; a discretization, for the unmasked
        # `:secrete` case (its input reads the drawn column)
        be = BackwardEuler()
        q = remake(bm(:mask, 1); seed = 2, field_solver = be)
        @test rd_same(q.u0, bm(:mask, 2; field_solver = be).u0)
        bd(seed) = PottsProblem(
            RDMasked(; name = :rm, case = :secrete), opm, (0, 3); seed,
            discretization = SecreteFD(), field_solver = Tsit5()
        )
        @test !rd_same(bd(1).u0, bd(2).u0)
        q = remake(
            bm(:secrete, 1); seed = 2, discretization = SecreteFD(), field_solver = Tsit5()
        )
        @test rd_same(q.u0, bd(2).u0)
        # (the remade problem is on the discretized route: an unmasked model builds the
        # same state on both routes, its functions differ)
        @test q.f.fingerprint == bd(2).f.fingerprint != bm(:secrete, 2).f.fingerprint
        # a discretization is refused for a masked model (its problem would not apply the
        # masked condition at init)
        @test occursin(
            "masked conditions on `c`",
            arg_msg(
                () -> PottsProblem(
                    RDMasked(; name = :rm, case = :kind), opm, (0, 3); seed = 2,
                    discretization = SecreteFD(), field_solver = Tsit5()
                )
            )
        )
        @test occursin(
            "masked conditions on `c`",
            arg_msg(
                () -> remake(
                    bm(:kind, 1); seed = 2, discretization = SecreteFD(),
                    field_solver = Tsit5()
                )
            )
        )
        # masked conditions that read a parameter, each other or an aux field: a clamp run
        # again on a clamped state differs from one run on the built state
        @potts_model RDClamp begin
            @structural_parameters case = :tmask
            @kinds medium A[frozen]
            @variables q(cell) = rand()
            @lattice Lattice((24, 24); boundary = Closed())
            @energy cells(A) => (volume - 4.0)^2
            if case === :tmask
                @fields FsPDE.tmask() (FsPDE.kA => kind == A)
            elseif case === :mutual
                @fields FsPDE.mutual() (FsPDE.kA => kind == A)
            else
                @fields FsPDE.auxmask() (FsPDE.kA => kind == A)
            end
            @sweep Metropolis(; temperature = 1.0)
        end
        bc(case, seed, o = opm) = PottsProblem(
            RDClamp(; name = :rc, case), o, (0, 3); seed, field_solver = ee
        )
        # `t >= t_on` at `t_on = 0` clamps every site; remade with `t_on = 5`, none
        p1 = bc(:tmask, 1)
        f2 = bc(:tmask, 2, [opm; :t_on => 5.0])
        @test Array(p1.u0.site.c) != Array(f2.u0.site.c)
        @test rd_same(remake(p1; seed = 2, p = [:t_on => 5.0]).u0, f2.u0)
        for case in (:mutual, :aux)
            p1 = bc(case, 1)
            @test rd_same(remake(p1; seed = 2).u0, bc(case, 2).u0)
        end
        # the masked refusal comes before the aux-field one
        @test occursin(
            "masked conditions on `c`",
            arg_msg(
                () -> PottsProblem(
                    RDClamp(; name = :rc, case = :aux), opm, (0, 3);
                    discretization = SecreteFD(), field_solver = Tsit5()
                )
            )
        )
        # a discretization's refusal names every masked field (`u` and `w` mask each other)
        @test occursin(
            "masked conditions on `u`, `w`",
            arg_msg(
                () -> PottsProblem(
                    RDClamp(; name = :rc, case = :mutual), opm, (0, 3);
                    discretization = SecreteFD(), field_solver = Tsit5()
                )
            )
        )
        # `prob.drawn` lists the drawn columns; no site arrays kept without a drawn column
        @test p1.drawn == [:q] && sprint(show, p1.drawn) == sprint(show, [:q])
        given = bc(:aux, 1, [opm; :q => fill(0.7, 6)])
        @test isempty(given.drawn) && given.drawn.pre === nothing
    end
end

@testitem "random defaults: kind tables, id and vector variables" setup = [
    RandomDefaultsSetup,
] tags = [:potts, :symbolic] begin
    @testset "random defaults: kind tables, id and vector variables" begin
        sys = RandReads(; name = :rr)
        kinds = [1, 2, 1, 2, 1, 2, 1, 2, 1]
        prob = PottsProblem(sys, rr_op(; kinds), (0, 2); seed = 3)
        u0 = prob.u0
        g = [0.0, 2.0, 5.0]                        # medium first
        @test Array(u0.cell.v)[1:9] ==
            [g[kinds[c] + 1] * rd_u(:v, c, 0; seed = 3) for c in 1:9]
        @test Array(u0.cell.q)[1:9] == [c + rd_u(:q, c, 0; seed = 3) for c in 1:9]
        # a vector variable: each component its own stream, its draws numbered within the
        # default
        @test Array(u0.cell.pv_1)[1:9] == [rd_u(:pv_1, c, 0; seed = 3) for c in 1:9]
        @test Array(u0.cell.pv_2)[1:9] == [2rd_u(:pv_2, c, 1; seed = 3) for c in 1:9]
        @test prob.drawn == [:v, :q, :pv_1, :pv_2]
        # a kind table changed with the key: drawn with the new table
        q = remake(prob; p = [:g => [0.0, 3.0, 5.0]], seed = 4)
        fresh = PottsProblem(sys, [rr_op(; kinds); :g => [0.0, 3.0, 5.0]], (0, 2); seed = 4)
        @test rd_same(q.u0, fresh.u0)
        # the host functions' cache drops the entries of dead models when it inserts
        dead = (UInt(0), :drawn, :gone)
        PottsDynamics._HOST_DEFAULT_CACHE[dead] = (WeakRef(nothing), nothing)
        PottsProblem(RandReads(; name = :rr2), rr_op(; kinds), (0, 2))
        @test !haskey(PottsDynamics._HOST_DEFAULT_CACHE, dead)
    end
end

@testitem "random defaults: remake semantics" setup = [
    RandomDefaultsSetup,
] tags = [:potts, :symbolic] begin
    @testset "random defaults: remake semantics" begin
        sys = RandRemake(; name = :rr)
        prob = PottsProblem(sys, rr_op(), (0, 4); seed = 1)
        # `u0 = nothing` or `missing` is no `u0`: the drawn columns are drawn again
        for none in (nothing, missing)
            q = remake(prob; u0 = none, seed = 7)
            @test q.drawn == prob.drawn
            @test rd_same(q.u0, PottsProblem(sys, rr_op(), (0, 4); seed = 7).u0)
        end
        # a remade problem owns its list
        @test remake(prob; seed = 7).drawn !== prob.drawn
        # `p` with the key: the drawn columns at the new `p`; the other columns keep their
        # values (`w = 2c0` is not evaluated again)
        q = remake(prob; p = [:pp => 0.9, :c0 => 5.0], seed = 2)
        fresh = PottsProblem(sys, [rr_op(); :pp => 0.9], (0, 4); seed = 2)
        @test Array(q.u0.cell.clock) == Array(fresh.u0.cell.clock)
        @test all(==(6.0), Array(q.u0.cell.w)[1:9])
        # a parameter in a remake's operating point: equal to the remade problem's,
        # accepted; another value, refused naming `p = …`
        @test rd_same(remake(prob; u0 = [rr_op(); :pp => 0.5]).u0, prob.u0)
        @test rd_same(
            remake(prob; u0 = [rr_op(); :pp => 0.3], p = [:pp => 0.3]).u0,
            PottsProblem(sys, [rr_op(); :pp => 0.3], (0, 4); seed = 1).u0
        )
        @test_throws "p = [:pp => …]" remake(prob; u0 = [rr_op(); :pp => 0.3])
        @test_throws ArgumentError remake(prob; u0 = [rr_op(); :c0 => 4.0], seed = 3)
        # the remade problem's `solve` keywords reach the at-init phases, which check the
        # tolerances (a redraw and a new state alike)
        @test_throws "abstol" PottsProblem(sys, rr_op(), (0, 4); seed = 2, abstol = -1.0)
        @test_throws "abstol" remake(prob; seed = 2, abstol = -1.0)
        @test_throws "abstol" remake(prob; u0 = rr_op(), abstol = -1.0)
        # a state given in place: edits to a drawn column are kept
        st = deepcopy(prob.u0)
        st.cell.u[1:9] .= 0.25
        @test Array(remake(prob; u0 = st, seed = 2).u0.cell.u)[1:9] == fill(0.25, 9)
        # a problem from the low-level constructor keeps no built state to redraw from
        low = CorePotts.PottsProblem(
            prob.f, prob.u0, prob.lattice, prob.tspan, prob.p; seed = 1, drawn = [:u]
        )
        @test low.drawn == [:u]
        @test_throws "holds no state from before" remake(low; seed = 2)
    end
end

@testitem "random defaults: threaded ensembles" setup = [
    RandomDefaultsSetup,
] tags = [:multithreaded] begin
    Threads.nthreads() >= 4 ||
        error("This testitem requires at least 4 Julia threads (julia -t 4)")
    @testset "random defaults: threaded ensembles" begin
        sys = RandRemake(; name = :rr)
        prob = PottsProblem(sys, rr_op(), (0, 2); seed = 1)
        vs = PottsDynamics._p(getfield(prob.f.sys.csys, :sys), :variables)
        host(x) = PottsDynamics._HOST_DEFAULT_CACHE[(objectid(vs), :drawn, x)][2]
        before = (host(:clock), host(:u))
        n = 4 * Threads.nthreads()
        ens = solve(
            EnsembleProblem(prob), SequentialCPM(), EnsembleThreads(); trajectories = n
        )
        for i in 1:n
            fresh = PottsProblem(sys, rr_op(), (0, 2); seed = 1, replica = i)
            @test rd_same(ens.u[i].prob.u0, fresh.u0)
            @test rd_same(ens.u[i].u[end], solve(fresh, SequentialCPM()).u[end])
        end
        # each column's host function is built once per model
        @test (host(:clock), host(:u)) === before
    end
end

@testitem "random and position defaults: refusals" setup = [RandomDefaultsSetup] tags = [
    :potts, :symbolic,
] begin
    @testset "random and position defaults: refusals" begin
        @potts_model RDBad begin
            @structural_parameters case = :site
            @kinds medium A B
            @parameters k = 1.0
            @variables begin
                s(site) = case === :site ? rand() : 0.0
                m(model) = case === :model ? rand() : 0.0
                cp(cell) = case === :cellpos ? position[1] : 0.0
                f(field) = case === :field ? position[1] : 0.0
                cv(cell) = case === :reads ? volume * rand() : 0.0
                s0(site) = 1.0
                s1(site) = case === :sitereads ? position[1] + s0 : 0.0
                sc(site) = case === :clear ? position[1] : 0.0,
                    [clear_on_ownership_change = true]
                iu(cell) = case === :init ? rand() : k
                # a draw numbered among the model's (not made by the default's `rand()`)
                ru(cell) = case === :rule ?
                    PottsDynamics.random_uniform(PottsDynamics.Symbolics.Num(3)) : 0.0
                iy(cell)
            end
            @lattice Lattice((16, 16))
            @energy cells => (volume - 16.0)^2
            @initialization_equations iy ~ iu + 1
            @sweep Metropolis(; temperature = 1.0)
        end
        bad(case) = () -> mtkcompile(RDBad(; name = :b, case))
        @test mtkcompile(RDBad(; name = :b, case = :none)) isa
            PottsDynamics.CompiledPottsSystem
        @test rd_compile_error(bad(:site), "only a cell variable's default may draw")
        @test rd_compile_error(bad(:model), "only a cell variable's default may draw")
        @test rd_compile_error(bad(:cellpos), "only a site variable's default may read it")
        @test rd_compile_error(bad(:field), "only a site variable's default may read it")
        @test rd_compile_error(bad(:reads), "reads `volume`")
        @test rd_compile_error(bad(:sitereads), "reads `s0`")
        @test rd_compile_error(bad(:clear), "cleared on ownership change")
        @test rd_compile_error(bad(:init), "@initialization_equations read `iu`")
        @test rd_compile_error(bad(:rule), "reads a draw numbered among the model's")
        # read through the rate of a `D(x)` or through an algebraic variable
        @potts_model RDInitRate begin
            @structural_parameters case = :none
            @kinds medium A
            @variables begin
                du(cell) = case === :none ? 0.5 : rand()
                x(cell) = 1.0
                al(cell)
                iy(cell)
            end
            @lattice Lattice((16, 16))
            @energy cells => (volume - 16.0)^2
            @equations begin
                D(x) ~ -du * x
                al ~ 2du
            end
            if case === :alg
                @initialization_equations iy ~ al
            else
                @initialization_equations iy ~ D(x)
            end
            @sweep Metropolis(; temperature = 1.0)
        end
        # an operating-point value of an algebraic variable (D-170) whose definition reads
        # a drawn variable (through another algebraic variable): refused at build time
        @potts_model RDAlgebraic begin
            @kinds medium A
            @variables begin
                du(cell) = rand()
                k(cell)                                 # solved for from `a2`'s value
                a1(cell)
                a2(cell)
            end
            @lattice Lattice((16, 16))
            @energy cells => (volume - 16.0)^2
            @equations begin
                a1 ~ du + k
                a2 ~ 2a1
            end
            @sweep Metropolis(; temperature = 1.0)
        end
        σa = zeros(Int32, 16, 16)
        σa[3:6, 3:6] .= 1
        alg = RDAlgebraic(; name = :al)
        @test_throws "algebraic variable `a2`" PottsProblem(
            alg, [ownership => σa, :a2 => 4.0], (0, 1)
        )
        @test_throws "reads `du`" PottsProblem(alg, [ownership => σa, :a2 => 4.0], (0, 1))
        pa = PottsProblem(alg, [ownership => σa], (0, 1))
        @test_throws "algebraic variable `a2`" remake(
            pa; u0 = [ownership => σa, :a2 => 4.0]
        )
        # negative controls: `du` given (nothing drawn), and no algebraic value given
        q = PottsProblem(alg, [ownership => σa, :a2 => 4.0, :du => 0.5], (0, 1))
        @test q.drawn == Symbol[] && Array(q.u0.cell.k)[1] ≈ 1.5
        @test pa.drawn == [:du]
        # `NoInit()` solves nothing: the value is kept, at every key, and not refused
        ni = PottsProblem(
            alg, [ownership => σa, :a2 => 4.0], (0, 1);
            initializealg = PottsDynamics.SciMLBase.NoInit()
        )
        @test ni.drawn == [:du]
        @test rd_same(
            remake(ni; seed = 2).u0, PottsProblem(
                alg, [ownership => σa, :a2 => 4.0], (0, 1); seed = 2,
                initializealg = PottsDynamics.SciMLBase.NoInit()
            ).u0
        )
        rate(case) = () -> mtkcompile(RDInitRate(; name = :ir, case))
        @test mtkcompile(RDInitRate(; name = :ir)) isa PottsDynamics.CompiledPottsSystem
        @test rd_compile_error(rate(:rate), "@initialization_equations read `du`")
        @test rd_compile_error(rate(:alg), "@initialization_equations read `du`")
        # a reference takes a cell number
        @potts_model RDCellRef begin
            @kinds medium A
            @variables partner(cell)::CellRef = rand(0:2)
            @lattice Lattice((16, 16))
            @energy cells => (volume - 16.0)^2
            @sweep Metropolis(; temperature = 1.0)
        end
        @test_throws "a `CellRef` defaults to a cell id or 0" RDCellRef(; name = :r)
        # `randn()`: refused where the default is written
        @potts_model RDRandn begin
            @kinds medium A
            @variables g(cell) = randn()
            @lattice Lattice((16, 16))
            @energy cells => (volume - 16.0)^2
            @sweep Metropolis(; temperature = 1.0)
        end
        @test_throws "`randn()` is not available in a variable's default" RDRandn(;
            name = :g
        )
        # a model that makes cells during a run: refused, naming 0.6
        @potts_model RDCreate begin
            @kinds medium A B
            @variables begin
                cu(cell) = rand()
            end
            @lattice Lattice((16, 16))
            @energy cells => (volume - 16.0)^2
            @create B when = mcs == 2, at = Sphere((8.0, 8.0), 2.5)
            @sweep Metropolis(; temperature = 1.0)
        end
        @test rd_compile_error(() -> mtkcompile(RDCreate(; name = :c)), "planned for 0.6")
        @test rd_compile_error(() -> mtkcompile(RDCreate(; name = :c)), "@create")
        @potts_model RDConvert begin
            @kinds medium cytoplasm lamellipodium
            @variables begin
                sub(site) = 0.0
                cu(cell) = rand()
            end
            @lattice Lattice((24, 24); boundary = Closed(), neighborhood = Moore(1))
            @energy cells => (volume - 16.0)^2
            @convert_sites protrusion clusters(cytoplasm) begin
                to = sibling(lamellipodium)
                at = sub > 0.5
                p = 0.0
            end
            @sweep Metropolis(; temperature = 1.0)
        end
        @test rd_compile_error(() -> mtkcompile(RDConvert(; name = :v)), "@convert_sites")
        # a random default read through a reference: a dead referent has no value
        @potts_model RDRef begin
            @kinds medium A
            @variables begin
                ru(cell) = rand()
                partner(cell)::CellRef
                y(cell) = 0.0
            end
            @lattice Lattice((16, 16))
            @energy cells => (volume - 16.0)^2
            @after_mcs y ~ ru[partner]
            @sweep Metropolis(; temperature = 1.0)
        end
        σ = zeros(Int32, 16, 16)
        σ[3:6, 3:6] .= 1
        σ[9:12, 9:12] .= 2
        @test rd_compile_error(
            () -> PottsProblem(
                RDRef(; name = :r), [ownership => σ, :partner => [2, 1]], (0, 1)
            ), "drawn once per cell"
        )
    end
end

@testitem "random cell defaults on the device" setup = [RandomDefaultsSetup] tags = [
    :potts, :gpu, :device,
] begin
    @testset "random cell defaults on the device" begin
        backend = PottsDevices.device_backend()
        sys = RandRemake(; name = :rr)
        prob = PottsProblem(sys, rr_op(), (0, 3); seed = 6, T = Float32)
        integ = init(prob, CheckerboardCPM(); backend)
        for x in (:clock, :u)
            @test Array(getproperty(integ.state.cell, x)) ==
                Array(getproperty(prob.u0.cell, x))
        end
        cpu = PottsProblem(sys, rr_op(), (0, 3); seed = 6)
        @test Array(prob.u0.cell.clock) == Float32.(Array(cpu.u0.cell.clock))
        @test Symbol(solve(prob, CheckerboardCPM(); backend).retcode) === :Success
    end
end
