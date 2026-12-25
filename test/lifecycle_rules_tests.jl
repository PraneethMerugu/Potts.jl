# `@transition` and `@remove`: oracles on the CPU algorithms, the dormancy of
# kind-scoped components, and the errors of invalid rules

@testitem "@transition: the kind changes, the cell and its state stay" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    σ = lr_blocks(3)
    prob = PottsProblem(
        LRSwitch(; name = :sw), [ownership => σ, kind => fill(:A, 3)], (0, 8)
    )
    # without divisions, the cell state keeps no moment trackers
    @test !haskey(prob.u0.cell, :m1)
    @testset "$(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
        )
        sol = lr_solve(prob, alg)
        u = sol.u
        # the cells never move: ids, sites and volumes are those of the start
        @test all(v -> v.ownership == σ, u)
        @test all(v -> v.cell.volume[1:3] == [25, 25, 25], u)
        # MCS 2 ends with the transitions: the first rule that fires wins
        @test u[3].cell.kind[1:3] == [1, 1, 1]
        @test u[4].cell.kind[1:3] == [2, 3, 3]
        # cell 1: `y => x + 1.0` read the old `x`
        @test (u[4].cell.x[1], u[4].cell.y[1], u[4].cell.z[1]) == (5.0, 2.0, 0.0)
        # cells 2 and 3: `kind` is the new kind; the other values stay
        @test u[4].cell.z[2:3] == [3.0, 3.0] && u[4].cell.x[2:3] == [1.0, 1.0]
        # back to A at the first even MCS ≥ 5 (MCS 6), with every value kept
        @test u[7].cell.kind[1:3] == [2, 3, 3]
        @test u[8].cell.kind[1:3] == [1, 1, 1]
        @test u[8].cell.x[1:3] == [5.0, 1.0, 1.0] && u[8].cell.z[1:3] == [0.0, 3.0, 3.0]
        @test lr_counts(sol) == (0, 0, 6)
    end
end

@testitem "@remove: the sites go to the medium and the trackers to zero" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    σ = lr_blocks(4)
    prob = PottsProblem(
        LRRetire(; name = :rt), [ownership => σ, kind => [:A, :A, :A, :B]], (0, 6)
    )
    @testset "$(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
        )
        sol = lr_solve(prob, alg)
        u = sol.u
        # cell 4 retires at MCS 1 (`sites => medium`), cell 2 at MCS 3
        @test count(==(4), u[2].ownership) == 25 && count(==(4), u[3].ownership) == 0
        @test count(==(2), u[4].ownership) == 25 && count(==(2), u[5].ownership) == 0
        @test u[end].cell.volume[1:4] == [25, 0, 25, 0]
        @test all(iszero, u[end].cell.m1[:, [2, 4]])
        # the other sites keep their owners
        @test u[end].ownership == ifelse.((σ .== 2) .| (σ .== 4), Int32(0), σ)
        # the retirement wins: cell 2 neither transitions nor divides; cell 1
        # transitions
        @test u[end].cell.kind[1:3] == [2, 1, 1] && u[end].cell.x[1] == 4.0
        @test lr_counts(sol) == (0, 2, 1)
    end
end

@testitem "@transition with @divide: the cell transitions first, both get it" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    σ = lr_blocks(3)
    prob = PottsProblem(
        LRBoth(; name = :bo), [ownership => σ, kind => fill(:A, 3)], (0, 4); capacity = 8
    )
    @testset "$(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
        )
        sol = lr_solve(prob, alg)
        u = sol.u[4]
        d = findfirst(c -> c > 3 && u.cell.volume[c] > 0, eachindex(u.cell.volume))
        @test d !== nothing
        @test u.cell.volume[1] + u.cell.volume[d] == 25
        # both halves: the new kind, the transition's value and the division's
        @test u.cell.kind[[1, d]] == [2, 2]
        @test u.cell.x[[1, d]] == [7.0, 7.0] && u.cell.w[[1, d]] == [3.0, 3.0]
        # the cells that only transition
        @test u.cell.kind[2:3] == [2, 2] && u.cell.x[2:3] == [7.0, 7.0]
        @test u.cell.w[2:3] == [0.0, 0.0]
        @test lr_counts(sol) == (1, 0, 3)
    end
end

@testitem "@transition: a kind-scoped component rests outside its kinds" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    # cells 1 and 2 are B from MCS 3 to MCS 5 and return at MCS 6 (cell 2 with its clock
    # reset); cell 3 stays A; cell 4 is B throughout (the negative control)
    σ = lr_blocks(4)
    prob = PottsProblem(
        LRDormant(; name = :dm), [ownership => σ, kind => [:A, :A, :A, :B]], (0, 9)
    )
    r = 0.25
    # the clock gains r in every MCS that the cell starts as A
    a(t, from, to) = r * count(s -> !(from <= s < to), 0:(t - 1))
    @testset "$(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
        )
        u = lr_solve(prob, alg).u
        m(c) = [v.cell.ck₊lr_m[c] for v in u]
        @test [v.cell.kind[1] for v in u] == [1, 1, 1, 2, 2, 2, 1, 1, 1, 1]
        @test m(1) ≈ [a(t, 3, 6) for t in 0:9]
        @test m(2) ≈ [t < 6 ? a(t, 3, 6) : r * (t - 6) for t in 0:9]
        @test m(3) ≈ r .* (0:9)
        # the component never runs in a cell that is never of its kinds
        @test all(iszero, m(4))
    end
end

@testitem "@transition: a value that draws, and a kind name as the target" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    prob = PottsProblem(
        LRDraw(; name = :dr), [ownership => lr_blocks(6), kind => fill(:A, 6)], (0, 3);
        seed = 7
    )
    named = PottsProblem(
        LRNamed(; name = :nm), [ownership => lr_blocks(2), kind => fill(:A, 2)], (0, 3)
    )
    draws = Dict{String, Vector{Float64}}()
    @testset "$(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
        )
        sol = lr_solve(prob, alg)
        x = sol.u[end].cell.x[1:6]
        @test sol.u[2].cell.x[1:6] == fill(-1.0, 6)
        # one uniform draw per cell, each its own
        @test all(v -> 0 <= v < 1, x) && allunique(x)
        draws["$(nameof(typeof(alg)))"] = x
        # `:C` is kind 3
        @test lr_solve(named, alg).u[end].cell.kind[1:2] == [3, 3]
    end
    # the draws are a function of the seed, the MCS and the cell: every algorithm draws
    # the same numbers
    @test allequal(values(draws))
    @test lr_solve(remake(prob; seed = 8), SequentialCPM()).u[end].cell.x[1:6] !=
        draws["SequentialCPM"]
end

@testitem "@remove with a cadence: the rule runs at multiples of `n`" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    sys = LRCadence(; name = :cd)
    @test occursin("remove  cells(A) Every(3) when", sprint(show, MIME"text/plain"(), sys))
    prob = PottsProblem(sys, [ownership => lr_blocks(3), kind => [:A, :B, :A]], (0, 6))
    @test prob.f.lifecycle.every == 1
    @test !haskey(prob.u0.cell, :m1)
    @testset "$(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
        )
        sol = lr_solve(prob, alg)
        vol(c) = [v.cell.volume[c] for v in sol.u]
        # cell 1 meets its condition from MCS 1 and goes at MCS 3; cell 2's rule of
        # cadence 1 takes it at MCS 1; cell 3 stays
        @test vol(1) == [25, 25, 25, 25, 0, 0, 0]
        @test vol(2) == [25, 25, 0, 0, 0, 0, 0]
        @test vol(3) == fill(25, 7)
        @test lr_counts(sol) == (0, 2, 0)
    end
end

@testitem "@transition and @remove: moment trackers only with divisions" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    # a model with removals and transitions alone keeps no moments, and runs
    prob = PottsProblem(
        LRCadence(; name = :cd), [ownership => lr_blocks(3), kind => [:A, :B, :A]], (0, 6)
    )
    @test !haskey(prob.u0.cell, :m1)
    @test lr_solve(prob, SequentialCPM()).retcode ==
        PottsDynamics.SciMLBase.ReturnCode.Success
    # a model with a division keeps them
    rt = PottsProblem(
        LRRetire(; name = :rt), [ownership => lr_blocks(4), kind => [:A, :A, :A, :B]],
        (0, 6)
    )
    @test haskey(rt.u0.cell, :m1)
end

@testitem "@transition and @remove: cadence, printing and composition" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    sys = LRSwitch(; name = :sw)
    text = sprint(show, MIME"text/plain"(), sys)
    @test occursin("transition cells(A) => B when", text)
    @test occursin("transition cells(B, C) => A Every(2) when", text)
    text = sprint(show, MIME"text/plain"(), LRRetire(; name = :rt))
    @test occursin("remove  cells(B) when", text)
    # the lifecycle runs every MCS (the gcd of the rule cadences)
    prob = PottsProblem(sys, [ownership => lr_blocks(1), kind => [:A]], (0, 2))
    @test prob.f.lifecycle.every == 1
    # `@extend` keeps the base's rules, then adds its own
    @potts_model LRExtended begin
        @extend x, y, z = base = LRSwitch()
        @kinds medium A B C
        @remove cells(C) when = mcs == 4
    end
    ext = LRExtended(; name = :ex)
    @test length(PottsDynamics.part(ext).transitions) == 3
    @test length(PottsDynamics.part(ext).removals) == 1
    sol = lr_solve(
        PottsProblem(ext, [ownership => lr_blocks(3), kind => fill(:A, 3)], (0, 6)),
        SequentialCPM()
    )
    @test sol.u[end].cell.volume[1:3] == [25, 0, 0]
    @test lr_counts(sol) == (0, 2, 3)
end

@testitem "@transition and @remove: invalid rules" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    # construction: the target, the domain, the state rules
    @potts_model LRToMedium begin
        @kinds medium A
        @lattice Lattice((8, 8))
        @transition cells(A) => medium when = volume < 2
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws ArgumentError LRToMedium(; name = :e)
    @test_throws "@remove" LRToMedium(; name = :e)
    @potts_model LRToClass begin
        @kinds medium A B both = (A, B)
        @lattice Lattice((8, 8))
        @transition cells(A) => both when = volume < 2
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws ArgumentError LRToClass(; name = :e)
    @test_throws "kind class" LRToClass(; name = :e)
    @potts_model LRSplitRule begin
        @kinds medium A B
        @variables x(cell) = 1.0
        @lattice Lattice((8, 8))
        @transition cells(A) => B when = volume < 2, x => Halve()
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws ArgumentError LRSplitRule(; name = :e)
    @test_throws "Halve()" LRSplitRule(; name = :e)
    @potts_model LRRemoveTo begin
        @kinds medium A B
        @lattice Lattice((8, 8))
        @remove cells(A) when = volume < 2, sites => B
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws ArgumentError LRRemoveTo(; name = :e)
    @test_throws "sites => medium" LRRemoveTo(; name = :e)
    @potts_model LRClusters begin
        @kinds medium A B
        @lattice Lattice((8, 8))
        @transition clusters(A) => B when = volume < 2
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws ArgumentError LRClusters(; name = :e)
    @test_throws "cells(kinds…)" LRClusters(; name = :e)
    # compilation: the target kind, the state rules' targets
    @potts_model LRNoKind begin
        @kinds medium A
        @lattice Lattice((8, 8))
        @transition cells(A) => 3 when = volume < 2
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(LRNoKind(; name = :e))
    @test_throws "not a kind" mtkcompile(LRNoKind(; name = :e))
    @potts_model LRNoName begin
        @kinds medium A B
        @lattice Lattice((8, 8))
        @transition cells(A) => :D when = volume < 2
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(LRNoName(; name = :e))
    @test_throws "`D` is not a kind" mtkcompile(LRNoName(; name = :e))
    @potts_model LRClassName begin
        @kinds medium A B both = (A, B)
        @lattice Lattice((8, 8))
        @transition cells(B) => :both when = volume < 2
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(LRClassName(; name = :e))
    @test_throws "kind class" mtkcompile(LRClassName(; name = :e))
    @potts_model LRKindRule begin
        @kinds medium A B
        @lattice Lattice((8, 8))
        @transition cells(A) => B when = volume < 2, kind => 1
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(LRKindRule(; name = :e))
    @test_throws "the rule's target" mtkcompile(LRKindRule(; name = :e))
    @potts_model LRVolumeRule begin
        @kinds medium A B
        @lattice Lattice((8, 8))
        @transition cells(A) => B when = volume < 2, volume => 1.0
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(LRVolumeRule(; name = :e))
    @test_throws "sets a cell variable" mtkcompile(LRVolumeRule(; name = :e))
    @potts_model LRTwice begin
        @kinds medium A B
        @variables x(cell) = 1.0
        @lattice Lattice((8, 8))
        @transition cells(A) => B when = volume < 2, x => 1.0, x => 2.0
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(LRTwice(; name = :e))
    @test_throws "set twice" mtkcompile(LRTwice(; name = :e))
    # an unknown name in a condition
    @potts_model LRUnknown begin
        @kinds medium A B
        @lattice Lattice((8, 8))
        @remove cells(A) when = neighbor_kind == 1
        @sweep Metropolis(; temperature = 1.0)
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(LRUnknown(; name = :e))
end

@testitem "@transition: a value reads another cell only where no rule writes" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    @potts_model LRCrossBase begin
        @kinds medium A B
        @variables begin
            partner(cell)::CellRef
            y(cell) = 0.0
            q(cell) = 2.0
            w(cell) = 0.0
        end
        @lattice Lattice((8, 8))
        @divide cells(B) when = volume > 40, w => 1.0
        @sweep Metropolis(; temperature = 1.0)
    end
    # refused: a variable that a transition sets
    @potts_model LRCrossY begin
        @extend partner, y = base = LRCrossBase()
        @kinds medium A B
        @transition cells(A) => B when = volume < 2, y => y[partner] + 1.0
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(LRCrossY(; name = :e))
    @test_throws "may set it while this one runs" mtkcompile(LRCrossY(; name = :e))
    # refused: a reference read through a reference
    @potts_model LRCrossRef begin
        @extend partner, y, q = base = LRCrossBase()
        @kinds medium A B
        @transition cells(A) => B when = volume < 2, y => q[partner[partner]]
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(LRCrossRef(; name = :e))
    @test_throws "resets that cell's references" mtkcompile(LRCrossRef(; name = :e))
    # refused: a tracker and a contact count
    @potts_model LRCrossVolume begin
        @extend partner, y = base = LRCrossBase()
        @kinds medium A B
        @transition cells(A) => B when = volume < 2, y => volume[partner]
    end
    @test_throws PottsDynamics.PottsCompileError mtkcompile(LRCrossVolume(; name = :e))
    @test_throws "update it while the transitions" mtkcompile(LRCrossVolume(; name = :e))
    # allowed: the cell's own variables and trackers, another cell's kind, generation and
    # serial, its variables that no transition sets (also one that a division sets), and
    # another cell's value through an update
    @potts_model LRCrossOwn begin
        @extend partner, y, q, w = base = LRCrossBase()
        @kinds medium A B
        @variables y_seen(cell) = 0.0
        @after_mcs y_seen ~ y[partner]
        @transition cells(A) => B when = y[partner] > 1,
            y => y + volume + q[partner] + w[partner] + kind[partner] + y_seen +
            generation[partner] + birth[partner]
    end
    @test mtkcompile(LRCrossOwn(; name = :ok)) isa PottsDynamics.CompiledPottsSystem
end

@testitem "@transition: another cell's kind and division values are pre-round" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    # cells 1 and 2, partners of each other, transition to B and divide (setting `w`) in
    # MCS 2; their values read the partner's kind and `w` before that MCS's rules
    prob = PottsProblem(
        LRPartner(; name = :pt),
        [ownership => lr_blocks(3), kind => fill(:A, 3), :partner => [2, 1, 0]], (0, 3);
        capacity = 8
    )
    seen = Dict{String, Any}()
    @testset "$(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
        )
        u = lr_solve(prob, alg).u[4]
        @test u.cell.kind[1:3] == [2, 2, 1] && u.cell.w[1:3] == [3.0, 3.0, 0.0]
        @test u.cell.k_seen[1:2] == [1.0, 1.0] && u.cell.w_seen[1:2] == [0.0, 0.0]
        # the partner's generation and serial before its division (a daughter takes
        # the next ones)
        @test u.cell.g_seen[1:2] == [1.0, 1.0] && u.cell.b_seen[1:2] == [2.0, 1.0]
        seen["$(nameof(typeof(alg)))"] = (
            u.cell.k_seen[1:2], u.cell.w_seen[1:2], u.cell.g_seen[1:2],
            u.cell.b_seen[1:2],
        )
    end
    @test length(seen) == 2 && allequal(values(seen))
end

@testitem "@transition: a retiring or dividing partner reads as before the MCS" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
    # 72 pairs of a partner that retires (36) or divides (36) and a transitioning cell that
    # reads its partner in the MCS of the event; in half of each the partner comes first
    # in the event list (the lower id). Every read is the partner's value before the MCS,
    # on any number of threads (a read after a removal gives 0).
    prob, tr = lr_race_problem()
    p0 = prob.u0.cell.partner
    r0 = prob.u0.cell.r
    gone, split = filter(c -> r0[p0[c]] < 1.5, tr), filter(c -> r0[p0[c]] > 1.5, tr)
    # without a birth column a cell's birth is its id
    b0 = Float64.(p0[tr])
    @test length(tr) == 72 && count(c -> p0[c] < c, tr) == 36
    @test length(gone) == length(split) == 36
    @test count(c -> p0[c] < c, gone) == count(c -> p0[c] < c, split) == 18
    @testset "$(nameof(typeof(alg))), run $j" for alg in (
                SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
            ), j in 1:3
        integ = init(prob, alg; saveat = 1)
        @test integ.lcache.device isa CorePotts.LifecyclePipeline
        sol = solve!(integ)
        u = sol.u[4]
        @test lr_counts(sol) == (36, 36, 72)
        @test all(==(0), u.cell.volume[p0[gone]])
        @test all(>(0), u.cell.volume[p0[split]])
        @test all(==(2), u.cell.kind[tr])
        @test all(==(1.0), u.cell.k_seen[tr])
        @test all(==(1.0), u.cell.g_seen[tr])
        @test u.cell.b_seen[tr] == b0
    end
end

@testitem "@transition: a cluster member reads its pre-round cluster totals" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
    # 48 clusters of a transitioning cell, a retiree and a divider in the same MCS; the
    # transitioning cell reads its own cluster's volume and surface, float or integer. The
    # reads are the totals before the MCS (75 sites; a read after the round gives 50).
    @testset "surface $(something(S, Float64))" for S in (nothing, Int32)
        prob, tr = lr_race_cluster_problem(; S)
        c0 = prob.u0.cell
        lab = c0.cluster[tr]
        @test length(tr) == 48 && allequal(c0.cluster_volume[lab])
        @test c0.cluster_volume[lab[1]] == 75
        @test eltype(c0.cluster_surface) == something(S, Float64)
        s0 = Float64.(c0.cluster_surface[lab])
        @test all(>(0), s0)
        @testset "$(nameof(typeof(alg))), run $j" for alg in (
                    SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
                ), j in 1:3
            integ = init(prob, alg; saveat = 1)
            @test integ.lcache.device isa CorePotts.LifecyclePipeline
            sol = solve!(integ)
            u = sol.u[4]
            @test lr_counts(sol) == (48, 48, 48)
            @test all(==(2), u.cell.kind[tr])
            @test all(==(75.0), u.cell.v_seen[tr])
            @test u.cell.s_seen[tr] == s0
            # a retired label cell hands its cluster to a remaining member
            @test all(==(50), u.cell.cluster_volume[u.cell.cluster[tr]])
        end
    end
end

@testitem "@transition: the cell's own contact count is pre-round" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
    # two touching blocks; in MCS 2, cell 2 retires while cell 1 transitions and counts
    # its contacts with the medium
    σ = zeros(Int32, 24, 24)
    σ[3:7, 3:7] .= 1
    σ[8:12, 3:7] .= 2
    prob = PottsProblem(
        LROwnContacts(; name = :oc), [ownership => σ, kind => [:A, :A]], (0, 4)
    )
    # the contacts with the medium of cell 1 in `s`, over the lattice's Moore(1)
    # neighborhood
    function medium_contacts(s)
        return sum(
            s[i + di, j + dj] == 0 for i in axes(s, 1), j in axes(s, 2)
                for di in -1:1, dj in -1:1 if s[i, j] == 1 && (di, dj) != (0, 0)
        )
    end
    before, after = medium_contacts(σ), medium_contacts(ifelse.(σ .== 2, Int32(0), σ))
    @test before < after
    seen = Dict{String, Float64}()
    @testset "$(nameof(typeof(alg)))" for alg in (
            SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
        )
        u = lr_solve(prob, alg).u
        @test u[3].ownership == σ && u[4].cell.volume[1:2] == [25, 0]
        @test u[4].cell.kind[1] == 2 && u[4].cell.z[1] == before
        seen["$(nameof(typeof(alg)))"] = u[4].cell.z[1]
    end
    @test length(seen) == 2 && allequal(values(seen))
end

@testitem "@transition, @remove and @divide: the rule functions" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    # public, for models built without the macro
    @test all(n -> Base.ispublic(PottsDynamics, n), (:transition, :remove, :divide))
    @test PottsDynamics.transition(PottsDynamics.cells(1) => :B; when = true).to === :B
    @test PottsDynamics.transition(PottsDynamics.cells(1) => 2; when = true).to === 2
    # a rule without its condition
    for f in (
            () -> PottsDynamics.transition(PottsDynamics.cells(1) => 2),
            () -> PottsDynamics.remove(PottsDynamics.cells(1)),
            () -> PottsDynamics.divide(PottsDynamics.cells(1)),
        )
        @test_throws ArgumentError f()
        @test_throws "needs its condition" f()
    end
    @potts_model LRNoWhenT begin
        @kinds medium A B
        @lattice Lattice((8, 8))
        @transition cells(A) => B
        @sweep Metropolis(; temperature = 1.0)
    end
    @potts_model LRNoWhenR begin
        @kinds medium A
        @lattice Lattice((8, 8))
        @remove cells(A)
        @sweep Metropolis(; temperature = 1.0)
    end
    @potts_model LRNoWhenD begin
        @kinds medium A
        @lattice Lattice((8, 8))
        @divide cells(A)
        @sweep Metropolis(; temperature = 1.0)
    end
    for (m, tok) in (
            (LRNoWhenT, "@transition"), (LRNoWhenR, "@remove"), (LRNoWhenD, "@divide"),
        )
        @test_throws ArgumentError m(; name = :e)
        @test_throws ["needs its condition", tok] m(; name = :e)
    end
end

@testitem "@transition and @remove on the device (Float32)" setup = [
    GpuSetup, LifecycleRulesSetup,
] tags = [:potts, :gpu, :device] begin
    using PottsDynamics
    backend = PottsDevices.device_backend()
    alg = CheckerboardCPM(; proposal = Moore(1))
    go(sys, σ, kinds, tspan) = solve(
        PottsProblem(
            sys, [ownership => σ, kind => kinds], tspan; capacity = 8, T = Float32
        ), alg; backend, saveat = 1
    )
    # the transition oracle of the CPU item, without moment trackers
    sol = go(LRSwitch(; name = :sw), lr_blocks(3), fill(:A, 3), (0, 8))
    @test !haskey(sol.u[end].cell, :m1)
    u = [
        (; kind = Array(v.cell.kind), x = Array(v.cell.x), z = Array(v.cell.z))
            for v in sol.u
    ]
    @test u[4].kind[1:3] == [2, 3, 3] && u[8].kind[1:3] == [1, 1, 1]
    @test u[4].x[1:3] == Float32[5, 1, 1] && u[4].z[1:3] == Float32[0, 3, 3]
    @test lr_counts(sol) == (0, 0, 6)
    # the retirement oracle
    σ = lr_blocks(4)
    sol = go(LRRetire(; name = :rt), σ, [:A, :A, :A, :B], (0, 6))
    v = sol.u[end]
    @test Array(v.ownership) == ifelse.((σ .== 2) .| (σ .== 4), Int32(0), σ)
    @test Array(v.cell.volume)[1:4] == [25, 0, 25, 0]
    @test all(iszero, Array(v.cell.m1)[:, [2, 4]])
    @test lr_counts(sol) == (0, 2, 1)
    # the cadence oracle: removals alone, without moment trackers
    sol = go(LRCadence(; name = :cd), lr_blocks(3), [:A, :B, :A], (0, 6))
    @test !haskey(sol.u[end].cell, :m1)
    @test [Array(v.cell.volume)[1:3] for v in sol.u[[2, 3, 5, 7]]] ==
        [[25, 25, 25], [25, 0, 25], [0, 0, 25], [0, 0, 25]]
    @test lr_counts(sol) == (0, 2, 0)
    # a transition with a division: both halves carry the new kind and the values
    # (the state at time 3, before the halves grow)
    v = go(LRBoth(; name = :bo), lr_blocks(3), fill(:A, 3), (0, 4)).u[4]
    vol, k, x = Array(v.cell.volume), Array(v.cell.kind), Array(v.cell.x)
    d = findfirst(c -> c > 3 && vol[c] > 0, eachindex(vol))
    @test d !== nothing && vol[1] + vol[d] == 25
    @test k[[1, d]] == [2, 2] && x[[1, d]] == Float32[7, 7]
end

@testitem "@transition on the device: a partner retiring or dividing in the MCS" setup = [
    GpuSetup, LifecycleRulesSetup,
] tags = [:potts, :gpu, :device] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
    # the pairs of the CPU item: every read is the partner's value before the MCS
    backend = PottsDevices.device_backend()
    prob, tr = lr_race_problem(; T = Float32)
    p0 = prob.u0.cell.partner
    r0 = prob.u0.cell.r
    gone, split = filter(c -> r0[p0[c]] < 1.5, tr), filter(c -> r0[p0[c]] > 1.5, tr)
    b0 = Float32.(p0[tr])
    for j in 1:3
        integ = init(prob, CheckerboardCPM(; proposal = Moore(1)); backend, saveat = 1)
        @test integ.lcache.device isa CorePotts.LifecyclePipeline
        sol = solve!(integ)
        u = sol.u[4]
        @test lr_counts(sol) == (36, 36, 72)
        vol = Array(u.cell.volume)
        @test all(==(0), vol[p0[gone]]) && all(>(0), vol[p0[split]])
        @test all(==(2), Array(u.cell.kind)[tr])
        @test all(==(1.0f0), Array(u.cell.k_seen)[tr])
        @test all(==(1.0f0), Array(u.cell.g_seen)[tr])
        @test Array(u.cell.b_seen)[tr] == b0
    end
end

@testitem "@transition on the device: a cluster member reads its cluster's totals" setup = [
    GpuSetup, LifecycleRulesSetup,
] tags = [:potts, :gpu, :device] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
    # the clusters of the CPU item with an integer surface: every read is the total
    # before the MCS
    backend = PottsDevices.device_backend()
    prob, tr = lr_race_cluster_problem(; T = Float32, S = Int32)
    c0 = prob.u0.cell
    lab = c0.cluster[tr]
    s0 = Float32.(c0.cluster_surface[lab])
    @test eltype(c0.cluster_surface) == Int32 && all(>(0), s0)
    for j in 1:3
        integ = init(prob, CheckerboardCPM(; proposal = Moore(1)); backend, saveat = 1)
        @test integ.lcache.device isa CorePotts.LifecyclePipeline
        sol = solve!(integ)
        u = sol.u[4]
        @test lr_counts(sol) == (48, 48, 48)
        @test all(==(2), Array(u.cell.kind)[tr])
        @test all(==(75.0f0), Array(u.cell.v_seen)[tr])
        @test Array(u.cell.s_seen)[tr] == s0
        @test all(==(50), Array(u.cell.cluster_volume)[Array(u.cell.cluster)[tr]])
    end
end

@testitem "@remove: the old section name @retire is refused with the new name \
    (D-394)" tags = [:potts, :symbolic] begin
    using PottsDynamics
    function build_err(sec)
        mod = Module(:LRRemove)
        Core.eval(mod, :(using PottsDynamics))
        ex = quote
            @potts_model LRRm begin
                @kinds medium A
                @lattice Lattice((12, 12))
                @energy cells => (volume - 9.0)^2
                $sec
                @sweep Metropolis(; temperature = 1.0)
            end
            LRRm(; name = :m)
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
    @test build_err(:(@remove cells(A) when = volume < 2)) == "built"
    e = build_err(:(@retire cells(A) when = volume < 2))
    @test occursin("`@retire` is not a section of a model body", e) &&
        occursin("`@remove cells(", e) && !occursin("UndefVarError", e) ||
        (println(e); false)
end

@testitem "@divide: the old state rule `Split()` is refused with the new name `Halve()` \
    (D-395)" tags = [:potts, :symbolic] begin
    using PottsDynamics
    function build_err(rule)
        mod = Module(:HalveRename)
        Core.eval(mod, :(using PottsDynamics))
        ex = quote
            @potts_model HvRn begin
                @kinds medium A
                @variables m(cell) = 4.0
                @lattice Lattice((12, 12))
                @energy cells => (volume - 9.0)^2
                @divide cells(A) when = volume > 30, $rule
                @sweep Metropolis(; temperature = 1.0)
            end
            HvRn(; name = :m)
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
    @test build_err(:(m => Halve())) == "built"
    e = build_err(:(m => Split()))
    @test occursin("`Split()` is `Halve()`", e) && occursin("`x => Halve()`", e) &&
        !occursin("UndefVarError", e) || (println(e); false)
end
