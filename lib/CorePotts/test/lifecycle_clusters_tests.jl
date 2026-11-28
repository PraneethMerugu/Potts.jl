# Compartment clusters in the lifecycle pipeline (`src/lifecycle_pipeline.jl`): cluster
# division, removal, transition and re-rooting. Random models with clusters of nearby
# cells, under frozen dynamics, step one MCS at a time; after every MCS the state must
# equal a serial host reference of the same rules in cell-id order
# (`shared/lifecycle_cluster_reference.jl`), and the trackers (the cluster volume and
# surface too) must equal a recount from σ. The models cover rule-carrying events (a
# member transitions by its own rule and divides by its root's), a root that is dead
# before the round, roots removed during it, free slots too few for every dividing
# cluster, and a walk bound small enough that events wait for their regions; on the CPU
# and on a device. Negative controls: a reference that transitions a member by its root's
# rule, or gives the daughters in id order, differs from the pipeline; a corrupted
# cluster tracker or label fails the recount.

@testsetup module CP_lifecycle_clusters
using Test, CorePotts, Random
using CorePotts: RNGKey, draw, uniform, stream_id, cell_entity, coordinates, min_image,
    recompute_contact_count, recompute_surface, LifecyclePipeline, NEXT_BIRTH,
    ruled_event, transitioning, recompute_cluster_volume, recompute_cluster_surface
using SciMLBase: init, step!
include("shared/gg_model.jl")
include("shared/lifecycle.jl")
include("shared/lifecycle_reference.jl")
include("shared/lifecycle_cluster_reference.jl")
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "devices.jl"))

cell_draw(st, key, mcs, c, s) = uniform(
    Float32, draw(key, mcs, cell_entity(c, st.cell.generation[c]), s)[1]
)
const CL_EVENT = stream_id("cl.event")
function cl_delta_H(st, p, prop, ctx)
    return volume_delta(st.cell.volume, prop, (v, c) -> p.λ * (v - p.V0)^2)
end

"""Rule-carrying events with the cumulative rates `r`: removal, division, transitioning
division, transition, cluster division (at a member: dropped, so nothing), transitioning
cluster division (at a member: its transition stays). The rule is 1 or 2 by the cell's
kind."""
function cl_trigger(rates)
    r = Float32.(Tuple(cumsum(collect(rates))))
    return function (st, p, ctx, key, mcs, c)
        x = cell_draw(st, key, mcs, c, CL_EVENT)
        i = Int32(1) + st.cell.kind[c] % Int32(2)
        x < r[1] && return ruled_event(EVENT_REMOVE, i)
        st.cell.volume[c] >= 4 || return EVENT_NONE
        x < r[2] && return ruled_event(EVENT_DIVIDE, i)
        x < r[3] && return ruled_event(transitioning(EVENT_DIVIDE), i)
        x < r[4] && return ruled_event(EVENT_TRANSITION, i)
        x < r[5] && return ruled_event(EVENT_DIVIDE_CLUSTER, i)
        x < r[6] && return ruled_event(transitioning(EVENT_DIVIDE_CLUSTER), i)
        return EVENT_NONE
    end
end
# the new kind depends on the rule: a member that took its root's rule would differ
cl_kind(st, p, ctx, key, mcs, c, rule) = Int32((st.cell.kind[c] + rule) % 3 + 1)
cl_daughter_kind(st, p, ctx, key, mcs, c, k, rule) = rule == 2 ? Int32(k % 3 + 1) : k
function cl_divide!(st, p, ctx, key, mcs, parent, daughter, rule)
    st.cell.target[daughter] = st.cell.volume[daughter]
    st.cell.tag[daughter] = st.cell.tag[parent] + rule
    return nothing
end
function cl_cluster_divide!(st, p, ctx, key, mcs, parent, daughter, rule)
    st.cell.target[daughter] = st.cell.volume[daughter] + st.cell.cluster_volume[daughter]
    st.cell.tag[daughter] = st.cell.tag[parent] + Int32(10) * rule
    return nothing
end

"""Voronoi cells of `n` seeds (medium at 15% of the sites), the cells in clusters by the
nearest of `ncl` cluster seeds; returns `(σ, groups)` with ids `1:m`."""
function cl_ownership(rng, lat, n, ncl)
    N = ndims(lat)
    seeds = [Tuple(rand(rng, 1:lat.dims[q]) for q in 1:N) for _ in 1:n]
    dist(a, b) = sum(abs2, min_image(lat, a, b))
    σ = zeros(Int32, lat.dims)
    for i in eachindex(σ)
        rand(rng) < 0.15 && continue
        σ[i] = argmin(c -> dist(coordinates(lat, i), seeds[c]), 1:n)
    end
    used = sort!(unique(filter(>(0), vec(σ))))
    remap = zeros(Int32, n)
    remap[used] .= 1:length(used)
    σ .= map(c -> c == 0 ? Int32(0) : remap[c], σ)
    groups = [argmin(k -> dist(seeds[c], seeds[k]), 1:ncl) for c in used]
    return σ, groups
end

"""A random model on `lat`: `n` cells in `ncl` clusters, `spare` free slots, the rates
`r`, a cluster surface of type `S` (or none). `dead_root`: the root of the first cluster
with three members or more loses its sites before the run (its members still name it)."""
function cl_problem(
        rng, lat; n, ncl, spare, r, S = Float64, dead_root = false, T = Float64,
        normal = AlongMinorAxis(), cluster_normal = AlongMinorAxis()
    )
    σ, groups = cl_ownership(rng, lat, n, ncl)
    m = length(groups)
    kinds = rand(rng, Int32(1):Int32(3), m)
    # the root: the lowest member of kind 2, so a root is often not its cluster's lowest id
    cl = init_clusters(σ, groups, lat; kind = kinds, prefer = (2,)).cluster
    if dead_root
        k = findfirst(c -> cl[c] == c && count(==(c), cl) >= 3, 1:m)
        σ[σ .== k] .= 0
    end
    clusters = (; cluster = cl, cluster_volume = recompute_cluster_volume(σ, cl))
    S === nothing || (
        clusters = merge(
            clusters,
            (; cluster_surface = recompute_cluster_surface(σ, cl, lat, Moore(1); T = S)),
        )
    )
    cell = merge(
        init_moments(σ, lat, m), clusters,
        (;
            surface = recompute_contact_count(σ, kinds, lat, Moore(1), typemax(UInt64), m),
            target = Int32.(1:m), tag = zeros(Int32, m), birth = Int64.(1:m),
        )
    )
    st = with_capacity(
        initial_state(σ, kinds; cell, model = (; NEXT_BIRTH => Int64[m + 1])), m + spare
    )
    lc = Lifecycle(
        cl_trigger(r); kind = cl_kind, daughter_kind = cl_daughter_kind,
        divide! = cl_divide!, cluster_divide! = cl_cluster_divide!, normal,
        cluster_normal, rules = true
    )
    f = CPMFunction(
        cl_delta_H; commit! = gg_commit!, temperature = gg_temperature,
        constraint = frozen_dynamics, lifecycle = lc
    )
    return PottsProblem(
        f, st, lat, (0, 1000), gg_params(T); relations = (; surface = Moore(1)),
        seed = rand(rng, 1:(10^6))
    )
end

host(u) = (;
    ownership = Array(u.ownership), cell = map(Array, u.cell), model = map(Array, u.model),
)

"""The trackers of `u` against a recount from its σ: the volume, the surface, the moments
about each cell's anchor, the cluster volume and surface by label; and every live cell
names a live root (a cell that is its own cluster)."""
function cl_recount_ok(u, lat, ctx)
    σ, cell = u.ownership, u.cell
    cap = length(cell.kind)
    vol = zeros(Int32, cap)
    foreach(c -> c > 0 && (vol[c] += 1), σ)
    vol == cell.volume || return false
    cell.surface == recompute_surface(σ, lat, ctx.surface, cap; T = Int32) || return false
    N = ndims(lat)
    m1 = zeros(Int64, size(cell.m1))
    m2 = zeros(Int64, size(cell.m2))
    for i in eachindex(σ)
        c = σ[i]
        c == 0 && continue
        a = ntuple(q -> Int(cell.anchor[q, c]), N)
        CorePotts._accumulate!(m1, m2, c, min_image(lat, coordinates(lat, i), a), 1)
    end
    (m1 == cell.m1 && m2 == cell.m2) || return false
    cl = cell.cluster
    live = vol .> 0
    all(c -> !live[c] || (live[cl[c]] && cl[cl[c]] == cl[c]), 1:cap) || return false
    cell.cluster_volume == recompute_cluster_volume(σ, cl) || return false
    haskey(cell, :cluster_surface) || return true
    T = eltype(cell.cluster_surface)
    return cell.cluster_surface == recompute_cluster_surface(σ, cl, lat, ctx.surface; T)
end

"""`u` equals the reference `ref`: σ, the model, every column but the labels, and the
labels of live cells (a dead slot's label is not part of the state)."""
function cl_same(u, ref)
    (u.ownership == ref.ownership && u.model == ref.model) || return false
    for k in keys(ref.cell)
        k === :cluster && continue
        getfield(u.cell, k) == getfield(ref.cell, k) || return false
    end
    live = ref.cell.volume .> 0
    return u.cell.cluster[live] == ref.cell.cluster[live]
end

const CL_NONE = (;
    divisions = 0, deferred = 0, transitions = 0, removals = 0, clusters = 0, reroots = 0,
)

"""Step `prob` for `rounds` MCS, comparing every MCS with the reference (`ref`: its
keywords, the negative controls). Returns `(; same, recount, stats, rstats, cover,
integ)`: all MCS equal, all recounts exact, the integrator's statistics and the
reference's, and the reference's divided and re-rooted clusters."""
function cl_compare(
        prob, rounds; alg = SequentialCPM(), backend = CorePotts.CPU(), ref = (;)
    )
    integ = init(prob, alg; save_start = false, save_everystep = false, backend)
    D = integ.lcache.device
    D isa LifecyclePipeline || error("the model is outside the pipeline's slice")
    lc, ctx, T = integ.f.lifecycle, integ.ctx, eltype(D.rec.normal)
    rs = CL_NONE
    same, recount = true, true
    for _ in 1:rounds
        r = deepcopy(host(integ.state))
        mcs = Int(integ.t)
        k = reference_cluster_round!(r, lc, integ.p, ctx, integ.key, mcs, T; ref...)
        rs = map(+, rs, k)
        step!(integ)
        u = host(integ.state)
        same &= cl_same(u, r)
        recount &= cl_recount_ok(u, ctx.lattice, ctx)
    end
    current_state(integ)
    s = integ.stats.lifecycle
    stats = (; s.divisions, s.deferred, s.transitions, s.removals)
    rstats = (; rs.divisions, rs.deferred, rs.transitions, rs.removals)
    return (; same, recount, stats, rstats, cover = (; rs.clusters, rs.reroots), integ)
end

"""Run the lifecycle of `prob` alone for `rounds` MCS through a pipeline whose walk takes
fewer than `items` items per round, comparing every MCS with the reference under the same
bound. Returns `(; same, recount, stats, rstats, cover, regions)`, as `cl_compare`, and
the events that waited for their regions."""
function cl_bounded(prob, rounds, items)
    integ = init(prob, SequentialCPM(); save_start = false, save_everystep = false)
    lc, ctx, p, key, st = integ.f.lifecycle, integ.ctx, integ.p, integ.key, integ.state
    D = LifecyclePipeline(CorePotts.CPU(), st, lc, p, ctx, key, nothing; items)
    T = eltype(D.rec.normal)
    rs = CL_NONE
    same, recount = true, true
    for mcs in 1:rounds
        r = deepcopy(host(st))
        rs = map(+, rs, reference_cluster_round!(r, lc, p, ctx, key, mcs, T; items))
        CorePotts._run_pipeline!(D, lc, st, p, ctx, key, mcs, CorePotts.CPU())
        u = host(st)
        same &= cl_same(u, r)
        recount &= cl_recount_ok(u, ctx.lattice, ctx)
    end
    acc = Int.(D.dv.acc)
    I = CorePotts
    stats = (;
        divisions = acc[I._ACC_DIVISIONS], deferred = acc[I._ACC_DEFERRED],
        transitions = acc[I._ACC_TRANSITIONS], removals = acc[I._ACC_REMOVALS],
    )
    rstats = (; rs.divisions, rs.deferred, rs.transitions, rs.removals)
    cover = (; rs.clusters, rs.reroots)
    return (; same, recount, stats, rstats, cover, regions = acc[I._ACC_REGIONS])
end
include("shared/export_all.jl")
end

@testitem "lifecycle clusters: random models equal the serial reference" setup = [
    CP_lifecycle_clusters,
] tags = [:corepotts, :lifecycle] begin
    rng = Xoshiro(2026)
    r = (0.03, 0.05, 0.03, 0.05, 0.25, 0.1)
    cases = (
        (Lattice((40, 40)), 30, 8, 10, Float64),
        (Lattice((40, 28); boundary = (Periodic(), Closed())), 30, 6, 3, Int32),
        (Lattice((14, 14, 12)), 18, 5, 6, nothing),
    )
    for (lat, n, ncl, spare, S) in cases, dead_root in (false, true)
        prob = cl_problem(rng, lat; n, ncl, spare, r, S, dead_root)
        res = cl_compare(prob, 12)
        @test res.same
        @test res.recount
        @test res.stats == res.rstats
        @test res.stats.divisions > 0 && res.stats.deferred > 0
        @test res.cover.clusters > 0 && res.cover.reroots > 0
    end
end

@testitem "lifecycle clusters: a dividing cluster waits as one prefix" setup = [
    CP_lifecycle_clusters,
] tags = [:corepotts, :lifecycle] begin
    # every root of four sites or more divides its cluster in the first round, and nothing
    # else happens: the clusters take their daughters in root order while they fit (the
    # longest prefix), and a cluster divides whole or waits whole
    for spare in (0, 4, 9, 40)
        prob = cl_problem(
            Xoshiro(5), Lattice((40, 40)); n = 30, ncl = 8, spare,
            r = (0.0, 0.0, 0.0, 0.0, 1.0, 0.0)
        )
        u0 = host(prob.u0)
        cl, vol = u0.cell.cluster, u0.cell.volume
        m = count(>(0), vol)
        roots = filter(c -> cl[c] == c && vol[c] >= 4, 1:m)
        size = Dict(r => count(c -> cl[c] == r && vol[c] > 0, 1:m) for r in roots)
        fits, F = Int[], spare
        for r in roots
            size[r] <= F || break
            push!(fits, r)
            F -= size[r]
        end
        k = sum(r -> size[r], fits; init = 0)
        res = cl_compare(prob, 1)
        @test res.same && res.recount && res.stats == res.rstats
        @test res.stats.divisions == k
        @test res.stats.deferred == length(roots) - length(fits)
        @test res.cover.clusters == length(fits)
        # the daughters are the first `k` free slots
        g = host(res.integ.state).cell.generation
        @test findall(g .!= u0.cell.generation) == collect((m + 1):(m + k))
    end
end

@testitem "lifecycle clusters: events wait when their regions do not fit" setup = [
    CP_lifecycle_clusters,
] tags = [:corepotts, :lifecycle] begin
    rng = Xoshiro(31)
    for items in (500, 1000)
        prob = cl_problem(
            rng, Lattice((40, 40)); n = 30, ncl = 8, spare = 20,
            r = (0.03, 0.05, 0.03, 0.05, 0.3, 0.1), dead_root = true
        )
        res = cl_bounded(prob, 12, items)
        @test res.same
        @test res.recount
        @test res.stats == res.rstats
        @test res.regions > 0 && res.cover.clusters > 0
    end
end

@testitem "lifecycle clusters: launches, a dead root re-roots in a quiet round" setup = [
    CP_lifecycle_clusters,
] tags = [:corepotts, :lifecycle] begin
    using AllocCheck: check_allocs
    lat = Lattice((40, 40))
    cpu = CorePotts.CPU()
    run!(q, mcs) = CorePotts._run_pipeline!(
        q.lcache.device, q.f.lifecycle, q.state, q.p, q.ctx, q.key, mcs, cpu
    )
    quiet(dead_root) = init(
        cl_problem(
            Xoshiro(3), lat; n = 30, ncl = 8, spare = 6, r = (0, 0, 0, 0, 0, 0),
            dead_root
        ), SequentialCPM(); save_start = false
    )
    # trigger, prepare, count, spine; then the re-root (mark, rewrite) only when a root
    # is dead
    q = quiet(false)
    @test run!(q, 0) == 4
    q = quiet(true)
    st = q.state
    u0 = host(st)
    @test !cl_recount_ok(u0, lat, q.ctx)            # a live cell names a dead root
    @test run!(q, 0) == 6
    u = host(st)
    @test cl_recount_ok(u, lat, q.ctx)
    @test u.ownership == u0.ownership
    @test run!(q, 1) == 4
    # a round with events: the nine launches, the join, and the cluster launches before
    busy = init(
        cl_problem(
            Xoshiro(3), lat; n = 30, ncl = 8, spare = 60, r = (0, 1, 0, 0, 0, 0)
        ), SequentialCPM(); save_start = false
    )
    @test run!(busy, 0) == 12
    # no allocation of ours (as in the pipeline's check: the innermost frame of an
    # allocation's backtrace outside Base is in CorePotts' source)
    src = joinpath("CorePotts", "src")
    function ours(alloc)
        for sf in alloc.backtrace
            file = string(sf.file)
            (sf.file === :unknown || startswith(file, "./")) && continue
            return occursin(src, file)
        end
        return false
    end
    D = busy.lcache.device
    types = typeof.((D, busy.f.lifecycle, busy.state, busy.p, busy.ctx, busy.key, 1, cpu))
    @test isempty(filter(ours, check_allocs(CorePotts._run_pipeline!, types)))
    args = CorePotts._with_round(D.args, (; p = busy.p, mcs = 1))
    for f in (CorePotts._lc_cells_item!, CorePotts._lc_slot!)
        tt = f === CorePotts._lc_slot! ? (CorePotts._LcPrepare(), args, Int32(1)) :
            (args, 1, 1)
        @test isempty(filter(ours, check_allocs(f, typeof.(tt))))
    end
end

@testitem "lifecycle clusters: the serial reference on the device" setup = [
    CP_lifecycle_clusters,
] tags = [:corepotts, :lifecycle, :gpu, :device, :gpu_only] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        rng = Xoshiro(2027)
        r = (0.03, 0.05, 0.03, 0.05, 0.25, 0.1)
        cases = (
            (Lattice((40, 40)), 30, 8, 10, Float32),
            (Lattice((14, 14, 12)), 18, 5, 6, Int32),
        )
        for (lat, n, ncl, spare, S) in cases, dead_root in (false, true)
            prob = cl_problem(rng, lat; n, ncl, spare, r, S, dead_root, T = Float32)
            res = cl_compare(prob, 12; alg = CheckerboardCPM(), backend)
            @test res.same
            @test res.recount
            @test res.stats == res.rstats
            @test res.cover.clusters > 0 && res.cover.reroots > 0
        end
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end

@testitem "lifecycle clusters: negative controls" setup = [CP_lifecycle_clusters] tags = [
    :corepotts, :lifecycle,
] begin
    r = (0.03, 0.05, 0.03, 0.1, 0.3, 0.1)
    prob() = cl_problem(
        Xoshiro(17), Lattice((40, 40)); n = 30, ncl = 8, spare = 10, r, S = Int32
    )
    @test cl_compare(prob(), 8).same
    # a member that transitions by its root's rule, and daughters in id order (not the
    # root first), differ from the pipeline
    @test !cl_compare(prob(), 8; ref = (; member_rule = :root)).same
    @test !cl_compare(prob(), 8; ref = (; root_first = false)).same
    # a corrupted cluster tracker or label fails the recount
    res = cl_compare(prob(), 4)
    @test res.recount
    integ = res.integ
    u = host(integ.state)
    live = findall(>(0), u.cell.volume)
    c = live[findfirst(c -> u.cell.cluster[c] == c, live)]
    for name in (:cluster_volume, :cluster_surface)
        v = deepcopy(u)
        getfield(v.cell, name)[c] += 1
        @test !cl_recount_ok(v, integ.ctx.lattice, integ.ctx)
    end
    m = live[findfirst(x -> u.cell.cluster[x] != x, live)]
    v = deepcopy(u)
    v.cell.cluster[m] = m                           # a member made its own root
    @test !cl_recount_ok(v, integ.ctx.lattice, integ.ctx)
end
