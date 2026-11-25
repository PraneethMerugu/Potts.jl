# The contact counts of third cells in the site walk's pass 1, three ways (measurement
# only; nothing here is in CorePotts).
#
# Usage (fresh process, from the worktree root, pinned to quiet cores):
#   julia -t 1 --project=lib/CorePotts/test benchmark/site_walk_contacts.jl cpu
#   julia -t 4 --project=lib/CorePotts/test benchmark/site_walk_contacts.jl cpu
#   julia      --project=lib/CorePotts/test benchmark/site_walk_contacts.jl rocm
#
# At a touched site, the change of each pair `(y, x)` whose `y` is untouched goes to the
# count of `y`'s owner `q` (a third cell). The variants:
#   atomic   an atomic add to `count[q]` per change (CorePotts today; re-implemented here
#            so that all three share the same code around the sink)
#   table    a per-workgroup table in workgroup memory, keyed by (q, count), with open
#            addressing; a full table sends the change to the atomic add; after the walk
#            each workgroup adds its table's nonzero entries to the counts (atomic). Its
#            entries: the workgroup memory the backend reports per workgroup, over 8 bytes
#            (an Int32 key and an Int32 value): ROCm `sharedMemPerBlock`; on the CPU (a
#            workgroup is one thread) the L1 data cache of core 12 from sysfs. The walk's
#            grid is the occupancy of this kernel (the table lowers it on a GPU).
#   records  each lane writes `(key, δ)` records (UInt64: key high, δ low) to its own range
#            of a buffer, bounded by its items × the relation's offsets × the counts; then
#            a scan of the lanes' record counts, a compaction, the host reads
#            the total, a sort of the records, and a segmented sum per key that adds each
#            key's sum to its count (one writer per key, no atomic).
# Every variant runs the `trk` trackers of `site_walk.jl` (a surface and a count by kind on
# one Moore(1) relation, and a Float32 site sum). Columns: pass1_us (on ROCm from HIP
# events), reduce_us (records only: scan to segmented sum, wall time with a wait, so on
# ROCm it includes the host's read of the total), records, groups, table entries, and
# `same` (the counts after a whole round equal the atomic variant's).

include("site_walk.jl")
const AK = Base.require(
    Base.PkgId(Base.UUID("6a4ca0a5-0e36-4168-a932-d9be78d558f1"), "AcceleratedKernels")
)
const CP = CorePotts
const Atomix = CP.Atomix
using .KA: @index, @localmem, @synchronize
using .KA.Extras: @unroll

# ---------------------------------------------------------------------------------------
# The pass-1 walk with a sink for the third cells' changes (copies of CorePotts' pass 1,
# the sink being the only change)

struct VarPass{S}
    sink::S
end

@inline function CP._walk_event!(op::VarPass, p, f::F, g::G, args, k, wg, r0, r1) where {
        F, G,
    }
    N = ndims(p.lat)
    c = @inbounds p.list[k]
    d = CP._walk_daughter(p, k)
    e = f(args, c, k, d)
    a = CP.anchor((; p.anchor), c, Val(N))
    ev = (; c, d, kc = CP._owner_kind(p.kind, c), a)
    reg = CP._walk_region(p.boxes, c, p.lat)
    o = CP._walk_decode(reg, r0)
    acc = CP._walk_zero(p, p.lat)
    for _ in r0:(r1 - 1)
        x = CP._walk_coords(o, reg)
        i = CP.linear_index(p.lat, x)
        if @inbounds(p.σ[i]) == c
            acc = var_site(p, f, g, args, e, ev, i, x, acc, op.sink)
        end
        o = CP._walk_next(o, reg)
    end
    CP._walk_flush!(p, acc, k + wg - 1)
    return nothing
end

@inline function var_site(p, f::F, g::G, args, e, ev, i, x, acc, sink::S) where {F, G, S}
    N = ndims(p.lat)
    nk = @inline g(e, i, x)
    n, kn = nk[1] % Int32, nk[2] % Int32
    mv = n != ev.c
    (mv & (n != ev.d)) && (@inbounds p.wtot[CP._WALK_STATUS] = Int32(1))
    δ = CP.min_image(p.lat, x, ev.a)
    TM = eltype(p.pmom)
    m1 = ntuple(q -> acc.m1[q] + ifelse(mv, δ[q] % TM, zero(TM)), Val(N))
    m2 = ntuple(Val(CP.npairs(N))) do q
        u, v = CP._pair_axes(Val(N), q)
        acc.m2[q] + ifelse(mv, (δ[u] * δ[v]) % TM, zero(TM))
    end
    nb = VarNeighbors(CP._WalkNeighbors(p, f, g, args, e, ev.c, n, ev.kc, kn, x), sink)
    cs = map(nb, p.contacts)
    sums = map(CP._SiteValue(i, mv), p.sums, acc.sums)
    return (;
        moved = acc.moved + Int32(mv), m1, m2,
        dc = map(CP._AddFirst(), acc.dc, cs), dt = map(CP._AddSecond(), acc.dt, cs), sums,
    )
end

struct VarNeighbors{W, S}
    w::W
    sink::S
end

@inline function (v::VarNeighbors)(grp)
    w = v.w
    p, rel = w.p, grp.relation
    dc = map(_ -> Int32(0), grp.masks)
    dt = dc
    idx = ntuple(j -> grp.row + Int32(j - 1), Val(length(grp.masks)))
    @unroll for j in 1:length(rel)
        inside, y = CP.shift(p.lat, w.x, @inbounds rel.offsets[j])
        inside || continue
        s = CP.linear_index(p.lat, y)
        q = @inbounds p.σ[s]
        qn, kqo, kqn, touched = CP._walk_label(w, q, s, y)
        h = CP._WalkEdge(q, qn, kqo, kqn, w.c, w.n, w.kc, w.kn)
        r = map(h, grp.masks)
        dc = map(CP._AddFirst(), dc, r)
        dt = map(CP._AddSecond(), dt, r)
        rev = VarReverse(h, v.sink)
        (!touched & (q != Int32(0))) && map(rev, grp.counts, grp.masks, idx)
    end
    return (dc, dt)
end

struct VarReverse{S}
    h::CP._WalkEdge
    sink::S
end
@inline function (r::VarReverse)(count, mask, idx)
    h = r.h
    δ = ifelse(h.q != h.n, CP._kind_bit(mask, h.kn), Int32(0)) - CP._kind_bit(mask, h.kc)
    δ != Int32(0) && r.sink(count, h.q, idx, δ)
    return nothing
end

# ---------------------------------------------------------------------------------------
# Sinks and kernels

struct AtomicSink end
@inline function (::AtomicSink)(count, q, idx, δ)
    Atomix.@atomic count[q] += δ % eltype(count)
    return nothing
end

KA.@kernel function pass1_atomic!(p, f::F, g::G, args) where {F, G}
    CP._walk_chunk!(
        VarPass(AtomicSink()), p, f, g, args, @index(Group, Linear), @index(Local, Linear)
    )
end

# Linear probing stops after `PROBES` slots and adds to the global count instead. Unbounded
# probing made a full table cost a scan of all `T` slots per insert (6.1 s instead of 50 ms
# at 10⁶ cells, 1% dividing, one CPU thread). Linear probing expects about 8.5 probes for
# a missing key at 75% load, so sixteen rarely overflow below that load.
const PROBES = 16

struct TableSink{K, V}
    keys::K
    vals::V
    T::Int32
    nc::Int32
end
@inline function (s::TableSink)(count, q, idx, δ)
    key = q * s.nc + idx    # ≥ nc ≥ 1, so never the empty key 0
    h = Int32((UInt32(key) * 0x9e3779b1) % UInt32(s.T)) + Int32(1)
    for _ in 1:min(s.T, Int32(PROBES))
        r = Atomix.@atomicreplace s.keys[h] Int32(0) => key
        if r.success || r.old == key
            Atomix.@atomic s.vals[h] += δ
            return nothing
        end
        h = ifelse(h == s.T, Int32(1), h + Int32(1))
    end
    Atomix.@atomic count[q] += δ % eltype(count)
    return nothing
end

"""Add `v` to count number `idx` (0-based) of the flattened counts, at cell `q`."""
struct AddTo
    q::Int32
    idx::Int32
    v::Int32
    atomic::Bool
end
@inline function (a::AddTo)(c, j)
    if j == a.idx
        if a.atomic
            Atomix.@atomic c[a.q] += a.v % eltype(c)
        else
            @inbounds c[a.q] += a.v % eltype(c)
        end
    end
    return nothing
end

KA.@kernel function pass1_table!(p, f::F, g::G, args, cnts, ::Val{T}) where {F, G, T}
    keys = @localmem Int32 (T,)
    vals = @localmem Int32 (T,)
    t0 = @index(Local, Linear)
    for j in t0:p.W:T
        @inbounds keys[j] = Int32(0)
        @inbounds vals[j] = Int32(0)
    end
    @synchronize
    nc = Int32(length(cnts))
    CP._walk_chunk!(
        VarPass(TableSink(keys, vals, Int32(T), nc)), p, f, g, args,
        @index(Group, Linear), @index(Local, Linear)
    )
    @synchronize
    t1 = @index(Local, Linear)
    nc1 = Int32(length(cnts))
    for j in t1:p.W:T
        key, v = @inbounds(keys[j]), @inbounds(vals[j])
        if (key != Int32(0)) & (v != Int32(0))
            q, idx = divrem(key, nc1)
            map(AddTo(q, idx, v, true), cnts, ntuple(i -> Int32(i - 1), Val(length(cnts))))
        end
    end
end

struct RecordSink{B, C}
    buf::B
    rc::C
    u::Int
    base::Int
    nc::Int32
end
@inline function (s::RecordSink)(count, q, idx, δ)
    n = @inbounds(s.rc[s.u]) + Int32(1)
    @inbounds s.rc[s.u] = n
    key = UInt32(q * s.nc + idx)
    @inbounds s.buf[s.base + n] = (UInt64(key) << 32) | UInt64(reinterpret(UInt32, δ))
    return nothing
end

KA.@kernel function pass1_records!(p, f::F, g::G, args, buf, rc, nc, R) where {F, G}
    wg = @index(Group, Linear)
    t = @index(Local, Linear)
    u = (wg - 1) * p.W + t
    S = Int(@inbounds p.wtot[CP._WALK_ITEMS])
    Q = cld(S, p.G)
    V = cld(Q, p.W)
    base = ((wg - 1) * Q + (t - 1) * V) * R
    @inbounds rc[u] = Int32(0)
    CP._walk_chunk!(VarPass(RecordSink(buf, rc, u, base, Int32(nc))), p, f, g, args, wg, t)
end

KA.@kernel function compact_records!(dense, buf, rc, roff, p, R)
    u = @index(Global, Linear)
    wg, t = (u - 1) ÷ p.W + 1, (u - 1) % p.W + 1
    S = Int(@inbounds p.wtot[CP._WALK_ITEMS])
    Q = cld(S, p.G)
    V = cld(Q, p.W)
    base = ((wg - 1) * Q + (t - 1) * V) * R
    o = Int(@inbounds roff[u]) - Int(@inbounds rc[u])
    for j in 1:Int(@inbounds rc[u])
        @inbounds dense[o + j] = buf[base + j]
    end
end

KA.@kernel function segment_sums!(cnts, dense)
    i = @index(Global, Linear)
    key = (@inbounds(dense[i]) >> 32) % UInt32
    if i == 1 || ((@inbounds(dense[i - 1]) >> 32) % UInt32) != key
        n = length(dense)
        v = Int32(0)
        j = i
        while j <= n && ((@inbounds(dense[j]) >> 32) % UInt32) == key
            v += reinterpret(Int32, (@inbounds(dense[j]) & 0xffffffff) % UInt32)
            j += 1
        end
        q, idx = divrem(reinterpret(Int32, key), Int32(length(cnts)))
        map(AddTo(q, idx, v, false), cnts, ntuple(i -> Int32(i - 1), Val(length(cnts))))
    end
end

# ---------------------------------------------------------------------------------------
# The cases

"""Table entries: the workgroup memory per workgroup the backend reports, over 8 bytes."""
function table_entries()
    bytes = if ROCM
        Int(AMDGPU.HIP.properties(AMDGPU.device()).sharedMemPerBlock)
    else
        s = strip(read("/sys/devices/system/cpu/cpu12/cache/index0/size", String))
        parse(Int, chop(s)) * (last(s) == 'K' ? 1024 : 1)
    end
    return bytes ÷ 8
end

function setup_case(b, name, dims, frac, rng)
    lat = Lattice(dims; boundary = Closed())
    σ = ownership(name, dims)
    ncell = Int(maximum(σ))
    ndiv = max(1, round(Int, frac * ncell))
    cap = ncell + ndiv + 64
    kind = fill(Int32(0), cap)
    kind[1:ncell] .= rand(rng, Int32(1):Int32(3), ncell)
    events = zeros(Bool, cap)
    events[randperm(rng, ncell)[1:ndiv]] .= true
    free = [c > ncell for c in 1:cap]
    volume = zeros(Int32, cap)
    foreach(c -> c > 0 && (volume[c] += 1), σ)
    mom = init_moments(σ, lat, cap)
    values = rand(rng, Float32, length(σ))
    surface = recompute_contact_count(σ, kind, lat, Moore(1), 0b1111, cap)
    bykind = recompute_contact_count(σ, kind, lat, Moore(1), 0b0110, cap)
    sum0 = recompute_site_sum(σ, values, cap)
    boxes = map(todev, boxes_of(lat, σ, cap))
    scan = AllocationScan(b, cap)
    allocation_scan!(scan, todev(events), todev(fill(Int32(1), cap)), todev(free))
    args = (;
        volume = todev(volume), m1 = todev(mom.m1), anchor = todev(mom.anchor), lat,
    )
    rel = relation(Moore(1), lat)
    t = (;
        volume = todev(volume), anchor = todev(mom.anchor), m1 = todev(mom.m1),
        m2 = todev(mom.m2),
        contacts = (
            (; count = todev(surface), relation = rel, mask = 0b1111),
            (; count = todev(bykind), relation = rel, mask = 0b0110),
        ),
        sums = ((; sum = todev(sum0), values = todev(values)),),
    )
    dσ = todev(σ)
    host = (; σ, volume, mom, surface, bykind, sum0)
    return (; lat, scan, boxes, dkind = todev(kind), dσ, t, args, host, rel)
end

function restore!(b, c)
    copyto!(c.dσ, c.host.σ)
    copyto!(c.t.volume, c.host.volume)
    copyto!(c.t.anchor, c.host.mom.anchor)
    copyto!(c.t.m1, c.host.mom.m1)
    copyto!(c.t.m2, c.host.mom.m2)
    copyto!(c.t.contacts[1].count, c.host.surface)
    copyto!(c.t.contacts[2].count, c.host.bykind)
    copyto!(c.t.sums[1].sum, c.host.sum0)
    return sync(b)
end

"""Device time of `f()` (HIP events on ROCm, wall time with a wait on the CPU), in µs."""
function timed(b, f::F) where {F}
    if ROCM
        e0 = AMDGPU.HIP.HIPEvent(AMDGPU.stream(); do_record = false, timing = true)
        e1 = AMDGPU.HIP.HIPEvent(AMDGPU.stream(); do_record = false, timing = true)
        AMDGPU.HIP.record(e0)
        f()
        AMDGPU.HIP.record(e1)
        AMDGPU.HIP.synchronize(e1)
        return AMDGPU.HIP.elapsed(e0, e1) * 1.0e6  # s → µs
    else
        t0 = time_ns()
        f()
        sync(b)
        return (time_ns() - t0) / 1.0e3
    end
end
function walltime(b, f::F) where {F}
    sync(b)
    t0 = time_ns()
    f()
    sync(b)
    return (time_ns() - t0) / 1.0e3
end

function run_variants(b, spin, name, dims, frac, rng)
    c = setup_case(b, name, dims, frac, rng)
    rule0 = (event_data, new_owner, c.args)
    mk(groups) = SiteWalk(
        c.scan, c.lat, c.dσ, c.dkind, c.boxes, c.t; rule = rule0, groups
    )
    w0 = mk(nothing)
    L = w0.lanes
    cnts = (c.t.contacts[1].count, c.t.contacts[2].count)
    nc = length(cnts)
    T = table_entries()
    ka, kt = pass1_atomic!(b, L), pass1_table!(b, L)
    Gt = CP._concurrent_groups(
        b, kt, L, w0.params, event_data, new_owner, c.args, cnts, Val(T)
    )
    wt = mk(Gt)
    R = length(c.rel) * nc
    # the items S of the round, for the records' bound
    restore!(b, c)
    CP._walk_regions_launch!(w0)
    S = Int(Array(w0.buffers.wtot)[1])
    nl = w0.chunks * L
    buf, rc = KA.zeros(b, UInt64, max(S * R, 1)), KA.zeros(b, Int32, nl)
    roff, dense = KA.zeros(b, Int32, nl), KA.zeros(b, UInt64, max(S * R, 1))
    kr, kc, ks = pass1_records!(b, L), compact_records!(b), segment_sums!(b)
    temp = similar(dense)
    reference = nothing
    for (var, w) in (("atomic", w0), ("table", wt), ("records", w0))
        rule = (event_data, new_owner, CP.walk_args(w, c.args))
        p = w.params
        pass1() =
        if var == "atomic"
            ka(p, rule...; ndrange = w.chunks * L)
        elseif var == "table"
            kt(p, rule..., cnts, Val(T); ndrange = w.chunks * L)
        else
            kr(p, rule..., buf, rc, nc, R; ndrange = w.chunks * L)
        end
        nrec = Ref(0)
        function reduce!()
            var == "records" || return nothing
            # inclusive: AcceleratedKernels 0.4.4's exclusive scan on the CPU with several
            # tasks returns 0 and then the inclusive sums (seen on [3, 0, 5, 2, …])
            AK.accumulate!(+, roff, rc; init = Int32(0))
            kc(dense, buf, rc, roff, p, R; ndrange = nl)
            n = Int(Array(view(roff, nl:nl))[1])
            nrec[] = n
            n == 0 && return nothing
            v = view(dense, 1:n)
            AK.sort!(v; temp = view(temp, 1:n))
            ks(cnts, v; ndrange = n)
            return nothing
        end
        samples = map(1:(SAMPLES + 2)) do _
            restore!(b, c)
            CP._walk_regions_launch!(w)
            sync(b)
            ROCM && spin()
            t1 = timed(b, pass1)
            t2 = walltime(b, reduce!)
            (t1, t2)
        end
        m = medians(samples[3:end])
        # one whole round, and its counts
        restore!(b, c)
        CP._walk_regions_launch!(w)
        pass1()
        reduce!()
        CP._walk_pass2_launch!(w, rule...)
        CP._walk_fold_launch!(w)
        sync(b)
        counts = (Array(cnts[1]), Array(cnts[2]))
        ok = Array(w.buffers.wtot)[2] == 0
        reference === nothing && (reference = counts)
        lab = name in ("1e4", "1e6") ? @sprintf("%s/%g%%", name, 100frac) : name
        @printf(
            "%-9s %-8s %9d %10.1f %10.1f %9d %7d %7s %s %s\n", lab, var, S, m[1], m[2],
            nrec[], w.chunks, var == "table" ? string(T) : "-",
            counts == reference ? "same" : "DIFFERENT", ok ? "ok" : "INVALID"
        )
        flush(stdout)
    end
    return nothing
end

const CONTACT_CASES = (
    ("big", (1024, 1024), 1.0), ("band", (2048, 2048), 1.0),
    ("1e6", (8000, 8000), 0.01), ("1e6", (8000, 8000), 0.1),
)

function main_contacts()
    b = backend()
    sa, sk = KA.zeros(b, UInt32, 1), _spin!(b)
    spin() = sk(sa, Int32(8_000_000); ndrange = 1, workgroupsize = 1)
    println(
        "# site_walk_contacts backend=", BACKEND_NAME, " threads=", Threads.nthreads(),
        " julia=", VERSION, " KA=", pkgversion(KA), " AK=", pkgversion(AK)
    )
    @printf(
        "%-9s %-8s %9s %10s %10s %9s %7s %7s %s %s\n", "case", "variant", "box_sites",
        "pass1_us", "reduce_us", "records", "groups", "table", "counts", "status"
    )
    rng = Xoshiro(1)
    pick = length(ARGS) >= 2 ? split(ARGS[2], ",") : nothing
    for (name, dims, frac) in CONTACT_CASES
        pick === nothing || name in pick || continue
        run_variants(b, spin, name, dims, frac, rng)
    end
    return nothing
end

if abspath(PROGRAM_FILE) == @__FILE__
    main_contacts()
end
