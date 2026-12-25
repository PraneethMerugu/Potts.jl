# Cell references (R6): regressions found in review of the D-231 implementation. The
# specification is the frozen acceptance test
# lib/PottsModels/test/acceptance/cell_references_tests.jl; these cover forms it does not
# reach.

@testsetup module CellRefsSetup
using PottsDynamics, Test
using PottsDynamics: CorePotts
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))
using PottsDynamics: CorePotts

cr_ctx(prob) = PottsDynamics._host_ctx(prob)

# every Moore(1) copy of state `u` (target t takes source s's owner)
function cr_props(prob, u)
    lat = prob.lattice
    moore = CorePotts.relation(Moore(1), lat)
    σ = Array(u.ownership)
    out = CorePotts.Proposal{2}[]
    for t in eachindex(σ)
        x = CorePotts.coordinates(lat, t)
        for kk in 1:length(moore)
            ins, y = CorePotts.shift(lat, x, moore.offsets[kk])
            ins || continue
            s = CorePotts.linear_index(lat, y)
            σ[t] == σ[s] && continue
            push!(out, CorePotts.Proposal(t, s, x, 1, σ[t], σ[s]))
        end
    end
    return out
end

function cr_apply(prob, u, prop)
    a = deepcopy(u)
    a.ownership[prop.target] = prop.new
    prob.f.commit!(a, prob.p, prop, cr_ctx(prob))
    return a
end

# the largest self-check gap over every copy of `u`: ΔH − (H(a) − H(u)) − credit
function cr_worst_gap(prob, u)
    worst = 0.0
    for prop in cr_props(prob, u)
        a = cr_apply(prob, u, prop)
        g = energy_change(prob, u, prop) - (total_energy(prob, a) - total_energy(prob, u)) -
            PottsDynamics._killing_credit(prob, u, prop, a)
        worst = max(worst, abs(g))
    end
    return worst
end

# the stored volumes of `u` equal a recount of its ownership, slot by slot
function cr_volumes_agree(u)
    own = Array(u.ownership)
    vol = Array(u.cell.volume)
    return all(c -> vol[c] == count(==(c), own), eachindex(vol))
end

# Solve `prob` on both algorithms. SequentialCPM: the volumes equal a recount and every copy
# of the final state has the exact ΔH (`cr_worst_gap`). CheckerboardCPM: the run succeeds
# and the volumes equal a recount. An `@on_copy` reference write is a plain store on the
# checkerboard (#208), so the callers check its written values in the same set.
function cr_solve_both(prob)
    seq = solve(prob, SequentialCPM())
    @test Symbol(seq.retcode) === :Success
    @test cr_volumes_agree(seq.u[end])
    @test cr_worst_gap(prob, seq.u[end]) < 1.0e-9
    cb = solve(prob, CheckerboardCPM())
    @test Symbol(cb.retcode) === :Success
    @test cr_volumes_agree(cb.u[end])
    return seq, cb
end

# The cell columns that the generated commit of `sys` writes through
# `CorePotts.oncopy_cell!` (`adds`: the lockless checkerboard adds the change) and by a
# plain store `st.cell.x[j] = …` (`stores`)
function cr_oncopy_paths(sys)
    adds, stores = Set{Symbol}(), Set{Symbol}()
    column(c) = c isa Expr && c.head === :. && c.args[1] == :(st.cell) ? c.args[2].value :
        nothing
    function visit(x)
        x isa Expr || return
        if x.head === :call && x.args[1] == :(CorePotts.oncopy_cell!)
            push!(adds, column(x.args[2]))
        elseif x.head === :(=) && x.args[1] isa Expr && x.args[1].head === :ref &&
                (n = column(x.args[1].args[1])) !== nothing
            push!(stores, n)
        end
        foreach(visit, x.args)
        return
    end
    visit(PottsDynamics.generated_code(sys).commit!)
    return (; adds, stores)
end

# Two copies into one cell in one phase (#208). Four 128² cells tile a periodic 256²
# lattice (1024 blocks per phase: many CPU workgroups, and many device lanes), so copies
# into one cell from many blocks commit at once. Each write below is a plain store; on the
# additive path two concurrent copies from `p0` that write `a` and `b` leave `a + b - p0`:
# - `partner`, a reference that reads its own cell: `old`, a cell id in 1:4;
# - `other`, a reference read at the loser: a value of `other`, in 1:4;
# - `tag`, a number read at the loser: `w[old]`, one of 1, 2, 4, 8 (initially 0).
# The counters `gain` and `loss` take the additive path and count every copy, so for each
# cell `gain - loss` is the change of its volume.
@potts_model CRContended begin
    @kinds medium seg
    @variables begin
        partner(cell)::CellRef
        other(cell)::CellRef
        w(cell) = 0.0
        tag(cell) = 0.0
        gain(cell) = 0.0
        loss(cell) = 0.0
    end
    @lattice Lattice((256, 256); boundary = Periodic(), neighborhood = Moore(1))
    @energy cells => 0.01 * (volume - 16384)^2
    @on_copy begin
        partner[new] ~ ifelse(old == 0, partner[new], old)
        other[new] ~ other[old]
        tag[new] ~ ifelse(tag[old] >= 0, w[old], tag[old])
        gain[new] += 1
        loss[old] += 1
    end
    @sweep Metropolis(; temperature = 50.0)
end

function cr_contended_problem(; T = Float64, mcs = 20)
    σ = zeros(Int32, 256, 256)
    σ[1:128, 1:128] .= 1
    σ[129:256, 1:128] .= 2
    σ[1:128, 129:256] .= 3
    σ[129:256, 129:256] .= 4
    return PottsProblem(
        CRContended(; name = :c),
        [
            ownership => σ, kind => fill(:seg, 4), :partner => [2, 3, 4, 1],
            :other => [3, 4, 1, 2], :w => [1.0, 2.0, 4.0, 8.0], :tag => zeros(4),
            :gain => zeros(4), :loss => zeros(4),
        ],
        (0, mcs); T, seed = 3
    )
end

# The values of `u`'s written columns outside the set the writes can produce, and the
# cells whose count `gain - loss` is not their volume change from `v0` (none: ok)
function cr_contended_strays(u, v0)
    p, o, g = Array(u.cell.partner), Array(u.cell.other), Array(u.cell.tag)
    dv = Array(u.cell.gain) .- Array(u.cell.loss) .- (Array(u.cell.volume) .- v0)
    return (;
        partner = filter(!in(1:4), p), other = filter(!in(1:4), o),
        tag = filter(!in((0, 1, 2, 4, 8)), g), count = findall(!iszero, dv),
    )
end
cr_contended_clean(s) = all(isempty, values(s))

# Six 2² cells in a zigzag (the chain) and unlinked 2² cells on a grid below them, on a
# lattice of `dims`; returns the ownership and the number of cells
function cr_compact_layout(dims; side = 2, gap = 6)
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

# eight 3×3 cells in a row
const CR_ROW8 = let σ = zeros(Int32, 40, 24)
    for c in 1:8
        σ[(2 + 4 * (c - 1)):(4 + 4 * (c - 1)), 3:5] .= c
    end
    σ
end

# 1. an on-copy update writes the gainer's reference, which the energy dereferences
@potts_model CROnCopy begin
    @kinds medium ka
    @variables begin
        partner(cell)::CellRef
        q(cell) = 5.0
    end
    @lattice Lattice((12, 12); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells => (volume - 6.0 - q[partner])^2
        contacts => 2.0
    end
    @on_copy partner[new] ~ old
    @sweep Metropolis(; temperature = 10.0)
end

# 2. references chosen with `ifelse`
@potts_model CRIfelse begin
    @kinds medium ka
    @variables begin
        partner(cell)::CellRef
        other(cell)::CellRef
        q(cell) = 5.0
    end
    @lattice Lattice((12, 12); boundary = Closed(), neighborhood = Moore(1))
    @energy cells => (volume - 9.0)^2
    @drive copy => 0.1 * volume[ifelse(mcs > 3, partner[old], other[old])]
    @observed viaif(cell) ~ q[ifelse(mcs >= 0, partner, id)]
    @sweep Metropolis(; temperature = 10.0)
end

# 3. a population fold over references in a drive
@potts_model CRFold begin
    @kinds medium ka
    @variables begin
        partner(cell)::CellRef
        q(cell) = 5.0
    end
    @lattice Lattice((12, 12); boundary = Closed(), neighborhood = Moore(1))
    @energy cells => (volume - 9.0)^2
    @drive copy => 0.1 * sum(q[partner[c]] for c in cells(ka))
    @sweep Metropolis(; temperature = 10.0)
end

@potts_model CRFoldBad begin
    @kinds medium ka
    @variables begin
        partner(cell)::CellRef
        q(cell) = 5.0
    end
    @lattice Lattice((12, 12); boundary = Closed(), neighborhood = Moore(1))
    @energy contacts => 0.1 * sum(q[partner[c]] for c in cells(ka))
    @sweep Metropolis(; temperature = 10.0)
end

# 4. a literal reference beyond the capacity
@potts_model CRLiteral begin
    @kinds medium ka
    @variables begin
        partner(cell)::CellRef
    end
    @lattice Lattice((12, 12); boundary = Closed(), neighborhood = Moore(1))
    @energy cells => (volume - 9.0)^2
    @drive copy => 0.1 * volume[partner[old]]
    @after_mcs partner ~ 50
    @sweep Metropolis(; temperature = 10.0)
end

# 5. an update reading its own variable through a reference (a previous-value snapshot)
@potts_model CRSnapshot begin
    @kinds medium ka
    @variables begin
        partner(cell)::CellRef
        q(cell) = 0.0
    end
    @lattice Lattice((12, 12); boundary = Closed(), neighborhood = Moore(1))
    @energy cells => (volume - 9.0)^2
    @after_mcs q ~ q[partner] + 1.0
    @sweep Metropolis(; temperature = 0.0001)
end

# 7. a dividing model (birth serials)
@potts_model CRDivide begin
    @kinds medium blob
    @variables begin
        partner(cell)::CellRef
    end
    @lattice Lattice((24, 24); boundary = Closed(), neighborhood = Moore(1))
    @energy cells => (volume - 36.0)^2
    @divide cells(blob) when = mcs == 2, normal = (1.0, 0.0)
    @observed bth(cell) ~ birth
    @sweep Metropolis(; temperature = 4.0)
end

const CR_σ = let σ = zeros(Int32, 12, 12)
    σ[2:4, 2:4] .= 1
    σ[8:10, 8:10] .= 2
    σ[2:3, 9:10] .= 3
    σ
end

# a state of the dividing model without its serial column and counter: another layout
function cr_old_layout(st)
    return CorePotts.CPMState(
        st.ownership, Base.structdiff(st.cell, NamedTuple{(:birth,)}),
        st.site, Base.structdiff(st.model, NamedTuple{(CorePotts.NEXT_BIRTH,)}), st.history
    )
end

# E4/E5/E8 (ergonomics review): the reference debug mode `track = (:references,)`, the
# `sibling` rule with several members, and the refusal message naming the alternatives

@potts_model CRSibling begin
    @kinds medium cyto nucleus
    @parameters begin
        V₀[kind] = [0.0, 30.0, 4.0]
    end
    @variables begin
        nuc(cell)::CellRef
        q(cell) = 5.0
    end
    @lattice Lattice((16, 16); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells => 4.0 * (volume - V₀[kind])^2
        contacts => ifelse(cluster[owner] == cluster[neighbor_owner], 0.5, 1.0)
    end
    @after_mcs nuc ~ sibling(nucleus)
    @divide cells(cyto) when = mcs == 100000, normal = (1.0, 0.0)
    @sweep Metropolis(; temperature = 0.01)
end

@potts_model CRBadVolume begin
    @kinds medium ka
    @variables begin
        partner(cell)::CellRef
    end
    @lattice Lattice((12, 12); boundary = Closed(), neighborhood = Moore(1))
    @energy cells => (volume - volume[partner])^2
    @sweep Metropolis(; temperature = 10.0)
end

function cr_dead_problem(; track = ())
    σ = zeros(Int32, 12, 12)
    σ[3:5, 3:5] .= 1
    σ[3:5, 6:8] .= 2
    σ[9, 9] = 3
    p = PottsProblem(
        CROnCopy(; name = :rb), [
            ownership => σ, :partner => [3, 3, 0], :q => [1.0, 2.0, 3.0],
        ],
        (0, 2); capacity = 4, track
    )
    u = deepcopy(p.u0)
    u.ownership[9, 9] = 0
    u.cell.volume[3] = 0        # cell 3 is dead: 1 and 2 read it
    return remake(p; u0 = u)
end

# The reference reset on the device: the lifecycle runs `Lifecycle.release` in its count,
# with each cell's trigger, at every checked MCS. Compared with the CPU Float32 run.
@potts_model CRRelease begin
    @kinds medium blob doomed
    @parameters begin
        J[kind, kind] = [0 16 16; 16 2 16; 16 16 2]
    end
    @variables begin
        partner(cell)::CellRef
    end
    @lattice Lattice((30, 30); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(blob) => (volume - 36.0)^2
        cells(doomed) => 50.0 * volume^2
        contacts => J[kind, neighbor_kind]
    end
    @divide cells(blob) when = mcs == 6, normal = (1.0, 0.0)
    @sweep Metropolis(; temperature = 10.0)
end

function cr_release_problem()
    σ = zeros(Int32, 30, 30)
    σ[5:10, 5:10] .= 1
    σ[5:10, 18:23] .= 2
    σ[25, 15] = 3
    return PottsProblem(
        CRRelease(; name = :rel), [
            ownership => σ, kind => [:blob, :blob, :doomed], :partner => [2, 3, 1],
        ],
        (0, 8); T = Float32, capacity = 6
    )
end

# after the event: blobs 1, 2 and their two daughters alive (one in the dead cell's slot 3);
# 1 and its daughter still name 2, 2 and its daughter were reset (2 named the dead cell 3)
function cr_release_summary(u)
    v = Array(u.cell.volume)
    pr = Array(u.cell.partner)
    alive = findall(>(0), v)
    return (;
        nalive = length(alive), slot3 = v[3] > 0, names2 = count(==(2), pr[alive]),
        names0 = count(==(0), pr[alive]),
        other = count(r -> r ∉ (0, 2), pr[alive]),
    )
end

# `ifelse` with a reference in one branch reads as a reference, so its other branch must be
# a cell index too: a site index (`target`) would be dereferenced as a cell slot. Negative
# control: the same `ifelse` with a cell index (`old`, 0) builds and runs.
@potts_model CRSiteBranch begin
    @kinds medium ka
    @variables partner(cell)::CellRef
    @lattice Lattice((12, 12); boundary = Closed(), neighborhood = Moore(1))
    @energy cells => (volume - 6.0)^2
    @drive copy => 0.1 * kind[ifelse(mcs > 0, partner[old], target)]
    @sweep Metropolis(; temperature = 10.0)
end

@potts_model CRCellBranch begin
    @kinds medium ka
    @variables partner(cell)::CellRef
    @lattice Lattice((12, 12); boundary = Closed(), neighborhood = Moore(1))
    @energy cells => (volume - 6.0)^2
    @drive copy =>
        0.1 * kind[ifelse(mcs > 0, partner[old], old)] +
        0.1 * volume[ifelse(mcs > 0, partner[new], 0)]
    @sweep Metropolis(; temperature = 10.0)
end
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "references written on copy are dereferenced exactly (ΔH = H(a) − H(u) + \
    credit)" setup = [CellRefsSetup] tags = [
    :potts, :cell_refs,
] begin
    @testset "references written on copy are dereferenced exactly (ΔH = H(a) − H(u) + \
        credit)" begin
        σ = zeros(Int32, 12, 12)
        σ[3:5, 3:5] .= 1
        σ[3:5, 6:8] .= 2
        σ[9, 9] = 3
        p = PottsProblem(
            CROnCopy(; name = :rb), [
                ownership => σ, :partner => [2, 3, 1], :q => [1.0, 2.0, 3.0],
            ],
            (0, 2); capacity = 4
        )
        u = p.u0
        # medium → 1: partner[1] becomes 0, which reads q's default 5.0, as H does
        pr = first(filter(x -> x.old == 0 && x.new == 1, cr_props(p, u)))
        a = cr_apply(p, u, pr)
        @test a.cell.partner[1] == 0
        @test energy_change(p, u, pr) ≈ total_energy(p, a) -
            total_energy(p, u) atol = 1.0e-9
        # every copy, kills (cell 3) included
        @test cr_worst_gap(p, u) < 1.0e-9
        sol = solve(p, SequentialCPM(); saveat = 1)
        @test cr_worst_gap(p, sol.u[end]) < 1.0e-9
    end
end

@testitem "a reference chosen with ifelse is guarded" setup = [CellRefsSetup] tags = [
    :potts, :cell_refs,
] begin
    @testset "a reference chosen with ifelse is guarded" begin
        p = PottsProblem(
            CRIfelse(; name = :c1), [
                ownership => CR_σ, :partner => [2, 0, 0], :other => [3, 0, 0],
            ],
            (0, 2); capacity = 4
        )
        @test Symbol(solve(p, CheckerboardCPM()).retcode) === :Success
        p7 = PottsProblem(
            CRIfelse(; name = :c7), [
                ownership => CR_σ, :partner => [3, 3, 1], :q => [1.0, 2.0, 7.0],
            ],
            (0, 1); capacity = 4
        )
        v = deepcopy(p7.u0)
        v.ownership[v.ownership .== 3] .= 0
        v.cell.volume[3] = 0
        # a dead referent reads the default
        @test observe(p7, :viaif, v)[1:2] == [5.0, 5.0]
        @test observe(p7, :viaif, p7.u0)[1:2] == [7.0, 7.0]
    end
end

@testitem "a fold over references in a drive runs on every solver" setup = [
    CellRefsSetup,
] tags = [
    :potts, :cell_refs,
] begin
    @testset "a fold over references in a drive runs on every solver" begin
        p = PottsProblem(
            CRFold(; name = :c2), [ownership => CR_σ, :partner => [2, 3, 1]], (
                0, 2,
            ); capacity = 4
        )
        for alg in (SequentialCPM(), CheckerboardCPM())
            @test Symbol(solve(p, alg).retcode) === :Success
        end
        # an energy of another domain still may not read through a reference, even in a fold
        err = try
            PottsProblem(
                CRFoldBad(; name = :bad),
                [ownership => CR_σ, :partner => [2, 3, 1]], (0, 2); capacity = 4
            )
            nothing
        catch e
            e
        end
        @test err isa PottsDynamics.PottsCompileError
    end
end

@testitem "a reference beyond the capacity runs under the checkerboard" setup = [
    CellRefsSetup,
] tags = [
    :potts, :cell_refs,
] begin
    @testset "a reference beyond the capacity runs under the checkerboard" begin
        p = PottsProblem(
            CRLiteral(; name = :c5),
            [ownership => CR_σ, :partner => [2, 3, 1]], (0, 3); capacity = 4
        )
        sol = solve(p, CheckerboardCPM(); saveat = 1)
        @test Symbol(sol.retcode) === :Success
        u = sol.u[end]
        @test all(==(50), u.cell.partner[1:3])
    end
end

@testitem "an update reads its own variable through a reference (snapshot default)" setup =
    [CellRefsSetup] tags = [
    :potts, :cell_refs,
] begin
    @testset "an update reads its own variable through a reference (snapshot default)" begin
        σ = zeros(Int32, 12, 12)
        σ[2:4, 2:4] .= 1
        σ[8:10, 8:10] .= 2
        p = PottsProblem(
            CRSnapshot(; name = :eu),
            [ownership => σ, :partner => [2, 1], :q => [1.0, 10.0]], (0, 1)
        )
        # previous values
        @test solve(p, SequentialCPM(); saveat = 1).u[end].cell.q[1:2] == [11.0, 2.0]
        p0 = PottsProblem(
            CRSnapshot(; name = :eu),
            [ownership => σ, :partner => [0, 1], :q => [1.0, 10.0]], (0, 1)
        )
        # ref 0: default 0.0
        @test solve(p0, SequentialCPM(); saveat = 1).u[end].cell.q[1:2] == [1.0, 2.0]
    end
end

@testitem "a state without the serials of a model that reads `birth` is an \
    ArgumentError" setup = [CellRefsSetup] tags = [
    :potts, :cell_refs,
] begin
    @testset "a state without the serials of a model that reads `birth` is an \
        ArgumentError" begin
        σ = zeros(Int32, 24, 24)
        σ[4:9, 4:9] .= 1
        σ[15:20, 15:20] .= 2
        p = PottsProblem(
            CRDivide(; name = :d), [
                ownership => σ, kind => [:blob, :blob], :partner => [2, 1],
            ], (0, 4);
            capacity = 8
        )
        old = cr_old_layout(p.u0)
        @test !haskey(old.cell, :birth)
        err = try
            remake(p; u0 = old)
            nothing
        catch e
            e
        end
        @test err isa ArgumentError
        # a checkpoint without serials
        integ = init(p, SequentialCPM())
        step!(integ)
        ck = CorePotts.checkpoint(integ)
        ck0 = CorePotts.PottsCheckpoint(
            cr_old_layout(ck.state), ck.t, ck.seed, ck.replica, ck.repeat, ck.p,
            ck.fingerprint, ck.stats
        )
        @test_throws ArgumentError solve(p, SequentialCPM(); checkpoint = ck0)
        @test_throws ArgumentError reinit!(init(p, SequentialCPM()), old)
        # control: the state with its serials
        q = remake(p; u0 = deepcopy(p.u0))
        @test q.u0.cell.birth == p.u0.cell.birth &&
            q.u0.model[CorePotts.NEXT_BIRTH] == p.u0.model[CorePotts.NEXT_BIRTH]
        @test Symbol(solve(q, SequentialCPM()).retcode) === :Success
    end
end

@testitem "track = (:references,) counts dereferences of dead referents (E4)" setup = [
    CellRefsSetup,
] tags = [
    :potts, :cell_refs,
] begin
    @testset "track = (:references,) counts dereferences of dead referents (E4)" begin
        plain = cr_dead_problem()
        tracked = cr_dead_problem(; track = (:references,))
        # off: no counters, no counting code, no warning
        @test !haskey(plain.u0.model, PottsDynamics.REF_COUNTS)
        σ0 = copy(plain.u0.ownership)
        σ0[9, 9] = 3
        @test plain.f.fingerprint == PottsProblem(
            CROnCopy(; name = :rb), [ownership => σ0, :partner => [3, 3, 0]],
            (0, 2); capacity = 4
        ).f.fingerprint
        @test tracked.f.fingerprint != plain.f.fingerprint
        @test_logs solve(plain, SequentialCPM())
        # on: one warning naming the energy term
        @test haskey(tracked.u0.model, PottsDynamics.REF_COUNTS)
        @test_logs (:warn, r"@energy cells read a dead referent \d+ time") solve(
            tracked,
            SequentialCPM()
        )
        @test_logs (:warn, r"@energy cells read a dead referent") solve(
            tracked,
            CheckerboardCPM()
        )
        # the debug mode changes nothing in the run
        a = solve(plain, SequentialCPM()).u[end]
        b = Base.CoreLogging.with_logger(Base.CoreLogging.NullLogger()) do
            solve(tracked, SequentialCPM()).u[end]
        end
        @test a.ownership == b.ownership
        # `remake` switches it, and a state of the untracked problem fits the tracked one
        @test haskey(
            remake(plain; track = (:references,)).u0.model, PottsDynamics.REF_COUNTS
        )
        @test !haskey(remake(tracked; track = ()).u0.model, PottsDynamics.REF_COUNTS)
        @test haskey(remake(tracked; u0 = plain.u0).u0.model, PottsDynamics.REF_COUNTS)
    end
end

@testitem "sibling(k) with several members: the lowest birth, reported in the debug mode \
    (E5)" setup = [CellRefsSetup] tags = [
    :potts, :cell_refs,
] begin
    @testset "sibling(k) with several members: the lowest birth, reported in the debug \
        mode (E5)" begin
        σ = zeros(Int32, 16, 16)
        σ[3:9, 3:9] .= 1
        σ[4:5, 4:5] .= 2
        σ[7:8, 7:8] .= 3
        function mk(track)
            return PottsProblem(
                CRSibling(; name = :s), [
                    ownership => σ, kind => [:cyto, :nucleus, :nucleus],
                    cluster => [1, 1, 1],
                ],
                (0, 1);
                capacity = 6,
                track
            )
        end
        p = mk(())
        # birth = slot: 2 is older
        @test solve(p, SequentialCPM()).u[end].cell.nuc[1] == 2
        u = deepcopy(p.u0)
        u.cell.birth[1:3] .= Int32[1, 7, 3]                   # now 3 is older
        @test solve(remake(p; u0 = u), SequentialCPM()).u[end].cell.nuc[1] == 3
        t = mk((:references,))
        @test_logs (:warn, r"sibling\(k\) found several alive members") solve(
            t,
            SequentialCPM()
        )
        # untracked: silent
        @test_logs solve(p, SequentialCPM())
    end
end

@testitem "the refusal of an unbound cell read through a reference names the \
    alternatives" setup = [CellRefsSetup] tags = [
    :potts, :cell_refs,
] begin
    @testset "the refusal of an unbound cell read through a reference names the \
        alternatives" begin
        err = try
            PottsProblem(
                CRBadVolume(; name = :bv), [
                    ownership => CR_σ, :partner => [2, 3, 1],
                ], (0, 1)
            )
            nothing
        catch e
            e
        end
        @test err isa PottsDynamics.PottsCompileError
    end
end

@testitem "references are released on the device (PottsDevices)" setup =
    [CellRefsSetup] tags = [
    :potts, :cell_refs, :device,
] begin
    @testset "references are released on the device (PottsDevices)" begin
        if isdefined(@__MODULE__, :PottsDevices) && PottsDevices.on_device()
            backend = PottsDevices.device_backend()
            prob = cr_release_problem()
            cpu = cr_release_summary(solve(prob, CheckerboardCPM()).u[end])
            @test cpu == (; nalive = 4, slot3 = true, names2 = 2, names0 = 2, other = 0)
            integ = init(prob, CheckerboardCPM(); backend)
            # the pipeline needs only 32-bit atomics: every backend takes it
            @test integ.lcache.device isa CorePotts.LifecyclePipeline
            # release in the count, with the trigger: the same as the CPU
            dev = cr_release_summary(solve!(integ).u[end])
            @test Symbol(integ.retcode) === :Success
            @test dev == cpu
        else
            @test_skip "device (POTTS_GPU=metal|rocm)"
        end
    end
end

@testitem "a reference `ifelse` refuses a site-index branch" setup = [
    CellRefsSetup,
] tags = [
    :potts, :cell_refs,
] begin
    @testset "a reference `ifelse` refuses a site-index branch" begin
        err = try
            mtkcompile(CRSiteBranch(; name = :sb))
            nothing
        catch e
            e
        end
        @test err isa PottsDynamics.PottsCompileError
        σ = zeros(Int32, 12, 12)
        σ[3:5, 3:5] .= 1
        σ[3:5, 6:8] .= 2
        p = PottsProblem(
            CRCellBranch(; name = :cb), [ownership => σ, :partner => [2, 1]], (
                0, 2,
            )
        )
        @test Symbol(solve(p, SequentialCPM()).retcode) === :Success
    end
end

@testitem "a number read as a cell: no whole slot reads as the medium, a dead cell as \
           stored" setup = [CellRefsSetup] tags = [:potts, :cell_refs] begin
    using PottsDynamics
    # `q[idx[new]]` reads `q` at the slot that the number `idx[new]` names (`_as_slot`)
    @potts_model CRNumberIndex begin
        @kinds medium seg
        @variables idx(cell) q(cell)
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 4.0 * q[idx[new]]
        @sweep Metropolis(; temperature = 8.0)
    end
    σ = zeros(Int32, 40, 24)
    for c in 1:8
        σ[(2 + 4 * (c - 1)):(4 + 4 * (c - 1)), 3:5] .= c
    end
    op = [ownership => σ, kind => fill(:seg, 8), :idx => zeros(8), :q => collect(1.0:8)]
    prob = PottsProblem(CRNumberIndex(; name = :n), op, (0, 2); seed = 4)
    u = deepcopy(prob.u0)
    k = 5
    prop = first(p for p in cr_props(prob, u) if p.new ∉ (0, k) && p.old != k)
    ctx = cr_ctx(prob)
    function dH_at(v)
        u.cell.idx .= v
        return prob.f.delta_H(u, prob.p, prop, ctx)
    end
    medium = dH_at(0.0)
    # control: a whole number names its cell
    @test dH_at(2.0) != medium
    # a value that is no whole number in 0:typemax(Int32) names no cell: it reads as the
    # medium (as 0 does), and the copy step does not throw
    @test all(v -> dH_at(v) == medium, (2.5, -1.0, NaN, Inf, 3.0e9))
    # a dead cell read through a number reads as stored, not as the medium
    alive = dH_at(k)
    @test alive != medium
    u.ownership[u.ownership .== k] .= 0
    u.cell.volume[k] = 0
    @test dH_at(k) == alive
    @test Symbol(solve(prob, CheckerboardCPM()).retcode) === :Success
end

@testitem "references written on copy, chained and mixed: SequentialCPM is exact, \
           both algorithms keep them in the set (#208)" setup = [
    CellRefsSetup, OrderedSetup,
] tags = [:potts, :cell_refs] begin
    using PottsDynamics
    # Every model below reads another cell in the copy step through a reference that a copy
    # writes, follows or picks. Each is solved on both algorithms (`cr_solve_both`); on
    # both algorithms the written references also stay in the set the update can produce:
    # on the checkerboard a reference write is a plain store (#208).
    # negative control of the volume recount
    let σ = zeros(Int32, 8, 8), u = (; ownership = σ, cell = (; volume = Int32[4, 0]))
        σ[1:2, 1:2] .= 1
        @test cr_volumes_agree(u)
        u.cell.volume[1] = 5
        @test !cr_volumes_agree(u)
    end
    # The copy writes the gainer's reference from the loser's
    @potts_model CRWritten begin
        @kinds medium seg
        @relationship chain(cell, cell) ordered = true
        @variables partner(cell)::CellRef
        @lattice Lattice((48, 32); boundary = Closed(), neighborhood = Moore(1))
        @energy begin
            cells => (volume - 4)^2
            links(chain) => (distance - 2)^2
        end
        @on_copy partner[new] ~ partner[old]
        @sweep Metropolis(; temperature = 8.0)
    end
    # the written value `other[old]` is read through `partner[new]` by a later copy
    @potts_model CRWrittenDrive begin
        @kinds medium seg
        @relationship chain(cell, cell) ordered = true
        @variables begin
            partner(cell)::CellRef
            other(cell)::CellRef
        end
        @lattice Lattice((48, 32); boundary = Closed(), neighborhood = Moore(1))
        @energy begin
            cells => (volume - 4)^2
            links(chain) => (distance - 2)^2
        end
        @drive copy => 4.0 * centroid(partner[new], 1)
        @on_copy partner[new] ~ other[old]
        @sweep Metropolis(; temperature = 8.0)
    end
    # a referent that is `old`'s reference or `new`'s by a condition on both cells
    @potts_model CRMixed begin
        @kinds medium seg
        @variables partner(cell)::CellRef
        @lattice Lattice((48, 32); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 4)^2
        @drive copy => 0.1 * centroid(
            ifelse(volume[old] > volume[new], partner[old], partner[new]), 1
        )
        @sweep Metropolis(; temperature = 8.0)
    end
    σ, n = cr_compact_layout((48, 32))
    partners = vcat([4, 5, 6, 1, 2, 3], zeros(Int, n - 6))
    others = vcat([3, 1, 2, 6, 4, 5], zeros(Int, n - 6))
    op = [
        ownership => σ, kind => fill(:seg, n), :partner => partners,
        :chain => ZIGZAG_LINKS,
    ]
    written = PottsProblem(CRWritten(; name = :w), op, (0, 4); seed = 4)
    for s in cr_solve_both(written)
        @test all(in(Set([0; partners])), s.u[end].cell.partner)
    end
    drive = PottsProblem(
        CRWrittenDrive(; name = :d), [op; :other => others], (0, 4); seed = 4
    )
    for s in cr_solve_both(drive)
        @test all(in(Set([0; partners; others])), s.u[end].cell.partner)
    end
    mixed = PottsProblem(CRMixed(; name = :m), op[1:3], (0, 4); capacity = n + 2, seed = 4)
    cr_solve_both(mixed)
    # A written value read through the written reference again (`partner[partner[old]]`),
    # one level deep (`partner[old]`), and a one-level write read two references deep
    @potts_model CRIterated begin
        @kinds medium seg
        @variables partner(cell)::CellRef
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 25)^2
        @drive copy => 0.1 * centroid(partner[new], 1)
        @on_copy partner[new] ~ partner[partner[old]]
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model CROneLevel begin
        @kinds medium seg
        @variables partner(cell)::CellRef
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 25)^2
        @drive copy => 0.1 * centroid(partner[new], 1)
        @on_copy partner[new] ~ partner[old]
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model CRTwoDeepWritten begin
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
    for M in (CRIterated, CROneLevel)
        for s in cr_solve_both(PottsProblem(M(; name = :i), zop, (0, 2)))
            @test all(in(0:6), s.u[end].cell.partner)
        end
    end
    cr_solve_both(
        PottsProblem(
            CRTwoDeepWritten(; name = :t), [zop; :other => [3, 4, 5, 6, 1, 2]], (0, 2)
        )
    )
    # A chain query on a written reference, plain or under an `ifelse`; a chain query on a
    # cell of the copy; a written reference read at a cell named by an unwritten one
    @potts_model CRNextWritten begin
        @kinds medium seg
        @relationship chain(cell, cell) ordered = true
        @variables partner(cell)::CellRef
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * centroid(partner[new], 1)
        @on_copy partner[new] ~ next(chain, partner[old])
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model CRNextIfelse begin
        @kinds medium seg
        @relationship chain(cell, cell) ordered = true
        @variables partner(cell)::CellRef
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * centroid(partner[new], 1)
        @on_copy partner[new] ~ ifelse(mcs > 0, partner[old], next(chain, partner[old]))
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model CRNextOld begin
        @kinds medium seg
        @relationship chain(cell, cell) ordered = true
        @variables partner(cell)::CellRef
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * centroid(partner[new], 1)
        @on_copy partner[new] ~ next(chain, old)
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model CRThroughOther begin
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
    op8 = [
        ownership => CR_ROW8, kind => fill(:seg, 8), :partner => fill(1, 8),
        :chain => [(i, i + 1) for i in 1:7],
    ]
    chained = (
        (CRNextWritten(; name = :n), []),
        (CRNextIfelse(; name = :f), []),
        (CRNextOld(; name = :o), []),
        (CRThroughOther(; name = :t), [:other => collect(8:-1:1)]),
    )
    for (sys, extra) in chained
        # a chain query or a stored reference names a cell of the chain, or none
        for s in cr_solve_both(PottsProblem(sys, [op8; extra], (0, 2)))
            @test all(in(0:8), s.u[end].cell.partner)
        end
    end
end

@testitem "values that reach a cell index: SequentialCPM is exact, CheckerboardCPM \
           runs" setup = [CellRefsSetup] tags = [:potts, :cell_refs] begin
    using PottsDynamics
    # A number read as a cell (`root`, or an index into a cell variable), a cluster root
    # read as a referent, and `ifelse` branches that name a cell. Each model is solved on
    # both algorithms (`cr_solve_both`), and the written values stay in the set the update
    # can produce on both: these writes are plain stores on the checkerboard (#208).
    # a numeric cell variable read as a cell and stepped on copy, directly or through a
    # reference it is written to
    @potts_model CRIdxStep begin
        @kinds medium seg
        @variables idx(cell)
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * centroid(root(idx[new]), 1)
        @on_copy idx[new] ~ ifelse(idx[old] < 8, idx[old] + 1, idx[old])
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model CRIdxThroughRef begin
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
    # nothing written, but the copies change the volume, which names the referent as an
    # index or in the condition that picks it
    @potts_model CRVolumeIndex begin
        @kinds medium seg
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * centroid(root(volume[new]), 1)
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model CRVolumeCondition begin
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
    op8 = [ownership => CR_ROW8, kind => fill(:seg, 8)]
    stepped = PottsProblem(CRIdxStep(; name = :s), [op8; :idx => fill(1.0, 8)], (0, 2))
    # the step counts up from 1 (from 0 when the loser is the medium) and stops at 8
    for s in cr_solve_both(stepped)
        @test all(in(0.0:8.0), s.u[end].cell.idx)
    end
    through = PottsProblem(
        CRIdxThroughRef(; name = :r),
        [op8; [:idx => fill(1.0, 8), :partner => fill(1, 8)]], (0, 2)
    )
    for s in cr_solve_both(through)
        @test all(in(0:8), s.u[end].cell.partner)
    end
    cr_solve_both(PottsProblem(CRVolumeIndex(; name = :v), op8, (0, 2)))
    cr_solve_both(
        PottsProblem(
            CRVolumeCondition(; name = :c),
            [op8; [:partner => fill(1, 8), :other => fill(2, 8)]], (0, 2)
        )
    )
    # a numeric variable written on copy but never an index, or written one level deep
    @potts_model CRIdxCounter begin
        @kinds medium seg
        @variables idx(cell) tally(cell)
        @lattice Lattice((48, 32); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 4)^2
        @drive copy => 4.0 * centroid(root(idx[new]), 1)
        @on_copy tally[new] ~ tally[old] + 1
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model CRIdxOneLevel begin
        @kinds medium seg
        @variables idx(cell)
        @lattice Lattice((48, 32); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 4)^2
        @drive copy => 4.0 * centroid(root(idx[new]), 1)
        @on_copy idx[new] ~ idx[old]
        @sweep Metropolis(; temperature = 8.0)
    end
    σ, n = cr_compact_layout((48, 32))
    named = vcat([4, 5, 6, 1, 2, 3], zeros(Int, n - 6))
    cop = [ownership => σ, kind => fill(:seg, n), :idx => Float64.(named)]
    cr_solve_both(
        PottsProblem(CRIdxCounter(; name = :n), [cop; :tally => zeros(n)], (0, 4); seed = 4)
    )
    for s in cr_solve_both(PottsProblem(CRIdxOneLevel(; name = :o), cop, (0, 4); seed = 4))
        @test all(in(Set([0.0; Float64.(named)])), s.u[end].cell.idx)
    end
    # a cell variable read at a cluster root and written on copy
    @potts_model CRClusterRoot begin
        @kinds medium seg
        @variables q(cell)
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * q[cluster[new]]
        @on_copy q[new] ~ q[old] + 1
        @sweep Metropolis(; temperature = 8.0)
    end
    groups = [1, 1, 3, 3, 5, 5, 7, 7]
    cr_solve_both(
        PottsProblem(
            CRClusterRoot(; name = :r), [op8; [cluster => groups, :q => zeros(8)]], (0, 2)
        )
    )
    # an `ifelse` with a cluster root as a branch, its condition on the volume or on an
    # unwritten variable
    @potts_model CRIfCluster begin
        @kinds medium seg
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * volume[ifelse(volume[old] > 9, old, cluster[new])]
        @sweep Metropolis(; temperature = 8.0)
    end
    @potts_model CRIfClusterZero begin
        @kinds medium seg
        @variables q(cell)
        @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @drive copy => 0.1 * volume[ifelse(q[new] > 0, 0, cluster[new])]
        @sweep Metropolis(; temperature = 8.0)
    end
    cr_solve_both(
        PottsProblem(CRIfCluster(; name = :i), [op8; [cluster => groups]], (0, 2))
    )
    cr_solve_both(
        PottsProblem(
            CRIfClusterZero(; name = :z), [op8; [cluster => groups, :q => zeros(8)]], (0, 2)
        )
    )
end

@testitem "on-copy cell writes: a column with a sum of the written cell adds on the \
           checkerboard; references and other columns are stored (#208, #236)" setup = [
    CellRefsSetup,
] tags = [:potts, :cell_refs] begin
    using PottsDynamics
    # The lockless checkerboard adds the change of an `@on_copy` cell write
    # (`CorePotts.oncopy_cell!`) when `x` is not a `CellRef`, the write reads the written
    # cell `x[idx]`, and a write of the column is a sum with that read as a bare term.
    # Every other cell write is a plain store: two concurrent copies into one cell leave
    # one of the written values, not their sum minus the old value (#208, #236;
    # test/oncopy_lockless_tests.jl covers the forms and the column rule).
    @potts_model CRWritePaths begin
        @kinds medium seg
        @variables begin
            partner(cell)::CellRef
            other(cell)::CellRef
            n(cell) = 0.0
            m(cell) = 0.0
            k(cell) = 0.0
            tag(cell) = 0.0
            q(cell) = 0.0
            r(cell) = 0.0
        end
        @lattice Lattice((12, 12); boundary = Closed(), neighborhood = Moore(1))
        @energy cells => (volume - 9)^2
        @on_copy begin
            partner[new] ~ partner[old]                        # a reference, another row
            other[new] ~ ifelse(old == 0, other[new], old)     # a reference, its own cell
            n[new] ~ n[new] + 1                                # a counter
            m[new] += 1                                        # `m[new] ~ Pre(m[new]) + 1`
            k[old] ~ k[new] + 1                                # another row
            tag[new] ~ tag[old]                                # another row
            q[new] ~ max(q[new], q[old])                       # not a sum: a store
            r[new] *= 2                                        # `Pre(r[new]) * 2`: a store
        end
        @sweep Metropolis(; temperature = 8.0)
    end
    paths = cr_oncopy_paths(CRWritePaths(; name = :p))
    # `q` and `r` read the written cell, but no write of their columns is a sum: plain
    # stores (D-391 as amended, #236), so concurrent copies leave a value that one of
    # them wrote
    @test paths.adds == Set([:n, :m])
    @test paths.stores == Set([:partner, :other, :k, :tag, :q, :r])
    # negative control of the walk: a write that reads no column is a store
    none = cr_oncopy_paths(CROnCopy(; name = :c))
    @test isempty(none.adds) && none.stores == Set([:partner])
    # one copy committed once on the lockless context: the two forms of the counter add
    # their change, and the stores write their value
    σ = zeros(Int32, 12, 12)
    σ[2:4, 2:4] .= 1
    σ[5:7, 2:4] .= 2
    prob = PottsProblem(
        CRWritePaths(; name = :p),
        [
            ownership => σ, kind => [:seg, :seg], :partner => [2, 1], :other => [0, 0],
            :n => [0.0, 0.0], :m => [0.0, 0.0], :k => [0.0, 0.0], :tag => [1.0, 2.0],
        ],
        (0, 2)
    )
    u = deepcopy(prob.u0)
    prop = first(p for p in cr_props(prob, u) if p.new == 2 && p.old == 1)
    ctx = merge(cr_ctx(prob), (; lockless = true))
    u.ownership[prop.target] = prop.new
    prob.f.commit!(u, prob.p, prop, ctx)
    @test u.cell.partner[2] == 2 && u.cell.other[2] == 1 && u.cell.tag[2] == 1.0
    @test u.cell.n[2] == 1.0 && u.cell.m[2] == 1.0 && u.cell.k[1] == 1.0
end

@testitem "threaded checkerboard: copies into one cell, written values (#208)" setup = [
    CellRefsSetup,
] tags = [:multithreaded] begin
    Threads.nthreads() >= 4 ||
        error("This testitem requires at least 4 Julia threads \
            (got $(Threads.nthreads())); run GROUP=Multithreaded with `julia -t 4`")
    using PottsDynamics
    # Many workgroups per phase on four threads: copies into one cell commit at once. Every
    # saved state holds only values that a copy wrote (#208), and the counters count every
    # copy.
    sol = solve(cr_contended_problem(; mcs = 40), CheckerboardCPM(); saveat = 1)
    @test Symbol(sol.retcode) === :Success
    v0 = Array(sol.u[1].cell.volume)
    @test v0 == fill(128^2, 4)
    strays = filter(!cr_contended_clean, map(u -> cr_contended_strays(u, v0), sol.u))
    @test isempty(strays)
    # the copies moved the boundaries, so the writes ran
    @test sol.u[end].ownership != sol.u[1].ownership
    @test any(!=(0.0), sol.u[end].cell.tag)
end

@testitem "device checkerboard: copies into one cell, written values (#208)" setup = [
    CellRefsSetup,
] tags = [:potts, :cell_refs, :device] begin
    @testset "device checkerboard: copies into one cell, written values (#208)" begin
        if isdefined(@__MODULE__, :PottsDevices) && PottsDevices.on_device()
            backend = PottsDevices.device_backend()
            # one lane per block: copies into one cell from lanes of one wavefront read the
            # same old value, so the additive path would leave a value that no copy wrote
            prob = cr_contended_problem(; T = Float32, mcs = 40)
            sol = solve(prob, CheckerboardCPM(); backend, saveat = 1)
            @test Symbol(sol.retcode) === :Success
            v0 = Array(sol.u[1].cell.volume)
            strays = map(u -> cr_contended_strays(u, v0), sol.u)
            filter!(!cr_contended_clean, strays)
            @test isempty(strays)
            @test Array(sol.u[end].ownership) != Array(sol.u[1].ownership)
            @test any(!=(0.0f0), Array(sol.u[end].cell.tag))
        else
            @test_skip "device (POTTS_GPU=metal|rocm)"
        end
    end
end
