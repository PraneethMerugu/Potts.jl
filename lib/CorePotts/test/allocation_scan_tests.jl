# The allocation scan (`src/allocation_scan.jl`): a multi-workgroup reduce-then-scan that
# lists the events without daughters, then the longest prefix of the events with daughters
# that fits, lists the first free slots in ascending order and gives each event its first
# daughter rank. Every case compares with a plain serial reference on random inputs and
# the producer's free words and counts against a recount; rounds of stand-in stages check
# the visited tiles against a reference; negative controls corrupt the counts, the words
# and the daughters.

@testsetup module CP_allocation_scan
using Test, CorePotts, Random
using CorePotts: AllocationScan, allocation_scan!, allocation_allocate!, allocation_count!,
    allocation_args, _alloc_proceeds
using CorePotts.KernelAbstractions: @kernel, @index
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "devices.jl"))

const TMAX = Int(typemax(Int32))

want(events, daughters, i) = events[i] != 0 ? max(Int(daughters[i]), 0) : 0

"""The serial reference: the outputs of the scan over all slots. A fallback event (one that
wants daughters, `fallback[i]`) is listed in the first run, with `first = -(D + 1)` when
its daughter fits and 0 when it waits."""
function alloc_reference(events, daughters, free; fallback = falses(length(events)))
    n = length(events)
    F = count(i -> free[i] != 0, 1:n)
    zero_list, zero_first, list, first, freel = Int32[], Int32[], Int32[], Int32[], Int32[]
    D, taken, waiting = 0, 0, false
    for i in 1:n
        free[i] != 0 && push!(freel, i)
        events[i] != 0 || continue
        d = want(events, daughters, i)
        if d == 0
            push!(zero_list, i)
            push!(zero_first, 0)
        elseif fallback[i]
            fits = !waiting && D + d <= F
            push!(zero_list, i)
            push!(zero_first, fits ? -(D + 1) : 0)
            !fits && !waiting && ((waiting, taken) = (true, D))
        elseif !waiting && D + d <= F
            push!(list, i)
            push!(first, D)
        elseif !waiting
            waiting, taken = true, D
        end
        D += d
    end
    waiting || (taken = D)
    E = count(i -> events[i] != 0, 1:n)
    Dt = min(D, TMAX)
    totals = Int32[E, Dt, F, length(zero_list) + length(list), taken, 0, length(zero_list)]
    # the free list holds the first free slots, as many as the daughters wanted (or all)
    return (;
        list = vcat(zero_list, list), first = vcat(zero_first, first),
        free = freel[1:min(F, Dt)], totals,
    )
end

"""The tiles compaction must visit: those with an event without daughters, with an event
with daughters while the daughters wanted before the tile are at most `F`, or with one of
the first `min(F, D)` free slots."""
function visit_reference(a, events, daughters, free; fallback = falses(length(events)))
    n, T = a.capacity, a.lanes * a.per_lane
    F = count(i -> free[i] != 0, 1:n)
    need = min(F, sum(i -> want(events, daughters, i), 1:n; init = 0))
    D0, F0 = 0, 0
    return map(1:cld(n, T)) do g
        slots = ((g - 1) * T + 1):min(g * T, n)
        z = count(
            i -> events[i] != 0 && (want(events, daughters, i) == 0 || fallback[i]), slots
        )
        w = count(i -> want(events, daughters, i) > 0 && !fallback[i], slots)
        f = count(i -> free[i] != 0, slots)
        v = z > 0 || (w > 0 && D0 <= F) || (f > 0 && F0 < need)
        D0 += sum(i -> want(events, daughters, i), slots; init = 0)
        F0 += f
        Int32(v)
    end
end

"""The scan's outputs, copied to the host."""
function alloc_result(a::AllocationScan)
    totals = Array(a.totals)
    # a corrupted count (a negative control) may report more free slots than the capacity
    m, f = totals[4], clamp(min(totals[3], totals[2]), 0, a.capacity)
    return (;
        list = Array(a.list)[1:m], first = Array(a.first)[1:m],
        free = Array(a.free)[1:f], totals,
    )
end

"""Random slots: free with probability `pf`; an occupied slot holds an event with
probability `pe`, wanting `dmin` to `dmax` daughters."""
function alloc_input(rng, n; pe = 0.1, pf = 0.3, dmin = 0, dmax = 2)
    free = rand(rng, n) .< pf
    events = .!free .& (rand(rng, n) .< pe)
    daughters = Int32.(rand(rng, dmin:dmax, n))
    return collect(events), daughters, collect(free)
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

"""The flags of the slots whose event proceeds: those in the reference's list."""
function proceeds_of(n, list)
    p = zeros(Bool, n)
    p[list] .= true
    return p
end

"""The scan's proceed words against the reference's list, as words and as asked slot by
slot."""
function proceeds_ok(a, list)
    p, w = proceeds_of(a.capacity, list), Array(a.proceed_words)
    return w == pack(p) && all(i -> _alloc_proceeds(w, i) == p[i], 1:a.capacity)
end

"""Recount the free flags of every tile and compare with the producer's counts and
words."""
function tile_counts_ok(a, free)
    n, T, c, f = a.capacity, a.lanes * a.per_lane, Array(a.free_counts), Array(free)
    return all(g -> c[g] == count(f[((g - 1) * T + 1):min(g * T, n)]), 1:cld(n, T)) &&
        Array(a.free_words) == pack(f)
end

"""Run the scan on `a` (device arrays from `todev`) and compare it with the reference;
returns the result."""
function check_alloc(a, todev, events, daughters, free)
    f = todev(free)
    allocation_scan!(a, todev(events), todev(daughters), f)
    @test tile_counts_ok(a, f)
    @test Array(a.event_words) == pack(events)
    r = alloc_result(a)
    ref = alloc_reference(events, daughters, free)
    @test r.totals == ref.totals
    @test r.list == ref.list
    @test r.first == ref.first
    @test r.free == ref.free
    @test proceeds_ok(a, ref.list)
    @test Array(a.sums)[5, :] == visit_reference(a, events, daughters, free)
    return r
end

# a producer with fallback events (its fourth value)
fallback_slot(args, i) = (args.events[i], args.daughters[i], args.free[i], args.fallback[i])

"""Run the scan with fallback events on `a` and compare it with the reference; also checks
the proceed bits (every fallback event proceeds) and the visited tiles."""
function check_fallback(a, todev, events, daughters, free, fallback)
    args = (;
        events = todev(events), daughters = todev(daughters), free = todev(free),
        fallback = todev(fallback),
    )
    allocation_scan!(a, fallback_slot, args)
    r = alloc_result(a)
    ref = alloc_reference(events, daughters, free; fallback)
    @test r == ref
    @test proceeds_ok(a, ref.list)
    @test Array(a.sums)[5, :] == visit_reference(a, events, daughters, free; fallback)
    return r
end

"""Every size class, overflow, status and determinism on `backend`."""
function alloc_suite(backend, todev; big = 10^6 + 17)
    rng = Xoshiro(20261124)
    @testset "the tile of a slot without a division" begin
        for T in (1, 2, 3, 7, 64, 1000, 1024, 4097, 46341, 10^6 + 3, TMAX)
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
        @test r.totals == zeros(Int32, 7)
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
            n == 1 && continue
            # one event and one free slot elsewhere: it proceeds and takes the slot
            j = i % n + 1
            f[j] = true
            r = check_alloc(s, todev, e, d, f)
            @test r.list == [i] && r.free == [j]
            # without daughters it proceeds and takes nothing
            d[i] = 0
            r = check_alloc(s, todev, e, d, f)
            @test r.list == [i] && r.first == [0] && r.totals[5] == 0
        end
    end
    @testset "word boundaries" begin
        # events and free slots at bit 0 and bit 31 of words, and in the last partial word
        for n in (33, 95, 97, 1000, 4096 + 7, 40_000 + 17)
            s = AllocationScan(backend, n)
            e, d, f = zeros(Bool, n), zeros(Int32, n), zeros(Bool, n)
            edges = filter(<=(n), unique!(sort!(vcat(1:32:n, 32:32:n, [n]))))
            e[edges[1:2:end]] .= true
            d[edges] .= Int32(1)
            f[edges[2:2:end]] .= true
            r = check_alloc(s, todev, e, d, f)
            @test !isempty(r.list)
            # the last slot an event, the one before it free
            e .= false
            f .= false
            e[n] = f[n - 1] = true
            d[n] = 1
            r = check_alloc(s, todev, e, d, f)
            @test r.list == [n] && r.free == [n - 1]
        end
    end
    @testset "bits past the capacity are ignored (capacity $n)" for n in (33, 97)
        # the last word holds one slot (an event); every bit past it is set in both words
        s = AllocationScan(backend, n)
        events, daughters, free = alloc_input(rng, n; pe = 0.3)
        events[n], free[n], daughters[n] = true, false, Int32(1)
        ins = (todev(events), todev(daughters), todev(free))
        allocation_count!(s, ins...)
        w = length(s.event_words)
        ones32 = todev(fill(typemax(UInt32) - UInt32(1), 1))
        copyto!(s.event_words, w, todev(fill(typemax(UInt32), 1)), 1, 1)
        copyto!(s.free_words, w, ones32, 1, 1)
        allocation_allocate!(s, ins...)
        @test alloc_result(s) == alloc_reference(events, daughters, free)
        @test Array(s.sums)[5, :] == visit_reference(s, events, daughters, free)
    end
    @testset "one tile" begin
        s = AllocationScan(backend, 50, 64)
        @test size(s.counts, 2) == 1
        events, daughters, free = alloc_input(rng, 50; pe = 0.6)
        check_alloc(s, todev, events, daughters, free)
    end
    @testset "capacity overflow: the longest prefix that fits proceeds" begin
        n = 5 * 1000 + 3
        s = AllocationScan(backend, n)
        events, daughters, free = alloc_input(rng, n; pe = 0.5, pf = 0.02, dmax = 3)
        r = check_alloc(s, todev, events, daughters, free)
        @test r.totals[4] < r.totals[1]            # some events wait
        @test r.totals[5] <= r.totals[3]           # daughters fit the free slots
        # no free slot at all: every event without daughters proceeds, none with
        r = check_alloc(s, todev, events, daughters, zeros(Bool, n))
        @test r.totals[4] == r.totals[7] == count(i -> events[i] && daughters[i] <= 0, 1:n)
        @test r.totals[5] == 0
    end
    @testset "events without daughters after the first that waits" begin
        # slot 1 wants more daughters than there are free slots; every later event
        # without daughters, in every tile, still proceeds, and the later events with
        # daughters wait even when they would fit alone
        for n in (3, 200, 6000, 30_011)
            s = AllocationScan(backend, n)
            e, d, f = zeros(Bool, n), zeros(Int32, n), zeros(Bool, n)
            f[2] = true
            e[1], d[1] = true, Int32(2)
            later = 3:max(1, n ÷ 97):n
            e[later] .= true
            d[later] .= Int32.(isodd.(later))
            r = check_alloc(s, todev, e, d, f)
            @test r.list == filter(iseven, later)
            @test r.totals[4] == r.totals[7] && r.totals[5] == 0
        end
    end
    @testset "the proceed bits at the first that waits" begin
        # two free slots: slot 4 (one daughter) fits, slot 5 (two) is the first that
        # waits, slot 6 (one) waits although it would fit alone, slot 7 (none) proceeds;
        # later events in every tile proceed when they want no daughters
        for n in (7, 200, 6000, 30_011)
            s = AllocationScan(backend, n)
            e, d, f = zeros(Bool, n), zeros(Int32, n), zeros(Bool, n)
            f[2:3] .= true
            e[4:7] .= true
            d[4:7] .= Int32[1, 2, 1, 0]
            later = 8:max(1, n ÷ 97):n
            e[later] .= true
            d[later] .= Int32.(isodd.(later))
            r = check_alloc(s, todev, e, d, f)
            w = Array(s.proceed_words)
            @test _alloc_proceeds(w, 4) && _alloc_proceeds(w, 7)
            @test !_alloc_proceeds(w, 5) && !_alloc_proceeds(w, 6)
            @test filter(i -> _alloc_proceeds(w, i), 1:n) == sort(r.list)
            @test r.totals[5] == 1
        end
    end
    @testset "daughter sums past typemax(Int32)" begin
        # D + d wraps in Int32: the second event must wait, and the sums saturate
        for n in (40, 5000)
            s = AllocationScan(backend, n)
            e, d, f = zeros(Bool, n), zeros(Int32, n), zeros(Bool, n)
            f[(n - 4):n] .= true
            e[1:3] .= true
            d[1:3] = Int32[1, typemax(Int32), typemax(Int32)]
            e[n - 5] = true
            r = check_alloc(s, todev, e, d, f)
            @test r.list == [n - 5, 1] && r.totals[2] == typemax(Int32)
            @test r.totals[5] == 1
        end
    end
    @testset "every slot an event or free (capacity $n)" for n in (2001, 4096)
        s = AllocationScan(backend, n)
        e = collect(isodd.(1:n))
        r = check_alloc(s, todev, e, ones(Int32, n), .!e)
        m = min(count(e), n - count(e))
        @test r.totals[4] == m && r.list == (1:2:n)[1:m] && r.free == (2:2:n)[1:m]
        # every slot an event without daughters
        r = check_alloc(s, todev, ones(Bool, n), zeros(Int32, n), zeros(Bool, n))
        @test r.list == 1:n
    end
    @testset "scarce free slots spread over every tile" begin
        n = 30_011
        events, daughters, free =
            alloc_input(rng, n; pe = 0.3, pf = 0.01, dmin = 1, dmax = 3)
        r = check_alloc(AllocationScan(backend, n), todev, events, daughters, free)
        @test 0 < r.totals[4] < r.totals[1]
    end
    @testset "fallback events (capacity $n)" for n in (3, 200, 6000, 30_011)
        s = AllocationScan(backend, n)
        for (pe, pf) in ((0.3, 0.3), (0.5, 0.02), (0.6, 0.0))
            events, daughters, free = alloc_input(rng, n; pe, pf, dmax = 1)
            fallback = collect(rand(rng, n) .< 0.4)
            r = check_fallback(s, todev, events, daughters, free, fallback)
            # every fallback event is listed, in the first run
            fb = findall(i -> events[i] && daughters[i] > 0 && fallback[i], 1:n)
            @test fb ⊆ r.list[1:r.totals[7]]
        end
        # the first that waits is a fallback event: it is listed without a daughter, later
        # fallback events too, and later events with daughters wait
        e, d, f, fb = zeros(Bool, n), zeros(Int32, n), zeros(Bool, n), zeros(Bool, n)
        n >= 3 || continue
        f[1] = true
        e[2:3] .= true
        d[2:3] .= 1
        fb[3] = true
        later = 4:max(1, n ÷ 97):n
        e[later] .= true
        d[later] .= 1
        fb[later] .= isodd.(later)
        r = check_fallback(s, todev, e, d, f, fb)
        @test r.totals[5] == 1 && r.list[1] == 3 && r.first[1] == 0
        @test all(iszero, r.first[1:r.totals[7]])
        # a fallback event that fits takes its daughter (`first = -(D + 1)`)
        f[1] = false
        e[2] = false
        f[2] = true
        r = check_fallback(s, todev, e, d, f, fb)
        @test r.list[1] == 3 && r.first[1] == -1 && r.free[1] == 2
    end
    @testset "a small capacity" begin
        s = AllocationScan(backend, 3)
        events, daughters, free = Bool[1, 0, 1], Int32[2, 0, 0], Bool[0, 1, 0]
        r = check_alloc(s, todev, events, daughters, free)
        @test r.list == [3] && r.first == [0] && r.free == [2] && r.totals[5] == 0
    end
    @testset "negative daughters are read as 0" begin
        n = 2007
        events, daughters, free = alloc_input(rng, n; pe = 0.5, dmin = -3, dmax = 2)
        r = check_alloc(AllocationScan(backend, n), todev, events, daughters, free)
        @test r.totals[2] == sum(i -> events[i] ? max(daughters[i], 0) : 0, 1:n)
    end
    @testset "$L lanes" for L in unique((1, 2, 5, 8, 64, min(a.lanes, 256), a.lanes))
        # one lane only on a device: the CPU refuses it (KernelAbstractions.jl#996)
        L < CorePotts._min_lanes(backend) && continue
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
    # producer lanes below a word: a word's bits are merged from several lanes
    @testset "$L lanes, producer up to $C" for L in (1, 2, 5), C in (2, 7, 64, 256)
        (C < L || L < CorePotts._min_lanes(backend)) && continue
        for n in (1, 2, 33, 100, 6000)
            s = AllocationScan(backend, n, L, C, C)
            T = s.lanes * s.per_lane
            @test L <= s.count_lanes <= C && s.count_lanes * s.count_per_lane >= T
            @test s.count_per_lane in (1, 2, 4, 8, 16) || s.count_per_lane % 32 == 0
            @test T > C || s.count_per_lane == 1
            events, daughters, free = alloc_input(rng, n; pe = 0.3, pf = 0.3)
            check_alloc(s, todev, events, daughters, free)
        end
        s = AllocationScan(backend, 100, L, C, C)
        alloc_rounds(backend, todev, s, 3, rng)
    end
    @testset "rounds of stand-in stages, capacity $n" for n in (1, 77, 5003, 20_000)
        # probed with the trigger and arguments of the rounds' types
        z(T) = todev(zeros(T, 1))
        args = (; src = z(Int32), src_d = z(Int32), src_f = z(Bool), codes = z(Int32))
        s = AllocationScan(backend, n; producer = (stand_in_trigger, args))
        alloc_rounds(backend, todev, s, 12, rng)
    end
    @testset "deterministic across repeated runs" begin
        events, daughters, free = alloc_input(rng, big; pe = 0.3, pf = 0.2)
        r1 = check_alloc(a, todev, events, daughters, free)
        r2 = check_alloc(a, todev, events, daughters, free)
        @test r1 == r2
    end
    @testset "refusals" begin
        @test_throws ArgumentError AllocationScan(backend, 0)
        @test_throws ArgumentError AllocationScan(backend, TMAX)
        @test_throws ArgumentError AllocationScan(backend, 10, 0)
        @test_throws ArgumentError AllocationScan(backend, 10, 4, 8, 2)
        # a barrier kernel in a workgroup of one work item is refused on the CPU (PoCL,
        # KernelAbstractions.jl#996)
        if CorePotts._min_lanes(backend) > 1
            @test_throws "KernelAbstractions.jl#996" AllocationScan(backend, 10, 1)
        end
        s = AllocationScan(backend, 4)
        e, d, f = todev(zeros(Bool, 4)), todev(zeros(Int32, 4)), todev(zeros(Bool, 4))
        @test_throws DimensionMismatch allocation_scan!(a, e, d, f)
        @test_throws DimensionMismatch allocation_count!(a, e, d, f)
        # element types other than Bool events and free, Int32 daughters
        @test_throws ArgumentError allocation_scan!(s, todev(zeros(Int32, 4)), d, f)
        @test_throws ArgumentError allocation_scan!(s, e, todev(zeros(Int64, 4)), f)
        @test_throws ArgumentError allocation_scan!(s, e, d, todev(zeros(UInt8, 4)))
    end
    return nothing
end

# Stand-in stages as the lifecycle's stages will run: a trigger (the producer's function)
# that stores event codes, among them negative ones, and reads the free flags, a placement
# that fills the allocated free slots, a removal that frees slots.
function stand_in_trigger(args, i)
    c = args.src[i]
    args.codes[i] = c
    return c, args.src_d[i], args.src_f[i]
end
@kernel function _stand_in_place!(free, freel, taken)
    k = @index(Global, Linear)
    k <= taken && (free[freel[k]] = false)
end
@kernel function _stand_in_remove!(free, slots)
    k = @index(Global, Linear)
    free[slots[k]] = true
end

"""Set tile `g`'s count `which` (`:events`, `:with_daughters` or `:free`) of `a` to `v`
on the device."""
function set_count!(a, which, g, v)
    if which === :free
        c = Array(a.free_counts)
        c[g] = v
        copyto!(a.free_counts, c)
    else
        c = Array(a.counts)
        c[which === :events ? 1 : 3, g] = v
        copyto!(a.counts, c)
    end
    return nothing
end

"""Event codes for `events`: nonzero, some negative."""
codes_of(rng, events) =
    Int32[e ? rand(rng, Int32[1, 2, 3, -5, typemin(Int32)]) : Int32(0) for e in events]

"""One trigger launch for `events`, `daughters` and the free flags `fd` on the device,
with the arguments converted once when `convert`; checks the stored event codes and
returns the trigger's arguments and those of the launches."""
function trigger!(a, todev, codes, rng, events, daughters, fd; convert = false)
    c = codes_of(rng, events)
    args = (; src = todev(c), src_d = todev(daughters), src_f = fd, codes)
    launch = convert ? allocation_args(a, args) : args
    allocation_count!(a, stand_in_trigger, launch)
    @test Array(codes) == c
    return args, launch
end

"""`rounds` rounds of trigger, allocation, placement and removal over the capacity of `a`,
each checked against the reference, the visited tiles against the reference visit set and
the free counts against a recount; then corrupted counts as negative controls."""
function alloc_rounds(backend, todev, a, rounds, rng)
    n, T = a.capacity, a.lanes * a.per_lane
    tiles = cld(n, T)
    free = rand(rng, n) .< 0.3
    fd, codes = todev(free), todev(zeros(Int32, n))
    events, daughters = zeros(Bool, n), zeros(Int32, n)
    for round in 1:rounds
        pe = rand(rng, (0.0, 0.01, 0.2, 0.6))
        events = collect(.!free .& (rand(rng, n) .< pe))
        daughters = Int32.(rand(rng, -1:3, n))
        # every other round launches with the arguments converted once
        args, launch = trigger!(
            a, todev, codes, rng, events, daughters, fd; convert = iseven(round)
        )
        @test tile_counts_ok(a, fd)
        # compaction calls the trigger again at the event slots: the same codes are stored
        allocation_allocate!(a, stand_in_trigger, launch)
        @test Array(codes) == Array(args.src)
        r = alloc_result(a)
        ref = alloc_reference(events, daughters, free)
        @test r == ref
        # the proceed bits of the last round are cleared by this round's count
        @test proceeds_ok(a, ref.list)
        visits = Array(a.sums)[5, :]
        @test visits == visit_reference(a, events, daughters, free)
        # a quiet round: compaction visits no tile
        pe == 0 && @test all(iszero, visits)
        taken = Int(r.totals[5])
        place! = _stand_in_place!(backend)
        taken > 0 && place!(fd, a.free, taken; ndrange = taken)
        free[ref.free[1:taken]] .= false
        occupied = findall(!, free)
        gone = Int32.(occupied[rand(rng, length(occupied)) .< 0.05])
        if !isempty(gone)
            _stand_in_remove!(backend)(fd, todev(gone); ndrange = length(gone))
            free[gone] .= true
        end
        @test Array(fd) == free
    end
    g = cld(tiles, 2)
    slots = min(g * T, n) - (g - 1) * T
    # negative controls. A count out of range sets the status: nothing proceeds, no tile
    # is visited, and the result differs from the reference. The count's launch ran the
    # spine, so it runs again on the edited count.
    events = collect(.!free .& (rand(rng, n) .< 0.3))
    daughters = Int32.(rand(rng, 0:2, n))
    ref = alloc_reference(events, daughters, free)
    for (which, v) in (
            (:events, slots + 1), (:free, slots + 1), (:free, -1), (:with_daughters, -1),
            (:with_daughters, slots + 1),
        )
        args, _ = trigger!(a, todev, codes, rng, events, daughters, fd)
        set_count!(a, which, g, Int32(v))
        CorePotts._alloc_spine_launch!(a)
        allocation_allocate!(a, stand_in_trigger, args)
        r = alloc_result(a)
        @test r.totals[6] == 1 && r.totals[4] == 0 && r.totals[5] == 0
        @test r != ref
        @test all(iszero, Array(a.sums)[5, :])
        @test all(iszero, Array(a.proceed_words))
    end
    word_controls(backend, todev, a, free)
    return nothing
end

"""A round on `a` in which `corrupt!(daughters)` edits the scan's words, or the daughters
input (on the device), after counting: the status is set. Slot 1 holds an event that
wants one daughter (and is free when `slot1`), and slot 2 is free, so compaction visits
and walks tile 1 unless a count is out of range."""
function word_control(corrupt!::F, backend, todev, a, free; slot1 = false) where {F}
    n, T = a.capacity, a.lanes * a.per_lane
    f = copy(free)
    f[1] = slot1
    n > 1 && (f[2] = true)
    e = zeros(Bool, n)
    d = zeros(Int32, n)
    e[1], d[1] = true, Int32(1)
    ins = (todev(e), todev(d), todev(f))
    allocation_count!(a, ins...)
    corrupt!(ins[2])
    allocation_allocate!(a, ins...)
    totals = Array(a.totals)
    @test totals[6] == 1
    # a count in range passes the spine: compaction visited tile 1 and caught the words
    c = Array(a.free_counts)[1]
    0 <= c <= min(T, n) && @test Array(a.sums)[5, 1] == 1
    return nothing
end

"""Negative controls on the free words and the daughters: a free bit set after counting,
an event on a free slot, and a producer that is not pure within the round (daughters
changed between the count and compaction) each set the status."""
function word_controls(backend, todev, a, free)
    # a stale free bit: slot 1's bit set with no count
    word_control(backend, todev, a, free) do _
        w = Array(a.free_words)
        w[1] |= UInt32(1)
        copyto!(a.free_words, w)
    end
    # an event on a free slot: the words and counts agree, but the bits overlap
    word_control(_ -> nothing, backend, todev, a, free; slot1 = true)
    # the producer is not pure within the round: compaction reads other daughters than the
    # count did, more, and none (the event then counts as one without daughters)
    for v in (Int32(2), Int32(0))
        spoil!(d) = copyto!(d, 1, todev(Int32[v]), 1, 1)
        word_control(spoil!, backend, todev, a, free)
    end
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
    # `Array`, not `identity`: a kernel argument must be a bits type on PoCL (KA 0.10), so
    # a `BitVector` input reaches the kernels as a `Vector{Bool}`, as a device copy does
    alloc_suite(CorePotts.CPU(), Array)
end

@testitem "KA#996 canary: the code after a barrier runs twice in a one-item workgroup" tags = [
    :corepotts, :allocation_scan,
] begin
    using KernelAbstractions: KernelAbstractions as KA, @kernel, @index, @synchronize
    # The upstream reproducer (KernelAbstractions.jl#996, pocl/pocl#2418) on the CPU
    # backend (PoCL): with one work item per workgroup, the add after the barrier runs
    # twice. A PoCL with the fix (pocl#2419) makes the broken test pass, and the 2 lanes
    # of the scan and the walk (`_min_lanes`) can then be revisited. The kernel stores
    # `Int` values into an `Int32` array, as upstream's does: the checked conversions
    # branch, and with `Int32` literals (no branch) PoCL 7.2.3 gives the right result.
    @kernel function after_barrier!(a)
        i = @index(Global, Linear)
        a[i] = 10
        @synchronize
        a[i] += 1
    end
    launched(n, wg) = (a = zeros(Int32, n); after_barrier!(KA.CPU(), wg)(a; ndrange = n); a)
    @test_broken launched(3, 1) == fill(Int32(11), 3)
    @test launched(4, 2) == fill(Int32(11), 4)       # 2 work items per workgroup: correct
end

@testitem "allocation scan: the CPU runs 2 lanes" setup = [
    CP_allocation_scan,
] tags = [:corepotts, :allocation_scan] begin
    # PoCL runs the code after a barrier twice in a workgroup of one work item
    # (KernelAbstractions.jl#996): the CPU gave the scan one lane. It takes exactly 2 lanes
    # there at every capacity, more than the tile's words at the smallest, and its results
    # are the serial reference's, over several rounds.
    backend = CorePotts.CPU()
    rng = Xoshiro(20261215)
    @test CorePotts._min_lanes(backend) == 2
    big = AllocationScan(backend, 100_000)
    @test big.lanes == 2 && big.count_lanes == 2
    @testset "capacity $n" for n in (1, 2, 31, 32, 33)
        s = AllocationScan(backend, n)
        @test s.lanes == 2 && s.count_lanes == 2
        for (pe, pf) in ((0.3, 0.3), (1.0, 0.0), (0.5, 0.5), (0.0, 1.0))
            events, daughters, free = alloc_input(rng, n; pe, pf, dmax = 3)
            check_alloc(s, Array, events, daughters, free)
        end
        alloc_rounds(backend, Array, s, 4, rng)
    end
end

@testitem "allocation scan: a deep copy runs on its own buffers" setup = [
    CP_allocation_scan,
] tags = [:corepotts, :allocation_scan] begin
    # On the CPU the scan's converted arguments are pointers to its buffers (KA 0.10): a
    # deep copy converts them again from its own buffers.
    rng = Xoshiro(20261216)
    n = 3000
    a = AllocationScan(CorePotts.CPU(), n)
    check_alloc(a, identity, alloc_input(rng, n; pe = 0.3, pf = 0.3)...)
    r0 = alloc_result(a)
    e, d, f = alloc_input(rng, n; pe = 0.5, pf = 0.2)
    c = deepcopy(a)
    check_alloc(c, identity, e, d, f)               # the copy's results, in its buffers
    @test alloc_result(c) != r0
    @test alloc_result(a) == r0                     # the original's are kept
    # negative control: Base's `deepcopy` alone keeps the original's converted arguments,
    # and the copy's round writes the original's buffers
    raw = invoke(Base.deepcopy_internal, Tuple{Any, IdDict}, a, IdDict())
    allocation_scan!(raw, e, d, f)
    @test alloc_result(a) == alloc_result(c)
end

@testitem "allocation scan: no allocation of ours on the launch paths" setup = [
    CP_allocation_scan,
] tags = [:corepotts, :allocation_scan] begin
    using AllocCheck: check_allocs
    # Every launch path on the CPU backend. An allocation counts as ours when the innermost
    # frame of its backtrace outside Base is in CorePotts' source; those in
    # KernelAbstractions' launch and in Base's task scheduler (the `@sync` of a launch,
    # whose frames AllocCheck may collapse into "multiple call sites") do not count.
    a = AllocationScan(CorePotts.CPU(), 1000)
    e, d, f = zeros(Bool, 1000), zeros(Int32, 1000), zeros(Bool, 1000)
    args = (; src = zeros(Int32, 1000), src_d = d, src_f = f, codes = zeros(Int32, 1000))
    src = joinpath("CorePotts", "src")
    function ours(alloc)
        for sf in alloc.backtrace
            file = string(sf.file)
            (sf.file === :unknown || startswith(file, "./")) && continue
            return occursin(src, file)
        end
        return false
    end
    for (fn, types) in (
            (allocation_allocate!, typeof.((a, e, d, f))),
            (allocation_allocate!, typeof.((a, stand_in_trigger, args))),
            (allocation_count!, typeof.((a, e, d, f))),
            (allocation_count!, typeof.((a, stand_in_trigger, args))),
            (allocation_scan!, typeof.((a, e, d, f))),
            (allocation_scan!, typeof.((a, stand_in_trigger, args))),
            (CorePotts._alloc_spine_launch!, (typeof(a),)),
            (CorePotts._alloc_compact_launch!, typeof.((a, stand_in_trigger, args))),
        )
        @test isempty(filter(ours, check_allocs(fn, types)))
    end
    # negative control: the constructor allocates the buffers, and the rule sees it
    control = check_allocs(AllocationScan, typeof.((CorePotts.CPU(), 1)))
    @test !isempty(filter(ours, control))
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
