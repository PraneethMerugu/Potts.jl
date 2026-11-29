# The read sets of the copy step (`CPMFunction.reads`): what the compiler emits for edge
# energies, angle energies, cell references and folds over the cells, that they cover every
# read of another cell's state, and that CheckerboardCPM on the CPU then runs a phase as
# one launch only when no work item reads a cell that another item can change. The phase
# check itself is tested in lib/CorePotts/test/checkerboard_passes_tests.jl.

@testsetup module ReadSetsSetup
using Potts, Test
using Potts: CorePotts
using Random: Xoshiro
const CP = CorePotts

# the read set of cell c in state u, as a vector (`nothing` without read sets)
function read_set(prob, u, c)
    r = prob.f.reads
    r === nothing && return nothing
    ctx = (; lattice = prob.lattice, contact = prob.contact, prob.relations...)
    return r(u, prob.p, Int32(c), ctx, (acc, d) -> push!(acc, Int(d)), Int[])
end

# Random copies (Moore(1) sources) between two owners on the states of a short run
function random_copies(prob; n = 400, rng = Xoshiro(3))
    sol = solve(remake(prob; tspan = (0, 4)), SequentialCPM(); saveat = [0, 2, 4])
    lat = prob.lattice
    R = CP.relation(Moore(1), lat)
    out = Tuple{Any, Any}[]
    for u in sol.u, _ in 1:n
        t = rand(rng, 1:length(u.ownership))
        x = CP.coordinates(lat, t)
        ins, y = CP.shift(lat, x, R.offsets[rand(rng, 1:length(R))])
        ins || continue
        s = CP.linear_index(lat, y)
        u.ownership[t] == u.ownership[s] && continue
        push!(out, (u, CP.Proposal(t, s, x, 1, u.ownership[t], u.ownership[s])))
    end
    return out
end

# The cells besides `old` and `new` whose state the copy-step functions read through
# `CorePotts.read_cell`, and the cells their read sets allow: per copy, (logged, allowed)
function logged_reads(prob, u, prop)
    log = Int[]
    ctx = (;
        lattice = prob.lattice, contact = prob.contact, prob.relations..., read_log = log,
    )
    f = prob.f
    f.delta_H(u, prob.p, prop, ctx)
    f.constraint(u, prob.p, prop, ctx)
    f.temperature(u, prob.p, prop, ctx)
    f.bias(u, prob.p, prop, ctx)
    a = deepcopy(u)
    a.ownership[prop.target] = prop.new
    f.commit!(a, prob.p, prop, ctx)
    own = (Int(prop.old), Int(prop.new))
    allowed = Set{Int}(own)
    for c in own
        c == 0 || union!(allowed, read_set(prob, u, c))
    end
    return setdiff(Set(log), own, (0,)), allowed
end

# Six 2² cells in a zigzag (the chain) and unlinked 2² cells on a grid below them, on a
# lattice of `dims`; returns the ownership and the number of cells. A chain this compact
# often lies within one work item's copy zone, so phases with chain copies can run as one
# launch.
function compact_layout(dims; side = 2, gap = 6)
    σ = zeros(Int32, dims)
    for c in 1:6
        x0 = 2 + (c - 1) * side
        y0 = 6 + (iseven(c) ? side : 0)
        σ[x0:(x0 + side - 1), y0:(y0 + side - 1)] .= c
    end
    n = 6
    for x0 in 2:gap:(dims[1] - side - 1), y0 in 16:gap:(dims[2] - side - 1)
        n += 1
        σ[x0:(x0 + side - 1), y0:(y0 + side - 1)] .= n
    end
    return σ, n
end

# the model functions without their read sets (a negative control)
function without_reads(f::CP.CPMFunction)
    return CP.CPMFunction(
        f.delta_H, f.commit!, f.constraint, f.temperature, f.bias, f.phases, f.lifecycle,
        f.acceptance, f.attempts, f.footprint, f.fingerprint, f.sys, f.track,
        f.connectivity, nothing
    )
end

"""
`m` MCS of `CheckerboardCPM` on the host, with every phase that the check runs as one
launch also run item by item in isolation: each work item makes its attempts on a copy of
the state from the start of the phase, with no other item's copies, and then on the live
state after the items before it. A phase is a correct coloring when every item makes the
same copies with the same ΔH both ways. Phases that the check runs inline run inline, as
in production. The problem must have `track = (:energy_change,)`. Returns the phases, the
inline phases, the items that made copies in a coloring phase, and those whose copies or
ΔH differ.
"""
function isolation_check(prob; m = 3)
    integ = init(prob, CheckerboardCPM(); save_start = false)
    cache = integ.cache
    a0 = cache.args
    l = cache.layout
    lat = a0.ctx.lattice
    nphase = ninline = nitems = nmiss = 0
    for mcs in 0:(m - 1)
        for q in eachindex(cache.order)
            r, _, _, _ = CP.draw(a0.key, mcs, q, CP.STREAM_COLOR_ORDER, 2)
            cache.order[q] = CP.bounded(r, l.k^ndims(lat)) + 1
        end
        for q in eachindex(cache.order)
            off = CP.phase_offset(l, cache.order[q])
            a = CP._with_round(a0, (; integ.p, mcs, off, q))
            ctx = CP.sweep_ctx(a0.ctx, mcs)
            sa = CP._stay_args(a)
            nphase += 1
            if CP._phase_conflict!(a0.st, cache, lat, l, off, integ.p, ctx)
                ninline += 1
                for I in CartesianIndices(l.nblocks)
                    CP.block_stay!(Tuple(I) .- 1, sa..., Val(true))
                end
                continue
            end
            st0 = deepcopy(a0.st)
            round = (; integ.p, mcs, off, q)
            for I in CartesianIndices(l.nblocks)
                bc = Tuple(I) .- 1
                # the item alone on the state from the start of the phase, then live, each
                # with a track accumulator of its own (round values replace launch values)
                alone = (; a0.tk.track, acc = zero(a0.tk.acc))
                live = (; a0.tk.track, acc = zero(a0.tk.acc))
                one = CP._with_round(a0, (; round..., st = deepcopy(st0), tk = alone))
                CP.block_stay!(bc, CP._stay_args(one)..., Val(false))
                CP.block_stay!(
                    bc, CP._stay_args(CP._with_round(a0, (; round..., tk = live)))...,
                    Val(false)
                )
                (any(!iszero, alone.acc) || any(!iszero, live.acc)) || continue
                nitems += 1
                tol = sqrt(eps(eltype(live.acc)))
                nmiss += !isapprox(alone.acc, live.acc; rtol = tol, atol = tol)
            end
        end
        cell = a0.st.cell
        if hasproperty(cell, :anchor)
            for c in eachindex(cell.volume)
                CP._recenter!(cell, lat, c, cell.volume[c])
            end
        end
    end
    return (; nphase, ninline, nitems, nmiss)
end

export read_set, random_copies, logged_reads, without_reads, isolation_check,
    compact_layout
end

@testitem "read sets: the compiler emits the cells each term reads" setup = [
    OrderedSetup, ReadSetsSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    @potts_model RSChain begin
        @kinds medium seg
        @relationship chain(cell, cell) ordered = true
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy begin
            cells => (volume - 25)^2
            edges(chain) => (distance - 5)^2
            angles(chain) => 300.0 * curvature^2
        end
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model RSRef begin
        @kinds medium seg
        @variables partner(cell)::CellRef
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 25)^2
        @drive copy => 0.1 * separation(partner[old], partner[new])[1]
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model RSPlain begin
        @kinds medium seg
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 25)^2
        @sweep Metropolis(; temperature = 8.0)
    end
    σ = zigzag((40, 24))
    chain = PottsProblem(
        RSChain(; name = :c), [ownership => σ, :chain => ZIGZAG_LINKS], (0, 1)
    )
    u = chain.u0
    # the link partners (edges) and the chain neighbors two links deep (angles)
    @test Set(read_set(chain, u, 3)) == Set([1, 2, 4, 5])
    @test Set(read_set(chain, u, 1)) ⊆ Set([0, 2, 3])
    @test 2 in read_set(chain, u, 1) && 3 in read_set(chain, u, 1)
    @test Set(read_set(chain, u, 6)) ⊆ Set([0, 4, 5])
    # a reference: one visit per referent, `partner[old]` and `partner[new]` alike
    partner = [4, 5, 6, 1, 2, 3]
    ref = PottsProblem(
        RSRef(; name = :r), [ownership => σ, kind => fill(:seg, 6), :partner => partner],
        (0, 1)
    )
    @test all(c -> read_set(ref, ref.u0, c) == [partner[c]], 1:6)
    # a model that reads no other cell has no read sets
    plain = PottsProblem(
        RSPlain(; name = :p), [ownership => σ, kind => fill(:seg, 6)], (0, 1)
    )
    @test plain.f.reads === nothing
end

@testitem "read sets: they cover every read of another cell in the copy step" setup = [
    OrderedSetup, ReadSetsSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    @potts_model RSCovChain begin
        @kinds medium seg
        @relationship chain(cell, cell) ordered = true
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy begin
            cells => (volume - 25)^2
            edges(chain) => (distance - 5)^2
            angles(chain) => 300.0 * curvature^2 + 2.0 * (π - angle)^2
        end
        @sweep Metropolis(; temperature = 8.0)
    end
    # Starruß Eq 9 in a drive: references two links along the chain
    @potts_model RSCovRod begin
        @kinds medium seg
        @relationship chain(cell, cell) ordered = true
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 25)^2
        @drive copy => -2.0 * (
            chord_dot(chain, old, direction[1], direction[2]) +
                chord_dot(chain, new, direction[1], direction[2])
        )
        @sweep Metropolis(; temperature = 2.0)
    end
    σ = zigzag((40, 24))
    op = [ownership => σ, :chain => ZIGZAG_LINKS]
    for sys in (RSCovChain(; name = :c), RSCovRod(; name = :r))
        prob = PottsProblem(sys, op, (0, 1))
        nother = nmissed = 0
        for (u, prop) in random_copies(prob)
            logged, allowed = logged_reads(prob, u, prop)
            nother += !isempty(logged)
            nmissed += !issubset(logged, allowed)
        end
        @test nother > 50                    # the copy step reads other cells
        @test nmissed == 0
    end
end

@testitem "read sets: references in constraints, on-copy updates and chains" setup = [
    OrderedSetup, ReadSetsSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    @potts_model RSCovDeref begin
        @kinds medium seg
        @variables partner(cell)::CellRef
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 25)^2
        @drive copy => 0.1 * volume[partner[new]]
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model RSCovConstraint begin
        @kinds medium seg
        @variables partner(cell)::CellRef
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 25)^2
        @constraint volume[partner[new]] > 2
        @sweep Metropolis(; temperature = 8.0)
    end
    # the on-copy value reads another cell, and the energy reads the value
    @potts_model RSCovOnCopy begin
        @kinds medium seg
        @variables begin
            partner(cell)::CellRef
            tag(cell) = 1.0
        end
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 25 - tag)^2
        @on_copy tag[new] ~ tag[partner[old]]
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model RSCovTwoDeep begin
        @kinds medium seg
        @variables partner(cell)::CellRef
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 25)^2
        @drive copy => 0.1 * volume[partner[partner[new]]]
        @sweep Metropolis(; temperature = 8.0)
    end
    σ = zigzag((40, 24))
    partner = [4, 5, 6, 2, 3, 1]
    op = [ownership => σ, kind => fill(:seg, 6), :partner => partner]
    two = PottsProblem(RSCovTwoDeep(; name = :t), op, (0, 1))
    @test all(c -> partner[c] in read_set(two, two.u0, c), 1:6)
    @test all(c -> partner[partner[c]] in read_set(two, two.u0, c), 1:6)
    models = (
        RSCovDeref(; name = :d), RSCovConstraint(; name = :k), RSCovOnCopy(; name = :o),
        RSCovTwoDeep(; name = :t),
    )
    for sys in models
        prob = PottsProblem(sys, op, (0, 1))
        nother = nmissed = 0
        for (u, prop) in random_copies(prob)
            logged, allowed = logged_reads(prob, u, prop)
            nother += !isempty(logged)
            nmissed += !issubset(logged, allowed)
        end
        @test nother > 50                    # the copy step reads other cells
        @test nmissed == 0
    end
end

@testitem "read sets: written and mixed references" setup = [
    OrderedSetup, ReadSetsSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    # The copy writes the gainer's reference from the loser's (no copy reads `partner`)
    @potts_model RSWritten begin
        @kinds medium seg
        @relationship chain(cell, cell) ordered = true
        @variables partner(cell)::CellRef
        @lattice Lattice((48, 32); boundary = Closed(), neighborhood = Moore(1))
        @energy begin
            cells => (volume - 4)^2
            edges(chain) => (distance - 2)^2
        end
        @on_copy partner[new] ~ partner[old]
        @sweep Metropolis(; temperature = 8.0)
    end
    # The written value `other[old]` is a cell that a later attempt of the same work item
    # reads through `partner[new]`, so it is in the read set of `old`
    @potts_model RSWrittenDrive begin
        @kinds medium seg
        @relationship chain(cell, cell) ordered = true
        @variables begin
            partner(cell)::CellRef
            other(cell)::CellRef
        end
        @lattice Lattice((48, 32); boundary = Closed(), neighborhood = Moore(1))
        @energy begin
            cells => (volume - 4)^2
            edges(chain) => (distance - 2)^2
        end
        @drive copy => 4.0 * centroid(partner[new], 1)
        @on_copy partner[new] ~ other[old]
        @sweep Metropolis(; temperature = 8.0)
    end
    # a referent that is `old`'s reference or `new`'s by a condition on both cells
    @potts_model RSMixed begin
        @kinds medium seg
        @variables partner(cell)::CellRef
        @lattice Lattice((48, 32); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 4)^2
        @drive copy => 0.1 * centroid(
            ifelse(volume[old] > volume[new], partner[old], partner[new]), 1
        )
        @sweep Metropolis(; temperature = 8.0)
    end
    σ, n = compact_layout((48, 32))
    partners = vcat([4, 5, 6, 1, 2, 3], zeros(Int, n - 6))
    others = vcat([3, 1, 2, 6, 4, 5], zeros(Int, n - 6))
    op = [
        ownership => σ, kind => fill(:seg, n), :partner => partners,
        :chain => ZIGZAG_LINKS,
    ]
    kw = (; seed = 4, track = (:energy_change,))
    written = PottsProblem(RSWritten(; name = :w), op, (0, 4); kw...)
    drive = PottsProblem(RSWrittenDrive(; name = :d), [op; :other => others], (0, 4); kw...)
    @test all(c -> others[c] in read_set(drive, drive.u0, c), 1:6)
    @test all(c -> partners[c] in read_set(drive, drive.u0, c), 1:6)
    # not every cell: at most two link partners, `partner[c]` and `other[c]`
    @test all(c -> length(read_set(drive, drive.u0, c)) <= 4, 1:6)
    for prob in (written, drive)
        for alg in (SequentialCPM(), CheckerboardCPM())
            @test Symbol(solve(prob, alg).retcode) === :Success
        end
        r = isolation_check(prob)
        @test r.nmiss == 0
        @test r.nitems > 100
    end
    # A written value that is read through the written reference again: one item's later
    # attempts follow it from cell to cell (partner³(c) and further), so the read set is
    # every cell. Written one level deep, it stays the narrow set. A one-level write read
    # two references deep follows the written value one cell further: every cell.
    @potts_model RSIterated begin
        @kinds medium seg
        @variables partner(cell)::CellRef
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 25)^2
        @drive copy => 0.1 * centroid(partner[new], 1)
        @on_copy partner[new] ~ partner[partner[old]]
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model RSOneLevel begin
        @kinds medium seg
        @variables partner(cell)::CellRef
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 25)^2
        @drive copy => 0.1 * centroid(partner[new], 1)
        @on_copy partner[new] ~ partner[old]
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model RSTwoDeepWritten begin
        @kinds medium seg
        @variables begin
            partner(cell)::CellRef
            other(cell)::CellRef
        end
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 25)^2
        @drive copy => 0.1 * volume[partner[partner[new]]]
        @on_copy partner[new] ~ other[old]
        @sweep Metropolis(; temperature = 8.0)
    end
    ring = [2, 3, 4, 5, 6, 1]
    zop = [ownership => zigzag((40, 24)), kind => fill(:seg, 6), :partner => ring]
    iterated = PottsProblem(RSIterated(; name = :i), zop, (0, 2))
    every = 1:length(iterated.u0.cell.volume)
    @test all(c -> read_set(iterated, iterated.u0, c) == every, 1:6)
    @test Symbol(solve(iterated, CheckerboardCPM()).retcode) === :Success
    one = PottsProblem(RSOneLevel(; name = :o), zop, (0, 2))
    @test all(c -> read_set(one, one.u0, c) == [ring[c]], 1:6)
    deep = PottsProblem(
        RSTwoDeepWritten(; name = :t), [zop; :other => [3, 4, 5, 6, 1, 2]], (0, 2)
    )
    @test all(c -> read_set(deep, deep.u0, c) == 1:length(deep.u0.cell.volume), 1:6)
    # A chain query on a written reference walks one link per copy within one work item
    # (next(1), next²(1), …), plain or under an `ifelse`: every cell. A chain query on a
    # cell of the copy, and a written reference read at a cell named by an unwritten one,
    # stay narrow.
    @potts_model RSNextWritten begin
        @kinds medium seg
        @relationship chain(cell, cell) ordered = true
        @variables partner(cell)::CellRef
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * centroid(partner[new], 1)
        @on_copy partner[new] ~ next(chain, partner[old])
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model RSNextIfelse begin
        @kinds medium seg
        @relationship chain(cell, cell) ordered = true
        @variables partner(cell)::CellRef
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * centroid(partner[new], 1)
        @on_copy partner[new] ~ ifelse(mcs > 0, partner[old], next(chain, partner[old]))
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model RSNextOld begin
        @kinds medium seg
        @relationship chain(cell, cell) ordered = true
        @variables partner(cell)::CellRef
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * centroid(partner[new], 1)
        @on_copy partner[new] ~ next(chain, old)
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model RSThroughOther begin
        @kinds medium seg
        @relationship chain(cell, cell) ordered = true
        @variables begin
            partner(cell)::CellRef
            other(cell)::CellRef
        end
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * centroid(partner[new], 1)
        @on_copy partner[new] ~ partner[other[old]]
        @sweep Metropolis(; temperature = 8.0)
    end
    σ8 = zeros(Int32, 40, 24)
    for c in 1:8
        σ8[(2 + 4 * (c - 1)):(4 + 4 * (c - 1)), 3:5] .= c
    end
    op8 = [
        ownership => σ8, kind => fill(:seg, 8), :partner => fill(1, 8),
        :chain => [(i, i + 1) for i in 1:7],
    ]
    for sys in (RSNextWritten(; name = :n), RSNextIfelse(; name = :f))
        prob = PottsProblem(sys, op8, (0, 2))
        cap = length(prob.u0.cell.volume)
        @test all(c -> read_set(prob, prob.u0, c) == 1:cap, 1:8)
    end
    narrow = (
        (RSNextOld(; name = :o), []),
        (RSThroughOther(; name = :t), [:other => collect(8:-1:1)]),
    )
    for (sys, extra) in narrow
        prob = PottsProblem(sys, [op8; extra], (0, 2))
        cap = length(prob.u0.cell.volume)
        @test all(c -> length(read_set(prob, prob.u0, c)) < cap, 1:8)
        @test Symbol(solve(prob, CheckerboardCPM()).retcode) === :Success
    end
    # the referent is not one cell's: the read set is every cell
    mixed = PottsProblem(RSMixed(; name = :m), op[1:3], (0, 4); capacity = n + 2, kw...)
    @test all(c -> read_set(mixed, mixed.u0, c) == 1:(n + 2), 1:n)
    @test Symbol(solve(mixed, CheckerboardCPM()).retcode) === :Success
    @test isolation_check(mixed).nmiss == 0
end

@testitem "read sets: values that reach a cell index" setup = [
    OrderedSetup, ReadSetsSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    # A numeric cell variable read as a cell (`root`) and stepped on copy: one item's later
    # attempts read cells 2, 3, …, 8, directly or through a reference it is written to
    @potts_model RSIdxStep begin
        @kinds medium seg
        @variables idx(cell)
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * centroid(root(idx[new]), 1)
        @on_copy idx[new] ~ ifelse(idx[old] < 8, idx[old] + 1, idx[old])
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model RSIdxThroughRef begin
        @kinds medium seg
        @variables begin
            idx(cell)
            partner(cell)::CellRef
        end
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * centroid(partner[new], 1)
        @on_copy idx[new] ~ ifelse(idx[old] < 8, idx[old] + 1, idx[old])
        @on_copy partner[new] ~ root(idx[new])
        @sweep Metropolis(; temperature = 8.0)
    end
    # Nothing written, but the copies change the volume: as an index, or in the condition
    # that picks the referent, it names other cells at later attempts
    @potts_model RSVolumeIndex begin
        @kinds medium seg
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * centroid(root(volume[new]), 1)
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model RSVolumeCondition begin
        @kinds medium seg
        @variables begin
            partner(cell)::CellRef
            other(cell)::CellRef
        end
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * centroid(ifelse(volume[new] > 9, partner[new], other[new]), 1)
        @sweep Metropolis(; temperature = 8.0)
    end
    σ8 = zeros(Int32, 40, 24)
    for c in 1:8
        σ8[(2 + 4 * (c - 1)):(4 + 4 * (c - 1)), 3:5] .= c
    end
    op8 = [ownership => σ8, kind => fill(:seg, 8)]
    every = (
        (RSIdxStep(; name = :s), [:idx => fill(1.0, 8)]),
        (RSIdxThroughRef(; name = :r), [:idx => fill(1.0, 8), :partner => fill(1, 8)]),
        (RSVolumeIndex(; name = :v), []),
        (RSVolumeCondition(; name = :c), [:partner => fill(1, 8), :other => fill(2, 8)]),
    )
    for (sys, extra) in every
        prob = PottsProblem(sys, [op8; extra], (0, 2))
        cap = length(prob.u0.cell.volume)
        @test all(c -> read_set(prob, prob.u0, c) == 1:cap, 1:8)
    end
    # A numeric variable written on copy but never a cell index, or written one level deep
    # as references are, keeps the narrow set; so does a numeric index of an unwritten
    # variable, read as the cell it names (`q[idx[new]]` is `q[root(idx[new])]`)
    @potts_model RSIdxCounter begin
        @kinds medium seg
        @variables idx(cell) tally(cell)
        @lattice Lattice((48, 32); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 4)^2
        @drive copy => 4.0 * centroid(root(idx[new]), 1)
        @on_copy tally[new] ~ tally[old] + 1
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model RSIdxOneLevel begin
        @kinds medium seg
        @variables idx(cell)
        @lattice Lattice((48, 32); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 4)^2
        @drive copy => 4.0 * centroid(root(idx[new]), 1)
        @on_copy idx[new] ~ idx[old]
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model RSIdxDirect begin
        @kinds medium seg
        @variables idx(cell) q(cell)
        @lattice Lattice((48, 32); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 4)^2
        @drive copy => 4.0 * q[idx[new]]
        @sweep Metropolis(; temperature = 8.0)
    end
    σ, n = compact_layout((48, 32))
    named = vcat([4, 5, 6, 1, 2, 3], zeros(Int, n - 6))
    cop = [ownership => σ, kind => fill(:seg, n), :idx => Float64.(named)]
    narrow = (
        (RSIdxCounter(; name = :n), [:tally => zeros(n)]),
        (RSIdxOneLevel(; name = :o), []),
        (RSIdxDirect(; name = :d), [:q => collect(1.0:n)]),
    )
    for (sys, extra) in narrow
        prob = PottsProblem(sys, [cop; extra], (0, 4); seed = 4, track = (:energy_change,))
        @test all(c -> read_set(prob, prob.u0, c) == [named[c]], 1:6)
        @test Symbol(solve(prob, CheckerboardCPM()).retcode) === :Success
        r = isolation_check(prob)
        @test r.nmiss == 0
        @test r.nitems > 100
    end
    # a value that is no whole number in 0:typemax(Int32) names no cell: it reads as the
    # medium (as 0 does), and neither the copy step nor the read set throws
    prob = PottsProblem(
        RSIdxDirect(; name = :h), [cop; [:q => collect(1.0:n)]], (0, 2); seed = 4
    )
    u, prop = first(filter(((u, pr),) -> pr.new != 0, random_copies(prob; n = 40)))
    ctx = (; lattice = prob.lattice, contact = prob.contact, prob.relations...)
    function at_index(v)
        u.cell.idx .= v
        return prob.f.delta_H(u, prob.p, prop, ctx), [read_set(prob, u, c) for c in 1:n]
    end
    medium = at_index(0.0)
    @test at_index(2.0)[1] != medium[1]
    @test all(v -> at_index(v) == medium, (2.5, -1.0, NaN, Inf, 3.0e9))
    # a dead cell read through a number reads as stored, not as the medium, and the read
    # is recorded: the read set holds the cell and `read_cell` logs it
    k = 5
    pick = ((u, pr),) -> pr.new ∉ (0, k) && pr.old != k
    u, prop = first(filter(pick, random_copies(prob; n = 40)))
    u = deepcopy(u)
    medium = at_index(0.0)[1]
    alive = at_index(k)[1]
    u.ownership[u.ownership .== k] .= 0
    u.cell.volume[k] = 0
    dead = at_index(k)
    @test alive != medium
    @test dead[1] == alive
    @test all(==([k]), dead[2])
    logged, allowed = logged_reads(prob, u, prop)
    @test k in logged
    @test k in allowed
    # a cell variable read at a cluster's root is read through the root as a referent
    @potts_model RSClusterRoot begin
        @kinds medium seg
        @variables q(cell)
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * q[cluster[new]]
        @on_copy q[new] ~ q[old] + 1
        @sweep Metropolis(; temperature = 8.0)
    end
    groups = [1, 1, 3, 3, 5, 5, 7, 7]
    prob = PottsProblem(
        RSClusterRoot(; name = :r), [op8; [cluster => groups, :q => zeros(8)]], (0, 2)
    )
    @test all(c -> read_set(prob, prob.u0, c) == [groups[c]], 1:8)
    @test Symbol(solve(prob, CheckerboardCPM()).retcode) === :Success
    # an `ifelse` with a branch other than `old`, `new` or 0 is read through `root`: with
    # the volume in its condition the read set is every cell; with an unwritten variable
    # in it, the cluster root
    @potts_model RSIfCluster begin
        @kinds medium seg
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * volume[ifelse(volume[old] > 9, old, cluster[new])]
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model RSIfClusterZero begin
        @kinds medium seg
        @variables q(cell)
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * volume[ifelse(q[new] > 0, 0, cluster[new])]
        @sweep Metropolis(; temperature = 8.0)
    end
    prob = PottsProblem(RSIfCluster(; name = :i), [op8; [cluster => groups]], (0, 2))
    cap = length(prob.u0.cell.volume)
    @test all(c -> read_set(prob, prob.u0, c) == 1:cap, 1:8)
    prob = PottsProblem(
        RSIfClusterZero(; name = :z), [op8; [cluster => groups, :q => zeros(8)]], (0, 2)
    )
    @test all(c -> read_set(prob, prob.u0, c) == [groups[c]], 1:8)
    @test Symbol(solve(prob, CheckerboardCPM()).retcode) === :Success
end

@testitem "read sets: CheckerboardCPM phases with read sets on the CPU" setup = [
    OrderedSetup, ReadSetsSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    # compact 2² cells: a chain, a reference and a population fold, with unlinked cells
    @potts_model RSIsoChain begin
        @kinds medium seg
        @relationship chain(cell, cell) ordered = true
        @lattice Lattice((48, 32); boundary = Closed(), neighborhood = Moore(1))
        @energy begin
            cells => (volume - 4)^2
            edges(chain) => (distance - 2)^2
            angles(chain) => 30.0 * curvature^2
        end
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model RSIsoRef begin
        @kinds medium seg
        @variables partner(cell)::CellRef
        @lattice Lattice((48, 32); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 4)^2
        @drive copy => 4.0 * separation(partner[old], partner[new])[1]
        @sweep Metropolis(; temperature = 8.0)
    end
    # a fold over the population in a drive reads every cell's volume
    @potts_model RSIsoFold begin
        @kinds medium seg
        @lattice Lattice((48, 32); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 4)^2
        @drive copy => 0.01 * sum(volume for c in cells(seg))
        @sweep Metropolis(; temperature = 8.0)
    end
    σ, n = compact_layout((48, 32))
    kw = (; seed = 4, track = (:energy_change,))
    kinds = kind => fill(:seg, n)
    chain = PottsProblem(
        RSIsoChain(; name = :c), [ownership => σ, kinds, :chain => ZIGZAG_LINKS], (0, 1);
        kw...
    )
    partners = vcat([4, 5, 6, 1, 2, 3], zeros(Int, n - 6))
    ref = PottsProblem(
        RSIsoRef(; name = :r), [ownership => σ, kinds, :partner => partners], (0, 1); kw...
    )
    fold = PottsProblem(
        RSIsoFold(; name = :f), [ownership => σ, kinds], (0, 1); capacity = n + 2, kw...
    )
    @test all(c -> read_set(fold, fold.u0, c) == 1:(n + 2), 1:n)
    # every item of a phase run as one launch makes the same copies with the same ΔH as
    # it does alone on the state from the start of the phase
    for prob in (chain, ref)
        r = isolation_check(prob)
        @test r.nmiss == 0
        @test r.nitems > 100
        @test 0 < r.ninline < r.nphase
    end
    # the fold reads every cell: every phase whose items touch a cell runs inline
    r = isolation_check(fold)
    @test r.nmiss == 0
    @test r.ninline > 0.9 * r.nphase
    # The evidence that the read sets are needed. On the compact cells above the chain
    # mostly lies within one item's zone, so few items read across items there. On 5²
    # cells in a zigzag the links cross work items: without the read sets, some items read
    # a cell that an item before them changed in the same launch.
    @potts_model RSTightChain begin
        @kinds medium seg
        @relationship chain(cell, cell) ordered = true
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy begin
            cells => (volume - 25)^2
            edges(chain) => (distance - 5)^2
            angles(chain) => 300.0 * curvature^2
        end
        @sweep Metropolis(; temperature = 8.0)
    end
    # the angle term alone: its read set is the chain neighbors two links deep
    @potts_model RSTightAngle begin
        @kinds medium seg
        @relationship chain(cell, cell) ordered = true
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy begin
            cells => (volume - 25)^2
            angles(chain) => 300.0 * curvature^2 + 20.0 * (π - angle)^2
        end
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model RSTightRef begin
        @kinds medium seg
        @variables partner(cell)::CellRef
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 25)^2
        @drive copy => 4.0 * separation(partner[old], partner[new])[1]
        @sweep Metropolis(; temperature = 8.0)
    end
    z = zigzag((40, 24))
    tight_chain = PottsProblem(
        RSTightChain(; name = :c), [ownership => z, :chain => ZIGZAG_LINKS], (0, 1); kw...
    )
    tight_ref = PottsProblem(
        RSTightRef(; name = :r),
        [ownership => z, kind => fill(:seg, 6), :partner => [4, 5, 6, 1, 2, 3]], (0, 1);
        kw...
    )
    tight_angle = PottsProblem(
        RSTightAngle(; name = :a), [ownership => z, :chain => ZIGZAG_LINKS], (0, 1); kw...
    )
    # misses summed over 16 seeds of 10 MCS each (without the read sets: about 1100 for
    # each chain and 70 for the reference)
    function misses(prob)
        return sum(1:16) do seed
            isolation_check(remake(prob; seed); m = 10).nmiss
        end
    end
    for prob in (tight_chain, tight_angle, tight_ref)
        @test misses(prob) == 0
        @test misses(remake(prob; f = without_reads(prob.f))) >= 20
    end
    # The read check folds the read sets alone, not the rest of the box: a contact energy
    # reads the box corners (Moore(1)) outside the copy zone (von Neumann proposals), and
    # every item of a phase run as one launch still makes the copies and ΔH it makes
    # alone. The 3² cells touch; every fifth cell's partner lies seven cells on, in another
    # work item, and the other cells are their own partners, so only some phases have an
    # item that reads a cell another item can change.
    @potts_model RSBoxRef begin
        @kinds medium seg
        @variables partner(cell)::CellRef
        @parameters J[kind, kind] = [0 6; 6 10]
        @lattice Lattice((48, 32); boundary = Closed(), neighborhood = Moore(1))
        @energy begin
            cells => (volume - 9)^2
            contacts => J[kind, neighbor_kind]
        end
        @drive copy => 4.0 * separation(partner[old], partner[new])[1]
        @sweep Metropolis(; temperature = 8.0)
    end
    σb = zeros(Int32, 48, 32)
    for (c, (x, y)) in enumerate(Iterators.product(2:3:44, 2:3:29))
        σb[x:(x + 2), y:(y + 2)] .= c
    end
    nb = maximum(σb)
    box_ref = PottsProblem(
        RSBoxRef(; name = :r),
        [
            ownership => σb, kind => fill(:seg, nb),
            :partner => [c % 5 == 0 ? mod1(c + 7, nb) : c for c in 1:nb],
        ],
        (0, 1); kw...
    )
    claim = init(box_ref, CheckerboardCPM()).cache.claim
    @test length(claim.offs) > claim.np && !claim.box && claim.reads !== nothing
    r = isolation_check(box_ref; m = 10)
    @test r.nmiss == 0
    @test r.nitems > 100
    @test isolation_check(remake(box_ref; f = without_reads(box_ref.f)); m = 10).nmiss > 0
end

@testitem "read sets: a read of another cell's volume claims the whole box" setup = [
    ReadSetsSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    using Potts: CorePotts
    # A drive that reads `volume[owner[n]]` around the target reads cells that a copy of
    # another work item can change, and no read set lists them: the compiler sets
    # `Footprint(; other_cells)`, so the check claims the whole box around each target. The
    # 6² cells two sites apart lie, in some phases, in one item's box and another item's
    # copy zone.
    @potts_model RSGatherVolume begin
        @kinds medium seg
        @parameters J[kind, kind] = [0 6; 6 10]
        @lattice Lattice((96, 96); boundary = Closed(), neighborhood = Moore(1))
        @energy begin
            cells => (volume - 36)^2
            contacts => J[kind, neighbor_kind]
        end
        @drive copy => sum(
            ifelse(owner[n] == 0, 0.0, volume[owner[n]] - 36.0) for n in Moore(2)(target)
        )
        @sweep Metropolis(; temperature = 8.0)
    end
    # control: kinds change only at events, so a drive that reads `kind[owner[n]]` keeps
    # the copy-zone claim
    @potts_model RSGatherKind begin
        @kinds medium seg
        @parameters J[kind, kind] = [0 6; 6 10]
        @lattice Lattice((96, 96); boundary = Closed(), neighborhood = Moore(1))
        @energy begin
            cells => (volume - 36)^2
            contacts => J[kind, neighbor_kind]
        end
        @drive copy => 2.0 * sum(kind[owner[n]] for n in Moore(2)(target))
        @sweep Metropolis(; temperature = 8.0)
    end
    σ = zeros(Int32, 96, 96)
    for (c, (x, y)) in enumerate(Iterators.product(2:8:90, 2:8:90))
        σ[x:(x + 5), y:(y + 5)] .= c
    end
    u0 = [ownership => σ, kind => fill(:seg, maximum(σ))]
    kw = (; seed = 4, track = (:energy_change,))
    volume_drive = PottsProblem(RSGatherVolume(; name = :v), u0, (0, 1); kw...)
    kind_drive = PottsProblem(RSGatherKind(; name = :k), u0, (0, 1); kw...)
    @test volume_drive.f.footprint.other_cells
    @test !kind_drive.f.footprint.other_cells
    r = isolation_check(volume_drive; m = 5)
    @test r.nitems > 0 && r.nmiss == 0
    @test isolation_check(kind_drive; m = 5).nmiss == 0
    # negative control: the same model with the copy-zone claim misses
    fp = volume_drive.f.footprint
    f = volume_drive.f
    zone = CorePotts.CPMFunction(
        f.delta_H, f.commit!, f.constraint, f.temperature, f.bias, f.phases, f.lifecycle,
        f.acceptance, f.attempts,
        CorePotts.Footprint(;
            fp.read, fp.write, fp.source_read, fp.source_write,
            fp.cluster_roots, other_cells = false
        ),
        f.fingerprint, f.sys, f.track, f.connectivity, f.reads
    )
    @test isolation_check(remake(volume_drive; f = zone); m = 5).nmiss > 0
end

@testitem "angle terms: CheckerboardCPM on the CPU commits the exact ΔH" setup = [
    OrderedSetup, ReadSetsSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    using Potts: CorePotts
    @potts_model RSAngle begin
        @kinds medium seg
        @parameters J[kind, kind] = [0 10; 10 4]
        @relationship chain(cell, cell) ordered = true
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy begin
            cells => (volume - 25)^2
            contacts => J[kind, neighbor_kind]
            edges(chain) => (distance - 5)^2
            angles(chain) => 300.0 * curvature^2 + 2.0 * (π - angle)^2
        end
        @sweep Metropolis(; temperature = 8.0)
    end
    op = [ownership => zigzag((40, 24)), :chain => ZIGZAG_LINKS]
    prob = PottsProblem(RSAngle(; name = :a), op, (0, 6); seed = 2)
    # At every committed copy, the ΔH that CheckerboardCPM commits against the
    # brute-force change of the generated total energy, the oracle of `SequentialCPM`'s
    # angle-term ΔH ("angle terms: exact energy change"). This checks the angle-term ΔH
    # on the CheckerboardCPM path only: the lattice has fewer blocks than one workgroup,
    # so the items of a phase run one after another on the calling task and see each
    # other's copies. That the read sets keep the items of a phase apart is the
    # isolation check of "read sets: CheckerboardCPM phases with read sets on the CPU"
    # (the compact chain, and the angle-only negative control).
    worst = Ref(0.0)
    ncopies = Ref(0)
    struct BruteForce{P}
        prob::P
        worst::Base.RefValue{Float64}
        n::Base.RefValue{Int}
    end
    function (b::BruteForce)(st, p, prop, ctx, dH)
        a = after(b.prob, st, prop)
        dtot = total_energy(b.prob, a) - total_energy(b.prob, st) +
            Potts._killing_credit(b.prob, st, prop, a)
        b.worst[] = max(b.worst[], abs(dH - dtot))
        b.n[] += 1
        return dH
    end
    CorePotts.track_eltype(::BruteForce) = Float64
    f = prob.f
    checked = CorePotts.CPMFunction(
        f.delta_H; f.commit!, f.constraint, f.temperature, f.bias, f.phases, f.lifecycle,
        f.acceptance, f.attempts, f.footprint, f.fingerprint, f.sys,
        track = BruteForce(prob, worst, ncopies), f.connectivity, f.reads
    )
    sol = solve(remake(prob; f = checked), CheckerboardCPM())
    @test Symbol(sol.retcode) === :Success
    @test ncopies[] > 100
    @test worst[] < 1.0e-8
    # the tracked sum reconciles with the energy of the trajectory
    tracked = remake(prob; track = (:energy_change,))
    sol = solve(tracked, CheckerboardCPM())
    @test sol.stats.accepted_energy_change ≈
        total_energy(prob, sol.u[end]) - total_energy(prob, sol.u[1]) atol = 1.0e-6
end
