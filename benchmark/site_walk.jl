# Cost of the site walk (`CorePotts.SiteWalk`) per stage, measurement only.
#
# Usage (fresh process, from the worktree root, pinned to quiet cores):
#   julia -t 1 --project=lib/CorePotts/test benchmark/site_walk.jl cpu
#   julia -t 4 --project=lib/CorePotts/test benchmark/site_walk.jl cpu
#   julia      --project=lib/CorePotts/test benchmark/site_walk.jl rocm
# (`--backend=rocm` works too.)
#
# Cases (2D; every listed event divides its cell by the plane through its centroid normal
# to the first axis, giving one half to a new cell):
#   big       one 512² square cell (262,144 sites) on a 1024² lattice
#   band      one diagonal band of about 260,000 sites on a 2048² lattice (its box is the
#             whole lattice, 16 times its volume)
#   64sq      64 squares of 64² (the same 262,144 sites) tiling a 512² lattice, all
#             dividing
#   1e4/1%    10⁴ cells of 10² tiling a 1000² lattice, 1% or 10% dividing
#   1e4/10%
#   1e6/1%    10⁶ cells of 8² tiling an 8000² lattice, 1% or 10% dividing
#   1e6/10%
#   small     a 64² lattice with 10 cells (columns of about 6 × 64), one dividing
# Trackers: `min` is the volume and the moments; `trk` adds a surface (Moore(1), every
# other owner), a contact count by kind (Moore(1), kinds 1 and 2) and a Float32 site sum;
# `pcs` adds the pieces columns of both adjacencies (face and full), which the labeling
# keeps.
# Columns:
#   events     listed events; box_sites = S, the items of the walk; owned_sites = the
#              sites of the event cells; moved = the sites that change owner
#   regions_us, pass1_us, pass2_us, label_us, fold_us   the stages (three, one, one,
#              four (`pcs` only) and one launches; the regions start with the exact box
#              pass over the lattice)
#   total_us   the five stages
#   ns_owned, ns_box   total per owned site and per box site
#   ns_owned_thr       ns_owned times the threads (the CPU target is ≤ 3)
#   host_us    ROCm only: host time to enqueue the whole walk (six launches, ten with
#              `pcs`), behind a
#              spinner kernel (the host never waits)
#   sum_hash   a hash of the float site sums after one round (compares thread counts)
# Each sample restores the ownership and the trackers (untimed), then times one round
# stage by stage: on ROCm device time from HIP events between the stages, on the CPU wall
# time with a synchronize after each stage. Medians over SAMPLES samples after two warm-ups.
# The allocation scan runs once per case (its inputs do not change); it is not timed here.

using Printf, Statistics, Random
using CorePotts
using CorePotts: AllocationScan, allocation_scan!, SiteWalk, site_walk!, relation,
    init_moments, recompute_contact_count, recompute_site_sum, min_image, recompute_pieces
const KA = CorePotts.KernelAbstractions

const BACKEND_NAME = replace(get(ARGS, 1, "cpu"), "--backend=" => "")
const ROCM = BACKEND_NAME == "rocm"
if ROCM
    using AMDGPU
end
const SAMPLES = 11
const ROW = Printf.Format(
    "%-9s %-4s %7d %9d %9d %9d %10.1f %9.1f %9.1f %8.1f %8.1f %9.1f %8.2f %7.3f %8.2f " *
        "%8s %s %s %d\n"
)

backend() = ROCM ? AMDGPU.ROCBackend() : KA.CPU()
todev(x) = ROCM ? AMDGPU.ROCArray(x) : copy(x)
sync(b) = KA.synchronize(b)

KA.@kernel function _spin!(a, n)
    x = @inbounds a[1]
    for _ in 1:n
        x = x * 0x0019660d + 0x3c6ef35f
    end
    @inbounds a[1] = x
end

"""The division rule: the event data of cell `c` and the new owner of a site."""
function event_data(args, c, k, d)
    return (;
        c = Int32(c), d = Int32(d), V = Int64(args.volume[c]), m1 = args.m1[1, c],
        a = (Int(args.anchor[1, c]), Int(args.anchor[2, c])), lat = args.lat,
    )
end
function new_owner(e, i, x)
    δ = min_image(e.lat, x, e.a)
    return (e.V * δ[1] - e.m1 > 0 ? e.d : e.c, Int32(2))
end

"""Square cells of side `s` tiling `n1 × n2` (the lattice dims must be multiples of `s`),
or a band, or one square in the middle."""
function ownership(name, dims)
    n1, n2 = dims
    σ = zeros(Int32, n1, n2)
    if name == "big"
        σ[257:768, 257:768] .= 1
    elseif name == "band"
        for y in 1:n2, x in 1:n1
            abs(x - y) <= 63 && (σ[x, y] = 1)
        end
    elseif name == "small"
        for y in 1:n2, x in 1:n1
            σ[x, y] = min(10, (x - 1) * 10 ÷ n1 + 1)
        end
    else
        s = name == "64sq" ? 64 : (name == "1e4" ? 10 : 8)
        m = n1 ÷ s
        for y in 1:n2, x in 1:n1
            σ[x, y] = (x - 1) ÷ s + 1 + ((y - 1) ÷ s) * m
        end
    end
    return vec(σ)
end

const CASES = (
    ("big", (1024, 1024), 1.0), ("band", (2048, 2048), 1.0), ("64sq", (512, 512), 1.0),
    ("1e4", (1000, 1000), 0.01), ("1e4", (1000, 1000), 0.1),
    ("1e6", (8000, 8000), 0.01), ("1e6", (8000, 8000), 0.1), ("small", (64, 64), 0.1),
)

"""Median of each column of a vector of tuples."""
medians(s) = ntuple(j -> median(getindex.(s, j)), length(first(s)))

function run_case(b, spin, name, dims, frac, rng)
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
    owned = sum(Int, volume[events])
    mom = init_moments(σ, lat, cap)
    values = rand(rng, Float32, length(σ))
    surface = recompute_contact_count(σ, kind, lat, Moore(1), 0b1111, cap)
    bykind = recompute_contact_count(σ, kind, lat, Moore(1), 0b0110, cap)
    sum0 = recompute_site_sum(σ, values, cap)
    adjs = (Val(false), Val(true))
    pcs0 = map(a -> recompute_pieces(reshape(σ, dims), lat, a, cap), adjs)
    dkind = todev(kind)
    scan = AllocationScan(b, cap)
    allocation_scan!(scan, todev(events), todev(fill(Int32(1), cap)), todev(free))
    for trk in ("min", "trk", "pcs")
        dσ = todev(σ)
        base = (;
            volume = todev(volume), anchor = todev(mom.anchor), m1 = todev(mom.m1),
            m2 = todev(mom.m2),
        )
        rel = relation(Moore(1), lat)
        extra = trk == "min" ? (; contacts = (), sums = ()) : (;
                contacts = (
                    (; count = todev(surface), relation = rel, mask = 0b1111),
                    (; count = todev(bykind), relation = rel, mask = 0b0110),
                ),
                sums = ((; sum = todev(sum0), values = todev(values)),),
                pieces = trk == "pcs" ? map(
                    (x, a) -> (; count = todev(x[1]), largest = todev(x[2]), adj = a),
                    pcs0, (Val(false), Val(true))
                ) : (),
            )
        t = merge(base, extra)
        # the rule reads the trackers that only the fold writes (the walk's contract)
        args = (; t.volume, t.m1, t.anchor, lat)
        w = SiteWalk(scan, lat, dσ, dkind, t; rule = (event_data, new_owner, args))
        # the rule's arguments converted once, as a caller would
        rule = (event_data, new_owner, CorePotts.walk_args(w, args))
        function restore!()
            copyto!(dσ, σ)
            copyto!(t.volume, volume)
            copyto!(t.anchor, mom.anchor)
            copyto!(t.m1, mom.m1)
            copyto!(t.m2, mom.m2)
            if trk == "trk"
                copyto!(t.contacts[1].count, surface)
                copyto!(t.contacts[2].count, bykind)
                copyto!(t.sums[1].sum, sum0)
            end
            for (x, y) in zip(get(t, :pieces, ()), pcs0)
                copyto!(x.count, y[1])
                copyto!(x.largest, y[2])
            end
            return sync(b)
        end
        stages = (
            () -> CorePotts._walk_regions_launch!(w),
            () -> CorePotts._walk_pass1_launch!(w, rule...),
            () -> CorePotts._walk_pass2_launch!(w, rule...),
            () -> CorePotts._walk_label_launch!(w),
            () -> CorePotts._walk_fold_launch!(w),
        )
        samples = map(1:(SAMPLES + 2)) do _
            restore!()
            if ROCM
                spin()
                ev = [
                    AMDGPU.HIP.HIPEvent(AMDGPU.stream(); do_record = false, timing = true)
                        for _ in 1:6
                ]
                AMDGPU.HIP.record(ev[1])
                for j in 1:5
                    stages[j]()
                    AMDGPU.HIP.record(ev[j + 1])
                end
                AMDGPU.HIP.synchronize(ev[6])
                # (s → µs)
                d = ntuple(j -> AMDGPU.HIP.elapsed(ev[j], ev[j + 1]) * 1.0e6, 5)
                # the host's enqueue of a whole round, behind a spinner
                restore!()
                spin()
                h0 = time_ns()
                site_walk!(w, rule...)
                h = (time_ns() - h0) / 1.0e3
                sync(b)
                (d..., h)
            else
                ts = ntuple(5) do j
                    t0 = time_ns()
                    stages[j]()
                    sync(b)
                    (time_ns() - t0) / 1.0e3
                end
                (ts..., 0.0)
            end
        end
        m = medians(samples[3:end])
        # one plain round for the results
        restore!()
        site_walk!(w, rule...)
        sync(b)
        wt = Array(w.buffers.wtot)
        S, ok = Int(wt[1]), wt[2] == 0
        σ1 = Array(dσ)
        moved = count(σ1 .!= σ)
        # the pieces columns against a recount of the new ownership
        for (x, a) in zip(get(t, :pieces, ()), (Val(false), Val(true)))
            P, L = recompute_pieces(reshape(σ1, dims), lat, a, cap)
            ok &= Array(x.count) == P && Array(x.largest) == L
        end
        h = trk != "min" ? string(hash(Array(t.sums[1].sum)); base = 16) : "-"
        total = sum(m[1:5])
        lab = name in ("1e4", "1e6") ? @sprintf("%s/%g%%", name, 100frac) : name
        Printf.format(
            stdout, ROW, lab, trk, Int(Array(scan.totals)[4]), S, owned, moved,
            m[1], m[2], m[3], m[4], m[5],
            total, 1.0e3 * total / owned, 1.0e3 * total / S,
            1.0e3 * total * Threads.nthreads() / owned,
            ROCM ? @sprintf("%.1f", m[6]) : "-", ok ? "ok" : "INVALID", h, w.chunks
        )
    end
    return nothing
end

function main()
    b = backend()
    sa, sk = KA.zeros(b, UInt32, 1), _spin!(b)
    spin() = sk(sa, Int32(8_000_000); ndrange = 1, workgroupsize = 1)
    println(
        "# site_walk backend=", BACKEND_NAME, " threads=", Threads.nthreads(),
        " julia=", VERSION, " KA=", pkgversion(KA)
    )
    @printf(
        "%-9s %-4s %7s %9s %9s %9s %10s %9s %9s %8s %8s %9s %8s %7s %8s %8s %s %s %s\n",
        "case", "trk", "events", "box_sites", "owned", "moved", "regions_us", "pass1_us",
        "pass2_us", "label_us", "fold_us", "total_us", "ns_owned", "ns_box", "ns_o_thr",
        "host_us", "status", "sum_hash", "groups"
    )
    rng = Xoshiro(1)
    # a second argument selects the cases by name (a smoke run)
    pick = length(ARGS) >= 2 ? split(ARGS[2], ",") : nothing
    for (name, dims, frac) in CASES
        pick === nothing || name in pick || continue
        run_case(b, spin, name, dims, frac, rng)
        flush(stdout)
    end
    return nothing
end

# including this file defines the cases without running them
if abspath(PROGRAM_FILE) == @__FILE__
    main()
end
