# The recount of the lifecycle tracker oracle (#213), included by
# test/lifecycle_oracle_testsetup.jl: every tracker of a state against a recount from its
# ownership σ and the cell columns `kind` and `cluster`.
#
# The recount is independent of the tracker code under test: it does not call
# `rebuild_trackers!`, `init_moments`, the `recompute_*` functions, `shift`, `min_image`
# or `relation` of CorePotts. It reads the lattice's `dims`, `periodic` and geometry only,
# and writes out the neighbor offsets, the minimum image and every tracker's definition
# below (from the docstrings of CorePotts: `ContactCount`, `init_moments`, euler.jl,
# pieces.jl, compartments.jl, contact_pairs.jl, `SiteSum`, `SiteMin`).

# ---------------------------------------------------------------------------------------
# The lattice, written out

"""The geometry of a lattice: its size, periodic axes, and whether it is hexagonal (axial
coordinates)."""
struct Geo{N}
    dims::NTuple{N, Int}
    periodic::NTuple{N, Bool}
    hex::Bool
end
geo(lat) = Geo(Tuple(lat.dims), Tuple(lat.periodic), lat.geometry isa CorePotts.Hexagonal)

# the six axial neighbors of a hexagonal site (hex distance 1)
const HEX = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, -1), (-1, 1)]

"""The face neighbors (4 in 2D, 6 in 3D, the 6 of a hexagonal lattice)."""
function face_offsets(g::Geo{N}) where {N}
    g.hex && return HEX
    return [o for o in Iterators.product(ntuple(_ -> -1:1, N)...) if sum(abs, o) == 1]
end
"""The full neighbors: `Moore(1)` (8 in 2D, 26 in 3D, the 6 of a hexagonal lattice)."""
function full_offsets(g::Geo{N}) where {N}
    g.hex && return HEX
    return [o for o in Iterators.product(ntuple(_ -> -1:1, N)...) if any(!=(0), o)]
end

"""The site `x + o`, wrapped on a periodic axis; `nothing` outside a closed axis."""
function step_site(g::Geo{N}, x, o) where {N}
    y = ntuple(d -> x[d] + o[d], N)
    for d in 1:N
        (1 <= y[d] <= g.dims[d]) || g.periodic[d] || return nothing
    end
    return ntuple(d -> mod1(y[d], g.dims[d]), N)
end

"""The minimum-image offset of `x` from `a` along axis `d`, in `(-n/2, n/2]` on a periodic
axis of length `n`."""
function min_offset(g::Geo, x, a, d)
    δ = x[d] - a[d]
    g.periodic[d] || return δ
    n = g.dims[d]
    δ = mod(δ, n)
    return 2δ > n ? δ - n : δ
end

sites(σ) = (Tuple(I) for I in CartesianIndices(σ))
owner(σ, x) = σ[x...]
kind_of(kind, q) = q == 0 ? 0 : Int(kind[q])

# ---------------------------------------------------------------------------------------
# The recount of every tracker

recount_volume(σ, cap) = [count(==(c), σ) for c in 1:cap]

"""`m1` and `m2` of every cell about its stored anchor `anchor` (`N × cap`): `m1[d, c] =
Σ δ_d` and `m2` the upper triangle of `Σ δ δᵀ`, row by row (`xx, xy, yy`; in 3D `xx, xy,
xz, yy, yz, zz`), with `δ` the minimum image of a site from the anchor."""
function recount_moments(σ, g::Geo{N}, anchor, cap) where {N}
    m1 = zeros(Int64, N, cap)
    m2 = zeros(Int64, N * (N + 1) ÷ 2, cap)
    for x in sites(σ)
        c = owner(σ, x)
        c == 0 && continue
        a = ntuple(d -> Int(anchor[d, c]), N)
        δ = ntuple(d -> min_offset(g, x, a, d), N)
        p = 0
        for d in 1:N
            m1[d, c] += δ[d]
            for e in d:N
                p += 1
                m2[p, c] += δ[d] * δ[e]
            end
        end
    end
    return m1, m2
end

"""For each cell, the number of pairs `(s, s′)`, `s` its site and `s′ = s + o` inside the
lattice (`o` in `offs`), with `σ(s′)` another owner for which `counts(q)` holds: with
`counts` always true, the unweighted surface; with a kind test, a contact count."""
function recount_pairs(σ, g::Geo, offs, cap; counts = q -> true)
    n = zeros(Int, cap)
    for x in sites(σ)
        c = owner(σ, x)
        c == 0 && continue
        for o in offs
            y = step_site(g, x, o)
            y === nothing && continue
            q = owner(σ, y)
            (q != c && counts(q)) && (n[c] += 1)
        end
    end
    return n
end

"""The contact count of the partner kinds `ks` (0 the medium)."""
function recount_contacts(σ, kind, g, offs, cap, ks)
    return recount_pairs(σ, g, offs, cap; counts = q -> kind_of(kind, q) in ks)
end

"""
The Euler characteristic of every cell's site set (euler.jl): on a square or cubic lattice
with `:face` adjacency the complex of the sites, face-adjacent pairs, full 2×2 squares and
full 2×2×2 cubes; with `:full` the union of the closed unit pixels (voxels); on a
hexagonal lattice the sites, adjacent pairs and triangles. Sites beyond a closed edge are
outside every cell; a periodic axis wraps.
"""
function recount_euler(σ, g::Geo{N}, cap, adjacency::Symbol) where {N}
    g.hex && return euler_hex(σ, g, cap)
    return adjacency === :face ? euler_face(σ, g, cap) : euler_full(σ, g, cap)
end

# each block {x + Σ_{d∈S} ε_d e_d} inside the cell counts (-1)^|S|
function euler_face(σ, g::Geo{N}, cap) where {N}
    χ = zeros(Int, cap)
    for x in sites(σ)
        c = owner(σ, x)
        c == 0 && continue
        for S in 0:(2^N - 1)
            dims_in = [d for d in 1:N if (S >> (d - 1)) & 1 == 1]
            inside = all(Iterators.product(ntuple(_ -> 0:1, length(dims_in))...)) do ε
                o = ntuple(N) do d
                    k = findfirst(==(d), dims_in)
                    k === nothing ? 0 : ε[k]
                end
                y = step_site(g, x, o)
                y !== nothing && owner(σ, y) == c
            end
            inside && (χ[c] += iseven(length(dims_in)) ? 1 : -1)
        end
    end
    return χ
end

# the distinct faces of the cell's closed pixels: a face is its lowest corner and the set
# of axes it spans; corners wrap on a periodic axis
function euler_full(σ, g::Geo{N}, cap) where {N}
    faces = [Set{Tuple{NTuple{N, Int}, Int}}() for _ in 1:cap]
    for x in sites(σ)
        c = owner(σ, x)
        c == 0 && continue
        for S in 0:(2^N - 1), ε in Iterators.product(ntuple(_ -> 0:1, N)...)
            # the corner moves only along the axes the face does not span
            any(d -> (S >> (d - 1)) & 1 == 1 && ε[d] == 1, 1:N) && continue
            k = ntuple(d -> g.periodic[d] ? mod1(x[d] + ε[d], g.dims[d]) : x[d] + ε[d], N)
            push!(faces[c], (k, S))
        end
    end
    return [sum(f -> isodd(count_ones(f[2])) ? -1 : 1, F; init = 0) for F in faces]
end

# hexagonal: sites − edges + triangles; each site starts three edges and two triangles
function euler_hex(σ, g::Geo{2}, cap)
    χ = zeros(Int, cap)
    has(x, o, c) = (y = step_site(g, x, o); y !== nothing && owner(σ, y) == c)
    for x in sites(σ)
        c = owner(σ, x)
        c == 0 && continue
        χ[c] += 1
        χ[c] -= count(o -> has(x, o, c), ((1, 0), (0, 1), (1, -1)))
        χ[c] += has(x, (1, 0), c) & has(x, (0, 1), c)
        χ[c] += has(x, (1, 0), c) & has(x, (1, -1), c)
    end
    return χ
end

"""The number of connected pieces of every cell and the size of its largest piece, under
the face or the full adjacency (the same on a hexagonal lattice); `(0, 0)` for a cell
without sites."""
function recount_pieces(σ, g::Geo, cap, adjacency::Symbol)
    offs = adjacency === :face ? face_offsets(g) : full_offsets(g)
    seen = falses(size(σ))
    P = zeros(Int, cap)
    L = zeros(Int, cap)
    for x in sites(σ)
        c = owner(σ, x)
        (c == 0 || seen[x...]) && continue
        P[c] += 1
        n = 0
        stack = [x]
        seen[x...] = true
        while !isempty(stack)
            z = pop!(stack)
            n += 1
            for o in offs
                y = step_site(g, z, o)
                (y === nothing || seen[y...] || owner(σ, y) != c) && continue
                seen[y...] = true
                push!(stack, y)
            end
        end
        L[c] = max(L[c], n)
    end
    return P, L
end

"""The cluster volume and surface (compartments.jl): indexed by the root `cl[c]` of each
cell, 0 at every other slot; the surface counts the pairs whose sites have different
roots (the medium's root is 0), so pairs inside one cluster do not count."""
function recount_clusters(σ, cl, g::Geo, offs, cap)
    root(q) = q == 0 ? 0 : Int(cl[q])
    V = zeros(Int, cap)
    S = zeros(Int, cap)
    for x in sites(σ)
        r = root(owner(σ, x))
        r == 0 && continue
        V[r] += 1
        for o in offs
            y = step_site(g, x, o)
            y === nothing && continue
            root(owner(σ, y)) != r && (S[r] += 1)
        end
    end
    return V, S
end

"""The sum and the minimum of the site values `v` over every cell's sites (the minimum
`nothing` for a cell without sites)."""
function recount_site_values(σ, v, cap)
    s = zeros(Float64, cap)
    m = Vector{Any}(nothing, cap)
    for I in CartesianIndices(σ)
        c = σ[I]
        c == 0 && continue
        s[c] += v[I]
        m[c] = m[c] === nothing ? v[I] : min(m[c], v[I])
    end
    return s, m
end

# ---------------------------------------------------------------------------------------
# The oracle

column_name(::CorePotts.Part{:cell, K}) where {K} = K

"""The contact counts of a problem: the cell column of each with the kind mask it counts
(bit `k` for kind `k`, 0 the medium), from `prob.relations.contact_counts`."""
function contact_columns(prob)
    cc = get(prob.relations, :contact_counts, nothing)
    cc === nothing && return ()
    return map(x -> (; name = column_name(x.column), mask = x.mask), cc.counts)
end

"""
Every tracker of the host state `u` against the recount from its σ. Returns a
`NamedTuple` of `Bool`s, one per tracker present (`nothing` when the state does not hold
it): `volume`, `moments`, `contacts`, `surface`, `euler`, `euler_full`, `pieces`,
`pieces_full`, `clusters` (the volume and surface columns and the root labels), `sums`
and `mins` (the declared site sums and minima, given as `(column, site field)` and
`(column, stale, site field)`), and `pairs` (with `pairs = true`: the per-pair store,
`same_store`).
"""
function oracle(u, g::Geo, contacts; sums = (), mins = (), pairs = false)
    σ = Array(u.ownership)
    cell = map(Array, u.cell)
    cap = length(cell.kind)
    kind = cell.kind
    full = full_offsets(g)
    has(k) = haskey(cell, k)
    vol = recount_volume(σ, cap)
    live = vol .> 0
    r = (;
        volume = cell.volume == vol,
        moments = if has(:m1)
            m1, m2 = recount_moments(σ, g, cell.anchor, cap)
            inrange = all(
                c -> !live[c] || all(
                    d -> 1 <= cell.anchor[d, c] <= g.dims[d],
                    axes(cell.anchor, 1)
                ), 1:cap
            )
            inrange && cell.m1 == m1 && cell.m2 == m2
        end,
        contacts = if !isempty(contacts)
            all(contacts) do x
                ks = [k for k in 0:63 if (x.mask >> k) & 1 == 1]
                cell[x.name] == recount_contacts(σ, kind, g, full, cap, ks)
            end
        end,
        surface = has(:surface) ? cell.surface == recount_pairs(σ, g, full, cap) : nothing,
        euler = has(:euler) ? cell.euler == recount_euler(σ, g, cap, :face) : nothing,
        euler_full = has(:euler_full) ?
            cell.euler_full == recount_euler(σ, g, cap, :full) : nothing,
        pieces = if has(:pieces)
            P, L = recount_pieces(σ, g, cap, :face)
            cell.pieces == P && cell.largest_piece == L
        end,
        pieces_full = if has(:pieces_full)
            P, L = recount_pieces(σ, g, cap, :full)
            cell.pieces_full == P && cell.largest_piece_full == L
        end,
        clusters = has(:cluster_volume) ? clusters_ok(σ, cell, g, full, cap, live) :
            nothing,
        sums = isempty(sums) ? nothing : all(sums) do (col, field)
                s, _ = recount_site_values(σ, Array(getfield(u.site, field)), cap)
                # float sums: each cell to rounding (the walk adds float deltas)
                all(isapprox.(cell[col], s; rtol = 1.0e-5, atol = 1.0e-4))
        end,
        mins = isempty(mins) ? nothing : all(mins) do (col, stale, field)
                _, m = recount_site_values(σ, Array(getfield(u.site, field)), cap)
                all(c -> !live[c] || (cell[col][c] == m[c] && !cell[stale][c]), 1:cap)
        end,
        pairs = pairs ? same_store(cell, σ, g) : nothing,
    )
    return r
end

# the root labels (every live cell's root is live and its own root) and the totals
function clusters_ok(σ, cell, g, offs, cap, live)
    cl = cell.cluster
    roots = all(c -> !live[c] || (live[cl[c]] && cl[cl[c]] == cl[c]), 1:cap)
    V, S = recount_clusters(σ, cl, g, offs, cap)
    surf = haskey(cell, :cluster_surface) ? cell.cluster_surface == S : true
    return roots && cell.cluster_volume == V && surf
end

"""The trackers that fail the oracle in `r` (the names whose value is `false`)."""
failing(r) = [k for (k, v) in pairs(r) if v === false]

"""
Run `prob` by `alg` on `backend` for `n` MCSs, one step at a time, and check the oracle
on the initial state and after every MCS. Returns `(; stages, sigma, cells, stats)`:
`stages[k]` is the oracle of the state after MCS `k - 1` (`stages[1]` the initial state),
`sigma[k]` and `cells[k]` its ownership and cell columns, and `stats` the lifecycle
statistics after the last MCS.
"""
function oracle_run(prob, alg, n; backend = nothing, kw...)
    integ = init(
        prob, alg; save_start = false, save_end = false, save_everystep = false,
        (backend === nothing ? (;) : (; backend))...
    )
    g = geo(prob.lattice)
    cc = contact_columns(prob)
    u = current_state(integ)
    stages = [oracle(u, g, cc; kw...)]
    sigma = [Array(u.ownership)]
    cells = [map(Array, u.cell)]
    for _ in 1:n
        step!(integ)
        u = current_state(integ)
        push!(stages, oracle(u, g, cc; kw...))
        push!(sigma, Array(u.ownership))
        push!(cells, map(Array, u.cell))
    end
    return (; stages, sigma, cells, stats = integ.stats.lifecycle)
end

# ---------------------------------------------------------------------------------------
# The per-pair contact store (D-383): refused under the lifecycle today (#215 lifts it)

"""The store of σ: for each cell `c`, the set of its rows `(q, n, s)` over the full
neighbors: `q` a partner cell (not the medium), `n` the links `(x, x + o)` with `σ(x) = c`
and `σ(x + o) = q`, and `s` the sum over them of `2δ(x) + o`, `δ` the minimum image of `x`
from `c`'s anchor (contact_pairs.jl)."""
function recount_pair_rows(σ, g::Geo{N}, anchor, cap) where {N}
    rows = [Dict{Int, Tuple{Int, Vector{Int}}}() for _ in 1:cap]
    for x in sites(σ)
        c = owner(σ, x)
        c == 0 && continue
        a = ntuple(d -> Int(anchor[d, c]), N)
        δ = [min_offset(g, x, a, d) for d in 1:N]
        for o in full_offsets(g)
            y = step_site(g, x, o)
            y === nothing && continue
            q = owner(σ, y)
            (q == 0 || q == c) && continue
            n, s = get(rows[c], q, (0, zeros(Int, N)))
            rows[c][q] = (n + 1, s .+ 2 .* δ .+ collect(o))
        end
    end
    return [Set((q, n, s) for (q, (n, s)) in r) for r in rows]
end

"""
`same_store`: the store columns of `cell` hold the rows of `recount_pair_rows` as sets.
A slot with a partner and a count of 0 is a link that the next compaction removes, and is
ignored; an empty slot (partner 0) holds zeros.
"""
function same_store(cell, σ, g::Geo{N}) where {N}
    P, C, S = cell.pair_cell, cell.pair_count, cell.pair_sum
    D, cap = size(P)
    want = recount_pair_rows(σ, g, cell.anchor, cap)
    return all(1:cap) do c
        sums(j) = S[((j - 1) * N + 1):(j * N), c]
        free = all(j -> P[j, c] != 0 || (C[j, c] == 0 && all(iszero, sums(j))), 1:D)
        got = Set(
            (Int(P[j, c]), Int(C[j, c]), Int.(S[((j - 1) * N + 1):(j * N), c]))
                for j in 1:D if P[j, c] != 0 && C[j, c] > 0
        )
        free && got == want[c]
    end
end

"""Whether σ changed only in the MCSs `events` of `res` (the sweep is null)."""
function null_sweep(res, events)
    n = length(res.sigma) - 1
    return all(k -> (k in events) || res.sigma[k + 1] == res.sigma[k], 1:n)
end
