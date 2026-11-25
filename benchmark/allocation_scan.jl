# Cost of the allocation scan (`CorePotts.AllocationScan`) per stage, measurement only.
#
# Usage (fresh process, from the worktree root):
#   julia -t 1 --project=lib/CorePotts/test benchmark/allocation_scan.jl cpu
#   julia -t 4 --project=lib/CorePotts/test benchmark/allocation_scan.jl cpu
#   julia      --project=lib/CorePotts/test benchmark/allocation_scan.jl rocm
#
# For capacities n = 10², 10⁴ and 10⁶, the inputs (10² is about the slots of the 64²
# lattice with 10 cells, where the host-enqueue budget of `launch-cost.md` §3 is set):
#   quiet, 0.1%, 1%, 10%   events at random with that density, each wanting one daughter;
#                          30% of the slots free at random
#   scarce                 10% events wanting two daughters each, 1% of the slots free:
#                          the free slots run out and the overflow rule fires
# Columns:
#   tiles, visited   the tiles, and those that compaction visits
#   count_us         the producer's count launch (`allocation_count!`)
#   spine_us         the spine launch alone
#   compact_us       the compaction launch alone
#   total_us         a whole round (`allocation_scan!`: count, spine, compaction)
#   host_us          ROCm only: host time per round, the mean of R rounds enqueued back to
#                    back behind a spinner kernel (the host never waits)
#   upkeep_us        the free-slot upkeep of a round: one launch over the taken slots that
#                    clears their free bits and counts and sets them back (atomics; the
#                    state is unchanged), launch cost included; 0 when nothing is taken
# Each stage reads only what the stages before it wrote, so each is timed alone by R
# launches back to back: on ROCm device time (HIP events around the R launches), on the
# CPU wall time of the R launches and one synchronize, divided by R. Medians over SAMPLES
# repetitions after two warm-ups. Every launch reuses the same inputs, so the data are
# cache-warm: at 10⁶ the inputs (about 6 MB) fit the last-level cache. The tile shape is
# the probe's.

using Printf, Statistics, Random
using CorePotts
using CorePotts: AllocationScan, allocation_scan!, allocation_count!, allocation_rebuild!
const KA = CorePotts.KernelAbstractions
using .KA: @index

const BACKEND_NAME = get(ARGS, 1, "cpu")
const ROCM = BACKEND_NAME == "rocm"
if ROCM
    using AMDGPU
end
const SAMPLES = 21
const R = 32

backend() = ROCM ? AMDGPU.ROCBackend() : KA.CPU()
todev(x) = ROCM ? AMDGPU.ROCArray(x) : x
sync(b) = KA.synchronize(b)

KA.@kernel function _spin!(a, n)
    x = @inbounds a[1]
    for _ in 1:n
        x = x * 0x0019660d + 0x3c6ef35f
    end
    @inbounds a[1] = x
end

# The stage launches of the scan, as `allocation_allocate!` makes them
spine!(a) = CorePotts._alloc_spine_launch!(a)
compact!(a) = CorePotts._alloc_compact_launch!(a)

# the free-slot upkeep of the placement and removal stages: fill the taken slots, then
# free them again
KA.@kernel function _upkeep!(slots, free, taken)
    k = @index(Global, Linear)
    if k <= taken
        s = @inbounds free[k]
        CorePotts._alloc_slot_filled!(slots, s)
        CorePotts._alloc_slot_freed!(slots, s)
    end
end

"""Time per call of `f` (µs): host and device time on ROCm, wall time on the CPU."""
function timed(f::F, b, spin) where {F}
    sync(b)
    if ROCM
        spin()
        e0 = AMDGPU.HIP.HIPEvent(AMDGPU.stream(); do_record = false, timing = true)
        e1 = AMDGPU.HIP.HIPEvent(AMDGPU.stream(); do_record = false, timing = true)
        AMDGPU.HIP.record(e0)
        t0 = time_ns()
        for _ in 1:R
            f()
        end
        h = (time_ns() - t0) / (1.0e3 * R)
        AMDGPU.HIP.record(e1)
        AMDGPU.HIP.synchronize(e1)
        return h, AMDGPU.HIP.elapsed(e0, e1) * 1.0e6 / R
    else
        t0 = time_ns()
        for _ in 1:R
            f()
        end
        sync(b)
        t = (time_ns() - t0) / (1.0e3 * R)
        return t, t
    end
end

"""Medians of host and device time per call of `f` over SAMPLES repetitions."""
function measure(f::F, b, spin) where {F}
    s = [timed(f, b, spin) for _ in 1:(SAMPLES + 2)][3:end]
    return median(first.(s)), median(last.(s))
end

const INPUTS = (
    ("quiet", 0.0, 1, 0.3), ("0.1%", 0.001, 1, 0.3), ("1%", 0.01, 1, 0.3),
    ("10%", 0.1, 1, 0.3), ("scarce", 0.1, 2, 0.01),
)

function main()
    b = backend()
    sa, sk = KA.zeros(b, UInt32, 1), _spin!(b)
    spin() = sk(sa, Int32(8_000_000); ndrange = 1, workgroupsize = 1)
    println(
        "# allocation_scan backend=", BACKEND_NAME, " threads=", Threads.nthreads(),
        " julia=", VERSION, " KA=", pkgversion(KA)
    )
    @printf(
        "%-8s %-7s %5s %8s %6s %7s %8s %8s %8s %10s %9s %8s %9s %8s\n", "n", "input",
        "lanes", "per_lane", "tiles", "visited", "listed", "count_us", "spine_us",
        "compact_us", "total_us", "host_us", "upkeep_us", "taken"
    )
    rng = Xoshiro(1)
    upkeep = _upkeep!(b)
    for n in (10^2, 10^4, 10^6), (name, pe, nd, pf) in INPUTS
        a = AllocationScan(b, n)
        # Vector{Bool}, not the BitVector that a broadcast returns; events on occupied
        # slots only
        free = rand(rng, n) .< pf
        e = todev(collect(.!free .& (rand(rng, n) .< pe)))
        d = todev(fill(Int32(nd), n))
        allocation_rebuild!(a, todev(collect(free)))
        scan() = allocation_scan!(a, e, d)
        host, total = measure(scan, b, spin)
        _, tc = measure(() -> allocation_count!(a, e, d), b, spin)
        _, spine = measure(() -> spine!(a), b, spin)
        _, comp = measure(() -> compact!(a), b, spin)
        scan()
        sync(b)
        totals = Array(a.totals)
        taken = Int(totals[5])
        fs = CorePotts._alloc_free_slots(a)
        _, up = taken == 0 ? (0.0, 0.0) :
            measure(() -> upkeep(fs, a.free, taken; ndrange = taken), b, spin)
        visited = count(!iszero, Array(a.sums)[5, :])
        @printf(
            "%-8d %-7s %5d %8d %6d %7d %8d %8.2f %8.2f %10.2f %9.2f %8s %9.2f %8d\n", n,
            name, a.lanes, a.per_lane, length(a.free_counts), visited, totals[4], tc,
            spine, comp, total, ROCM ? @sprintf("%.2f", host) : "-", up, taken
        )
    end
    return nothing
end

main()
