# `@remove … sites => ref` (G1b; D-332 P1, P2, D-344): the sites of a retiring cell join
# the cell its reference names; chains, cycles, ordered updates and a destination that
# divides or transitions in the same MCS

@testsetup module RetireIntoSetup
include(joinpath(@__DIR__, "shared", "call_allocs.jl"))
using PottsDynamics, Test
using PottsDynamics: CorePotts

# Every model holds its cells still: at this temperature every copy raises the energy, so
# the lifecycle alone changes the state. A destination's target volume `vt` gains the
# volume of each cell that joins it, so the joined cell is at rest too.
@potts_model RIInto begin
    # the contact weight `jc` is low enough that a corner site of a cube of the 3D Moore
    # neighborhood stays (26 neighbors)
    @structural_parameters begin
        dims = (24, 24)
        geometry = Square()
        jc = 4.0
    end
    @kinds medium A B
    @variables begin
        core(cell)::CellRef
        vt(cell) = 25.0
        acc(cell) = 0.0
        r(cell) = 0.0
        go(cell) = 0.0
    end
    @lattice Lattice(dims; geometry)
    @energy begin
        cells => 20.0 * (volume - vt)^2
        contacts => jc * (kind != neighbor_kind)
    end
    @remove cells(A, B) when = (mcs == 2) && (go > 0.5), sites => core,
        vt[core] += volume, acc[core] += r
    @sweep Metropolis(; temperature = 1.0e-9)
end

# a destination that divides (`dv`) or transitions (`tr`) in the MCS that cells join it
@potts_model RIEvents begin
    @kinds medium A B
    @variables begin
        core(cell)::CellRef
        vt(cell) = 25.0
        go(cell) = 0.0
        dv(cell) = 0.0
        tr(cell) = 0.0
        seen(cell) = 0.0
    end
    @lattice Lattice((24, 24))
    @energy begin
        cells => 20.0 * (volume - vt)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @remove cells(A, B) when = (mcs == 2) && (go > 0.5), sites => core, vt[core] += volume
    @transition cells(A) => B when = (mcs == 2) && (tr > 0.5), seen => vt
    @divide cells(A, B) when = (mcs == 2) && (dv > 0.5), normal = (1.0, 0.0),
        vt => Halve()
    @sweep Metropolis(; temperature = 1.0e-9)
end

# a chain of 18 cells, each retiring into the next but the last
@potts_model RIChain begin
    @kinds medium A B
    @variables begin
        core(cell)::CellRef
        vt(cell) = 9.0
    end
    @lattice Lattice((40, 40))
    @energy begin
        cells => 20.0 * (volume - vt)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @remove cells(A) when = mcs == 2, sites => core, vt[core] += volume
    @sweep Metropolis(; temperature = 1.0e-9)
end

# a cluster of a cytoplasm (C, the root) and a nucleus (N) that divides in the MCS that a
# cell of kind X joins the nucleus
@potts_model RICluster begin
    @kinds medium C N X
    @variables begin
        core(cell)::CellRef
        vt(cell) = 15.0
    end
    @lattice Lattice((24, 24))
    @energy begin
        cells => 20.0 * (volume - vt)^2
        contacts => 4.0 * (kind != neighbor_kind)
        clusters(C) => 1.0e-3 * (cluster_volume - 60.0)^2
    end
    @remove cells(X) when = mcs == 2, sites => core, vt[core] += volume
    @divide clusters(C) when = mcs == 2, normal = (1.0, 0.0), vt => Halve()
    @sweep Metropolis(; temperature = 1.0e-9)
end

"""
The ownership of `RICluster`'s three cells: the cytoplasm 1 (`i` in 2:11, 30 sites), the
nucleus 2 (`i` in 2:6, 15 sites) and cell 3 (`i` in 7:11, 15 sites) under the nucleus.
"""
function ri_cluster_blocks()
    σ = zeros(Int32, 24, 24)
    σ[2:11, 2:4] .= 1
    σ[2:6, 6:8] .= 2
    σ[7:11, 6:8] .= 3
    return σ
end

"""18 square cells of 3 × 3 sites on a 40 × 40 lattice, cell `c` numbered `c`."""
function ri_chain_blocks()
    σ = zeros(Int32, 40, 40)
    for c in 1:18
        i0, j0 = 2 + 4 * ((c - 1) % 9), 2 + 4 * ((c - 1) ÷ 9)
        σ[i0:(i0 + 2), j0:(j0 + 2)] .= c
    end
    return σ
end

"""`n` square cells of 5 × 5 sites on a 24 × 24 lattice, cell `c` numbered `c`."""
function ri_blocks(n)
    σ = zeros(Int32, 24, 24)
    for c in 1:n
        i0, j0 = 2 + 6 * ((c - 1) % 3), 2 + 6 * ((c - 1) ÷ 3)
        σ[i0:(i0 + 4), j0:(j0 + 4)] .= c
    end
    return σ
end

"""`n` cubic cells of 3 × 3 × 3 sites on a 14 × 14 × 6 lattice, cell `c` numbered
`c`."""
function ri_cubes(n)
    σ = zeros(Int32, 14, 14, 6)
    for c in 1:n
        i0, j0 = 2 + 4 * ((c - 1) % 3), 2 + 4 * ((c - 1) ÷ 3)
        σ[i0:(i0 + 2), j0:(j0 + 2), 2:4] .= c
    end
    return σ
end

"""
The problem of `RIInto` (`sys`, on ownership `σ`) with nine cells: 2, 3 and 4 retire
into 1; 5 into 6, which retires into 7 (a chain); 8 and 9 into each other (a cycle). `r`
is 0.1 c for cell `c`; the target volume `vt` of each cell is its volume.
"""
function ri_problem(;
        T = Float64, core = [0, 1, 1, 1, 6, 7, 0, 9, 8], sys = RIInto(; name = :ri),
        σ = ri_blocks(9)
    )
    go = [c in (2, 3, 4, 5, 6, 8, 9) ? 1.0 : 0.0 for c in 1:9]
    vt = [Float64(count(==(c), σ)) for c in 1:9]
    return PottsProblem(
        sys,
        [
            ownership => σ, kind => fill(:A, 9), :core => core, :go => go,
            :r => 0.1 .* (1:9), :vt => vt,
        ], (0, 4); T, capacity = 16
    )
end

"""The owners after the events of `ri_problem`'s nine cells (ownership `σ` before)."""
ri_owners(σ) = map(σ) do c
    c in (2, 3, 4) && return Int32(1)
    c in (5, 6) && return Int32(7)
    c in (8, 9) && return Int32(0)
    return c
end

"""The solution of `prob` by `alg`, saved at every MCS."""
ri_solve(prob, alg; kw...) = solve(prob, alg; saveat = 1, kw...)

"""
The bytes each of the first four MCSs of `prob` by `alg` allocates, the retirement of MCS 2
included, after a first integrator compiled every path; and that integrator.
"""
function ri_warm_allocated(prob, alg)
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

"""
The checks of `ri_problem` (ownership `σ`) solved by `alg`: the joins, the chain, the
cycle, the ordered updates and the moment trackers.
"""
function ri_check(prob, σ, alg)
    sol = ri_solve(prob, alg)
    u = sol.u
    V = count(==(Int32(1)), σ)
    # the state at time 3 holds the events of MCS 2; nothing moves after
    v = u[4]
    @test u[3].ownership == σ
    # 2, 3 and 4 join 1; 5 and 6 join 7 (the chain); 8 and 9 go to the medium
    @test v.ownership == ri_owners(σ)
    @test v.cell.volume[1:9] == [4V, 0, 0, 0, 0, 0, 3V, 0, 0]
    @test v.cell.kind[[1, 7]] == [1, 1]
    # the updates: in increasing cell number, so the float sums repeat exactly
    @test v.cell.vt[[1, 7]] == [4V, 3V]
    r = 0.1 .* (1:9)
    @test v.cell.acc[1] === ((0.0 + r[2]) + r[3]) + r[4]
    @test v.cell.acc[7] === (0.0 + r[5]) + r[6]
    @test all(iszero, v.cell.acc[[2, 3, 4, 5, 6, 8, 9]])
    # the moment trackers of the joined cells
    for c in (1, 7)
        is = findall(==(Int32(c)), v.ownership)
        @test v.cell.volume[c] == length(is)
    end
    @test sol.stats.lifecycle.removals == 7
    @test sol.stats.lifecycle.remove_unresolved == 2
    @test u[end].ownership == v.ownership
    return nothing
end

export RIInto, RIEvents, RIChain, RICluster, ri_blocks, ri_cubes, ri_chain_blocks,
    ri_cluster_blocks, ri_problem, ri_owners, ri_solve, ri_check, ri_warm_allocated
end

@testitem "@remove sites => ref: chains, cycles and ordered updates" setup = [
    RetireIntoSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    σ = ri_blocks(9)
    prob = ri_problem(; σ)
    @testset "$(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
        )
        ri_check(prob, σ, alg)
    end
end

@testitem "@remove sites => ref: chains, cycles and ordered updates (hex, 3D)" setup = [
    RetireIntoSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    hex = RIInto(; name = :ri, geometry = Hexagonal())
    cubes = RIInto(; name = :ri, dims = (14, 14, 6), jc = 0.5)
    @testset "$lat, $(nameof(typeof(alg)))" for (lat, sys, σ) in (
                ("hex", hex, ri_blocks(9)), ("3D", cubes, ri_cubes(9)),
            ),
            alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))

        ri_check(ri_problem(; sys, σ), σ, alg)
    end
end

@testitem "@remove sites => ref: a chain of 16 links resolves, one of 17 does not" setup = [
    RetireIntoSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    σ = ri_chain_blocks()
    # cell `c` retires into `c + 1`; cell 18 (kind B) stays. Cell 2 reaches 18 in 16
    # links, cell 1 in 17.
    prob = PottsProblem(
        RIChain(; name = :ch),
        [
            ownership => σ, kind => [fill(:A, 17); :B],
            :core => [collect(2:18); 0],
        ], (0, 4); capacity = 24
    )
    @testset "$(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
        )
        sol = ri_solve(prob, alg)
        v = sol.u[4]
        @test v.ownership == ifelse.(σ .== 1, Int32(0), ifelse.(σ .> 0, Int32(18), σ))
        @test v.cell.volume[18] == 16 * 9 + 9 && all(iszero, v.cell.volume[1:17])
        @test v.cell.vt[18] == 9.0 + 16 * 9.0
        @test v.cell.kind[18] == 2
        @test sol.stats.lifecycle.remove_unresolved == 1
        @test sol.stats.lifecycle.removals == 17
    end
end

@testitem "@remove sites => ref: an empty, own or medium-bound reference" setup = [
    RetireIntoSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    σ = ri_blocks(9)
    # 2 names nothing, 3 names 5, which goes to the medium in the same MCS, 4 itself
    prob = ri_problem(; core = [0, 0, 5, 4, 0, 0, 0, 0, 0])
    sol = ri_solve(prob, SequentialCPM())
    v = sol.u[4]
    @test all(c -> count(==(Int32(c)), v.ownership) == 0, (2, 3, 4, 5, 6, 8, 9))
    @test v.cell.volume[[1, 7]] == [25, 25]
    @test v.cell.vt[[1, 7]] == [25.0, 25.0] && all(iszero, v.cell.acc[1:9])
    @test sol.stats.lifecycle.remove_unresolved == 0
end

@testitem "@remove sites => ref: a destination that divides or transitions \
    (D-344)" setup = [RetireIntoSetup] tags = [:potts, :symbolic] begin
    using PottsDynamics
    σ = ri_blocks(5)
    # 2 joins 1, which divides; 4 joins 3, which transitions; 5 names 2 and stays
    prob = PottsProblem(
        RIEvents(; name = :ev),
        [
            ownership => σ, kind => fill(:A, 5), :core => [0, 1, 0, 3, 2],
            :go => [0.0, 1.0, 0.0, 1.0, 0.0], :dv => [1.0, 0.0, 0.0, 0.0, 0.0],
            :tr => [0.0, 0.0, 1.0, 0.0, 0.0],
        ], (0, 4); capacity = 8
    )
    @testset "$(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
        )
        sol = ri_solve(prob, alg)
        v = sol.u[4]
        # the plane through the joined centroid (i = 7) splits 1's and 2's old sites; the
        # daughter may take the slot that 2 freed
        d = v.ownership[findfirst(==(Int32(2)), σ)]
        @test !(d in (0, 1, 3, 4, 5))
        @test v.ownership[σ .== 1] == fill(Int32(1), 25)
        @test v.ownership[σ .== 2] == fill(d, 25)
        @test v.cell.volume[[1, d]] == [25, 25]
        # 5's reference to the removed cell 2 is reset before a daughter takes a slot
        @test v.cell.core[5] == 0
        # `vt` gained 25, then the division split it
        @test v.cell.vt[[1, d]] == [25.0, 25.0]
        # 3 transitions after 4 joins it: its rule reads the joined state
        @test v.cell.kind[3] == 2 && v.cell.volume[3] == 50
        @test v.cell.seen[3] == 50.0
        @test sol.stats.lifecycle.divisions == 1
        @test sol.stats.lifecycle.transitions == 1
        @test sol.stats.lifecycle.removals == 2
    end
end

@testitem "@remove sites => ref: a destination in a dividing cluster (D-376)" setup = [
    RetireIntoSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
    σ = ri_cluster_blocks()
    # 3 joins the nucleus 2, a member of the cluster of 1 that divides in the same MCS.
    # Without the join the plane would go through the cluster centroid i = 17 / 3; with
    # it, through i = 6.5, so each member splits in half: 1 by its rows, 2 into its own
    # sites and 3's
    prob = PottsProblem(
        RICluster(; name = :cl),
        [
            ownership => σ, kind => [:C, :N, :X], cluster => [1, 1, 3],
            :core => [0, 2, 2], :vt => [30.0, 15.0, 15.0],
        ], (0, 4); capacity = 8
    )
    @testset "$(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
        )
        sol = ri_solve(prob, alg)
        v = sol.u[4]
        @test sol.u[3].ownership == σ
        d1 = v.ownership[7, 2]
        d2 = v.ownership[7, 6]
        @test d1 != d2 && !(d1 in (0, 1, 2)) && !(d2 in (0, 1, 2))
        # rows 2:6 of the cytoplasm stay, rows 7:11 go to its daughter
        @test all(==(Int32(1)), v.ownership[2:6, 2:4])
        @test all(==(d1), v.ownership[7:11, 2:4])
        @test all(==(Int32(2)), v.ownership[σ .== 2])
        @test all(==(d2), v.ownership[σ .== 3])
        @test v.cell.volume[[1, 2, d1, d2]] == [15, 15, 15, 15]
        @test v.cell.vt[[1, 2, d1, d2]] == [15.0, 15.0, 15.0, 15.0]
        @test v.cell.kind[[1, 2, d1, d2]] == [1, 2, 1, 2]
        # the daughters form one new cluster
        cl = v.cell.cluster
        @test cl[[1, 2]] == [1, 1] && cl[d1] == cl[d2] && cl[d1] in (d1, d2)
        @test v.cell.cluster_volume ==
            CorePotts.recompute_cluster_volume(Array(v.ownership), cl)
        # one cluster division in the same MCS: a division for each of its two members
        s = sol.stats.lifecycle
        @test s.divisions == 2 && s.removals == 1 && s.deferred == 0
        @test sol.u[end].ownership == v.ownership
    end
end

@testitem "@remove sites => ref: a dividing destination takes its plane after the join \
    (D-385)" setup = [RetireIntoSetup] tags = [:potts, :symbolic] begin
    using PottsDynamics
    # 2 joins 1, which divides on the normal centroid() .- c₀: the plane is taken again in
    # the held round, from the joined moments (`_lc_replay_count!`). Cell 1 is i ∈ 2:6,
    # cell 2 i ∈ 8:12 (j ∈ 2:6 both): the centroid is (4, 4) before the join, (7, 4) after
    # it.
    @potts_model RIPlane begin
        @structural_parameters c₀ = (7.0, 10.0)
        @kinds medium A
        @variables begin
            core(cell)::CellRef
            vt(cell) = 25.0
            go(cell) = 0.0
            dv(cell) = 0.0
        end
        @lattice Lattice((24, 24))
        @energy begin
            cells => 20.0 * (volume - vt)^2
            contacts => 4.0 * (kind != neighbor_kind)
        end
        @remove cells(A) when = (mcs == 2) && (go > 0.5), sites => core,
            vt[core] += volume
        @divide cells(A) when = (mcs == 2) && (dv > 0.5),
            normal = centroid() .- c₀, side = CanonicalSide()
        @sweep Metropolis(; temperature = 1.0e-9)
    end
    σ = ri_blocks(2)
    u0 = [
        ownership => σ, kind => [:A, :A], :core => [0, 1], :go => [0.0, 1.0],
        :dv => [1.0, 0.0],
    ]
    joined = (σ .== 1) .| (σ .== 2)
    @testset "$(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
        )
        # c₀ = (7, 10): the joined normal is (0, -6), so the daughter takes the rows
        # j < 4 of the joined cell (20 sites); the normal before the join, (-3, -6),
        # would cut it obliquely
        sol = ri_solve(PottsProblem(RIPlane(; name = :p), u0, (0, 4); capacity = 4), alg)
        v = sol.u[4]
        d = v.ownership[2, 2]
        @test !(d in (0, 1))
        rows = [joined[i, j] && j < 4 for i in 1:24, j in 1:24]
        @test findall(==(d), v.ownership) == findall(rows)
        @test count(==(Int32(1)), v.ownership) == 30
        s = sol.stats.lifecycle
        @test s.divisions == 1 && s.removals == 1 && s.zero_normal_skips == 0
        # c₀ = (7, 4): the normal is zero only after the join, so the division is
        # skipped in the held round (before it, (-3, 0) would split the cell)
        prob = PottsProblem(RIPlane(; name = :p, c₀ = (7.0, 4.0)), u0, (0, 4); capacity = 4)
        sol = @test_logs (:warn, r"zero vector") ri_solve(prob, alg)
        v = sol.u[4]
        @test findall(==(Int32(1)), v.ownership) == findall(joined)
        s = sol.stats.lifecycle
        @test s.divisions == 0 && s.zero_normal_skips == 1 && s.removals == 1
        @test count(>(0), v.cell.volume) == 1
    end
end

@testitem "@remove sites => ref: a dividing cluster root takes its plane after the join \
    (D-385)" setup = [RetireIntoSetup] tags = [:potts, :symbolic] begin
    using PottsDynamics
    # 3 joins the root 1 of the cluster {1, 2}, which divides on the normal centroid() .- c₀
    # of the cluster: the plane stage evaluates it again in the held round. The cluster
    # centroid is (17/3, 13/3) before the join and (6.5, 5) after it.
    @potts_model RIClusterPlane begin
        @structural_parameters c₀ = (6.0, 5.0)
        @kinds medium C N X
        @variables begin
            core(cell)::CellRef
            vt(cell) = 15.0
        end
        @lattice Lattice((24, 24))
        @energy begin
            cells => 20.0 * (volume - vt)^2
            contacts => 4.0 * (kind != neighbor_kind)
            clusters(C) => 1.0e-3 * (cluster_volume - 60.0)^2
        end
        @remove cells(X) when = mcs == 2, sites => core, vt[core] += volume
        @divide clusters(C) when = mcs == 2, normal = centroid() .- c₀,
            side = CanonicalSide()
        @sweep Metropolis(; temperature = 1.0e-9)
    end
    σ = ri_cluster_blocks()
    u0 = [
        ownership => σ, kind => [:C, :N, :X], cluster => [1, 1, 3], :core => [0, 0, 1],
        :vt => [30.0, 15.0, 15.0],
    ]
    @testset "$(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
        )
        # c₀ = (6, 5): the joined normal is (0.5, 0), so the root's sites at i ≥ 7 (its
        # rows 7:11 and 3's old sites) go to its daughter and the nucleus (i ≤ 6) keeps
        # all of its; the normal before the join, (-1/3, -2/3), points elsewhere
        prob = PottsProblem(RIClusterPlane(; name = :c), u0, (0, 4); capacity = 8)
        sol = ri_solve(prob, alg)
        v = sol.u[4]
        d1 = v.ownership[7, 2]
        @test !(d1 in (0, 1, 2))
        @test all(==(Int32(1)), v.ownership[2:6, 2:4])
        @test all(==(d1), v.ownership[7:11, 2:4])
        @test all(==(d1), v.ownership[σ .== 3])
        @test all(==(Int32(2)), v.ownership[σ .== 2])
        s = sol.stats.lifecycle
        # two member divisions; the nucleus's daughter gets no site
        @test s.divisions == 2 && s.empty_daughters == 1 && s.zero_normal_skips == 0
        # c₀ = (6.5, 5): the cluster normal is zero only after the join: skipped
        prob = PottsProblem(
            RIClusterPlane(; name = :c, c₀ = (6.5, 5.0)), u0, (0, 4); capacity = 8
        )
        sol = @test_logs (:warn, r"zero vector") ri_solve(prob, alg)
        v = sol.u[4]
        @test all(==(Int32(1)), v.ownership[(σ .== 1) .| (σ .== 3)])
        @test all(==(Int32(2)), v.ownership[σ .== 2])
        s = sol.stats.lifecycle
        @test s.divisions == 0 && s.zero_normal_skips == 1 && s.removals == 1
    end
end

@testitem "@remove sites => ref: invalid rules" setup = [
    RetireIntoSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    # updates without a destination
    @test_throws "sites => ref" PottsDynamics.remove(
        cells(1); when = true, writes = [1 => 2]
    )
    @potts_model RINotRef begin
        @kinds medium A
        @variables p(cell) = 0.0
        @lattice Lattice((8, 8))
        @remove cells(A) when = volume < 2, sites => p
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(RINotRef(; name = :e))
    @test_throws "reference of the" mtkcompile(RINotRef(; name = :e))
    @potts_model RIHop begin
        @kinds medium A
        @variables c1(cell)::CellRef
        @lattice Lattice((8, 8))
        @remove cells(A) when = volume < 2, sites => c1[c1]
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(RIHop(; name = :e))
    @test_throws "reads another cell" mtkcompile(RIHop(; name = :e))
    # a draw in the destination: `_is_ref` accepts an `ifelse` with a reference branch
    @potts_model RIDraw begin
        @kinds medium A
        @variables c1(cell)::CellRef
        @lattice Lattice((8, 8))
        @remove cells(A) when = volume < 2, sites => ifelse(rand() < 0.5, c1, 0)
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(RIDraw(; name = :e))
    @test_throws "draws a random number" mtkcompile(RIDraw(; name = :e))
    # `sites => …` twice, and a nonzero integer destination
    (; cells, sites) = PottsDynamics.DSL
    @test_throws ArgumentError PottsDynamics.remove(
        cells(1), sites => 0, sites => 0; when = true
    )
    @test_throws "given twice" PottsDynamics.remove(
        cells(1), sites => 0, sites => 0; when = true
    )
    @test_throws ArgumentError PottsDynamics.remove(cells(1), sites => 2; when = true)
    @test_throws "got `sites => 2`" PottsDynamics.remove(cells(1), sites => 2; when = true)
    @potts_model RIOther begin
        @kinds medium A
        @variables begin
            c1(cell)::CellRef
            c2(cell)::CellRef
            x(cell) = 0.0
        end
        @lattice Lattice((8, 8))
        @remove cells(A) when = volume < 2, sites => c1, x[c2] += 1.0
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(RIOther(; name = :e))
    @test_throws "adds to the destination" mtkcompile(RIOther(; name = :e))
    @potts_model RITwice begin
        @kinds medium A
        @variables begin
            c1(cell)::CellRef
            x(cell) = 0.0
        end
        @lattice Lattice((8, 8))
        @remove cells(A) when = volume < 2, sites => c1, x[c1] += 1.0, x[c1] -= 2.0
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(RITwice(; name = :e))
    @test_throws "updated twice" mtkcompile(RITwice(; name = :e))
    @potts_model RIRefTarget begin
        @kinds medium A
        @variables begin
            c1(cell)::CellRef
            c2(cell)::CellRef
        end
        @lattice Lattice((8, 8))
        @remove cells(A) when = volume < 2, sites => c1, c2[c1] += 1
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(RIRefTarget(; name = :e))
    @test_throws "not a reference" mtkcompile(RIRefTarget(; name = :e))
    # a compound write in `@transition`: refused when the macro expands
    err = try
        @eval @potts_model RITransitionWrite begin
            @kinds medium A B
            @variables begin
                c1(cell)::CellRef
                x(cell) = 0.0
            end
            @lattice Lattice((8, 8))
            @transition cells(A) => B when = volume < 2, x[c1] += 1.0
            @sweep Metropolis(; temperature = 1.0)
        end
        nothing
    catch e
        e
    end
    @test err isa LoadError && err.error isa ArgumentError
    @test occursin("compound write", err.error.msg)
    @potts_model RIPieces begin
        @kinds medium A
        @variables c1(cell)::CellRef
        @lattice Lattice((8, 8))
        @energy cells => 1.0 * pieces
        @remove cells(A) when = volume < 2, sites => c1
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(RIPieces(; name = :e))
    @test_throws "pieces" mtkcompile(RIPieces(; name = :e))
end

@testitem "@remove sites => ref: warm MCSs allocate as with the medium; step! is \
    stable" setup = [RetireIntoSetup] tags = [:potts, :qa] begin
    using PottsDynamics, JET
    using PottsDynamics: CorePotts
    @testset "$(nameof(typeof(alg))) ($T)" for alg in (
                SequentialCPM(; proposal = Moore(1)),
                CheckerboardCPM(; proposal = Moore(1)),
            ),
            T in (Float64, Float32)

        bytes, integ = ri_warm_allocated(ri_problem(; T), alg)
        # the retirement ran in the measured MCSs
        @test integ.stats.lifecycle.removals == 7
        # every MCS allocates as much as with the retirement to the medium: the event MCS
        # only what the backend's launches allocate (the tasks of a threaded CPU launch,
        # `SiteWalk`)
        medium, _ = ri_warm_allocated(ri_problem(; T, core = zeros(Int, 9)), alg)
        @test bytes == medium
        # the other MCSs nothing; under `--check-bounds=yes` the lifecycle check of a
        # retirement to the medium allocates 48 bytes, on `main` too
        Base.JLOptions().check_bounds == 1 || @test bytes[[1, 2, 4]] == zeros(Int, 3)
        @test_opt target_modules = (CorePotts, PottsDynamics) step!(integ)
    end
end

@testitem "@remove sites => ref on the device (Float32)" setup = [
    GpuSetup, RetireIntoSetup,
] tags = [:potts, :gpu, :device] begin
    using PottsDynamics
    backend = PottsDevices.device_backend()
    σ = ri_blocks(9)
    sol = solve(
        ri_problem(; T = Float32), CheckerboardCPM(; proposal = Moore(1)); backend,
        saveat = 1
    )
    v = sol.u[4]
    @test Array(v.ownership) == ri_owners(σ)
    @test Array(v.cell.volume)[1:9] == [100, 0, 0, 0, 0, 0, 75, 0, 0]
    acc = Array(v.cell.acc)
    r = Float32.(0.1 .* (1:9))
    @test acc[1] === ((0.0f0 + r[2]) + r[3]) + r[4]
    @test acc[7] === (0.0f0 + r[5]) + r[6]
    @test sol.stats.lifecycle.remove_unresolved == 2
end
