# The commit of the per-pair contact store grouped by partner (`_commit_pairs!`): one slot
# find and one add per distinct (row, partner), not per link. Against a link-by-link
# reference commit (the commit before the grouping), copy by copy: the same columns, slot
# order and status word, on square, hexagonal and 3D lattices, both load modes, and full
# rows. The grouping itself: fewer reads of the partner column. JET.

@testsetup module CP_grouped
using Test, CorePotts, Random
using CorePotts: contact_pair_state, init_moments, ContactPairs, coordinates, shift,
    linear_index, min_image, commit_volume!, commit_moments!
include("shared/gg_model.jl")
include("shared/contact_pairs.jl")

# The reference: each link of the target on its own, as the commit before the grouping
function ref_commit!(cell, σ, rel, lat, prop, status, lk)
    o, n, x = prop.old, prop.new, prop.x
    for k in 1:length(rel)
        inside, y = shift(lat, x, rel.offsets[k])
        inside || continue
        q = σ[linear_index(lat, y)]
        q == 0 && continue
        d = min_image(lat, y, x)
        if q != o && o != 0
            ref_add!(cell, status, lat, o, q, x, d, Int32(-1), lk)
            ref_add!(cell, status, lat, q, o, x, d, Int32(-1), lk)
        end
        if q != n && n != 0
            ref_add!(cell, status, lat, n, q, x, d, Int32(1), lk)
            ref_add!(cell, status, lat, q, n, x, d, Int32(1), lk)
        end
    end
    return nothing
end
function ref_add!(cell, status, lat::Lattice{N}, c, q, x, d, s, lk) where {N}
    j = CorePotts._pair_slot!(cell.pair_cell, status, c, q, lk)
    j == 0 && return nothing
    cell.pair_count[j, c] += s
    haskey(cell, :pair_sum) || return nothing
    δ = min_image(lat, x, CorePotts.anchor(cell, c, Val(N)))
    for e in 1:N
        cell.pair_sum[(j - 1) * N + e, c] += s * ((2 * δ[e] + d[e]) % Int32)
    end
    return nothing
end

# The copies x: σ(x) → σ(y) of every `stride`-th target and each distinct neighbor owner
function gp_copies(σ, lat, rel; stride = 1)
    props = Proposal{ndims(lat)}[]
    for i in 1:stride:nsites(lat)
        x = coordinates(lat, i)
        seen = Int32[]
        for (k, off) in enumerate(rel.offsets)
            inside, y = shift(lat, x, off)
            inside || continue
            j = linear_index(lat, y)
            w = Int32(σ[j])
            (w == σ[i] || w in seen) && continue
            push!(seen, w)
            push!(props, Proposal(i, j, x, k, Int32(σ[i]), w))
        end
    end
    return props
end

# whether the target of `prop` has two links or more to one partner (with `work`: to one
# whose rows the commit changes, a partner other than old with a cell old, or other than
# new with a cell new)
function multi_link(σ, lat, rel, prop; work = false)
    owners = Int32[]
    for off in rel.offsets
        inside, y = shift(lat, prop.x, off)
        inside || continue
        q = Int32(σ[linear_index(lat, y)])
        q == 0 || push!(owners, q)
    end
    o, n = prop.old, prop.new
    changes(q) = !work || (q != o && o != 0) || (q != n && n != 0)
    return any(q -> count(==(q), owners) >= 2 && changes(q), unique(owners))
end

# Random copies in a row, each applied to a copy of the state by the grouped commit and by
# the reference; the state moves on by the grouped commit (σ, volumes, moments, store).
# Returns the number of copies with a mismatch, of copies compared, and of copies whose
# target has two links or more to one partner.
function gp_compare(st, lat, spec, lk; ncopy = 200, seed = 11)
    rel = relation(spec, lat)
    cp = relation(ContactPairs(spec), lat).relation
    ctx = (; lattice = lat)
    rng = Xoshiro(seed)
    nbad = nmulti = n = 0
    for _ in 1:ncopy
        props = gp_copies(st.ownership, lat, rel; stride = 3)
        prop = props[rand(rng, eachindex(props))]
        # keep the cells alive: a copy that would empty one is left out
        prop.old != 0 && st.cell.volume[prop.old] == 1 && continue
        st.ownership[prop.target] = prop.new
        commit_volume!(st, nothing, prop, ctx)
        commit_moments!(st.cell, lat, prop)
        ref = deepcopy(st.cell)
        rs = deepcopy(st.model[CorePotts.PAIR_STATUS])
        ref_commit!(ref, st.ownership, cp, lat, prop, rs, lk)
        s = st.model[CorePotts.PAIR_STATUS]
        CorePotts._commit_pairs!(st.cell, st.ownership, cp, lat, prop, s, lk)
        n += 1
        nmulti += multi_link(st.ownership, lat, rel, prop)
        same = ref.pair_cell == st.cell.pair_cell && ref.pair_count == st.cell.pair_count &&
            (!haskey(ref, :pair_sum) || ref.pair_sum == st.cell.pair_sum) && rs == s
        nbad += !same
    end
    return nbad, n, nmulti
end

# A matrix that counts its reads (the partner column, to count the slot scans)
struct CountingMatrix <: AbstractMatrix{Int32}
    a::Matrix{Int32}
    reads::Base.RefValue{Int}
end
Base.size(m::CountingMatrix) = size(m.a)
Base.getindex(m::CountingMatrix, i::Int, j::Int) = (m.reads[] += 1; m.a[i, j])
Base.setindex!(m::CountingMatrix, v, i::Int, j::Int) = (m.a[i, j] = v; m)

include("shared/export_all.jl")
end

@testitem "contact pairs: the commit grouped by partner equals link by link" setup = [
    CP_grouped,
] tags = [:corepotts, :contact_pairs] begin
    # square (two boundaries, two relations), hexagonal and 3D; sums kept or not
    cases = (
        (
            "square, Moore(1), axis 1 periodic", (30, 24), 5, Moore(1), 16, Square(),
            (Periodic(), Closed()),
        ),
        ("square, Moore(1), closed", (30, 24), 5, Moore(1), 16, Square(), Closed()),
        ("square, Moore(2), periodic", (30, 24), 5, Moore(2), 24, Square(), Periodic()),
        ("square, VonNeumann(1)", (30, 24), 5, VonNeumann(1), 16, Square(), Closed()),
        (
            "hexagonal, Hex(1)", (30, 24), 5, Hex(1), 16, Hexagonal(),
            (Periodic(), Closed()),
        ),
        (
            "3D, Moore(1)", (15, 12, 12), 4, Moore(1), 32, Square(),
            (Periodic(), Closed(), Closed()),
        ),
    )
    @testset "$name, sums $sums, $(typeof(lk))" for (
                name, dims, side, spec, degree, geometry, boundary,
            ) in cases, sums in (true, false), lk in (Val(false), Val(true))
        st, lat = cp_state(dims, side, spec; degree, sums, geometry, boundary)
        nbad, n, nmulti = gp_compare(st, lat, spec, lk)
        @test n > 150
        @test nbad == 0
        # the case under test occurred: targets with several links to one partner
        @test nmulti > n ÷ 4
        # control: the store followed the copies and is exact
        @test cp_matches(st, lat, relation(spec, lat))
        @test st.model[CorePotts.PAIR_STATUS] == UInt32[0]
    end
    @testset "full rows: the same slots and status word, $(typeof(lk))" for lk in (
            Val(false), Val(true),
        )
        # cells one site apart touch no cell; two slots per row soon fill as gaps close
        lat = Lattice((30, 30))
        σ, kinds = blocks((30, 30), 5; gap = 1)
        n = length(kinds)
        m = init_moments(σ, lat, n)
        s = contact_pair_state(σ, lat, Moore(1), n; degree = 2, anchor = m.anchor)
        u = initial_state(σ, kinds; cell = merge(m, s.cell), model = s.model)
        nbad, k, nmulti = gp_compare(u, lat, Moore(1), lk; ncopy = 400, seed = 5)
        @test k > 300
        @test nbad == 0
        @test nmulti > 0
        # the case under test occurred: a row was full
        @test u.model[CorePotts.PAIR_STATUS][1] != 0
    end
end

@testitem "contact pairs: the commit finds each partner's slot once" setup = [
    CP_grouped,
] tags = [:corepotts, :contact_pairs] begin
    using JET: @test_opt
    st, lat = cp_state((30, 24), 5, Moore(1); degree = 16, boundary = Closed())
    rel = relation(Moore(1), lat)
    cp = relation(ContactPairs(Moore(1)), lat).relation
    # the reads of the partner column by the grouped commit and by the reference
    function reads(prop)
        σ = copy(st.ownership)
        σ[prop.target] = prop.new
        return map((CorePotts._commit_pairs!, ref_commit!)) do commit!
            cell = deepcopy(st.cell)
            ids = CountingMatrix(cell.pair_cell, Ref(0))
            c = merge(cell, (; pair_cell = ids))
            commit!(c, σ, cp, lat, prop, zeros(UInt32, 1), Val(false))
            ids.reads[]
        end
    end
    props = gp_copies(st.ownership, lat, rel)
    multi = filter(p -> multi_link(st.ownership, lat, rel, p; work = true), props)
    single = filter(p -> !multi_link(st.ownership, lat, rel, p; work = true), props)
    @test length(multi) > 20
    # a target with two links or more to one partner finds that partner's slots once
    @test all(p -> (r = reads(p); r[1] < r[2]), multi)
    # control: when no changed pair has two links, the reads are those link by link
    nread = count(p -> reads(p)[2] > 0, single)
    @test nread > 5
    @test count(p -> (r = reads(p); r[1] == r[2] > 0), single) == nread
    @test_opt target_modules = (CorePotts,) CorePotts._commit_pairs!(
        st.cell, st.ownership, cp, lat, first(props), zeros(UInt32, 1), Val(true)
    )
end
