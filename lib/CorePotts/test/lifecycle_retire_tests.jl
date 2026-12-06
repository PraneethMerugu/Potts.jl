# `RetireTo` (`Lifecycle(…; retire)`, D-332 P1, P2): the refusals of the constructors and
# of the pipeline (D-292)

@testitem "RetireTo: invalid arguments and states are refused" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle] begin
    using CorePotts: RetireTo
    # every removed cell retires to the medium
    to(st, p, ctx, key, mcs, c, rule) = Int32(0)
    trigger(st, p, ctx, key, mcs, c) = EVENT_NONE
    # the update columns: names, each once
    err = @test_throws ArgumentError RetireTo(to; columns = (1,))
    @test occursin("`columns`", err.value.msg) && occursin("column names", err.value.msg)
    err = @test_throws ArgumentError RetireTo(to; columns = (:tag, :tag))
    @test occursin("`columns`", err.value.msg) && occursin("twice", err.value.msg)
    @test RetireTo(to; columns = (:tag, :target)).columns == (:tag, :target)
    # the `retire` keyword of `Lifecycle`
    err = @test_throws ArgumentError Lifecycle(trigger; retire = to)
    @test occursin("`retire`", err.value.msg) && occursin("`RetireTo`", err.value.msg)
    @test Lifecycle(trigger; retire = RetireTo(to)).retire isa RetireTo
    # the pipeline: an update column that the state does not hold
    rng = Xoshiro(7)
    r = (0.05, 0.0, 0.0, 0.0)
    lat = Lattice((24, 24))
    prob = pl_problem(rng, lat; n = 8, spare = 2, r, retire = RetireTo(to))
    @test init(prob, SequentialCPM()).lcache.device isa LifecyclePipeline
    prob = pl_problem(
        rng, lat; n = 8, spare = 2, r, retire = RetireTo(to; columns = (:nope,))
    )
    err = @test_throws ArgumentError init(prob, SequentialCPM())
    @test occursin("`nope`", err.value.msg) && occursin("does not hold", err.value.msg)
    # the pipeline: a state with the `pieces` trackers
    prob = pl_problem(
        rng, lat; n = 8, spare = 2, r, pieces = (:face,), retire = RetireTo(to)
    )
    err = @test_throws ArgumentError init(prob, SequentialCPM())
    @test occursin("`RetireTo`", err.value.msg) && occursin("`pieces`", err.value.msg)
end
