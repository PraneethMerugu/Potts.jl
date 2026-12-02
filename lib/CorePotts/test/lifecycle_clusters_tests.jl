# Compartment clusters in the lifecycle pipeline (`src/lifecycle_pipeline.jl`): cluster
# division, removal, transition and re-rooting. Random models with clusters of nearby
# cells, under frozen dynamics, step one MCS at a time; after every MCS the state must
# equal a serial host reference of the same rules in cell-id order
# (`shared/lifecycle_cluster_reference.jl`), and the trackers (the cluster volume and
# surface too) must equal a recount from σ. The models cover rule-carrying events (a
# member transitions by its own rule and divides by its root's), a root that is dead
# before the round, roots removed during it, free slots too few for every dividing
# cluster, a walk bound small enough that events wait for their regions, a float cluster
# surface over a weighted relation (dyadic weights, so its sums are exact), and a cluster
# plane that leaves a root or its daughter empty; on the CPU and on a device (and on four
# CPU threads in the Potts suite, `test/lifecycle_clusters_threads_tests.jl`). Negative
# controls: a reference that transitions a member by its root's rule, or gives the
# daughters in id order, differs from the pipeline; a corrupted cluster tracker or label
# fails the recount.

@testsetup module CP_lifecycle_clusters
include("shared/lifecycle_clusters.jl")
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

@testitem "lifecycle clusters: Int64 site indices equal the serial reference" setup = [
    CP_lifecycle_clusters,
] tags = [:corepotts, :lifecycle] begin
    # the width of a lattice of 2³¹ − 1 sites or more, on small lattices
    rng = Xoshiro(2034)
    r = (0.03, 0.05, 0.03, 0.05, 0.25, 0.1)
    cases = (
        (Lattice((40, 40)), 30, 8, 10, Float64),
        (Lattice((14, 14, 12)), 18, 5, 6, Int32),
    )
    wide_sites() do
        for (lat, n, ncl, spare, S) in cases, dead_root in (false, true)
            res = cl_compare(cl_problem(rng, lat; n, ncl, spare, r, S, dead_root), 12)
            @test wide_walk(res.integ.lcache.device.walk)
            @test res.same && res.recount && res.stats == res.rstats
            @test res.stats.divisions > 0 && res.cover.clusters > 0
        end
    end
end

@testitem "lifecycle clusters: a float cluster surface over a weighted relation" setup = [
    CP_lifecycle_clusters,
] tags = [:corepotts, :lifecycle] begin
    rng = Xoshiro(2028)
    r = (0.03, 0.05, 0.03, 0.05, 0.25, 0.1)
    rel = Weighted(Moore(1), o -> sum(abs, o) == 1 ? 1.0 : 0.5)
    cases = (
        (Lattice((40, 40)), 30, 8, 10, Float64),
        (Lattice((14, 14, 12)), 18, 5, 6, Float32),
    )
    for (lat, n, ncl, spare, S) in cases, dead_root in (false, true)
        prob = cl_problem(rng, lat; n, ncl, spare, r, S, dead_root, rel)
        res = cl_compare(prob, 12)
        @test res.same
        @test res.recount
        @test res.stats == res.rstats
        @test res.stats.divisions > 0 && res.cover.clusters > 0
    end
end

@testitem "lifecycle clusters: optional cluster columns of any number type" setup = [
    CP_lifecycle_clusters,
] tags = [:corepotts, :lifecycle] begin
    # no cluster volume, a cluster surface without a surface relation (not kept: it stays
    # as it was) and a cluster volume of another type, on the pipeline
    rng = Xoshiro(2030)
    r = (0.03, 0.05, 0.03, 0.05, 0.25, 0.1)
    cases = (
        (; V = nothing), (; S = Float64, surface = false), (; V = Int64), (; V = Float64),
    )
    for lat in (Lattice((40, 40)), Lattice((14, 14, 12))), kw in cases
        prob = cl_problem(rng, lat; n = 30, ncl = 8, spare = 10, r, dead_root = true, kw...)
        res = cl_compare(prob, 12)
        @test res.integ.lcache.device isa LifecyclePipeline
        @test res.same
        @test res.recount
        @test res.stats == res.rstats
        @test res.stats.divisions > 0 && res.cover.clusters > 0 && res.cover.reroots > 0
        u = host(res.integ.state)
        @test haskey(u.cell, :cluster_volume) == (get(kw, :V, Int32) !== nothing)
        if haskey(kw, :V) && kw.V !== nothing
            @test eltype(u.cell.cluster_volume) === kw.V
        end
        haskey(kw, :surface) &&
            @test u.cell.cluster_surface == host(prob.u0).cell.cluster_surface
    end
end

@testitem "lifecycle clusters: a weighted cluster surface on the device" setup = [
    CP_lifecycle_clusters,
] tags = [:corepotts, :lifecycle, :gpu, :device, :gpu_only] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        rng = Xoshiro(2029)
        r = (0.03, 0.05, 0.03, 0.05, 0.25, 0.1)
        rel = Weighted(Moore(1), o -> sum(abs, o) == 1 ? 1.0 : 0.5)
        for lat in (Lattice((40, 40)), Lattice((14, 14, 12)))
            prob = cl_problem(
                rng, lat; n = 24, ncl = 6, spare = 6, r, S = Float32, rel, T = Float32
            )
            res = cl_compare(prob, 12; alg = CheckerboardCPM(), backend)
            @test res.same
            @test res.recount
            @test res.stats == res.rstats
        end
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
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
        q.lcache.device, q.f.lifecycle, q.state, q.p, q.ctx, q.key, mcs, cpu, nothing
    )
    quiet(dead_root) = init(
        cl_problem(
            Xoshiro(3), lat; n = 30, ncl = 8, spare = 6, r = (0, 0, 0, 0, 0, 0),
            dead_root
        ), SequentialCPM(); save_start = false
    )
    # trigger, prepare, count; then the re-root (mark, rewrite) only when a root
    # is dead
    q = quiet(false)
    @test run!(q, 0) == 3
    q = quiet(true)
    st = q.state
    u0 = host(st)
    @test !cl_recount_ok(u0, lat, q.ctx)            # a live cell names a dead root
    @test run!(q, 0) == 5
    u = host(st)
    @test cl_recount_ok(u, lat, q.ctx)
    @test u.ownership == u0.ownership
    @test run!(q, 1) == 3
    # a round with events: the eight launches, the join, the cluster launches before and
    # the re-root (its work items return at once when no root died)
    busy = init(
        cl_problem(
            Xoshiro(3), lat; n = 30, ncl = 8, spare = 60, r = (0, 1, 0, 0, 0, 0)
        ), SequentialCPM(); save_start = false
    )
    @test run!(busy, 0) == 13
    # no allocation of ours (as in the pipeline's check: the innermost frame of an
    # allocation's backtrace outside Base is in CorePotts' source)
    src = joinpath("CorePotts", "src")
    # The box pass keeps per-item memory across its barriers (`@private`). For a kernel
    # whose type leaves the workgroup size open, KernelAbstractions' CPU backend takes that
    # memory from the heap, and what the pass reads from it is boxed: allowed, as its
    # launch path's allocations are.
    box_pass(alloc) = any(
        sf -> sf.func === Symbol("cpu__walk_boxes!") ||
            occursin("_walk_tuple_set!", string(sf.func)),
        alloc.backtrace
    )
    # the drain of a near-full event log appends to the host records (D-373): allowed, as
    # in `lifecycle_pipeline_tests.jl`
    drain(alloc) = any(sf -> sf.func === :_drain_log!, alloc.backtrace)
    function ours(alloc)
        (box_pass(alloc) || drain(alloc)) && return false
        for sf in alloc.backtrace
            file = string(sf.file)
            (sf.file === :unknown || startswith(file, "./")) && continue
            return occursin(src, file)
        end
        return false
    end
    D = busy.lcache.device
    types = typeof.(
        (D, busy.f.lifecycle, busy.state, busy.p, busy.ctx, busy.key, 1, cpu, nothing)
    )
    @test isempty(filter(ours, check_allocs(CorePotts._run_pipeline!, types)))
    args = CorePotts._with_round(D.args, (; p = busy.p, mcs = 1))
    for f in (CorePotts._lc_cells_item!, CorePotts._lc_slot!)
        tt = f === CorePotts._lc_slot! ? (CorePotts._LcPrepare(), args, Int32(1)) :
            (args, 1, 1)
        @test isempty(filter(ours, check_allocs(f, typeof.(tt))))
    end
end

@testitem "lifecycle clusters: a root that the cluster plane empties re-roots" setup = [
    CP_lifecycle_clusters,
] tags = [:corepotts, :lifecycle] begin
    # cluster {1, 2, 3} in a row along x, root 1 at one end and member 2 across the
    # cluster centroid (x = 20.5); the plane is normal to x. Root 1 at the low end keeps
    # all its sites, so its daughter 4, the new cluster's root, is empty; at the high end
    # all its sites go to daughter 4, so root 1 is empty. Either way the round re-roots
    # (mark and rewrite: two launches more than the busy round's eleven).
    lat = Lattice((40, 30))
    cpu = CorePotts.CPU()
    function directed(root_low)
        σ = zeros(Int32, 40, 30)
        lo, hi = root_low ? (1, 3) : (3, 1)
        σ[5:10, 10:20] .= lo
        σ[11:30, 10:20] .= 2
        σ[31:36, 10:20] .= hi
        trig(st, p, ctx, key, mcs, c) =
            c == 1 ? ruled_event(EVENT_DIVIDE_CLUSTER, Int32(1)) : EVENT_NONE
        along_x(st, p, ctx, key, mcs, c) = (1.0, 0.0)
        return cl_problem(
            Xoshiro(1), lat; spare = 3, own = (σ, [1, 1, 1], Int32[2, 1, 1]),
            trigger = trig, cluster_normal = along_x
        )
    end
    for root_low in (true, false)
        q = init(directed(root_low), SequentialCPM(); save_start = false)
        n = CorePotts._run_pipeline!(
            q.lcache.device, q.f.lifecycle, q.state, q.p, q.ctx, q.key, 0, cpu, nothing
        )
        u = host(q.state)
        @test n == 13
        @test u.cell.volume[root_low ? 4 : 1] == 0
        @test count(>(0), u.cell.volume) == 4
        # every live cell names a live root
        @test cl_recount_ok(u, lat, q.ctx)
        res = cl_compare(directed(root_low), 1)
        @test res.same && res.recount
        @test res.stats.divisions == 3 && res.cover.reroots == 1
    end
end

@testitem "lifecycle clusters: the event log records every daughter" setup = [
    CP_lifecycle_clusters,
] tags = [:corepotts, :lifecycle] begin
    # D-350, D-373: a dividing cluster's root wants a daughter for each of its live members
    # (`nmem`), and each other member is an event without one, so a round's daughters are
    # at most its events (`taken ≤ E`) with clusters too
    rng = Xoshiro(2043)
    r = (0.03, 0.05, 0.03, 0.05, 0.25, 0.1)
    cases = ((Lattice((40, 40)), 30, 8, 10), (Lattice((14, 14, 12)), 18, 5, 6))
    for (lat, n, ncl, spare) in cases, dead_root in (false, true)
        prob = cl_problem(rng, lat; n, ncl, spare, r, dead_root)
        res = log_rounds(prob, 12)
        @test res.complete && res.parents && res.contract && res.lost == 0
        @test !isempty(res.records) && res.gaps == 0
    end
    # every root of four sites or more divides its cluster and nothing else happens: each
    # event is a member, so the daughters equal the events (the contract is tight)
    for dead_root in (false, true)
        prob = cl_problem(
            Xoshiro(5), Lattice((40, 40)); n = 30, ncl = 8, spare = 40,
            r = (0.0, 0.0, 0.0, 0.0, 1.0, 0.0), dead_root
        )
        res = log_rounds(prob, 1)
        @test res.complete && res.parents && res.contract && res.lost == 0
        @test !isempty(res.records) && res.gaps == 0
        dead_root || @test length(res.records) == res.events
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

@testitem "lifecycle clusters: Int64 site indices on the device" setup = [
    CP_lifecycle_clusters,
] tags = [:corepotts, :lifecycle, :gpu, :device, :gpu_only] begin
    if PottsDevices.on_device()
        backend = PottsDevices.device_backend()
        rng = Xoshiro(2035)
        r = (0.03, 0.05, 0.03, 0.05, 0.25, 0.1)
        cases = (
            (Lattice((40, 40)), 30, 8, 10, Float32),
            (Lattice((14, 14, 12)), 18, 5, 6, Int32),
        )
        wide_sites() do
            for (lat, n, ncl, spare, S) in cases
                prob = cl_problem(
                    rng, lat; n, ncl, spare, r, S, dead_root = true, T = Float32
                )
                res = cl_compare(prob, 12; alg = CheckerboardCPM(), backend)
                @test wide_walk(res.integ.lcache.device.walk)
                @test res.same && res.recount && res.stats == res.rstats
                @test res.cover.clusters > 0
            end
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
