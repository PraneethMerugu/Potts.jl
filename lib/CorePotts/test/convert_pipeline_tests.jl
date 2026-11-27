# Site conversion passes (`ConvertPass`) through the allocation scan and the site walk
# (`src/convert_pipeline.jl`). Random models under frozen dynamics (only the pass changes
# σ) step one MCS at a time; after every MCS the state must equal a serial host reference
# of the same pass (`shared/convert_reference.jl`): ids, serials, generations, σ, kinds,
# every column, links, the site hook's counts, the flags and every tracker. The trackers
# are also recounted from σ. The entities pick random `from` and nearby `to` cells, so
# the models have shared `from` cells, shared and dead `to` cells, chains, slot requests
# beyond the free slots and slots that receive no site; with and without a `fresh` kind
# and clusters; on the CPU and on a device. Negative controls: a reference with another
# MCS's `decide`, a reference that gives an unused slot a cell, and a corrupted tracker.

@testsetup module CP_convert_pipeline
using Test, CorePotts, Random
using CorePotts: RNGKey, draw, uniform, bounded, stream_id, cell_entity, coordinates,
    min_image, in_domain, recompute_contact_count, recompute_surface, NEXT_BIRTH, shift,
    linear_index,
    CONVERT_FLAGS, ConvertPass, convert_scratch, atomic_add!, cv_write!, CPMState
using SciMLBase: init, step!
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

cv_delta_H(st, p, prop, ctx) = volume_delta(
    st.cell.volume, prop, (v, c) -> p.λ * (v - p.V0)^2
)

# Every live cell of kind 1 is an entity: its own `from` (else a random slot), and as `to`
# none, a random dead slot (read as none), or the owner of a site near `from`'s anchor (a
# neighbor, often itself a `from`: chains and shared targets; a near `to` keeps every cell
# within half the periodic lattice, where moments are defined). Drawn by id and generation
# (Float32: device code holds no Float64).
function cv_entity(st, p, ctx, key, mcs, c)
    cell = st.cell
    cell.kind[c] == 1 || return (false, Int32(0), Int32(0))
    e = cell_entity(c, cell.generation[c])
    w = draw(key, mcs, e, CV_ENTITY)
    n = length(cell.kind)
    f = uniform(Float32, w[1]) < 0.7f0 ? Int32(c) : Int32(bounded(w[2], n) + 1)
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

function cv_pass(fresh; name = :cvpass)
    return ConvertPass(
        cv_entity, cv_decide; init! = cv_init!, transfer! = cv_transfer!,
        writes! = cv_writes!, owner_changed = cv_owner_changed, release = cv_release,
        fresh, links = (:links,), name,
        wcols = ((:cell, :wsum), (:model, :created), (:cell, :tag))
    )
end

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
unless `live` (`pass = nothing`: no pass)."""
function cv_problem(
        rng, lat; n, spare, fresh = CV_FRESH, clusters = false, T = Float64, live = false,
        pass = cv_pass(fresh)
    )
    σ, m = cv_ownership(rng, lat, n, 0.15)
    kinds = rand(rng, Int32(1):Int32(3), m)
    cap = m + spare
    masks = (UInt64(0b0011), UInt64(0b1100))
    cell = merge(
        init_moments(σ, lat, m),
        (;
            surface = recompute_contact_count(σ, kinds, lat, Moore(1), typemax(UInt64), m),
            n_a = recompute_contact_count(σ, kinds, lat, Moore(1), masks[1], m),
            n_b = recompute_contact_count(σ, kinds, lat, VonNeumann(1), masks[2], m),
            target = T.(rand(rng, 20:60, m)), wsum = zeros(T, m), tag = zeros(Int32, m),
            partner = rand(rng, Int32(0):Int32(m), m), birth = Int32.(1:m),
        ),
        empty_links(3, m),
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
        cell = merge(cell, (; cluster = cl, cluster_volume = cv))
    end
    for _ in 1:m
        a, b = rand(rng, 1:m), rand(rng, 1:m)
        a != b && add_link!(cell, a, b)
    end
    st = with_capacity(
        initial_state(
            σ, kinds; cell, site = (; moved = zeros(Int32, lat.dims)),
            model = (; NEXT_BIRTH => Int32[m + 1], created = zeros(T, 1))
        ), cap
    )
    # the scratch at the full capacity (its root scratch starts at typemax)
    s = convert_scratch(lat.dims, cap, ndims(lat); writes = 3)
    st = CPMState(
        st.ownership, merge(st.cell, (; s.cell...)), merge(st.site, (; s.site...)),
        merge(st.model, (; s.model...)), st.history
    )
    f = CPMFunction(
        cv_delta_H; commit! = gg_commit!, temperature = gg_temperature,
        constraint = live ? CorePotts.always : frozen_dynamics,
        phases = pass === nothing ? Phases() : Phases(; after_mcs = (pass,))
    )
    cc = ContactCounts(
        (
            ContactCount(:n_a, Moore(1), masks[1]),
            ContactCount(:n_b, VonNeumann(1), masks[2]),
        )
    )
    return PottsProblem(
        f, st, lat, (0, 1000), gg_params(T);
        relations = (; surface = Moore(1), contact_counts = cc), seed = rand(rng, 1:(10^6))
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
the contact counts, the moments about each cell's anchor and the cluster volumes."""
function recount_ok(u, lat, ctx)
    σ, cell = u.ownership, u.cell
    cap = length(cell.kind)
    vol = zeros(Int32, cap)
    foreach(c -> c > 0 && (vol[c] += 1), σ)
    vol == cell.volume || return false
    cell.surface == recompute_surface(σ, lat, ctx.surface, cap; T = Int32) || return false
    cc = CorePotts._contact_counts(ctx)
    for (x, col) in zip(cc.counts, CorePotts._count_columns(u, cc))
        col == recompute_contact_count(σ, cell.kind, lat, x.relation, x.mask, cap) ||
            return false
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
    counts = (; converted = 0, deferred = 0, used = 0)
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
    for (lat, n, spare) in cases, clusters in (false, true)
        res = cv_compare(cv_problem(rng, lat; n, spare, clusters), 12)
        @test res.same
        @test res.recount
        c = res.counts
        @test c.converted > 0 && c.used > 0 && c.deferred > 0
        u = host(res.integ.state)
        # flags: the deferred requests (cumulative)
        @test u.model[CONVERT_FLAGS][3] == c.deferred
        # slots became cells of the fresh kind, with fresh serials past the initial ones
        alive = findall(>(0), u.cell.volume)
        @test any(c -> u.cell.kind[c] == CV_FRESH, alive)
        @test allunique(u.cell.birth[alive])
        @test u.model[NEXT_BIRTH][1] > maximum(u.cell.birth[alive])
    end
    # without a fresh kind: no slot is taken, and only add events convert
    prob = cv_problem(rng, Lattice((36, 36)); n = 24, spare = 6, fresh = 0)
    res = cv_compare(prob, 8)
    @test res.same && res.recount
    @test res.counts.converted > 0 && res.counts.used == 0
    @test host(res.integ.state).model[NEXT_BIRTH][1] == prob.u0.model[NEXT_BIRTH][1]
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
        for (lat, n, spare) in cases, clusters in (false, true)
            prob = cv_problem(rng, lat; n, spare, clusters, T = Float32)
            res = cv_compare(prob, 12; alg = CheckerboardCPM(), backend)
            @test res.same
            @test res.recount
            @test res.counts.converted > 0 && res.counts.used > 0
            # repeatable: ids, serials, σ and every tracker
            again = cv_compare(prob, 12; alg = CheckerboardCPM(), backend)
            @test host(again.integ.state) == host(res.integ.state)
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
    run!(mcs) = CorePotts._run_convert!(D, ph, st, integ.p, mcs, cpu)
    @test run!(1) > 3
    kind = copy(st.cell.kind)
    st.cell.kind .= ifelse.(st.cell.kind .== 1, Int32(3), st.cell.kind)
    @test run!(2) == 3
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
    types = typeof.((D, ph, st, integ.p, 1, cpu))
    @test isempty(filter(ours, check_allocs(CorePotts._run_convert!, types)))
end
