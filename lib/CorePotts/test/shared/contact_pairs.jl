# Definitions of contact_pairs_tests.jl that the device items use: a Graner–Glazier model
# that keeps the moments and the per-pair contact store, and an independent brute-force
# oracle of the store from σ.
using CorePotts: min_image, pair_contacts, commit_volume!, commit_moments!,
    commit_contact_pairs!, init_moments, contact_pair_state, ContactPairs, pair_slot,
    pair_point
using CorePotts.KernelAbstractions: @kernel, @index

# Brute force: for each cell c with an anchor column, every link (s, s′) with σ(s) = c, s′
# a neighbor of s over `rel` inside the lattice and σ(s′) = q ∉ {0, c}: the count of (c, q)
# and the sum of δ(s) + δ(s′), each δ the minimum-image offset from c's anchor.
function cp_brute(σ, lat::Lattice{N}, rel, anchor) where {N}
    out = Dict{Tuple{Int, Int}, Tuple{Int, Vector{Int}}}()
    for i in 1:nsites(lat)
        c = Int(σ[i])
        c == 0 && continue
        x = coordinates(lat, i)
        a = anchor === nothing ? x : ntuple(d -> Int(anchor[d, c]), N)
        for o in rel.offsets
            inside, y = shift(lat, x, o)
            inside || continue
            q = Int(σ[linear_index(lat, y)])
            (q == 0 || q == c) && continue
            n, s = get(out, (c, q), (0, zeros(Int, N)))
            p = collect(min_image(lat, x, a)) .+ collect(min_image(lat, y, a))
            out[(c, q)] = (n + 1, s .+ p)
        end
    end
    return out
end

# The store's live slots as the oracle's Dict (sums only when the state has them)
function cp_store(cell, N)
    out = Dict{Tuple{Int, Int}, Tuple{Int, Vector{Int}}}()
    D, ncell = size(cell.pair_cell)
    for c in 1:ncell
        for j in 1:D
            q = Int(cell.pair_cell[j, c])
            q == 0 && break
            n = Int(cell.pair_count[j, c])
            n == 0 && continue
            s = haskey(cell, :pair_sum) ?
                Int.(cell.pair_sum[((j - 1) * N + 1):(j * N), c]) : zeros(Int, N)
            out[(c, q)] = (n, s)
        end
    end
    return out
end

# The store equals the oracle (sums compared only when kept)
function cp_matches(u, lat::Lattice{N}, rel) where {N}
    sums = haskey(u.cell, :pair_sum)
    b = cp_brute(u.ownership, lat, rel, sums ? u.cell.anchor : nothing)
    s = cp_store(u.cell, N)
    sums || (b = Dict(k => (v[1], zeros(Int, N)) for (k, v) in b))
    return b == s
end

# The rows between sweeps: filled slots first, no slot of count 0, no partner twice, no
# medium partner, every count matched by its mirror (the relation is symmetric)
function cp_rows_ok(cell)
    D, ncell = size(cell.pair_cell)
    for c in 1:ncell
        ids = cell.pair_cell[:, c]
        k = something(findfirst(==(0), ids), D + 1) - 1
        all(==(0), ids[(k + 1):end]) || return false
        all(==(0), cell.pair_count[(k + 1):end, c]) || return false
        allunique(ids[1:k]) || return false
        all(j -> cell.pair_count[j, c] > 0, 1:k) || return false
        for j in 1:k
            pair_contacts(cell, ids[j], c) == cell.pair_count[j, c] || return false
        end
    end
    return true
end

function cp_commit!(st, p, prop, ctx)
    commit_volume!(st, p, prop, ctx)
    commit_moments!(st.cell, ctx, prop)
    commit_contact_pairs!(st, ctx, prop)
    return nothing
end
# the control: the same model without the store's commit
function cp_commit_stale!(st, p, prop, ctx)
    commit_volume!(st, p, prop, ctx)
    commit_moments!(st.cell, ctx, prop)
    return nothing
end

# Moment trackers about given anchors (to start them off center, so the runs re-center)
function cp_moments(σ, lat::Lattice{N}, anchor) where {N}
    ncell = size(anchor, 2)
    m1 = zeros(Int64, N, ncell)
    m2 = zeros(Int64, N * (N + 1) ÷ 2, ncell)
    for i in 1:nsites(lat)
        c = Int(σ[i])
        c == 0 && continue
        δ = min_image(lat, coordinates(lat, i), ntuple(d -> Int(anchor[d, c]), N))
        for d in 1:N
            m1[d, c] += δ[d]
            for e in d:N
                m2[CorePotts._pair(N, d, e), c] += δ[d] * δ[e]
            end
        end
    end
    return (; anchor, m1, m2)
end

# A tiled state, cells straddling the periodic seam of axis 1, a few cells removed (medium),
# anchors `off` sites from the cells' centers on axis 1. With `boundary`, the lattice's
# boundaries instead (on a closed axis 1 the shifted cells are cut at the faces)
function cp_state(
        dims::NTuple{N}, side, rel; degree, off = 3, sums = true, geometry = Square(),
        boundary = (Periodic(), ntuple(_ -> Closed(), N - 1)...)
    ) where {N}
    lat = Lattice(dims; boundary, geometry)
    σ, kinds = blocks(dims, side; gap = 0)
    σ = circshift(σ, ntuple(d -> d == 1 ? 2 : 0, N))
    for c in (3, 8)
        σ[σ .== c] .= 0
    end
    n = length(kinds)
    m = init_moments(σ, lat, n)
    a = copy(m.anchor)
    a[1, :] .= mod1.(a[1, :] .+ off, dims[1])
    m = cp_moments(σ, lat, a)
    ps = contact_pair_state(σ, lat, rel, n; degree, anchor = sums ? m.anchor : nothing)
    st = initial_state(σ, kinds; cell = merge(m, ps.cell), model = ps.model)
    return st, lat
end

function cp_problem(
        st, lat, rel; tmax = 20, commit! = cp_commit!, T = Float64, seed = 3, V0 = 25,
        proposal = Moore(1), pairs = rel, sys = nothing, delta_H = gg_delta_H
    )
    f = CPMFunction(delta_H; commit!, temperature = gg_temperature, sys)
    p = merge(gg_params(T), (; V0 = T(V0), T = T(12)))
    return PottsProblem(
        f, st, lat, (0, tmax), p; contact = rel, proposal,
        relations = (; contact_pairs = ContactPairs(pairs)), seed
    )
end

# The Graner–Glazier ΔH plus a small term that reads the store in the copy step: the
# count of (old, new) and the contact point of `old` in `new`'s row (either may be the
# medium, and the slot may be missing or hold a count of 0)
function cp_reads_delta_H(st, p, prop, ctx)
    T = typeof(p.λ)
    n = pair_contacts(st.cell, prop.old, prop.new)
    x = if haskey(st.cell, :pair_sum)
        j = pair_slot(st.cell, prop.new, prop.old)
        pair_point(T, st.cell, ctx.lattice, prop.new, j)
    else
        ntuple(_ -> zero(T), Val(ndims(ctx.lattice)))
    end
    return gg_delta_H(st, p, prop, ctx) + T(1) / T(100) * (T(n) + sum(x))
end

# A model description that declares that the copy step reads no named relation, as a
# symbolic layer may: the checkerboard spacing then covers the store only through its own
# term (`_copy_step_reach`)
struct CPDeclared end
CorePotts.copy_step_relations(::CPDeclared, f) = ()

# a saved state with host arrays (a device run)
cp_host(u) = (; ownership = Array(u.ownership), cell = map(Array, u.cell))

# CAS contention: `n` work items insert partners 1:m (item i: partner i mod m + 1) into
# row 1 and count them
@kernel function cp_insert_kernel!(ids, cnt, status, m)
    i = @index(Global, Linear)
    q = Int32(rem(i, m) + 1)
    j = CorePotts._pair_slot!(ids, status, Int32(1), q)
    j == 0 || CorePotts.Atomix.@atomic cnt[j, 1] += Int32(1)
end
