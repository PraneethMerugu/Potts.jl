# The picking folds `argmax` and `only` and the variance `var`, over cells and over a
# relation around a site: each checked against Julia's own fold on random states, on the
# CPU (Float64 and Float32) and on the device (Float32), with negative controls for the tie
# rule and the status word.

@testsetup module SmallFoldsSetup
using Potts, Test, StableRNGs, Statistics
using Potts: CorePotts
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))

# Folds over the cells of kind A (several) and B (one); `istop` and `bw` are cell updates,
# so their folds are computed once per MCS into model slots
@potts_model SFCells begin
    @kinds medium A B
    @variables begin
        w(cell) = 0.0
        istop(cell) = 0.0
        bw(cell) = 0.0
        top(model) = 0.0
        topw(model) = 0.0
        topf(model) = 0.0
        one_b(model) = 0.0
        one_bw(model) = 0.0
        vA(model) = 0.0
        vA0(model) = 0.0
    end
    @lattice Lattice((24, 24); boundary = Closed(), neighborhood = Moore(1))
    @energy cells(A, B) => 50.0 * (volume - 9)^2
    @after_mcs begin
        top ~ argmax(w for c in cells(A))
        topw ~ w[argmax(w for c in cells(A))]
        topf ~ argmax(c -> w[c], cells(A))
        one_b ~ only(cells(B))
        one_bw ~ only(w for c in cells(B))
        vA ~ var(w for c in cells(A))
        vA0 ~ var(w for c in cells(A); corrected = false)
        istop ~ id == argmax(w for c in cells(A))
        bw ~ w[only(cells(B))] + var(w for c in cells(A))
    end
    @sweep Metropolis(; temperature = 0.1)
end

# Folds over the Moore neighbors of each site: `y` has ties, `z` none
@potts_model SFSites begin
    @kinds medium A
    @variables begin
        y(site) = 0.0
        z(site) = 0.0
        gtop(site) = 0.0
        gvar(site) = 0.0
        gvar0(site) = 0.0
        zmax(site) = 0.0
        gonly(site) = 0.0
    end
    @lattice Lattice((16, 16); boundary = Closed(), neighborhood = Moore(1))
    @energy cells(A) => 50.0 * (volume - 9)^2
    @after_mcs begin
        gtop ~ argmax(y[n] for n in Moore(1)(site))
        gvar ~ var(z[n] for n in Moore(1)(site))
        gvar0 ~ var(z[n] for n in Moore(1)(site); corrected = false)
        zmax ~ maximum(z[n] for n in Moore(1)(site))
        gonly ~ only(n for n in Moore(1)(site) if z[n] >= zmax)
    end
    @sweep Metropolis(; temperature = 0.1)
end

# A 4 × 4 grid of 3 × 3 cells: kinds A but for one B, and integer weights in 1:4 (ties)
function sf_cells_state(rng)
    σ = zeros(Int32, 24, 24)
    n = 0
    for i in 0:3, j in 0:3
        n += 1
        σ[(2 + 5i):(4 + 5i), (2 + 5j):(4 + 5j)] .= n
    end
    b = rand(rng, 1:n)
    kinds = [i == b ? :B : :A for i in 1:n]
    return [ownership => σ, kind => kinds, :w => Float64.(rand(rng, 1:4, n))]
end

function sf_sites_state(rng)
    σ = zeros(Int32, 16, 16)
    σ[3:5, 3:5] .= 1
    return [
        ownership => σ, kind => [:A],
        :y => Float64.(rand(rng, 1:3, 16, 16)), :z => rand(rng, 16, 16),
    ]
end

# Julia's folds over the final state of a `SFCells` run
function sf_cells_oracle(u)
    vol, w = Array(u.cell.volume), Array(u.cell.w)
    kinds = Array(u.cell.kind)
    A = [c for c in eachindex(vol) if vol[c] > 0 && kinds[c] == 1]
    B = [c for c in eachindex(vol) if vol[c] > 0 && kinds[c] == 2]
    top = argmax(c -> w[c], A)
    # the wrong tie rule: the last maximal cell
    last = A[findlast(==(maximum(w[A])), w[A])]
    return (;
        top, last, b = only(B), wb = w[only(B)], v = var(w[A]),
        v0 = var(w[A]; corrected = false),
    )
end

# The Moore neighbors of each site inside the lattice, in the relation's offset order
function sf_neighbors(prob)
    dims = size(prob.lattice)
    L = LinearIndices(dims)
    offs = CorePotts.relation(Moore(1), prob.lattice).offsets
    return [
        [
            L[i + a, j + b] for (a, b) in offs
                if 1 <= i + a <= dims[1] && 1 <= j + b <= dims[2]
        ] for i in 1:dims[1], j in 1:dims[2]
    ]
end

function sf_sites_oracle(u, nb)
    y, z = Array(u.site.y), Array(u.site.z)
    gtop = [argmax(s -> y[s], ns) for ns in nb]
    last = [ns[findlast(==(maximum(y[ns])), y[ns])] for ns in nb]
    gvar = [var(z[ns]) for ns in nb]
    gvar0 = [var(z[ns]; corrected = false) for ns in nb]
    gonly = [only(filter(s -> z[s] >= maximum(z[ns]), ns)) for ns in nb]
    return (; gtop, last, gvar, gvar0, gonly)
end

# Check one `SFCells` run against the oracle; `tol` for the variances
function sf_check_cells(u, tol)
    o = sf_cells_oracle(u)
    m(k) = Array(getfield(u.model, k))[1]
    @test m(:top) == o.top == m(:topf)
    @test m(:topw) == Array(u.cell.w)[o.top]
    @test m(:one_b) == o.b && m(:one_bw) == o.wb
    @test m(:vA) ≈ o.v rtol = tol
    @test m(:vA0) ≈ o.v0 rtol = tol
    alive = findall(>(0), Array(u.cell.volume))
    @test findall(==(1), Array(u.cell.istop)[alive]) == [findfirst(==(o.top), alive)]
    @test all(≈(o.wb + o.v; rtol = tol), Array(u.cell.bw)[alive])
    return o
end

function sf_check_sites(u, nb, tol)
    o = sf_sites_oracle(u, nb)
    @test Array(u.site.gtop) == o.gtop
    @test Array(u.site.gonly) == o.gonly
    @test all(isapprox.(Array(u.site.gvar), o.gvar; rtol = tol))
    @test all(isapprox.(Array(u.site.gvar0), o.gvar0; rtol = tol))
    return o
end

# A model whose one model update is `r ~ ex`, over kinds A, B and an absent C; `section`
# replaces the update
function sf_fail_system(ex; section = :(@after_mcs r ~ $ex))
    m = Module()
    Core.eval(m, :(using Potts))
    return mtkcompile(
        Core.eval(
            m, quote
                @potts_model SFFail begin
                    @kinds medium A B C
                    @variables begin
                        w(cell) = 0.0
                        r(model) = -1.0
                    end
                    @lattice Lattice((24, 24); boundary = Closed(), neighborhood = Moore(1))
                    @energy cells(A, B) => 50.0 * (volume - 9)^2
                    $section
                    @sweep Metropolis(; temperature = 0.1)
                end
                SFFail(; name = :f)
            end
        )
    )
end

"""The error `f()` throws, unwrapping `LoadError`s."""
function sf_error(f)
    try
        f()
    catch e
        while e isa LoadError
            e = e.error
        end
        return e
    end
    return nothing
end
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "argmax, only and var over cells match Julia's folds" setup = [
    SmallFoldsSetup,
] tags = [:potts, :small_folds] begin
    @testset "argmax, only and var over cells match Julia's folds" begin
        sys = mtkcompile(SFCells(; name = :sf))
        rng = StableRNG(7)
        ties = 0
        for case in 1:6
            op = sf_cells_state(rng)
            for (T, alg, tol) in (
                    (Float64, SequentialCPM(), 1.0e-12),
                    (Float32, CheckerboardCPM(), 1.0e-5),
                )
                sol = solve(PottsProblem(sys, op, (0, 1); T, seed = case), alg)
                @test Symbol(sol.retcode) === :Success
                o = sf_check_cells(sol.u[end], tol)
                ties += o.top != o.last
            end
        end
        # negative control: the last-maximum rule disagrees on these states
        @test ties > 0
    end
end

@testitem "argmax, only and var over a relation match Julia's folds" setup = [
    SmallFoldsSetup,
] tags = [:potts, :small_folds] begin
    @testset "argmax, only and var over a relation match Julia's folds" begin
        sys = mtkcompile(SFSites(; name = :ss))
        rng = StableRNG(11)
        for case in 1:3
            op = sf_sites_state(rng)
            for (T, alg, tol) in (
                    (Float64, SequentialCPM(), 1.0e-12),
                    (Float32, CheckerboardCPM(), 1.0e-4),
                )
                prob = PottsProblem(sys, op, (0, 1); T, seed = case)
                sol = solve(prob, alg)
                @test Symbol(sol.retcode) === :Success
                nb = sf_neighbors(prob)
                o = sf_check_sites(sol.u[end], nb, tol)
                # negative control: the last-maximum rule disagrees at some sites
                @test o.gtop != o.last
            end
        end
    end
end

@testitem "only and argmax set the status word instead of throwing" setup = [
    SmallFoldsSetup,
] tags = [:potts, :small_folds] begin
    @testset "only and argmax set the status word instead of throwing" begin
        op = sf_cells_state(StableRNG(3))
        for (ex, ok) in (
                (:(only(cells(A))), false), (:(only(c for c in cells(B))), true),
                (:(only(w for c in cells(C))), false),
                (:(argmax(w for c in cells(C))), false),
                (:(w[argmax(w for c in cells(C))] - 5), false),
                (:(argmax(w for c in cells(A, B))), true),
            )
            prob = PottsProblem(sf_fail_system(ex), op, (0, 1))
            sol = ok ? solve(prob, SequentialCPM()) :
                (@test_logs (:warn,) match_mode = :any solve(prob, SequentialCPM()))
            u = sol.u[end]
            @test (Symbol(sol.retcode) === :Success) == ok
            @test haskey(u.model, CorePotts.MODEL_STATUS)
            st = Array(u.model[CorePotts.MODEL_STATUS])[1]
            @test (st & CorePotts.STATUS_FOLD_SIZE != 0) == !ok
            # a failed fold reads 0 (no cell); a reference to no cell reads the medium's 0
            shifted = ex.head === :call && ex.args[1] === :-
            ok || @test Array(u.model.r)[1] == (shifted ? -5 : 0)
        end
        # a model without such folds has no status word
        u0 = PottsProblem(sf_fail_system(:(sum(w for c in cells(A)))), op, (0, 1)).u0
        @test !haskey(u0.model, CorePotts.MODEL_STATUS)
        # in a drive, inside the sweep: the source has several neighbors
        for (ex, ok) in ((:(only(n for n in Moore(1)(source))), false), (:source, true))
            section = :(@drive copy => 0.1 * w[owner[$ex]])
            prob = PottsProblem(sf_fail_system(nothing; section), op, (0, 1))
            for alg in (SequentialCPM(), CheckerboardCPM())
                sol = ok ? solve(prob, alg) :
                    (@test_logs (:warn,) match_mode = :any solve(prob, alg))
                @test (Symbol(sol.retcode) === :Success) == ok
            end
        end
    end
end

@testitem "var is Welford's: stable in Float32, generic over Duals" setup = [
    SmallFoldsSetup,
] tags = [:potts, :small_folds] begin
    using ForwardDiff: ForwardDiff
    @testset "var is Welford's: stable in Float32, generic over Duals" begin
        rng = StableRNG(5)
        for _ in 1:20
            x = 1.0e4 .+ randn(rng, rand(rng, 2:40))
            ref = var(x)
            @test Potts.DSL.var(Float32.(x)) ≈ var(Float32.(x)) rtol = 1.0e-3
            @test Potts.DSL.var(x) ≈ ref rtol = 1.0e-10
            @test Potts.DSL.var(x; corrected = false) ≈ var(x; corrected = false) rtol =
                1.0e-10
            # d/dt var((1 + t) x) at t = 0 is 2 var(x)
            d = Potts.DSL.var(ForwardDiff.Dual.(x, x))
            @test ForwardDiff.value(d) ≈ ref rtol = 1.0e-10
            @test ForwardDiff.partials(d, 1) ≈ 2ref rtol = 1.0e-8
        end
        @test isnan(Potts.DSL.var([1.0])) && Potts.DSL.var([1.0]; corrected = false) == 0
        @test isnan(Potts.DSL.var(Float64[]; corrected = false))
        @test nameof(Potts.DSL.var) === :var
    end
end

@testitem "fold keywords and domains are checked when the model is built" setup = [
    SmallFoldsSetup,
] tags = [:potts, :small_folds] begin
    @testset "fold keywords and domains are checked when the model is built" begin
        m = Module()
        Core.eval(m, :(using Potts))
        model(ex) = Core.eval(
            m, quote
                @potts_model SFBad begin
                    @kinds medium A
                    @variables begin
                        w(cell) = 0.0
                        y(site) = 0.0
                        r(model) = 0.0
                        g(site) = 0.0
                    end
                    @lattice Lattice((8, 8); boundary = Closed(), neighborhood = Moore(1))
                    @energy cells(A) => (volume - 9)^2
                    @after_mcs $ex
                    @sweep Metropolis(; temperature = 1.0)
                end
                SFBad(; name = :b)
            end
        )
        e = sf_error(() -> model(:(r ~ var(w for c in cells(A); mean = 0.0))))
        @test e isa ArgumentError && occursin("corrected", sprint(showerror, e))
        e = sf_error(() -> model(:(g ~ argmax(y[n] for n in Moore(1)(site); init = 0.0))))
        @test e isa ArgumentError && occursin("no keywords", sprint(showerror, e))
        e = sf_error(() -> model(:(r ~ var(w for c in cells(A); corrected = 1))))
        @test e isa ArgumentError && occursin("corrected", sprint(showerror, e))
        # negative control: the valid keyword builds
        @test sf_error(() -> model(:(r ~ var(w for c in cells(A); corrected = false)))) ===
            nothing
    end
end

@testitem "argmax, only and var on the device match Julia's folds (PottsDevices)" setup = [
    SmallFoldsSetup,
] tags = [:potts, :small_folds, :device] begin
    @testset "argmax, only and var on the device match Julia's folds (PottsDevices)" begin
        if isdefined(@__MODULE__, :PottsDevices) && PottsDevices.on_device()
            backend = PottsDevices.device_backend()
            rng = StableRNG(13)
            cells_sys = mtkcompile(SFCells(; name = :sf))
            sites_sys = mtkcompile(SFSites(; name = :ss))
            ties = 0
            for case in 1:3
                prob = PottsProblem(
                    cells_sys, sf_cells_state(rng), (0, 1); T = Float32, seed = case
                )
                sol = solve(prob, CheckerboardCPM(); backend)
                @test Symbol(sol.retcode) === :Success
                o = sf_check_cells(sol.u[end], 1.0e-5)
                ties += o.top != o.last
                sp = PottsProblem(
                    sites_sys, sf_sites_state(rng), (0, 1); T = Float32, seed = case
                )
                ss = solve(sp, CheckerboardCPM(); backend)
                @test Symbol(ss.retcode) === :Success
                o2 = sf_check_sites(ss.u[end], sf_neighbors(sp), 1.0e-4)
                @test o2.gtop != o2.last
            end
            @test ties > 0
            # the status word on the device: `only` over the several cells of kind A
            prob = PottsProblem(
                sf_fail_system(:(only(cells(A)))), sf_cells_state(rng), (0, 1); T = Float32
            )
            sol = @test_logs (:warn,) match_mode = :any solve(
                prob, CheckerboardCPM(); backend
            )
            @test Symbol(sol.retcode) === :Failure
            st = Array(sol.u[end].model[CorePotts.MODEL_STATUS])[1]
            @test st & CorePotts.STATUS_FOLD_SIZE != 0
        else
            @test_skip "device (POTTS_GPU=metal|rocm)"
        end
    end
end
