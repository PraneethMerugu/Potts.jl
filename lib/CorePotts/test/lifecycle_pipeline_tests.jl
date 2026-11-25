# The lifecycle pipeline (`src/lifecycle_pipeline.jl`): division, removal and kind
# transition through the allocation scan and the site walk. Random models under frozen
# dynamics (only the lifecycle changes σ) step one MCS at a time; after every MCS the
# state must equal a serial host reference of the same rules in cell-id order
# (`shared/lifecycle_reference.jl`): ids, serials, generations, σ, kinds, columns and every
# tracker, and the statistics. The trackers are also recounted from σ after every MCS.
# Negative controls: a corrupted tracker fails the recount, and a reference whose
# `divide!` runs before the trackers are folded differs from the pipeline.

@testsetup module CP_lifecycle_pipeline
using Test, CorePotts, Random
using CorePotts: RNGKey, draw, uniform, stream_id, cell_entity, coordinates, min_image,
    in_domain, recompute_contact_count, LifecyclePipeline, NEXT_BIRTH
using SciMLBase: init, step!
include("shared/gg_model.jl")
include("shared/lifecycle.jl")
include("shared/lifecycle_reference.jl")

# a cell's draw in MCS `mcs` (stream `s`), keyed by its id and generation
cell_draw(st, key, mcs, c, s) = uniform(
    Float64, draw(key, mcs, cell_entity(c, st.cell.generation[c]), stream_id(s))[1]
)

# events of every kind, with rates `r`: removal, division, transitioning division,
# transition
function pl_trigger(r)
    return function (st, p, ctx, key, mcs, c)
        x = cell_draw(st, key, mcs, c, "pl.event")
        v = st.cell.volume[c]
        x < r[1] && return EVENT_REMOVE
        v >= 4 || return EVENT_NONE
        x < r[1] + r[2] && return EVENT_DIVIDE
        x < r[1] + r[2] + r[3] && return CorePotts.transitioning(EVENT_DIVIDE)
        x < r[1] + r[2] + r[3] + r[4] && return EVENT_TRANSITION
        return EVENT_NONE
    end
end
pl_kind(st, p, ctx, key, mcs, c) = Int32(st.cell.kind[c] % 3 + 1)
function pl_daughter_kind(st, p, ctx, key, mcs, c, k)
    return cell_draw(st, key, mcs, c, "pl.daughter") < 0.5 ? k : Int32(k % 3 + 1)
end
# `divide!` reads the split's trackers: the daughter's volume and the parent's surface
function pl_divide!(st, p, ctx, key, mcs, parent, daughter)
    st.cell.target[parent] = st.cell.volume[parent]
    st.cell.target[daughter] = st.cell.volume[daughter]
    st.cell.tag[daughter] = st.cell.tag[parent] + 1
    return nothing
end

# a random ownership: Voronoi cells of `n` seeds, with medium at a fraction of the sites
function pl_ownership(rng, lat, n, medium)
    seeds = [Tuple(rand(rng, 1:lat.dims[q]) for q in 1:ndims(lat)) for _ in 1:n]
    σ = zeros(Int32, lat.dims)
    for i in eachindex(σ)
        rand(rng) < medium && continue
        x = coordinates(lat, i)
        σ[i] = argmin(c -> sum(abs2, min_image(lat, x, seeds[c])), 1:n)
    end
    return σ
end

"""A random model on `lat`: `n` cells, `spare` free slots, the rates `r`, a surface and
two contact counts, a birth counter, `frozen` sites of kind 3 when `frozen`."""
function pl_problem(rng, lat; n, spare, r, frozen = false, normal = AlongMinorAxis())
    σ = pl_ownership(rng, lat, n, 0.15)
    used = sort!(unique(filter(>(0), vec(σ))))
    remap = zeros(Int32, n)
    remap[used] .= 1:length(used)
    σ .= map(c -> c == 0 ? Int32(0) : remap[c], σ)
    m = length(used)
    kinds = rand(rng, Int32(1):Int32(3), m)
    cap = m + spare
    masks = (UInt64(0b0011), UInt64(0b1100))
    cell = merge(
        init_moments(σ, lat, m),
        (;
            surface = recompute_contact_count(σ, kinds, lat, Moore(1), typemax(UInt64), m),
            n_a = recompute_contact_count(σ, kinds, lat, Moore(1), masks[1], m),
            n_b = recompute_contact_count(σ, kinds, lat, VonNeumann(1), masks[2], m),
            target = Float64.(1:m), tag = zeros(Int32, m), birth = Int32.(1:m),
        )
    )
    st = with_capacity(
        initial_state(σ, kinds; cell, model = (; NEXT_BIRTH => Int32[m + 1])), cap
    )
    lc = Lifecycle(
        pl_trigger(r); kind = pl_kind, daughter_kind = pl_daughter_kind,
        divide! = pl_divide!, normal
    )
    f = CPMFunction(
        gg_delta_H; commit! = gg_commit!, temperature = gg_temperature,
        constraint = frozen_dynamics, lifecycle = lc,
        sys = frozen ? FrozenKind(3) : nothing
    )
    cc = ContactCounts(
        (
            ContactCount(:n_a, Moore(1), masks[1]),
            ContactCount(:n_b, VonNeumann(1), masks[2]),
        )
    )
    kw = frozen ? (; frozen = fk_mask(st, 3)) : (;)
    return PottsProblem(
        f, st, lat, (0, 1000), gg_params(); relations = (;
            surface = Moore(1),
            contact_counts = cc,
        ), seed = rand(rng, 1:(10^6)), kw...
    )
end

host(u) = (;
    ownership = Array(u.ownership), cell = map(Array, u.cell), model = map(Array, u.model),
)

"""The trackers of state `u` against a recount from its σ: the volume, the surface, the
contact counts and the moments about each cell's own anchor (centered)."""
function recount_ok(u, lat, ctx)
    σ, cell = u.ownership, u.cell
    cap = length(cell.kind)
    vol = zeros(Int32, cap)
    foreach(c -> c > 0 && (vol[c] += 1), σ)
    vol == cell.volume || return false
    S = recompute_contact_count(σ, cell.kind, lat, Moore(1), typemax(UInt64), cap)
    cell.surface == S || return false
    cc = CorePotts._contact_counts(ctx)
    for (x, col) in zip(cc.counts, CorePotts._count_columns(u, cc))
        col == recompute_contact_count(σ, cell.kind, lat, x.relation, x.mask, cap) ||
            return false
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
    return m1 == cell.m1 && m2 == cell.m2
end

"""Step `prob` for `rounds` MCS, comparing every MCS with the reference (`divide_first`:
the reference's `divide!` runs before its trackers are recounted, a negative control).
Returns `(; same, recount, stats, rstats)`: all MCS equal, all recounts exact, the
integrator's statistics and the reference's."""
function pl_compare(prob, rounds; alg = SequentialCPM(), divide_first = false)
    integ = init(prob, alg; save_start = false, save_everystep = false)
    D = integ.lcache.device
    D isa LifecyclePipeline || error("the model is outside the pipeline's slice")
    lc, ctx, lat = integ.f.lifecycle, integ.ctx, integ.ctx.lattice
    T = eltype(D.keep.rec.normal)
    refresh = CorePotts._lc_refresh(integ.f.sys, ctx.mobility)
    rs = (; divisions = 0, deferred = 0, transitions = 0, removals = 0)
    same, recount = true, true
    for _ in 1:rounds
        ref = deepcopy(host(integ.state))
        fz = refresh === nothing ? nothing : copy(Array(refresh.frozen))
        mcs = Int(integ.t)
        k = reference_round!(
            ref, lc, integ.p, ctx, integ.key, mcs, T;
            frozen = fz, fkinds = refresh === nothing ? () : refresh.kinds, divide_first
        )
        rs = map(+, rs, k)
        step!(integ)
        u = host(integ.state)
        same &= u.ownership == ref.ownership && u.cell == ref.cell && u.model == ref.model
        fz === nothing || (same &= Array(refresh.frozen) == fz)
        recount &= recount_ok(u, lat, ctx)
    end
    s = integ.stats.lifecycle
    stats = (; s.divisions, s.deferred, s.transitions, s.removals)
    return (; same, recount, stats, rstats = rs, integ)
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
        q.lcache.device, lc, st, q.p, q.ctx, q.key, 0, CorePotts.CPU()
    ) == 2
    @test CorePotts._run_pipeline!(
        D, a.f.lifecycle, a.state, a.p, a.ctx, a.key, 1, CorePotts.CPU()
    ) in (2, 9)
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
    types = typeof.((D, a.f.lifecycle, a.state, a.p, a.ctx, a.key, 1, CorePotts.CPU()))
    @test isempty(filter(ours, check_allocs(CorePotts._run_pipeline!, types)))
    args = CorePotts._with_round(D.args, (; p = a.p, mcs = 1))
    @test isempty(
        filter(ours, check_allocs(CorePotts._lc_cells_item!, typeof.((args, 1, 1))))
    )
end
