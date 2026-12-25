# The setup of the cluster pipeline items (`lifecycle_clusters_tests.jl`, and the threaded
# item of the PottsDynamics suite): random cluster models, the recount and the oracle
# comparison. Included into a `@testsetup` module, which then includes `export_all.jl`.
using Test, CorePotts, Random
using CorePotts: volume_delta, EVENT_REMOVE, EVENT_NONE, EVENT_DIVIDE, EVENT_TRANSITION,
    EVENT_DIVIDE_CLUSTER, init_clusters, init_moments, with_capacity
using CorePotts: RNGKey, draw, uniform, stream_id, cell_entity, coordinates, min_image,
    recompute_contact_count, recompute_surface, LifecyclePipeline, NEXT_BIRTH,
    ruled_event, transitioning, recompute_cluster_volume, recompute_cluster_surface
using SciMLBase: init, step!
include("gg_model.jl")
include("lifecycle.jl")
include("lifecycle_reference.jl")
include("lifecycle_cluster_reference.jl")
include(joinpath(@__DIR__, "..", "..", "..", "..", "test", "shared", "devices.jl"))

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
    cv = haskey(st.cell, :cluster_volume) ? st.cell.cluster_volume[daughter] : 0
    st.cell.target[daughter] = st.cell.volume[daughter] + cv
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
`r`, a cluster surface of type `S` (or none), both surfaces over relation `rel` (the
cell surface in `Int32`, or in `T` when `rel` is weighted). `dead_root`: the root of the
first cluster with three members or more loses its sites before the run (its members
still name it). The cluster volume has type `V` (`nothing`: no cluster volume);
`surface = false` gives the problem no surface relation, so neither surface is kept. A
directed model passes `own = (σ, groups, kinds)` and its own `trigger`. `pieces`: the
pieces columns of `:face` and `:full` adjacency."""
function cl_problem(
        rng, lat; n = 0, ncl = 0, spare, r = (0, 0, 0, 0, 0, 0), S = Float64,
        dead_root = false, T = Float64, normal = AlongMinorAxis(),
        cluster_normal = AlongMinorAxis(), own = nothing, trigger = cl_trigger(r),
        rel = Moore(1), V = Int32, surface = true, pieces = ()
    )
    σ, groups, kinds = if own === nothing
        σr, gr = cl_ownership(rng, lat, n, ncl)
        σr, gr, rand(rng, Int32(1):Int32(3), length(gr))
    else
        own
    end
    m = length(groups)
    # the root: the lowest member of kind 2, so a root is often not its cluster's lowest id
    cl = init_clusters(σ, groups, lat; kind = kinds, prefer = (2,)).cluster
    if dead_root
        k = findfirst(c -> cl[c] == c && count(==(c), cl) >= 3, 1:m)
        σ[σ .== k] .= 0
    end
    clusters = (; cluster = cl)
    if V !== nothing
        cv = V.(recompute_cluster_volume(σ, cl))
        clusters = merge(clusters, (; cluster_volume = cv))
    end
    S === nothing || (
        clusters = merge(
            clusters,
            (; cluster_surface = recompute_cluster_surface(σ, cl, lat, rel; T = S)),
        )
    )
    cell = merge(
        init_moments(σ, lat, m), clusters,
        (;
            surface = recompute_surface(
                σ, lat, relation(rel, lat), m; T = rel isa Weighted ? T : Int32
            ),
            target = Int32.(1:m), tag = zeros(Int32, m), birth = Int64.(1:m),
        ),
        pieces_columns(σ, lat, m, pieces)
    )
    st = with_capacity(
        initial_state(σ, kinds; cell, model = (; NEXT_BIRTH => Int64[m + 1])), m + spare
    )
    lc = Lifecycle(
        trigger; kind = cl_kind, daughter_kind = cl_daughter_kind,
        divide! = cl_divide!, cluster_divide! = cl_cluster_divide!, normal,
        cluster_normal, rules = true
    )
    f = CPMFunction(
        cl_delta_H; commit! = gg_commit!, temperature = gg_temperature,
        constraint = frozen_dynamics, lifecycle = lc
    )
    return PottsProblem(
        f, st, lat, (0, 1000), gg_params(T);
        relations = surface ? (; surface = rel) : (;), seed = rand(rng, 1:(10^6))
    )
end

host(u) = (;
    ownership = Array(u.ownership), cell = map(Array, u.cell), model = map(Array, u.model),
)

"""The trackers of `u` against a recount from its σ: the volume, the surface, the moments
about each cell's anchor, the cluster volume and surface by label; and every live cell
names a live root (a cell that is its own cluster); and the pieces columns."""
function cl_recount_ok(u, lat, ctx)
    σ, cell = u.ownership, u.cell
    pieces_recount_ok(cell, σ, lat) || return false
    cap = length(cell.kind)
    vol = zeros(Int32, cap)
    foreach(c -> c > 0 && (vol[c] += 1), σ)
    vol == cell.volume || return false
    if haskey(ctx, :surface)
        S = recompute_surface(σ, lat, ctx.surface, cap; T = eltype(cell.surface))
        cell.surface == S || return false
    end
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
    haskey(cell, :cluster_volume) &&
        (cell.cluster_volume == recompute_cluster_volume(σ, cl) || return false)
    (haskey(cell, :cluster_surface) && haskey(ctx, :surface)) || return true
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
        CorePotts._run_pipeline!(D, lc, st, p, ctx, key, mcs, CorePotts.CPU(), nothing)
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
