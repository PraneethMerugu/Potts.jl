# The lifecycle tracker oracle (#213): the fixtures of test/lifecycle_oracle_tests.jl and
# its companions. Every tracker of a state must equal a recount from its ownership σ (and
# the cell columns `kind` and `cluster`) after every lifecycle stage. The recount is in
# shared/lifecycle_oracle_recount.jl, the null-sweep models in
# shared/lifecycle_oracle_models.jl; here the lattices, the CorePotts fixture, the fixtures
# of the matrix and the per-pair store checks.

@testsetup module LifecycleOracleSetup
using Potts, Test
using Potts: CorePotts
using StableRNGs: StableRNG
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))
include(joinpath(@__DIR__, "shared", "lifecycle_oracle_recount.jl"))

include(joinpath(@__DIR__, "shared", "lifecycle_oracle_models.jl"))

"""
The three lattices of the matrix, `(name, keywords of the model)`: sizes that are not
multiples of the checkerboard's blocks, with unequal axes; the 3D lattice is closed on its
third axis (the layouts touch its face `z = 1`), the others are periodic.
"""
const LATTICES = (
    ("square", (; dims = (30, 25), geometry = Square())),
    ("hex", (; dims = (26, 29), geometry = Hexagonal())),
    ("3D, closed z", (; dims = (26, 25, 9), boundary = (Periodic(), Periodic(), Closed()))),
)

"""The CorePotts lattice of the model keywords `kw` of `LATTICES`."""
cp_lattice(kw) = CorePotts.Lattice(kw.dims; Base.structdiff(kw, NamedTuple{(:dims,)})...)

# ---------------------------------------------------------------------------------------
# The CorePotts-level fixture: the declared site sums and minima (the DSL declares
# neither) with every built-in tracker, a frozen sweep and a hand-written trigger

"""Copies count nothing: every copy is refused by the constraint, so `commit!` keeps the
volume and the moments only to type-check."""
function cp_commit!(st, p, prop, ctx)
    CorePotts.commit_volume!(st, p, prop, ctx)
    CorePotts.commit_moments!(st.cell, ctx, prop)
    return nothing
end
cp_energy(st, p, prop, ctx) = zero(p.T)
cp_temperature(st, p, prop, ctx) = one(p.T)
cp_frozen(st, p, prop, ctx) = false

# the events of `cp_problem`: as in `OLife` (division at MCS 1, removal at 2, transition
# of kind 1 cells to kind 2 at 3 (cell 5, kind 3, has the flag but stays), all at once at
# 4)
function cp_trigger(st, p, ctx, key, mcs, c)
    c > 8 && return CorePotts.EVENT_NONE
    e = p.events[c]
    t = p.times[c]
    mcs == t || return CorePotts.EVENT_NONE
    e == 3 && st.cell.kind[c] != Int32(1) && return CorePotts.EVENT_NONE
    return e == 1 ? CorePotts.EVENT_DIVIDE : e == 2 ? CorePotts.EVENT_REMOVE :
        CorePotts.EVENT_TRANSITION
end
cp_kind(st, p, ctx, key, mcs, c) = Int32(2)

"""
The CorePotts problem on `OLife`'s blocks (`life_blocks(dims)`) on the lattice `lat`, with
a declared site sum and site minimum of the site field `v` of type `V` (random, seeded),
the contact counts of the partner kinds {2} and {0} over `Moore(1)`, the surface, both
Euler columns and both pieces columns. With `store = true` it also keeps the per-pair
contact store (`ContactPairs(Moore(1))`, with the contact-point sums); with `lifecycle =
false` it has no lifecycle.
"""
function cp_problem(lat; T = Float64, V = T, seed = 1, store = false, lifecycle = true)
    dims = Tuple(lat.dims)
    σ = life_blocks(dims)
    kinds = Int32[1, 1, 2, 1, 3, 1, 2, 1]
    cap = 16
    rng = StableRNG(seed)
    v = V <: Integer ? V.(rand(rng, -500:500, dims)) :
        V.(rand(rng, Float32, dims) .* 10 .- 5)
    s, _, m = recount_site_values(σ, v, cap)
    n = length(kinds)
    # the trackers start as a recount from σ (here, the package's own: the start state is
    # not what the oracle tests)
    rel = CorePotts.relation(Moore(1), lat)
    mom = CorePotts.init_moments(σ, lat, n)
    pairs = store ?
        CorePotts.contact_pair_state(σ, lat, rel, n; degree = 8, anchor = mom.anchor) :
        (; cell = (;), model = (;))
    cell = merge(
        mom,
        (;
            surface = CorePotts.recompute_surface(σ, lat, rel, n; T),
            n_b = CorePotts.recompute_contact_count(σ, kinds, lat, rel, 0b100, n),
            n_m = CorePotts.recompute_contact_count(σ, kinds, lat, rel, 0b1, n),
            euler = CorePotts.recompute_euler(σ, lat, Val(:face), n),
            euler_full = CorePotts.recompute_euler(σ, lat, Val(:full), n),
            vsum = V.(s[1:n]), vmin = V[m[c] for c in 1:n], vstale = falses(n),
        ),
        NamedTuple{(:pieces, :largest_piece)}(
            CorePotts.recompute_pieces(σ, lat, Val(false), n)
        ),
        NamedTuple{(:pieces_full, :largest_piece_full)}(
            CorePotts.recompute_pieces(σ, lat, Val(true), n)
        ),
        pairs.cell,
    )
    st = CorePotts.with_capacity(
        CorePotts.initial_state(σ, kinds; cell, site = (; v), pairs.model), cap
    )
    lc = CorePotts.Lifecycle(
        cp_trigger; normal = CorePotts.AlongMinorAxis{T}(), kind = cp_kind,
        sums = (CorePotts.SiteSum(:vsum, :v),),
        mins = (CorePotts.SiteMin(:vmin, :vstale, :v),)
    )
    f = CorePotts.CPMFunction(
        cp_energy; commit! = cp_commit!, temperature = cp_temperature,
        constraint = cp_frozen, (lifecycle ? (; lifecycle = lc) : (;))...
    )
    counts = CorePotts.ContactCounts(
        (
            CorePotts.ContactCount(:n_b, Moore(1), 0b100; kinds = 4),
            CorePotts.ContactCount(:n_m, Moore(1), 0b1; kinds = 4),
        )
    )
    #           1  2  3  4  5  6  7  8
    events = (1, 1, 2, 3, 3, 1, 2, 1)
    times = (1, 1, 2, 3, 3, 4, 4, 4)
    p = (; T = T(1), events, times)
    relations = (; surface = Moore(1), contact_counts = counts)
    if store
        relations = merge(relations, (; contact_pairs = CorePotts.ContactPairs(Moore(1))))
    end
    return CorePotts.PottsProblem(f, st, lat, (0, 6), p; relations)
end

# ---------------------------------------------------------------------------------------
# The fixtures of the matrix and the check

const DSL_TRACKERS = (:volume, :moments, :contacts, :surface, :euler, :euler_full)

# the partner kind sets of each model's contact counts, written out (0 the medium)
const KINDS_B_MEDIUM = ((2,), (0,))   # OLife: B, medium; the CorePotts fixture: 2, 0
const KINDS_B = ((2,),)               # ORetire, OCreate, OChain: B
const KINDS_X = ((3,),)               # OCluster: X
const KINDS_LAMELLIPODIUM = ((2,),)   # OConvert: lamellipodium

"""
The fixture `name` on the lattice `(lname, kw)` of `LATTICES`: `prob`, the MCSs to run
`n`, the stages `stages` (`event => stage index`; stage `k` follows MCS `k - 2`), the steps
that may move σ `moves` (step `k` runs MCS `k - 1`), the trackers that every stage must
hold, the oracle's keywords, and `happened(res)`: whether the events ran. With `store =
true`, the model with the per-pair contact store (`:life`, `:create`, `:convert` and the
CorePotts `:declared`), and the oracle checks it.
"""
function fixture(name::Symbol, lattice; T = Float64, store = false)
    lname, kw = lattice
    dims = kw.dims
    hex = get(kw, :geometry, Square()) isa Hexagonal
    # a hexagonal lattice has one Euler and one pieces complex (the face columns)
    drop(ts) = hex ? Tuple(k for k in ts if !(k in (:euler_full, :pieces_full))) : ts
    st = s -> s.stats
    vol(r, k) = r.cells[k].volume
    store && !(name in (:life, :create, :convert, :declared)) &&
        throw(ArgumentError("no store variant of fixture $name"))
    if name === :life
        prob = life_problem((store ? OLifeStore : OLife)(; name, kw...), dims; T)
        stages = (
            "division" => 3, "removal" => 4, "kind-masked transition" => 5,
            "division, removal and transition at once" => 6, "quiet MCS" => 7,
        )
        return (;
            prob, n = 6, stages, moves = (2, 3, 4, 5),
            oracle = (; contacts = KINDS_B_MEDIUM, pairs = store),
            trackers = drop((DSL_TRACKERS..., :pieces, :pieces_full)),
            happened = r -> (st(r).divisions, st(r).removals, st(r).transitions) ==
                (4, 2, 2) && r.cells[end].kind[4] == 2 && r.cells[end].kind[5] == 3,
        )
    elseif name === :deferred
        prob = deferred_problem(OLife(; name, kw...), dims; T)
        stages = (
            "a division waits for a free slot (capacity 9); its transition runs" => 3,
            "removal; the division waits again" => 4,
            "the waited division takes the freed slot" => 5, "quiet MCS" => 6,
        )
        return (;
            prob, n = 5, stages, moves = (2, 3, 4), oracle = (; contacts = KINDS_B_MEDIUM),
            trackers = drop((DSL_TRACKERS..., :pieces, :pieces_full)),
            happened = r -> (st(r).divisions, st(r).removals, st(r).transitions) ==
                (2, 1, 1) && st(r).deferred == 2 && vol(r, 3)[2] == vol(r, 2)[2] &&
                r.cells[3].kind[2] == 2 && vol(r, 3)[9] > 0 &&
                vol(r, 4)[2] == vol(r, 2)[2] && vol(r, 4)[3] == 0 &&
                vol(r, 5)[2] < vol(r, 2)[2] && vol(r, 5)[3] > 0,
        )
    elseif name === :retire
        prob = retire_problem(ORetire(; name, kw...), dims; T)
        stages = (
            "retirement into a cell (chain, cycle, held round)" => 4, "quiet MCS" => 5,
        )
        return (;
            prob, n = 4, stages, moves = (3,), oracle = (; contacts = KINDS_B),
            trackers = drop(DSL_TRACKERS),
            happened = r -> (
                st(r).divisions, st(r).removals, st(r).transitions,
                st(r).remove_unresolved,
            ) == (1, 9, 1, 2),
        )
    elseif name === :cluster
        prob = cluster_problem(OCluster(; name, kw...), dims; T)
        stages = (
            "cluster division" => 3, "root removal (re-rooting)" => 4,
            "kind-masked transition" => 5, "quiet MCS" => 6,
        )
        return (;
            prob, n = 5, stages, moves = (2, 3, 4), oracle = (; contacts = KINDS_X),
            trackers = drop((DSL_TRACKERS..., :pieces, :clusters)),
            happened = r -> begin
                # the daughters of 1 and 2 (the new slots) form one new cluster, rooted at
                # one of them; 1 and 2 keep the root 1. After the root 3 retires, 4 and 5
                # share a root, one of them.
                c2, c3, c4 = r.cells[2], r.cells[3], r.cells[4]
                born(c) = c3.volume[c] > 0 && c2.volume[c] == 0
                new = findall(born, eachindex(c3.volume))
                (st(r).divisions, st(r).removals, st(r).transitions) == (2, 1, 1) &&
                    length(new) == 2 && c3.cluster[new[1]] == c3.cluster[new[2]] &&
                    c3.cluster[new[1]] in new && c3.cluster[1] == c3.cluster[2] == 1 &&
                    sort(c3.kind[new]) == [1, 2] && c4.cluster[4] == c4.cluster[5] &&
                    c4.cluster[4] in (4, 5) && r.cells[end].kind[5] == 3 &&
                    r.cells[end].kind[6] == 1
            end,
        )
    elseif name === :convert
        prob = convert_problem((store ? OConvertStore : OConvert)(; name, kw...), dims; T)
        stages = ("@convert_sites: existing, fresh and deferred targets" => 4, "quiet MCS" => 5)
        return (;
            prob, n = 4, stages, moves = (3,),
            oracle = (; contacts = KINDS_LAMELLIPODIUM, pairs = store),
            trackers = drop((DSL_TRACKERS..., :clusters)),
            happened = r -> begin
                v0, v1 = vol(r, 3), vol(r, 4)
                v1[2] > v0[2] && v0[5] == 0 && v1[5] > 0 && v1[4] == v0[4] &&
                    r.cells[4].kind[5] == 2 && st(r).conversions_deferred == 1
            end,
        )
    elseif name === :chain
        prob = chain_problem(OChain(; name, kw...), dims; T)
        stages = (
            "@convert_sites: a chain, a cycle, a target of another kind" => 4, "quiet MCS" => 5,
        )
        # each converting cell gives its first column (3 sites, 9 on three layers) to its
        # `core`: the owners of the `sub` sites tell the cycle 4 ↔ 5 from no conversion
        k = 3 * (length(dims) == 3 ? 3 : 1)
        moved(σ) = all(c -> all(==(CHAIN_OWNER[c]), σ[chain_sub(dims, c)]), 1:8)
        return (;
            prob, n = 4, stages, moves = (3,), oracle = (; contacts = KINDS_B),
            trackers = drop(DSL_TRACKERS),
            happened = r -> vol(r, 4)[1:8] ==
                vol(r, 3)[1:8] .+ k .* [-1, 0, 1, 0, 0, -1, 1, 0] && moved(r.sigma[4]),
        )
    elseif name === :create
        sys = (store ? OCreateStore : OCreate)(; name, kw..., create_centers(kw)...)
        prob = create_problem(sys, dims; T)
        stages = (
            "@create (donor cells, the medium, a skipped event cell)" => 4,
            "@create across a periodic seam" => 5, "quiet MCS" => 6,
        )
        return (;
            prob, n = 5, stages, moves = (3, 4),
            oracle = (; contacts = KINDS_B, pairs = store), trackers = drop(DSL_TRACKERS),
            happened = r -> st(r).creations == 2 && st(r).create_skipped > 0 &&
                st(r).create_empty == 0 && st(r).divisions == 1 &&
                vol(r, 4)[1] < vol(r, 3)[1] && vol(r, 4)[2] < vol(r, 3)[2] &&
                vol(r, 5)[4] < vol(r, 4)[4],
        )
    elseif name in (:declared, :declared_int)
        V = name === :declared_int ? Int64 : T
        prob = cp_problem(cp_lattice(kw); T, V, store)
        stages = (
            "division" => 3, "removal" => 4, "kind-masked transition" => 5,
            "division and removal at once" => 6, "quiet MCS" => 7,
        )
        return (;
            prob, n = 6, stages, moves = (2, 3, 4, 5),
            oracle = (;
                contacts = KINDS_B_MEDIUM, contact_names = (:n_b, :n_m),
                sums = ((:vsum, :v),), mins = ((:vmin, :vstale, :v),), pairs = store,
            ),
            trackers = drop((DSL_TRACKERS..., :pieces, :pieces_full, :sums, :mins)),
            happened = r -> (st(r).divisions, st(r).removals, st(r).transitions) ==
                (4, 2, 1) && r.cells[end].kind[4] == 2 && r.cells[end].kind[5] == 3,
        )
    end
    throw(ArgumentError("no fixture $name"))
end

"""
The oracle of fixture `name` on `lattice` by `alg`, as a test set: σ moves only in the
event MCSs, the events ran, and every tracker equals its recount at every stage (and on
the initial state). `broken(tracker, stage)` marks the known failures (`@test_broken`).
Returns the run.
"""
function check_oracle(
        name, lattice, alg; backend = nothing, T = Float64, broken = (k, s) -> false
    )
    fx = fixture(name, lattice; T)
    res = oracle_run(fx.prob, alg, fx.n; backend, fx.oracle...)
    @test null_sweep(res, fx.moves)
    @test fx.happened(res)
    @testset "$event" for (event, s) in (("initial state" => 1), fx.stages...)
        for k in fx.trackers
            if broken(k, s)
                @test_broken res.stages[s][k] === true
            else
                @test res.stages[s][k] === true
            end
        end
    end
    return res
end

"""The known failures of the oracle on `main` (#213), by fixture and float type:
`(tracker, stage) -> Bool`."""
function known_broken(name, T)
    # #252: the declared Float64 site minimum (`SiteMin`) after an event round keeps the
    # minimum's high word and a zero low word in its order key (the empty key's low word
    # is 0, and the pass-2 atomic min of the low word keeps it): from the first division
    # on (stage 3), the event cells' minima are below their true minima. The Float32 and
    # Int64 minima are exact (`:declared` in Float32, `:declared_int`).
    name === :declared && T === Float64 && return (k, s) -> k === :mins && s >= 3
    return (k, s) -> false
end

# ---------------------------------------------------------------------------------------
# The per-pair contact store (D-383)

"""
The store with no lifecycle: on a 2D lattice the DSL model `OStore` (an `interfaces` term),
in 3D the CorePotts fixture without its lifecycle (the DSL refuses `interfaces` off 2D
lattices, src/compile.jl `_check_interface_term`). Runs 3 MCSs of the null sweep and
returns the run of `oracle_run`, with the store checked (`pairs = true`).
"""
function store_run(lattice, alg; backend = nothing, T = Float64)
    lname, kw = lattice
    if length(kw.dims) == 2
        prob = store_problem(OStore(; name = :store, kw...), kw.dims; T)
        return oracle_run(prob, alg, 3; backend, pairs = true)
    end
    prob = cp_problem(cp_lattice(kw); T, store = true, lifecycle = false)
    return oracle_run(
        prob, alg, 3; backend, pairs = true, contacts = KINDS_B_MEDIUM,
        contact_names = (:n_b, :n_m)
    )
end

"""
A store `cell` with one defect each, for the negative controls of `same_store`: a list of
`label => cell columns`. Each defect fails exactly one of its checks (a count or a sum
off, a partner replaced or a row dropped fail the rows; the others leave the rows of count
> 0 alone). Works on the row of the first cell with a filled slot and a free one.
"""
function store_defects(cell, N)
    P = cell.pair_cell
    D, cap = size(P)
    c = findfirst(c -> P[1, c] != 0 && P[D, c] == 0, 1:cap)
    k = count(!=(0), P[:, c])
    q = Int(P[1, c])
    # a live cell that is no partner of c
    o = findfirst(x -> x != c && cell.volume[x] > 0 && !(x in P[:, c]), 1:cap)
    slot(j) = ((j - 1) * N + 1):(j * N)
    function edit(f)
        w = map(copy, cell)
        f(w.pair_cell, w.pair_count, w.pair_sum)
        return w
    end
    function move!(P, C, S)
        P[k + 1, c], C[k + 1, c] = P[k, c], C[k, c]
        S[slot(k + 1), c] .= S[slot(k), c]
        P[k, c], C[k, c] = 0, 0
        return S[slot(k), c] .= 0
    end
    return [
        "a count off by one" => edit((P, C, S) -> C[1, c] += 1),
        "a sum off by one" => edit((P, C, S) -> S[1, c] += 1),
        "a partner replaced" => edit((P, C, S) -> P[1, c] = o),
        "a row dropped" =>
            edit((P, C, S) -> (P[k, c] = 0; C[k, c] = 0; S[slot(k), c] .= 0)),
        "a filled slot after a free one" => edit(move!),
        "a partner twice (count 0)" => edit((P, C, S) -> P[k + 1, c] = q),
        "a count of 0 with a sum" =>
            edit((P, C, S) -> (P[k + 1, c] = o; S[k * N + 1, c] = 1)),
        "a negative count" => edit((P, C, S) -> (P[k + 1, c] = o; C[k + 1, c] = -1)),
        "an empty slot with a count" => edit((P, C, S) -> C[k + 1, c] = 1),
    ]
end

# the refusal of the store under the lifecycle or a conversion pass (#215 lifts it): the
# DSL's `PottsCompileError`, CorePotts' `ArgumentError`; both name the store "not rebuilt"
function store_refused(e)
    return (e isa Potts.PottsCompileError || e isa ArgumentError) &&
        occursin("not rebuilt", sprint(showerror, e))
end

"""
The store oracle of fixture `name` (`:life`, `:create`, `:convert` on a 2D lattice,
`:declared` on any) with the store, by `alg`: `true` when σ moves only in the event MCSs,
the events ran, and at every stage the store equals the store of σ (`same_store`) and
every tracker of the fixture its recount; `:refused` while the problem is refused for the
store ("not rebuilt"); `false` otherwise. Any other error is thrown.
"""
function pair_store_oracle(name, lattice, alg; backend = nothing, T = Float64)
    # the DSL refuses when it builds the problem, CorePotts at `init`
    fx, res = try
        fx = fixture(name, lattice; T, store = true)
        fx, oracle_run(fx.prob, alg, fx.n; backend, fx.oracle...)
    catch e
        store_refused(e) || rethrow()
        return :refused
    end
    ok = all(s -> all(k -> s[k] === true, (fx.trackers..., :pairs)), res.stages)
    return ok && null_sweep(res, fx.moves) && fx.happened(res)
end

include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end
