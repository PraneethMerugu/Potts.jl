# Site conversion passes (`ConvertPass`) through the allocation scan and the site walk
# (`src/convert_pipeline.jl`). Random models under frozen dynamics (only the pass changes
# σ) step one MCS at a time; after every MCS the state must equal a serial host reference
# of the same pass (`shared/convert_reference.jl`): ids, serials, generations, σ, kinds,
# every column, links, the site hook's counts, the flags and every tracker. The trackers
# are also recounted from σ. The entities pick random `from` and nearby `to` cells, so
# the models have shared `from` cells, shared and dead `to` cells, chains and cycles, slot
# events beyond the free slots and slot events that convert nothing; with and without a
# `fresh` kind and clusters; with Euler columns and an `Int16` or `Int64` ownership (in
# the pipeline alone: the sweeps take an `Int32` ownership); with pieces columns, cluster
# surfaces (integer, and float over a weighted relation) and a contact count over a
# weighted relation; on the CPU and on a device.
# Negative controls: a reference with another MCS's `decide`, a reference that gives a
# slot event that converts nothing a slot, and a corrupted tracker.

@testsetup module CP_convert_pipeline
using Test, CorePotts, Random
using CorePotts: volume_delta, init_moments, empty_links, recompute_euler, add_link!,
    with_capacity, ContactCounts, ContactCount
using CorePotts: RNGKey, draw, uniform, bounded, stream_id, cell_entity, coordinates,
    min_image, in_domain, recompute_contact_count, recompute_surface, NEXT_BIRTH, shift,
    linear_index, recompute_pieces, recompute_cluster_surface,
    CONVERT_FLAGS, ConvertPass, convert_scratch, atomic_add!, cv_write!, CPMState
using SciMLBase: init, step!
using ForwardDiff: ForwardDiff
include("shared/gg_model.jl")
include("shared/lifecycle.jl")
include("shared/lifecycle_reference.jl")
include("shared/convert_reference.jl")
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "devices.jl"))

# the streams, hashed on the host: device code cannot read a string
const CV_ENTITY = stream_id("cv.entity")
const CV_GATE = stream_id("cv.gate")
const CV_DECIDE = stream_id("cv.decide")
const CV_WRITE = stream_id("cv.write")
const CV_FRESH = Int32(2)
# the face neighbors weigh 1, the others 1/2
const CV_WEIGHTED = Weighted(Moore(1), o -> sum(abs, o) == 1 ? 1.0 : 0.5)

cv_delta_H(st, p, prop, ctx) = volume_delta(
    st.cell.volume, prop, (v, c) -> p.λ * (v - p.V0)^2
)

# Every live cell of kind 1 is an entity: its own `from` (else a random slot), and as `to`
# none, a random dead slot (read as none), or the owner of a site near `from`'s anchor (a
# neighbor, often itself a `from`: chains, cycles and shared targets; a near `to` keeps
# every cell within half the periodic lattice, where moments are defined). Drawn by id and
# generation (Float32: device code holds no Float64). `cv_self_entity`: always its own
# `from`, so the order of the entities is that of their `from` cells.
cv_entity(st, p, ctx, key, mcs, c) = cv_entity_body(st, ctx, key, mcs, c, false)
cv_self_entity(st, p, ctx, key, mcs, c) = cv_entity_body(st, ctx, key, mcs, c, true)
function cv_entity_body(st, ctx, key, mcs, c, own)
    cell = st.cell
    cell.kind[c] == 1 || return (false, Int32(0), Int32(0))
    e = cell_entity(c, cell.generation[c])
    w = draw(key, mcs, e, CV_ENTITY)
    n = length(cell.kind)
    f = own || uniform(Float32, w[1]) < 0.7f0 ? Int32(c) : Int32(bounded(w[2], n) + 1)
    cell.volume[f] > 0 || return (true, f, Int32(0))
    x = uniform(Float32, w[3])
    x < 0.25f0 && return (true, f, Int32(0))
    if x < 0.4f0
        d = Int32(bounded(w[4], n) + 1)
        return (true, f, cell.volume[d] == 0 ? d : Int32(0))
    end
    lat = ctx.lattice
    v = draw(key, mcs, e, CV_ENTITY, 1)
    N = ndims(lat)
    a = ntuple(q -> Int(cell.anchor[q, f]), Val(N))
    off = ntuple(q -> Int32(bounded(v[q], 9) - 4), Val(N))
    inside, y = shift(lat, a, off)
    return (true, f, inside ? Int32(st.ownership[linear_index(lat, y)]) : Int32(0))
end
# a site converts when its `from` is open this MCS (half of them: some slots receive no
# site) and its own draw is below a threshold that depends on `to` (0 for a slot)
function cv_decide(st, p, ctx, key, mcs, i, from, to)
    g = draw(key, mcs, cell_entity(from, st.cell.generation[from]), CV_GATE)
    uniform(Float32, g[1]) < 0.5f0 || return false
    x = uniform(Float32, draw(key, mcs, i, CV_DECIDE)[1])
    return x < (to == 0 ? 0.25f0 : 0.4f0)
end
function cv_init!(st, p, ctx, key, mcs, d, k)
    c = st.cell
    c.target[d] = zero(eltype(c.target))
    c.wsum[d] = zero(eltype(c.wsum))
    c.tag[d] = Int32(0)
    c.partner[d] = Int32(0)
    return nothing
end
# integer amounts: exact in any float type and in any order
function cv_transfer!(st, p, ctx, key, mcs, r, from, to, n)
    atomic_add!(st.cell.target, from, -n)
    atomic_add!(st.cell.target, to, n)
    return nothing
end
# dyadic weights (exact sums), `created` into a model variable, an integer count
function cv_writes!(st, p, ctx, key, mcs, i, from, to, created, acc)
    T = eltype(st.cell.wsum)
    w = T(bounded(draw(key, mcs, i, CV_WRITE)[1], 8) + 1) / T(8)
    cv_write!(acc, Val(1), st.cell.wsum, to, w)
    cv_write!(acc, Val(2), st.model.created, 1, T(created))
    cv_write!(acc, Val(3), st.cell.tag, from, Int32(1))
    return nothing
end
cv_owner_changed(st, i) = (st.site.moved[i] += Int32(1); nothing)
function cv_release(st, c)
    b = st.cell.partner[c]
    b != 0 && st.cell.volume[b] == 0 && (st.cell.partner[c] = Int32(0))
    return nothing
end

function cv_pass(fresh; name = :cvpass, entity = cv_entity, decide = cv_decide)
    return ConvertPass(
        entity, decide; init! = cv_init!, transfer! = cv_transfer!,
        writes! = cv_writes!, owner_changed = cv_owner_changed, release = cv_release,
        fresh, links = (:links,), name,
        wcols = ((:cell, :wsum), (:model, :created), (:cell, :tag))
    )
end

# the dyadic weight of `cv_writes!` into a float column and into a Dual of it with two
# partials (twice and minus the weight): each part sums as the float column
function cv_dual_writes!(st, p, ctx, key, mcs, i, from, to, created, acc)
    T = eltype(st.cell.wsum)
    w = T(bounded(draw(key, mcs, i, CV_WRITE)[1], 8) + 1) / T(8)
    cv_write!(acc, Val(1), st.cell.wsum, to, w)
    D = eltype(st.cell.dsum)
    cv_write!(acc, Val(2), st.cell.dsum, to, D(w, ForwardDiff.Partials((2w, -w))))
    return nothing
end
# a write into a Rational column (refused when the pipeline is built)
function cv_rational_writes!(st, p, ctx, key, mcs, i, from, to, created, acc)
    cv_write!(acc, Val(1), st.cell.rsum, to, 1 // 8)
    return nothing
end
function cv_write_pass(fresh, writes!, wcols)
    return ConvertPass(
        cv_entity, cv_decide; init! = cv_init!, transfer! = cv_transfer!, writes!,
        owner_changed = cv_owner_changed, release = cv_release, fresh,
        links = (:links,), name = :cvpass, wcols
    )
end
function cv_dual_pass(fresh)
    return cv_write_pass(fresh, cv_dual_writes!, ((:cell, :wsum), (:cell, :dsum)))
end
cv_rational_pass(fresh) = cv_write_pass(fresh, cv_rational_writes!, ((:cell, :rsum),))

# a random ownership: Voronoi cells of `n` seeds, with medium at a fraction of the sites
function cv_ownership(rng, lat, n, medium)
    seeds = [Tuple(rand(rng, 1:lat.dims[q]) for q in 1:ndims(lat)) for _ in 1:n]
    σ = zeros(Int32, lat.dims)
    for i in eachindex(σ)
        rand(rng) < medium && continue
        x = coordinates(lat, i)
        σ[i] = argmin(c -> sum(abs2, min_image(lat, x, seeds[c])), 1:n)
    end
    used = sort!(unique(filter(>(0), vec(σ))))
    remap = zeros(Int32, n)
    remap[used] .= 1:length(used)
    return map(c -> c == 0 ? Int32(0) : remap[c], σ), length(used)
end

"""A random model on `lat`: `n` cells (kinds 1 to 3), `spare` free slots, the pass with
kind `fresh` for its slots, clusters when `clusters`, floats of type `T`, frozen dynamics
unless `live` (`pass = nothing`: no pass; a tuple: several passes). `own`: a given
ownership with cells `1:maximum(own)` instead. `weighted`: a surface of type `S` over a
weighted relation (dyadic weights: exact sums in any order; an integer `S` is refused).
`euler` adds both Euler columns, of type `E`; the cluster volume has type `V` (`nothing`:
none) and the cluster surface type `C` (`nothing`: none). `pieces`: the pieces columns
of `:face` and `:full` adjacency; `cweighted`: the count `n_a` over the weighted relation
(an integer column: a count of pairs). `writes`: the rows of the write scratch;
`moments = false` leaves out the moment trackers; `extra(m)` gives more cell columns."""
function cv_problem(
        rng, lat; n = 0, spare, fresh = CV_FRESH, clusters = false, T = Float64,
        live = false, pass = cv_pass(fresh), own = nothing, weighted = false, S = T,
        euler = false, O = Int32, E = Int32, V = Int32, C = nothing, pieces = (),
        cweighted = false, writes = 3, moments = true, extra = m -> (;)
    )
    σ, m = own === nothing ? cv_ownership(rng, lat, n, 0.15) : (own, Int(maximum(own)))
    kinds = rand(rng, Int32(1):Int32(3), m)
    cap = m + spare
    masks = (UInt64(0b0011), UInt64(0b1100))
    surf = weighted ? CV_WEIGHTED : Moore(1)
    arel = cweighted ? CV_WEIGHTED : Moore(1)
    float_surface = weighted && !(S <: Integer)
    cell = merge(
        moments ? init_moments(σ, lat, m) : (;),
        (;
            surface = float_surface ?
                recompute_surface(σ, lat, relation(surf, lat), m; T = S) :
                recompute_contact_count(σ, kinds, lat, Moore(1), typemax(UInt64), m),
            n_a = recompute_contact_count(σ, kinds, lat, arel, masks[1], m),
            n_b = recompute_contact_count(σ, kinds, lat, VonNeumann(1), masks[2], m),
            target = T.(rand(rng, 20:60, m)), wsum = zeros(T, m), tag = zeros(Int32, m),
            partner = rand(rng, Int32(0):Int32(m), m), birth = Int64.(1:m),
        ),
        empty_links(3, m), pieces_columns(σ, lat, m, pieces), extra(m),
    )
    euler && (
        cell = merge(
            cell, (;
                euler = E.(recompute_euler(σ, lat, Val(:face), m)),
                euler_full = E.(recompute_euler(σ, lat, Val(:full), m)),
            )
        )
    )
    if clusters
        # each cell its own root, or the member of an earlier root
        cl = collect(Int32, 1:m)
        for c in 2:m
            rand(rng) < 0.5 && (cl[c] = cl[rand(rng, 1:(c - 1))])
        end
        vol = [count(==(c), σ) for c in 1:m]
        cv = zeros(Int32, m)
        foreach(c -> cv[cl[c]] += vol[c], 1:m)
        cell = merge(cell, (; cluster = cl))
        V === nothing || (cell = merge(cell, (; cluster_volume = V.(cv))))
        if C !== nothing
            cs = recompute_cluster_surface(σ, cl, lat, relation(surf, lat); T = C)
            cell = merge(cell, (; cluster_surface = cs))
        end
    end
    for _ in 1:m
        a, b = rand(rng, 1:m), rand(rng, 1:m)
        a != b && add_link!(cell, a, b)
    end
    st = with_capacity(
        initial_state(
            σ, kinds; cell, site = (; moved = zeros(Int32, lat.dims)),
            model = (; NEXT_BIRTH => Int64[m + 1], created = zeros(T, 1))
        ), cap
    )
    # the scratch at the full capacity (its root scratch starts at typemax)
    s = convert_scratch(lat.dims, cap; writes)
    st = CPMState(
        O.(st.ownership), merge(st.cell, (; s.cell...)), merge(st.site, (; s.site...)),
        merge(st.model, (; s.model...)), st.history
    )
    f = CPMFunction(
        cv_delta_H; commit! = gg_commit!, temperature = gg_temperature,
        constraint = live ? CorePotts.always : frozen_dynamics,
        phases = pass === nothing ? Phases() :
            Phases(; after_mcs = pass isa Tuple ? pass : (pass,))
    )
    cc = ContactCounts(
        (
            ContactCount(:n_a, arel, masks[1]),
            ContactCount(:n_b, VonNeumann(1), masks[2]),
        )
    )
    return PottsProblem(
        f, st, lat, (0, 1000), gg_params(T);
        relations = (; surface = surf, contact_counts = cc), seed = rand(rng, 1:(10^6))
    )
end

host(u) = (;
    ownership = Array(u.ownership), cell = map(Array, u.cell), site = map(Array, u.site),
    model = map(Array, u.model),
)
# the state without the scratch
function visible(u)
    keep(nt) = NamedTuple(k => v for (k, v) in pairs(nt) if !startswith(String(k), "#cv_"))
    return (; u.ownership, cell = keep(u.cell), site = keep(u.site), model = u.model)
end

"""The trackers of host state `u` against a recount from its σ: the volume, the surface,
the contact counts, the moments about each cell's anchor, the pieces and the cluster
volumes and surfaces."""
function recount_ok(u, lat, ctx)
    σ, cell = u.ownership, u.cell
    cap = length(cell.kind)
    vol = zeros(Int32, cap)
    foreach(c -> c > 0 && (vol[c] += 1), σ)
    vol == cell.volume || return false
    S = recompute_surface(σ, lat, ctx.surface, cap; T = eltype(cell.surface))
    cell.surface == S || return false
    cc = CorePotts._contact_counts(ctx)
    for (x, col) in zip(cc.counts, CorePotts._count_columns(u, cc))
        col == recompute_contact_count(σ, cell.kind, lat, x.relation, x.mask, cap) ||
            return false
    end
    for (k, adj) in ((:euler, Val(:face)), (:euler_full, Val(:full)))
        haskey(cell, k) || continue
        getfield(cell, k) == recompute_euler(σ, lat, adj, cap) || return false
    end
    m1 = zeros(Int64, size(cell.m1))
    m2 = zeros(Int64, size(cell.m2))
    for i in eachindex(σ)
        c = σ[i]
        c == 0 && continue
        a = ntuple(q -> Int(cell.anchor[q, c]), ndims(lat))
        CorePotts._accumulate!(m1, m2, c, min_image(lat, coordinates(lat, i), a), 1)
    end
    (m1 == cell.m1 && m2 == cell.m2) || return false
    pieces_recount_ok(cell, σ, lat) || return false
    if haskey(cell, :cluster_surface)
        T = eltype(cell.cluster_surface)
        S = recompute_cluster_surface(σ, cell.cluster, lat, ctx.surface; T)
        cell.cluster_surface == S || return false
    end
    haskey(cell, :cluster_volume) || return true
    cv = zeros(Int32, cap)
    foreach(c -> vol[c] > 0 && (cv[cell.cluster[c]] += vol[c]), 1:cap)
    return cv == cell.cluster_volume
end

"""Step `prob` for `rounds` MCS, comparing every MCS with the reference (`kw` are its
negative controls). Returns `(; same, recount, counts, integ)`: all MCS equal, all recounts
exact, the reference's summed counts."""
function cv_compare(prob, rounds; alg = SequentialCPM(), backend = CorePotts.CPU(), kw...)
    integ = init(prob, alg; save_start = false, save_everystep = false, backend)
    ph = only(integ.f.phases.after_mcs)
    haskey(integ.ctx, Symbol("#convert")) || error("the pass is outside the pipeline")
    ctx = integ.ctx
    counts = (; converted = 0, deferred = 0, used = 0, chained = 0, waited = 0)
    same, recount = true, true
    for _ in 1:rounds
        ref = deepcopy(host(integ.state))
        k = cv_reference_round!(ref, ph, integ.p, ctx, integ.key, Int(integ.t); kw...)
        counts = map(+, counts, k)
        step!(integ)
        u = host(integ.state)
        same &= visible(u) == visible(ref)
        recount &= recount_ok(u, ctx.lattice, ctx)
    end
    return (; same, recount, counts, integ)
end
"""Run the pass of `prob` alone for `rounds` MCS through a pipeline whose walk takes fewer
than `items` items per round, comparing every MCS with the reference under the same bound.
Returns `(; same, recount, kept, counts, acc)`: all MCS equal, all recounts exact, every
waiting candidate's `from` kept all its sites, the reference's summed counts and the
pipeline's counts (`waited`, `deferred`, `invalid`)."""
function cv_bounded(prob, rounds, items)
    integ = init(prob, SequentialCPM(); save_start = false, save_everystep = false)
    ph = only(integ.f.phases.after_mcs)
    ctx, p, key, st = integ.ctx, integ.p, integ.key, integ.state
    D = CorePotts.ConvertPipeline(CorePotts.CPU(), st, ph, p, ctx, key; items)
    counts = (; converted = 0, deferred = 0, used = 0, chained = 0, waited = 0)
    same, recount, kept = true, true, true
    for mcs in 1:rounds
        ref = deepcopy(host(st))
        σ0 = copy(ref.ownership)
        waits = Int32[]
        k = cv_reference_round!(ref, ph, p, ctx, key, mcs; items, waits)
        counts = map(+, counts, k)
        CorePotts._run_convert!(D, ph, st, p, mcs, CorePotts.CPU(), nothing)
        u = host(st)
        same &= visible(u) == visible(ref)
        recount &= recount_ok(u, ctx.lattice, ctx)
        kept &= all(i -> !(σ0[i] in waits) || u.ownership[i] == σ0[i], eachindex(σ0))
    end
    I = CorePotts
    a = Array(D.bufs.acc)           # the device counts (`D.acc` is their read-point copy)
    acc = (;
        waited = Int(a[I._CVA_REGIONS]), deferred = Int(a[I._CVA_DEFERRED]),
        invalid = Int(a[I._CVA_INVALID]),
    )
    return (; same, recount, kept, counts, acc)
end
# Six cells in bands of two rows on a closed 12×12 lattice, cell `c` in rows `2c - 1` and
# `2c`. Entities 1 to 5 (each its own `from`) form a chain 1 → 2 → 3 → slot and a cycle
# 4 ↔ 5; the odd sites (the first row of each band) convert.
const CV_BANDS = [Int32(cld(x, 2)) for x in 1:12, _ in 1:12]
const CV_CHAIN_TO = (Int32(2), Int32(3), Int32(0), Int32(5), Int32(4))
function cv_chain_entity(st, p, ctx, key, mcs, c)
    (c <= 5 && st.cell.volume[c] > 0) || return (false, Int32(0), Int32(0))
    return (true, Int32(c), CV_CHAIN_TO[c])
end
cv_odd_decide(st, p, ctx, key, mcs, i, from, to) = isodd(i)
# every live cell asks for a slot; only the odd sites of the last cell (6) convert
cv_slot_entity(st, p, ctx, key, mcs, c) =
    st.cell.volume[c] > 0 ? (true, Int32(c), Int32(0)) : (false, Int32(0), Int32(0))
cv_last_decide(st, p, ctx, key, mcs, i, from, to) = from == 6 && isodd(i)
include("shared/export_all.jl")
end

@testitem "convert pipeline: random models equal the serial reference" setup = [
    CP_convert_pipeline,
] tags = [:corepotts, :convert] begin
    rng = Xoshiro(2026)
    cases = (
        (Lattice((36, 36)), 24, 6),
        (Lattice((40, 28); boundary = (Periodic(), Closed())), 30, 2),
        (Lattice((12, 12, 10); boundary = Closed()), 16, 3),
    )
    # (a closed 3D lattice: a periodic box of 10 sites would make cells wider than half
    # an axis, where moments are not defined)
    total = (; converted = 0, deferred = 0, used = 0, chained = 0, waited = 0)
    for (lat, n, spare) in cases, clusters in (false, true)
        res = cv_compare(cv_problem(rng, lat; n, spare, clusters), 12)
        @test res.same
        @test res.recount
        c = res.counts
        total = map(+, total, c)
        @test c.converted > 0 && c.used > 0
        # a read point moves the pipeline's deferred slot events to the statistics
        CorePotts.current_state(res.integ)
        u = host(res.integ.state)
        @test res.integ.stats.lifecycle.conversions_deferred == c.deferred
        @test length(u.model[CONVERT_FLAGS]) == 2
        # slots became cells of the fresh kind, with fresh serials past the initial ones
        alive = findall(>(0), u.cell.volume)
        @test any(c -> u.cell.kind[c] == CV_FRESH, alive)
        @test allunique(u.cell.birth[alive])
        @test u.model[NEXT_BIRTH][1] > maximum(u.cell.birth[alive])
    end
    # the cases have deferred slot events and add events into cells that convert
    @test total.deferred > 0 && total.chained > 0
    # a float surface over a weighted relation
    prob = cv_problem(rng, Lattice((36, 36)); n = 24, spare = 6, weighted = true)
    res = cv_compare(prob, 8)
    @test res.same && res.recount && res.counts.converted > 0
    @test eltype(host(res.integ.state).cell.surface) == Float64
    # without a fresh kind: no slot is taken, and only add events convert
    prob = cv_problem(rng, Lattice((36, 36)); n = 24, spare = 6, fresh = 0)
    res = cv_compare(prob, 8)
    @test res.same && res.recount
    @test res.counts.converted > 0 && res.counts.used == 0
    @test host(res.integ.state).model[NEXT_BIRTH][1] == prob.u0.model[NEXT_BIRTH][1]
end

@testitem "convert pipeline: Int64 site indices equal the serial reference" setup = [
    CP_convert_pipeline,
] tags = [:corepotts, :convert] begin
    # the width of a lattice of 2³¹ − 1 sites or more, on small lattices: the walk's site
    # indices and counts, the lowest converted site (two passes of paired words) and the
    # counts of converted sites in Int64
    rng = Xoshiro(2036)
    cases = (
        (Lattice((36, 36)), 24, 6),
        (Lattice((12, 12, 10); boundary = Closed()), 16, 3),
    )
    wide_sites() do
        total = (; converted = 0, deferred = 0, used = 0, chained = 0, waited = 0)
        for (lat, n, spare) in cases, clusters in (false, true)
            res = cv_compare(cv_problem(rng, lat; n, spare, clusters, euler = true), 12)
            D = CorePotts._cv_pipeline(res.integ.ctx, Val(:cvpass))
            @test wide_walk(D.walk)
            @test D.bufs.low isa CorePotts._PairedArray
            @test D.bufs.cnt isa CorePotts._PairedArray
            @test res.same && res.recount
            @test res.counts.converted > 0 && res.counts.used > 0
            total = map(+, total, res.counts)
        end
        @test total.chained > 0
        # candidates wait when their regions do not fit
        res = cv_bounded(cv_problem(rng, Lattice((36, 36)); n = 24, spare = 6), 12, 200)
        @test res.same && res.recount && res.kept
        @test res.acc.waited > 0 && res.acc.invalid == 0
    end
end

@testitem "convert pipeline: Euler columns and other ownership types" setup = [
    CP_convert_pipeline,
] tags = [:corepotts, :convert] begin
    rng = Xoshiro(2031)
    cases = (
        (Lattice((36, 36)), 24, 6),
        (Lattice((12, 12, 10); boundary = Closed()), 16, 3),
    )
    for (lat, n, spare) in cases, clusters in (false, true)
        prob = cv_problem(rng, lat; n, spare, clusters, euler = true)
        res = cv_compare(prob, 12)
        @test res.same
        @test res.recount
        @test res.counts.converted > 0 && res.counts.used > 0
    end
    # another ownership type, in the pipeline alone (the sweeps take Int32)
    for (lat, n, spare) in cases, O in (Int16, Int64), clusters in (false, true)
        prob = cv_problem(rng, lat; n, spare, clusters, euler = true, O)
        @test eltype(prob.u0.ownership) === O
        res = cv_bounded(prob, 12, typemax(Int32))
        @test res.same
        @test res.recount
        @test res.counts.converted > 0 && res.counts.used > 0
    end
    # a cluster volume of another number type, or none
    for (lat, n, spare) in cases, V in (Float64, nothing)
        prob = cv_problem(rng, lat; n, spare, clusters = true, V)
        @test haskey(prob.u0.cell, :cluster_volume) == (V !== nothing)
        res = cv_compare(prob, 12)
        @test res.same
        @test res.recount
        @test res.counts.converted > 0 && res.counts.used > 0
    end
    # Euler columns of other number types
    for (lat, n, spare) in cases, E in (Int64, Float32)
        prob = cv_problem(rng, lat; n, spare, clusters = true, euler = true, E)
        @test eltype(prob.u0.cell.euler) === E
        res = cv_compare(prob, 12)
        @test res.same
        @test res.recount
        @test res.counts.converted > 0 && res.counts.used > 0
    end
end

@testitem "convert pipeline: pieces, cluster surfaces and weighted counts" setup = [
    CP_convert_pipeline,
] tags = [:corepotts, :convert] begin
    # The pieces columns relabel the regions the walk visits; the cluster surfaces follow
    # each move and the re-rooting; the count `n_a` counts pairs over a weighted relation.
    rng = Xoshiro(2041)
    cases = (
        (Lattice((36, 36)), 24, 6),
        (Lattice((12, 12, 10); boundary = Closed()), 16, 3),
    )
    total = (; converted = 0, deferred = 0, used = 0, chained = 0, waited = 0)
    for (lat, n, spare) in cases, pieces in ((:face,), (:face, :full))
        prob = cv_problem(
            rng, lat; n, spare, clusters = true, C = Int32, pieces, cweighted = true
        )
        res = cv_compare(prob, 12)
        @test res.same
        @test res.recount
        @test res.counts.converted > 0 && res.counts.used > 0
        total = map(+, total, res.counts)
    end
    @test total.deferred > 0 && total.chained > 0
    # a float cluster surface over a weighted relation, with pieces
    for (lat, n, spare) in cases
        prob = cv_problem(
            rng, lat; n, spare, clusters = true, weighted = true, C = Float64,
            pieces = (:full,)
        )
        @test eltype(prob.u0.cell.cluster_surface) === Float64
        res = cv_compare(prob, 12)
        @test res.same
        @test res.recount
        @test res.counts.converted > 0 && res.counts.used > 0
    end
    # candidates wait when their regions do not fit, with pieces
    waited = 0
    for items in (120, 240)
        prob = cv_problem(rng, Lattice((36, 36)); n = 24, spare = 3, pieces = (:face,))
        res = cv_bounded(prob, 8, items)
        @test res.same && res.recount && res.kept
        @test res.acc.waited == res.counts.waited
        @test res.acc.deferred == res.counts.deferred && res.acc.invalid == 0
        waited += res.counts.waited
    end
    @test waited > 0
end

@testitem "convert pipeline: with pieces, an add event into an unwalked cell waits" setup =
    [CP_convert_pipeline] tags = [:corepotts, :convert] begin
    # The chain 1 → 2 → 3 → slot and the cycle 4 ↔ 5 with no free slot: the slot event of
    # 3 is deferred, so 3 is not walked again and its sites are not relabeled; the add
    # event 2 → 3 waits (2 keeps its sites), and 1 → 2 still converts.
    lat = Lattice((12, 12); boundary = Closed())
    pass = cv_pass(CV_FRESH; entity = cv_chain_entity, decide = cv_odd_decide)
    prob = cv_problem(Xoshiro(5), lat; spare = 0, own = CV_BANDS, pass, pieces = (:face,))
    res = cv_compare(prob, 1)
    @test res.same && res.recount
    @test res.counts.waited == 1 && res.counts.deferred == 1
    CorePotts.current_state(res.integ)
    @test res.integ.stats.lifecycle.conversions_waited == 1
    u = host(res.integ.state)
    σ0, σ = CV_BANDS, u.ownership
    @test all(i -> σ[i] == σ0[i], findall(c -> c == 2 || c == 3, σ0))
    # 2 holds row 1 and rows 3 and 4; 5 holds rows 7 and 10; 4 holds rows 8 and 9
    @test u.cell.pieces[2] == 2 && u.cell.pieces[5] == 2 && u.cell.pieces[4] == 1
    @test cv_compare(prob, 3).same
end

@testitem "convert pipeline: refusals at construction" setup = [
    CP_convert_pipeline,
] tags = [:corepotts, :convert] begin
    lat = Lattice((36, 36))
    # an integer surface over a weighted relation
    prob = cv_problem(Xoshiro(9), lat; n = 24, spare = 6, weighted = true, S = Int32)
    @test eltype(prob.u0.cell.surface) <: Integer
    @test_throws ArgumentError init(prob, SequentialCPM())
    @test_throws "needs a float contact count" init(prob, SequentialCPM())
    # a write scratch of fewer rows than the pass's compound writes: refused when the
    # pipeline is built
    prob = cv_problem(Xoshiro(9), lat; n = 24, spare = 6, writes = 2)
    @test_throws ArgumentError init(prob, SequentialCPM())
    @test_throws "writes = 3" init(prob, SequentialCPM())
    # no moment trackers
    prob = cv_problem(Xoshiro(9), lat; n = 24, spare = 6, moments = false)
    @test !haskey(prob.u0.cell, :m1)
    @test_throws ArgumentError init(prob, SequentialCPM())
    @test_throws "`m1`" init(prob, SequentialCPM())
    # a write into a Rational column: its addition can overflow, and a kernel cannot
    # throw, so it is refused on every backend when the pipeline is built
    prob = cv_problem(
        Xoshiro(9), lat; n = 24, spare = 6, pass = cv_rational_pass(CV_FRESH),
        extra = m -> (; rsum = zeros(Rational{Int64}, m))
    )
    @test_throws ArgumentError init(prob, SequentialCPM())
    @test_throws "Rational" init(prob, SequentialCPM())
end

@testitem "convert pipeline: writes into a Dual column are summed by parts" setup = [
    CP_convert_pipeline,
] tags = [:corepotts, :convert] begin
    D2 = ForwardDiff.Dual{Nothing, Float64, 2}
    for lat in (Lattice((36, 36)), Lattice((12, 12, 10); boundary = Closed()))
        prob = cv_problem(
            Xoshiro(13), lat; n = 20, spare = 6, pass = cv_dual_pass(CV_FRESH),
            extra = m -> (; dsum = zeros(D2, m))
        )
        res = cv_compare(prob, 6)
        @test res.same && res.recount
        @test res.counts.converted > 0 && res.counts.used > 0
        # three parts: the value and the two partials
        D = CorePotts._cv_pipeline(res.integ.ctx, Val(:cvpass))
        @test D.hooks.wparts === Val(3)
        u = host(res.integ.state)
        @test any(!iszero, u.cell.wsum)
        @test ForwardDiff.value.(u.cell.dsum) ≈ u.cell.wsum
        @test [ForwardDiff.partials(d, 1) for d in u.cell.dsum] ≈ 2 .* u.cell.wsum
        @test [ForwardDiff.partials(d, 2) for d in u.cell.dsum] ≈ -u.cell.wsum
    end
end

@testitem "convert pipeline: the serial reference on the device" setup = [
    CP_convert_pipeline,
] tags = [:corepotts, :convert, :gpu, :device, :gpu_only] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        rng = Xoshiro(2027)
        cases = (
            (Lattice((36, 36)), 24, 6),
            (Lattice((12, 12, 10); boundary = Closed()), 16, 3),
        )
        chained = 0
        for (lat, n, spare) in cases, clusters in (false, true)
            prob = cv_problem(rng, lat; n, spare, clusters, T = Float32)
            res = cv_compare(prob, 12; alg = CheckerboardCPM(), backend)
            @test res.same
            @test res.recount
            @test res.counts.converted > 0 && res.counts.used > 0
            chained += res.counts.chained
            # repeatable: ids, serials, σ and every tracker
            again = cv_compare(prob, 12; alg = CheckerboardCPM(), backend)
            @test host(again.integ.state) == host(res.integ.state)
        end
        # pieces, cluster surfaces (integer, and float over a weighted relation) and a
        # count of pairs over a weighted relation
        for (lat, n, spare) in cases, (weighted, C) in ((false, Int32), (true, Float32))
            prob = cv_problem(
                rng, lat; n, spare, clusters = true, T = Float32, weighted, C,
                pieces = (:face, :full), cweighted = true
            )
            res = cv_compare(prob, 12; alg = CheckerboardCPM(), backend)
            @test res.same
            @test res.recount
            @test res.counts.converted > 0 && res.counts.used > 0
            chained += res.counts.chained
        end
        # the cases have add events into cells that convert
        @test chained > 0
        # a chain and a cycle in one round: a target's region holds the sites moved into it,
        # which it must keep
        lat = Lattice((12, 12); boundary = Closed())
        pass = cv_pass(CV_FRESH; entity = cv_chain_entity, decide = cv_odd_decide)
        prob = cv_problem(Xoshiro(5), lat; spare = 2, own = CV_BANDS, pass, T = Float32)
        res = cv_compare(prob, 3; alg = CheckerboardCPM(), backend)
        @test res.same && res.recount && res.counts.chained >= 4
        # writes into a Dual column, summed by parts; a Rational column refused
        D2 = ForwardDiff.Dual{Nothing, Float32, 2}
        prob = cv_problem(
            Xoshiro(13), Lattice((36, 36)); n = 20, spare = 6, T = Float32,
            pass = cv_dual_pass(CV_FRESH), extra = m -> (; dsum = zeros(D2, m))
        )
        res = cv_compare(prob, 6; alg = CheckerboardCPM(), backend)
        @test res.same && res.recount && res.counts.converted > 0
        u = host(res.integ.state)
        @test [ForwardDiff.partials(d, 1) for d in u.cell.dsum] ≈ 2 .* u.cell.wsum
        prob = cv_problem(
            Xoshiro(9), Lattice((36, 36)); n = 24, spare = 6,
            pass = cv_rational_pass(CV_FRESH),
            extra = m -> (; rsum = zeros(Rational{Int64}, m))
        )
        @test_throws "Rational" init(prob, CheckerboardCPM(); backend)
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end

@testitem "convert pipeline: Int64 site indices on the device" setup = [
    CP_convert_pipeline,
] tags = [:corepotts, :convert, :gpu, :device, :gpu_only] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        rng = Xoshiro(2037)
        # 2D without clusters, 3D with clusters (the CPU item runs each on both)
        cases = (
            (Lattice((36, 36)), 24, 6, false),
            (Lattice((12, 12, 10); boundary = Closed()), 16, 3, true),
        )
        wide_sites() do
            for (lat, n, spare, clusters) in cases
                prob = cv_problem(rng, lat; n, spare, clusters, T = Float32)
                res = cv_compare(prob, 12; alg = CheckerboardCPM(), backend)
                @test wide_walk(CorePotts._cv_pipeline(res.integ.ctx, Val(:cvpass)).walk)
                @test res.same && res.recount
                @test res.counts.converted > 0 && res.counts.used > 0
            end
        end
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end

@testitem "convert pipeline: negative controls" setup = [CP_convert_pipeline] tags = [
    :corepotts, :convert,
] begin
    rng = Xoshiro(8)
    prob = cv_problem(rng, Lattice((36, 36)); n = 24, spare = 6)
    @test cv_compare(prob, 6).same
    # a decide of another MCS differs
    @test !cv_compare(prob, 6; decide_mcs = 1).same
    # an unused slot that still becomes a cell differs (some slots receive no site)
    @test !cv_compare(prob, 6; unused = true).same
    # a wrong delta: one cell's trackers off by one fail the recount
    res = cv_compare(prob, 4)
    integ = res.integ
    u = host(integ.state)
    c = findfirst(>(0), u.cell.volume)
    for name in (:volume, :surface, :n_a, :m1)
        v = deepcopy(u)
        getfield(v.cell, name)[c] += 1
        @test !recount_ok(v, integ.ctx.lattice, integ.ctx)
    end
end

@testitem "convert pipeline: a chain and a cycle convert in one round" setup = [
    CP_convert_pipeline,
] tags = [:corepotts, :convert] begin
    lat = Lattice((12, 12); boundary = Closed())
    pass = cv_pass(CV_FRESH; entity = cv_chain_entity, decide = cv_odd_decide)
    prob = cv_problem(Xoshiro(5), lat; spare = 2, own = CV_BANDS, pass)
    res = cv_compare(prob, 1)
    @test res.same && res.recount
    # the add events 1 → 2, 2 → 3, 4 → 5 and 5 → 4 all convert into cells that convert
    @test res.counts.chained == 4 && res.counts.deferred == 0
    σ0, σ = CV_BANDS, host(res.integ.state).ownership
    new = σ[findfirst(i -> isodd(i) && σ0[i] == 3, eachindex(σ0))]
    @test new > 6 && host(res.integ.state).cell.kind[new] == CV_FRESH
    to(c) = c > 5 ? c : CV_CHAIN_TO[c] == 0 ? new : CV_CHAIN_TO[c]
    @test all(i -> σ[i] == (isodd(i) ? to(σ0[i]) : σ0[i]), eachindex(σ))
    # a second round: the chain's cells convert again
    @test cv_compare(prob, 3).same
end

@testitem "convert pipeline: at capacity, only slot events that convert take a slot" setup =
    [CP_convert_pipeline] tags = [:corepotts, :convert] begin
    lat = Lattice((12, 12); boundary = Closed())
    pass = cv_pass(CV_FRESH; entity = cv_slot_entity, decide = cv_last_decide)
    # one free slot (7) and six slot events: the five of lower id convert nothing
    prob = cv_problem(Xoshiro(6), lat; spare = 1, own = CV_BANDS, pass)
    res = cv_compare(prob, 1)
    @test res.same && res.recount
    @test res.counts.deferred == 0 && res.counts.used == 1
    u = host(res.integ.state)
    @test u.cell.volume[7] == 12 && u.cell.kind[7] == CV_FRESH
    @test u.model[NEXT_BIRTH][1] == prob.u0.model[NEXT_BIRTH][1] + 1
    # control: a reference that gives the slot events that convert nothing a slot differs
    @test !cv_compare(prob, 1; unused = true).same
end

@testitem "convert pipeline: candidates wait when their regions do not fit" setup = [
    CP_convert_pipeline,
] tags = [:corepotts, :convert] begin
    # a walk bound of a few cells' regions: each round decides the longest prefix of its
    # candidates that fits, and the rest wait (they convert nothing; counted, not an error)
    rng = Xoshiro(23)
    cases = (
        (Lattice((36, 36)), 24, (120, 240)),
        (Lattice((12, 12, 10); boundary = Closed()), 16, (400, 800)),
    )
    for (lat, n, bounds) in cases
        waited = 0
        for items in bounds
            prob = cv_problem(rng, lat; n, spare = 3)
            res = cv_bounded(prob, 8, items)
            @test res.same && res.recount && res.kept
            @test res.acc.waited == res.counts.waited
            @test res.acc.deferred == res.counts.deferred && res.acc.invalid == 0
            @test res.counts.converted > 0
            waited += res.counts.waited
        end
        @test waited > 0
    end
end

@testitem "convert pipeline: own and shared from cells, with and without clusters" setup = [
    CP_convert_pipeline,
] tags = [:corepotts, :convert] begin
    # The pass decides every candidate and gives a slot only to the slot events that
    # convert, in the order of the entities' `from` cells, as the reference: with each
    # entity its own `from` and with random `from` cells (shared ones, chains and cycles).
    rng = Xoshiro(2028)
    cases = ((Lattice((36, 36)), 24), (Lattice((12, 12, 10); boundary = Closed()), 16))
    chained = 0
    for (lat, n) in cases, clusters in (false, true), entity in (cv_self_entity, cv_entity)
        pass = cv_pass(CV_FRESH; entity)
        prob = cv_problem(rng, lat; n, spare = 4n, clusters, pass)
        res = cv_compare(prob, 4)
        @test res.same && res.recount
        @test res.counts.used > 0 && res.counts.deferred == 0
        chained += res.counts.chained
    end
    @test chained > 0
end

@testitem "convert pipeline: two passes of one name are refused on every backend" setup = [
    CP_convert_pipeline,
] tags = [:corepotts, :convert] begin
    prob = cv_problem(
        Xoshiro(7), Lattice((36, 36)); n = 24, spare = 6,
        pass = (cv_pass(CV_FRESH), cv_pass(CV_FRESH))
    )
    @test_throws ArgumentError init(prob, SequentialCPM())
    @test_throws "named `cvpass`" init(prob, SequentialCPM())
    two = (cv_pass(CV_FRESH), cv_pass(CV_FRESH; name = :other))
    @test init(
        cv_problem(Xoshiro(7), Lattice((36, 36)); n = 24, spare = 6, pass = two),
        SequentialCPM()
    ) isa CorePotts.PottsIntegrator
end

@testitem "convert pipeline: a deep copy steps its own arrays" setup = [
    CP_convert_pipeline,
] tags = [:corepotts, :convert] begin
    # On the CPU a copy's converted arguments point at the original's arrays (KA 0.10
    # converts an `Array` to a device pointer): the copy's first pass converts again, from
    # its own state, scan and walk.
    lat = Lattice((36, 36))
    prob = cv_problem(Xoshiro(41), lat; n = 24, spare = 6)
    start() = init(prob, SequentialCPM(); save_start = false, save_everystep = false)
    run!(integ, n) = (foreach(_ -> step!(integ), 1:n); host(integ.state))
    pipe(integ) = CorePotts._cv_pipeline(integ.ctx, Val(:cvpass))
    bufs(D) = map(
        Array, (D.scan.totals, D.scan.list, D.walk.buffers.wtot, D.walk.buffers.off)
    )
    ref = run!(start(), 6)
    @test ref != host(start().state)                # the pass changes the state
    integ = start()
    run!(integ, 2)
    before, b0 = host(integ.state), bufs(pipe(integ))
    c = deepcopy(integ)
    @test run!(c, 4) == ref
    @test host(integ.state) == before && bufs(pipe(integ)) == b0
    @test run!(integ, 4) == ref                     # the original continues as before
    # negative control: a copy that keeps the original's task (Base's `deepcopy` alone)
    # passes the identity check, and its pass writes the original's arrays (the original
    # steps first, so that its arguments are converted when the copy is made)
    integ = start()
    run!(integ, 2)
    before = host(integ.state)
    c = deepcopy(integ)
    pipe(c).task = current_task()
    run!(c, 4)
    @test host(integ.state) != before
end

@testitem "convert pipeline: repeatable, quiet rounds, no allocation of ours" setup = [
    CP_convert_pipeline,
] tags = [:corepotts, :convert] begin
    using AllocCheck: check_allocs
    lat = Lattice((36, 36))
    # live dynamics: the sweep and the pass interleave
    function run(seed)
        prob = cv_problem(
            Xoshiro(seed), lat; n = 24, spare = 6, clusters = true, live = true
        )
        integ = init(prob, CheckerboardCPM(); save_start = false, save_everystep = false)
        foreach(_ -> step!(integ), 1:10)
        return integ
    end
    a, b = run(3), run(3)
    @test host(a.state) == host(b.state)
    # no conversion pass: no pipeline in the run context
    none = cv_problem(Xoshiro(3), lat; n = 24, spare = 6, pass = nothing)
    @test !haskey(init(none, SequentialCPM(); save_start = false).ctx, Symbol("#convert"))
    plain = cv_problem(Xoshiro(3), lat; n = 24, spare = 6)
    # a round without events is three launches on the CPU (no entity: all of kind 3)
    integ = init(plain, SequentialCPM(); save_start = false)
    ph = only(integ.f.phases.after_mcs)
    D = CorePotts._cv_pipeline(integ.ctx, Val(:cvpass))
    st, cpu = integ.state, CorePotts.CPU()
    run!(mcs) = CorePotts._run_convert!(D, ph, st, integ.p, mcs, cpu, nothing)
    @test run!(1) > 3
    kind = copy(st.cell.kind)
    st.cell.kind .= ifelse.(st.cell.kind .== 1, Int32(3), st.cell.kind)
    @test run!(2) == 2
    st.cell.kind .= kind
    # As in the site walk's check: an allocation counts as ours when the innermost frame
    # of its backtrace outside Base is in CorePotts' source.
    src = joinpath("CorePotts", "src")
    function ours(alloc)
        for sf in alloc.backtrace
            file = string(sf.file)
            (sf.file === :unknown || startswith(file, "./")) && continue
            return occursin(src, file)
        end
        return false
    end
    o = (; st, ctx = CorePotts._cv_strip(integ.ctx), integ.key)
    sync_bytes(D, ph, o) = @allocated CorePotts.sync_launch!(D, ph, o)
    sync_bytes(D, ph, o)
    @test sync_bytes(D, ph, o) == 0
    types = typeof.((D, ph, st, integ.p, 1, cpu, nothing))
    @test isempty(filter(ours, check_allocs(CorePotts._run_convert!, types)))
    # the pass as the integrator calls it, with the run context's pipelines stripped; but
    # for the re-conversion that `sync_launch!` calls only when the state's arrays change
    # (a dynamic call, measured at run time above)
    callpass(ph, st, p, ctx, key, mcs, b) = ph(st, p, ctx, key, mcs, b)
    types = typeof.((ph, st, integ.p, integ.ctx, integ.key, 1, cpu))
    cold(alloc) = any(sf -> sf.func === :sync_launch!, alloc.backtrace)
    @test isempty(filter(x -> ours(x) && !cold(x), check_allocs(callpass, types)))
    strip_bytes(ctx) = @allocated CorePotts._cv_strip(ctx)
    strip_bytes(integ.ctx)
    @test strip_bytes(integ.ctx) == 0
end
