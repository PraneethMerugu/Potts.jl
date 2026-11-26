# The exact boxes of the site walk (`src/site_walk.jl`): each event round first gives every
# listed event cell its exact box about its anchor, in one pass over the lattice. The
# regions alone set exactly these boxes and leave every other box empty; the full round
# moves exactly the sites the rule gives and leaves every box empty; a round without events
# writes no box. One cell spans about half the lattice (across the seam of a periodic first
# axis), so on a device it spans many lanes of the box pass.

@testsetup module CP_boxes
using Test, CorePotts, Random
using CorePotts: AllocationScan, allocation_scan!, SiteWalk, site_walk!, coordinates,
    min_image
include("shared/gg_model.jl")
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

"""The exact box of each cell of `cs` about its anchor `a` (host recount): `(lo, hi)`
columns, empty (`typemax`, `typemin`) for a cell without sites."""
function anchor_boxes(σ, lat, a, cs)
    N = ndims(lat)
    lo = fill(typemax(Int32), N, length(cs))
    hi = fill(typemin(Int32), N, length(cs))
    col = Dict(c => j for (j, c) in enumerate(cs))
    for i in eachindex(σ)
        j = get(col, σ[i], 0)
        j == 0 && continue
        δ = min_image(lat, coordinates(lat, i), ntuple(k -> Int(a[k, σ[i]]), N))
        lo[:, j] .= min.(lo[:, j], δ)
        hi[:, j] .= max.(hi[:, j], δ)
    end
    return lo, hi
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
give every proceeding event cell its exact box about its anchor and leave every other box
empty; the full round then moves exactly the sites the rule gives and leaves every box
empty; a round without events writes no box.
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
    want = anchor_boxes(σ, lat, mom.anchor, list)
    @test lo[:, list] == want[1]
    @test hi[:, list] == want[2]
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
            (L, G) in ((nothing, nothing), (1, 3), (4, 1), (8, 5))
        exact_round(rng, lat, CorePotts.CPU(), copy, 1; lanes = L, groups = G)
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
