# The drains of the division log during a run of the logged gate cases (D-373 ruling 8): a
# drain before an event round happens when the log's bound (the events since the last read
# point) would pass its length, `2 × capacity` rows. Not a timing; prints one line per case.
#
#     julia --project=benchmark benchmark/division_log_drains.jl [rocm] [mcs=100]
#
# Columns: the case and algorithm, the MCS run, the drains between read points, the records
# drained, the divisions, the events and the log's rows.
include(joinpath(@__DIR__, "gate.jl"))
using PottsDynamics: CorePotts

function count_drains(make, alg, backend, nmcs)
    kw = backend === nothing ? (;) : (; backend)
    integ = init(
        make(), alg; save_start = false, save_everystep = false, save_end = false, kw...
    )
    D = integ.lcache.device
    drains, events = 0, 0
    for _ in 1:nmcs
        lb = D.logbound
        step!(integ)
        # the event count of the round's probe; a quiet round leaves the bound as it was
        E = Int(D.flagh[1])
        events += E
        D.logbound == lb + E || (drains += 1)
    end
    records = length(division_log(integ))
    return (;
        drains, records, integ.stats.lifecycle.divisions, events,
        rows = size(D.log.rows, 2),
    )
end

function drains_main(args)
    nmcs = 100
    for a in args
        startswith(a, "mcs=") && (nmcs = parse(Int, a[5:end]))
    end
    algs = Any[("sequential", SequentialCPM(), nothing, Float64)]
    if !isempty(DEVICE)
        load_device!(DEVICE)
        push!(algs, (DEVICE, CheckerboardCPM(), device_backend(), Float32))
    end
    for (name, make) in cases(Float64), (aname, alg, backend, T) in algs
        name in ("divisions_logged_100", "events_logged_100") || continue
        mk = only(c for (n, c) in cases(T) if n == name)
        r = count_drains(mk, alg, backend, nmcs)
        @printf(
            "%-22s %-10s mcs %4d  drains %4d  records %6d  divisions %6d  events %7d  \
            rows %5d\n",
            name, aname, nmcs, r.drains, r.records, r.divisions, r.events, r.rows
        )
    end
    return 0
end

abspath(PROGRAM_FILE) == (@__FILE__) && exit(drains_main(ARGS))
