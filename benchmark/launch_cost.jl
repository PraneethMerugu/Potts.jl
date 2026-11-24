# Launch cost of small KernelAbstractions kernels (measurement only).
#
# Usage (fresh process, from the worktree root):
#   julia -t 1 --project=lib/CorePotts/test benchmark/launch_cost.jl cpu
#   julia -t 4 --project=lib/CorePotts/test benchmark/launch_cost.jl cpu
#   julia      --project=lib/CorePotts/test benchmark/launch_cost.jl rocm
#
# Every kernel has an empty body, so the numbers are the launch cost alone. Argument forms:
#   sepN       N separate device arrays (Int32, 1024 elements)
#   ntN        one NamedTuple of N arrays (the shape of the lifecycle's `dv`)
#   lifecycle  the argument list of today's planner launch (`_plan_kernel!`): 21 arguments,
#              among them NamedTuples of 25, 12, 3 and 2 arrays (51 arrays in all)
#   packedN    ntN converted once to its device form (`KernelAbstractions.argconvert`) and
#              reused; packed-lifecycle converts each lifecycle argument once
# Kernel objects:
#   reuse      the kernel instance `k = kern(backend)` made once (the default below)
#   new        `kern(backend)(args...)` per launch
#   static     an instance with a static workgroup size, `kern(backend, 64)`
#   compiled   ROCm only: the compiled HIP kernel and the KA context made once, launched
#              directly (`AMDGPU.@roc launch = false` once); the floor under KA's wrapper
#
# Numbers per form (ndrange 64, workgroup 64: one workgroup, a small stage):
#   host_us    host time per launch, the mean of R launches enqueued back to back. On ROCm
#              the device is kept busy by a spinner kernel, so the host never waits for it.
#              On the CPU a launch runs to completion, so this is its wall time.
#   dev_us     ROCm only: device time per launch, HIP events around the same R launches
#   wallN_us   N launches back to back, then one synchronize: the wall time from the first
#              enqueue to the end of the synchronize (N = 1, 4, 8, 12)
# Every number is the median over `SAMPLES` repetitions after two warm-up repetitions.
# `sync0_us` is a synchronize with nothing enqueued.

using Printf, Statistics
using KernelAbstractions
const KA = KernelAbstractions

const BACKEND_NAME = get(ARGS, 1, "cpu")
const ROCM = BACKEND_NAME == "rocm"
if ROCM
    using AMDGPU
end
const SAMPLES = 31
const R = 64                       # launches per host/device sample
const NDRANGE = 64
const WG = 64

backend() = ROCM ? AMDGPU.ROCBackend() : KA.CPU()

# ---------------------------------------------------------------------------------------
# Kernels: empty bodies with 1, 8, 16, 21 and 32 arguments

for n in (1, 8, 16, 21, 32)
    args = [Symbol(:a, i) for i in 1:n]
    name = Symbol(:_empty, n, :!)
    @eval KA.@kernel function $name($(args...))
    end
end

# one item that spins (a dependent integer chain): keeps the device busy
KA.@kernel function _spin!(a, n)
    x = @inbounds a[1]
    for _ in 1:n
        x = x * 0x0019660d + 0x3c6ef35f
    end
    @inbounds a[1] = x
end

const SPIN = Ref{Any}(nothing)
function spin!(b)
    if SPIN[] === nothing
        SPIN[] = (KA.zeros(b, UInt32, 1), _spin!(b))
    end
    a, k = SPIN[]
    k(a, Int32(8_000_000); ndrange = 1, workgroupsize = 1)
    return nothing
end

sync(b) = KA.synchronize(b)

# ---------------------------------------------------------------------------------------
# Argument sets

arrays(b, n) = Tuple(KA.zeros(b, Int32, 1024) for _ in 1:n)
ntof(t) = NamedTuple{Tuple(Symbol(:x, i) for i in 1:length(t))}(t)

function lifecycle_args(b)
    z(T, d...) = KA.zeros(b, T, d...)
    dv = ntof(
        (
            z(Int32, 2), z(Int32, 1024), z(Int32, 1024), z(Int32, 1024), z(Int32, 1024),
            z(Int32, 1024), z(Int32, 1024), z(Int32, 1024), z(Int32, 1024),
            z(Int64, 2, 1024), z(Int64, 3, 1024), z(Int32, 1024), z(Int32, 1024),
            z(Bool, 1024), z(Int32, 8), z(Int64, 3), z(Int64, 4), z(Int32, 1),
            z(Int32, 256, 3), z(Int32, 3), z(Int64, 1024), z(UInt32, 1024),
            z(Int32, 1024), z(Int32, 1024), z(Int32, 1024),
        )
    )
    cell = ntof(Tuple(z(Int32, 1024) for _ in 1:12))
    st = (; ownership = z(Int32, 64, 64), cell)
    p = (; J = z(Float32, 3, 3), V0 = 25.0f0, λ = 1.0f0, ctl = z(Int32, 2))
    ctx = (; a = z(Int32, 1024), b = z(Int32, 1024), c = z(Int32, 1024))
    surf = (; s = z(Int32, 1024), t = z(Int32, 1024))
    return (
        true, 256, z(Int32, 1024), z(Int32, 1024), z(Bool, 1024), z(Float32, 2, 1024),
        z(Float32, 1024), dv, Int32(1), 1, z(Float32, 2), z(Float32, 2), Val(true), st,
        p, ctx, UInt64(7), 3, Val(false), surf, z(Int32, 1024),
    )
end

# ---------------------------------------------------------------------------------------
# Timing

# host µs per launch (and device µs on ROCm) for R launches of `f`
function host_dev(f::F, b) where {F}
    sync(b)
    if ROCM
        spin!(b)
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
        d = AMDGPU.HIP.elapsed(e0, e1) * 1.0e6 / R
        return h, d
    else
        t0 = time_ns()
        for _ in 1:R
            f()
        end
        sync(b)
        h = (time_ns() - t0) / (1.0e3 * R)
        return h, NaN
    end
end

# wall µs for N launches then one synchronize
function wall(f::F, b, N) where {F}
    sync(b)
    t0 = time_ns()
    for _ in 1:N
        f()
    end
    sync(b)
    return (time_ns() - t0) / 1.0e3
end

function measure(f::F, b) where {F}
    hd = [host_dev(f, b) for _ in 1:(SAMPLES + 2)][3:end]
    ws = map((1, 4, 8, 12)) do N
        median([wall(f, b, N) for _ in 1:(SAMPLES + 2)][3:end])
    end
    return (; host = median(first.(hd)), dev = median(last.(hd)), wall = ws)
end

function sync0(b)
    ts = Float64[]
    for i in 1:(SAMPLES + 2)
        sync(b)
        t0 = time_ns()
        sync(b)
        i > 2 && push!(ts, (time_ns() - t0) / 1.0e3)
    end
    return median(ts)
end

# ---------------------------------------------------------------------------------------
# Forms

function forms(b)
    out = Pair{String, Any}[]
    k1 = _empty1!(b)
    k8 = _empty8!(b)
    k16 = _empty16!(b)
    k21 = _empty21!(b)
    k32 = _empty32!(b)
    a1, a8, a16, a32 = arrays(b, 1), arrays(b, 8), arrays(b, 16), arrays(b, 32)
    kw = (; ndrange = NDRANGE, workgroupsize = WG)
    push!(out, "sep1" => () -> k1(a1...; kw...))
    push!(out, "sep8" => () -> k8(a8...; kw...))
    push!(out, "sep16" => () -> k16(a16...; kw...))
    push!(out, "sep32" => () -> k32(a32...; kw...))
    n8, n16, n32 = ntof(a8), ntof(a16), ntof(a32)
    push!(out, "nt8" => () -> k1(n8; kw...))
    push!(out, "nt16" => () -> k1(n16; kw...))
    push!(out, "nt32" => () -> k1(n32; kw...))
    la = lifecycle_args(b)
    push!(out, "lifecycle" => () -> k21(la...; kw...))
    p8, p16, p32 = KA.argconvert(k1, n8), KA.argconvert(k1, n16), KA.argconvert(k1, n32)
    push!(out, "packed8" => () -> k1(p8; kw...))
    push!(out, "packed16" => () -> k1(p16; kw...))
    push!(out, "packed32" => () -> k1(p32; kw...))
    pla = map(x -> KA.argconvert(k21, x), la)
    push!(out, "packed-lifecycle" => () -> k21(pla...; kw...))
    plone = KA.argconvert(k1, la)
    push!(out, "packed-lifecycle-1arg" => () -> k1(plone; kw...))
    # kernel objects
    push!(out, "sep16 new" => () -> _empty16!(b)(a16...; kw...))
    push!(out, "lifecycle new" => () -> _empty21!(b)(la...; kw...))
    s16 = _empty16!(b, WG)
    push!(out, "sep16 static" => () -> s16(a16...; ndrange = NDRANGE))
    s1 = _empty1!(b, WG)
    push!(out, "packed32 static" => () -> s1(p32; ndrange = NDRANGE))
    # 64 workgroups (CPU: one task per thread)
    push!(out, "sep1 64 groups" => () -> k1(a1...; ndrange = 64 * WG, workgroupsize = WG))
    push!(out, "packed32 64 groups" => () -> k1(p32; ndrange = 64 * WG, workgroupsize = WG))
    if ROCM
        for (name, k, args) in (
                ("sep16 compiled", k16, a16), ("packed32 compiled", k1, (p32,)),
                ("lifecycle compiled", k21, la), ("packed-lifecycle compiled", k21, pla),
            )
            push!(out, name => Base.invokelatest(compiled, k, args))
        end
    end
    return out
end

# the compiled HIP kernel and its KA context, made once (ROCm only; defined after AMDGPU
# loads, since `@roc` must expand)
if ROCM
    @eval function compiled(k, args)
        ndr, wgs, isp, _ = KA.launch_config(k, NDRANGE, WG)
        ctx = KA.mkcontext(k, ndr, isp)
        hk = AMDGPU.@roc launch = false k.f(ctx, args...)
        return () -> hk(ctx, args...; groupsize = WG, gridsize = 1)
    end
end

function main()
    b = backend()
    println(
        "# launch_cost backend=", BACKEND_NAME, " threads=", Threads.nthreads(),
        " julia=", VERSION, " KA=", pkgversion(KA),
        ROCM ? string(" AMDGPU=", pkgversion(AMDGPU)) : ""
    )
    println("# ndrange=", NDRANGE, " workgroup=", WG, " R=", R, " samples=", SAMPLES)
    @printf("sync0_us %.2f\n", sync0(b))
    @printf(
        "%-28s %9s %9s %9s %9s %9s %9s\n", "form", "host_us", "dev_us", "wall1_us",
        "wall4_us", "wall8_us", "wall12_us"
    )
    for (name, f) in forms(b)
        m = measure(f, b)
        @printf(
            "%-28s %9.2f %9.2f %9.2f %9.2f %9.2f %9.2f\n", name, m.host, m.dev,
            m.wall...
        )
    end
    return nothing
end

main()
