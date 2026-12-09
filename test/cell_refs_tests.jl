# Cell references (R6): regressions found in review of the D-231 implementation. The
# specification is the frozen acceptance test
# lib/PottsModels/test/acceptance/cell_references_tests.jl; these cover forms it does not
# reach.

@testsetup module CellRefsSetup
using Potts, Test
using Potts: CorePotts
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))
using Potts: CorePotts

cr_ctx(prob) = Potts._host_ctx(prob)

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
            Potts._killing_credit(prob, u, prop, a)
        worst = max(worst, abs(g))
    end
    return worst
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
    @divide cells(blob) when = mcs == 2, along = (1.0, 0.0)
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
    @divide cells(cyto) when = mcs == 100000, along = (1.0, 0.0)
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
    @divide cells(blob) when = mcs == 6, along = (1.0, 0.0)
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
        @test err isa Potts.PottsCompileError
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
        @test !haskey(plain.u0.model, Potts.REF_COUNTS)
        σ0 = copy(plain.u0.ownership)
        σ0[9, 9] = 3
        @test plain.f.fingerprint == PottsProblem(
            CROnCopy(; name = :rb), [ownership => σ0, :partner => [3, 3, 0]],
            (0, 2); capacity = 4
        ).f.fingerprint
        @test tracked.f.fingerprint != plain.f.fingerprint
        @test_logs solve(plain, SequentialCPM())
        # on: one warning naming the energy term
        @test haskey(tracked.u0.model, Potts.REF_COUNTS)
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
        @test haskey(remake(plain; track = (:references,)).u0.model, Potts.REF_COUNTS)
        @test !haskey(remake(tracked; track = ()).u0.model, Potts.REF_COUNTS)
        @test haskey(remake(tracked; u0 = plain.u0).u0.model, Potts.REF_COUNTS)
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
        @test err isa Potts.PottsCompileError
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
        @test err isa Potts.PottsCompileError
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
    using Potts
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
