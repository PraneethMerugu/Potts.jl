# The lifecycle pipeline (`src/lifecycle_pipeline.jl`): division, removal and kind
# transition through the allocation scan and the site walk. Random models under frozen
# dynamics (only the lifecycle changes σ) step one MCS at a time; after every MCS the
# state must equal a serial host reference of the same rules in cell-id order
# (`shared/lifecycle_reference.jl`): ids, serials, generations, σ, kinds, columns, links
# and every tracker, and the statistics. The trackers are also recounted from σ after
# every MCS. The models cover rule-carrying events, `before`, `release`, links, `every`, a
# daughter kind of 64 (outside the contact counts' kinds, inside the surface), a walk
# bound small enough that events wait for their regions, and pieces columns (face and
# full adjacency) of cells in many pieces; on the CPU and on a device. Other models add
# Euler columns, a float surface over a weighted relation, contact counts over a weighted
# relation (each pair counts once) in integer and float columns, and an `Int16` or `Int64`
# ownership (in the pipeline alone: the sweeps take an `Int32` ownership). Float trackers
# equal the reference to a tolerance: the walk rounds each round's change once. Negative
# controls: a corrupted tracker fails the recount, a reference whose `divide!` runs before
# the trackers are folded differs from the pipeline, so does one that counts the pieces by
# the other adjacency, and a wrong Euler element rule in the walk fails the reference.

@testsetup module CP_lifecycle_pipeline
using Test, CorePotts, Random
using CorePotts: volume_delta, EVENT_REMOVE, EVENT_NONE, EVENT_DIVIDE, EVENT_TRANSITION,
    init_moments, empty_links, add_link!, with_capacity, ContactCounts, ContactCount
using CorePotts: RNGKey, draw, uniform, stream_id, cell_entity, coordinates, min_image,
    in_domain, recompute_contact_count, recompute_surface, LifecyclePipeline, NEXT_BIRTH,
    ruled_event, transitioning, recompute_euler
using SciMLBase: init, step!
include("shared/gg_model.jl")
include("shared/lifecycle.jl")
include("shared/lifecycle_reference.jl")
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "devices.jl"))

# a cell's draw in MCS `mcs` (stream `s`), keyed by its id and generation
cell_draw(st, key, mcs, c, s) = uniform(
    Float32, draw(key, mcs, cell_entity(c, st.cell.generation[c]), s)[1]
)
# the streams, hashed on the host: device code cannot read a string
const PL_EVENT = stream_id("pl.event")
const PL_DAUGHTER = stream_id("pl.daughter")
# the volume energy alone: the dynamics are frozen, and a kind of 64 has no contact energy
function pl_delta_H(st, p, prop, ctx)
    return volume_delta(st.cell.volume, prop, (v, c) -> p.λ * (v - p.V0)^2)
end

# events of every kind, with `rates`: removal, division, transitioning division,
# transition (in Float32, the draws' type: device code holds no Float64)
function pl_trigger(rates)
    r = map(Float32, rates)
    return function (st, p, ctx, key, mcs, c)
        x = cell_draw(st, key, mcs, c, PL_EVENT)
        v = st.cell.volume[c]
        x < r[1] && return EVENT_REMOVE
        v >= 4 || return EVENT_NONE
        x < r[1] + r[2] && return EVENT_DIVIDE
        x < r[1] + r[2] + r[3] && return transitioning(EVENT_DIVIDE)
        x < r[1] + r[2] + r[3] + r[4] && return EVENT_TRANSITION
        return EVENT_NONE
    end
end
pl_kind(st, p, ctx, key, mcs, c) = Int32(st.cell.kind[c] % 3 + 1)
# with rule-carrying events the kind hook also gets the rule index
pl_kind(st, p, ctx, key, mcs, c, rule) = pl_kind(st, p, ctx, key, mcs, c)
function pl_daughter_kind(st, p, ctx, key, mcs, c, k)
    return cell_draw(st, key, mcs, c, PL_DAUGHTER) < 0.5f0 ? k : Int32(k % 3 + 1)
end
# `divide!` reads the split's trackers: the daughter's volume and, with pieces columns,
# the daughter's pieces
function pl_divide!(st, p, ctx, key, mcs, parent, daughter)
    st.cell.target[parent] = st.cell.volume[parent]
    st.cell.target[daughter] = st.cell.volume[daughter]
    k = haskey(st.cell, :pieces_full) ? Int32(16) * st.cell.pieces_full[daughter] : Int32(0)
    haskey(st.cell, :pieces) && (k += st.cell.pieces[daughter])
    st.cell.tag[daughter] = st.cell.tag[parent] + Int32(1) + k
    return nothing
end

# The rich lifecycle: rule-carrying events (rule 1, or rule 2 when the cell holds a
# reference), `before` (the cell's age), `release` (references to dead cells), links and
# `every = 2`. Rule 2's daughter has kind 64.
function pl_rich_trigger(rates)
    r = map(Float32, rates)
    return function (st, p, ctx, key, mcs, c)
        x = cell_draw(st, key, mcs, c, PL_EVENT)
        # `release` ran first: the reference is to a live cell or 0
        i = st.cell.partner[c] == 0 ? Int32(1) : Int32(2)
        v = st.cell.volume[c]
        x < r[1] && st.cell.age[c] > 2 && return ruled_event(EVENT_REMOVE, i)
        x < r[1] && return EVENT_NONE
        v >= 4 || return x < 0.5f0 ? ruled_event(EVENT_NONE, i) : EVENT_NONE
        x < r[1] + r[2] && return ruled_event(EVENT_DIVIDE, i)
        x < r[1] + r[2] + r[3] && return ruled_event(transitioning(EVENT_DIVIDE), i)
        x < r[1] + r[2] + r[3] + r[4] && return ruled_event(EVENT_TRANSITION, i)
        # a rule's value without an event
        x < 0.9f0 && return ruled_event(EVENT_NONE, i)
        return EVENT_NONE
    end
end
function pl_before(st, p, ctx, key, mcs, c)
    st.cell.volume[c] > 0 && (st.cell.age[c] += Int32(1))
    return nothing
end
function pl_release(st, c)
    b = st.cell.partner[c]
    b != 0 && st.cell.volume[b] == 0 && (st.cell.partner[c] = Int32(0))
    return nothing
end
pl_rich_daughter_kind(st, p, ctx, key, mcs, c, k, i) = i == 2 ? Int32(64) : k
# the daughter refers to its parent; rule 1 links them
function pl_rich_divide!(st, p, ctx, key, mcs, parent, daughter, i)
    st.cell.target[daughter] = st.cell.volume[daughter]
    st.cell.age[daughter] = Int32(0)
    st.cell.partner[daughter] = parent
    i == 1 && pl_link!(st.cell.links, parent, daughter)
    return nothing
end
# a link between `a` and `b` in the first empty entries of their rows (none when a row is
# full)
function pl_link!(L, a, b)
    qa, qb = 0, 0
    for q in 1:size(L, 1)
        qa == 0 && L[q, a] == 0 && (qa = q)
        qb == 0 && L[q, b] == 0 && (qb = q)
    end
    if qa > 0 && qb > 0
        L[qa, a] = b
        L[qb, b] = a
    end
    return nothing
end

# a random ownership: Voronoi cells of `n` seeds, with medium at a fraction of the sites
# and a fraction `scatter` of the sites given to a random cell (cells in many pieces)
function pl_ownership(rng, lat, n, medium; scatter = 0.0)
    seeds = [Tuple(rand(rng, 1:lat.dims[q]) for q in 1:ndims(lat)) for _ in 1:n]
    σ = zeros(Int32, lat.dims)
    for i in eachindex(σ)
        rand(rng) < medium && continue
        x = coordinates(lat, i)
        σ[i] = argmin(c -> sum(abs2, min_image(lat, x, seeds[c])), 1:n)
        rand(rng) < scatter && (σ[i] = rand(rng, 1:n))
    end
    return σ
end

"""A random model on `lat`: `n` cells, `spare` free slots, the rates `r`, a surface and
two contact counts, a birth counter, `frozen` sites of kind 3 when `frozen`, floats of type
`T`. `rich`: the rich lifecycle, with random references and links. The surface has type
`S` over relation `srel`, the first contact count is over `crel` and the second has type
`C`; `euler` adds both Euler columns, of type `E`; the ownership has type `O`. `pieces`:
the pieces columns of `:face` and `:full` adjacency; `scatter`: the fraction of sites
given to a random cell; `moments`: the moment trackers."""
function pl_problem(
        rng, lat; n, spare, r, frozen = false, normal = AlongMinorAxis(), T = Float64,
        rich = false, S = Int32, srel = Moore(1), crel = Moore(1), C = Int32, euler = false,
        O = Int32, E = Int32, pieces = (), scatter = 0.0, moments = true,
        remove = nothing
    )
    σ = pl_ownership(rng, lat, n, 0.15; scatter)
    used = sort!(unique(filter(>(0), vec(σ))))
    remap = zeros(Int32, n)
    remap[used] .= 1:length(used)
    σ .= map(c -> c == 0 ? Int32(0) : remap[c], σ)
    m = length(used)
    kinds = rand(rng, Int32(1):Int32(3), m)
    cap = m + spare
    masks = (UInt64(0b0011), UInt64(0b1100))
    cell = merge(
        moments ? init_moments(σ, lat, m) : (;),
        (;
            surface = recompute_surface(σ, lat, relation(srel, lat), m; T = S),
            n_a = recompute_contact_count(σ, kinds, lat, crel, masks[1], m),
            n_b = recompute_contact_count(
                σ, kinds, lat, VonNeumann(1), masks[2], m; T = C
            ),
            target = T.(1:m), tag = zeros(Int32, m), birth = Int64.(1:m),
        ),
        pieces_columns(σ, lat, m, pieces)
    )
    euler && (
        cell = merge(
            cell, (;
                euler = E.(recompute_euler(σ, lat, Val(:face), m)),
                euler_full = E.(recompute_euler(σ, lat, Val(:full), m)),
            )
        )
    )
    if rich
        links = empty_links(3, m)
        for _ in 1:m
            add_link!(links, rand(rng, 1:m), rand(rng, 1:m))
        end
        refs = (; age = zeros(Int32, m), partner = rand(rng, Int32(0):Int32(m), m))
        cell = merge(cell, links, refs)
    end
    st0 = with_capacity(
        initial_state(σ, kinds; cell, model = (; NEXT_BIRTH => Int64[m + 1])), cap
    )
    st = CPMState(O.(st0.ownership), st0.cell; st0.site, st0.model, st0.history)
    lc = if rich
        Lifecycle(
            pl_rich_trigger(r); kind = pl_kind, daughter_kind = pl_rich_daughter_kind,
            divide! = pl_rich_divide!, normal, rules = true, before = pl_before,
            release = pl_release, every = 2
        )
    else
        Lifecycle(
            pl_trigger(r); kind = pl_kind, daughter_kind = pl_daughter_kind,
            divide! = pl_divide!, normal, remove
        )
    end
    f = CPMFunction(
        pl_delta_H; commit! = gg_commit!, temperature = gg_temperature,
        constraint = frozen_dynamics, lifecycle = lc,
        sys = frozen ? FrozenKind(3) : nothing
    )
    cc = ContactCounts(
        (
            ContactCount(:n_a, crel, masks[1]),
            ContactCount(:n_b, VonNeumann(1), masks[2]),
        )
    )
    kw = frozen ? (; frozen = fk_mask(st, 3)) : (;)
    return PottsProblem(
        f, st, lat, (0, 1000), gg_params(T); relations = (;
            surface = srel,
            contact_counts = cc,
        ), seed = rand(rng, 1:(10^6)), kw...
    )
end

host(u) = (;
    ownership = Array(u.ownership), cell = map(Array, u.cell), model = map(Array, u.model),
)

# a tracker column against its recount: floats to a tolerance (the walk rounds each
# round's change once), integers exactly
tracker_eq(a, b) = eltype(a) <: AbstractFloat ? isapprox(a, b; rtol = 1.0e-5) : a == b
const PL_TRACKED = (:surface, :n_a, :n_b)

"""Whether state `u` equals the reference `ref`: the float trackers to a tolerance
(`tracker_eq`), everything else exactly."""
function pl_same(u, ref)
    (u.ownership == ref.ownership && u.model == ref.model) || return false
    keys(u.cell) == keys(ref.cell) || return false
    return all(keys(u.cell)) do k
        a, b = getfield(u.cell, k), getfield(ref.cell, k)
        k in PL_TRACKED ? tracker_eq(a, b) : a == b
    end
end

"""The trackers of state `u` against a recount from its σ: the volume, the surface (every
other owner, whatever its kind), the contact counts (kinds 0 to 63), the Euler columns,
the moments (when kept) about each cell's own anchor (centered) and the pieces
columns."""
function recount_ok(u, lat, ctx)
    σ, cell = u.ownership, u.cell
    pieces_recount_ok(cell, σ, lat) || return false
    cap = length(cell.kind)
    vol = zeros(Int32, cap)
    foreach(c -> c > 0 && (vol[c] += 1), σ)
    vol == cell.volume || return false
    S = recompute_surface(σ, lat, ctx.surface, cap; T = eltype(cell.surface))
    tracker_eq(cell.surface, S) || return false
    cc = CorePotts._contact_counts(ctx)
    for (x, col) in zip(cc.counts, CorePotts._count_columns(u, cc))
        R = recompute_contact_count(σ, cell.kind, lat, x.relation, x.mask, cap)
        tracker_eq(col, R) || return false
    end
    for (k, adj) in ((:euler, Val(:face)), (:euler_full, Val(:full)))
        haskey(cell, k) || continue
        getfield(cell, k) == recompute_euler(σ, lat, adj, cap) || return false
    end
    haskey(cell, :m1) || return true
    N = ndims(lat)
    m1 = zeros(Int64, size(cell.m1))
    m2 = zeros(Int64, size(cell.m2))
    for i in eachindex(σ)
        c = σ[i]
        c == 0 && continue
        a = ntuple(q -> Int(cell.anchor[q, c]), N)
        CorePotts._accumulate!(m1, m2, c, min_image(lat, coordinates(lat, i), a), 1)
    end
    return m1 == cell.m1 && m2 == cell.m2
end

"""Step `prob` for `rounds` MCS, comparing every MCS with the reference (`divide_first`:
the reference's `divide!` runs before its trackers are recounted; `swap`: the reference
counts the pieces by the other adjacency; both negative controls).
Returns `(; same, recount, stats, rstats)`: all MCS equal, all recounts exact, the
integrator's statistics and the reference's."""
function pl_compare(
        prob, rounds; alg = SequentialCPM(), divide_first = false, swap = false,
        backend = CorePotts.CPU()
    )
    integ = init(prob, alg; save_start = false, save_everystep = false, backend)
    D = integ.lcache.device
    D isa LifecyclePipeline || error("the model is outside the pipeline's slice")
    lc, ctx, lat = integ.f.lifecycle, integ.ctx, integ.ctx.lattice
    T = eltype(D.rec.normal)
    refresh = CorePotts._lc_refresh(integ.f.sys, ctx.mobility)
    rs = (; divisions = 0, deferred = 0, transitions = 0, removals = 0)
    same, recount = true, true
    for _ in 1:rounds
        ref = deepcopy(host(integ.state))
        fz = refresh === nothing ? nothing : copy(Array(refresh.frozen))
        mcs = Int(integ.t)
        k = reference_round!(
            ref, lc, integ.p, ctx, integ.key, mcs, T;
            frozen = fz, fkinds = refresh === nothing ? () : refresh.kinds, divide_first,
            swap
        )
        rs = map(+, rs, k)
        step!(integ)
        u = host(integ.state)
        same &= pl_same(u, ref)
        fz === nothing || (same &= Array(refresh.frozen) == fz)
        recount &= recount_ok(u, lat, ctx)
    end
    # a read point: a device's counts reach `integ.stats` here
    current_state(integ)
    s = integ.stats.lifecycle
    stats = (; s.divisions, s.deferred, s.transitions, s.removals)
    return (; same, recount, stats, rstats = rs, integ)
end

"""Run the lifecycle of `prob` (without a frozen mask) alone for `rounds` MCS through a
pipeline whose walk takes fewer than `items` items per round, comparing every MCS with
the reference under the same bound. Returns `(; same, recount, counts, rcounts, regions,
invalid)`: the pipeline's counts and the reference's, the events that waited for their
regions and the invalid rounds."""
function pl_bounded(prob, rounds, items)
    integ = init(prob, SequentialCPM(); save_start = false, save_everystep = false)
    lc, ctx, p, key, st = integ.f.lifecycle, integ.ctx, integ.p, integ.key, integ.state
    D = LifecyclePipeline(CorePotts.CPU(), st, lc, p, ctx, key, nothing; items)
    T = eltype(D.rec.normal)
    rs = (; divisions = 0, deferred = 0, transitions = 0, removals = 0)
    same, recount = true, true
    for mcs in 1:rounds
        ref = deepcopy(host(st))
        rs = map(+, rs, reference_round!(ref, lc, p, ctx, key, mcs, T; items))
        CorePotts._run_pipeline!(D, lc, st, p, ctx, key, mcs, CorePotts.CPU(), nothing)
        u = host(st)
        same &= pl_same(u, ref)
        recount &= recount_ok(u, ctx.lattice, ctx)
    end
    acc = Int.(D.dv.acc)
    I = CorePotts
    counts = (;
        divisions = acc[I._ACC_DIVISIONS], deferred = acc[I._ACC_DEFERRED],
        transitions = acc[I._ACC_TRANSITIONS], removals = acc[I._ACC_REMOVALS],
    )
    regions, invalid = acc[I._ACC_REGIONS], acc[I._ACC_INVALID]
    return (; same, recount, counts, rcounts = rs, regions, invalid)
end
include("shared/export_all.jl")
end

@testitem "lifecycle pipeline: random models equal the serial reference" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle] begin
    rng = Xoshiro(2024)
    cases = (
        (Lattice((36, 36)), 24, 6, (0.03, 0.2, 0.05, 0.05)),
        (
            Lattice((40, 28); boundary = (Periodic(), Closed())), 30, 2,
            (0.05, 0.3, 0.1, 0.05),
        ),
        (Lattice((12, 12, 10)), 16, 3, (0.04, 0.25, 0.05, 0.05)),
    )
    for (lat, n, spare, r) in cases, frozen in (false, true),
            normal in (AlongMinorAxis(), RandomPlane())
        prob = pl_problem(rng, lat; n, spare, r, frozen, normal)
        res = pl_compare(prob, 12)
        @test res.same
        @test res.recount
        @test res.stats == res.rstats
        @test res.stats.divisions > 0 && res.stats.deferred > 0
    end
end

@testitem "lifecycle pipeline: one-word capacities on the CPU equal the reference" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle] begin
    # A capacity of at most 32 slots is one word of the allocation scan. On the CPU (PoCL)
    # it gave the scan and the walk workgroups of one work item, where the code after a
    # barrier runs twice (KernelAbstractions.jl#996). They take at least 2 lanes there,
    # and the divisions, waits, removals and transitions equal the serial reference.
    rng = Xoshiro(20261215)
    cases = (
        (Lattice((24, 24)), 10, 2, (0.1, 0.3, 0.05, 0.05)),       # capacity 12
        (Lattice((20, 18)), 6, 26, (0.2, 0.3, 0.0, 0.05)),         # capacity 32
        # 3D: cells well under half a period, so each moment has one minimal image
        (Lattice((12, 12, 10)), 16, 3, (0.04, 0.25, 0.05, 0.05)),   # capacity ≤ 19
    )
    for (lat, n, spare, r) in cases
        prob = pl_problem(rng, lat; n, spare, r)
        res = pl_compare(prob, 12)
        D = res.integ.lcache.device
        @test D.scan.capacity <= 32
        @test D.scan.lanes >= 2 && D.scan.count_lanes >= 2 && D.walk.lanes >= 2
        @test res.same
        @test res.recount
        @test res.stats == res.rstats
        @test res.stats.divisions > 0
    end
end

@testitem "lifecycle pipeline: removals and transitions without moment trackers" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle] begin
    rng = Xoshiro(2026)
    # removal, division, transitioning division, transition
    r = (0.05, 0.0, 0.0, 0.2)
    cases = (
        Lattice((36, 36)), Lattice((40, 28); boundary = (Periodic(), Closed())),
        Lattice((12, 12, 10)),
    )
    for lat in cases, frozen in (false, true), rich in (false, true)
        prob = pl_problem(rng, lat; n = 24, spare = 4, r, frozen, rich, moments = false)
        @test !haskey(prob.u0.cell, :m1)
        res = pl_compare(prob, 10)
        @test res.same
        @test res.recount
        @test res.stats == res.rstats
        @test res.stats.removals > 0 && res.stats.transitions > 0
        @test res.stats.divisions == 0
    end
    # a division needs the moments: dropped on the device, thrown at the next read point
    prob = pl_problem(
        rng, Lattice((36, 36)); n = 24, spare = 6, r = (0.0, 0.5, 0.0, 0.0),
        moments = false
    )
    integ = init(prob, SequentialCPM(); save_start = false, save_everystep = false)
    @test integ.lcache.device isa LifecyclePipeline
    err = @test_throws ArgumentError begin
        foreach(_ -> step!(integ), 1:3)
        current_state(integ)
    end
    @test err.value isa ArgumentError && occursin("moment trackers", err.value.msg)
end

@testitem "lifecycle pipeline: Int64 site indices equal the serial reference" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle] begin
    # the width of a lattice of 2³¹ − 1 sites or more, on small lattices: every site index
    # and count of the walk in Int64, its atomic sums in paired 32-bit words
    rng = Xoshiro(2032)
    r = (0.04, 0.25, 0.05, 0.05)
    cases = (
        (Lattice((36, 36)), 24, 6),
        (Lattice((12, 12, 10); boundary = Periodic()), 16, 3),
    )
    wide_sites() do
        # divisions with moments, with and without a frozen mask (its counters)
        for (lat, n, spare) in cases, frozen in (false, true)
            res = pl_compare(pl_problem(rng, lat; n, spare, r, frozen), 12)
            @test wide_walk(res.integ.lcache.device.walk)
            @test eltype(res.integ.lcache.device.dv.mcnt) === Int64
            @test res.same && res.recount && res.stats == res.rstats
            @test res.stats.divisions > 0 && res.stats.deferred > 0
        end
        # removals and transitions without moment trackers
        for (lat, n, spare) in cases
            prob = pl_problem(
                rng, lat; n, spare, r = (0.05, 0.0, 0.0, 0.2), rich = true, moments = false
            )
            res = pl_compare(prob, 10)
            @test wide_walk(res.integ.lcache.device.walk)
            @test res.same && res.recount && res.stats == res.rstats
            @test res.stats.removals > 0 && res.stats.transitions > 0
        end
        # the labeling: pieces columns of cells in many pieces
        hex = Lattice((30, 30); geometry = Hexagonal())
        for (lat, n, spare) in ((hex, 24, 6), cases...)
            prob = pl_problem(
                rng, lat; n, spare, r, pieces = (:face, :full), scatter = 0.05
            )
            res = pl_compare(prob, 12)
            @test eltype(res.integ.lcache.device.walk.buffers.pieces[1].lab) === Int64
            @test res.same && res.recount && res.stats == res.rstats
            @test any(>(1), host(res.integ.state).cell.pieces)
        end
        # Euler columns (Int64 partials) and contact counts over a weighted relation
        w = Weighted(Moore(1), o -> 1 / sqrt(sum(abs2, o)))
        for (lat, n, spare) in cases
            prob = pl_problem(
                rng, lat; n, spare, r, frozen = true, euler = true, srel = w, crel = w,
                S = Float64, C = Float32
            )
            res = pl_compare(prob, 12)
            @test res.integ.lcache.device.walk.buffers.peu isa CorePotts._PairedArray
            @test res.same && res.recount && res.stats == res.rstats
        end
        # a walk bound of a few cells' regions: the longest prefix that fits is walked
        prob = pl_problem(rng, Lattice((36, 36)); n = 24, spare = 12, r)
        res = pl_bounded(prob, 12, 300)
        @test res.same && res.recount && res.counts == res.rcounts
        @test res.regions > 0 && res.invalid == 0
    end
end

@testitem "lifecycle pipeline: rules, before, release, links, every, kind 64" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle] begin
    rng = Xoshiro(11)
    cases = (
        (Lattice((36, 36)), 24, 6, (0.05, 0.2, 0.05, 0.05)),
        (Lattice((12, 12, 10)), 16, 3, (0.05, 0.25, 0.05, 0.05)),
    )
    for (lat, n, spare, r) in cases, frozen in (false, true)
        prob = pl_problem(rng, lat; n, spare, r, frozen, rich = true)
        res = pl_compare(prob, 16)
        @test res.same
        @test res.recount
        @test res.stats == res.rstats
        @test res.stats.divisions > 0 && res.stats.deferred > 0
        u = host(res.integ.state)
        # rule 2 gave daughters of kind 64, and rule 1 links
        @test Int32(64) in u.cell.kind[u.cell.volume .> 0]
        @test any(c -> link_count(u.cell, c) > 0, findall(>(0), u.cell.volume))
    end
end

@testitem "lifecycle pipeline: events wait when their regions do not fit" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle] begin
    # a walk bound of a few cells' regions: each round walks the longest prefix of its
    # list that fits, and the rest wait (deferred, not an error)
    rng = Xoshiro(19)
    lat = Lattice((36, 36))
    for rich in (false, true), items in (150, 400)
        prob = pl_problem(rng, lat; n = 24, spare = 12, r = (0.05, 0.3, 0.05, 0.05), rich)
        res = pl_bounded(prob, 12, items)
        @test res.same
        @test res.recount
        @test res.counts == res.rcounts
        @test res.regions > 0 && res.invalid == 0
        @test res.counts.divisions > 0
    end
end

@testitem "lifecycle pipeline: the event log records every daughter" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle] begin
    # D-350, D-373: each daughter is one record of its MCS with a live parent's serial, and
    # each round takes at most as many daughters as it has events (`taken ≤ E`). Removals
    # and transitions are events without daughters: they count in the bound, not the log
    rng = Xoshiro(2041)
    for lat in (Lattice((36, 36)), Lattice((12, 12, 10))), rich in (false, true)
        prob = pl_problem(rng, lat; n = 24, spare = 8, r = (0.05, 0.3, 0.05, 0.1), rich)
        res = log_rounds(prob, 12)
        @test res.complete && res.parents && res.contract
        @test res.lost == 0 && !isempty(res.records)
        # no walk bound: every daughter taken is walked, so no serial is skipped
        @test res.gaps == 0
        # a log of `capacity` rows holds any round (E ≤ the cells) and drains before the
        # rounds that could fill it: the records are the same
        cap = length(prob.u0.cell.kind)
        small = log_rounds(prob, 12; log_rows = cap)
        @test small.complete && small.contract && small.lost == 0 && small.gaps == 0
        @test small.drains > res.drains && small.records == res.records
    end
    # a walk bound of a few cells' regions: a listed division past the walked prefix waits
    # with its daughter taken, so its serial is skipped and its row is a hole. The records
    # are still exactly the walked daughters
    for rich in (false, true), items in (150, 400)
        prob = pl_problem(
            rng, Lattice((36, 36)); n = 24, spare = 12, r = (0.05, 0.3, 0.05, 0.05), rich
        )
        res = log_rounds(prob, 12; items)
        @test res.complete && res.parents && res.contract && res.lost == 0
        @test res.deferred > 0 && res.gaps > 0
    end
    # events without daughters write no records
    prob = pl_problem(rng, Lattice((36, 36)); n = 24, spare = 8, r = (0.1, 0.0, 0.0, 0.2))
    res = log_rounds(prob, 8)
    @test res.events > 0 && isempty(res.records) && res.complete && res.lost == 0
    # negative control: a log of one row loses the records past it, counts them, and the
    # log of such a run is refused
    prob = pl_problem(rng, Lattice((36, 36)); n = 24, spare = 8, r = (0.0, 0.5, 0.0, 0.0))
    res = log_rounds(prob, 4; log_rows = 1)
    @test res.lost > 0 && !res.complete && res.contract
    err = try
        CorePotts._division_log(res.records, (; lifecycle = (; log_lost = res.lost)))
    catch e
        e
    end
    # an internal invariant (the default log holds any round): an `AssertionError`
    @test err isa AssertionError && occursin("lost", err.msg)
end

@testitem "lifecycle pipeline: the event log on the device" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle, :gpu, :device, :gpu_only] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        alg = CheckerboardCPM()
        rng = Xoshiro(2042)
        for rich in (false, true)
            prob = pl_problem(
                rng, Lattice((36, 36)); n = 24, spare = 8, r = (0.05, 0.3, 0.05, 0.1),
                rich, T = Float32
            )
            res = log_rounds(prob, 12; backend, alg)
            @test res.complete && res.parents && res.contract && res.lost == 0
            @test !isempty(res.records) && res.gaps == 0
            small = log_rounds(prob, 12; log_rows = length(prob.u0.cell.kind), backend, alg)
            @test small.complete && small.lost == 0 && small.drains > 0 && small.gaps == 0
            @test small.records == res.records
        end
        prob = pl_problem(
            rng, Lattice((36, 36)); n = 24, spare = 8, r = (0.0, 0.5, 0.0, 0.0),
            T = Float32
        )
        res = log_rounds(prob, 4; log_rows = 1, backend, alg)
        @test res.lost > 0 && !res.complete
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end

@testitem "lifecycle pipeline: the serial reference on the device" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle, :gpu, :device, :gpu_only] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        rng = Xoshiro(2025)
        a = (Lattice((36, 36)), 24, 6, (0.03, 0.2, 0.05, 0.05))
        b = (Lattice((12, 12, 10)), 16, 3, (0.04, 0.25, 0.05, 0.05))
        # frozen and rich each on and off in 2D and in 3D (the CPU items take the product)
        cases = (
            (a..., false, false), (a..., true, true),
            (b..., true, false), (b..., false, true),
        )
        for (lat, n, spare, r, frozen, rich) in cases
            prob = pl_problem(rng, lat; n, spare, r, frozen, rich, T = Float32)
            res = pl_compare(prob, 12; alg = CheckerboardCPM(), backend)
            @test res.same
            @test res.recount
            @test res.stats == res.rstats
            @test res.stats.divisions > 0
        end
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end

@testitem "lifecycle pipeline: Euler, weighted trackers, other ownership types" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle] begin
    rng = Xoshiro(31)
    w = Weighted(Moore(1), o -> 1 / sqrt(sum(abs2, o)))
    variants = (
        (; S = Float64, srel = w, crel = w, C = Float32),
        (; S = Float32, srel = w, crel = w, C = Int32),
        (; S = Int32, srel = Moore(1), crel = w, C = Float64),
    )
    cases = (
        (Lattice((36, 36)), 24, 6, (0.03, 0.2, 0.05, 0.05)),
        (Lattice((12, 12, 10)), 16, 3, (0.04, 0.25, 0.05, 0.05)),
    )
    for (lat, n, spare, r) in cases, v in variants
        prob = pl_problem(rng, lat; n, spare, r, frozen = true, euler = true, v...)
        res = pl_compare(prob, 12)
        @test res.same
        @test res.recount
        @test res.stats == res.rstats
        @test res.stats.divisions > 0 && res.stats.removals > 0
    end
    # another ownership type, in the pipeline alone (the sweeps take Int32)
    for (lat, n, spare, r) in cases, O in (Int16, Int64)
        prob = pl_problem(rng, lat; n, spare, r, euler = true, O, variants[1]...)
        @test eltype(prob.u0.ownership) === O
        res = pl_bounded(prob, 12, typemax(Int32))
        @test res.same
        @test res.recount
        @test res.counts == res.rcounts
        @test res.counts.divisions > 0 && res.counts.removals > 0
    end
    # Euler columns of other number types
    for (lat, n, spare, r) in cases, E in (Int64, Float32)
        prob = pl_problem(rng, lat; n, spare, r, euler = true, E, variants[3]...)
        @test eltype(prob.u0.cell.euler_full) === E
        res = pl_compare(prob, 12)
        @test res.same
        @test res.recount
        @test res.stats == res.rstats
        @test res.stats.divisions > 0 && res.stats.removals > 0
    end
end

@testitem "lifecycle pipeline: Euler and weighted trackers on the device" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle, :gpu, :device, :gpu_only] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        rng = Xoshiro(32)
        w = Weighted(Moore(1), o -> 1 / sqrt(sum(abs2, o)))
        # one lattice per variant (the CPU item runs each variant on both)
        cases = (
            (
                Lattice((36, 36)), 24, 6, (0.03, 0.2, 0.05, 0.05),
                (; S = Float32, srel = w, crel = w, C = Float32),
            ),
            (
                Lattice((12, 12, 10)), 16, 3, (0.04, 0.25, 0.05, 0.05),
                (; S = Int32, srel = Moore(1), crel = w, C = Int32),
            ),
        )
        for (lat, n, spare, r, v) in cases
            prob = pl_problem(rng, lat; n, spare, r, euler = true, T = Float32, v...)
            res = pl_compare(prob, 12; alg = CheckerboardCPM(), backend)
            @test res.same
            @test res.recount
            @test res.stats == res.rstats
            @test res.stats.divisions > 0
        end
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end

@testitem "lifecycle pipeline: negative controls" setup = [CP_lifecycle_pipeline] tags = [
    :corepotts, :lifecycle,
] begin
    rng = Xoshiro(7)
    r = (0.03, 0.2, 0.05, 0.05)
    prob = pl_problem(rng, Lattice((36, 36)); n = 24, spare = 6, r)
    # a `divide!` that reads the trackers before the fold differs from the pipeline
    @test !pl_compare(prob, 6; divide_first = true).same
    # a wrong delta: one cell's trackers off by one fail the recount
    res = pl_compare(prob, 4)
    @test res.same && res.recount
    integ = res.integ
    u = host(integ.state)
    c = findfirst(>(0), u.cell.volume)
    for name in (:volume, :surface, :n_a, :m1)
        v = deepcopy(u)
        col = getfield(v.cell, name)
        col[c] += 1
        @test !recount_ok(v, integ.ctx.lattice, integ.ctx)
    end
    # the same for the Euler columns and float trackers over a weighted relation (off by
    # far less than one pair)
    w = Weighted(Moore(1), o -> 1 / sqrt(sum(abs2, o)))
    kw = (; euler = true, S = Float64, srel = w, crel = w, C = Float32)
    prob = pl_problem(rng, Lattice((36, 36)); n = 24, spare = 6, r, kw...)
    res = pl_compare(prob, 4)
    @test res.same && res.recount
    integ = res.integ
    u = host(integ.state)
    c = findfirst(>(0), u.cell.volume)
    for (name, δ) in ((:euler, 1), (:euler_full, 1), (:surface, 0.01), (:n_b, 0.01f0))
        v = deepcopy(u)
        col = getfield(v.cell, name)
        col[c] += δ
        @test !recount_ok(v, integ.ctx.lattice, integ.ctx)
    end
    # a wrong Euler element rule in the walk differs from the reference
    try
        CorePotts._WALK_EULER_CONTROL[] = 1
        prob = pl_problem(Xoshiro(8), Lattice((36, 36)); n = 24, spare = 6, r, euler = true)
        @test !pl_compare(prob, 6).same
    finally
        CorePotts._WALK_EULER_CONTROL[] = 0
    end
    # a contact count over an asymmetric relation is refused
    prob = pl_problem(rng, Lattice((20, 20)); n = 8, spare = 2, r, crel = Stencil([(1, 0)]))
    @test_throws ArgumentError init(prob, SequentialCPM())
end

@testitem "lifecycle pipeline: pieces columns equal the serial reference" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle] begin
    # cells in many pieces (scattered sites): the pipeline labels the event cells and
    # their daughters, and `divide!` reads the daughter's labeled pieces
    rng = Xoshiro(41)
    r = (0.04, 0.25, 0.05, 0.05)
    cases = (
        (Lattice((36, 36)), 24, 6),
        (Lattice((40, 28); boundary = Periodic()), 30, 4),
        (Lattice((30, 30); geometry = Hexagonal()), 24, 6),
        (Lattice((12, 12, 10)), 16, 3),
        (Lattice((10, 12, 10); boundary = Periodic()), 16, 3),
    )
    for (lat, n, spare) in cases, pieces in ((:face,), (:full,), (:face, :full))
        prob = pl_problem(rng, lat; n, spare, r, pieces, scatter = 0.05)
        res = pl_compare(prob, 16)
        @test res.same
        @test res.recount
        @test res.stats == res.rstats
        @test res.stats.divisions > 0 && res.stats.removals > 0
        # the cells are in pieces: a recount that ignored them would differ
        u = host(res.integ.state)
        col = haskey(u.cell, :pieces) ? u.cell.pieces : u.cell.pieces_full
        @test any(>(1), col)
    end
    # with the rich lifecycle and a frozen mask
    prob = pl_problem(
        rng, Lattice((36, 36)); n = 24, spare = 6, r, rich = true, frozen = true,
        pieces = (:face, :full), scatter = 0.05
    )
    res = pl_compare(prob, 16)
    @test res.same && res.recount && res.stats == res.rstats
    # the labeling is four launches, only with pieces columns
    lat = Lattice((36, 36))
    busy = pl_problem(
        Xoshiro(3), lat; n = 24, spare = 6, r = (0.0, 1.0, 0.0, 0.0), pieces = (:face,)
    )
    b = init(busy, SequentialCPM(); save_start = false)
    @test CorePotts._run_pipeline!(
        b.lcache.device, b.f.lifecycle, b.state, b.p, b.ctx, b.key, 0, CorePotts.CPU(),
        nothing
    ) == 12
end

@testitem "lifecycle pipeline: pieces negative controls" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle] begin
    rng = Xoshiro(43)
    r = (0.04, 0.25, 0.05, 0.05)
    prob = pl_problem(
        rng, Lattice((36, 36)); n = 24, spare = 6, r, pieces = (:face, :full),
        scatter = 0.05
    )
    # a reference that counts each column by the other adjacency differs
    @test !pl_compare(prob, 6; swap = true).same
    # a corrupted pieces column fails the recount
    res = pl_compare(prob, 4)
    @test res.same && res.recount
    integ = res.integ
    u = host(integ.state)
    c = findfirst(>(0), u.cell.volume)
    for name in (:pieces, :largest_piece, :pieces_full, :largest_piece_full)
        v = deepcopy(u)
        getfield(v.cell, name)[c] += 1
        @test !recount_ok(v, integ.ctx.lattice, integ.ctx)
    end
end

@testitem "lifecycle pipeline: pieces on the device equal the reference" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle, :gpu, :device, :gpu_only] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        rng = Xoshiro(2027)
        r = (0.04, 0.25, 0.05, 0.05)
        cases = (
            (Lattice((36, 36)), 24, 6),
            (Lattice((30, 30); geometry = Hexagonal()), 24, 6),
            (Lattice((12, 12, 10); boundary = Periodic()), 16, 3),
        )
        for (lat, n, spare) in cases
            prob = pl_problem(
                rng, lat; n, spare, r, pieces = (:face, :full), scatter = 0.05,
                T = Float32
            )
            res = pl_compare(prob, 12; alg = CheckerboardCPM(), backend)
            @test res.same
            @test res.recount
            @test res.stats == res.rstats
            @test res.stats.divisions > 0
        end
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end

@testitem "lifecycle pipeline: Int64 site indices on the device" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle, :gpu, :device, :gpu_only] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        rng = Xoshiro(2033)
        r = (0.04, 0.25, 0.05, 0.05)
        # frozen in 2D, pieces in 3D (the CPU item runs each on both)
        cases = (
            (Lattice((36, 36)), 24, 6, true, (;)),
            (
                Lattice((12, 12, 10); boundary = Periodic()), 16, 3, false,
                (; pieces = (:face, :full), scatter = 0.05),
            ),
        )
        wide_sites() do
            for (lat, n, spare, frozen, kw) in cases
                prob = pl_problem(rng, lat; n, spare, r, frozen, T = Float32, kw...)
                res = pl_compare(prob, 12; alg = CheckerboardCPM(), backend)
                @test wide_walk(res.integ.lcache.device.walk)
                @test res.same && res.recount && res.stats == res.rstats
                @test res.stats.divisions > 0
            end
            prob = pl_problem(
                rng, Lattice((36, 36)); n = 24, spare = 4, r = (0.05, 0.0, 0.0, 0.2),
                rich = true, moments = false, T = Float32
            )
            res = pl_compare(prob, 10; alg = CheckerboardCPM(), backend)
            @test res.same && res.recount && res.stats == res.rstats
            @test res.stats.removals > 0 && res.stats.transitions > 0
        end
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end

@testitem "lifecycle pipeline: repeatable, quiet rounds, no allocation of ours" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle] begin
    using AllocCheck: check_allocs
    lat = Lattice((36, 36))
    run(seed) = pl_compare(
        pl_problem(Xoshiro(seed), lat; n = 24, spare = 6, r = (0.03, 0.2, 0.05, 0.05)), 10;
        alg = CheckerboardCPM()
    ).integ
    a, b = run(3), run(3)
    @test host(a.state) == host(b.state)
    @test a.stats.lifecycle.divisions == b.stats.lifecycle.divisions
    # a round without events is two launches on the CPU; a round with events nine
    D = a.lcache.device
    quiet = pl_problem(Xoshiro(3), lat; n = 24, spare = 6, r = (0.0, 0.0, 0.0, 0.0))
    q = init(quiet, SequentialCPM(); save_start = false)
    st, lc = q.state, q.f.lifecycle
    @test CorePotts._run_pipeline!(
        q.lcache.device, lc, st, q.p, q.ctx, q.key, 0, CorePotts.CPU(), nothing
    ) == 1
    # every live cell of four sites or more divides: the round has events
    busy = pl_problem(Xoshiro(3), lat; n = 24, spare = 6, r = (0.0, 1.0, 0.0, 0.0))
    b = init(busy, SequentialCPM(); save_start = false)
    @test CorePotts._run_pipeline!(
        b.lcache.device, b.f.lifecycle, b.state, b.p, b.ctx, b.key, 0, CorePotts.CPU(),
        nothing
    ) == 8
    # As in the site walk's check: an allocation counts as ours when the innermost frame
    # of its backtrace outside Base is in CorePotts' source.
    src = joinpath("CorePotts", "src")
    # The drain of a near-full event log (D-373) appends to the host record vector, which
    # grows (amortized) on the rounds that drain: allowed, and measured at run time (the
    # bound and a drain into records with room allocate nothing,
    # `test/division_log_tests.jl`).
    drain(alloc) = any(sf -> sf.func === :_drain_log!, alloc.backtrace)
    function ours(alloc)
        drain(alloc) && return false
        for sf in alloc.backtrace
            file = string(sf.file)
            (sf.file === :unknown || startswith(file, "./")) && continue
            return occursin(src, file)
        end
        return false
    end
    # the identity check before each MCS
    o = (;
        st = a.state, a.ctx, a.key, lc = a.f.lifecycle,
        refresh = CorePotts._lc_refresh(a.f.sys, a.ctx.mobility),
    )
    sync_bytes(D, o) = @allocated CorePotts.sync_launch!(D, o)
    sync_bytes(D, o)
    @test sync_bytes(D, o) == 0
    types = typeof.(
        (
            D, a.f.lifecycle, a.state, a.p, a.ctx, a.key, 1, CorePotts.CPU(),
            CorePotts._stats(a),
        )
    )
    @test isempty(filter(ours, check_allocs(CorePotts._run_pipeline!, types)))
    # and with pieces columns (the labeling launches)
    pp = pl_problem(
        Xoshiro(3), lat; n = 24, spare = 6, r = (0.03, 0.2, 0.05, 0.05),
        pieces = (:face, :full)
    )
    e = init(pp, SequentialCPM(); save_start = false)
    De = e.lcache.device
    types = typeof.(
        (
            De, e.f.lifecycle, e.state, e.p, e.ctx, e.key, 1, CorePotts.CPU(),
            CorePotts._stats(e),
        )
    )
    @test isempty(filter(ours, check_allocs(CorePotts._run_pipeline!, types)))
    args = CorePotts._with_round(D.args, (; p = a.p, mcs = 1))
    @test isempty(
        filter(ours, check_allocs(CorePotts._lc_cells_item!, typeof.((args, 1, 1))))
    )
end

@testitem "lifecycle pipeline: a reconversion moves the stages to other arrays" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle] begin
    lat = Lattice((36, 36))
    # every live cell of four sites or more divides: every round has events
    prob = pl_problem(Xoshiro(5), lat; n = 24, spare = 30, r = (0.0, 1.0, 0.0, 0.0))
    cpu = CorePotts.CPU()
    function setup()
        integ = init(prob, SequentialCPM(); save_start = false, save_everystep = false)
        D = integ.lcache.device
        o = (;
            st = integ.state, integ.ctx, integ.key, lc = integ.f.lifecycle,
            refresh = CorePotts._lc_refresh(integ.f.sys, integ.ctx.mobility),
        )
        # a state with arrays of its own (on the CPU a conversion keeps the arrays, so only
        # the identity check makes the stages write these)
        st = deepcopy(integ.state)
        return integ, D, o, st
    end
    # one round of the stages as they stand (no identity check)
    run!(integ, st) = CorePotts._run_pipeline!(
        integ.lcache.device, integ.f.lifecycle, st, integ.p, integ.ctx, integ.key, 2, cpu,
        nothing
    )
    # an ordinary run holds the integrator's objects: no reconversion
    integ, D, o, st = setup()
    @test CorePotts._launch_holds(D.launch, D.task, merge(o, (; D.dv)))
    old, new = host(integ.state), host(st)
    CorePotts.sync_launch!(D, merge(o, (; st)))
    conv(x) = CorePotts.KernelInterface.argconvert(cpu, x)
    @test D.launch.st === st && D.args.st === conv(st) && D.walk.buffers.σ === st.ownership
    @test D.walk.buffers.volume === st.cell.volume
    @test run!(integ, st) == 8
    @test host(st) != new                           # the stages wrote the new arrays
    @test host(integ.state) == old                  # and left the old ones
    @test recount_ok(host(st), lat, o.ctx)
    # negative control: with no reconversion the stages write the stale arrays
    integ, D, o, st = setup()
    old, new = host(integ.state), host(st)
    @test run!(integ, st) == 8
    @test host(st) == new && host(integ.state) != old
end

@testitem "lifecycle pipeline: a copy and a step from another task" setup = [
    CP_lifecycle_pipeline,
] tags = [:corepotts, :lifecycle, :device] begin
    dev = PottsDevices.on_device()
    backend = dev ? PottsDevices.device_backend() : CorePotts.CPU()
    lat = Lattice((36, 36))
    # frozen dynamics: only the lifecycle changes σ, so a device run is reproducible
    prob = pl_problem(
        Xoshiro(23), lat; n = 24, spare = 6, r = (0.03, 0.2, 0.05, 0.05),
        T = Float32
    )
    alg = CheckerboardCPM()
    start() = init(prob, alg; save_start = false, save_everystep = false, backend)
    run!(integ, n) = (foreach(_ -> step!(integ), 1:n); host(integ.state))
    ref = run!(start(), 8)
    # a copy steps its own arrays and leaves the original's: its state, and its scan's and
    # walk's buffers
    integ = start()
    run!(integ, 3)
    before = host(integ.state)
    D0 = integ.lcache.device
    bufs(D) = map(
        Array, (D.scan.totals, D.scan.list, D.walk.buffers.wtot, D.walk.buffers.off)
    )
    b0 = bufs(D0)
    c = deepcopy(integ)
    @test run!(c, 5) == ref
    @test host(integ.state) == before
    @test bufs(D0) == b0
    @test run!(integ, 5) == ref                     # the original continues as before
    @test ref != host(start().state)                # the lifecycle changes the state
    if !dev
        # negative control: on the CPU a copy's converted arguments point at the original's
        # arrays; a copy that keeps the original's task (Base's `deepcopy` alone) passes
        # the identity check, and its stages write the original's arrays
        c = deepcopy(integ)
        before = host(integ.state)
        c.lcache.device.task = current_task()
        run!(c, 5)
        @test host(integ.state) != before
    end
    # negative control (a device copy splits its arrays): stages launched without the
    # identity check write the original's arrays
    if dev
        c = deepcopy(integ)
        before = host(integ.state)
        D = c.lcache.device
        CorePotts._run_pipeline!(
            D, c.f.lifecycle, c.state, c.p, c.ctx, c.key, Int(c.t) + 1, backend,
            CorePotts._stats(c)
        )
        @test host(integ.state) != before
    end
    # `init` in one task, the steps in another
    integ = fetch(Threads.@spawn start())
    @test integ.lcache.device.task !== current_task()
    @test run!(integ, 8) == ref
    @test integ.lcache.device.task === current_task()   # converted again in this task
end
