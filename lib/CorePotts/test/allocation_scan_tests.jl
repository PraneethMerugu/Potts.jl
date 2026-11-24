# The allocation scan (`src/allocation_scan.jl`): a multi-workgroup reduce-then-scan that
# lists events in slot order, lists the first free slots in ascending order and gives each
# event its first daughter rank, with the longest prefix of events that fits proceeding.
# Every case compares with a plain serial reference on random inputs; rounds of stand-in
# stages check the free words and counts kept per tile against a recount and the visited
# tiles against a reference.

@testsetup module CP_allocation_scan
using Test, CorePotts, Random
using CorePotts: AllocationScan, allocation_scan!, allocation_allocate!, allocation_count!,
    allocation_rebuild!
using CorePotts.KernelAbstractions: @kernel, @index, @localmem, @synchronize
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "devices.jl"))

want(events, daughters, i) = events[i] != 0 ? max(Int(daughters[i]), 0) : 0

"""The serial reference: the outputs of the scan over all slots."""
function alloc_reference(events, daughters, free)
    n = length(events)
    F = count(i -> free[i] != 0, 1:n)
    list, first, freel = Int32[], Int32[], Int32[]
    taken, waiting = 0, false
    for i in 1:n
        free[i] != 0 && push!(freel, i)
        events[i] != 0 || continue
        if !waiting && taken + want(events, daughters, i) <= F
            push!(list, i)
            push!(first, taken)
            taken += want(events, daughters, i)
        else
            waiting = true
        end
    end
    D = sum(i -> want(events, daughters, i), 1:n; init = 0)
    totals = Int32[count(i -> events[i] != 0, 1:n), D, F, length(list), taken, 0]
    # the free list holds the first free slots, as many as the daughters wanted (or all)
    return (; list, first, free = freel[1:min(F, D)], totals)
end

"""The tiles compaction must visit: those with an event before the first that does not
fit, or with one of the first `min(F, D)` free slots."""
function visit_reference(a, events, daughters, free)
    n, T = a.capacity, a.lanes * a.per_lane
    F = count(i -> free[i] != 0, 1:n)
    need = min(F, sum(i -> want(events, daughters, i), 1:n; init = 0))
    D0, F0 = 0, 0
    return map(1:cld(n, T)) do g
        slots = ((g - 1) * T + 1):min(g * T, n)
        e = count(i -> events[i] != 0, slots)
        f = count(i -> free[i] != 0, slots)
        v = (e > 0 && D0 <= F) || (f > 0 && F0 < need)
        D0 += sum(i -> want(events, daughters, i), slots; init = 0)
        F0 += f
        Int32(v)
    end
end

"""The scan's outputs, copied to the host."""
function alloc_result(a::AllocationScan)
    totals = Array(a.totals)
    m, f = totals[4], min(totals[3], totals[2])
    return (;
        list = Array(a.list)[1:m], first = Array(a.first)[1:m],
        free = Array(a.free)[1:max(f, 0)], totals,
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

"""Flags packed into 32-bit words: slot `i` is bit `(i - 1) % 32` of word
`(i - 1) ÷ 32 + 1`."""
function pack(flags)
    w = zeros(UInt32, cld(length(flags), 32))
    for i in eachindex(flags)
        flags[i] != 0 && (w[(i - 1) ÷ 32 + 1] |= UInt32(1) << ((i - 1) % 32))
    end
    return w
end

"""Recount the free flags of every tile and compare with the scan's kept counts and
words."""
function tile_counts_ok(a, free)
    n, T, c, f = a.capacity, a.lanes * a.per_lane, Array(a.free_counts), Array(free)
    return all(g -> c[g] == count(f[((g - 1) * T + 1):min(g * T, n)]), 1:cld(n, T)) &&
        Array(a.free_words) == pack(f)
end

"""Rebuild the free slots, run the scan on `a` (device arrays from `todev`) and compare
it with the reference; returns the result."""
function check_alloc(a, todev, events, daughters, free)
    f = todev(free)
    allocation_rebuild!(a, f)
    @test tile_counts_ok(a, f)
    allocation_scan!(a, todev(events), todev(daughters))
    @test Array(a.event_words) == pack(events)
    r = alloc_result(a)
    ref = alloc_reference(events, daughters, free)
    @test r.totals == ref.totals
    @test r.list == ref.list
    @test r.first == ref.first
    @test r.free == ref.free
    @test Array(a.sums)[4, :] == visit_reference(a, events, daughters, free)
    return r
end

"""Every size class, overflow, status and determinism on `backend`."""
function alloc_suite(backend, todev; big = 10^6 + 17)
    rng = Xoshiro(20261124)
    @testset "the tile of a slot without a division" begin
        for T in (1, 2, 3, 7, 64, 1000, 1024, 4097, 46341, 10^6 + 3, Int(typemax(Int32)))
            m = CorePotts._TileMap(T)
            for i in Int32[1, 2, T % Int32, (T + 1) % Int32, typemax(Int32)]
                i >= 1 && @test CorePotts._alloc_tile(i, m) == (i - 1) ÷ T + 1
            end
            @test all(
                i -> CorePotts._alloc_tile(i, m) == (i - 1) ÷ T + 1,
                rand(rng, Int32(1):typemax(Int32), 1000)
            )
        end
    end
    a = AllocationScan(backend, big)
    tile = a.lanes * a.per_lane
    @test tile >= 1
    @testset "capacity $n" for n in
        (1, 2, 3, 31, 32, 33, 63, 64, 65, 100, 4097, 30_011, big)
        s = n == big ? a : AllocationScan(backend, n)
        events, daughters, free = alloc_input(rng, n)
        check_alloc(s, todev, events, daughters, free)
    end
    @testset "no event and no free slot" begin
        s = AllocationScan(backend, 3000)
        r = check_alloc(s, todev, zeros(Bool, 3000), zeros(Int32, 3000), zeros(Bool, 3000))
        @test r.totals == zeros(Int32, 6)
    end
    @testset "one item" begin
        for (n, i) in ((1, 1), (5000, 1), (5000, 32), (5000, 33), (5000, 5000))
            s = AllocationScan(backend, n)
            e, d, f = zeros(Bool, n), zeros(Int32, n), zeros(Bool, n)
            e[i] = true
            d[i] = 1
            # one event and no free slot: it waits
            r = check_alloc(s, todev, e, d, f)
            @test r.totals[4] == 0
            # one event and one free slot (itself): it proceeds and takes the slot
            f[i] = true
            r = check_alloc(s, todev, e, d, f)
            @test r.list == [i] && r.free == [i]
        end
    end
    @testset "word boundaries" begin
        # events and free slots at bit 0 and bit 31 of words, and in the last partial word
        for n in (33, 95, 97, 1000, 4096 + 7, 40_000 + 17)
            s = AllocationScan(backend, n)
            e, d, f = zeros(Bool, n), zeros(Int32, n), zeros(Bool, n)
            edges = filter(<=(n), sort!(vcat(1:32:n, 32:32:n, [n])))
            e[edges[1:2:end]] .= true
            d[edges] .= Int32(2)
            f[edges[2:2:end]] .= true
            r = check_alloc(s, todev, e, d, f)
            @test !isempty(r.list)
            # the last slot alone
            e .= false
            f .= false
            e[n] = f[n] = true
            d[n] = 1
            r = check_alloc(s, todev, e, d, f)
            @test r.list == [n] && r.free == [n]
        end
    end
    @testset "bits past the capacity are ignored (capacity $n)" for n in (33, 97)
        # the last word holds one slot (an event, free); every bit past it is set
        s = AllocationScan(backend, n)
        events, daughters, free = alloc_input(rng, n; pe = 0.3)
        events[n] = free[n] = true
        daughters[n] = Int32(1)
        dd = todev(daughters)
        allocation_rebuild!(s, todev(free))
        allocation_count!(s, todev(events), dd)
        w = length(s.event_words)
        ones32 = todev(fill(typemax(UInt32), 1))
        copyto!(s.event_words, w, ones32, 1, 1)
        copyto!(s.free_words, w, ones32, 1, 1)
        allocation_allocate!(s, dd)
        @test alloc_result(s) == alloc_reference(events, daughters, free)
        @test Array(s.sums)[4, :] == visit_reference(s, events, daughters, free)
    end
    @testset "one tile" begin
        s = AllocationScan(backend, 50, 64)
        @test size(s.counts, 2) == 1
        events, daughters, free = alloc_input(rng, 50; pe = 0.4)
        check_alloc(s, todev, events, daughters, free)
    end
    @testset "capacity overflow: the longest prefix that fits proceeds" begin
        n = 5 * 1000 + 3
        s = AllocationScan(backend, n)
        events, daughters, free = alloc_input(rng, n; pe = 0.5, pf = 0.02, dmax = 3)
        r = check_alloc(s, todev, events, daughters, free)
        @test r.totals[4] < r.totals[1]            # some events wait
        @test r.totals[5] <= r.totals[3]           # daughters fit the free slots
        # no free slot at all: only events without daughters before the first that wants
        # one proceed
        check_alloc(s, todev, events, daughters, zeros(Bool, n))
    end
    @testset "every slot an event, every slot free (capacity $n)" for n in (2001, 4096)
        r = check_alloc(
            AllocationScan(backend, n), todev, ones(Bool, n), ones(Int32, n),
            ones(Bool, n)
        )
        @test r.list == 1:n && r.free == 1:n
    end
    @testset "scarce free slots spread over every tile" begin
        n = 30_011
        events, daughters, free =
            alloc_input(rng, n; pe = 0.3, pf = 0.01, dmin = 1, dmax = 3)
        r = check_alloc(AllocationScan(backend, n), todev, events, daughters, free)
        @test 0 < r.totals[4] < r.totals[1]
    end
    @testset "a small capacity" begin
        s = AllocationScan(backend, 3)
        events, daughters, free = Bool[1, 0, 1], Int32[1, 0, 2], Bool[0, 1, 1]
        r = check_alloc(s, todev, events, daughters, free)
        @test r.list == [1] && r.first == [0] && r.free == [2, 3]
    end
    @testset "negative daughters are read as 0" begin
        n = 2007
        events, daughters, free = alloc_input(rng, n; pe = 0.5, dmin = -3, dmax = 2)
        r = check_alloc(AllocationScan(backend, n), todev, events, daughters, free)
        @test r.totals[2] == sum(i -> events[i] ? max(daughters[i], 0) : 0, 1:n)
    end
    @testset "$L lanes" for L in unique((1, 2, 5, 8, 64, min(a.lanes, 256), a.lanes))
        for n in (1, 2, 6000)
            s = AllocationScan(backend, n, L)
            @test s.lanes == L && s.per_lane % 32 == 0
            @test cld(n, L * s.per_lane) <= L * s.spine_per_lane
            events, daughters, free = alloc_input(rng, n; pe = 0.3, pf = 0.3)
            check_alloc(s, todev, events, daughters, free)
        end
        s = AllocationScan(backend, 6000, L)
        events, daughters, free = alloc_input(rng, 6000; pe = 0.5, pf = 0.05, dmax = 3)
        check_alloc(s, todev, events, daughters, free)
        alloc_rounds(backend, todev, s, 4, rng)
    end
    @testset "rounds of stand-in stages, capacity $n" for n in (1, 77, 5003, 20_000)
        alloc_rounds(backend, todev, AllocationScan(backend, n), 12, rng)
    end
    @testset "deterministic across repeated runs" begin
        events, daughters, free = alloc_input(rng, big; pe = 0.3, pf = 0.2)
        r1 = check_alloc(a, todev, events, daughters, free)
        r2 = check_alloc(a, todev, events, daughters, free)
        @test r1 == r2
    end
    @testset "refusals" begin
        @test_throws ArgumentError AllocationScan(backend, 0)
        @test_throws ArgumentError AllocationScan(backend, Int(typemax(Int32)) + 1)
        @test_throws ArgumentError AllocationScan(backend, 10, 0)
        s = AllocationScan(backend, 4)
        e, d, f = todev(zeros(Bool, 4)), todev(zeros(Int32, 4)), todev(zeros(Bool, 4))
        @test_throws DimensionMismatch allocation_scan!(a, e, d)
        @test_throws DimensionMismatch allocation_allocate!(a, d)
        @test_throws DimensionMismatch allocation_rebuild!(a, f)
        # element types other than Bool events and free, Int32 daughters
        @test_throws ArgumentError allocation_scan!(s, todev(zeros(Int32, 4)), d)
        @test_throws ArgumentError allocation_scan!(s, e, todev(zeros(Int64, 4)))
        @test_throws ArgumentError allocation_allocate!(s, todev(zeros(Int64, 4)))
        @test_throws ArgumentError allocation_rebuild!(s, todev(zeros(UInt8, 4)))
    end
    return nothing
end

# Stand-in stages that call the scan's device helpers as the lifecycle's stages will: a
# trigger in the scan's tile shape that sets events and stores its tile counts, a
# placement that fills the allocated free slots, a removal that frees slots.
@kernel function _stand_in_trigger!(
        events, daughters, words, counts, src_e, src_d, n, tiles, K, steps, L, ::Val{M}
    ) where {M}
    lds = @localmem Int32 (M, 2, 2)
    g = @index(Group, Linear)
    t = @index(Local, Linear)
    for i in CorePotts._lane_slots(g, t, K, n, L)
        events[i] = src_e[i]
        daughters[i] = src_d[i]
    end
    s = CorePotts._alloc_lane_events!(words, events, daughters, g, t, K ÷ 32, n, L)
    CorePotts._lds_set!(lds, t, 1, s)
    @synchronize
    for k in 1:steps
        tk = @index(Local, Linear)
        CorePotts._lane_scan_step!(lds, tk, k, Val(2))
        @synchronize
    end
    CorePotts._alloc_tile_counts!(
        counts, lds, @index(Group, Linear), @index(Local, Linear), steps, L, tiles
    )
end
@kernel function _stand_in_place!(free, free_slots, freel, taken)
    k = @index(Global, Linear)
    if k <= taken
        s = freel[k]
        free[s] = false
        CorePotts._alloc_slot_filled!(free_slots, s)
    end
end
@kernel function _stand_in_remove!(free, free_slots, slots)
    k = @index(Global, Linear)
    s = slots[k]
    free[s] = true
    CorePotts._alloc_slot_freed!(free_slots, s)
end

"""Set tile `g`'s count `which` (`:events` or `:free`) of `a` to `v` on the device."""
function set_count!(a, which, g, v)
    if which === :events
        c = Array(a.counts)
        c[1, g] = v
        copyto!(a.counts, c)
    else
        c = Array(a.free_counts)
        c[g] = v
        copyto!(a.free_counts, c)
    end
    return nothing
end

"""`rounds` rounds of trigger, allocation, placement and removal over the capacity of `a`,
each checked against the reference, the visited tiles against the reference visit set and
the free counts against a recount; then corrupted counts as negative controls."""
function alloc_rounds(backend, todev, a, rounds, rng)
    n, T, L = a.capacity, a.lanes * a.per_lane, a.lanes
    tiles = cld(n, T)
    free = rand(rng, n) .< 0.3
    fd, ed, dd = todev(free), todev(zeros(Bool, n)), todev(zeros(Int32, n))
    allocation_rebuild!(a, fd)
    @test tile_counts_ok(a, fd)
    trigger! = _stand_in_trigger!(backend)
    events, daughters = zeros(Bool, n), zeros(Int32, n)
    for _ in 1:rounds
        pe = rand(rng, (0.0, 0.01, 0.2, 0.6))
        events, daughters, _ = alloc_input(rng, n; pe, dmin = -1, dmax = 3)
        trigger!(
            ed, dd, a.event_words, a.counts, todev(events), todev(daughters), n, tiles,
            a.per_lane, a.steps, L, a.bound; ndrange = tiles * L, workgroupsize = L
        )
        allocation_allocate!(a, dd)
        r = alloc_result(a)
        ref = alloc_reference(events, daughters, free)
        @test r == ref
        visits = Array(a.sums)[4, :]
        @test visits == visit_reference(a, events, daughters, free)
        # a quiet round: compaction visits no tile
        pe == 0 && @test all(iszero, visits)
        taken = Int(r.totals[5])
        place! = _stand_in_place!(backend)
        fs = CorePotts._alloc_free_slots(a)
        taken > 0 && place!(fd, fs, a.free, taken; ndrange = taken)
        free[ref.free[1:taken]] .= false
        occupied = findall(!, free)
        gone = Int32.(occupied[rand(rng, length(occupied)) .< 0.05])
        if !isempty(gone)
            _stand_in_remove!(backend)(fd, fs, todev(gone); ndrange = length(gone))
            free[gone] .= true
        end
        @test Array(fd) == free
        @test tile_counts_ok(a, fd)
    end
    # negative controls. One wrong free count is caught by the recount; a rebuild repairs
    # it.
    g = cld(tiles, 2)
    slots = min(g * T, n) - (g - 1) * T
    set_count!(a, :free, g, Array(a.free_counts)[g] + Int32(1))
    @test !tile_counts_ok(a, fd)
    allocation_rebuild!(a, fd)
    @test tile_counts_ok(a, fd)
    # A count out of range (above the tile's slots, or negative) sets the status: nothing
    # proceeds, no tile is visited, and the result differs from the reference.
    ref = alloc_reference(events, daughters, free)
    for (which, v) in ((:events, slots + 1), (:free, slots + 1), (:free, -1))
        trigger!(
            ed, dd, a.event_words, a.counts, todev(events), todev(daughters), n, tiles,
            a.per_lane, a.steps, L, a.bound; ndrange = tiles * L, workgroupsize = L
        )
        set_count!(a, which, g, Int32(v))
        allocation_allocate!(a, dd)
        r = alloc_result(a)
        @test r.totals[6] == 1 && r.totals[4] == 0 && r.totals[5] == 0
        @test r != ref
        @test all(iszero, Array(a.sums)[4, :])
        allocation_rebuild!(a, fd)
    end
    word_controls(backend, todev, a, events, daughters, free)
    return nothing
end

"""A round on `a` after `corrupt!(fd)` edits the free slots on the device: the status is
set. Slot 1 is occupied and its tile holds an event, so compaction visits tile 1 unless a
count is out of range."""
function word_control(corrupt!::F, backend, todev, a, events, daughters, free) where {F}
    n, T = a.capacity, a.lanes * a.per_lane
    f = copy(free)
    f[1] = false
    e, d = copy(events), copy(daughters)
    e[1] = true
    d[1] = Int32(1)
    fd = todev(f)
    allocation_rebuild!(a, fd)
    corrupt!(fd)
    @test !tile_counts_ok(a, fd)
    allocation_scan!(a, todev(e), todev(d))
    totals = Array(a.totals)
    @test totals[6] == 1
    # a count in range passes the spine: compaction visited tile 1 and caught the words
    c = Array(a.free_counts)[1]
    0 <= c <= min(T, n) && @test Array(a.sums)[4, 1] == 1
    return nothing
end

"""Negative controls on the free words: a slot freed twice, a slot filled while not free
and a stale free bit each set the status."""
function word_controls(backend, todev, a, events, daughters, free)
    fs = CorePotts._alloc_free_slots(a)
    # freed twice: the atomic `or` sets the bit once, the count rises twice
    word_control(backend, todev, a, events, daughters, free) do fd
        _stand_in_remove!(backend)(fd, fs, todev(Int32[1, 1]); ndrange = 2)
    end
    # filled while not free: the bit stays clear, the count falls
    word_control(backend, todev, a, events, daughters, free) do fd
        _stand_in_place!(backend)(fd, fs, todev(Int32[1]), 1; ndrange = 1)
    end
    # a stale free bit: slot 1's bit set with no count
    word_control(backend, todev, a, events, daughters, free) do fd
        w = Array(a.free_words)
        w[1] |= UInt32(1)
        copyto!(a.free_words, w)
    end
    allocation_rebuild!(a, todev(free))
    return nothing
end

"""A probed workgroup of `lanes` lanes (the device's largest): every tile sum is right,
the last lane's included."""
function alloc_full_workgroup(backend, todev, lanes)
    rng = Xoshiro(7)
    for n in (lanes, lanes + 1, 3lanes + 5, 10^6 + 17)
        a = AllocationScan(backend, n)
        n >= 10^6 && @test a.lanes == lanes
        events, daughters, free = alloc_input(rng, n; pe = 0.3)
        r = check_alloc(a, todev, events, daughters, free)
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
