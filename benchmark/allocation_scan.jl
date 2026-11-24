# Cost of the allocation scan (`CorePotts.AllocationScan`), measurement only.
#
# Usage (fresh process, from the worktree root):
#   julia -t 1 --project=lib/CorePotts/test benchmark/allocation_scan.jl cpu
#   julia -t 4 --project=lib/CorePotts/test benchmark/allocation_scan.jl cpu
#   julia      --project=lib/CorePotts/test benchmark/allocation_scan.jl rocm
#
# For n = 10², 10⁴ and 10⁶ slots (capacity n), two inputs:
#   random    10% of slots with an event wanting one daughter, 30% free, at random
#   quiet     no event; the last 10% of slots free (a quiet round)
#   host_us   host time per scan (count, spine, compact: three launches), the mean of R
#             scans enqueued back to back; on ROCm behind a spinner kernel, so the host
#             never waits
#   dev_us    ROCm only: device time per scan (HIP events around the same R scans)
#   wall_us   one scan, then one synchronize (median); wall_min_us its minimum
#   count_us  the count launch alone (`allocation_count!`, the stand-in for the producer's
#             pass over the slots): on ROCm device time (HIP events, as dev_us), on the
#             CPU wall time (median); the allocation is the rest
# Medians over SAMPLES repetitions after two warm-ups. The tile shape is the probe's.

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

function host_dev(f::F, b, spin) where {F}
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
        return (time_ns() - t0) / (1.0e3 * R), NaN
    end
end

function wall(f::F, b) where {F}
    sync(b)
    t0 = time_ns()
    f()
    sync(b)
    return (time_ns() - t0) / 1.0e3
end

function main()
    b = backend()
    sa, sk = KA.zeros(b, UInt32, 1), _spin!(b)
    spin() = sk(sa, Int32(8_000_000); ndrange = 1, workgroupsize = 1)
    println(
        "# allocation_scan backend=", BACKEND_NAME, " threads=", Threads.nthreads(),
        " julia=", VERSION, " KA=", pkgversion(KA)
    )
    @printf(
        "%-9s %-7s %6s %9s %9s %9s %9s %9s %11s %9s\n", "n", "input", "lanes", "per_lane",
        "tiles", "host_us", "dev_us", "wall_us", "wall_min_us", "count_us"
    )
    rng = Xoshiro(1)
    for n in (10^2, 10^4, 10^6), input in ("random", "quiet")
        a = AllocationScan(b, n)
        quiet = input == "quiet"
        e = todev(quiet ? zeros(Bool, n) : rand(rng, n) .< 0.1)
        d = todev(ones(Int32, n))
        fr = todev(quiet ? (1:n) .> n - cld(n, 10) : rand(rng, n) .< 0.3)
        allocation_rebuild!(a, fr)
        f() = allocation_scan!(a, e, d, fr)
        hd = [host_dev(f, b, spin) for _ in 1:(SAMPLES + 2)][3:end]
        ws = [wall(f, b) for _ in 1:(SAMPLES + 2)][3:end]
        c() = allocation_count!(a, e, d)
        cs = if ROCM
            median(last.([host_dev(c, b, spin) for _ in 1:(SAMPLES + 2)][3:end]))
        else
            median([wall(c, b) for _ in 1:(SAMPLES + 2)][3:end])
        end
        @printf(
            "%-9d %-7s %6d %9d %9d %9.2f %9.2f %9.2f %11.2f %9.2f\n", n, input, a.lanes,
            a.per_lane, cld(n, a.lanes * a.per_lane), median(first.(hd)),
            median(last.(hd)), median(ws), minimum(ws), cs
        )
    end
    return nothing
end

main()
