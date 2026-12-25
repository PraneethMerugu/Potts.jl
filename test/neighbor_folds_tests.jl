# Between-sweep neighbor folds (#172, W5.3b): `neighbors(r)` and `common_surface_area(a, b)`
# against a brute-force count from σ on square, hexagonal and 3D lattices, with periodic
# seams; after copies (both algorithms), after a retirement into the neighbor of longest
# interface, a division and a `@convert_sites` pass; a Notch–Delta-style update against a
# host oracle; the refusals; the overflow failure; and models that do not read them compile
# as before.

@testsetup module NeighborFoldsSetup
using PottsDynamics, Test
using PottsDynamics: CorePotts
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))

# Every cell reads its neighbors after the sweep (`n_*`) and before it (`b_*`, from the
# table refreshed at the previous MCS boundary).
@potts_model NFRead begin
    @structural_parameters begin
        dims = (20, 20)
        geometry = Square()
        boundary = Periodic()
        hood = Moore(1)
        temp = 6.0
    end
    @kinds medium A B
    @variables begin
        lab(cell) = 0.0
        n_count(cell) = 0.0
        n_sum(cell) = 0.0
        n_medium(cell) = 0.0
        n_lab(cell) = 0.0
        n_lab2(cell) = 0.0
        n_any(cell) = 0.0
        n_best(cell)::CellRef
        b_count(cell) = 0.0
        b_lab(cell) = 0.0
    end
    @lattice Lattice(dims; geometry, boundary, neighborhood = hood)
    @energy begin
        cells(A, B) => (volume - 9)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @before_mcs begin
        b_count ~ count(true for n in neighbors(id))
        b_lab ~ sum(common_surface_area(id, n) * lab[n] for n in neighbors(id))
    end
    @after_mcs begin
        n_count ~ count(true for n in neighbors(id))
        n_sum ~ sum(common_surface_area(id, n) for n in neighbors(id))
        n_medium ~ common_surface_area(id, 0)
        n_lab ~ sum(common_surface_area(n, id) * lab[n] for n in neighbors(id))
        n_lab2 ~ sum(lab[n]^2 for n in neighbors(id) if kind[n] == B)
        n_any ~ 1.0 * any(kind[n] == B for n in neighbors(id))
        n_best ~ argmax(common_surface_area(id, n) for n in neighbors(id))
    end
    @sweep Metropolis(; temperature = temp)
end

# The sweep holds the cells still (every copy raises the energy at this temperature; the
# contact weight is low enough that a corner site of a 3D cube stays), so
# only the lifecycle moves σ: each B cell retires into its neighbor of longest interface at
# MCS 2, and the A cells with a neighbor divide at MCS 4.
@potts_model NFLife begin
    @structural_parameters begin
        dims = (24, 24)
        geometry = Square()
        plane = (1.0, 0.0)
    end
    @kinds medium A B
    @variables begin
        lab(cell) = 0.0
        heir(cell)::CellRef
        vt(cell) = 9.0
        b_count(cell) = 0.0
        b_lab(cell) = 0.0
    end
    @lattice Lattice(dims; geometry)
    @energy begin
        cells => 20.0 * (volume - vt)^2
        contacts => 1.0 * (kind != neighbor_kind)
    end
    @before_mcs begin
        b_count ~ count(true for n in neighbors(id))
        b_lab ~ sum(common_surface_area(id, n) * lab[n] for n in neighbors(id))
    end
    @after_mcs heir ~ argmax(common_surface_area(id, n) for n in neighbors(id))
    @remove cells(B) when = mcs == 2, sites => heir, vt[heir] += volume
    @divide cells(A) when = (mcs == 4) && (count(true for n in neighbors(id)) >= 1),
        normal = plane, vt => Halve()
    @sweep Metropolis(; temperature = 1.0e-9)
end

# The retirement of `NFLife` with the destination written in the rule
@potts_model NFRetireInline begin
    @kinds medium A B
    @variables begin
        lab(cell) = 0.0
        vt(cell) = 9.0
    end
    @lattice Lattice((24, 24))
    @energy begin
        cells => 20.0 * (volume - vt)^2
        contacts => 1.0 * (kind != neighbor_kind)
    end
    @remove cells(B) when = mcs == 2,
        sites => argmax(common_surface_area(id, n) for n in neighbors(id))
    @sweep Metropolis(; temperature = 1.0e-9)
end

# A `@convert_sites` pass allocates a lamellipodium at MCS 2 on its cytoplasm's `sub` sites.
# A retirement in the same MCS, after the pass, removes a lamellipodium without neighbors:
# it reads the table rebuilt after the pass, where the new cell touches its cytoplasm.
@potts_model NFConvert begin
    @kinds medium cytoplasm lamellipodium
    @variables begin
        sub(site) = 0.0
        lab(cell) = 0.0
        b_count(cell) = 0.0
        b_lab(cell) = 0.0
    end
    @lattice Lattice((24, 24); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(cytoplasm) => 20.0 * (volume - 36.0)^2
        cells(lamellipodium) => 20.0 * (volume - 4.0)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @before_mcs begin
        b_count ~ count(true for n in neighbors(id))
        b_lab ~ sum(common_surface_area(id, n) * lab[n] for n in neighbors(id))
    end
    @convert_sites protrusion clusters(cytoplasm) begin
        to = sibling(lamellipodium)
        at = sub > 0.5
        p = ifelse(mcs == 2, 1.0, 0.0)
    end
    @remove cells(lamellipodium) when = count(true for n in neighbors(id)) == 0
    @sweep Metropolis(; temperature = 1.0e-9)
end

# Notch–Delta-style lateral signaling (after Collier et al. 1996): each cell's signal is
# its neighbors' Delta weighted by the shared interface, over its surface.
@potts_model NFNotch begin
    @kinds medium A
    @parameters begin
        dt = 0.2
        ka = 0.01
        kb = 100.0
    end
    @variables begin
        notch(cell) = 0.0
        delta(cell) = 0.0
        signal(cell) = 0.0
    end
    @lattice Lattice((24, 24); neighborhood = Moore(1))
    @energy begin
        cells => (volume - 9)^2
        contacts => 2.0 * (kind != neighbor_kind)
    end
    @before_mcs delta ~ Pre(delta) + dt * (1 / (1 + kb * Pre(notch)^2) - Pre(delta))
    @after_mcs begin
        signal ~ sum(delta[n] * common_surface_area(id, n) for n in neighbors(id)) / surface
        notch ~ Pre(notch) + dt * (signal^2 / (ka + signal^2) - Pre(notch))
    end
    @sweep Metropolis(; temperature = 4.0)
end

# The medium as an element (`medium = true`) next to the default form, in one model
@potts_model NFMedium begin
    @kinds medium A B
    @variables begin
        lab(cell) = 0.0
        m_count(cell) = 0.0
        m_perim(cell) = 0.0
        m_best(cell)::CellRef
        m_lab(cell) = 0.0
        m_kind0(cell) = 0.0
        c_count(cell) = 0.0
        c_best(cell)::CellRef
    end
    @lattice Lattice((20, 20); neighborhood = Moore(1))
    @energy begin
        cells(A, B) => (volume - 9)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @after_mcs begin
        m_count ~ count(true for n in neighbors(id; medium = true))
        m_perim ~ sum(common_surface_area(id, n) for n in neighbors(id; medium = true))
        m_best ~ argmax(common_surface_area(id, n) for n in neighbors(id; medium = true))
        # a cell variable reads 0 at the medium
        m_lab ~ sum(lab[n] + 1.0 for n in neighbors(id; medium = true))
        m_kind0 ~ count(kind[n] == medium for n in neighbors(id; medium = true))
        c_count ~ count(true for n in neighbors(id))
        c_best ~ argmax(common_surface_area(id, n) for n in neighbors(id))
    end
    @sweep Metropolis(; temperature = 6.0)
end

# Moving cells where only a lifecycle rule reads the table: an A cell turns B at MCS 3 when
# its interface with the medium after the sweep exceeds `cut`.
@potts_model NFMoveCond begin
    @kinds medium A B
    @parameters cut = 8.0
    @variables lab(cell) = 0.0
    @lattice Lattice((20, 20); neighborhood = Moore(1))
    @energy begin
        cells(A, B) => (volume - 9)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @transition cells(A) => B when = (mcs == 3) && (common_surface_area(id, 0) > cut)
    @sweep Metropolis(; temperature = 6.0)
end

# Moving cells where only a division plane reads the table: at MCS 3 every A cell divides
# along axis 1 when its interface with the medium after the sweep exceeds `cut`, else its
# normal is zero and the division is skipped. A daughter keeps its parent's number in `pid`
# (a daughter starts with its parent's values).
@potts_model NFMovePlane begin
    @kinds medium A B
    @parameters cut = 8.0
    @variables begin
        lab(cell) = 0.0
        pid(cell) = 0.0
    end
    @lattice Lattice((20, 20); neighborhood = Moore(1))
    @energy begin
        cells(A, B) => (volume - 9)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @before_mcs pid ~ 1.0 * id
    @divide cells(A) when = mcs == 3,
        normal = (ifelse(common_surface_area(id, 0) > cut, 1.0, 0.0), 0.0)
    @sweep Metropolis(; temperature = 6.0)
end

# Still cells whose cell equation (explicit, or `Adaptive`) relaxes `y` to the cell's
# contact measure with the medium and its neighbors, and whose link rule binds the pairs
# that share more than `k` links.
@potts_model NFEqLink begin
    @kinds medium A B
    @parameters k = 0.0
    @variables begin
        lab(cell) = 0.0
        y(cell) = 0.0
        vt(cell) = 9.0
    end
    @relationship bond(cell, cell) capacity = 16
    @lattice Lattice((20, 20); neighborhood = Moore(1))
    @energy cells => 20.0 * (volume - vt)^2
    @equations D(y) ~ common_surface_area(id, 0) - y +
        sum(common_surface_area(id, n) for n in neighbors(id))
    @link bond when = new_contact(a, b) && (common_surface_area(a, b) > k)
    @sweep Metropolis(; temperature = 1.0e-9)
end

"""
Cells in blocks of side `w`, apart by `gap` sites of medium (no gap along axis 1, so rows
of cells touch from the start), shifted by one site along axis 1 so that on a periodic
lattice a cell lies across the seam. Returns σ and the number of cells.
"""
function nf_state(dims; w = 3, gap = 1)
    σ = zeros(Int32, dims)
    c = 0
    starts = ntuple(
        k -> k == 1 ? (1:w:(dims[k] - w + 1)) : (1:(w + gap):(dims[k] - w + 1)),
        length(dims)
    )
    for I in Iterators.product(starts...)
        c += 1
        σ[map(s -> s:(s + w - 1), I)...] .= c
    end
    return circshift(σ, ntuple(k -> k == 1 ? -1 : 0, length(dims))), c
end
function nf_op(σ, n)
    kinds = [isodd(c) ? :A : :B for c in 1:n]
    return [ownership => σ, kind => kinds, :lab => Float64.(1:n)]
end
# `NFLife`'s: each cell's target volume is its volume, so the sweep holds it still
nf_life_op(σ, n) = [nf_op(σ, n); :vt => Float64[count(==(c), σ) for c in 1:n]]

# The bytes of 3 warm `step!`s of `NFRead` and `NFLife` under each algorithm, by
# `measure(step!, integ)` (`call_allocated`), after 3 warm-up steps in the same call (so in
# the same world, D-404), as `"<algorithm> <model>" => bytes`
function nf_warm_bytes(measure::F) where {F}
    σ, n = nf_state((20, 20))
    out = Pair{String, Vector{Int}}[]
    for alg in (SequentialCPM(), CheckerboardCPM()), sys in (
                NFRead(; name = :nf), NFLife(; name = :nl, dims = (20, 20)),
            )
        prob = PottsProblem(sys, nf_op(σ, n), (0, 100); seed = 1, capacity = 2n)
        integ = init(prob, alg; save_everystep = false)
        for _ in 1:3
            step!(integ)
        end
        bytes = [measure(step!, integ) for _ in 1:3]
        push!(out, "$(nameof(typeof(alg))) $(nameof(sys))" => bytes)
    end
    return out
end

"""Brute force from σ: `(pairs, medium)`, the summed weights of the site pairs (s, s′),
s′ ∈ R(s) inside the lattice, per ordered cell pair and per cell with the medium."""
function nf_oracle(σ, lat, rel)
    pairs = Dict{Tuple{Int, Int}, Float64}()
    med = Dict{Int, Float64}()
    for i in 1:CorePotts.nsites(lat)
        a = Int(σ[i])
        a == 0 && continue
        x = CorePotts.coordinates(lat, i)
        for k in 1:length(rel)
            inside, y = CorePotts.shift(lat, x, rel.offsets[k])
            inside || continue
            b = Int(σ[CorePotts.linear_index(lat, y)])
            b == a && continue
            w = Float64(CorePotts.weight(rel, k))
            if b == 0
                med[a] = get(med, a, 0.0) + w
            else
                pairs[(a, b)] = get(pairs, (a, b), 0.0) + w
            end
        end
    end
    return pairs, med
end
nf_neighbors(pairs, c) = sort!([b for (a, b) in keys(pairs) if a == c])

"""The stored contact table of `u` equals the brute force of its σ."""
function nf_table_ok(u, lat, rel)
    σ = Array(u.ownership)
    pairs, med = nf_oracle(σ, lat, rel)
    nbr = Array(u.cell.contact_nbr)
    m = Array(u.cell.contact_measure)
    medc = Array(u.cell.contact_medium)
    vol = Array(u.cell.volume)
    ok = all(iszero, Array(u.cell.contact_overflow))
    for c in 1:length(vol)
        row = filter(!=(0), nbr[:, c])
        # a row is filled from slot 1 with no gap
        ok &= all(!=(0), nbr[1:length(row), c])
        ok &= sort(row) == nf_neighbors(pairs, c)
        ok &= all(k -> m[k, c] ≈ pairs[(c, nbr[k, c])], eachindex(row))
        ok &= medc[c] ≈ get(med, c, 0.0)
    end
    return ok
end

"""The reads of `cell` (prefix `n`: after the sweep; `b`: before it) against σ."""
function nf_reads_ok(σ, cell, lat, rel; prefix = :n)
    pairs, med = nf_oracle(Array(σ), lat, rel)
    col(s) = Array(getfield(cell, Symbol(prefix, :_, s)))
    lab = Array(cell.lab)
    kinds = Array(cell.kind)
    vol = Array(cell.volume)
    # the cells of σ that are alive now (a daughter born after the read copied its
    # parent's value)
    present = Set(Int.(Array(σ)))
    ok = true
    for c in 1:length(vol)
        vol[c] > 0 && c in present || continue
        nb = nf_neighbors(pairs, c)
        ok &= col(:count)[c] == length(nb)
        ok &= col(:lab)[c] ≈ sum((pairs[(c, b)] * lab[b] for b in nb); init = 0.0)
        prefix === :n || continue
        ok &= col(:sum)[c] ≈ sum((pairs[(c, b)] for b in nb); init = 0.0)
        ok &= col(:medium)[c] ≈ get(med, c, 0.0)
        ok &= col(:lab2)[c] ≈ sum((lab[b]^2 for b in nb if kinds[b] == 2); init = 0.0)
        ok &= col(:any)[c] == (any(b -> kinds[b] == 2, nb) ? 1 : 0)
        best = Int(Array(cell.n_best)[c])
        # the neighbor of longest interface, the lowest number among ties; 0 for none
        ok &= best == (isempty(nb) ? 0 : nb[argmax([pairs[(c, b)] for b in nb])])
    end
    return ok
end

"""The message of the error `f()` throws, unwrapping `LoadError`s."""
function nf_msg(f)
    try
        f()
    catch e
        while e isa LoadError
            e = e.error
        end
        return sprint(showerror, e)
    end
    return ""
end
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "neighbor folds equal a brute force from σ (square, hex, 3D)" setup = [
    NeighborFoldsSetup,
] tags = [:potts, :neighbor_folds] begin
    cases = (
        ("square periodic", (20, 20), Square(), Periodic(), Moore(1)),
        ("square closed", (19, 17), Square(), Closed(), VonNeumann(1)),
        ("hex periodic", (20, 20), Hexagonal(), Periodic(), Hex(1)),
        ("3D periodic", (12, 12, 12), Square(), Periodic(), Moore(1)),
    )
    algs = (SequentialCPM(), CheckerboardCPM())
    for (what, dims, geometry, boundary, hood) in cases, alg in algs
        @testset "$what, $(nameof(typeof(alg)))" begin
            sys = NFRead(; name = :nf, dims, geometry, boundary, hood)
            σ, n = nf_state(dims)
            prob = PottsProblem(sys, nf_op(σ, n), (0, 8); seed = 3)
            lat = prob.lattice
            rel = CorePotts.relation(hood, lat)
            integ = init(prob, alg)
            # at init the table is built from σ
            @test nf_table_ok(integ.state, lat, rel)
            prev = copy(Array(integ.state.ownership))
            moved = false
            for _ in 1:8
                step!(integ)
                u = integ.state
                @test nf_table_ok(u, lat, rel)
                # nothing moves σ after the after-MCS updates: they read the final σ
                @test nf_reads_ok(u.ownership, u.cell, lat, rel)
                # the before-MCS updates read the previous MCS's final σ
                @test nf_reads_ok(prev, u.cell, lat, rel; prefix = :b)
                moved |= Array(u.ownership) != prev
                prev = copy(Array(u.ownership))
            end
            @test moved
            # on a periodic lattice some contacts cross the seam
            if boundary isa Periodic
                closed = CorePotts.Lattice(dims; boundary = Closed(), geometry)
                @test nf_oracle(prev, lat, rel) !=
                    nf_oracle(prev, closed, CorePotts.relation(hood, closed))
            end
        end
    end
end

@testitem "neighbors after a retirement into the longest interface and a division" setup = [
    NeighborFoldsSetup,
] tags = [:potts, :neighbor_folds] begin
    for (dims, geometry, hood) in (
                ((24, 24), Square(), Moore(1)), ((24, 24), Hexagonal(), Hex(1)),
                ((12, 12, 12), Square(), Moore(1)),
            ), alg in (SequentialCPM(), CheckerboardCPM())
        what = "$(length(dims))D $(nameof(typeof(geometry))), $(nameof(typeof(alg)))"
        @testset "$what" begin
            plane = length(dims) == 3 ? (1.0, 0.0, 0.0) : (1.0, 0.0)
            sys = NFLife(; name = :nl, dims, geometry, plane)
            σ, n = nf_state(dims)
            prob = PottsProblem(sys, nf_life_op(σ, n), (0, 6); seed = 1, capacity = 2n)
            lat = prob.lattice
            rel = CorePotts.relation(hood, lat)
            integ = init(prob, alg)
            prev = copy(Array(integ.state.ownership))
            for k in 1:6
                step!(integ)
                u = integ.state
                σk = Array(u.ownership)
                @test nf_table_ok(u, lat, rel)
                @test nf_reads_ok(prev, u.cell, lat, rel; prefix = :b)
                if k == 3                                   # the MCS numbered 2
                    pairs, _ = nf_oracle(prev, lat, rel)
                    kinds = Array(u.cell.kind)
                    for b in 1:n
                        iseven(b) || continue               # the B cells
                        nb = nf_neighbors(pairs, b)
                        sites = findall(==(b), vec(prev))
                        # every site joined the neighbor of longest interface (the
                        # lowest number among ties), or the medium without neighbors
                        d = isempty(nb) ? 0 : nb[argmax([pairs[(b, c)] for c in nb])]
                        @test all(==(d), σk[sites])
                    end
                    @test count(c -> iseven(c) && any(==(c), σk), 1:n) == 0
                end
                # the A cells divided (into the slots the B cells freed)
                k == 5 && @test length(unique(σk)) > length(unique(prev))
                prev = copy(σk)
            end
        end
    end
end

@testitem "@remove sites => argmax over neighbors, written in the rule" setup = [
    NeighborFoldsSetup,
] tags = [:potts, :neighbor_folds] begin
    σ, n = nf_state((24, 24))
    for alg in (SequentialCPM(), CheckerboardCPM())
        prob = PottsProblem(
            NFRetireInline(; name = :ri), nf_life_op(σ, n), (0, 3); seed = 1, capacity = n
        )
        lat = prob.lattice
        rel = CorePotts.relation(Moore(1), lat)
        pairs, _ = nf_oracle(σ, lat, rel)
        σ3 = Array(solve(prob, alg).u[end].ownership)
        for b in 2:2:n
            nb = nf_neighbors(pairs, b)
            d = isempty(nb) ? 0 : nb[argmax([pairs[(b, c)] for c in nb])]
            @test all(==(d), σ3[σ .== b])
        end
        @test all(c -> isodd(c) || !any(==(c), σ3), 1:n)
    end
end

@testitem "neighbors after a @convert_sites pass, in a retirement after it" setup = [
    NeighborFoldsSetup,
] tags = [:potts, :neighbor_folds] begin
    σ = zeros(Int32, 24, 24)
    σ[4:9, 4:9] .= 1
    σ[10:15, 4:9] .= 2
    sub = zeros(24, 24)
    sub[5:6, 5:6] .= 1.0
    for alg in (SequentialCPM(), CheckerboardCPM())
        prob = PottsProblem(
            NFConvert(; name = :nc),
            [
                ownership => σ, kind => [:cytoplasm, :cytoplasm], :sub => sub,
                :lab => [1.0, 2.0],
            ], (0, 5); seed = 1, capacity = 4
        )
        lat = prob.lattice
        rel = CorePotts.relation(Moore(1), lat)
        integ = init(prob, alg)
        prev = copy(Array(integ.state.ownership))
        for k in 1:5
            step!(integ)
            u = integ.state
            @test nf_table_ok(u, lat, rel)
            @test nf_reads_ok(prev, u.cell, lat, rel; prefix = :b)
            prev = copy(Array(u.ownership))
        end
        # the lamellipodium was allocated and kept: the retirement saw its neighbor
        @test count(==(3), prev) == 4
        @test Array(integ.state.cell.kind)[3] == 2
    end
end

@testitem "neighbors(r; medium = true) against a brute force from σ" setup = [
    NeighborFoldsSetup,
] tags = [:potts, :neighbor_folds] begin
    σ, n = nf_state((20, 20))
    for alg in (SequentialCPM(), CheckerboardCPM())
        prob = PottsProblem(NFMedium(; name = :md), nf_op(σ, n), (0, 6); seed = 4)
        sol = solve(prob, alg)
        @test PottsDynamics.SciMLBase.successful_retcode(sol)
        lat = prob.lattice
        rel = CorePotts.relation(Moore(1), lat)
        bests = Int[]
        for u in sol.u[2:end]
            pairs, med = nf_oracle(Array(u.ownership), lat, rel)
            cell = u.cell
            lab = Array(cell.lab)
            for c in 1:n
                nb = nf_neighbors(pairs, c)
                m = get(med, c, 0.0)
                touch = m > 0
                @test cell.c_count[c] == length(nb)
                @test cell.m_count[c] == length(nb) + touch
                @test cell.m_kind0[c] == touch
                # the perimeter on the unweighted relation
                @test cell.m_perim[c] ≈ m + sum((pairs[(c, b)] for b in nb); init = 0.0)
                @test cell.m_lab[c] ≈ touch + sum((lab[b] + 1 for b in nb); init = 0.0)
                # the medium comes first, so it wins a tie
                ws = [pairs[(c, b)] for b in nb]
                cbest = isempty(nb) ? 0 : nb[argmax(ws)]
                @test cell.c_best[c] == cbest
                mbest = touch && (isempty(ws) || m >= maximum(ws)) ? 0 : cbest
                @test cell.m_best[c] == mbest
                push!(bests, mbest)
            end
        end
        # both answers occur: the medium and a cell
        @test any(==(0), bests) && any(>(0), bests)
    end
end

@testitem "lifecycle conditions and division planes read the post-sweep table" setup = [
    NeighborFoldsSetup,
] tags = [:potts, :neighbor_folds] begin
    σ, n = nf_state((20, 20))
    cut = 8.0
    for alg in (SequentialCPM(), CheckerboardCPM())
        # a transition condition: no other entry reads the table
        prob = PottsProblem(NFMoveCond(; name = :mc), nf_op(σ, n), (0, 4); seed = 3)
        sol = solve(prob, alg)
        @test sol.t == 0:4
        lat = prob.lattice
        rel = CorePotts.relation(Moore(1), lat)
        u3, u4 = sol.u[4], sol.u[5]
        # the transition does not move σ: σ after MCS 3 is σ after its sweep
        m4 = last(nf_oracle(Array(u4.ownership), lat, rel))
        m3 = last(nf_oracle(Array(u3.ownership), lat, rel))
        k3, k4 = Array(u3.cell.kind), Array(u4.cell.kind)
        as = [c for c in 1:n if k3[c] == 1]
        @test [k4[c] == 2 for c in as] == [get(m4, c, 0.0) > cut for c in as]
        # the table from before the sweep gives other answers, so the test can tell
        @test any(c -> (get(m3, c, 0.0) > cut) != (get(m4, c, 0.0) > cut), as)

        # a division plane: a zero normal skips the division
        prob = PottsProblem(
            NFMovePlane(; name = :mp), nf_op(σ, n), (0, 4); seed = 3, capacity = 2n
        )
        sol = @test_logs match_mode = :any solve(prob, alg)
        @test PottsDynamics.SciMLBase.successful_retcode(sol)
        u3, u4 = sol.u[4], sol.u[5]
        pid = Int.(Array(u4.cell.pid))
        # σ after the sweep of MCS 3: each daughter's sites back to its parent
        σs = map(c -> c == 0 ? Int32(0) : Int32(pid[c]), Array(u4.ownership))
        m = last(nf_oracle(σs, lat, rel))
        m3 = last(nf_oracle(Array(u3.ownership), lat, rel))
        k3 = Array(u3.cell.kind)
        as = [c for c in 1:n if k3[c] == 1]
        divided(p) = any(d -> d != p && pid[d] == p, eachindex(pid))
        @test [divided(p) for p in as] == [get(m, p, 0.0) > cut for p in as]
        @test any(p -> (get(m3, p, 0.0) > cut) != (get(m, p, 0.0) > cut), as)
    end
end

@testitem "neighbor reads in cell equations (explicit, Adaptive) and link rules" setup = [
    NeighborFoldsSetup,
] tags = [:potts, :neighbor_folds] begin
    using OrdinaryDiffEqTsit5: Tsit5
    # irregular still cells: the state after a few MCS of `NFRead`
    σ0, n = nf_state((20, 20))
    pre = solve(
        PottsProblem(NFRead(; name = :nf), nf_op(σ0, n), (0, 6); seed = 2),
        SequentialCPM(); save_everystep = false
    )
    σ = Array(pre.u[end].ownership)
    @test Set(σ) == Set(0:n)
    lat = PottsProblem(NFEqLink(; name = :el), nf_life_op(σ, n), (0, 1)).lattice
    for solver in (nothing, Adaptive(Tsit5()))
        kw = solver === nothing ? (;) : (; ode_solver = solver)
        prob = PottsProblem(
            NFEqLink(; name = :el), nf_life_op(σ, n), (0, 40); seed = 1, kw...
        )
        sol = solve(prob, SequentialCPM(); save_everystep = false)
        @test PottsDynamics.SciMLBase.successful_retcode(sol)
        u = sol.u[end]
        pairs, med = nf_oracle(Array(u.ownership), lat, CorePotts.relation(Moore(1), lat))
        shared(c) = sum((pairs[(c, b)] for b in nf_neighbors(pairs, c)); init = 0.0)
        want = [get(med, c, 0.0) + shared(c) for c in 1:n]
        @test Array(u.cell.y)[1:n] ≈ want rtol = 1.0e-6
    end
    # the link rule binds the touching pairs that share more than `k`
    pairs, _ = nf_oracle(σ, lat, CorePotts.relation(Moore(1), lat))
    k = sort!(collect(values(pairs)))[length(pairs) ÷ 2]
    op = [nf_life_op(σ, n); :k => k]
    prob = PottsProblem(NFEqLink(; name = :el), op, (0, 2); seed = 1)
    u = solve(prob, SequentialCPM(); save_everystep = false).u[end]
    @test Array(u.ownership) == σ
    store = CorePotts.link_store(u.cell, :bond)
    got = [(a, b) for a in 1:n for b in (a + 1):n if CorePotts.linked(store, a, b)]
    want = [(a, b) for a in 1:n for b in (a + 1):n if get(pairs, (a, b), 0.0) > k]
    @test !isempty(want) && length(want) < count(((a, b),) -> a < b, keys(pairs))
    @test got == want
end

@testitem "a Notch–Delta update matches a host oracle each MCS" setup = [
    NeighborFoldsSetup,
] tags = [:potts, :neighbor_folds] begin
    σ, n = nf_state((24, 24); w = 3, gap = 0)
    D0 = [0.1 + 0.8 * ((7c) % 11) / 11 for c in 1:n]
    N0 = [0.05 * (c % 5) for c in 1:n]
    for alg in (SequentialCPM(), CheckerboardCPM())
        prob = PottsProblem(
            NFNotch(; name = :nd),
            [ownership => σ, kind => fill(:A, n), :delta => D0, :notch => N0],
            (0, 10); seed = 2
        )
        lat = prob.lattice
        rel = CorePotts.relation(Moore(1), lat)
        dt, a, b = 0.2, 0.01, 100.0
        integ = init(prob, alg)
        Dp, Np = copy(Array(integ.state.cell.delta)), copy(Array(integ.state.cell.notch))
        worst = 0.0
        for _ in 1:10
            step!(integ)
            u = integ.state
            pairs, med = nf_oracle(Array(u.ownership), lat, rel)
            Dn = Dp .+ dt .* (1 ./ (1 .+ b .* Np .^ 2) .- Dp)
            for c in 1:n
                nb = nf_neighbors(pairs, c)
                surf = sum((pairs[(c, d)] for d in nb); init = 0.0) + get(med, c, 0.0)
                S = sum((Dn[d] * pairs[(c, d)] for d in nb); init = 0.0) / surf
                N = Np[c] + dt * (S^2 / (a + S^2) - Np[c])
                worst = max(
                    worst, abs(u.cell.signal[c] - S), abs(u.cell.notch[c] - N),
                    abs(u.cell.delta[c] - Dn[c])
                )
            end
            Dp, Np = copy(Array(u.cell.delta)), copy(Array(u.cell.notch))
        end
        @test worst < 1.0e-12
        # the pattern is not trivial: the signal differs between cells
        @test length(unique(round.(Array(integ.state.cell.signal); digits = 6))) > 2
    end
end

@testitem "neighbor reads: refused in copy scopes, overflow fails the run" setup = [
    NeighborFoldsSetup,
] tags = [:potts, :neighbor_folds] begin
    function build(sections...; temp = :(4.0), contact = nothing)
        m = Module()
        Core.eval(m, :(using PottsDynamics))
        rel = contact === nothing ? nothing : :(@neighborhoods contact = $contact)
        Core.eval(
            m, quote
                @potts_model NFRef begin
                    @kinds medium A B
                    @variables begin
                        x(cell) = 0.0
                        y(cell) = 0.0
                    end
                    @lattice Lattice((12, 12))
                    @energy cells => (volume - 9)^2
                    $rel
                    $(sections...)
                    @sweep Metropolis(; temperature = $temp)
                end
            end
        )
        return mtkcompile(Core.eval(m, :(NFRef(; name = :r))))
    end
    fold = :(sum(common_surface_area(id, n) for n in neighbors(id)))
    nbf = :(count(true for n in neighbors(id)))
    for (sec, what) in (
            (:(@energy cells => 1.0 * $nbf), "cell term"),
            (:(@drive copy => $nbf), "drive"),
            (:(@on_copy x[new] ~ count(true for n in neighbors(new))), "on-copy"),
        )
        msg = nf_msg(() -> build(sec))
        @test occursin("neighbors", msg) && occursin(what, msg)
    end
    @test occursin("temperature", nf_msg(() -> build(; temp = nbf)))
    # a `common_surface_area(a, b)` call in a copy-time scope: the typed refusal of the
    # `interfaces` built-in of the same name (#231, D-392); inside a neighbors fold the
    # fold's refusal comes first
    for (sec, what, pat) in (
            (:(@energy cells => 1.0 * $fold), "cell term", "`neighbors(…)`"),
            (
                :(@energy contacts => common_surface_area(owner, neighbor_owner)),
                "contact term", "bound only in interfaces terms",
            ),
            (:(@drive copy => $fold), "drive", "`neighbors(…)`"),
            (
                :(@constraint common_surface_area(new, 0) < 100), "constraint",
                "bound only in interfaces terms",
            ),
        )
        msg = nf_msg(() -> build(sec))
        @test occursin(pat, msg) && occursin(what, msg)
    end
    @test occursin("temperature", nf_msg(() -> build(; temp = fold)))
    # (the temperature's refusal comes when the problem is built, as in #231's tests)
    csa_temp = build(; temp = :(4.0 + common_surface_area(id, 0)))
    σt = zeros(Int32, 12, 12)
    σt[4:6, 4:6] .= 1
    @test occursin(
        "bound only in interfaces terms",
        nf_msg(() -> PottsProblem(csa_temp, [ownership => σt, kind => [:A]], (0, 1)))
    )
    nb = :(count(true for n in neighbors(id)))
    @test occursin(
        "constraint",
        nf_msg(() -> build(:(@constraint count(true for n in neighbors(new)) < 100)))
    )
    # the contact relation excludes the origin and is symmetric
    after = :(@after_mcs x ~ $fold)
    @test occursin(
        "includes the origin",
        nf_msg(() -> build(after; contact = :(Moore(1; include_self = true))))
    )
    @test occursin(
        "not symmetric", nf_msg(() -> build(after; contact = :(Stencil([(1, 0)]))))
    )
    # a lifecycle round reads the table from before it: refused in division state rules
    # and @create values; a division plane may read it
    @test occursin(
        "division state rule",
        nf_msg(
            () -> build(:(@divide cells(A) when = mcs == 1, normal = (1.0, 0.0), x => $nb))
        )
    )
    @test occursin(
        "@create value",
        nf_msg(
            () -> build(
                :(@create A when = mcs == 1, at = Sphere((6.0, 6.0), 2.0), x => $nb)
            )
        )
    )
    plane_div = :(@divide cells(A) when = mcs == 1, normal = (1.0 * $nb, 1.0))
    trans = :(@transition cells(A) => B when = mcs == 1, x => $nb)
    @test build(plane_div) isa PottsDynamics.CompiledPottsSystem
    @test build(trans) isa PottsDynamics.CompiledPottsSystem
    # with a `@remove … sites => ref` rule, a heir that divides or changes kind in the MCS
    # replays its event in a second round, whose table still lists the removed cell:
    # refused in division planes and @transition values
    heir = :(argmax(common_surface_area(id, n) for n in neighbors(id)))
    ret = :(@remove cells(B) when = mcs == 1, sites => $heir)
    for (sec, what) in ((plane_div, "division plane"), (trans, "@transition value"))
        msg = nf_msg(() -> build(ret, sec))
        @test occursin(what, msg) && occursin("replay round", msg) &&
            occursin("@remove cells(B) … sites => …", msg)
    end
    # a retirement to the medium has no replay round
    @test build(:(@remove cells(B) when = mcs == 1), plane_div, trans) isa
        PottsDynamics.CompiledPottsSystem
    # a bare `common_surface_area` names the `interfaces` built-in only
    for sec in (
            :(@observed z(cell) ~ common_surface_area),
            :(@after_mcs x ~ 2 * common_surface_area),
        )
        @test occursin("common_surface_area(a, b)", nf_msg(() -> build(sec)))
    end
    # a cell variable may not take the name of a table column (the state stores both)
    @test occursin(
        "contact-table column",
        nf_msg(() -> build(:(@variables contact_medium(cell) = 0.0), after))
    )
    # an update and an @observed quantity with the same expression (one hash-consed
    # term): the update stores the table
    obs_twin = build(
        :(@after_mcs x ~ common_surface_area(id, 0)),
        :(@observed e(cell) ~ common_surface_area(id, 0))
    )
    σ0 = zeros(Int32, 12, 12)
    σ0[4:6, 4:6] .= 1
    p0 = PottsProblem(obs_twin, [ownership => σ0, kind => [:A]], (0, 2); seed = 1)
    @test haskey(p0.u0.cell, :contact_medium)
    s0 = solve(p0, SequentialCPM())
    @test PottsDynamics.SciMLBase.successful_retcode(s0)
    @test s0.u[end].cell.x[1] == s0[obs_twin.e][end][1] > 0
    # the `#ct_` scratch follows `ContactPhase`: kept for Float16 (integer units) and for a
    # weighted relation in a float table, dropped otherwise
    lat0 = p0.lattice
    for (T, rel, scratch) in (
            (Float16, Moore(1), true), (Float32, Moore(1), false),
            (Float64, CorePotts.Weighted(Moore(1), o -> 1 / sqrt(sum(abs2, o))), true),
        )
        cols = PottsDynamics._contact_columns(
            CorePotts.empty_contacts(4, 2; T), T, CorePotts.relation(rel, lat0)
        )
        @test haskey(cols, Symbol("#ct_acc")) == scratch
        @test haskey(cols, :contact_nbr)
    end
    # between sweeps it builds: updates, observed, lifecycle conditions
    @test build(:(@after_mcs x ~ $fold)) isa PottsDynamics.CompiledPottsSystem
    @test build(:(@observed z(cell) ~ $fold)) isa PottsDynamics.CompiledPottsSystem
    @test build(:(@remove cells(A) when = $fold > 100)) isa
        PottsDynamics.CompiledPottsSystem
    # a body that never names the neighbor but reads the cell's own value: a warning
    @test_logs (:warn, r"never names the neighbor") match_mode = :any build(
        :(@after_mcs x ~ sum(y for n in neighbors(id)))
    )
    # over no neighbors (a lone cell): `mean` 0, `minimum` typemax, `maximum` typemin
    empty = build(
        :(@after_mcs x ~ mean(common_surface_area(id, n) for n in neighbors(id))),
        :(@after_mcs y ~ minimum(common_surface_area(id, n) for n in neighbors(id))),
        :(@observed z(cell) ~ maximum(common_surface_area(id, n) for n in neighbors(id)))
    )
    σ1 = zeros(Int32, 12, 12)
    σ1[4:6, 4:6] .= 1
    s1 = solve(PottsProblem(empty, [ownership => σ1, kind => [:A]], (0, 2); seed = 1))
    @test PottsDynamics.SciMLBase.successful_retcode(s1)
    @test s1.u[end].cell.x[1] === 0.0
    @test s1.u[end].cell.y[1] === typemax(Float64)
    @test s1[empty.z][end][1] === typemin(Float64)
    # `max_neighbors` is a positive integer
    for k in (-1, 0)
        @test occursin(
            "max_neighbors",
            nf_msg(
                () -> build(
                    :(@after_mcs x ~ count(true for n in neighbors(id; max_neighbors = $k)))
                )
            )
        )
    end

    # a cell that touches more cells than its row holds fails the run (status word)
    σ = zeros(Int32, 12, 12)
    σ[4:6, 4:6] .= 1
    σ[3, 4:6] .= 2
    σ[7, 4:6] .= 3
    σ[4:6, 3] .= 4
    σ[4:6, 7] .= 5
    sys = build(:(@after_mcs x ~ count(true for n in neighbors(id; max_neighbors = 2))))
    for alg in (SequentialCPM(), CheckerboardCPM())
        prob = PottsProblem(sys, [ownership => σ, kind => fill(:A, 5)], (0, 2); seed = 1)
        sol = @test_logs (:warn, r"max_neighbors") match_mode = :any solve(prob, alg)
        @test sol.retcode == PottsDynamics.SciMLBase.ReturnCode.Failure
        @test any(>(0), sol.u[end].cell.contact_overflow)
    end
    # an @observed read that overflows its row throws and leaves the saved state's status
    # word as it was (the `argmax` keeps a status word; the model stores no table)
    obs2 = build(
        :(
            @observed z(cell) ~
                argmax(common_surface_area(id, n) for n in neighbors(id; max_neighbors = 2))
        )
    )
    so = solve(PottsProblem(obs2, [ownership => σ, kind => fill(:A, 5)], (0, 2); seed = 1))
    @test PottsDynamics.SciMLBase.successful_retcode(so)
    @test !haskey(so.u[end].cell, :contact_nbr)
    status = getfield(so.u[end].model, CorePotts.MODEL_STATUS)
    before = copy(status)
    @test_throws r"max_neighbors" so[obs2.z]
    @test status == before == zeros(UInt32, 1)
    # four slots hold the four neighbors; the medium element takes no slot
    sys4m = build(
        :(
            @after_mcs x ~
                count(true for n in neighbors(id; medium = true, max_neighbors = 4))
        )
    )
    prob = PottsProblem(sys4m, [ownership => σ, kind => fill(:A, 5)], (0, 2); seed = 1)
    sol = solve(prob, SequentialCPM())
    @test PottsDynamics.SciMLBase.successful_retcode(sol)
    @test sol.u[end].cell.x[1] == 4 + (sol.u[end].cell.contact_medium[1] > 0)
    sys4 = build(:(@after_mcs x ~ count(true for n in neighbors(id; max_neighbors = 4))))
    prob = PottsProblem(sys4, [ownership => σ, kind => fill(:A, 5)], (0, 2); seed = 1)
    sol = solve(prob, SequentialCPM())
    @test PottsDynamics.SciMLBase.successful_retcode(sol)
    @test size(sol.u[end].cell.contact_nbr, 1) == 4
end

@testitem "no neighbor reads: code unchanged; @observed stores no table" setup = [
    NeighborFoldsSetup,
] tags = [:potts, :neighbor_folds] begin
    obs_expr = :(
        @observed nb(cell) ~ sum(common_surface_area(id, n) * lab[n] for n in neighbors(id))
    )
    function model(obs::Bool)
        m = Module()
        Core.eval(m, :(using PottsDynamics))
        Core.eval(
            m, quote
                @potts_model NFObs begin
                    @kinds medium A B
                    @variables lab(cell) = 0.0
                    @lattice Lattice((20, 20))
                    @energy begin
                        cells(A, B) => (volume - 9)^2
                        contacts => 4.0 * (kind != neighbor_kind)
                    end
                    $(obs ? obs_expr : nothing)
                    @sweep Metropolis(; temperature = 6.0)
                end
            end
        )
        return Core.eval(m, :(NFObs(; name = :o)))
    end
    a, b = model(false), model(true)
    ga, gb = PottsDynamics.generated_code(a), PottsDynamics.generated_code(b)
    for k in keys(ga)
        @test isequal(ga[k], gb[k])
    end
    σ, n = nf_state((20, 20))
    prob = PottsProblem(b, nf_op(σ, n), (0, 4); seed = 1)
    sol = solve(prob, CheckerboardCPM())
    @test !haskey(sol.u[end].cell, :contact_nbr)
    @test !haskey(sol.u[end].model, CorePotts.MODEL_STATUS)
    # the observed value is the brute force of each saved state
    lat = prob.lattice
    rel = CorePotts.relation(Moore(1), lat)
    for (u, v) in zip(sol.u, sol[b.nb])
        pairs, _ = nf_oracle(Array(u.ownership), lat, rel)
        want = [
            sum((pairs[(c, d)] * d for d in nf_neighbors(pairs, c)); init = 0.0)
                for c in 1:n
        ]
        @test v[1:n] ≈ want
    end
end

@testitem "neighbor folds: warm step! allocates nothing" setup = [
    NeighborFoldsSetup,
] tags = [:potts, :neighbor_folds] begin
    include(joinpath(@__DIR__, "shared", "call_allocs.jl"))
    @testset "$label" for (label, bytes) in nf_warm_bytes(call_allocated)
        @test bytes == [0, 0, 0]
    end
end

# The same at four threads: the lifecycle's CPU launches allocate nothing at several
# threads either (#240; D-404). A `:multithreaded` item runs only in the Multithreaded
# group, so the item above keeps the one-thread check in the PottsDynamics group.
@testitem "neighbor folds: warm step! allocates nothing at four threads" setup = [
    NeighborFoldsSetup,
] tags = [:multithreaded] begin
    Threads.nthreads() >= 4 ||
        error("This testitem requires at least 4 Julia threads \
            (got $(Threads.nthreads())); run GROUP=Multithreaded with `julia -t 4`")
    include(joinpath(@__DIR__, "shared", "call_allocs.jl"))
    @testset "$label" for (label, bytes) in nf_warm_bytes(call_allocated)
        @test bytes == [0, 0, 0]
    end
end

@testitem "neighbor folds: CheckerboardCPM on four threads" setup = [
    NeighborFoldsSetup,
] tags = [:multithreaded] begin
    Threads.nthreads() >= 4 ||
        error("This testitem requires at least 4 Julia threads \
            (got $(Threads.nthreads())); run GROUP=Multithreaded with `julia -t 4`")
    for (dims, geometry, hood) in (
            ((40, 40), Square(), Moore(1)), ((40, 40), Hexagonal(), Hex(1)),
            ((16, 16, 16), Square(), Moore(1)),
        )
        sys = NFRead(; name = :nf, dims, geometry, hood)
        σ, n = nf_state(dims)
        prob = PottsProblem(sys, nf_op(σ, n), (0, 6); seed = 4)
        lat = prob.lattice
        rel = CorePotts.relation(hood, lat)
        integ = init(prob, CheckerboardCPM())
        prev = copy(Array(integ.state.ownership))
        for _ in 1:6
            step!(integ)
            u = integ.state
            @test nf_table_ok(u, lat, rel)
            @test nf_reads_ok(u.ownership, u.cell, lat, rel)
            @test nf_reads_ok(prev, u.cell, lat, rel; prefix = :b)
            prev = copy(Array(u.ownership))
        end
        plane = length(dims) == 3 ? (1.0, 0.0, 0.0) : (1.0, 0.0)
        sys = NFLife(; name = :nl, dims, geometry, plane)
        prob = PottsProblem(sys, nf_life_op(σ, n), (0, 6); seed = 1, capacity = 2n)
        integ = init(prob, CheckerboardCPM())
        for _ in 1:6
            step!(integ)
            @test nf_table_ok(integ.state, lat, rel)
        end
    end
end

@testitem "neighbor folds on the device (Float32)" setup = [NeighborFoldsSetup] tags = [
    :potts, :gpu, :device,
] begin
    backend = PottsDevices.device_backend()
    for (dims, geometry, hood) in (
            ((24, 24), Square(), Moore(1)), ((24, 24), Hexagonal(), Hex(1)),
            ((12, 12, 12), Square(), Moore(1)),
        )
        σ, n = nf_state(dims)
        prob = PottsProblem(
            NFRead(; name = :nf, dims, geometry, hood), nf_op(σ, n), (0, 6);
            seed = 1, T = Float32
        )
        lat = prob.lattice
        rel = CorePotts.relation(hood, lat)
        sol = solve(prob, CheckerboardCPM(); backend)
        @test PottsDynamics.SciMLBase.successful_retcode(sol)
        u = sol.u[end]
        @test Array(u.ownership) != σ
        @test eltype(u.cell.contact_measure) === Float32
        @test nf_table_ok(u, lat, rel)
        @test nf_reads_ok(u.ownership, u.cell, lat, rel)
        # the lifecycle reads the table on the device: a retirement into the neighbor of
        # longest interface, a division of the cells with a neighbor
        plane = length(dims) == 3 ? (1.0, 0.0, 0.0) : (1.0, 0.0)
        life = PottsProblem(
            NFLife(; name = :nl, dims, geometry, plane), nf_life_op(σ, n), (0, 6);
            seed = 1, T = Float32, capacity = 2n
        )
        sv = solve(life, CheckerboardCPM(); backend, saveat = 1)
        sw = solve(life, CheckerboardCPM(); saveat = 1)
        # An MCS runs before, sweep, after, lifecycle, end, with `mcs` the completed MCS
        # count, and the save at t = k follows the MCS with `mcs = k - 1`: the retirement
        # (`mcs == 2`) is in the save at t = 3 and the division (`mcs == 4`) in the save at
        # t = 5, after that MCS's sweep. Until then every target is an integer equal to
        # the volume, every copy raises H (T = 1e-9) and no sweep moves a site in any
        # order, so the save at t = 5 is exact on every backend. From the next sweep on,
        # sister daughters with half-integer `vt` can exchange a site at ΔH = 0, and a
        # lockless device phase (D-370) need not repeat the CPU's one-thread order (D-359;
        # device runs are not reproducible, user ruling 2026-11-04): no equality after it.
        at(s, t) = s.u[findfirst(==(t), s.t)]
        w3, w4, w5 = at(sw, 3), at(sw, 4), at(sw, 5)
        # the sweeps hold the cells still before the division: no ΔH = 0 move yet
        @test w4.ownership == w3.ownership
        live = findall(>(0), w4.cell.volume)
        @test w4.cell.vt[live] == w4.cell.volume[live]
        @test length(live) == n ÷ 2                      # the B cells have retired
        @test count(>(0), w5.cell.volume) > n ÷ 2        # the A cells have divided
        v5 = at(sv, 5)
        for name in (:heir, :vt, :volume)
            @test Array(getfield(v5.cell, name)) == getfield(w5.cell, name)
        end
        @test Array(v5.ownership) == w5.ownership
        # at the end, only the device run's own consistency with its σ
        v = sv.u[end]
        @test nf_table_ok(v, lat, rel)
        σv = Array(v.ownership)
        @test Array(v.cell.volume) == [count(==(c), σv) for c in eachindex(v.cell.volume)]
    end
    # the medium as an element
    σ, n = nf_state((20, 20))
    prob = PottsProblem(NFMedium(; name = :md), nf_op(σ, n), (0, 4); seed = 4, T = Float32)
    u = solve(prob, CheckerboardCPM(); backend).u[end]
    lat = prob.lattice
    pairs, med = nf_oracle(Array(u.ownership), lat, CorePotts.relation(Moore(1), lat))
    count_, perim, best = Array(u.cell.m_count), Array(u.cell.m_perim), Array(u.cell.m_best)
    for c in 1:n
        nb = nf_neighbors(pairs, c)
        m = get(med, c, 0.0)
        ws = [pairs[(c, b)] for b in nb]
        @test count_[c] == length(nb) + (m > 0)
        @test perim[c] ≈ m + sum(ws; init = 0.0)
        cbest = isempty(nb) ? 0 : nb[argmax(ws)]
        @test best[c] == (m > 0 && (isempty(ws) || m >= maximum(ws)) ? 0 : cbest)
    end
end
