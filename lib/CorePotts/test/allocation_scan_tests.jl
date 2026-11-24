# The allocation scan (`src/allocation_scan.jl`): a multi-workgroup reduce-then-scan that
# lists events in slot order, lists free slots in ascending order and gives each event its
# first daughter rank, with the longest prefix of events that fits proceeding. Every case
# compares with a plain serial reference on random inputs.

@testsetup module CP_allocation_scan
using Test, CorePotts, Random
using CorePotts: AllocationScan, allocation_scan!
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "devices.jl"))

"""The serial reference: the outputs of the scan over slots `1:n`."""
function alloc_reference(events, daughters, free, n)
    want(i) = events[i] != 0 ? max(Int(daughters[i]), 0) : 0
    F = count(i -> free[i] != 0, 1:n)
    list, first, freel = Int32[], Int32[], Int32[]
    taken, waiting = 0, false
    for i in 1:n
        free[i] != 0 && push!(freel, i)
        events[i] != 0 || continue
        if !waiting && taken + want(i) <= F
            push!(list, i)
            push!(first, taken)
            taken += want(i)
        else
            waiting = true
        end
    end
    totals = Int32[
        count(i -> events[i] != 0, 1:n), sum(want, 1:n; init = 0), F, length(list), taken,
    ]
    return (; list, first, free = freel, totals)
end

"""The scan's outputs, copied to the host."""
function alloc_result(a::AllocationScan)
    totals = Array(a.totals)
    m, f = totals[4], totals[3]
    return (;
        list = Array(a.list)[1:m], first = Array(a.first)[1:m],
        free = Array(a.free)[1:f], totals,
    )
end

"""Random slots: an event with probability `pe` (wanting `dmin` to `dmax` daughters), free
with probability `pf`."""
function alloc_input(rng, n; pe = 0.1, pf = 0.3, dmin = 0, dmax = 2)
    events = rand(rng, n) .< pe
    daughters = Int32.(rand(rng, dmin:dmax, n))
    free = rand(rng, n) .< pf
    return events, daughters, free
end

"""Run the scan of `n` slots on `a` (device arrays from `todev`) and compare it with the
reference; returns the result."""
function check_alloc(a, todev, events, daughters, free, n)
    allocation_scan!(a, todev(events), todev(daughters), todev(free); n)
    r = alloc_result(a)
    ref = alloc_reference(events, daughters, free, n)
    @test r.totals == ref.totals
    @test r.list == ref.list
    @test r.first == ref.first
    @test r.free == ref.free
    return r
end

"""Every size class, overflow and determinism on `backend`."""
function alloc_suite(backend, todev; big = 10^6 + 17)
    rng = Xoshiro(20261124)
    a = AllocationScan(backend, big)
    tile = a.lanes * a.per_lane
    @test tile >= 1
    @testset "n = $n" for n in (0, 1, 2, tile - 1, tile, tile + 1, 3tile + 5, big)
        events, daughters, free = alloc_input(rng, max(n, 1))
        check_alloc(a, todev, events, daughters, free, n)
    end
    @testset "capacity overflow: the longest prefix that fits proceeds" begin
        n = 5tile + 3
        events, daughters, free = alloc_input(rng, n; pe = 0.5, pf = 0.02, dmax = 3)
        r = check_alloc(a, todev, events, daughters, free, n)
        @test r.totals[4] < r.totals[1]            # some events wait
        @test r.totals[5] <= r.totals[3]           # daughters fit the free slots
        # no free slot at all: only events without daughters before the first that wants
        # one proceed
        check_alloc(a, todev, events, daughters, zeros(Bool, n), n)
    end
    @testset "every slot an event, every slot free" begin
        n = 2tile + 1
        check_alloc(a, todev, ones(Bool, n), ones(Int32, n), ones(Bool, n), n)
    end
    @testset "a small capacity" begin
        s = AllocationScan(backend, 3)
        events, daughters, free = Bool[1, 0, 1], Int32[1, 0, 2], Bool[0, 1, 1]
        r = check_alloc(s, todev, events, daughters, free, 3)
        @test r.list == [1] && r.first == [0] && r.free == [2, 3]
    end
    @testset "negative daughters are read as 0" begin
        n = 2tile + 7
        events, daughters, free = alloc_input(rng, n; pe = 0.5, dmin = -3, dmax = 2)
        r = check_alloc(a, todev, events, daughters, free, n)
        @test r.totals[2] == sum(i -> events[i] ? max(daughters[i], 0) : 0, 1:n)
    end
    @testset "$L lanes" for L in unique((1, 2, 5, 8, 64, min(a.lanes, 256), a.lanes))
        s = AllocationScan(backend, 6000, L)
        @test s.lanes == L && cld(6000, L * s.per_lane) <= L * s.per_lane
        for n in (0, 1, L * s.per_lane, L * s.per_lane + 1, 6000)
            events, daughters, free = alloc_input(rng, max(n, 1); pe = 0.3, pf = 0.3)
            check_alloc(s, todev, events, daughters, free, n)
        end
        events, daughters, free = alloc_input(rng, 6000; pe = 0.5, pf = 0.05, dmax = 3)
        check_alloc(s, todev, events, daughters, free, 6000)
    end
    @testset "deterministic across repeated runs" begin
        events, daughters, free = alloc_input(rng, big; pe = 0.3, pf = 0.2)
        r1 = check_alloc(a, todev, events, daughters, free, big)
        r2 = check_alloc(a, todev, events, daughters, free, big)
        @test r1 == r2
    end
    @testset "refusals" begin
        @test_throws ArgumentError AllocationScan(backend, 0)
        @test_throws ArgumentError AllocationScan(backend, Int(typemax(Int32)) + 1)
        @test_throws ArgumentError AllocationScan(backend, 10, 0)
        e, d, f = todev(zeros(Bool, 4)), todev(zeros(Int32, 4)), todev(zeros(Bool, 4))
        @test_throws ArgumentError allocation_scan!(a, e, d, f; n = big + 1)
        @test_throws DimensionMismatch allocation_scan!(a, e, d, f; n = 5)
        # element types other than Bool events and free, Int32 daughters
        @test_throws ArgumentError allocation_scan!(a, todev(zeros(Int32, 4)), d, f; n = 4)
        @test_throws ArgumentError allocation_scan!(a, e, d, todev(zeros(UInt8, 4)); n = 4)
        @test_throws ArgumentError allocation_scan!(a, e, todev(zeros(Int64, 4)), f; n = 4)
    end
    return nothing
end
"""A probed workgroup of `lanes` lanes (the device's largest): every tile sum is right,
the last lane's included."""
function alloc_full_workgroup(backend, todev, lanes)
    rng = Xoshiro(7)
    a = AllocationScan(backend, 10^6 + 17)
    @test a.lanes == lanes
    for n in (lanes, lanes + 1, 3lanes + 5, 10^6 + 17)
        events, daughters, free = alloc_input(rng, n; pe = 0.3)
        r = check_alloc(a, todev, events, daughters, free, n)
        @test r.totals[1] == count(events) && r.totals[3] == count(free)
    end
    return nothing
end
include("shared/export_all.jl")
end

@testitem "allocation scan: the serial reference on the CPU" setup = [
    CP_allocation_scan,
] tags = [:corepotts, :allocation_scan] begin
    alloc_suite(CorePotts.CPU(), identity)
end

@testitem "allocation scan: the serial reference on the device" setup = [
    CP_allocation_scan,
] tags = [:corepotts, :allocation_scan, :gpu, :device, :gpu_only] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        alloc_suite(backend, PottsDevices.device_array)
        if PottsDevices.device_name() == "rocm"
            alloc_full_workgroup(backend, PottsDevices.device_array, 1024)
        end
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end
