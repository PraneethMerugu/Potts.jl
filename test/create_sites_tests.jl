# `@create` at a site set (G1c; D-345, D-332 P1, D-066, D-292): a new cell takes the
# sites of a ball from the medium and from the cells that are not in an event of the MCS;
# a donor loses volume and keeps its target, and the trackers stay exact

@testsetup module CreateSitesSetup
using PottsDynamics, Test
using PottsDynamics: CorePotts

# Every model holds its cells still: at this temperature every copy raises the energy, so
# the lifecycle alone changes the state before the creation. The rows of the lattice are
# two cells (1 and 2) on either side of a medium row `m`, and a small cell 3 in a corner.
@potts_model CSBall begin
    @structural_parameters begin
        dims = (24, 24)
        geometry = Square()
        center = (12.0, 12.0)
        axis = (1.0, 0.0)
        jc = 4.0
    end
    @kinds medium A B
    @parameters rad = 3.0
    @variables begin
        vt(cell) = 25.0
        tag(cell) = 0.0
        dv(cell) = 0.0
        tr(cell) = 0.0
        rt(cell) = 0.0
    end
    @lattice Lattice(dims; geometry)
    @energy begin
        cells => 20.0 * (volume - vt)^2 + 1.0e-3 * surface
        contacts => jc * (kind != neighbor_kind)
    end
    @remove cells(A, B) when = (mcs == 2) && (rt > 0.5)
    @transition cells(A) => B when = (mcs == 2) && (tr > 0.5), tag => 2.0
    @divide cells(A) when = (mcs == 2) && (dv > 0.5), normal = axis, vt => Halve()
    @create B when = mcs == 2, at = Sphere(center, rad), vt => volume, tag => 1.0
    @sweep Metropolis(; temperature = 1.0e-9)
end

"""The ownership of `CSBall` on `dims`: cell 1 below row `m` and cell 2 above it (axis
1), inside a medium border, and cell 3 in the corner (`2:3` on every axis). On the other
axes the cells span less than half the period, where the moment trackers are exact."""
function cs_blocks(dims, m)
    N = length(dims)
    σ = zeros(Int32, dims)
    function inside(I, q)
        q == 1 && return 2 <= I[q] <= dims[q] - 1
        return dims[q] ÷ 4 + 2 <= I[q] <= dims[q] - dims[q] ÷ 4 - 1
    end
    for I in CartesianIndices(dims)
        all(q -> inside(I, q), 1:N) || continue
        I[1] < m && (σ[I] = 1)
        I[1] > m && (σ[I] = 2)
    end
    σ[CartesianIndices(ntuple(_ -> 2:3, N))] .= 3
    return σ
end

"""The sites of lattice `lat` within `r` of `center` (model coordinates, spacing 1), at
the nearest periodic image: a `Bool` array."""
function cs_ball(lat, center, r)
    N = length(lat.dims)
    out = falses(lat.dims)
    shifts = Iterators.product(ntuple(q -> lat.periodic[q] ? (-1:1) : (0:0), N)...)
    for I in CartesianIndices(lat.dims), s in shifts
        x = ntuple(q -> Float64(I[q] + s[q] * lat.dims[q]), N)
        e = CorePotts.embed(lat, x)
        sum(abs2, e .- center) <= r^2 * (1 + 16 * eps()) && (out[I] = true)
    end
    return out
end

"""The problem of `sys` with the three cells of `cs_blocks(dims, m)`, each at rest (its
target volume is its volume), and the event flags `dv`, `tr` and `rt` per cell."""
function cs_problem(;
        sys = CSBall(; name = :cs), dims = (24, 24), m = 12, T = Float64,
        dv = zeros(3), tr = zeros(3), rt = [0.0, 0.0, 1.0], capacity = 8
    )
    σ = cs_blocks(dims, m)
    vt = [Float64(count(==(c), σ)) for c in 1:3]
    prob = PottsProblem(
        sys,
        [
            ownership => σ, kind => fill(:A, 3), :vt => vt, :dv => dv, :tr => tr,
            :rt => rt,
        ], (0, 4); T, capacity
    )
    return prob, σ
end

"""The integrator of `prob` by `alg` after the first three MCSs (the lifecycle of MCS 2
included), and the ownership and generations after the first two."""
function cs_run(prob, alg)
    integ = init(prob, alg; save_start = false, save_end = false, save_everystep = false)
    step!(integ)
    step!(integ)
    σ2 = copy(integ.state.ownership)
    gen = copy(integ.state.cell.generation)
    step!(integ)
    return integ, σ2, gen
end

"""The trackers of the integrator's state against a recount from `σ`: the volumes and
surfaces exactly, and when `moments` is set, the centroids of live cells to rounding."""
function cs_trackers(integ; moments = true)
    st = integ.state
    w = deepcopy(st)
    CorePotts.rebuild_trackers!(w, integ.ctx, integ.backend)
    @test w.cell.volume == st.cell.volume
    @test w.cell.surface == st.cell.surface
    moments || return nothing
    lat = integ.ctx.lattice
    for c in findall(>(0), st.cell.volume)
        a = CorePotts.centroid_position(Float64, st.cell, lat, c)
        b = CorePotts.centroid_position(Float64, w.cell, lat, c)
        @test all(isapprox.(a, b; atol = 1.0e-9))
    end
    return nothing
end

"""
The checks of a creation (a ball of radius `r` at `center`) on `cs_problem`'s state
`σ` solved by `alg`: cell 3 retires, so its slot is in an event and the new cell takes
slot 4; it takes the ball's sites of the medium and of cells 1 and 2, which keep their
targets.
"""
function cs_check(prob, σ, alg, center, r; moments = true)
    integ, σ2, gen = cs_run(prob, alg)
    st = integ.state
    ball = cs_ball(integ.ctx.lattice, center, r)
    want = copy(σ)
    want[σ .== 3] .= 0
    want[ball] .= 4
    V = [count(==(c), σ) for c in 1:3]
    n = [count(ball .& (σ .== c)) for c in 1:2]
    @test σ2 == σ
    @test all(>(0), n) && count(ball .& (σ .== 0)) > 0
    @test st.ownership == want
    @test st.cell.volume[1:4] == [V[1] - n[1], V[2] - n[2], 0, count(ball)]
    # the donors keep their targets; the new cell's rule values read its volume
    @test st.cell.vt[1:2] == V[1:2]
    @test st.cell.vt[4] == count(ball) && st.cell.tag[4] == 1
    @test st.cell.kind[4] == 2 && st.cell.generation[4] == gen[4] + 1
    s = integ.stats.lifecycle
    @test (s.creations, s.removals, s.create_skipped, s.create_empty) == (1, 1, 0, 0)
    @test s.create_deferred == 0
    cs_trackers(integ; moments)
    return nothing
end

const CS_ALGS = (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

# a free cell 1 (kind A) below the medium row 8 and a `[frozen]` wall, cell 2 (kind W),
# above it; the ball at (8, 8) covers both. `frozen = mode` (`:skip` or `:overwrite`).
@potts_model CSFrozen begin
    @structural_parameters mode = :skip
    @kinds medium A W[frozen]
    @variables vt(cell) = 25.0
    @lattice Lattice((16, 16))
    @energy begin
        cells => 20.0 * (volume - vt)^2 + 1.0e-3 * surface
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @create A when = mcs == 2, at = Sphere((8.0, 8.0), 2.5), frozen = mode, vt => volume
    @sweep Metropolis(; temperature = 1.0e-9)
end

"""The problem of `CSFrozen` (`frozen = mode`): its state `σ` and the sites the creation
takes: the ball, without the wall's sites under `:skip`; and the ball."""
function cf_problem(mode; T = Float64)
    σ = zeros(Int32, 16, 16)
    σ[2:7, 2:15] .= 1
    σ[9:15, 2:15] .= 2
    vt = [Float64(count(==(c), σ)) for c in 1:2]
    prob = PottsProblem(
        CSFrozen(; name = :cf, mode), [ownership => σ, kind => [:A, :W], :vt => vt],
        (0, 4); T, capacity = 6
    )
    ball = [(i - 8)^2 + (j - 8)^2 <= 2.5^2 for i in 1:16, j in 1:16]
    return prob, σ, mode === :skip ? ball .& (σ .!= 2) : ball, ball
end

@potts_model CSOverlap begin
    @kinds medium A B
    @variables begin
        vt(cell) = 25.0
        tag(cell) = 0.0
    end
    @lattice Lattice((24, 24))
    @energy begin
        cells => 20.0 * (volume - vt)^2 + 1.0e-3 * surface
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @create B when = mcs == 2, at = Sphere((12.0, 12.0), 2.5), vt => volume, tag => 1.0
    @create A when = mcs == 2, at = Sphere((14.0, 12.0), 2.5), vt => volume, tag => 2.0
    @sweep Metropolis(; temperature = 1.0e-9)
end

export CSBall, cs_blocks, cs_ball, cs_problem, cs_run, cs_trackers, cs_check, CS_ALGS
export CSFrozen, cf_problem, CSOverlap
end

@testitem "@create: a ball of the medium and of free cells (square, hex, 3D)" setup = [
    CreateSitesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    hex = CSBall(; name = :cs, geometry = Hexagonal(), center = (18.0, 10.0))
    cube = CSBall(;
        name = :cs, dims = (14, 14, 8), center = (7.0, 7.0, 4.0), axis = (1.0, 0.0, 0.0),
        jc = 0.5, rad = 2.5
    )
    cases = (
        ("square", CSBall(; name = :cs), (24, 24), 12, (12.0, 12.0), 3.0),
        # the lattice coordinates of the center are (12.23…, 11.55…)
        ("hex", hex, (24, 24), 12, (18.0, 10.0), 3.0),
        ("3D", cube, (14, 14, 8), 7, (7.0, 7.0, 4.0), 2.5),
    )
    @testset "$lat, $(nameof(typeof(alg)))" for (lat, sys, dims, m, center, r) in cases,
            alg in CS_ALGS

        prob, σ = cs_problem(; sys, dims, m)
        cs_check(prob, σ, alg, center, r)
    end
end

@testitem "@create: a ball across a periodic edge" setup = [
    CreateSitesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    # rows 22:24 and 1:4: the medium border and both cells
    sys = CSBall(; name = :cs, center = (1.0, 12.0))
    @testset "$(nameof(typeof(alg)))" for alg in CS_ALGS
        prob, σ = cs_problem(; sys)
        cs_check(prob, σ, alg, (1.0, 12.0), 3.0)
    end
    # fractional centers near a full-period width (2w + 1 >= L, r < L/2) keep min-image
    # sites
    slab1 = CSBall(; name = :cs1, dims = (8, 12), center = (4.5, 6.0), rad = 3.6)
    slab2 = CSBall(; name = :cs2, dims = (10, 14), center = (2.7, 7.0), rad = 4.6)
    @testset "thin slab $(dims), $(nameof(typeof(alg)))" for (s, dims, m, c, r) in (
                (slab1, (8, 12), 4, (4.5, 6.0), 3.6),
                (slab2, (10, 14), 5, (2.7, 7.0), 4.6),
            ),
            alg in CS_ALGS

        prob, σ = cs_problem(; sys = s, dims, m)
        # full-period balls span > L/2 along axis 1, so only volume/surface trackers apply
        cs_check(prob, σ, alg, c, r; moments = false)
    end
end

@testitem "@create: overlapping rules keep order and skip the first cell's sites" setup = [
    CreateSitesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    σ = zeros(Int32, 24, 24)
    σ[2:4, 2:4] .= 1
    sys = CSOverlap(; name = :cso)
    @testset "$(nameof(typeof(alg)))" for alg in CS_ALGS
        prob = PottsProblem(
            sys, [ownership => σ, kind => [:A], :vt => [9.0]], (0, 4); capacity = 8
        )
        integ, _, _ = cs_run(prob, alg)
        st = integ.state
        lat = integ.ctx.lattice
        b1 = cs_ball(lat, (12.0, 12.0), 2.5)
        b2 = cs_ball(lat, (14.0, 12.0), 2.5)
        overlap = b1 .& b2
        take2 = b2 .& .!b1
        @test any(overlap) && any(take2)
        @test all(==(2), st.ownership[b1])
        @test all(==(3), st.ownership[take2])
        @test st.cell.kind[2:3] == [2, 1]
        @test st.cell.tag[2:3] == [1.0, 2.0]
        @test st.cell.vt[2:3] == [Float64(count(b1)), Float64(count(take2))]
        @test st.cell.volume[2:3] == [count(b1), count(take2)]
        s = integ.stats.lifecycle
        @test (s.creations, s.create_skipped, s.create_empty) == (2, count(overlap), 0)
        cs_trackers(integ; moments = false)
    end
end

@testitem "@create: the cells in an event keep their sites (D-345)" setup = [
    CreateSitesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    # 1 divides, 2 transitions and 3 retires in the MCS of the creation
    @testset "$(nameof(typeof(alg)))" for alg in CS_ALGS
        prob, σ = cs_problem(; dv = [1.0, 0.0, 0.0], tr = [0.0, 1.0, 0.0])
        integ, _, _ = cs_run(prob, alg)
        st = integ.state
        ball = cs_ball(integ.ctx.lattice, (12.0, 12.0), 3.0)
        free = ball .& (σ .== 0)
        held = ball .& ((σ .== 1) .| (σ .== 2))
        d = st.ownership[findfirst(free)]
        daughters = setdiff(unique(st.ownership), Int32[0, 1, 2, d])
        @test length(daughters) == 1
        # the slot of the retired cell 3 and the daughter's slot are in the event
        @test !(d in (0, 1, 2, 3)) && !(d in daughters)
        @test all(==(d), st.ownership[free]) && !any(==(d), st.ownership[held])
        @test st.cell.volume[d] == count(free) == count(==(d), st.ownership)
        @test st.cell.kind[2] == 2 && st.cell.tag[2] == 2
        @test st.cell.volume[2] == count(==(2), σ)
        s = integ.stats.lifecycle
        @test s.create_skipped == count(held)
        @test (s.divisions, s.transitions, s.removals, s.creations) == (1, 1, 1, 1)
        cs_trackers(integ)
    end
end

@testitem "@create: a ball of busy cells is not born; no free slot defers" setup = [
    CreateSitesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    @testset "$(nameof(typeof(alg)))" for alg in CS_ALGS
        # the ball lies in cell 1, which divides (D-066: a cell with no site is not born)
        sys = CSBall(; name = :cs, center = (6.0, 12.0), rad = 2.0)
        prob, σ = cs_problem(; sys, dv = [1.0, 0.0, 0.0], rt = zeros(3))
        integ, _, _ = cs_run(prob, alg)
        st = integ.state
        @test length(unique(st.ownership)) == 5             # 0, 1, 2, 3 and the daughter
        s = integ.stats.lifecycle
        @test (s.creations, s.create_empty, s.divisions) == (0, 1, 1)
        @test s.create_skipped == count(cs_ball(integ.ctx.lattice, (6.0, 12.0), 2.0))
        cs_trackers(integ)
        # every slot is live: the creation waits
        prob, σ = cs_problem(; rt = zeros(3), capacity = 3)
        integ, _, _ = cs_run(prob, alg)
        @test integ.state.ownership == σ
        s = integ.stats.lifecycle
        @test (s.creations, s.create_deferred, s.create_empty) == (0, 1, 0)
    end
end

@testitem "@create: frozen sites, skipped by default or overwritten" setup = [
    CreateSitesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    @testset "$mode, $(nameof(typeof(alg)))" for mode in (:skip, :overwrite), alg in CS_ALGS
        prob, σ, takes, ball = cf_problem(mode)
        integ, σ2, _ = cs_run(prob, alg)
        st = integ.state
        want = copy(σ)
        want[takes] .= 3
        @test σ2 == σ
        @test st.ownership == want
        @test st.cell.volume[1:3] == [count(==(c), want) for c in 1:3]
        @test st.cell.vt[3] == count(takes)
        # the wall keeps its target and, under `:skip`, every site
        @test st.cell.vt[2] == count(==(2), σ)
        s = integ.stats.lifecycle
        @test (s.creations, s.create_skipped) ==
            (1, mode === :skip ? count(ball .& (σ .== 2)) : 0)
        # the trackers (no moments: the model has no division) against a recount
        w = deepcopy(st)
        PottsDynamics.CorePotts.rebuild_trackers!(w, integ.ctx, integ.backend)
        @test w.cell.volume == st.cell.volume && w.cell.surface == st.cell.surface
    end
    ball = PottsDynamics._create_sphere((4.0, 4.0), 1.0)
    @test PottsDynamics.create(1; when = true, at = ball).frozen === :skip
end

@testitem "@create: invalid rules (D-292)" setup = [
    CreateSitesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    ball = PottsDynamics._create_sphere((4.0, 4.0), 1.0)
    # the condition, the site set, the medium, a class and a `Halve()`
    @test_throws ArgumentError PottsDynamics.create(1; at = ball)
    @test_throws "condition `when" PottsDynamics.create(1; at = ball)
    @test_throws ArgumentError PottsDynamics.create(1; when = true)
    @test_throws "site set `at" PottsDynamics.create(1; when = true)
    @test_throws ArgumentError PottsDynamics.create(0; when = true, at = ball)
    @test_throws "is the medium" PottsDynamics.create(0; when = true, at = ball)
    @test_throws ArgumentError PottsDynamics.create(1; when = true, at = 3.0)
    @test_throws "is a ball" PottsDynamics.create(1; when = true, at = 3.0)
    @test_throws ArgumentError PottsDynamics._create_sphere(4.0, 1.0)
    @test_throws "one coordinate" PottsDynamics._create_sphere(4.0, 1.0)
    for bad in (:keep, true, "skip")
        @test_throws ArgumentError PottsDynamics.create(
            1; when = true, at = ball, frozen = bad
        )
        @test_throws "`frozen` is `:skip`" PottsDynamics.create(
            1; when = true, at = ball, frozen = bad
        )
    end
    @potts_model CSSplit begin
        @kinds medium A
        @variables x(cell) = 0.0
        @lattice Lattice((8, 8))
        @create A when = mcs == 1, at = Sphere((4.0, 4.0), 1.0), x => Halve()
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws ArgumentError CSSplit(; name = :e)
    @test_throws "halves between daughters" CSSplit(; name = :e)
    @potts_model CSClass begin
        @kinds begin
            medium
            A
            B
            AB = (A, B)
        end
        @lattice Lattice((8, 8))
        @create AB when = mcs == 1, at = Sphere((4.0, 4.0), 1.0)
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws ArgumentError CSClass(; name = :e)
    @test_throws "kind class" CSClass(; name = :e)
    # compile refusals: the ball's axes, the kind, the rules
    @potts_model CSAxes begin
        @kinds medium A
        @lattice Lattice((8, 8))
        @create A when = mcs == 1, at = Sphere((4.0, 4.0, 4.0), 1.0)
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(CSAxes(; name = :e))
    @test_throws "the lattice has 2 axes" mtkcompile(CSAxes(; name = :e))
    @potts_model CSKind begin
        @kinds medium A
        @lattice Lattice((8, 8))
        @create 2 when = mcs == 1, at = Sphere((4.0, 4.0), 1.0)
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(CSKind(; name = :e))
    @test_throws "not a cell kind" mtkcompile(CSKind(; name = :e))
    @potts_model CSKindRule begin
        @kinds medium A B
        @lattice Lattice((8, 8))
        @create A when = mcs == 1, at = Sphere((4.0, 4.0), 1.0), kind => B
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(CSKindRule(; name = :e))
    @test_throws "the new cell's kind" mtkcompile(CSKindRule(; name = :e))
    @potts_model CSTwice begin
        @kinds medium A
        @variables x(cell) = 0.0
        @lattice Lattice((8, 8))
        @create A when = mcs == 1, at = Sphere((4.0, 4.0), 1.0), x => 1.0, x => 2.0
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(CSTwice(; name = :e))
    @test_throws "set twice" mtkcompile(CSTwice(; name = :e))
    @potts_model CSPieces begin
        @kinds medium A
        @lattice Lattice((8, 8))
        @energy cells => 1.0 * pieces
        @create A when = mcs == 1, at = Sphere((4.0, 4.0), 1.0)
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(CSPieces(; name = :e))
    @test_throws "pieces" mtkcompile(CSPieces(; name = :e))
    @potts_model CSClusters begin
        @kinds medium C N
        @lattice Lattice((8, 8))
        @energy clusters(C) => 1.0e-3 * (cluster_volume - 20.0)^2
        @create N when = mcs == 1, at = Sphere((4.0, 4.0), 1.0)
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(CSClusters(; name = :e))
    @test_throws "compartment clusters" mtkcompile(CSClusters(; name = :e))
end

@testitem "@create: warm MCSs with no creation allocate nothing; step! is stable" setup = [
    CreateSitesSetup,
] tags = [:potts, :qa] begin
    include(joinpath(@__DIR__, "shared", "call_allocs.jl"))
    using PottsDynamics, JET
    using PottsDynamics: CorePotts
    @testset "$(nameof(typeof(alg))) ($T)" for alg in (
                SequentialCPM(; proposal = Moore(1)),
                CheckerboardCPM(; proposal = Moore(1)),
            ),
            T in (Float64, Float32)

        # no other event: the creation of MCS 2 alone
        prob, _ = cs_problem(; T, rt = zeros(3))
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
        @test integ.stats.lifecycle.creations == 1
        # the MCSs without a creation allocate nothing (its trigger runs in each)
        Base.JLOptions().check_bounds == 1 || @test bytes[[1, 2, 4]] == zeros(Int, 3)
        @info "@create: bytes of the warm MCSs" alg T bytes
        @test_opt target_modules = (CorePotts, PottsDynamics) step!(integ)
        # a `[frozen]` kind: the creation skips its sites (`frozen = :skip`)
        prob, _, takes, _ = cf_problem(:skip; T)
        w = init(prob, alg; kw...)
        for _ in 1:4
            step!(w)
        end
        integ = init(prob, alg; kw...)
        for k in 1:4
            bytes[k] = call_allocated(step!, integ)
        end
        @test integ.stats.lifecycle.creations == 1
        @test integ.state.cell.volume[3] == count(takes)
        Base.JLOptions().check_bounds == 1 || @test bytes[[1, 2, 4]] == zeros(Int, 3)
        @test_opt target_modules = (CorePotts, PottsDynamics) step!(integ)
    end
end

@testitem "@create on the device (Float32)" setup = [
    GpuSetup, CreateSitesSetup,
] tags = [:potts, :gpu, :device] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
    backend = PottsDevices.device_backend()
    prob, σ = cs_problem(; T = Float32)
    sol = solve(prob, CheckerboardCPM(; proposal = Moore(1)); backend, saveat = 1)
    v = sol.u[4]
    ball = cs_ball(CorePotts.Lattice((24, 24)), (12.0, 12.0), 3.0)
    want = copy(σ)
    want[σ .== 3] .= 0
    want[ball] .= 4
    V = [count(==(c), σ) for c in 1:3]
    n = [count(ball .& (σ .== c)) for c in 1:2]
    @test Array(sol.u[3].ownership) == σ
    @test Array(v.ownership) == want
    @test Array(v.cell.volume)[1:4] == [V[1] - n[1], V[2] - n[2], 0, count(ball)]
    @test Array(v.cell.vt)[[1, 2, 4]] == Float32[V[1], V[2], count(ball)]
    @test Array(v.cell.kind)[4] == 2
    s = sol.stats.lifecycle
    @test (s.creations, s.removals, s.create_skipped) == (1, 1, 0)
    # a `[frozen]` wall: skipped by default, overwritten with `frozen = :overwrite`
    for mode in (:skip, :overwrite)
        prob, σ, takes, ball = cf_problem(mode; T = Float32)
        sol = solve(prob, CheckerboardCPM(; proposal = Moore(1)); backend, saveat = 1)
        want = copy(σ)
        want[takes] .= 3
        @test Array(sol.u[3].ownership) == σ
        @test Array(sol.u[4].ownership) == want
        @test Array(sol.u[4].cell.volume)[3] == count(takes)
        @test sol.stats.lifecycle.create_skipped ==
            (mode === :skip ? count(ball .& (σ .== 2)) : 0)
    end
end
