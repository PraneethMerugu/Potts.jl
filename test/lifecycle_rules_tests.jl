# `@transition` and `@retire`: oracles on every CPU lifecycle form, the dormancy of
# kind-scoped components, and the errors of invalid rules

@testitem "@transition: the kind changes, the cell and its state stay" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    σ = lr_blocks(3)
    prob = PottsProblem(
        LRSwitch(; name = :sw), [ownership => σ, kind => fill(:A, 3)], (0, 8)
    )
    lr_each_form() do label, go
        @testset "$label, $(nameof(typeof(alg)))" for alg in (
                SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
            )
            sol = go(prob, alg)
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
end

@testitem "@retire: the sites go to the medium and the trackers to zero" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    σ = lr_blocks(4)
    prob = PottsProblem(
        LRRetire(; name = :rt), [ownership => σ, kind => [:A, :A, :A, :B]], (0, 6)
    )
    lr_each_form() do label, go
        @testset "$label, $(nameof(typeof(alg)))" for alg in (
                SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
            )
            sol = go(prob, alg)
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
end

@testitem "@transition with @divide: the cell transitions first, both get it" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    σ = lr_blocks(3)
    prob = PottsProblem(
        LRBoth(; name = :bo), [ownership => σ, kind => fill(:A, 3)], (0, 4); capacity = 8
    )
    lr_each_form() do label, go
        @testset "$label, $(nameof(typeof(alg)))" for alg in (
                SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)),
            )
            sol = go(prob, alg)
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
end

@testitem "@transition: a kind-scoped component rests outside its kinds" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    # cells 1 and 2 are B from MCS 3 to MCS 5 and return at MCS 6 (cell 2 with its clock
    # reset); cell 3 stays A; cell 4 is B throughout (the negative control)
    σ = lr_blocks(4)
    prob = PottsProblem(
        LRDormant(; name = :dm), [ownership => σ, kind => [:A, :A, :A, :B]], (0, 9)
    )
    r = 0.25
    # the clock gains r in every MCS that the cell starts as A
    a(t, from, to) = r * count(s -> !(from <= s < to), 0:(t - 1))
    for alg in (SequentialCPM(), CheckerboardCPM(; proposal = Moore(1)))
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

@testitem "@transition and @retire: cadence, printing and composition" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    sys = LRSwitch(; name = :sw)
    text = sprint(show, MIME"text/plain"(), sys)
    @test occursin("transition cells(A) => B when", text)
    @test occursin("transition cells(B, C) => A Every(2) when", text)
    text = sprint(show, MIME"text/plain"(), LRRetire(; name = :rt))
    @test occursin("retire  cells(B) when", text)
    # the lifecycle runs every MCS (the gcd of the rule cadences)
    prob = PottsProblem(sys, [ownership => lr_blocks(1), kind => [:A]], (0, 2))
    @test prob.f.lifecycle.every == 1
    # `@extend` keeps the base's rules, then adds its own
    @potts_model LRExtended begin
        @extend x, y, z = base = LRSwitch()
        @kinds medium A B C
        @retire cells(C) when = mcs == 4
    end
    ext = LRExtended(; name = :ex)
    @test length(Potts.part(ext).transitions) == 3
    @test length(Potts.part(ext).retirements) == 1
    sol = lr_solve(
        PottsProblem(ext, [ownership => lr_blocks(3), kind => fill(:A, 3)], (0, 6)),
        SequentialCPM()
    )
    @test sol.u[end].cell.volume[1:3] == [25, 0, 0]
    @test lr_counts(sol) == (0, 2, 3)
end

@testitem "@transition and @retire: invalid rules" setup = [
    LifecycleRulesSetup,
] tags = [:potts, :symbolic] begin
    using Potts
    # construction: the target, the domain, the state rules
    @potts_model LRToMedium begin
        @kinds medium A
        @lattice Lattice((8, 8))
        @transition cells(A) => medium when = volume < 2
        @sweep Metropolis(; temperature = 1.0)
    end
    @test lr_throws(() -> LRToMedium(; name = :e), ArgumentError, "@retire")
    @potts_model LRToClass begin
        @kinds medium A B both = (A, B)
        @lattice Lattice((8, 8))
        @transition cells(A) => both when = volume < 2
        @sweep Metropolis(; temperature = 1.0)
    end
    @test lr_throws(() -> LRToClass(; name = :e), ArgumentError, "kind class")
    @potts_model LRSplitRule begin
        @kinds medium A B
        @variables x(cell) = 1.0
        @lattice Lattice((8, 8))
        @transition cells(A) => B when = volume < 2, x => Split()
        @sweep Metropolis(; temperature = 1.0)
    end
    @test lr_throws(() -> LRSplitRule(; name = :e), ArgumentError, "Split()")
    @potts_model LRRetireTo begin
        @kinds medium A B
        @lattice Lattice((8, 8))
        @retire cells(A) when = volume < 2, sites => B
        @sweep Metropolis(; temperature = 1.0)
    end
    @test lr_throws(() -> LRRetireTo(; name = :e), ArgumentError, "sites => medium")
    @potts_model LRClusters begin
        @kinds medium A B
        @lattice Lattice((8, 8))
        @transition clusters(A) => B when = volume < 2
        @sweep Metropolis(; temperature = 1.0)
    end
    @test lr_throws(() -> LRClusters(; name = :e), ArgumentError, "cells(kinds…)")
    # compilation: the target kind, the state rules' targets
    @potts_model LRNoKind begin
        @kinds medium A
        @lattice Lattice((8, 8))
        @transition cells(A) => 3 when = volume < 2
        @sweep Metropolis(; temperature = 1.0)
    end
    @test lr_throws(
        () -> mtkcompile(LRNoKind(; name = :e)), Potts.PottsCompileError, "not a kind"
    )
    @potts_model LRKindRule begin
        @kinds medium A B
        @lattice Lattice((8, 8))
        @transition cells(A) => B when = volume < 2, kind => 1
        @sweep Metropolis(; temperature = 1.0)
    end
    @test lr_throws(
        () -> mtkcompile(LRKindRule(; name = :e)), Potts.PottsCompileError,
        "the rule's target"
    )
    @potts_model LRVolumeRule begin
        @kinds medium A B
        @lattice Lattice((8, 8))
        @transition cells(A) => B when = volume < 2, volume => 1.0
        @sweep Metropolis(; temperature = 1.0)
    end
    @test lr_throws(
        () -> mtkcompile(LRVolumeRule(; name = :e)), Potts.PottsCompileError,
        "sets a cell variable"
    )
    @potts_model LRTwice begin
        @kinds medium A B
        @variables x(cell) = 1.0
        @lattice Lattice((8, 8))
        @transition cells(A) => B when = volume < 2, x => 1.0, x => 2.0
        @sweep Metropolis(; temperature = 1.0)
    end
    @test lr_throws(
        () -> mtkcompile(LRTwice(; name = :e)), Potts.PottsCompileError, "set twice"
    )
    @potts_model LRClusterDivide begin
        @kinds medium A B
        @lattice Lattice((8, 8))
        @energy clusters(A) => (cluster_volume - 20.0)^2
        @transition cells(A) => B when = volume < 2
        @divide clusters(A) when = cluster_volume > 40
        @sweep Metropolis(; temperature = 1.0)
    end
    @test lr_throws(
        () -> mtkcompile(LRClusterDivide(; name = :e)), Potts.PottsCompileError,
        "@divide clusters"
    )
    # an unknown name in a condition
    @potts_model LRUnknown begin
        @kinds medium A B
        @lattice Lattice((8, 8))
        @retire cells(A) when = neighbor_kind == 1
        @sweep Metropolis(; temperature = 1.0)
    end
    @test lr_error(() -> mtkcompile(LRUnknown(; name = :e))) isa Potts.PottsCompileError
end

@testitem "@transition and @retire on the device (Float32)" setup = [
    GpuSetup, LifecycleRulesSetup,
] tags = [:potts, :gpu, :device] begin
    using Potts
    backend = PottsDevices.device_backend()
    alg = CheckerboardCPM(; proposal = Moore(1))
    go(sys, σ, kinds, tspan) = solve(
        PottsProblem(
            sys, [ownership => σ, kind => kinds], tspan; capacity = 8, T = Float32
        ), alg; backend, saveat = 1
    )
    # the transition oracle of the CPU item
    sol = go(LRSwitch(; name = :sw), lr_blocks(3), fill(:A, 3), (0, 8))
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
    # a transition with a division: both halves carry the new kind and the values
    # (the state at time 3, before the halves grow)
    v = go(LRBoth(; name = :bo), lr_blocks(3), fill(:A, 3), (0, 4)).u[4]
    vol, k, x = Array(v.cell.volume), Array(v.cell.kind), Array(v.cell.x)
    d = findfirst(c -> c > 3 && vol[c] > 0, eachindex(vol))
    @test d !== nothing && vol[1] + vol[d] == 25
    @test k[[1, d]] == [2, 2] && x[[1, d]] == Float32[7, 7]
end
