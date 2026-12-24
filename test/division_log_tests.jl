# The division log (P6.13, D-350, D-373): a model that keeps cell serials (it reads
# `birth`, here through `@observed bth(cell) ~ birth`) records each division as
# `(mcs, parent, daughter)` serials, written on the device by the lifecycle pipeline and
# read on the host at the read points (`current_state`, a save, `checkpoint`, the end of
# the run).
#
# Oracle (D-048): the division rule `mother => birth` writes the parent's serial into both
# daughters, so the first saved record of each serial gives its parent, independent of the
# log. Founders (`mother == 0`) and records where `mother` is the cell's own serial (the
# parent after it divides) are dropped. Negative controls: a model without serials throws
# the recipe error, and a log too small for a round loses records and throws.

@testsetup module DivisionLogSetup
using PottsDynamics, Test
using PottsDynamics: CorePotts
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))

@potts_model DLMother begin
    @kinds medium blob
    @variables mother(cell) = 0.0
    @lattice Lattice((24, 24); boundary = Closed(), neighborhood = Moore(1))
    @energy cells => 2.0 * (volume - 16)^2
    @divide cells(blob) when = volume >= 14, along = RandomPlane(), mother => birth
    @observed bth(cell) ~ birth
    @sweep Metropolis(; temperature = 4.0)
end

# the same model without serials (it never reads `birth`)
@potts_model DLPlain begin
    @kinds medium blob
    @lattice Lattice((24, 24); boundary = Closed(), neighborhood = Moore(1))
    @energy cells => 2.0 * (volume - 16)^2
    @divide cells(blob) when = volume >= 14, along = RandomPlane()
    @sweep Metropolis(; temperature = 4.0)
end

function dl_sigma()
    σ = zeros(Int32, 24, 24)
    σ[3:6, 3:6] .= 1
    σ[12:15, 12:15] .= 2
    σ[3:6, 16:19] .= 3
    return σ
end

function dl_problem(model = DLMother(; name = :m); tspan = (0, 40), seed = 1, kw...)
    return PottsProblem(
        model, [ownership => dl_sigma(), kind => fill(:blob, 3)],
        tspan; seed, capacity = 64, kw...
    )
end

# the first saved record `(t, parent, daughter)` of each serial born in the run
function dl_oracle(sol)
    seen = Set{Int64}()
    recs = Tuple{Int64, Int64, Int64}[]
    for (t, u) in zip(sol.t, sol.u)
        b, m, v = Array(u.cell.birth), Array(u.cell.mother), Array(u.cell.volume)
        for c in findall(>(0), v)
            s = Int64(b[c])
            s in seen && continue
            push!(seen, s)
            par = Int64(m[c])
            (par == 0 || par == s) && continue
            push!(recs, (Int64(t), par, s))
        end
    end
    return recs
end

pairs_of(log) = sort!([(r.parent, r.daughter) for r in log])

# the log against the oracle: same (parent, daughter) pairs, one record per division, and
# each record's MCS one less than the first save that shows its daughter (`saveat = 1`)
function dl_matches(sol)
    log = division_log(sol)
    ora = dl_oracle(sol)
    ok = length(log) == sol.stats.lifecycle.divisions == length(ora)
    ok &= pairs_of(log) == sort!([(p, d) for (_, p, d) in ora])
    first_t = Dict(d => t for (t, _, d) in ora)
    ok &= all(r -> get(first_t, r.daughter, -1) == r.mcs + 1, log)
    ok &= allunique(r.daughter for r in log)
    next = Array(sol.u[end].model[CorePotts.NEXT_BIRTH])[1]
    ok &= all(r -> 0 < r.parent < r.daughter < next, log)
    ok &= issorted(log; by = r -> (r.mcs, r.daughter))
    return ok
end
# the bytes of the log's host steps after 3 MCS of `alg` (MCS 0-2 divide): the bound of a
# round that fits, a drain into records with room, and a drain with nothing pending
function dl_log_bytes(alg)
    integ = init(dl_problem(), alg; save_start = false, save_everystep = false)
    for _ in 1:3
        step!(integ)
    end
    return dl_pipeline_bytes(integ.lcache.device)
end
function dl_pipeline_bytes(D)
    pending = D.logbound
    bound = @allocated CorePotts._lc_log_bound!(D.log, D, nothing)
    sizehint!(D.records, length(D.records) + D.logbound)
    drain = @allocated CorePotts._drain_log!(D, nothing)
    empty = @allocated CorePotts._drain_log!(D, nothing)
    return (; pending, drained = length(D.records), bound, drain, empty)
end
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "the division log matches the serial oracle (CPU)" setup = [
    DivisionLogSetup,
] tags = [:potts, :division_log] begin
    algs = (SequentialCPM(), CheckerboardCPM())
    @testset "the division log matches the serial oracle ($(nameof(typeof(alg))))" for
        alg in algs
        sol = solve(dl_problem(), alg; saveat = 1)
        @test Symbol(sol.retcode) === :Success
        @test sol.stats.lifecycle.divisions >= 5
        @test sol.stats.lifecycle.log_lost == 0
        @test dl_matches(sol)
        @test division_log(sol) == sol.divisions
        # a run saved only at the end has the same log (the end of the run drains it)
        last = solve(dl_problem(), alg; save_everystep = false)
        @test division_log(last) == division_log(sol)
        # the integrator reads the log at any MCS, through its read point
        integ = init(dl_problem(), alg)
        for _ in 1:20
            step!(integ)
        end
        part = division_log(integ)
        @test part == filter(r -> r.mcs < 20, division_log(sol))
        # reinit! clears the log, and the rerun records the same divisions again
        reinit!(integ)
        @test isempty(division_log(integ))
        @test division_log(solve!(integ)) == division_log(sol)
    end
end

@testitem "the log's host bound and drain allocate nothing (CPU)" setup = [
    DivisionLogSetup,
] tags = [:potts, :division_log] begin
    # The pipeline's own code is AllocCheck clean but for the append of a drain to the
    # host records (`lifecycle_pipeline_tests.jl`). At run time: the bound of a round that
    # fits, and a drain into records with room, allocate nothing; a drain with nothing
    # pending returns at once.
    algs = (SequentialCPM(), CheckerboardCPM())
    @testset "the log's host bound and drain allocate nothing ($(nameof(typeof(alg))))" for
        alg in algs
        dl_log_bytes(alg)
        b = dl_log_bytes(alg)
        @test b.pending > 0 && b.drained > 0
        @test (b.bound, b.drain, b.empty) == (0, 0, 0)
    end
end

@testitem "the division log survives a checkpoint (CPU)" setup = [
    DivisionLogSetup,
] tags = [:potts, :division_log, :checkpoint] begin
    @testset "the division log survives a checkpoint ($(nameof(typeof(alg))))" for alg in (
            SequentialCPM(), CheckerboardCPM(),
        )
        whole = solve(dl_problem(), alg; save_everystep = false)
        integ = init(dl_problem(), alg)
        for _ in 1:20
            step!(integ)
        end
        path = tempname()
        save_checkpoint(path, checkpoint(integ))
        ck = load_checkpoint(path)
        @test !isempty(ck.log)
        rest = solve!(init(dl_problem(), alg; checkpoint = ck, save_everystep = false))
        @test rest.stats.lifecycle.divisions == whole.stats.lifecycle.divisions
        @test division_log(rest) == division_log(whole)
        # the records after the checkpoint were drained in the continued run
        @test any(r -> r.mcs >= 20, division_log(rest))
    end
end

@testitem "a model without serials has no division log" setup = [
    DivisionLogSetup,
] tags = [:potts, :division_log] begin
    @testset "a model without serials has no division log" begin
        sol = solve(dl_problem(DLPlain(; name = :p)), SequentialCPM(); saveat = 5)
        @test sol.stats.lifecycle.divisions > 0
        @test sol.divisions === nothing
        err = try
            division_log(sol)
        catch e
            e
        end
        @test err isa ArgumentError && occursin("@observed", err.msg) &&
            occursin("birth", err.msg)
        integ = init(dl_problem(DLPlain(; name = :p)), SequentialCPM())
        step!(integ)
        @test_throws ArgumentError division_log(integ)
    end
end

@testitem "the division log on the device (PottsDevices)" setup = [
    DivisionLogSetup,
] tags = [:potts, :division_log, :device] begin
    @testset "the division log on the device (PottsDevices)" begin
        if isdefined(@__MODULE__, :PottsDevices) && PottsDevices.on_device()
            backend = PottsDevices.device_backend()
            alg = CheckerboardCPM()
            sol = solve(dl_problem(; T = Float32), alg; backend, saveat = 1)
            @test Symbol(sol.retcode) === :Success
            @test sol.stats.lifecycle.divisions >= 5
            @test sol.stats.lifecycle.log_lost == 0
            @test dl_matches(sol)
            last = solve(dl_problem(; T = Float32), alg; backend, save_everystep = false)
            @test division_log(last) == division_log(sol)
            # checkpoint and continuation on the device
            integ = init(dl_problem(; T = Float32), alg; backend)
            for _ in 1:20
                step!(integ)
            end
            ck = checkpoint(integ)
            rest = solve!(
                init(
                    dl_problem(; T = Float32), alg; backend, checkpoint = ck,
                    save_everystep = false
                )
            )
            @test division_log(rest) == division_log(last)
        else
            @test_skip "device (POTTS_GPU=metal|rocm)"
        end
    end
end
