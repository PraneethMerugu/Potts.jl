# Division planes and sides (G11b): `normal` as a vector expression or drawn from a set,
# `side = RandomSide()` / `CanonicalSide()`, and `daughter` in division state rules. Every
# model holds its cells still (at this temperature every copy raises the energy), so the
# lifecycle alone changes the state.

@testsetup module DivisionPlaneSetup
include(joinpath(@__DIR__, "shared", "call_allocs.jl"))
using PottsDynamics, Test
using PottsDynamics: CorePotts

# one division of every cell at MCS 1, along a fixed normal
@potts_model DPSide begin
    @structural_parameters begin
        dims = (40, 40)
        geometry = Square()
        normal = (1.0, 0.0)
        side = CanonicalSide()
        vt = 25.0
        jc = 4.0
    end
    @kinds medium A
    @lattice Lattice(dims; geometry)
    @energy begin
        cells => 20.0 * (volume - vt)^2
        contacts => jc * (kind != neighbor_kind)
    end
    @divide cells(A) when = mcs == 1, normal = normal, side = side
    @sweep Metropolis(; temperature = 1.0e-9)
end

# a plane from the cell's state, and state rules that read `daughter`
@potts_model DPExpr begin
    @structural_parameters side = CanonicalSide()
    @kinds medium A
    @variables begin
        θ(cell) = 0.0
        tag(cell) = 0.0
        vb(cell) = 0.0
        vw(cell) = 0.0
        who(cell) = 0.0
        clock(cell) = 5.0
    end
    @lattice Lattice((40, 40))
    @energy begin
        cells => 20.0 * (volume - 25.0)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @divide cells(A) when = mcs == 1, normal = (cos(θ), sin(θ)), side = side,
        tag => daughter, vb => ifelse(daughter > 0, volume, -1.0), vw => volume,
        who => ifelse(daughter > 0, id, 0), clock => ifelse(daughter == 1, 0.0, rand())
    @sweep Metropolis(; temperature = 1.0e-9)
end

# a plane drawn from a set: horizontal or vertical (FBCA, model 08)
@potts_model DPSet begin
    @structural_parameters side = CanonicalSide()
    @kinds medium A
    @variables tag(cell) = 0.0
    @lattice Lattice((40, 40))
    @energy begin
        cells => 20.0 * (volume - 25.0)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @divide cells(A) when = mcs == 1, normal = rand(((1.0, 0.0), (0.0, 1.0))),
        side = side, tag => ifelse(daughter == 1, rand((1, 2, 3)), 0)
    @sweep Metropolis(; temperature = 1.0e-9)
end

"""
`n` cubes of edge 5 (squares in 2D) on a lattice of size `dims`, cell `c` numbered `c`,
spaced 6 apart along the first two axes.
"""
function dp_blocks(dims, n)
    σ = zeros(Int32, dims)
    per = (dims[1] - 2) ÷ 6
    for c in 1:n
        i0, j0 = 2 + 6 * ((c - 1) % per), 2 + 6 * ((c - 1) ÷ per)
        rest = ntuple(_ -> 2:6, length(dims) - 2)
        σ[i0:(i0 + 4), j0:(j0 + 4), rest...] .= c
    end
    return σ
end

"""The problem of `sys` on ownership `σ` (`n` cells of kind A); `u` sets cell columns."""
function dp_problem(sys, σ, n; T = Float64, seed = 1, u = (), tspan = (0, 2))
    return PottsProblem(
        sys, [ownership => σ, kind => fill(:A, n), u...], tspan; T, seed, capacity = 2n
    )
end

"""
The state after the divisions of MCS 1 (no sweep after them) of `prob` by `alg`, with the
parent of each daughter `n + 1:2n` and the mean offset of its sites from the parent's
centroid (before the division) along each axis.
"""
function dp_split(prob, σ, n, alg; kw...)
    u = solve(prob, alg; saveat = 1, kw...).u[end]
    own = Array(u.ownership)
    parents = Int[]
    offsets = NTuple{ndims(σ), Float64}[]
    for d in (n + 1):(2n)
        is = findall(==(Int32(d)), own)
        c = Int(σ[first(is)])
        push!(parents, c)
        js = findall(==(c), σ)
        push!(
            offsets,
            ntuple(
                k -> sum(i -> i[k], is) / length(is) - sum(i -> i[k], js) / length(js),
                ndims(σ)
            )
        )
    end
    return u, parents, offsets
end

const DP_ALGS = (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

"""
The bytes each of the first four MCSs of `prob` by `alg` allocates (the divisions of MCS 1
included), after a first integrator compiled every path; and that integrator.
"""
function dp_warm_allocated(prob, alg)
    kw = (; save_start = false, save_end = false, save_everystep = false)
    w = init(prob, alg; kw...)
    for _ in 1:4
        step!(w)
    end
    integ = init(prob, alg; kw...)
    bytes = zeros(Int, 4)
    for k in 1:4
        bytes[k] = call_allocated(step!, integ)
    end
    return bytes, integ
end

export DPSide, DPExpr, DPSet, dp_blocks, dp_problem, dp_split, DP_ALGS, dp_warm_allocated
end

@testitem "division side: CanonicalSide and RandomSide (square, hex, 3D)" setup = [
    DivisionPlaneSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    # (lattice, the axis of the normal, the daughter's volume): the layer of sites on the
    # plane stays with the parent; on the hexagonal lattice the normal (0, 1) is the
    # embedded second axis, the rows
    cases = (
        ("square", (; dims = (40, 40)), 1, 36, 10),
        ("hex", (; dims = (40, 40), geometry = Hexagonal()), 2, 36, 10),
        ("3D", (; dims = (26, 26, 8), vt = 125.0, jc = 0.5), 1, 16, 50),
    )
    @testset "$lat, $(nameof(typeof(alg)))" for (lat, kw, k, n, vd) in cases, alg in DP_ALGS
        N = length(kw.dims)
        normal = ntuple(q -> q == k ? 1.0 : 0.0, N)
        σ = dp_blocks(kw.dims, n)
        vp = count(==(1), σ) - vd
        # canonical: every daughter takes the side the normal points to
        sys = DPSide(; name = :dp, normal, kw...)
        u, parents, offs = dp_split(dp_problem(sys, σ, n), σ, n, alg)
        @test sort(parents) == 1:n
        @test Array(u.cell.volume)[1:(2n)] == [fill(vp, n); fill(vd, n)]
        @test all(o -> o[k] > 0, offs)
        @test all(o -> all(q -> q == k || abs(o[q]) < 1.0e-12, 1:N), offs)
        # random: the same split, each daughter on a side drawn per division
        rsys = DPSide(; name = :dp, normal, side = RandomSide(), kw...)
        flips = Bool[]
        for seed in 1:4
            prob = dp_problem(rsys, σ, n; seed)
            u, parents, offs = dp_split(prob, σ, n, alg)
            @test Array(u.cell.volume)[1:(2n)] == [fill(vp, n); fill(vd, n)]
            append!(flips, [o[k] < 0 for o in offs])
            # seed determinism
            @test Array(dp_split(prob, σ, n, alg)[1].ownership) == Array(u.ownership)
        end
        # 4n fair coins (144 in 2D, 64 in 3D): within 5σ of a half
        m = length(flips)
        @test abs(count(flips) - m / 2) <= 5 * sqrt(m) / 2
        @test any(flips) && !all(flips)
    end
end

@testitem "division plane: a vector expression; `daughter` in state rules" setup = [
    DivisionPlaneSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    n = 36
    σ = dp_blocks((40, 40), n)
    # θ = 0: the normal (1, 0); θ = π/2: (cos(π/2) ≈ 6e-17, 1), a site of the middle column
    # is off the plane by rounding and stays with the parent
    θ = [isodd(c) ? 0.0 : π / 2 for c in 1:n]
    @testset "$(nameof(typeof(alg)))" for alg in DP_ALGS
        prob = dp_problem(DPExpr(; name = :dp), σ, n; u = (:θ => θ,))
        u, parents, offs = dp_split(prob, σ, n, alg)
        @test Array(u.cell.volume)[1:(2n)] == [fill(15, n); fill(10, n)]
        for (d, c, o) in zip((n + 1):(2n), parents, offs)
            k = isodd(c) ? 1 : 2
            @test o[k] > 0 && abs(o[3 - k]) < 1.0e-12
        end
        cell = u.cell
        # `daughter` is 1 for the parent (it keeps its number), 2 for the new cell
        @test all(==(1.0), cell.tag[1:n]) && all(==(2.0), cell.tag[(n + 1):(2n)])
        # a rule that reads `daughter` reads each cell's own volume and id; one that does
        # not reads the parent's
        @test cell.vb[1:n] == fill(15.0, n) && cell.vb[(n + 1):(2n)] == fill(10.0, n)
        @test all(==(15.0), cell.vw[1:(2n)])
        @test cell.who[1:(2n)] == Float64.(1:(2n))
        @test all(iszero, cell.clock[1:n])
        @test all(x -> 0 < x < 1, cell.clock[(n + 1):(2n)])
        @test allunique(cell.clock[(n + 1):(2n)])
        # RandomSide flips the expression's normal
        rprob = dp_problem(
            DPExpr(; name = :dp, side = RandomSide()), σ, n; u = (:θ => θ,), seed = 3
        )
        _, rparents, roffs = dp_split(rprob, σ, n, alg)
        flips = [o[isodd(c) ? 1 : 2] < 0 for (c, o) in zip(rparents, roffs)]
        @test any(flips) && !all(flips)
    end
end

@testitem "division plane: drawn from a set, seed determinism" setup = [
    DivisionPlaneSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    n = 36
    σ = dp_blocks((40, 40), n)
    @testset "$(nameof(typeof(alg)))" for alg in DP_ALGS
        horizontal = Bool[]
        owns = []
        for seed in 1:4
            prob = dp_problem(DPSet(; name = :dp), σ, n; seed)
            u, parents, offs = dp_split(prob, σ, n, alg)
            @test Array(u.cell.volume)[1:(2n)] == [fill(15, n); fill(10, n)]
            # each plane is one of the set: the daughter is the positive half along
            # axis 1 or axis 2
            for o in offs
                @test (o[1] > 0 && abs(o[2]) < 1.0e-12) || (o[2] > 0 && abs(o[1]) < 1.0e-12)
            end
            append!(horizontal, [o[2] > 0 for o in offs])
            # `rand(set)` in a state rule: a kind-like value of the set, the parent only
            tag = Array(u.cell.tag)
            @test all(in((1.0, 2.0, 3.0)), tag[1:n]) && all(iszero, tag[(n + 1):(2n)])
            @test Array(dp_split(prob, σ, n, alg)[1].ownership) == Array(u.ownership)
            push!(owns, Array(u.ownership))
        end
        # the two planes, each with probability 1/2: 144 draws within 5σ
        m = length(horizontal)
        @test abs(count(horizontal) - m / 2) <= 5 * sqrt(m) / 2
        @test allunique(owns)
    end
end

@testitem "division plane and side: invalid rules" setup = [
    DivisionPlaneSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    @potts_model DPBad begin
        @structural_parameters begin
            what = :when
        end
        @kinds medium A B
        @variables begin
            x(cell) = 0.0
            partner(cell)::CellRef
        end
        @lattice Lattice((12, 12))
        @energy cells => (volume - 9.0)^2
        if what === :when
            @divide cells(A) when = daughter == 1, normal = (1.0, 0.0)
        elseif what === :kind
            @divide cells(A) when = mcs == 1, normal = (1.0, 0.0),
                kind => ifelse(daughter == 2, B, A)
        elseif what === :update
            @after_mcs x ~ daughter
        elseif what === :along_daughter
            @divide cells(A) when = mcs == 1, normal = (1.0 * daughter, 0.0)
        elseif what === :along_length
            @divide cells(A) when = mcs == 1, normal = (1.0, 0.0, 0.0)
        elseif what === :along_zero
            @divide cells(A) when = mcs == 1, normal = (0.0, 0.0)
        elseif what === :along_ref
            @divide cells(A) when = mcs == 1,
                normal = (ifelse(alive(partner), 1.0, 0.0), 1.0)
        end
        @sweep Metropolis(; temperature = 1.0)
    end
    for (what, token) in (
            (:when, "daughter"), (:kind, "daughter"), (:update, "daughter"),
            (:along_daughter, "daughter"), (:along_length, "components"),
            (:along_zero, "zero"), (:along_ref, "cell_alive"),
        )
        sys = DPBad(; name = :b, what)
        @test_throws PottsDynamics.PottsCompileError mtkcompile(sys)
        @test_throws token mtkcompile(sys)
    end
    # construction: the side (`RandomSide()` by default, as in CompuCell3D), the plane and
    # the set
    @test PottsDynamics.divide(PottsDynamics.DSL.cells; when = true).side isa RandomSide
    @test_throws ArgumentError PottsDynamics.divide(
        PottsDynamics.DSL.cells; when = true, side = :left
    )
    @test_throws "side" PottsDynamics.divide(PottsDynamics.DSL.cells; when = true, side = 1)
    @test_throws "along" PottsDynamics.divide(
        PottsDynamics.DSL.cells; when = true, along = "x"
    )
    @test_throws "normal" PottsDynamics.divide(
        PottsDynamics.DSL.cells; when = true, normal = ()
    )
    @test_throws "empty" PottsDynamics.DSL.rand(())
    @test_throws "one length" PottsDynamics.DSL.rand(((1.0, 0.0), (1.0, 0.0, 0.0)))
    @test_throws "rand(set)" PottsDynamics.DSL.rand(((1.0, "a"),))
    # two rules of one domain on different sides (refused before W2.4; now each rule has
    # its own side: `division_plane_rules_tests.jl`)
    @potts_model DPTwoSides begin
        @kinds medium A B
        @lattice Lattice((12, 12))
        @energy cells => (volume - 9.0)^2
        @divide cells(A) when = mcs == 1, normal = (1.0, 0.0)
        @divide cells(B) when = mcs == 1, normal = (1.0, 0.0), side = CanonicalSide()
        # the cells start at the target volume, so every copy costs energy: they hold still
        @sweep Metropolis(; temperature = 1.0e-9)
    end
    σ = zeros(Int32, 12, 12)
    σ[2:4, 2:4] .= 1
    σ[7:9, 7:9] .= 2
    prob = PottsProblem(
        DPTwoSides(; name = :t), [ownership => σ, kind => [:A, :B]], (0, 2); capacity = 4
    )
    own = Array(solve(prob, SequentialCPM(); saveat = 1).u[end].ownership)
    # B's daughter 4 takes the side of (1, 0): the column i = 9
    @test findall(==(Int32(4)), own) == vec(CartesianIndices((9:9, 7:9)))
    @test count(==(Int32(3)), own) == 3
end

@testitem "division plane and side: warm MCSs allocate nothing more; step! is \
    stable" setup = [
    DivisionPlaneSetup,
] tags = [:potts, :qa] begin
    using PottsDynamics, JET
    using PottsDynamics: CorePotts
    n = 36
    σ = dp_blocks((40, 40), n)
    θ = [isodd(c) ? 0.0 : π / 2 for c in 1:n]
    @testset "$(nameof(typeof(alg))) ($T)" for alg in DP_ALGS, T in (Float64, Float32)
        tspan = (0, 4)
        base, _ = dp_warm_allocated(dp_problem(DPSide(; name = :dp), σ, n; T, tspan), alg)
        for (sys, u) in (
                (DPSide(; name = :dp, side = RandomSide()), ()),
                (DPExpr(; name = :dp, side = RandomSide()), (:θ => θ,)),
                (DPSet(; name = :dp, side = RandomSide()), ()),
            )
            bytes, integ = dp_warm_allocated(dp_problem(sys, σ, n; T, u, tspan), alg)
            # the divisions ran in the measured MCSs
            @test integ.stats.lifecycle.divisions == n
            # the division MCS allocates what a fixed plane's does (the tasks of a
            # threaded CPU launch); the other MCSs nothing
            @test bytes == base
            Base.JLOptions().check_bounds == 1 || @test bytes[[1, 3, 4]] == zeros(Int, 3)
            @test_opt target_modules = (CorePotts, PottsDynamics) step!(integ)
        end
    end
end

@testitem "division plane and side on the device (Float32)" setup = [
    GpuSetup, DivisionPlaneSetup,
] tags = [:potts, :gpu, :device] begin
    using PottsDynamics
    backend = PottsDevices.device_backend()
    n = 36
    σ = dp_blocks((40, 40), n)
    # θ = 0.3 puts no site within rounding of the plane (π/2 would: the CPU computes the
    # plane in Float64, the device in Float32, and they split such a near-tie differently)
    θ = Float32[isodd(c) ? 0 : 0.3 for c in 1:n]
    alg = CheckerboardCPM(; proposal = Moore(1))
    for (sys, u) in (
            (DPSide(; name = :dp, side = RandomSide()), ()),
            (DPExpr(; name = :dp, side = RandomSide()), (:θ => θ,)),
            (DPSet(; name = :dp, side = RandomSide()), ()),
        )
        prob = dp_problem(sys, σ, n; T = Float32, seed = 2, u)
        gpu = solve(prob, alg; backend, saveat = 1).u[end]
        cpu = solve(prob, alg; saveat = 1).u[end]
        @test Array(gpu.ownership) == Array(cpu.ownership)
        @test Array(gpu.cell.volume) == Array(cpu.cell.volume)
        vol = Array(gpu.cell.volume)
        @test count(>(0), vol) == 2n && sum(vol) == 25n
        for c in (:tag, :vb, :who, :clock)
            hasproperty(cpu.cell, c) || continue
            @test Array(getproperty(gpu.cell, c)) == Array(getproperty(cpu.cell, c))
        end
    end
end

@testitem "division plane: `along` takes a named plane, `normal` a vector (D-394)" tags = [
    :potts, :symbolic,
] begin
    using PottsDynamics
    # the message of the error that a model definition or its construction throws, or
    # "built"
    function build_err(div)
        mod = Module(:DPKeywords)
        Core.eval(mod, :(using PottsDynamics))
        ex = quote
            @potts_model DPKw begin
                @kinds medium A
                @variables o(cell)[1:2] = 0.0
                @lattice Lattice((12, 12))
                @energy cells => (volume - 9.0)^2
                $div
                @sweep Metropolis(; temperature = 1.0)
            end
            DPKw(; name = :m)
        end
        return try
            Core.eval(mod, ex)
            "built"
        catch err
            while err isa LoadError
                err = err.error
            end
            sprint(showerror, err)
        end
    end
    # the new forms build
    for div in (
            :(@divide cells(A) when = mcs == 1),
            :(@divide cells(A) when = mcs == 1, along = minor_axis()),
            :(@divide cells(A) when = mcs == 1, along = major_axis()),
            :(@divide cells(A) when = mcs == 1, along = RandomPlane()),
            :(@divide cells(A) when = mcs == 1, normal = (1.0, 0.0)),
            :(@divide cells(A) when = mcs == 1, normal = o),
            :(@divide cells(A) when = mcs == 1, normal = rand(((1, 0), (0, 1)))),
        )
        @test build_err(div) == "built"
    end
    # a vector given to `along` names the `normal` keyword
    e = build_err(:(@divide cells(A) when = mcs == 1, along = (1.0, 0.0)))
    @test occursin("named plane", e) && occursin("`normal = (1.0, 0.0)`", e) ||
        (println(e); false)
    e = build_err(:(@divide cells(A) when = mcs == 1, along = o))
    @test occursin("named plane", e) && occursin("`normal = ", e) || (println(e); false)
    # the `normal(v)` wrapper is gone: `normal = v`
    e = build_err(:(@divide cells(A) when = mcs == 1, along = normal(o)))
    @test occursin("`normal(v)`", e) && occursin("`normal = o`", e) || (println(e); false)
    e = build_err(:(@divide cells(A) when = mcs == 1, normal = normal(o)))
    @test occursin("`normal(v)`", e) && occursin("`normal = o`", e) || (println(e); false)
    # one plane: `along` or `normal`, not both
    e = build_err(:(@divide cells(A) when = mcs == 1, along = minor_axis(), normal = o))
    @test occursin("not both", e) || (println(e); false)
    # a named plane given to `normal` names `along`
    e = build_err(:(@divide cells(A) when = mcs == 1, normal = major_axis()))
    @test occursin("`along = major_axis()`", e) || (println(e); false)
    # `principal_axis()` is not a plane name: the default plane is `minor_axis()`
    e = build_err(:(@divide cells(A) when = mcs == 1, along = principal_axis()))
    @test occursin("`principal_axis()`", e) && occursin("`along = minor_axis()`", e) &&
        !occursin("UndefVarError", e) || (println(e); false)
    # the same rules without the macro, for `cells` and `clusters`
    for d in (PottsDynamics.DSL.cells, PottsDynamics.DSL.clusters)
        @test PottsDynamics.divide(d; when = true, normal = (0.0, 1.0)).along == (0.0, 1.0)
        @test_throws "`normal = (0.0, 1.0)`" PottsDynamics.divide(
            d; when = true, along = (0.0, 1.0)
        )
        @test_throws "not both" PottsDynamics.divide(
            d; when = true, along = PottsDynamics.DSL.minor_axis(), normal = (0.0, 1.0)
        )
    end
    # an empty vector given to `along`: the hint is a normal that works, not `normal = ()`
    e = try
        PottsDynamics.divide(PottsDynamics.DSL.cells; when = true, along = ())
        "built"
    catch err
        sprint(showerror, err)
    end
    @test occursin("`normal = (1.0, 0.0)`", e) && !occursin("`normal = ()`", e) ||
        (println(e); false)
end
