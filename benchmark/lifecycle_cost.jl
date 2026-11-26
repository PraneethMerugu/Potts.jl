# The cost of one lifecycle MCS, quiet and with events (measurement only; no A/B).
#
#     julia --project=benchmark benchmark/lifecycle_cost.jl <cpu|rocm> [cases] [samples]
#
# `cases` is a comma list of `min64` (64², 10 cells, a hand-written CorePotts model whose
# trigger reads `p.ctl`: cells 1:n divide), `openvt` (OpenVTGrowingMonolayer, 100²) and
# `reference` (OpenVTReferenceMonolayer, 100², the gate's 6 × 6 colony). The script uses
# only entry points the planner's checkouts have too, so it runs unchanged on a base.
#
# Method. A paper model runs MCS after MCS (sweep, lifecycle) from its start; the state
# before the lifecycle of the first quiet round and of the first round with an event is
# kept as a snapshot (every array and mutable field reachable from the state, the
# lifecycle cache, the context and `p`). Every sample restores its snapshot, so every
# sample runs the same round. `min64` sets `p.ctl` instead.
#
#   quiet host   one quiet round's host time: ROCm, the enqueue time per round of 32 rounds
#                queued behind a spinner kernel (the host never waits); CPU, the wall time
#   quiet dev    ROCm: HIP events around one quiet round queued behind the spinner
#   quiet wall   32 quiet rounds, then one synchronize, per round
#   event host   the same for one event round (CPU: the wall time of one round)
#   event dev    ROCm: HIP events around the event round behind the spinner
#   event wall   one event round between two synchronizes
#   launches     `stats.launches` per round
#
#   mcs wall     16 whole MCS (sweep and lifecycle) from the quiet round, then one
#                synchronize, per MCS; `events` counts the lifecycle events among them
#   mcs host     the same, the host time until the 16th MCS is enqueued
#   sweep16      the same 16 MCS without the lifecycle (its share of the whole MCS)
#
# Medians over `samples` (default 31).

using Printf, Statistics
using Potts, PottsModels
using CorePotts
using CorePotts: Lattice, CPMFunction, PottsProblem, Lifecycle, EVENT_DIVIDE, EVENT_NONE,
    AlongMinorAxis, init_moments, with_capacity, initial_state, commit_volume!,
    commit_moments!, CheckerboardCPM, Closed, Moore
import KernelAbstractions as KA

const DEV = get(ARGS, 1, "cpu")
if DEV == "rocm"
    ENV["POTTS_GPU"] = "rocm"
    Base.find_package("AMDGPU") === nothing &&
        push!(LOAD_PATH, joinpath(@__DIR__, "..", "test"))
    include(joinpath(@__DIR__, "..", "test", "shared", "devices.jl"))
    # `PottsDevices` is defined by the include above: read it in the latest world
    const AMDGPU = @invokelatest PottsDevices.device_package()
end

# ---------------------------------------------------------------------------------------
# min64: closed 64² lattice, 10 square cells, volume and moments; cells 1:p.ctl[1] divide

function layout(dims, n)
    g = ceil(Int, sqrt(n))
    sp = fld(dims[1], g)
    a = floor(Int, 0.7 * sp)
    σ = zeros(Int32, dims)
    for c in 1:n
        i, j = divrem(c - 1, g)
        σ[(i * sp + 2):(i * sp + a + 1), (j * sp + 2):(j * sp + a + 1)] .= c
    end
    return σ, a^2
end
function mt_trigger(st, p, ctx, key, mcs, c)
    return c <= @inbounds(p.ctl[1]) ? EVENT_DIVIDE : EVENT_NONE
end
mt_ki(st, c) = c == 0 ? 1 : Int(@inbounds st.cell.kind[c]) + 1
function mt_dH(st, p, prop, ctx)
    J(a, b) = @inbounds p.J[mt_ki(st, a), mt_ki(st, b)]
    E(v, c) = p.λ * (v - p.V0)^2
    return CorePotts.contact_delta(st.ownership, ctx, prop, J) +
        CorePotts.volume_delta(st.cell.volume, prop, E)
end
function mt_commit!(st, p, prop, ctx)
    commit_volume!(st, p, prop, ctx)
    commit_moments!(st.cell, ctx, prop)
    return nothing
end
mt_temp(st, p, prop, ctx) = p.T

function min64(T)
    σ, vol = layout((64, 64), 10)
    lat = Lattice((64, 64); boundary = Closed())
    kinds = Int32[isodd(c) ? 1 : 2 for c in 1:10]
    st = with_capacity(initial_state(σ, kinds; cell = init_moments(σ, lat, 10)), 32)
    f = CPMFunction(
        mt_dH; commit! = mt_commit!, temperature = mt_temp,
        lifecycle = Lifecycle(mt_trigger; normal = AlongMinorAxis{T}())
    )
    J = T[0 16 16; 16 2 11; 16 11 14]
    p = (; J, λ = T(1), V0 = T(vol), T = T(10), ctl = Int32[0])
    return PottsProblem(f, st, lat, (0, 10^9), p; contact = Moore(1))
end

function openvt(T)
    return PottsProblem(
        OpenVTGrowingMonolayer(; name = :o, lattice = (100, 100)),
        openvt_monolayer_state(; lattice = (100, 100)), (0, 10^6); T, capacity = 64
    )
end

function reference(T)
    σ = zeros(Int32, 100, 100)
    foreach(
        ((k, (a, b)),) -> σ[29 + 7a .+ (1:7), 29 + 7b .+ (1:7)] .= k,
        enumerate(Iterators.product(0:5, 0:5))
    )
    return PottsProblem(
        OpenVTReferenceMonolayer(; name = :r, lattice = (100, 100)),
        [ownership => σ, kind => fill(:cell, 36)], (0, 10^6); T, capacity = 128
    )
end

# ---------------------------------------------------------------------------------------
# Snapshots: every array and every mutable field reachable from the given roots, through
# NamedTuples, Tuples, `Ref`s and CorePotts structs only (never into a device package's
# objects)

walkable(x) = x isa Union{NamedTuple, Tuple, Base.RefValue} || parentmodule(typeof(x)) in
    (CorePotts, Potts)

function gather!(s, x)
    if x isa AbstractArray
        ismutable(x) || return s                 # a static array: a value
        if isbitstype(eltype(x))
            x in s.seen || (push!(s.seen, x); push!(s.arrs, x))
        elseif x isa Array
            foreach(y -> gather!(s, y), x)
        end
        return s
    end
    walkable(x) || return s
    if ismutable(x)
        x in s.seen && return s
        push!(s.seen, x)
    end
    for i in 1:nfields(x)
        isdefined(x, i) || continue
        v = getfield(x, i)
        if ismutable(x) && isbits(v) && !isconst(typeof(x), i)
            push!(s.fields, (x, i))
        else
            gather!(s, v)
        end
    end
    return s
end

function snapshot(integ)
    s = (; arrs = Any[], fields = Tuple{Any, Int}[], seen = Base.IdSet{Any}())
    foreach(
        r -> gather!(s, r), (
            integ.state, integ.lcache, integ.ctx, integ.mscratch,
            integ.p,
        )
    )
    return (;
        s.arrs, copies = map(copy, s.arrs), s.fields,
        values = Any[getfield(x, i) for (x, i) in s.fields],
    )
end

function restore!(integ, snap)
    foreach(copyto!, snap.arrs, snap.copies)
    for ((x, i), v) in zip(snap.fields, snap.values)
        setfield!(x, i, v)
    end
    return nothing
end

# ---------------------------------------------------------------------------------------
# Timers

isrocm(b) = DEV == "rocm" && !(b isa KA.CPU)

function sync(b)
    isrocm(b) || return nothing
    s = AMDGPU.stream()
    while !AMDGPU.HIP.isdone(s)
        ccall(:jl_cpu_pause, Cvoid, ())
    end
    AMDGPU.synchronize(; blocking = true)
    return nothing
end

KA.@kernel function spin_kernel!(a, n)
    x = @inbounds a[1]           # bounds: `a` has one entry
    for _ in 1:n
        x = x * 0x0019660d + 0x3c6ef35f
    end
    @inbounds a[1] = x           # bounds: as above
end
const SPIN = Ref{Any}(nothing)
function spin!(b, n)
    SPIN[] === nothing && (SPIN[] = (KA.zeros(b, UInt32, 1), spin_kernel!(b)))
    a, k = SPIN[]
    k(a, UInt32(n); ndrange = 1, workgroupsize = 1)
    return nothing
end

# the host and device time of `f` (k calls) queued behind a spinner long enough to cover the
# host's enqueue time; per call
function behind_spinner(f::F, b, k, spin) where {F}
    sync(b)
    spin!(b, spin)
    e0 = AMDGPU.HIP.HIPEvent(AMDGPU.stream(); do_record = false, timing = true)
    e1 = AMDGPU.HIP.HIPEvent(AMDGPU.stream(); do_record = false, timing = true)
    AMDGPU.HIP.record(e0)
    t0 = time_ns()
    for _ in 1:k
        f()
    end
    h = (time_ns() - t0) / (1.0e3 * k)
    AMDGPU.HIP.record(e1)
    AMDGPU.HIP.synchronize(e1)
    return h, AMDGPU.HIP.elapsed(e0, e1) * 1.0e6 / k
end

function wall(f::F, b, k) where {F}
    sync(b)
    t0 = time_ns()
    for _ in 1:k
        f()
    end
    sync(b)
    return (time_ns() - t0) / (1.0e3 * k)
end

lifecycle!(integ) = CorePotts._step_lifecycle!(integ)

function events!(integ)
    CorePotts._fold_lifecycle!(integ; report = false)
    s = integ.stats.lifecycle
    return s.divisions + s.removals + s.transitions + s.deferred
end

# one round from `snap`: (host, dev, wall, launches) medians; `k` rounds per sample when
# the round is quiet (it changes no state)
function measure(integ, snap, b, ns, k)
    host, dev, wl, la = Float64[], Float64[], Float64[], Int[]
    spin = 2_000_000                           # about 5 ms on the device
    for i in 1:(ns + 2)
        restore!(integ, snap)
        sync(b)
        l0 = integ.stats.launches
        w = wall(() -> lifecycle!(integ), b, 1)
        l = integ.stats.launches - l0
        if k > 1
            restore!(integ, snap)
            w = wall(() -> lifecycle!(integ), b, k)
        end
        h, d = if isrocm(b)
            restore!(integ, snap)
            behind_spinner(() -> lifecycle!(integ), b, k, spin)
        else
            w, NaN
        end
        i > 2 || continue
        push!(host, h)
        push!(dev, d)
        push!(wl, w)
        push!(la, l)
    end
    restore!(integ, snap)
    sync(b)
    return median(host), median(dev), median(wl), Int(median(la))
end

# The host time of each launch of the pipeline in the quiet round on ROCm (enqueued 32
# times behind the spinner), with its arguments converted once (`after`) and as
# `NamedTuple`s that every launch converts (`before`, the arguments of the earlier form)
function stage_launches(D, a, sp, wp)
    w, h, s = D.walk, D.hooks, D.scan
    rec, own = CorePotts._lc_record, CorePotts._lc_owner
    ns, nw = CorePotts._alloc_tiles(s) * s.lanes, w.chunks * w.lanes
    V = Val(ndims(D.walk.buffers.lat))
    return (
        count = () -> s.count!(sp, CorePotts._lc_count, a, s.bound; ndrange = ns),
        spine = () -> s.spine!(sp, s.bound; ndrange = s.lanes),
        compact = () -> s.compact!(sp, CorePotts._lc_listed, a, s.bound; ndrange = ns),
        boxes = () -> w.boxes!(wp, w.bound, V; ndrange = nw),
        regions = () -> w.regions!(wp, w.bound, h, a; ndrange = w.lanes),
        pass1 = () -> w.pass1!(wp, rec, own, a; ndrange = nw),
        pass2 = () -> w.pass2!(wp, rec, own, a, h; ndrange = nw),
        fold = () -> w.fold!(wp, h, a; ndrange = nw),
        cells = () -> D.cells!(a, D.items; ndrange = D.items),
    )
end

function per_launch(integ, snap, b, ns)
    D = integ.lcache.device
    isdefined(CorePotts, :LifecyclePipeline) || return nothing
    D isa getfield(CorePotts, :LifecyclePipeline) || return nothing
    # stages launched alone need the state of a round with events before them
    round = (; integ.p, mcs = 3)
    sp, wp = D.scan.params, D.walk.params
    after = stage_launches(D, CorePotts._with_round(D.args, round), sp, wp)
    before = stage_launches(
        D, merge(getfield(D.args, :once), round), getfield(sp, :once), getfield(wp, :once)
    )
    t(f) = (
        restore!(integ, snap); sync(b); f(); sync(b);
        median([behind_spinner(f, b, 32, 2_000_000)[1] for _ in 1:ns])
    )
    return map((x, y) -> (t(x), t(y)), before, after)
end

# one whole MCS: the model's phases, the lifecycle last (left out when `lc` is false)
function one_mcs!(integ, lc)
    for e in integ.f.phases.mcs
        if e isa CorePotts.LifecyclePhase
            lc && lifecycle!(integ)
        else
            CorePotts._run_entry!(integ, e)
        end
    end
    integ.t += 1
    return nothing
end

# `k` whole MCS from the quiet snapshot (its round finished first): (host, wall, events)
# medians per MCS; without the lifecycle when `lc` is false
function measure_mcs(integ, snap, b, ns, k, lc)
    host, wl, ev = Float64[], Float64[], Int[]
    t0 = integ.t
    for i in 1:(ns + 2)
        restore!(integ, snap)
        integ.t = t0
        lifecycle!(integ)
        integ.t += 1
        n0 = events!(integ)
        sync(b)
        a = time_ns()
        for _ in 1:k
            one_mcs!(integ, lc)
        end
        h = time_ns() - a
        sync(b)
        w = time_ns() - a
        n1 = events!(integ)
        i > 2 || continue
        push!(host, h / (1.0e3 * k))
        push!(wl, w / (1.0e3 * k))
        push!(ev, n1 - n0)
    end
    restore!(integ, snap)
    integ.t = t0
    sync(b)
    return median(host), median(wl), maximum(ev)
end

# the snapshots before the first quiet and the first event round of a model run from its
# start
function find_rounds(integ, b; nmax = 4000)
    quiet = event = nothing
    n0 = events!(integ)
    for t in 1:nmax
        snap = nothing
        for e in integ.f.phases.mcs           # the model's MCS order, the lifecycle last
            if e isa CorePotts.LifecyclePhase
                sync(b)
                snap = snapshot(integ)
                lifecycle!(integ)
            else
                CorePotts._run_entry!(integ, e)
            end
        end
        sync(b)
        n1 = events!(integ)
        if n1 == n0
            quiet === nothing && t > 2 && (quiet = (snap, t))
        else
            event === nothing && (event = (snap, t, n1 - n0))
        end
        n0 = n1
        quiet !== nothing && event !== nothing && break
        integ.t += 1
    end
    return quiet, event
end

function run_case(name, b, ns)
    T = isrocm(b) ? Float32 : Float64
    prob = name == "min64" ? min64(T) : name == "openvt" ? openvt(T) : reference(T)
    integ = init(
        prob, CheckerboardCPM(); backend = b, save_start = false, save_everystep = false,
        save_end = false
    )
    pipe = nameof(typeof(integ.lcache.device))
    if name == "min64"
        lifecycle!(integ)
        sync(b)
        quiet = (snapshot(integ), 0)
        copyto!(integ.p.ctl, Int32[4])
        sync(b)
        event = (snapshot(integ), 0, 4)
        restore!(integ, quiet[1])
    else
        quiet, event = find_rounds(integ, b)
    end
    tag = isrocm(b) ? "rocm" : "cpu$(Threads.nthreads())"
    for (kind, r, k) in (("quiet", quiet, 32), ("event", event, 1))
        if r === nothing
            println("ROW $tag $name $kind none-found")
            continue
        end
        h, d, w, l = measure(integ, r[1], b, ns, k)
        extra = kind == "event" ? " events=$(r[3])" : ""
        @printf(
            "ROW %s %s %s mcs=%d host=%.2f dev=%.2f wall=%.2f launches=%d cache=%s%s\n",
            tag, name, kind, r[2], h, d, w, l, pipe, extra
        )
        flush(stdout)
    end
    if quiet !== nothing && isrocm(b)
        r = per_launch(integ, quiet[1], b, ns)
        restore!(integ, quiet[1])
        if r !== nothing
            for (k, (x, y)) in pairs(r)
                @printf("ROW %s %s launch %s before=%.2f after=%.2f\n", tag, name, k, x, y)
            end
            @printf(
                "ROW %s %s launch sum before=%.2f after=%.2f\n", tag, name,
                sum(first, r), sum(last, r)
            )
            flush(stdout)
        end
    end
    if quiet !== nothing
        for (row, lc) in (("mcs16", true), ("sweep16", false))
            h, w, e = measure_mcs(integ, quiet[1], b, ns, 16, lc)
            @printf("ROW %s %s %s host=%.2f wall=%.2f events=%d\n", tag, name, row, h, w, e)
            flush(stdout)
        end
    end
    return nothing
end

function main(args)
    b = DEV == "rocm" ? AMDGPU.ROCBackend() : KA.CPU()
    cases = split(get(args, 2, "min64,openvt,reference"), ',')
    ns = parse(Int, get(args, 3, "31"))
    println(
        "# lifecycle_cost $(join(args, ' ')) threads=$(Threads.nthreads()) ",
        "loadavg $(strip(read("/proc/loadavg", String)))"
    )
    for c in cases
        run_case(String(c), b, ns)
        GC.gc()
    end
    return nothing
end

main(ARGS)
