# `RemoveTo` (`Lifecycle(…; remove)`, D-332 P1, P2): the refusals of the constructors and
# of the pipeline (D-292)

@testitem "RemoveTo: invalid arguments and states are refused" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle] begin
    using CorePotts: RemoveTo, EVENT_NONE
    # every removed cell retires to the medium
    to(st, p, ctx, key, mcs, c, rule) = Int32(0)
    trigger(st, p, ctx, key, mcs, c) = EVENT_NONE
    # the update columns: names, each once
    err = @test_throws ArgumentError RemoveTo(to; columns = (1,))
    @test occursin("`columns`", err.value.msg) && occursin("column names", err.value.msg)
    err = @test_throws ArgumentError RemoveTo(to; columns = (:tag, :tag))
    @test occursin("`columns`", err.value.msg) && occursin("twice", err.value.msg)
    @test RemoveTo(to; columns = (:tag, :target)).columns == (:tag, :target)
    # the `remove` keyword of `Lifecycle`
    err = @test_throws ArgumentError Lifecycle(trigger; remove = to)
    @test occursin("`remove`", err.value.msg) && occursin("`RemoveTo`", err.value.msg)
    @test Lifecycle(trigger; remove = RemoveTo(to)).remove isa RemoveTo
    # the pipeline: an update column that the state does not hold
    rng = Xoshiro(7)
    r = (0.05, 0.0, 0.0, 0.0)
    lat = Lattice((24, 24))
    prob = pl_problem(rng, lat; n = 8, spare = 2, r, remove = RemoveTo(to))
    @test init(prob, SequentialCPM()).lcache.device isa LifecyclePipeline
    prob = pl_problem(
        rng, lat; n = 8, spare = 2, r, remove = RemoveTo(to; columns = (:nope,))
    )
    err = @test_throws ArgumentError init(prob, SequentialCPM())
    @test occursin("`nope`", err.value.msg) && occursin("does not hold", err.value.msg)
    # the pipeline: a state with the `pieces` trackers
    prob = pl_problem(
        rng, lat; n = 8, spare = 2, r, pieces = (:face,), remove = RemoveTo(to)
    )
    err = @test_throws ArgumentError init(prob, SequentialCPM())
    @test occursin("`RemoveTo`", err.value.msg) && occursin("`pieces`", err.value.msg)
end
