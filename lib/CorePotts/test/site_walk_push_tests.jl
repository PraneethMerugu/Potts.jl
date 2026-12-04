# The site walk's target push (`_walk_lane_push!` in `src/site_walk.jl`): each walked entry
# with a record target pushes itself onto its target's list and sets the status for a
# target that breaks the rules. The first push onto a target swaps out `top = 0`, which is
# no entry: the push must not read `code[0]` then. An eager `&`/`|` read it under
# `@inbounds` (silent without `--check-bounds=yes`, a BoundsError with it; main CI run
# 47294729088). The probe vector below records every out-of-range read even under
# `@inbounds`, so these items catch the regression with any bounds-check setting.

@testsetup module CP_site_walk_push
using Test, CorePotts
using CorePotts: _walk_lane_push!, _WALK_STATUS, _WALK_EVENTS, _ALLOC_LISTED,
    _ALLOC_NO_DAUGHTERS

"""A vector of `Int32` that records each index it is read at outside `1:length` and reads
0 there. Its `getindex` has no `@boundscheck`, so `@inbounds` does not hide the read."""
struct ProbeVector <: AbstractVector{Int32}
    v::Vector{Int32}
    bad::Vector{Int}
end
ProbeVector(v) = ProbeVector(Vector{Int32}(v), Int[])
Base.size(a::ProbeVector) = size(a.v)
Base.IndexStyle(::Type{ProbeVector}) = IndexLinear()
function Base.getindex(a::ProbeVector, i::Integer)
    checkbounds(Bool, a.v, i) && return a.v[i]
    push!(a.bad, Int(i))
    return Int32(0)
end

"""The buffers of one round with the walked entries `1:m` (`m = length(codes)`) over
`length(volume)` cell slots, all in the list's first run: entry `k` stores the record
target code `codes[k]` (`-t`: add to `t`, `t`: set `t`) and takes the daughter
`daughters[k]` (0: none); slot `q` holds `volume[q]` sites. No cell is walked (`proceed`
is empty) and there are no pieces, so `org` is not read. `probe` makes `tg.code` a
`ProbeVector`."""
function push_round(codes, daughters, volume; lanes = 1, probe = true)
    m, cap = length(codes), length(volume)
    stotals = zeros(Int32, 7)
    stotals[_ALLOC_LISTED] = m
    stotals[_ALLOC_NO_DAUGHTERS] = m
    # the first run encodes a daughter as `first[k] = -r`, with `free[r]` the daughter
    first, free = zeros(Int32, cap), zeros(Int32, cap)
    r = 0
    for (k, d) in pairs(daughters)
        d == 0 && continue
        r += 1
        free[r], first[k] = d, -r
    end
    wtot = zeros(Int32, 3)
    wtot[_WALK_EVENTS] = m
    p = (;
        stotals, wtot, L = lanes, first, free, volume = Vector{Int32}(volume),
        pieces = Int32[], proceed = zeros(UInt32, cld(cap, 32)),
        event_of = zeros(Int32, cap),
    )
    code = vcat(Vector{Int32}(codes), zeros(Int32, cap - m))
    tg = (;
        code = probe ? ProbeVector(code) : code, top = zeros(Int32, cap),
        next = zeros(Int32, cap), lead = zeros(Bool, cap),
    )
    return p, tg
end

"""Runs the push on every lane, in lane order; returns the round's status (0: valid)."""
function push_all!(p, tg)
    for t in 1:p.L
        _walk_lane_push!(tg, p, false, t)
    end
    return Int(p.wtot[_WALK_STATUS])
end

"""The out-of-range reads of `tg.code` (none for a plain vector)."""
bad_reads(tg) = tg.code isa ProbeVector ? tg.code.bad : Int[]

export ProbeVector, push_round, push_all!, bad_reads
end

@testitem "site walk push: a first push reads no entry 0" setup = [
    CP_site_walk_push,
] tags = [:corepotts, :site_walk] begin
    # with the probe, and with a plain vector (a BoundsError under --check-bounds=yes)
    for probe in (true, false), lanes in (1, 2)
        # a set into an empty slot without a daughter: the target's list is empty, so
        # top swaps out 0 and entry 1 leads
        p, tg = push_round([5], [0], zeros(Int32, 6); lanes, probe)
        @test push_all!(p, tg) == 0
        @test isempty(bad_reads(tg))
        @test tg.top[5] == 1 && tg.next[1] == 0 && tg.lead[1]
        # a set into the event's own daughter
        p, tg = push_round([4], [4], zeros(Int32, 6); lanes, probe)
        @test push_all!(p, tg) == 0
        @test isempty(bad_reads(tg)) && tg.top[4] == 1 && tg.lead[1]
        # an add to a live cell
        p, tg = push_round([-3], [0], Int32[0, 0, 9, 0, 0, 0]; lanes, probe)
        @test push_all!(p, tg) == 0
        @test isempty(bad_reads(tg)) && tg.top[3] == 1 && tg.lead[1]
        # the medium (code 0) pushes nothing
        p, tg = push_round([0, -3], [0, 0], Int32[0, 0, 9, 0, 0, 0]; lanes, probe)
        @test push_all!(p, tg) == 0
        @test isempty(bad_reads(tg)) && tg.top == Int32[0, 0, 2, 0, 0, 0]
        @test tg.lead == [false, true, false, false, false, false]
        # two adds to one live cell are valid: entry 2 reads entry 1's code, in range
        p, tg = push_round([-3, -3], [0, 0], Int32[0, 0, 9, 0, 0, 0]; lanes, probe)
        @test push_all!(p, tg) == 0
        @test isempty(bad_reads(tg))
        @test tg.top[3] == 2 && tg.next[1:2] == Int32[0, 1] && tg.lead[1:2] == [true, false]
    end
end

@testitem "site walk push: negative controls set the status" setup = [
    CP_site_walk_push,
] tags = [:corepotts, :site_walk] begin
    vol = Int32[0, 0, 9, 0, 0, 0]
    for probe in (true, false), lanes in (1, 2)
        # each entry alone is valid: an add to live cell 3, a set into daughter 3 (a unit
        # fixture: the volume is not that of a free slot, so only the pair is wrong)
        for (codes, ds) in (([-3], [0]), ([3], [3]))
            p, tg = push_round(codes, ds, vol; lanes, probe)
            @test push_all!(p, tg) == 0
        end
        # two events on one target unless both add: the second sets (`code > 0`), or the
        # first did (`code[prev] > 0`)
        for (codes, ds) in (([-3, 3], [0, 3]), ([3, -3], [3, 0]))
            p, tg = push_round(codes, ds, vol; lanes, probe)
            @test push_all!(p, tg) == 1
            @test isempty(bad_reads(tg))
            @test tg.top[3] == 2 && tg.lead[1:2] == [true, false]
        end
        # a target that breaks the rules (`_walk_code!` stored typemin)
        p, tg = push_round([typemin(Int32)], [0], vol; lanes, probe)
        @test push_all!(p, tg) == 1
        @test all(iszero, tg.top)
        # an add to a dead cell, a set into a live slot that is not the daughter
        for codes in ([-4], [3])
            p, tg = push_round(codes, [0], vol; lanes, probe)
            @test push_all!(p, tg) == 1
            @test isempty(bad_reads(tg))
        end
    end
    # the probe sees an out-of-range read under @inbounds, as in the eager form before
    # the fix: on a first push (`prev == 0`) it read code[0]
    probe = ProbeVector(Int32[-3, 3])
    prev, code = Int32(0), Int32(-3)
    eager = (prev != Int32(0)) & ((code > Int32(0)) | (@inbounds(probe[prev]) > 0))
    @test !eager && probe.bad == [0]
end
