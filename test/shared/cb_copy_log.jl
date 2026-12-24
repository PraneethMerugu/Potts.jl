# The exact-ΔH check of CheckerboardCPM's committed copies, on the host (D-403).
#
# Under CheckerboardCPM the copy step, and with it the `track` callable, runs in a kernel,
# which takes plain data: a tracker cannot hold the problem and recompute the total energy
# there. `CopyLog` is plain data (arrays, converted for the kernel by its Adapt rule): it
# records each committed copy (target, source, direction, old and new owner) and the ΔH
# the kernel committed, in commit order. `cb_replay` steps the run one MCS at a time and
# replays that MCS's copies on the host from the state the MCS started from: at each copy,
# the brute-force change of the total energy against the logged ΔH. The replay must land on
# the kernel's own state: each copy's old owner is the replayed owner of its target, and the
# replayed ownership after the MCS is the integrator's.
#
# `cb_replay` refuses to run on more than one Julia thread: on one thread KernelAbstractions
# runs every workgroup of a phase's launch in order on the calling task, and each
# workgroup's items one after another, so the log's order is the commit order whatever
# workgroup size it chooses (D-403). If lanes did interleave, or a counter increment were
# lost, the faithfulness checks (old owners, final ownership) would fail.

const CL_CP = PottsDynamics.CorePotts

struct CopyLog{M, V, C}
    rec::M      # 5 × capacity: target, source, dir, old, new
    dh::V       # the committed ΔH
    n::C        # [the copies logged]
end
CopyLog(capacity) = CopyLog(zeros(Int, 5, capacity), zeros(capacity), zeros(Int, 1))
function CL_CP.Adapt.adapt_structure(to, l::CopyLog)
    return CopyLog(
        CL_CP.Adapt.adapt(to, l.rec), CL_CP.Adapt.adapt(to, l.dh),
        CL_CP.Adapt.adapt(to, l.n)
    )
end
function (l::CopyLog)(st, p, prop, ctx, dH)
    k = l.n[1] + 1
    l.n[1] = k
    if k <= length(l.dh)
        l.dh[k] = dH
        l.rec[1, k] = prop.target
        l.rec[2, k] = prop.source
        l.rec[3, k] = prop.dir
        l.rec[4, k] = prop.old
        l.rec[5, k] = prop.new
    end
    return dH
end
CL_CP.track_eltype(::CopyLog) = Float64

# `prob` carries `log` as its `track`; `mcs` MCS, each replayed. `after(prob, u, prop)`:
# the state after the copy (`commit!` on a copy of `u`).
function cb_replay(prob, log::CopyLog, mcs::Integer, after)
    integ = init(prob, CL_CP.CheckerboardCPM(); save_everystep = false)
    Threads.nthreads() == 1 ||
        error("CopyLog: the replay needs one Julia thread, got $(Threads.nthreads())")
    lat = prob.lattice
    worst, ncopies, faithful = 0.0, 0, true
    for _ in 1:mcs
        s = deepcopy(integ.state)
        log.n[1] = 0
        step!(integ, 1, true)
        n = log.n[1]
        n <= length(log.dh) || error("CopyLog: $n copies, room for $(length(log.dh))")
        for k in 1:n
            t, src, dir, old, new = view(log.rec, :, k)
            faithful &= s.ownership[t] == old
            prop = CL_CP.Proposal(
                t, src, CL_CP.coordinates(lat, t), dir, Int32(old), Int32(new)
            )
            a = after(prob, s, prop)
            dtot = total_energy(prob, a) - total_energy(prob, s) +
                PottsDynamics._killing_credit(prob, s, prop, a)
            worst = max(worst, abs(log.dh[k] - dtot))
            s = a
        end
        ncopies += n
        faithful &= s.ownership == Array(integ.state.ownership)
    end
    sol = solve!(integ)
    return (; worst, ncopies, faithful, sol, retcode = sol.retcode)
end
