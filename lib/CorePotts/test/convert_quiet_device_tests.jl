# A conversion pass on a device does not wait for its first count or read it (D-233: 0
# syncs, 0 transfers, 0 B per MCS), so a round without candidates runs every launch on
# empty lists (`_run_convert!`). The CPU ends such a round after its first count
# (`convert_pipeline_tests.jl`). Oracle: the serial host reference
# (`shared/convert_reference.jl`) and a recount after every MCS; the reference changes
# nothing in a round without candidates. The fixtures write (`writes!`) and have clusters,
# or pieces and clusters. Negative controls: the window has no entity, the device runs as
# many launches in it as in a round with candidates, the pass converts before and after it,
# and the counters are live.

@testitem "convert pipeline: a round without candidates on the device" setup = [
    CP_convert_pipeline,
] tags = [:corepotts, :convert, :gpu, :device, :gpu_only] begin
    # the entities of `cv_entity`, except in MCS 3 to 5: none
    cvq_window(mcs) = 3 <= mcs <= 5
    function cvq_entity(st, p, ctx, key, mcs, c)
        cvq_window(mcs) && return (false, Int32(0), Int32(0))
        return cv_entity(st, p, ctx, key, mcs, c)
    end
    traffic(s) = (s.syncs, s.transfers, s.transfer_bytes)
    function quiet_window(prob, backend)
        integ = init(
            prob, CheckerboardCPM(); backend, save_start = false, save_end = false,
            save_everystep = false
        )
        ph = only(integ.f.phases.after_mcs)
        ctx, st, p, key = integ.ctx, integ.state, integ.p, integ.key
        same, recount, no_entity = true, true, true
        costs = NTuple{3, Int}[]
        launches = (; busy = Int[], quiet = Int[])
        before, after = 0, 0
        for _ in 1:9
            mcs = Int(integ.t)
            quiet = cvq_window(mcs)
            ref = deepcopy(host(st))
            entity(c) = cvq_entity(ref, p, ctx, key, mcs, c)[1]
            quiet && (no_entity &= !any(entity, 1:length(ref.cell.kind)))
            k = cv_reference_round!(ref, ph, p, ctx, key, mcs)
            mcs < 3 && (before += k.converted)
            mcs > 5 && (after += k.converted)
            c0, l0 = traffic(integ.stats), integ.stats.launches
            step!(integ)
            push!(costs, traffic(integ.stats) .- c0)
            push!(quiet ? launches.quiet : launches.busy, integ.stats.launches - l0)
            u = host(st)
            same &= visible(u) == visible(ref)
            recount &= recount_ok(u, ctx.lattice, ctx)
        end
        current_state(integ)
        return (; same, recount, no_entity, costs, launches, before, after, integ)
    end
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        lat = Lattice((36, 36))
        pass = cv_pass(CV_FRESH; entity = cvq_entity)
        for (seed, kw) in (
                (4, (; clusters = true)),
                (5, (; clusters = true, pieces = (:face, :full))),
            )
            prob = cv_problem(
                Xoshiro(seed), lat; n = 24, spare = 6, T = Float32, pass, kw...
            )
            res = quiet_window(prob, backend)
            @test res.same
            @test res.recount
            @test all(==((0, 0, 0)), res.costs)
            # controls: no entity in the window; the device did not end its rounds there;
            # the pass converts before and after it; the counters are live
            @test res.no_entity
            @test length(res.launches.quiet) == 3
            @test allequal(vcat(res.launches.busy, res.launches.quiet))
            @test res.before > 0 && res.after > 0
            @test res.integ.stats.transfers > 0
        end
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end
