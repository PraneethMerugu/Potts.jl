# The null-sweep models of the lifecycle tracker oracle (#213), with their initial states;
# included by test/lifecycle_oracle_testsetup.jl. `mobile = 0` and `@constraint mobile >
# 0.5` refuse every copy, so only the lifecycle and the conversion passes change σ
# (`null_sweep` checks it). Each model reads its trackers in `@observed` (no effect on the
# dynamics) so that the state holds their columns. Each model takes the lattice's `dims`,
# `geometry` and `boundary`; on a 3D lattice the 2D layouts below fill the layers `1:3`
# (`1:5` for `@create`), so that they touch the lattice's closed face `z = 1`.

# the layers of a 3D layout
layer(dims, ks = 1:3) = length(dims) == 2 ? () : (ks,)

# ---------------------------------------------------------------------------------------
# Division, removal and kind-masked transitions

# Division (cells 1, 2), removal (3), a kind-masked transition (4 of kind A turns B; 5 of
# kind C is in no domain of the rule) and all three at once (6 divides, 7 is removed, 8
# transitions and divides) at MCS 1, 2, 3 and 4. A cell divides in the MCSs `dv` to `dw`:
# with a full capacity its division waits (`deferred_problem`). The contact counts count
# the partners of kind B and the medium.
@potts_model OLife begin
    @structural_parameters begin
        dims = (24, 24)
        geometry = Square()
        boundary = Periodic()
    end
    @kinds medium A B C
    @parameters mobile = 0.0
    @variables begin
        dv(cell) = -1.0
        dw(cell) = -1.0
        rm(cell) = -1.0
        tr(cell) = -1.0
    end
    @lattice Lattice(dims; geometry, boundary, neighborhood = Moore(1))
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
    @remove cells(A, B, C) when = mcs == rm
    @transition cells(A) => B when = mcs == tr
    @divide cells(A, B, C) when = (mcs >= dv) && (mcs <= dw), along = minor_axis()
    @sweep Metropolis(; temperature = 1.0)
end

"""
The ownership of `OLife` on a lattice of `dims`: a U-shaped cell 1, blocks 2 to 7, and
cell 8 across the periodic seam of axis 1 (`i` in `n - 3` to `n + 4`, wrapped). Cells 2, 3
and 4 touch, as do 6 and 7, and 8 touches 5.
"""
function life_blocks(dims)
    σ = zeros(Int32, dims)
    n = dims[1]
    put(c, is, js) = for i in is
        σ[mod1(i, n), js, layer(dims)...] .= c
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
    put(8, (n - 3):(n + 4), 21:23)
    return σ
end

const LIFE_KINDS = [:A, :A, :B, :A, :C, :A, :B, :A]

"""The problem of `OLife` (`sys`) on its blocks: events at MCS 1 to 4."""
function life_problem(sys, dims; T = Float64)
    #       1    2    3    4    5    6    7    8
    dv = [1.0, 1.0, -1, -1, -1, 4.0, -1, 4.0]
    rm = [-1, -1, 2.0, -1, -1, -1, 4.0, -1]
    tr = [-1, -1, -1, 3.0, 3.0, -1, -1, 4.0]
    return PottsProblem(
        sys,
        [
            ownership => life_blocks(dims), kind => LIFE_KINDS, :dv => dv, :dw => dv,
            :rm => rm, :tr => tr,
        ], (0, 6); T, capacity = 16
    )
end

"""
A division that waits for a free slot, on `OLife`'s blocks with capacity 9 (one free
slot): at MCS 1 cells 1 and 2 divide and only the first gets the slot, so 2 waits and
still transitions to B; at MCS 2 cell 3 is removed and 2 waits again (no slot is free at
the count); at MCS 3 the division of 2 takes the slot that 3 freed.
"""
function deferred_problem(sys, dims; T = Float64)
    #       1    2    3    4   5   6   7   8
    dv = [1.0, 1.0, -1, -1, -1, -1, -1, -1]
    dw = [1.0, 3.0, -1, -1, -1, -1, -1, -1]
    rm = [-1, -1, 2.0, -1, -1, -1, -1, -1]
    tr = [-1, 1.0, -1, -1, -1, -1, -1, -1]
    return PottsProblem(
        sys,
        [
            ownership => life_blocks(dims), kind => LIFE_KINDS, :dv => dv, :dw => dw,
            :rm => rm, :tr => tr,
        ], (0, 6); T, capacity = 9
    )
end

# ---------------------------------------------------------------------------------------
# Retirement into a cell

# Retirement into a cell (MCS 2), on the 15 tiles of `tile_blocks`: 2, 4 and 8 into 3
# (many into one); 6 into 7, which retires into 12 (a chain); 9 and 10 into each other (a
# cycle: the medium); 11 into 1, which divides in the same MCS, and 15 into 14, which
# transitions to B (the held second round). Every tile touches its neighbors, and every
# joined cell spans less than half of each periodic axis, where the moments are exact.
@potts_model ORetire begin
    @structural_parameters begin
        dims = (24, 24)
        geometry = Square()
        boundary = Periodic()
    end
    @kinds medium A B
    @parameters mobile = 0.0
    @variables begin
        core(cell)::CellRef
        go(cell) = 0.0
        dv(cell) = 0.0
        tr(cell) = 0.0
    end
    @lattice Lattice(dims; geometry, boundary, neighborhood = Moore(1))
    @energy contacts => 4.0 * (kind != neighbor_kind)
    @constraint mobile > 0.5
    @observed begin
        o_s(cell) ~ surface
        o_e(cell) ~ euler
        o_ef(cell) ~ euler(; adjacency = :full)
        o_nb(cell) ~ count(neighbor_kind == B for _ in contacts)
    end
    @remove cells(A, B) when = (mcs == 2) && (go > 0.5), sites => core
    @transition cells(A) => B when = (mcs == 2) && (tr > 0.5)
    @divide cells(A, B) when = (mcs == 2) && (dv > 0.5), along = minor_axis()
    @sweep Metropolis(; temperature = 1.0)
end

"""`n` cells of 3 × 3 sites side by side, cell `c` numbered `c`, in rows of five from
`(2, 2)`."""
function tile_blocks(dims, n; w = 3, h = 3)
    σ = zeros(Int32, dims)
    for c in 1:n
        i0, j0 = 2 + w * ((c - 1) % 5), 2 + h * ((c - 1) ÷ 5)
        σ[i0:(i0 + w - 1), j0:(j0 + h - 1), layer(dims)...] .= c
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

# ---------------------------------------------------------------------------------------
# Compartment clusters

# The cluster of cytoplasm 1 (C, the root) and nucleus 2 divides at MCS 1; the root 3 of
# the cluster {3, 4, 5} retires at MCS 2 (the cluster is re-rooted); nucleus 5 turns X at
# MCS 3 (a kind-masked transition: cytoplasm 6 has the flag too, but no rule of kind C).
# Cell 6 is a lone cytoplasm.
@potts_model OCluster begin
    @structural_parameters begin
        dims = (24, 24)
        geometry = Square()
        boundary = Periodic()
    end
    @kinds medium C N X
    @parameters mobile = 0.0
    @variables begin
        dv(cell) = 0.0
        rm(cell) = 0.0
        tr(cell) = 0.0
    end
    @lattice Lattice(dims; geometry, boundary, neighborhood = Moore(1))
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
    @remove cells(C, N, X) when = (mcs == 2) && (rm > 0.5)
    @transition cells(N) => X when = (mcs == 3) && (tr > 0.5)
    @divide clusters(C) when = (mcs == 1) && (dv > 0.5), along = minor_axis()
    @sweep Metropolis(; temperature = 1.0)
end

"""Cluster {1, 2}: cytoplasm 1 (`i` in 3:12, `j` in 3:5) over nucleus 2 (`i` in 3:12, `j`
in 6:7); cluster {3, 4, 5}: cytoplasm 3 (`i` in 14:21, `j` in 3:5), nuclei 4 and 5 (`i`
in 14:17 and 18:21, `j` in 6:7); lone cytoplasm 6 (`i` in 14:21, `j` in 8:10)."""
function cluster_blocks(dims)
    σ = zeros(Int32, dims)
    put(c, is, js) = σ[is, js, layer(dims)...] .= c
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

# ---------------------------------------------------------------------------------------
# Site conversion

# `@convert_sites` at MCS 2: every `sub` site of a cytoplasm converts to the cluster's
# lamellipodium. Cluster {1, 2} has one (cell 2: an existing target); cluster 3 has none
# and takes a fresh slot (5); cluster 4 has none and no slot is left (capacity 5): its
# allocation is deferred, and it converts nothing.
@potts_model OConvert begin
    @structural_parameters begin
        dims = (24, 24)
        geometry = Square()
        boundary = Periodic()
    end
    @kinds medium cytoplasm lamellipodium
    @parameters mobile = 0.0
    @variables sub(site) = 0.0
    @lattice Lattice(dims; geometry, boundary, neighborhood = Moore(1))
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
    @convert_sites protrusion clusters(cytoplasm) begin
        to = sibling(lamellipodium)
        at = sub > 0.5
        p = ifelse(mcs == 2, 1.0, 0.0)
    end
    @sweep Metropolis(; temperature = 1.0)
end

"""Cytoplasm 1 (`i` in 3:8, `j` in 3:8) with lamellipodium 2 (`i` in 9:10, `j` in 3:8);
cytoplasms 3 and 4 (`i` in 13:18, `j` in 3:8 and 13:18). The `sub` sites: a column of
each cytoplasm, at its edge and inside."""
function convert_blocks(dims)
    σ = zeros(Int32, dims)
    sub = zeros(dims)
    put(A, c, is, js) = A[is, js, layer(dims)...] .= c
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

# `@convert_sites` over cells at MCS 2, each cell's `sub` sites to the cell `core`: a chain 1 →
# 2 → 3 (the sites 2 receives from 1 are `sub` sites too, and stay in 2: the pass reads
# the state at its start), a cycle 4 ↔ 5, 6 into 7 (kind B: no entity of the pass), and 8
# without a target (no conversion). A conversion pass keeps no `pieces` columns yet (the
# compiler refuses them).
@potts_model OChain begin
    @structural_parameters begin
        dims = (24, 24)
        geometry = Square()
        boundary = Periodic()
    end
    @kinds medium A B
    @parameters mobile = 0.0
    @variables begin
        core(cell)::CellRef
        sub(site) = 0.0
    end
    @lattice Lattice(dims; geometry, boundary, neighborhood = Moore(1))
    @energy contacts => 4.0 * (kind != neighbor_kind)
    @constraint mobile > 0.5
    @observed begin
        o_s(cell) ~ surface
        o_e(cell) ~ euler
        o_ef(cell) ~ euler(; adjacency = :full)
        o_nb(cell) ~ count(neighbor_kind == B for _ in contacts)
    end
    @convert_sites hand cells(A) begin
        to = core
        at = sub > 0.5
        p = ifelse(mcs == 2, 1.0, 0.0)
    end
    @sweep Metropolis(; temperature = 1.0)
end

"""The `sub` sites of tile `c` of `tile_blocks` (its first column), as indices of σ."""
function chain_sub(dims, c)
    i0, j0 = 2 + 3 * ((c - 1) % 5), 2 + 3 * ((c - 1) ÷ 5)
    return CartesianIndices((i0:i0, j0:(j0 + 2), layer(dims)...))
end

#             1  2  3  4  5  6  7  8
const CORE = [2, 3, 0, 5, 4, 7, 0, 0]
# the owner of each tile's `sub` sites after the pass: its `core`, but 3 and 8 have no
# target and 7 (kind B) is no entity
const CHAIN_OWNER = [2, 3, 3, 5, 4, 7, 7, 8]

"""The 8 tiles of `tile_blocks` with the `sub` sites on the first column of each tile."""
function chain_problem(sys, dims; T = Float64)
    σ = tile_blocks(dims, 8)
    sub = zeros(dims)
    for c in 1:8
        sub[chain_sub(dims, c)] .= 1.0
    end
    core = CORE
    kinds = [:A, :A, :A, :A, :A, :A, :B, :A]
    return PottsProblem(
        sys, [ownership => σ, kind => kinds, :core => core, :sub => sub], (0, 4); T,
        capacity = 10
    )
end

# ---------------------------------------------------------------------------------------
# Creation

# `@create` at MCS 2: a new B cell takes the ball's sites of the medium and of cells 1 and
# 2 (donors); cell 3 in the ball divides in the same MCS, so its sites are skipped. At MCS
# 3 a second ball across the periodic seam of axis 1 takes sites of cell 4.
@potts_model OCreate begin
    @structural_parameters begin
        dims = (24, 24)
        geometry = Square()
        boundary = Periodic()
        center = (8.0, 8.0)
        seam = (1.0, 16.0)
    end
    @kinds medium A B
    @parameters begin
        mobile = 0.0
        rad = 3.0
    end
    @variables dv(cell) = 0.0
    @lattice Lattice(dims; geometry, boundary, neighborhood = Moore(1))
    @energy contacts => 4.0 * (kind != neighbor_kind)
    @constraint mobile > 0.5
    @observed begin
        o_s(cell) ~ surface
        o_e(cell) ~ euler
        o_ef(cell) ~ euler(; adjacency = :full)
        o_nb(cell) ~ count(neighbor_kind == B for _ in contacts)
    end
    @divide cells(A) when = (mcs == 2) && (dv > 0.5), along = minor_axis()
    @create B when = mcs == 2, at = Sphere(center, rad)
    @create B when = mcs == 3, at = Sphere(seam, rad)
    @sweep Metropolis(; temperature = 1.0)
end

"""Cells 1 and 2 (`i` in 3:7 and 9:13, `j` in 4:11) with a medium row `i = 8` between
them, cell 3 in that row (`j` in 9:12, three of its sites in the first ball) and cell 4
across the seam of axis 1 (`i` in `n - 2` to `n + 3`, wrapped; `j` in 13:19). 3D: on the
layers `1:5` (the balls are spheres there, cut by the closed face)."""
function create_blocks(dims)
    σ = zeros(Int32, dims)
    n = dims[1]
    put(c, is, js) = for i in is
        σ[mod1(i, n), js, layer(dims, 1:5)...] .= c
    end
    put(1, 3:7, 4:11)
    put(2, 9:13, 4:11)
    put(3, 8:8, 9:12)
    put(4, (n - 2):(n + 3), 13:19)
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

"""`@create` centers on a lattice: the lattice sites `(8, 8)` and `(1, 16)` (with the
layer 3 in 3D), embedded (on a hexagonal lattice, Cartesian coordinates)."""
function create_centers(kw)
    N = length(kw.dims)
    hex = get(kw, :geometry, Square()) isa Hexagonal
    emb(x) = hex ? (x[1] + x[2] / 2, x[2] * sqrt(3) / 2) : x
    c, s = N == 2 ? ((8.0, 8.0), (1.0, 16.0)) : ((8.0, 8.0, 3.0), (1.0, 16.0, 3.0))
    return (; center = emb(c), seam = emb(s))
end

# ---------------------------------------------------------------------------------------
# The per-pair contact store (D-383; the DSL refuses `interfaces` off 2D lattices,
# src/compile.jl `_check_interface_term`)

# The store alone (an `interfaces` term), without a lifecycle rule: built at `init`
@potts_model OStore begin
    @structural_parameters begin
        dims = (24, 24)
        geometry = Square()
        boundary = Periodic()
    end
    @kinds medium A B C
    @parameters mobile = 0.0
    @lattice Lattice(dims; geometry, boundary, neighborhood = Moore(1))
    @energy begin
        contacts => 4.0 * (kind != neighbor_kind)
        interfaces(A, A) => -1.0e-3 * common_surface_area
    end
    @constraint mobile > 0.5
    @observed o_s(cell) ~ surface
    @sweep Metropolis(; temperature = 1.0)
end

function store_problem(sys, dims; T = Float64)
    return PottsProblem(
        sys, [ownership => life_blocks(dims), kind => LIFE_KINDS], (0, 4); T,
        capacity = 16
    )
end

# The models of `OLife`, `OCreate` and `OConvert` with the store: refused under the
# lifecycle and conversion passes today (#215 lifts it)
@potts_model OLifeStore begin
    @structural_parameters begin
        dims = (24, 24)
        geometry = Square()
        boundary = Periodic()
    end
    @kinds medium A B C
    @parameters mobile = 0.0
    @variables begin
        dv(cell) = -1.0
        dw(cell) = -1.0
        rm(cell) = -1.0
        tr(cell) = -1.0
    end
    @lattice Lattice(dims; geometry, boundary, neighborhood = Moore(1))
    @energy begin
        contacts => 4.0 * (kind != neighbor_kind)
        interfaces(A, A) => -1.0e-3 * common_surface_area
    end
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
    @remove cells(A, B, C) when = mcs == rm
    @transition cells(A) => B when = mcs == tr
    @divide cells(A, B, C) when = (mcs >= dv) && (mcs <= dw), along = minor_axis()
    @sweep Metropolis(; temperature = 1.0)
end

@potts_model OCreateStore begin
    @structural_parameters begin
        dims = (24, 24)
        geometry = Square()
        boundary = Periodic()
        center = (8.0, 8.0)
        seam = (1.0, 16.0)
    end
    @kinds medium A B
    @parameters begin
        mobile = 0.0
        rad = 3.0
    end
    @variables dv(cell) = 0.0
    @lattice Lattice(dims; geometry, boundary, neighborhood = Moore(1))
    @energy begin
        contacts => 4.0 * (kind != neighbor_kind)
        interfaces(A, B) => -1.0e-3 * common_surface_area
    end
    @constraint mobile > 0.5
    @observed begin
        o_s(cell) ~ surface
        o_e(cell) ~ euler
        o_ef(cell) ~ euler(; adjacency = :full)
        o_nb(cell) ~ count(neighbor_kind == B for _ in contacts)
    end
    @divide cells(A) when = (mcs == 2) && (dv > 0.5), along = minor_axis()
    @create B when = mcs == 2, at = Sphere(center, rad)
    @create B when = mcs == 3, at = Sphere(seam, rad)
    @sweep Metropolis(; temperature = 1.0)
end

@potts_model OConvertStore begin
    @structural_parameters begin
        dims = (24, 24)
        geometry = Square()
        boundary = Periodic()
    end
    @kinds medium cytoplasm lamellipodium
    @parameters mobile = 0.0
    @variables sub(site) = 0.0
    @lattice Lattice(dims; geometry, boundary, neighborhood = Moore(1))
    @energy begin
        contacts => 4.0 * (kind != neighbor_kind)
        clusters(cytoplasm) => 1.0e-3 * cluster_surface
        interfaces(cytoplasm, lamellipodium) => -1.0e-3 * common_surface_area
    end
    @constraint mobile > 0.5
    @observed begin
        o_s(cell) ~ surface
        o_e(cell) ~ euler
        o_ef(cell) ~ euler(; adjacency = :full)
        o_cv(cell) ~ cluster_volume
        o_nl(cell) ~ count(neighbor_kind == lamellipodium for _ in contacts)
    end
    @convert_sites protrusion clusters(cytoplasm) begin
        to = sibling(lamellipodium)
        at = sub > 0.5
        p = ifelse(mcs == 2, 1.0, 0.0)
    end
    @sweep Metropolis(; temperature = 1.0)
end
