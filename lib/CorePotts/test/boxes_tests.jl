# The exact boxes of the site walk (`src/site_walk.jl`): each event round first gives every
# listed event cell its exact box, the bounds of each axis in two frames, in one pass over
# the lattice. The regions alone set exactly these boxes (against a host recount) and leave
# every other box empty; the full round moves exactly the sites the rule gives and leaves
# every box empty; a round without events writes no box. One cell spans about half the
# lattice (across the seam of a periodic first axis), so on a device it spans many lanes of
# the box pass.
#
# Hand-made cells, walked with no moment trackers: a cell across the seam of each periodic
# axis, a cell wider than half the first axis and cells on closed axes. Each region holds
# its cell; on a periodic axis it is the least arc when that arc is below half the axis.
# Removal and transition rounds then match a host recount of the ownership, the volume,
# two contact counts and a site sum.

@testsetup module CP_boxes
using Test, CorePotts, Random
using CorePotts: init_moments, recompute_contact_count, recompute_site_sum
using CorePotts: AllocationScan, allocation_scan!, SiteWalk, site_walk!, coordinates,
    min_image, linear_index, relation, _walk_region
include("shared/gg_model.jl")
include("shared/frame_boxes.jl")
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "devices.jl"))

const F = CPMFunction(gg_delta_H; temperature = gg_temperature, commit! = gg_commit!)

"""Event data of cell `c`: divide (op 1) across axis `ax` through the centroid, or be
removed (op 2)."""
function split_data(args, c, k, d)
    N = ndims(args.lat)
    return (;
        c = Int32(c), d = Int32(d), op = args.op[c], ax = Int(args.axis[c]),
        kc = args.kind[c], a = ntuple(q -> Int(args.anchor[q, c]), Val(N)),
        V = Int64(args.volume[c]), m1 = ntuple(q -> args.m1[q, c], Val(N)), args.lat,
    )
end

"""A division gives the daughter the sites past the centroid on axis `ax`."""
function split_owner(e, i, x)
    e.op == Int32(2) && return (Int32(0), e.kc)
    δ = min_image(e.lat, x, e.a)
    return e.V * δ[e.ax] - e.m1[e.ax] > 0 ? (e.d, e.kc) : (e.c, e.kc)
end

"""Blocks of cells after a few sweeps, and one big cell of about half the lattice (across
the seam of a periodic first axis)."""
function exact_state(lat, seed)
    side = ndims(lat) == 2 ? 4 : 3
    σ, kinds = blocks(lat.dims, side)
    σ = circshift(σ, ntuple(_ -> side ÷ 2 + 1, ndims(lat)))
    h = lat.dims[1] ÷ 2
    sel = ntuple(k -> k == 1 ? (1:h) : Colon(), ndims(lat))
    view(σ, sel...) .= σ[findfirst(>(0), σ)]
    σ = circshift(σ, ntuple(k -> k == 1 ? -(h ÷ 2) : 0, ndims(lat)))
    n = length(kinds)
    kinds = [kinds; ones(Int32, 3n)]
    p = merge(gg_params(), (; λ = float(ndims(lat) == 2 ? 1 : 10)))
    prob = PottsProblem(F, initial_state(σ, kinds), lat, (0, 3), p; seed)
    return vec(solve(prob, CheckerboardCPM()).u[end].ownership), length(kinds)
end

"""
One event round (`lanes`, `groups` as in `SiteWalk`; `nothing`: probed): the regions alone
give every proceeding event cell its exact two-frame box and leave every other box empty;
the full round then moves exactly the sites the rule gives and leaves every box empty;
a round without events writes no box.
"""
function exact_round(rng, lat, backend, todev, seed; lanes = nothing, groups = nothing)
    N = ndims(lat)
    σ, cap = exact_state(lat, seed)
    volume = zeros(Int32, cap)
    foreach(c -> c > 0 && (volume[c] += 1), σ)
    live = findall(>(0), volume)
    op = zeros(Int32, cap)
    for c in live
        op[c] = rand(rng, (Int32(1), Int32(1), Int32(2), Int32(0), Int32(0)))
    end
    op[σ[findfirst(>(0), σ)]] = 1
    axis = rand(rng, Int32(1):Int32(N), cap)
    mom = init_moments(σ, lat, cap)
    scan = AllocationScan(backend, cap)
    allocation_scan!(scan, todev(op .!= 0), todev(Int32.(op .== 1)), todev(volume .== 0))
    kind = ones(Int32, cap)
    dσ, dkind = todev(σ), todev(kind)
    trk = (;
        volume = todev(volume), anchor = todev(mom.anchor), m1 = todev(mom.m1),
        m2 = todev(mom.m2), contacts = (), sums = (),
    )
    args = (;
        op = todev(op), axis = todev(axis), kind = dkind, trk.volume, trk.m1,
        trk.anchor, lat,
    )
    rule = (split_data, split_owner, args)
    w = if lanes === nothing
        SiteWalk(scan, lat, dσ, dkind, trk; rule, groups)
    else
        SiteWalk(scan, lat, dσ, dkind, trk, lanes; groups)
    end
    t = Array(scan.totals)
    @test t[6] == 0
    list, first, freel = Array(scan.list)[1:t[4]], Array(scan.first), Array(scan.free)
    @test !isempty(list)
    # the regions alone: exact boxes of the event cells, every other box empty
    CorePotts._walk_regions_launch!(w)
    lo, hi = Array(w.buffers.boxes.lo), Array(w.buffers.boxes.hi)
    want = frame_boxes(σ, lat, list)
    @test lo[:, list] == want.lo
    @test hi[:, list] == want.hi
    rest = setdiff(1:cap, list)
    @test all(==(typemax(Int32)), lo[:, rest]) && all(==(typemin(Int32)), hi[:, rest])
    # the full round: the rule's owners (from the state before the round) and empty boxes
    hargs = (; op, axis, kind, volume, m1 = mom.m1, anchor = mom.anchor, lat)
    want_σ = copy(σ)
    for k in eachindex(list)
        c = list[k]
        d = k > t[7] ? freel[first[k] + 1] : Int32(0)
        e = split_data(hargs, c, k, d)
        for i in eachindex(σ)
            σ[i] == c && (want_σ[i] = split_owner(e, i, coordinates(lat, i))[1])
        end
    end
    site_walk!(w, split_data, split_owner, args)
    @test Array(w.buffers.wtot)[2] == 0
    @test Array(dσ) == want_σ
    @test all(==(typemax(Int32)), Array(w.buffers.boxes.lo))
    @test all(==(typemin(Int32)), Array(w.buffers.boxes.hi))
    vol = zeros(Int32, cap)
    foreach(c -> c > 0 && (vol[c] += 1), want_σ)
    @test Array(trk.volume) == vol
    # a round without events: the box pass walks no site, and no item is found
    allocation_scan!(scan, todev(falses(cap)), todev(zeros(Int32, cap)), todev(vol .== 0))
    CorePotts._walk_regions_launch!(w)
    @test all(==(typemax(Int32)), Array(w.buffers.boxes.lo))
    @test Array(w.buffers.wtot) == [0, 0, 0]
    return nothing
end

"""Event data of cell `c` in a walk without moments: remove (op 2) or change kind."""
shape_data(args, c, k, d) = (; c = Int32(c), op = args.op[c], kn = args.knew[c])
shape_owner(e, i, x) = e.op == Int32(2) ? (Int32(0), Int32(0)) : (e.c, e.kn)

"""Hand-made cells on `lat` (first axis ≥ 15, second ≥ 13 sites): 1 across the seam of
axis 1, 2 across the seam of axis 2 (on a closed axis: at both ends), 3 in three columns a
third of axis 1 apart (wider than half the axis), 4 across the seam of axis 3 in 3D, 5 a
block. Returns the ownership and the cells."""
function shape_state(lat)
    N = ndims(lat)
    E = lat.dims
    σ = zeros(Int32, nsites(lat))
    function place!(c, xs, ys)
        for x in Iterators.product(xs, ys, ntuple(_ -> 2:3, N - 2)...)
            σ[linear_index(lat, x)] = c
        end
        return nothing
    end
    place!(1, (E[1] - 1, E[1], 1, 2), 3:5)
    place!(2, 6:8, (E[2], 1, 2))
    place!(3, (2, 2 + E[1] ÷ 3, 2 + 2 * (E[1] ÷ 3)), 8:9)
    place!(5, 12:14, 6:7)
    if N == 3
        for x in Iterators.product(10:11, 11:12, (E[3], 1))
            σ[linear_index(lat, x)] = 4
        end
    end
    return σ, Int32[1, 2, 3, (N == 3 ? (4,) : ())..., 5]
end

"""Two rounds without moment trackers on the hand-made cells: first cells 1, 3 and 5 are
removed and the rest change kind, then every cell that is left is removed. Each region
holds its cell (the least arc on a periodic axis below half its length), and every
tracker matches a host recount."""
function shape_rounds(lat, backend, todev; lanes = nothing, groups = nothing)
    σ, cells = shape_state(lat)
    cap = 8
    kind = Int32[1, 2, 3, 1, 2, 3, 1, 2]
    volume = zeros(Int32, cap)
    foreach(c -> c > 0 && (volume[c] += 1), σ)
    values = Float32.(1:nsites(lat)) ./ 7
    specs = ((Moore(1), UInt64(0b1110)), (VonNeumann(1), UInt64(0b0101)))
    recount(s, m, σ, kind) = recompute_contact_count(σ, kind, lat, s, m, cap)
    counts = map(((s, m),) -> recount(s, m, σ, kind), specs)
    dσ = todev(σ)
    trk = (;
        volume = todev(volume),
        contacts = map(counts, specs) do x, (s, m)
            (; count = todev(x), relation = relation(s, lat), mask = m)
        end,
        sums = (
            (;
                sum = todev(recompute_site_sum(σ, values, cap)), values = todev(values),
            ),
        ),
    )
    op, knew = zeros(Int32, cap), zeros(Int32, cap)
    args = (; op = todev(op), knew = todev(knew))
    scan = AllocationScan(backend, cap)
    dkind = todev(kind)
    rule = (shape_data, shape_owner, args)
    w = lanes === nothing ? SiteWalk(scan, lat, dσ, dkind, trk; rule, groups) :
        SiteWalk(scan, lat, dσ, dkind, trk, lanes; groups)
    @test w.buffers.pmom === nothing
    for removed in (Int32[1, 3, 5], cells)
        op .= 0
        for c in cells
            volume[c] > 0 && (op[c] = c in removed ? 2 : 1)
        end
        knew .= kind .% Int32(3) .+ Int32(1)
        copyto!(args.op, op)
        copyto!(args.knew, knew)
        listed, none = todev(op .!= 0), todev(zeros(Int32, cap))
        allocation_scan!(scan, listed, none, todev(volume .== 0))
        CorePotts._walk_regions_launch!(w)
        list = Array(scan.list)[1:Array(scan.totals)[4]]
        @test sort(list) == findall(!=(0), op)
        bx = (; lo = Array(w.buffers.boxes.lo), hi = Array(w.buffers.boxes.hi))
        want = frame_boxes(σ, lat, list)
        @test bx.lo[:, list] == want.lo && bx.hi[:, list] == want.hi
        for c in list
            reg = _walk_region(bx, c, lat)
            @test region_covers(reg, σ, lat, c)
            for k in 1:ndims(lat)
                xs = [coordinates(lat, i)[k] for i in eachindex(σ) if σ[i] == c]
                arc = least_arc(xs, lat.dims[k], lat.periodic[k])
                @test arc <= reg[k][2] <= lat.dims[k]
                2arc < lat.dims[k] && @test reg[k][2] == arc
            end
        end
        site_walk!(w, shape_data, shape_owner, args)
        @test Array(w.buffers.wtot)[2] == 0
        σn = [c == 0 || op[c] == 0 ? c : (op[c] == 2 ? Int32(0) : c) for c in σ]
        kn = [op[c] == 1 ? knew[c] : kind[c] for c in 1:cap]
        @test Array(dσ) == σn
        vol = zeros(Int32, cap)
        foreach(c -> c > 0 && (vol[c] += 1), σn)
        @test Array(trk.volume) == vol
        for (x, (s, m)) in zip(trk.contacts, specs)
            @test Array(x.count) == recount(s, m, σn, kn)
        end
        # a removed cell's sum cancels to rounding
        want_sum, tol = recompute_site_sum(σn, values, cap), 1.0e-6 * sum(values)
        @test Array(trk.sums[1].sum) ≈ want_sum rtol = 1.0e-5 atol = tol
        @test all(==(typemax(Int32)), Array(w.buffers.boxes.lo))
        σ, kind, volume = σn, kn, vol
        copyto!(dkind, kind)
    end
    @test all(iszero, σ)
    return nothing
end

shape_lattices() = (
    Lattice((20, 16)),
    Lattice((18, 14); boundary = (Periodic(), Closed())),
    Lattice((15, 13); boundary = Closed()),
    Lattice((16, 14, 10)),
    Lattice((16, 14, 9); boundary = (Closed(), Periodic(), Periodic())),
)

lattices() = (
    Lattice((40, 40)),
    Lattice((36, 30); boundary = (Periodic(), Closed())),
    Lattice((16, 16, 12)),
    Lattice((14, 13, 12); boundary = (Closed(), Periodic(), Periodic())),
)

include("shared/export_all.jl")
end

@testitem "regions: the walk finds exact boxes on the CPU" setup = [CP_boxes] tags = [
    :corepotts, :boxes,
] begin
    rng = Xoshiro(13)
    @testset "$(lat.dims) $(lat.periodic) lanes $L groups $G" for lat in lattices(),
            (L, G) in ((nothing, nothing), (2, 3), (4, 1), (8, 5))
        exact_round(rng, lat, CorePotts.CPU(), Array, 1; lanes = L, groups = G)
    end
end

@testitem "regions: the walk finds exact boxes on the device" setup = [
    CP_boxes,
] tags = [:corepotts, :boxes, :gpu, :device, :gpu_only] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        rng = Xoshiro(14)
        @testset "$(lat.dims) $(lat.periodic) lanes $L groups $G" for lat in lattices(),
                (L, G) in ((nothing, nothing), (64, 3), (32, 1))
            exact_round(
                rng, lat, backend, PottsDevices.device_array, 2; lanes = L, groups = G
            )
        end
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end

@testitem "regions: two-frame boxes without moments on the CPU" setup = [CP_boxes] tags = [
    :corepotts, :boxes,
] begin
    @testset "$(lat.dims) $(lat.periodic) lanes $L groups $G" for lat in shape_lattices(),
            (L, G) in ((nothing, nothing), (2, 3), (4, 1), (8, 5))
        shape_rounds(lat, CorePotts.CPU(), Array; lanes = L, groups = G)
    end
end

@testitem "regions: two-frame boxes without moments on the device" setup = [
    CP_boxes,
] tags = [:corepotts, :boxes, :gpu, :device, :gpu_only] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        @testset "$(lat.dims) $(lat.periodic) lanes $L groups $G" for lat in
                shape_lattices(), (L, G) in ((nothing, nothing), (64, 3), (32, 1))
            shape_rounds(lat, backend, PottsDevices.device_array; lanes = L, groups = G)
        end
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end
