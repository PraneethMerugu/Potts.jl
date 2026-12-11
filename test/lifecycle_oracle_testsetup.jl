# The lifecycle tracker oracle (#213): the recount from σ and the null-sweep models of
# test/lifecycle_oracle_tests.jl and its companions. Every tracker of a state must equal a
# recount from its ownership σ (and the cell columns `kind` and `cluster`) after every
# lifecycle stage. The recount is in shared/lifecycle_oracle_recount.jl.

@testsetup module LifecycleOracleSetup
using Potts, Test
using Potts: CorePotts
using StableRNGs: StableRNG
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))
include(joinpath(@__DIR__, "shared", "lifecycle_oracle_recount.jl"))

# ---------------------------------------------------------------------------------------
# The null-sweep models. `mobile = 0` and `@constraint mobile > 0.5` refuse every copy, so
# only the lifecycle changes σ (`null_sweep` checks it). Each model reads its trackers in
# `@observed` (no effect on the dynamics) so that the state holds their columns.

# Division (cells 1, 2), removal (3), a kind-masked transition (4 of kind A turns B; 5 of
# kind C is in no domain of the rule) and all three at once among touching cells (6
# divides, 7 is removed, 8 transitions and divides) at MCS 1, 2, 3 and 4. The contact
# counts count the partners of kind B and the medium.
@potts_model OLife begin
    @structural_parameters begin
        dims = (24, 24)
        geometry = Square()
    end
    @kinds medium A B C
    @parameters mobile = 0.0
    @variables begin
        dv(cell) = -1.0
        rm(cell) = -1.0
        tr(cell) = -1.0
    end
    @lattice Lattice(dims; geometry, neighborhood = Moore(1))
    @energy contacts => 4.0 * (kind != neighbor_kind)
    @constraint mobile > 0.5
    @observed begin
        o_s(cell) ~ surface
        o_e(cell) ~ euler
        o_ef(cell) ~ euler(; adjacency = :full)
        o_p(cell) ~ pieces
        o_l(cell) ~ largest_piece
        o_pf(cell) ~ pieces(; adjacency = :full)
        o_lf(cell) ~ largest_piece(; adjacency = :full)
        o_nb(cell) ~ count(neighbor_kind == B for _ in contacts)
        o_nm(cell) ~ count(neighbor_kind == medium for _ in contacts)
    end
    @retire cells(A, B, C) when = mcs == rm
    @transition cells(A) => B when = mcs == tr
    @divide cells(A, B, C) when = mcs == dv, along = principal_axis()
    @sweep Metropolis(; temperature = 1.0)
end

"""
The ownership of `OLife` on a lattice of `dims` (2D, or 3D with the 2D layout on the
layers `2:4`): a U-shaped cell 1, blocks 2 to 7, and cell 8 across the periodic seam of
axis 1. Cells 2, 3 and 4 touch, as do 6 and 7, and 8 touches 6 and 7.
"""
function life_blocks(dims)
    σ = zeros(Int32, dims)
    put(c, is, js) = for i in is, j in js
        if length(dims) == 2
            σ[mod1(i, dims[1]), j] = c
        else
            σ[mod1(i, dims[1]), j, 2:4] .= c
        end
    end
    put(1, 3:10, 3:4)
    put(1, 3:10, 9:10)
    put(1, 9:10, 3:10)
    put(2, 12:19, 3:6)
    put(3, 12:19, 7:10)
    put(4, 20:21, 3:10)
    put(5, 3:10, 13:20)
    put(6, 12:19, 13:16)
    put(7, 12:19, 17:20)
    put(8, 20:27, 21:23)
    return σ
end

"""The problem of `OLife` (`sys`) on its blocks: events at MCS 1 to 4."""
function life_problem(sys, dims; T = Float64)
    #       1    2    3    4    5    6    7    8
    dv = [1.0, 1.0, -1, -1, -1, 4.0, -1, 4.0]
    rm = [-1, -1, 2.0, -1, -1, -1, 4.0, -1]
    tr = [-1, -1, -1, 3.0, 3.0, -1, -1, 4.0]
    kinds = [:A, :A, :B, :A, :C, :A, :B, :A]
    return PottsProblem(
        sys,
        [
            ownership => life_blocks(dims), kind => kinds, :dv => dv, :rm => rm,
            :tr => tr,
        ], (0, 6); T, capacity = 16
    )
end

# Retirement into a cell (MCS 2), on the 15 tiles of `tile_blocks`: 2, 4 and 8 into 3
# (many into one); 6 into 7, which retires into 12 (a chain); 9 and 10 into each other (a
# cycle: the medium); 11 into 1, which divides in the same MCS, and 15 into 14, which
# transitions to B (the held second round). Every tile touches its neighbors, and every
# joined cell spans less than half of each periodic axis, where the moments are exact.
@potts_model ORetire begin
    @structural_parameters begin
        dims = (24, 24)
        geometry = Square()
    end
    @kinds medium A B
    @parameters mobile = 0.0
    @variables begin
        core(cell)::CellRef
        go(cell) = 0.0
        dv(cell) = 0.0
        tr(cell) = 0.0
    end
    @lattice Lattice(dims; geometry, neighborhood = Moore(1))
    @energy contacts => 4.0 * (kind != neighbor_kind)
    @constraint mobile > 0.5
    @observed begin
        o_s(cell) ~ surface
        o_e(cell) ~ euler
        o_ef(cell) ~ euler(; adjacency = :full)
        o_nb(cell) ~ count(neighbor_kind == B for _ in contacts)
    end
    @retire cells(A, B) when = (mcs == 2) && (go > 0.5), sites => core
    @transition cells(A) => B when = (mcs == 2) && (tr > 0.5)
    @divide cells(A, B) when = (mcs == 2) && (dv > 0.5), along = principal_axis()
    @sweep Metropolis(; temperature = 1.0)
end

"""`n` cells of 3 × 3 sites side by side (2D, or on the layers `2:4` in 3D), cell `c`
numbered `c`, in rows of five from `(2, 2)`."""
function tile_blocks(dims, n; w = 3, h = 3)
    σ = zeros(Int32, dims)
    for c in 1:n
        i0, j0 = 2 + w * ((c - 1) % 5), 2 + h * ((c - 1) ÷ 5)
        if length(dims) == 2
            σ[i0:(i0 + w - 1), j0:(j0 + h - 1)] .= c
        else
            σ[i0:(i0 + w - 1), j0:(j0 + h - 1), 2:4] .= c
        end
    end
    return σ
end

function retire_problem(sys, dims; T = Float64)
    n = 15
    #       1  2  3  4  5  6  7   8  9  10 11 12 13 14  15
    core = [0, 3, 0, 3, 0, 7, 12, 3, 10, 9, 1, 0, 0, 0, 14]
    go = [c in (2, 4, 6, 7, 8, 9, 10, 11, 15) ? 1.0 : 0.0 for c in 1:n]
    dv = [c == 1 ? 1.0 : 0.0 for c in 1:n]
    tr = [c == 14 ? 1.0 : 0.0 for c in 1:n]
    return PottsProblem(
        sys,
        [
            ownership => tile_blocks(dims, n), kind => fill(:A, n), :core => core,
            :go => go, :dv => dv, :tr => tr,
        ], (0, 4); T, capacity = 20
    )
end

# Compartment clusters: the cluster of cytoplasm 1 (C, the root) and nucleus 2 divides at
# MCS 1; the root 3 of the cluster {3, 4, 5} retires at MCS 2 (the cluster is re-rooted);
# nucleus 5 turns X at MCS 3 (a kind-masked transition: cytoplasm 6 has the flag too, but
# no rule of kind C). Cell 6 is a lone cytoplasm.
@potts_model OCluster begin
    @structural_parameters begin
        dims = (24, 24)
        geometry = Square()
    end
    @kinds medium C N X
    @parameters mobile = 0.0
    @variables begin
        dv(cell) = 0.0
        rm(cell) = 0.0
        tr(cell) = 0.0
    end
    @lattice Lattice(dims; geometry, neighborhood = Moore(1))
    @energy begin
        contacts => 4.0 * (kind != neighbor_kind)
        clusters(C) => 1.0e-3 * cluster_surface
    end
    @constraint mobile > 0.5
    @observed begin
        o_s(cell) ~ surface
        o_e(cell) ~ euler
        o_ef(cell) ~ euler(; adjacency = :full)
        o_p(cell) ~ pieces
        o_l(cell) ~ largest_piece
        o_cv(cell) ~ cluster_volume
        o_nx(cell) ~ count(neighbor_kind == X for _ in contacts)
    end
    @retire cells(C, N, X) when = (mcs == 2) && (rm > 0.5)
    @transition cells(N) => X when = (mcs == 3) && (tr > 0.5)
    @divide clusters(C) when = (mcs == 1) && (dv > 0.5), along = principal_axis()
    @sweep Metropolis(; temperature = 1.0)
end

"""Cluster {1, 2}: cytoplasm 1 (`i` in 3:12, `j` in 3:5) over nucleus 2 (`i` in 3:12, `j`
in 6:7); cluster {3, 4, 5}: cytoplasm 3 (`i` in 14:21, `j` in 3:5), nuclei 4 and 5 (`i`
in 14:17 and 18:21, `j` in 6:7); lone cytoplasm 6 (`i` in 14:21, `j` in 8:10). 3D: on the
layers `2:4`."""
function cluster_blocks(dims)
    σ = zeros(Int32, dims)
    put(c, is, js) = length(dims) == 2 ? (σ[is, js] .= c) : (σ[is, js, 2:4] .= c)
    put(1, 3:12, 3:5)
    put(2, 3:12, 6:7)
    put(3, 14:21, 3:5)
    put(4, 14:17, 6:7)
    put(5, 18:21, 6:7)
    put(6, 14:21, 8:10)
    return σ
end

function cluster_problem(sys, dims; T = Float64)
    return PottsProblem(
        sys,
        [
            ownership => cluster_blocks(dims), kind => [:C, :N, :C, :N, :N, :C],
            cluster => [1, 1, 3, 3, 3, 6], :dv => [1.0, 0, 0, 0, 0, 0],
            :rm => [0, 0, 1.0, 0, 0, 0], :tr => [0, 0, 0, 0, 1.0, 1.0],
        ], (0, 5); T, capacity = 12
    )
end

# `@convert` at MCS 2: every `sub` site of a cytoplasm converts to the cluster's
# lamellipodium. Cluster {1, 2} has one (cell 2: an existing target); cluster 3 has none
# and takes a fresh slot (5); cluster 4 has none and no slot is left (capacity 5): its
# allocation is deferred, and it converts nothing.
@potts_model OConvert begin
    @structural_parameters begin
        dims = (24, 24)
        geometry = Square()
    end
    @kinds medium cytoplasm lamellipodium
    @parameters mobile = 0.0
    @variables sub(site) = 0.0
    @lattice Lattice(dims; geometry, neighborhood = Moore(1))
    @energy begin
        contacts => 4.0 * (kind != neighbor_kind)
        clusters(cytoplasm) => 1.0e-3 * cluster_surface
    end
    @constraint mobile > 0.5
    @observed begin
        o_s(cell) ~ surface
        o_e(cell) ~ euler
        o_ef(cell) ~ euler(; adjacency = :full)
        o_cv(cell) ~ cluster_volume
        o_nl(cell) ~ count(neighbor_kind == lamellipodium for _ in contacts)
    end
    @convert protrusion clusters(cytoplasm) begin
        to = sibling(lamellipodium)
        at = sub > 0.5
        p = ifelse(mcs == 2, 1.0, 0.0)
    end
    @sweep Metropolis(; temperature = 1.0)
end

"""Cytoplasm 1 (`i` in 3:8, `j` in 3:8) with lamellipodium 2 (`i` in 9:10, `j` in 3:8);
cytoplasms 3 and 4 (`i` in 13:18, `j` in 3:8 and 13:18). The `sub` sites: a column of
each cytoplasm, at its edge and inside. 3D: on the layers `2:4`."""
function convert_blocks(dims)
    σ = zeros(Int32, dims)
    sub = zeros(dims)
    put(A, c, is, js) = length(dims) == 2 ? (A[is, js] .= c) : (A[is, js, 2:4] .= c)
    put(σ, 1, 3:8, 3:8)
    put(σ, 2, 9:10, 3:8)
    put(σ, 3, 13:18, 3:8)
    put(σ, 4, 13:18, 13:18)
    put(sub, 1.0, 7:8, 4:6)
    put(sub, 1.0, 13:14, 4:7)
    put(sub, 1.0, 15:16, 14:15)
    return σ, sub
end

function convert_problem(sys, dims; T = Float64)
    σ, sub = convert_blocks(dims)
    return PottsProblem(
        sys,
        [
            ownership => σ, kind => [:cytoplasm, :lamellipodium, :cytoplasm, :cytoplasm],
            cluster => [1, 1, 3, 4], :sub => sub,
        ], (0, 4); T, capacity = 5
    )
end

# `@create` at MCS 2: a new B cell takes the ball's sites of the medium and of cells 1 and
# 2 (donors); cell 3 in the ball divides in the same MCS, so its sites are skipped. At MCS
# 3 a second ball across the periodic seam of axis 1 takes sites of cell 4.
@potts_model OCreate begin
    @structural_parameters begin
        dims = (24, 24)
        geometry = Square()
        center = (8.0, 8.0)
        seam = (1.0, 16.0)
    end
    @kinds medium A B
    @parameters begin
        mobile = 0.0
        rad = 3.0
    end
    @variables dv(cell) = 0.0
    @lattice Lattice(dims; geometry, neighborhood = Moore(1))
    @energy contacts => 4.0 * (kind != neighbor_kind)
    @constraint mobile > 0.5
    @observed begin
        o_s(cell) ~ surface
        o_e(cell) ~ euler
        o_ef(cell) ~ euler(; adjacency = :full)
        o_nb(cell) ~ count(neighbor_kind == B for _ in contacts)
    end
    @divide cells(A) when = (mcs == 2) && (dv > 0.5), along = principal_axis()
    @create B when = mcs == 2, at = Sphere(center, rad)
    @create B when = mcs == 3, at = Sphere(seam, rad)
    @sweep Metropolis(; temperature = 1.0)
end

"""Cells 1 and 2 (`i` in 3:7 and 9:13, `j` in 4:11) with a medium row `i = 8` between
them, cell 3 in that row (`j` in 9:12, three of its sites in the first ball) and cell 4
across the seam of axis 1 (`i` in 22:24 and 1:3, `j` in 13:19). 3D: on the layers `2:6`
(the balls are spheres there)."""
function create_blocks(dims)
    σ = zeros(Int32, dims)
    put(c, is, js) = length(dims) == 2 ? (σ[is, js] .= c) : (σ[is, js, 2:6] .= c)
    put(1, 3:7, 4:11)
    put(2, 9:13, 4:11)
    put(3, 8:8, 9:12)
    put(4, 22:24, 13:19)
    put(4, 1:3, 13:19)
    return σ
end

function create_problem(sys, dims; T = Float64)
    return PottsProblem(
        sys,
        [
            ownership => create_blocks(dims), kind => fill(:A, 4),
            :dv => [0, 0, 1.0, 0],
        ], (0, 5); T, capacity = 10
    )
end

"""The three lattices of the matrix: `(name, keywords of the model, dims)`. On the
hexagonal lattice the `@create` centers are embedded coordinates."""
const LATTICES = (
    ("square", (; dims = (24, 24), geometry = Square()), (24, 24)),
    ("hex", (; dims = (24, 24), geometry = Hexagonal()), (24, 24)),
    ("3D", (; dims = (24, 24, 8)), (24, 24, 8)),
)

"""`@create` centers on a lattice: the lattice sites `(8, 8)` and `(1, 16)` (with the
middle layer in 3D), embedded."""
function create_centers(kw)
    N = length(kw.dims)
    hex = get(kw, :geometry, Square()) isa Hexagonal
    emb(x) = hex ? (x[1] + x[2] / 2, x[2] * sqrt(3) / 2) : x
    c, s = N == 2 ? ((8.0, 8.0), (1.0, 16.0)) : ((8.0, 8.0, 4.0), (1.0, 16.0, 4.0))
    return (; center = emb(c), seam = emb(s))
end

# ---------------------------------------------------------------------------------------
# The per-pair contact store (D-383): refused under the lifecycle today (#215 lifts it)

# A model with the store (an `interfaces` term) and division (MCS 1), removal (2) and a
# kind change (3), on `life_blocks`
@potts_model OPairs begin
    @structural_parameters geometry = Square()
    @kinds medium A B C
    @parameters mobile = 0.0
    @variables begin
        dv(cell) = -1.0
        rm(cell) = -1.0
        tr(cell) = -1.0
    end
    @lattice Lattice((24, 24); geometry, neighborhood = Moore(1))
    @energy begin
        contacts => 4.0 * (kind != neighbor_kind)
        interfaces(A, A) => -1.0e-3 * common_surface_area
    end
    @constraint mobile > 0.5
    @retire cells(A, B, C) when = mcs == rm
    @transition cells(A) => B when = mcs == tr
    @divide cells(A, B, C) when = mcs == dv, along = principal_axis()
    @sweep Metropolis(; temperature = 1.0)
end

"""
The store oracle on `OPairs` by `alg`: `true` when the problem builds and the store equals
the store of σ (`same_store`) at every stage, with every other tracker; `false` while the
store is refused under the lifecycle (the refusal names it as "not rebuilt"). Any other
error is thrown.
"""
function pair_store_oracle(alg; geometry = Square(), backend = nothing, T = Float64)
    prob = try
        life_problem(OPairs(; name = :pairs, geometry), (24, 24); T)
    catch e
        (e isa Potts.PottsCompileError && occursin("not rebuilt", sprint(showerror, e))) ||
            rethrow()
        return false
    end
    res = oracle_run(prob, alg, 6; backend, pairs = true)
    ok = all(s -> !any(===(false), values(s)) && s.pairs === true, res.stages)
    return ok && res.stats.divisions > 0 && res.stats.removals > 0 &&
        res.stats.transitions > 0
end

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

"""The CorePotts problem on `OLife`'s blocks (`life_blocks(dims)`) on the lattice `lat`,
with a declared site sum and site minimum of the site field `v` (random, seeded), the
contact counts of the partner kinds {2} and {0} over `Moore(1)`, the surface, both Euler
columns and both pieces columns."""
function cp_problem(lat; T = Float64, seed = 1)
    dims = Tuple(lat.dims)
    σ = life_blocks(dims)
    kinds = Int32[1, 1, 2, 1, 3, 1, 2, 1]
    cap = 16
    rng = StableRNG(seed)
    v = T.(rand(rng, Float32, dims) .* 10 .- 5)
    s, m = recount_site_values(σ, v, cap)
    vmin = T[x === nothing ? zero(T) : T(x) for x in m]
    n = length(kinds)
    # the trackers start as a recount from σ (here, the package's own: the start state is
    # not what the oracle tests)
    w = CorePotts.initial_state(σ, kinds)
    rel = CorePotts.relation(Moore(1), lat)
    cell = merge(
        CorePotts.init_moments(σ, lat, n),
        (;
            surface = CorePotts.recompute_surface(σ, lat, rel, n; T),
            n_b = CorePotts.recompute_contact_count(σ, kinds, lat, rel, 0b100, n),
            n_m = CorePotts.recompute_contact_count(σ, kinds, lat, rel, 0b1, n),
            euler = CorePotts.recompute_euler(σ, lat, Val(:face), n),
            euler_full = CorePotts.recompute_euler(σ, lat, Val(:full), n),
            vsum = T.(s[1:n]), vmin = vmin[1:n], vstale = falses(n),
        ),
        NamedTuple{(:pieces, :largest_piece)}(
            CorePotts.recompute_pieces(σ, lat, Val(false), n)
        ),
        NamedTuple{(:pieces_full, :largest_piece_full)}(
            CorePotts.recompute_pieces(σ, lat, Val(true), n)
        ),
    )
    st = CorePotts.with_capacity(
        CorePotts.initial_state(σ, kinds; cell, site = (; v)), cap
    )
    lc = CorePotts.Lifecycle(
        cp_trigger; normal = CorePotts.AlongMinorAxis{T}(), kind = cp_kind,
        sums = (CorePotts.SiteSum(:vsum, :v),),
        mins = (CorePotts.SiteMin(:vmin, :vstale, :v),)
    )
    f = CorePotts.CPMFunction(
        cp_energy; commit! = cp_commit!, temperature = cp_temperature,
        constraint = cp_frozen, lifecycle = lc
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
    return CorePotts.PottsProblem(
        f, st, lat, (0, 6), p;
        relations = (; surface = Moore(1), contact_counts = counts)
    )
end

# ---------------------------------------------------------------------------------------
# The fixtures of the matrix and the check

const DSL_TRACKERS = (:volume, :moments, :contacts, :surface, :euler, :euler_full)

"""
The fixture `name` on the lattice `(lname, kw, dims)` of `LATTICES`: `prob`, the MCSs to
run `n`, the stages `stages` (`event => stage index`; stage `k` follows MCS `k - 2`), the
steps that may move σ `moves` (step `k` runs MCS `k - 1`), the trackers that every stage
must hold, the oracle's keywords, and `happened(res)`: whether the events ran.
"""
function fixture(name::Symbol, lattice; T = Float64)
    lname, kw, dims = lattice
    hex = get(kw, :geometry, Square()) isa Hexagonal
    # a hexagonal lattice has one Euler and one pieces complex (the face columns)
    drop(ts) = hex ? Tuple(k for k in ts if !(k in (:euler_full, :pieces_full))) : ts
    st = s -> s.stats
    if name === :life
        prob = life_problem(OLife(; name = :life, kw...), dims; T)
        stages = (
            "division" => 3, "removal" => 4, "kind-masked transition" => 5,
            "division, removal and transition at once" => 6, "quiet MCS" => 7,
        )
        return (;
            prob, n = 6, stages, moves = (2, 3, 4, 5), oracle = (;),
            trackers = drop((DSL_TRACKERS..., :pieces, :pieces_full)),
            happened = r -> (st(r).divisions, st(r).removals, st(r).transitions) ==
                (4, 2, 2) && r.cells[end].kind[5] == 3,
        )
    elseif name === :retire
        prob = retire_problem(ORetire(; name = :retire, kw...), dims; T)
        stages = (
            "retirement into a cell (chain, cycle, held round)" => 4, "quiet MCS" => 5,
        )
        return (;
            prob, n = 4, stages, moves = (3,), oracle = (;), trackers = drop(DSL_TRACKERS),
            happened = r -> (
                st(r).divisions, st(r).removals, st(r).transitions,
                st(r).retire_unresolved,
            ) == (1, 9, 1, 2),
        )
    elseif name === :cluster
        prob = cluster_problem(OCluster(; name = :cluster, kw...), dims; T)
        stages = (
            "cluster division" => 3, "root removal (re-rooting)" => 4,
            "kind-masked transition" => 5, "quiet MCS" => 6,
        )
        return (;
            prob, n = 5, stages, moves = (2, 3, 4), oracle = (;),
            trackers = drop((DSL_TRACKERS..., :pieces, :clusters)),
            happened = r -> (st(r).divisions, st(r).removals, st(r).transitions) ==
                (2, 1, 1) && r.cells[4].cluster[4] in (4, 5) &&
                r.cells[end].kind[6] == 1,
        )
    elseif name === :convert
        prob = convert_problem(OConvert(; name = :convert, kw...), dims; T)
        stages = ("@convert: existing, fresh and deferred targets" => 4, "quiet MCS" => 5)
        return (;
            prob, n = 4, stages, moves = (3,), oracle = (;),
            trackers = drop((DSL_TRACKERS..., :clusters)),
            happened = r -> begin
                v0, v1 = r.cells[3].volume, r.cells[4].volume
                v1[2] > v0[2] && v0[5] == 0 && v1[5] > 0 && v1[4] == v0[4] &&
                    r.cells[4].kind[5] == 2 && st(r).conversions_deferred == 1
            end,
        )
    elseif name === :create
        # in 3D the balls span 7 layers: 16 layers keep every cell within half a period,
        # where the moments are exact
        if length(dims) == 3
            dims = (dims[1], dims[2], 16)
            kw = merge(kw, (; dims))
        end
        sys = OCreate(; name = :create, kw..., create_centers(kw)...)
        prob = create_problem(sys, dims; T)
        stages = (
            "@create (donor cells, the medium, a skipped event cell)" => 4,
            "@create across a periodic seam" => 5, "quiet MCS" => 6,
        )
        return (;
            prob, n = 5, stages, moves = (3, 4), oracle = (;),
            trackers = drop(DSL_TRACKERS),
            happened = r -> st(r).creations == 2 && st(r).create_skipped > 0 &&
                st(r).divisions == 1,
        )
    elseif name === :declared
        lat = CorePotts.Lattice(dims; (hex ? (; geometry = Hexagonal()) : (;))...)
        prob = cp_problem(lat; T)
        stages = (
            "division" => 3, "removal" => 4, "kind-masked transition" => 5,
            "division and removal at once" => 6, "quiet MCS" => 7,
        )
        return (;
            prob, n = 6, stages, moves = (2, 3, 4, 5),
            oracle = (; sums = ((:vsum, :v),), mins = ((:vmin, :vstale, :v),)),
            trackers = drop((DSL_TRACKERS..., :pieces, :pieces_full, :sums, :mins)),
            happened = r -> (st(r).divisions, st(r).removals, st(r).transitions) ==
                (4, 2, 1) && r.cells[end].kind[5] == 3,
        )
    end
    throw(ArgumentError("no fixture $name"))
end

"""
The oracle of fixture `name` on `lattice` by `alg`, as a test set: σ moves only in the
event MCSs, the events ran, and every tracker equals its recount at every stage (and on
the initial state). `broken(tracker, stage)` marks the known failures (`@test_broken`).
Returns the run, or `nothing` when the fixture failed to run.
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
    # The declared Float64 site minimum (`SiteMin`) after an event round keeps the
    # minimum's true high word and a zero low word (in the order key): from the first
    # division on (stage 3), the event cells' minima are below their true minima.
    # Float32 and Int64 minima are exact.
    name === :declared && T === Float64 && return (k, s) -> k === :mins && s >= 3
    return (k, s) -> false
end

"""`true` when the compiler refuses a `@transition` rule that reads a tracker aggregate
(ruling Q2 of the lifecycle-tracker design, 2026-12-10). No refusal exists yet, and no
DSL name reads an interface tracker's aggregate yet (the per-pair store is read only in
`interfaces` terms), so this returns `false`; the tracker work (#214, #215) replaces the
body with a model whose `@transition` reads its tracker, and the check that
`mtkcompile` throws a `PottsCompileError`."""
transition_tracker_read_refused() = false

export Geo, geo, oracle, oracle_run, failing, null_sweep, contact_columns,
    recount_volume, recount_moments, recount_pairs, recount_contacts, recount_euler,
    recount_pieces, recount_clusters, recount_site_values,
    OLife, ORetire, OCluster, OConvert, OCreate, LATTICES, create_centers,
    life_blocks, life_problem, tile_blocks, retire_problem, cluster_blocks,
    cluster_problem, convert_blocks, convert_problem, create_blocks, create_problem,
    cp_problem, OPairs, pair_store_oracle, same_store, recount_pair_rows, fixture,
    check_oracle, known_broken, transition_tracker_read_refused, DSL_TRACKERS
end
