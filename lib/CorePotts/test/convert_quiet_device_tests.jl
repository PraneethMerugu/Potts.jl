# A conversion pass on a device does not wait for its first count or read it (D-233: 0
# syncs, 0 transfers, 0 B per MCS), so a round without candidates runs every launch on
# empty lists (`_run_convert!`). The CPU ends such a round after its first count
# (`convert_pipeline_tests.jl`). Oracle: the serial host reference
# (`shared/convert_reference.jl`) after every MCS, which changes nothing in a round without
# candidates. The fixtures write (`writes!`) and have clusters, or pieces and clusters.
# Negative controls: the window has no entity, the device runs as many launches in it as in
# a round with candidates, the pass converts after the window, and the counters are live.

@testitem "convert pipeline: a round without candidates on the device" setup = [
    CP_convert_pipeline,
] tags = [:corepotts, :convert, :gpu, :device, :gpu_only] begin
    traffic(s) = (s.syncs, s.transfers, s.transfer_bytes)
    # MCS 1-3 and 7-9 with entities, MCS 4-6 without (every cell of kind 1 has kind 3)
    function quiet_window(prob, backend)
        integ = init(
            prob, CheckerboardCPM(); backend, save_start = false, save_end = false,
            save_everystep = false
        )
        ph = only(integ.f.phases.after_mcs)
        ctx, st, lat = integ.ctx, integ.state, integ.ctx.lattice
        same, recount, no_entity = true, true, true
        costs = NTuple{3, Int}[]
        launches = (; busy = Int[], quiet = Int[])
        before, after = 0, 0
        kind = copy(st.cell.kind)
        for mcs in 1:9
            quiet = 4 <= mcs <= 6
            if mcs == 4
                copyto!(kind, st.cell.kind)
                st.cell.kind .= ifelse.(st.cell.kind .== Int32(1), Int32(3), st.cell.kind)
            elseif mcs == 7
                copyto!(st.cell.kind, kind)
            end
            ref = deepcopy(host(st))
            quiet && (no_entity &= !any(==(Int32(1)), ref.cell.kind))
            k = cv_reference_round!(ref, ph, integ.p, ctx, integ.key, Int(integ.t))
            mcs < 4 && (before += k.converted)
            mcs > 6 && (after += k.converted)
            c0, l0 = traffic(integ.stats), integ.stats.launches
            step!(integ)
            push!(costs, traffic(integ.stats) .- c0)
            push!(quiet ? launches.quiet : launches.busy, integ.stats.launches - l0)
            u = host(st)
            same &= visible(u) == visible(ref)
            # the contact counts follow the kinds: recounted outside the window
            quiet || (recount &= recount_ok(u, lat, ctx))
        end
        current_state(integ)
        return (; same, recount, no_entity, costs, launches, before, after, integ)
    end
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        lat = Lattice((36, 36))
        for (seed, kw) in (
                (4, (; clusters = true)),
                (5, (; clusters = true, pieces = (:face, :full))),
            )
            prob = cv_problem(Xoshiro(seed), lat; n = 24, spare = 6, T = Float32, kw...)
            res = quiet_window(prob, backend)
            @test res.same
            @test res.recount
            @test all(==((0, 0, 0)), res.costs)
            # controls: no candidate in the window; the device did not end its rounds
            # there; the pass converts before and after it; the counters are live
            @test res.no_entity
            @test allequal(vcat(res.launches.busy, res.launches.quiet))
            @test res.before > 0 && res.after > 0
            @test res.integ.stats.transfers > 0
        end
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end
