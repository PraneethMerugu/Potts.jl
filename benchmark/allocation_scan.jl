# Cost of the allocation scan (`CorePotts.AllocationScan`) per stage, measurement only.
#
# Usage (fresh process, from the worktree root):
#   julia -t 1 --project=lib/CorePotts/test benchmark/allocation_scan.jl cpu
#   julia -t 4 --project=lib/CorePotts/test benchmark/allocation_scan.jl cpu
#   julia      --project=lib/CorePotts/test benchmark/allocation_scan.jl rocm
#
# For capacities n = 10⁴ and 10⁶, the inputs:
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
function spine!(a)
    L, K, n, tiles = a.lanes, a.per_lane, a.capacity, length(a.free_counts)
    a.spine!(
        a.sums, a.totals, a.counts, a.free_counts, a.groupsize, tiles, K, a.steps, L,
        L * K, n, a.bound; ndrange = L, workgroupsize = L
    )
    return nothing
end
function compact!(a, e, d, fr)
    L, K, n, tiles = a.lanes, a.per_lane, a.capacity, length(a.free_counts)
    out = (; list = a.list, first = a.first, free = a.free, totals = a.totals)
    inp = (; events = e, daughters = d, free = fr)
    a.compact!(
        out, inp, a.sums, a.groupsize, n, tiles, K, a.steps, L, a.bound;
        ndrange = tiles * L, workgroupsize = L
    )
    return nothing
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
        "%-8s %-7s %5s %8s %6s %7s %8s %8s %8s %10s %9s %8s %8s\n", "n", "input", "lanes",
        "per_lane", "tiles", "visited", "listed", "count_us", "spine_us", "compact_us",
        "total_us", "host_us", "taken"
    )
    rng = Xoshiro(1)
    for n in (10^4, 10^6), (name, pe, nd, pf) in INPUTS
        a = AllocationScan(b, n)
        # Vector{Bool}, not the BitVector that a broadcast returns
        e = todev(collect(rand(rng, n) .< pe))
        d = todev(fill(Int32(nd), n))
        fr = todev(collect(rand(rng, n) .< pf))
        allocation_rebuild!(a, fr)
        scan() = allocation_scan!(a, e, d, fr)
        host, total = measure(scan, b, spin)
        _, tc = measure(() -> allocation_count!(a, e, d), b, spin)
        _, spine = measure(() -> spine!(a), b, spin)
        _, comp = measure(() -> compact!(a, e, d, fr), b, spin)
        scan()
        sync(b)
        totals = Array(a.totals)
        visited = count(!iszero, Array(a.sums)[4, :])
        @printf(
            "%-8d %-7s %5d %8d %6d %7d %8d %8.2f %8.2f %10.2f %9.2f %8s %8d\n", n, name,
            a.lanes, a.per_lane, length(a.free_counts), visited, totals[4], tc, spine,
            comp, total, ROCM ? @sprintf("%.2f", host) : "-", totals[5]
        )
    end
    return nothing
end

main()
