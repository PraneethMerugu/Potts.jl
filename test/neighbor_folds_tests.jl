# Between-sweep neighbor folds (#172, W5.3b): `neighbors(r)` and `common_surface_area(a, b)`
# against a brute-force count from σ on square, hexagonal and 3D lattices, with periodic
# seams; after copies (both algorithms), after a retirement into the neighbor of longest
# interface, a division and a `@convert` pass; a Notch–Delta-style update against a host
# oracle; the refusals; the overflow failure; and models that do not read them compile as
# before.

@testsetup module NeighborFoldsSetup
using Potts, Test
using Potts: CorePotts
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
    @retire cells(B) when = mcs == 2, sites => heir, vt[heir] += volume
    @divide cells(A) when = (mcs == 4) && (count(true for n in neighbors(id)) >= 1),
        along = plane, vt => Split()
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
    @retire cells(B) when = mcs == 2,
        sites => argmax(common_surface_area(id, n) for n in neighbors(id))
    @sweep Metropolis(; temperature = 1.0e-9)
end

# A `@convert` pass allocates a lamellipodium at MCS 2 on its cytoplasm's `sub` sites. A
# retirement in the same MCS, after the pass, removes a lamellipodium without neighbors: it
# reads the table rebuilt after the pass, where the new cell touches its cytoplasm.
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
    @convert protrusion clusters(cytoplasm) begin
        to = sibling(lamellipodium)
        at = sub > 0.5
        p = ifelse(mcs == 2, 1.0, 0.0)
    end
    @retire cells(lamellipodium) when = count(true for n in neighbors(id)) == 0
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

@testitem "@retire sites => argmax over neighbors, written in the rule" setup = [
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

@testitem "neighbors after a @convert pass, in a retirement after it" setup = [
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
    function build(sections...; temp = :(4.0))
        m = Module()
        Core.eval(m, :(using Potts))
        Core.eval(
            m, quote
                @potts_model NFRef begin
                    @kinds medium A
                    @variables begin
                        x(cell) = 0.0
                        y(cell) = 0.0
                    end
                    @lattice Lattice((12, 12))
                    @energy cells => (volume - 9)^2
                    $(sections...)
                    @sweep Metropolis(; temperature = $temp)
                end
            end
        )
        return mtkcompile(Core.eval(m, :(NFRef(; name = :r))))
    end
    fold = :(sum(common_surface_area(id, n) for n in neighbors(id)))
    for (sec, what) in (
            (:(@energy cells => 1.0 * $fold), "cell term"),
            (
                :(@energy contacts => common_surface_area(owner, neighbor_owner)),
                "contact term",
            ),
            (:(@drive copy => $fold), "drive"),
            (:(@on_copy x[new] ~ count(true for n in neighbors(new))), "on-copy"),
        )
        msg = nf_msg(() -> build(sec))
        @test occursin("neighbors", msg) && occursin(what, msg)
    end
    @test occursin("temperature", nf_msg(() -> build(; temp = fold)))
    # between sweeps it builds: updates, observed, lifecycle conditions
    @test build(:(@after_mcs x ~ $fold)) isa Potts.CompiledPottsSystem
    @test build(:(@observed z(cell) ~ $fold)) isa Potts.CompiledPottsSystem
    @test build(:(@retire cells(A) when = $fold > 100)) isa Potts.CompiledPottsSystem
    # a body that never names the neighbor but reads the cell's own value: a warning
    @test_logs (:warn, r"never names the neighbor") match_mode = :any build(
        :(@after_mcs x ~ sum(y for n in neighbors(id)))
    )
    # `max_neighbors` is a positive integer
    @test occursin(
        "max_neighbors",
        nf_msg(
            () -> build(
                :(@after_mcs x ~ count(true for n in neighbors(id; max_neighbors = -1)))
            )
        )
    )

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
        @test sol.retcode == Potts.SciMLBase.ReturnCode.Failure
        @test any(>(0), sol.u[end].cell.contact_overflow)
    end
    # four slots hold the four neighbors
    sys4 = build(:(@after_mcs x ~ count(true for n in neighbors(id; max_neighbors = 4))))
    prob = PottsProblem(sys4, [ownership => σ, kind => fill(:A, 5)], (0, 2); seed = 1)
    sol = solve(prob, SequentialCPM())
    @test Potts.SciMLBase.successful_retcode(sol)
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
        Core.eval(m, :(using Potts))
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
    ga, gb = Potts.generated_code(a), Potts.generated_code(b)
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
    σ, n = nf_state((20, 20))
    for alg in (SequentialCPM(), CheckerboardCPM()), sys in (
                NFRead(; name = :nf), NFLife(; name = :nl, dims = (20, 20)),
            )
        prob = PottsProblem(sys, nf_op(σ, n), (0, 100); seed = 1, capacity = 2n)
        integ = init(prob, alg; save_everystep = false)
        for _ in 1:3
            step!(integ)
        end
        bytes = [@allocated(step!(integ)) for _ in 1:3]
        # (on several threads the lifecycle's CPU launches spawn tasks, which allocate
        # without neighbor reads too; the suite's workers run one thread)
        (Threads.nthreads() == 1 || nameof(sys) !== :nl) && @test all(iszero, bytes)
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
        @test Potts.SciMLBase.successful_retcode(sol)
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
        v = solve(life, CheckerboardCPM(); backend).u[end]
        w = solve(life, CheckerboardCPM()).u[end]
        @test Array(v.ownership) == Array(w.ownership)
        @test nf_table_ok(v, lat, rel)
    end
end
