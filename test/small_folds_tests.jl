# The picking folds `argmax` and `only` and the variance `var`, over cells and over a
# relation around a site: each checked against Julia's own fold on random states, on the
# CPU (Float64 and Float32) and on the device (Float32), with negative controls for the tie
# rule and the status word.

@testsetup module SmallFoldsSetup
using PottsDynamics, Test, StableRNGs, Statistics
using PottsDynamics: CorePotts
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
    Core.eval(m, :(using PottsDynamics))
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

const RC = PottsDynamics.SciMLBase.ReturnCode
const SF_REASON = r"an `only` fold found no element or several"

# Solve; a run expected to fail must end in `Failure` and warn with the fold's reason
function sf_solve(prob, alg; ok, kw...)
    sol = ok ? solve(prob, alg; kw...) :
        (@test_logs (:warn, SF_REASON) match_mode = :any solve(prob, alg; kw...))
    @test sol.retcode == (ok ? RC.Success : RC.Failure)
    return sol
end

# A model with one `@convert_sites` pass whose gate is `at`: the frozen cytoplasm cell 1 (a
# strip of sites (5:10, 5)) converts its gated sites at MCS 1
function sf_convert_system(at)
    m = Module()
    Core.eval(m, :(using PottsDynamics))
    return mtkcompile(
        Core.eval(
            m, quote
                @potts_model SFConvert begin
                    @kinds medium cytoplasm lamellipodium
                    @parameters mobile = 0.0
                    @variables begin
                        y(site) = 0.0
                        nconv(model) = 0.0
                    end
                    @lattice Lattice((16, 16); boundary = Closed(), neighborhood = Moore(1))
                    @energy cells => (volume - 6.0)^2
                    @constraint mobile > 0.5
                    @convert_sites protrusion clusters(cytoplasm) begin
                        to = sibling(lamellipodium)
                        at = $at
                        p = ifelse(mcs == 1, 1.0, 0.0)
                        nconv += 1
                    end
                    @sweep Metropolis(; temperature = 1.0)
                end
                SFConvert(; name = :c)
            end
        )
    )
end

# Every site of the strip but (9, 5) and (10, 5) has a neighbor `y = 1` and no other above
# 0.5; those two see only `y = 0.75`. `several` adds a second neighbor above 0.5 at (7, 5).
function sf_convert_problem(sys; several = false, T = Float64)
    σ = zeros(Int32, 16, 16)
    σ[5:10, 5] .= 1
    y = zeros(16, 16)
    y[4, 6] = y[7, 6] = 1.0
    y[10, 6] = 0.75
    several && (y[8, 4] = 1.0)
    op = [ownership => σ, kind => [:cytoplasm], cluster => [1], :y => y]
    return PottsProblem(sys, op, (0, 2); T, capacity = 4)
end

# Folds over a cluster's members: clusters are the rows of the 4 × 4 grid, `lead` marks one
# member of each
@potts_model SFMembers begin
    @kinds medium A
    @variables begin
        w(cell) = 0.0
        lead(cell) = 0.0
        mtop(cell) = 0.0
        mone(cell) = 0.0
        mvar(cell) = 0.0
    end
    @lattice Lattice((24, 24); boundary = Closed(), neighborhood = Moore(1))
    @energy cells(A) => 50.0 * (volume - 9)^2
    @after_mcs begin
        mtop ~ argmax(w[m] for m in members(cluster))
        mone ~ only(m for m in members(cluster) if lead[m] > 0.5)
        mvar ~ var(w[m] for m in members(cluster))
    end
    @sweep Metropolis(; temperature = 0.1)
end

function sf_members_state(rng)
    op = sf_cells_state(rng)
    n = length(op[2][2])
    lead = zeros(n)
    for r in 0:3
        lead[4r + rand(rng, 1:4)] = 1.0
    end
    return [
        op[1], kind => fill(:A, n), op[3], cluster => [4 * ((c - 1) ÷ 4) + 1 for c in 1:n],
        :lead => lead,
    ]
end

# Julia's folds over each live cell's cluster
function sf_check_members(u, tol)
    vol, w = Array(u.cell.volume), Array(u.cell.w)
    cl, lead = Array(u.cell.cluster), Array(u.cell.lead)
    alive = findall(>(0), vol)
    ties = 0
    for c in alive
        ms = [m for m in alive if cl[m] == cl[c]]
        top = argmax(m -> w[m], ms)
        ties += top != ms[findlast(==(maximum(w[ms])), w[ms])]
        @test Array(u.cell.mtop)[c] == top
        @test Array(u.cell.mone)[c] == only(m for m in ms if lead[m] > 0.5)
        @test Array(u.cell.mvar)[c] ≈ var(w[ms]) rtol = tol
    end
    return ties
end

# Folds over all sites, and NaN: `q` has NaN at several sites, where the first one wins
@potts_model SFGlobal begin
    @kinds medium A
    @variables begin
        y(site) = 0.0
        q(site) = 0.0
        mark(site) = 0.0
        stop(model) = 0.0
        sone(model) = 0.0
        qtop(model) = 0.0
        gq(site) = 0.0
    end
    @lattice Lattice((16, 16); boundary = Closed(), neighborhood = Moore(1))
    @energy cells(A) => 50.0 * (volume - 9)^2
    @after_mcs begin
        stop ~ argmax(y[s] for s in sites)
        sone ~ only(s for s in sites if mark[s] > 0.5)
        qtop ~ argmax(q[s] for s in sites)
        gq ~ argmax(q[n] for n in Moore(1)(site))
    end
    @sweep Metropolis(; temperature = 0.1)
end

function sf_global_state(rng)
    op = sf_sites_state(rng)
    q = rand(rng, 16, 16)
    q[rand(rng, eachindex(q), 40)] .= NaN
    mark = zeros(16, 16)
    mark[rand(rng, eachindex(mark))] = 1.0
    return [op[1], op[2], op[3], :q => q, :mark => mark]
end

# returns whether the last-NaN rule disagrees somewhere (the negative control)
function sf_check_global(u, nb)
    y, q, mark = Array(u.site.y), Array(u.site.q), Array(u.site.mark)
    m(k) = Array(getfield(u.model, k))[1]
    @test m(:stop) == argmax(vec(y))
    @test m(:sone) == only(findall(>(0.5), vec(mark)))
    @test count(isnan, q) > 1 && m(:qtop) == argmax(vec(q)) == findfirst(isnan, vec(q))
    gq = [argmax(s -> q[s], ns) for ns in nb]
    @test Array(u.site.gq) == gq
    lastnan = [something(findlast(s -> isnan(q[s]), ns), 0) for ns in nb]
    return any(i -> lastnan[i] != 0 && nb[i][lastnan[i]] != gq[i], eachindex(nb))
end

# `@on_copy pick[target] ~ ex`: a copy writes a site fold around the target
function sf_copy_system(ex)
    m = Module()
    Core.eval(m, :(using PottsDynamics))
    return mtkcompile(
        Core.eval(
            m, quote
                @potts_model SFCopy begin
                    @kinds medium A
                    @variables begin
                        y(site) = 0.0
                        pick(site) = 0.0
                    end
                    @lattice Lattice((16, 16); boundary = Closed(), neighborhood = Moore(1))
                    @energy cells(A) => 2.0 * (volume - 9)^2
                    @on_copy pick[target] ~ $ex
                    @sweep Metropolis(; temperature = 2.0)
                end
                SFCopy(; name = :p)
            end
        )
    )
end

# the state of `sf_sites_state` without `z`
sf_copy_state(rng) = sf_sites_state(rng)[1:3]

# every site a copy reached holds the first maximal `y` around it (`y` has ties)
function sf_check_copy(u, nb)
    y, pick = Array(u.site.y), Array(u.site.pick)
    gtop = [argmax(s -> y[s], ns) for ns in nb]
    hit = findall(!=(0), pick)
    @test !isempty(hit)
    @test pick[hit] == gtop[hit]
    return nothing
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
            u = sf_solve(prob, SequentialCPM(); ok).u[end]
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
                sf_solve(prob, alg; ok)
            end
        end
    end
end

@testitem "argmax and only in a @convert_sites gate" setup = [SmallFoldsSetup] tags = [
    :potts, :small_folds,
] begin
    @testset "argmax and only in a @convert_sites gate" begin
        near = :(Moore(1)(site))
        for (at, several, ok) in (
                (:(y[only(n for n in $near if y[n] > 0.5)] > 0.8), false, true),
                (:(y[argmax(y[n] for n in $near)] > 0.8), false, true),
                # (7, 5) sees two sites above 0.5; nothing is above 2
                (:(y[only(n for n in $near if y[n] > 0.5)] > 0.8), true, false),
                (:(y[argmax(y[n] for n in $near if y[n] > 2)] > 0.8), false, false),
            )
            sys = sf_convert_system(at)
            for (T, alg) in ((Float64, SequentialCPM()), (Float32, CheckerboardCPM()))
                sol = sf_solve(sf_convert_problem(sys; several, T), alg; ok)
                u = sol.u[end]
                @test haskey(u.model, CorePotts.MODEL_STATUS)
                ok || continue
                σ = Array(ownership(u))
                @test findall(==(2), σ) == [CartesianIndex(i, 5) for i in 5:8]
                @test Array(u.model.nconv)[1] == 4 && Array(u.cell.kind)[2] == 2
            end
        end
    end
end

@testitem "argmax, only and var over members, sites and copies match Julia's" setup = [
    SmallFoldsSetup,
] tags = [:potts, :small_folds] begin
    @testset "argmax, only and var over members, sites and copies match Julia's" begin
        rng = StableRNG(17)
        msys = mtkcompile(SFMembers(; name = :sm))
        gsys = mtkcompile(SFGlobal(; name = :sg))
        csys = sf_copy_system(:(argmax(y[n] for n in Moore(1)(target))))
        ties = lastnan = 0
        runs = ((Float64, SequentialCPM(), 1.0e-12), (Float32, CheckerboardCPM(), 1.0e-5))
        for case in 1:3, (T, alg, tol) in runs
            sol = sf_solve(
                PottsProblem(msys, sf_members_state(rng), (0, 1); T, seed = case), alg;
                ok = true
            )
            ties += sf_check_members(sol.u[end], tol)
            gp = PottsProblem(gsys, sf_global_state(rng), (0, 1); T, seed = case)
            nb = sf_neighbors(gp)
            lastnan += sf_check_global(sf_solve(gp, alg; ok = true).u[end], nb)
            # inside the sweep, CPU checkerboard included
            cp = PottsProblem(csys, sf_copy_state(rng), (0, 5); T, seed = case)
            sf_check_copy(sf_solve(cp, alg; ok = true).u[end], nb)
        end
        # negative controls: the last-maximum and last-NaN rules disagree
        @test ties > 0 && lastnan > 0
        # `only` over the several neighbors of a copy's target fails inside the sweep
        bad = sf_copy_system(:(only(n for n in Moore(1)(target))))
        for alg in (SequentialCPM(), CheckerboardCPM())
            sf_solve(PottsProblem(bad, sf_copy_state(rng), (0, 2)), alg; ok = false)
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
            @test PottsDynamics.DSL.var(Float32.(x)) ≈ var(Float32.(x)) rtol = 1.0e-3
            @test PottsDynamics.DSL.var(x) ≈ ref rtol = 1.0e-10
            @test PottsDynamics.DSL.var(x; corrected = false) ≈
                var(x; corrected = false) rtol =
                1.0e-10
            # d/dt var((1 + t) x) at t = 0 is 2 var(x)
            d = PottsDynamics.DSL.var(ForwardDiff.Dual.(x, x))
            @test ForwardDiff.value(d) ≈ ref rtol = 1.0e-10
            @test ForwardDiff.partials(d, 1) ≈ 2ref rtol = 1.0e-8
        end
        @test isnan(PottsDynamics.DSL.var([1.0])) &&
            PottsDynamics.DSL.var([1.0]; corrected = false) == 0
        @test isnan(PottsDynamics.DSL.var(Float64[]; corrected = false))
        @test PottsDynamics.DSL.var(Float32[]) isa Float32 &&
            isnan(PottsDynamics.DSL.var(Float32[]))
        @test nameof(PottsDynamics.DSL.var) === :var
    end
end

@testitem "fold keywords and domains are checked when the model is built" setup = [
    SmallFoldsSetup,
] tags = [:potts, :small_folds] begin
    @testset "fold keywords and domains are checked when the model is built" begin
        m = Module()
        Core.eval(m, :(using PottsDynamics))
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
        # a generator over a plain iterator: Julia's form gives a position, so it is refused
        for f in (:argmax, :only)
            e = sf_error(() -> model(:(r ~ $f(i for i in 1:3))))
            @test e isa ArgumentError && occursin("argmax(f", sprint(showerror, e))
        end
        @test sf_error(() -> model(:(r ~ argmax(i -> -i, 1:3)))) === nothing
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
            sol = sf_solve(prob, CheckerboardCPM(); ok = false, backend)
            st = Array(sol.u[end].model[CorePotts.MODEL_STATUS])[1]
            @test st & CorePotts.STATUS_FOLD_SIZE != 0
            # members, sites with NaN, and a copy's fold inside the sweep kernel
            cb, T = CheckerboardCPM(), Float32
            msys = mtkcompile(SFMembers(; name = :sm))
            mp = PottsProblem(msys, sf_members_state(rng), (0, 1); T)
            @test sf_check_members(sf_solve(mp, cb; ok = true, backend).u[end], 1.0e-5) >= 0
            gsys = mtkcompile(SFGlobal(; name = :sg))
            gp = PottsProblem(gsys, sf_global_state(rng), (0, 1); T)
            nb = sf_neighbors(gp)
            @test sf_check_global(sf_solve(gp, cb; ok = true, backend).u[end], nb)
            near = :(Moore(1)(target))
            csys = sf_copy_system(:(argmax(y[n] for n in $near)))
            cp = PottsProblem(csys, sf_copy_state(rng), (0, 5); T)
            sf_check_copy(sf_solve(cp, cb; ok = true, backend).u[end], nb)
            # failures inside the sweep kernel: a copy's fold and a drive's fold
            bsys = sf_copy_system(:(only(n for n in $near)))
            bp = PottsProblem(bsys, sf_copy_state(rng), (0, 2); T)
            sf_solve(bp, cb; ok = false, backend)
            section = :(@drive copy => 0.1 * w[owner[only(n for n in Moore(1)(source))]])
            dsys = sf_fail_system(nothing; section)
            dp = PottsProblem(dsys, sf_cells_state(rng), (0, 1); T)
            sf_solve(dp, cb; ok = false, backend)
            # a `@convert_sites` gate
            here = :(Moore(1)(site))
            for (at, several, ok) in (
                    (:(y[only(n for n in $here if y[n] > 0.5)] > 0.8), false, true),
                    (:(y[argmax(y[n] for n in $here)] > 0.8), false, true),
                    (:(y[only(n for n in $here if y[n] > 0.5)] > 0.8), true, false),
                )
                prob = sf_convert_problem(sf_convert_system(at); several, T)
                u = sf_solve(prob, cb; ok, backend).u[end]
                ok && @test findall(==(2), Array(ownership(u))) ==
                    [CartesianIndex(i, 5) for i in 5:8]
            end
        else
            @test_skip "device (POTTS_GPU=metal|rocm)"
        end
    end
end
