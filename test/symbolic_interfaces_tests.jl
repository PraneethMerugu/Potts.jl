# `interfaces(k, k)` energies (W5.3d, D-386, #173 PR 2): the DSL domain on the per-pair
# contact store. ΔH equals the change of the total energy, which is recomputed from σ;
# `common_surface_area * J` equals the cell-cell part of `contacts => J`; the refusals.

@testsetup module InterfacesSetup
using Potts, Test
using Potts: CorePotts

# a tiling of 6 × 3 rectangles in rows offset by half a cell, so every cell is elongated
# and touches up to 6 cells
function tiling(dims = (36, 30); w = 6, h = 3)
    σ = zeros(Int32, dims)
    c = 0
    for j in 0:(div(dims[2] - 6, h) - 1)
        off = isodd(j) ? div(w, 2) : 0
        for i in 0:(div(dims[1] - 6 - off, w) - 1)
            c += 1
            x0, y0 = 4 + off + w * i, 4 + h * j
            σ[x0:(x0 + w - 1), y0:(y0 + h - 1)] .= c
        end
    end
    return σ
end
tiling_op(σ = tiling(); kinds = nothing) = [
    ownership => σ,
    kind => something(kinds, fill(1, Int(maximum(σ)))),
]

# the error `f` throws, or `nothing`
function refusal(f)
    try
        f()
    catch e
        return e
    end
    return nothing
end
refusal_text(f) = (e = refusal(f); e === nothing ? "" : sprint(showerror, e))

# The Zajac term as Model 12 writes it (reference spelling)
@potts_model ZajacI begin
    @structural_parameters begin
        lattice = (36, 30)
        geometry = Square()
    end
    @kinds medium cell
    @parameters begin
        λ = 2.0
        V₀ = 18.0
        T = 6.0
        J[kind, kind] = [0 8; 8 4]
        α[kind] = [0.0, 1.5]
    end
    @lattice Lattice(lattice; geometry, neighborhood = Moore(1))
    @energy begin
        cells(cell) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
        interfaces(cell, cell) => -common_surface_area *
            (α[kind[a]] * eccentricity[a] * axis_distance(a, interface_centroid)) *
            (α[kind[b]] * eccentricity[b] * axis_distance(b, interface_centroid))
    end
    @sweep Metropolis(; temperature = T)
end

# the same model without the term
@potts_model ZajacNone begin
    @kinds medium cell
    @parameters begin
        λ = 2.0
        V₀ = 18.0
        T = 6.0
        J[kind, kind] = [0 8; 8 4]
    end
    @lattice Lattice((36, 30); neighborhood = Moore(1))
    @energy begin
        cells(cell) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @sweep Metropolis(; temperature = T)
end

# an alignment term (every descriptor after the copy) and a cell variable of both cells
@potts_model AlignI begin
    @kinds medium cell
    @parameters begin
        λ = 2.0
        V₀ = 18.0
        μ = 3.0
        J[kind, kind] = [0 8; 8 4]
    end
    @variables w(cell) = 1.0
    @lattice Lattice((36, 30); neighborhood = Moore(1))
    @energy begin
        cells(cell) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
        interfaces(cell, cell) => -μ * common_surface_area * w[a] * w[b] *
            cos(2 * (orientation[a] - orientation[b])) +
            0.1 * (major_length[a] - minor_length[b]) * polar_moment[a] / 50
    end
    @sweep Metropolis(; temperature = 6.0)
end

# two kinds, a term that is not symmetric in `a` and `b`, filtered in one order
# (`interfaces(A, B)`) and in both (`interfaces(cell, cell)` with a class)
@potts_model AsymI begin
    @kinds medium A B
    @parameters begin
        λ = 2.0
        V₀ = 18.0
        J[kind, kind] = [0 8 8; 8 4 5; 8 5 4]
        β[kind] = [0.0, 1.0, -2.0]
    end
    @lattice Lattice((36, 30); neighborhood = Moore(1))
    @energy begin
        cells(A, B) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
        interfaces(A, B) => common_surface_area *
            (eccentricity[a] + 2 * axis_distance(b, interface_centroid))
        interfaces(B, B) => β[kind[a]] * axis_distance(a, interface_centroid) *
            eccentricity[b]
    end
    @sweep Metropolis(; temperature = 6.0)
end

# AsymI without its interfaces terms
@potts_model AsymBase begin
    @kinds medium A B
    @parameters begin
        λ = 2.0
        V₀ = 18.0
        J[kind, kind] = [0 8 8; 8 4 5; 8 5 4]
    end
    @lattice Lattice((36, 30); neighborhood = Moore(1))
    @energy begin
        cells(A, B) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @sweep Metropolis(; temperature = 6.0)
end

# `common_surface_area * Jc` against the cell-cell part of `contacts => J`
@potts_model ContactsJ begin
    @kinds medium cell
    @parameters begin
        J[kind, kind] = [0 0; 0 3]
        J0[kind, kind] = [0 7; 7 0]
    end
    @lattice Lattice((36, 30); neighborhood = Moore(1))
    @energy begin
        cells(cell) => 2.0 * (volume - 18)^2
        contacts => J[kind, neighbor_kind] + J0[kind, neighbor_kind]
    end
    @sweep Metropolis(; temperature = 6.0)
end
@potts_model InterfacesJ begin
    @structural_parameters call = false
    @kinds medium cell
    @parameters begin
        Jc = 3.0
        J0[kind, kind] = [0 7; 7 0]
    end
    @lattice Lattice((36, 30); neighborhood = Moore(1))
    @energy begin
        cells(cell) => 2.0 * (volume - 18)^2
        contacts => J0[kind, neighbor_kind]
        interfaces(cell, cell) => Jc * (
            call ? common_surface_area(a, b) :
                common_surface_area
        )
    end
    @sweep Metropolis(; temperature = 6.0)
end

include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "interfaces: ΔH equals the change of the total energy" setup = [
    InterfacesSetup,
    SymbolicSetup,
] tags = [:potts, :symbolic] begin
    using Potts, Test
    using Potts: CorePotts
    @testset "interfaces: ΔH equals the change of the total energy" begin
        for geometry in (Square(), Hexagonal())
            p = PottsProblem(
                ZajacI(; name = :z, geometry), tiling_op(), (0, 10); seed = 3
            )
            # the term is not 0 on the tiling (negative control of a vacuous check)
            p0 = PottsProblem(
                ZajacI(; name = :z, geometry), [tiling_op()..., :α => [0.0, 0.0]], (0, 10)
            )
            @test total_energy(p, p.u0) < total_energy(p0, p.u0) - 1
            @test selfcheck(p; n = 400) < 1.0e-9
        end
        # descriptors after the copy (orientation, lengths, polar moment) and cell
        # variables of both cells
        n = Int(maximum(tiling()))
        p = PottsProblem(
            AlignI(; name = :al), [tiling_op()..., :w => 0.5 .+ (1:n) ./ n], (0, 10);
            seed = 5
        )
        @test selfcheck(p; n = 400) < 1.0e-9
        # kinds filtered in one order and in both, a term not symmetric in a and b
        σ = tiling()
        ks = [isodd(c) ? :A : :B for c in 1:Int(maximum(σ))]
        p = PottsProblem(AsymI(; name = :as), tiling_op(σ; kinds = ks), (0, 10); seed = 7)
        @test selfcheck(p; n = 400) < 1.0e-9
        # the filter by brute force over the pairs: an A-B pair once, with `a` the A cell;
        # a B-B pair as the mean of its two orders (the term is not symmetric)
        pb = PottsProblem(AsymBase(; name = :ab), tiling_op(σ; kinds = ks), (0, 10))
        u = solve(p, SequentialCPM()).u[end]
        H = 0.0
        nab = nbb = 0
        for (a, b, g) in CorePotts.interface_pairs(Float64, u, ctx_of(p))
            n, ℓa, ℓb, εa, εb = g
            ka, kb = u.cell.kind[a], u.cell.kind[b]
            if ka != kb
                nab += 1
                H += ka == 1 ? n * (εa + 2ℓb) : n * (εb + 2ℓa)
            elseif ka == 2
                nbb += 1
                H += (-2 * ℓa * εb - 2 * ℓb * εa) / 2
            end
        end
        @test nab > 10 && nbb > 5
        @test total_energy(p, u) - total_energy(pb, u) ≈ H rtol = 1.0e-12
    end
end

@testitem "interfaces: common_surface_area * J equals the cell-cell contacts" setup = [
    InterfacesSetup,
    SymbolicSetup,
] tags = [:potts, :symbolic] begin
    using Potts, Test
    using Potts: CorePotts
    @testset "interfaces: common_surface_area * J equals the cell-cell contacts" begin
        pc = PottsProblem(ContactsJ(; name = :c), tiling_op(), (0, 10); seed = 1)
        pi = PottsProblem(InterfacesJ(; name = :i), tiling_op(), (0, 10); seed = 1)
        pk = PottsProblem(
            InterfacesJ(; name = :k, call = true), tiling_op(), (0, 10); seed = 1
        )
        worst = 0.0
        # states of the interfaces model: they hold the store, and the contact model
        # reads only its own columns
        for (u, prop) in proposal_states(pi; mcs = (0, 5, 10), n = 300)
            for q in (pi, pk)
                worst = max(
                    worst, abs(energy_change(pc, u, prop) - energy_change(q, u, prop)),
                    abs(total_energy(pc, u) - total_energy(q, u))
                )
            end
        end
        @test worst < 1.0e-9
        # the cell-cell part is not 0 (negative control)
        pz = PottsProblem(
            ContactsJ(; name = :c), [tiling_op()..., :J => [0 0; 0 0]], (0, 10)
        )
        @test total_energy(pc, pc.u0) - total_energy(pz, pz.u0) > 100
    end
end

@testitem "interfaces: α = 0 runs the trajectory of the model without the term" setup = [
    InterfacesSetup,
] tags = [:potts, :symbolic] begin
    using Potts, Test
    using Potts: CorePotts
    @testset "interfaces: α = 0 runs the trajectory of the model without the term" begin
        pz = PottsProblem(
            ZajacI(; name = :z), [tiling_op()..., :α => [0.0, 0.0]], (0, 20); seed = 9
        )
        pn = PottsProblem(ZajacNone(; name = :n), tiling_op(), (0, 20); seed = 9)
        σz = Array(solve(pz, SequentialCPM()).u[end].ownership)
        σn = Array(solve(pn, SequentialCPM()).u[end].ownership)
        @test σz == σn
        # control: with the term the trajectory differs
        pa = PottsProblem(ZajacI(; name = :a), tiling_op(), (0, 20); seed = 9)
        @test Array(solve(pa, SequentialCPM()).u[end].ownership) != σn
    end
end

@testitem "interfaces: the store, its capacity and zero warm allocations" setup = [
    InterfacesSetup,
] tags = [:potts, :symbolic] begin
    using Potts, Test
    using Potts: CorePotts
    @testset "interfaces: the store, its capacity and zero warm allocations" begin
        p = PottsProblem(ZajacI(; name = :z), tiling_op(), (0, 5); seed = 2)
        @test p.u0.cell.pair_cell isa Matrix{Int32} && size(p.u0.cell.pair_cell, 1) == 16
        @test haskey(p.relations, :contact_pairs)
        integ = init(p, SequentialCPM(); save_everystep = false)
        step!(integ)
        step!(integ)
        @test (@allocated step!(integ)) == 0
        # the store after a run is the store of its σ (`init` rebuilds and checks it)
        u = solve(p, SequentialCPM()).u[end]
        h = CorePotts.contact_pair_state(
            Array(u.ownership), p.lattice, Moore(1), size(u.cell.pair_cell, 2);
            degree = 16, anchor = Array(u.cell.anchor)
        ).cell
        for c in axes(h.pair_cell, 2)
            row(cell) = sort(
                [
                    (cell.pair_cell[j, c], cell.pair_count[j, c])
                        for j in axes(cell.pair_cell, 1) if cell.pair_count[j, c] > 0
                ]
            )
            @test row(u.cell) == row(h)
        end
        # a cell with more partners than `max_neighbors` at the start: the message names
        # the DSL keyword
        @potts_model Narrow begin
            @kinds medium cell
            @lattice Lattice((36, 30); neighborhood = Moore(1))
            @energy interfaces(cell, cell; max_neighbors = 2) => common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        msg = refusal_text(() -> PottsProblem(Narrow(; name = :n), tiling_op(), (0, 5)))
        @test occursin("max_neighbors = 2", msg) && occursin("interfaces", msg)
        @test !occursin("degree", msg)
    end
end

@testitem "interfaces: a full row during a run and the symmetric fast path" setup = [
    InterfacesSetup,
] tags = [:potts, :symbolic] begin
    using Potts, Test
    using Potts: CorePotts
    @testset "interfaces: a full row during a run" begin
        # each cell of the tiling touches at most 6 cells, so the start state fits 6
        # slots; at a high temperature a cell soon touches a 7th within one MCS
        @potts_model Six begin
            @kinds medium cell
            @parameters V₀ = 18.0
            @lattice Lattice((36, 30); neighborhood = Moore(1))
            @energy begin
                cells(cell) => 0.1 * (volume - V₀)^2
                interfaces(cell, cell; max_neighbors = 6) => common_surface_area
            end
            @sweep Metropolis(; temperature = 50.0)
        end
        p = PottsProblem(Six(; name = :s), tiling_op(), (0, 200); seed = 3)
        sol = @test_logs (:warn, r"max_neighbors") match_mode = :any solve(
            p, SequentialCPM(); save_everystep = false
        )
        @test sol.retcode == Potts.SciMLBase.ReturnCode.Failure
        # control: with room for every partner the same run succeeds
        @potts_model Roomy begin
            @kinds medium cell
            @parameters V₀ = 18.0
            @lattice Lattice((36, 30); neighborhood = Moore(1))
            @energy begin
                cells(cell) => 0.1 * (volume - V₀)^2
                interfaces(cell, cell; max_neighbors = 36) => common_surface_area
            end
            @sweep Metropolis(; temperature = 50.0)
        end
        p36 = PottsProblem(Roomy(; name = :r), tiling_op(), (0, 200); seed = 3)
        @test solve(p36, SequentialCPM(); save_everystep = false).retcode ==
            Potts.SciMLBase.ReturnCode.Success
    end
    @testset "interfaces: the symmetric term has no mean of two orders" begin
        # `(E(a, b) + E(b, a)) / 2`, the form of a term that is not symmetric
        mean2(x) = x isa Expr && (
            (
                x.head === :call && length(x.args) == 3 && x.args[1] === :/ &&
                    x.args[3] == 2 && x.args[2] isa Expr && x.args[2].head === :call &&
                    x.args[2].args[1] === :+
            ) || any(mean2, x.args)
        )
        @test !mean2(Potts.generated_code(ZajacI(; name = :z)).delta_H)
        # control: the term that is not symmetric has it
        @test mean2(Potts.generated_code(AsymI(; name = :a)).delta_H)
    end
end

@testitem "interfaces: refusals" setup = [InterfacesSetup] tags = [:potts, :symbolic] begin
    using Potts, Test
    using Potts: CorePotts
    @testset "interfaces: refusals" begin
        op = tiling_op()
        build(M; kw...) = PottsProblem(M(; name = :m, kw...), op, (0, 2))
        compile_error(f) = refusal(f) isa Potts.PottsCompileError
        # 3D
        @potts_model I3 begin
            @kinds medium cell
            @lattice Lattice((8, 8, 8))
            @energy interfaces(cell, cell) => common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        e = refusal(
            () -> PottsProblem(
                I3(; name = :m), [ownership => zeros(Int32, 8, 8, 8)], (0, 1)
            )
        )
        @test e isa Potts.PottsCompileError
        @test occursin("2D lattices only", sprint(showerror, e))
        # the medium kind
        @potts_model IMed begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(medium, cell) => common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        @test occursin("medium kind", refusal_text(() -> build(IMed)))
        # a quantity the copy changes
        @potts_model IVol begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => volume[a] * common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        @test occursin("which a copy changes", refusal_text(() -> build(IVol)))
        # a built-in of another domain
        @potts_model IOld begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => eccentricity[old] * common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        msg = refusal_text(() -> build(IOld))
        @test occursin("not available in an interfaces term", msg)
        # `axis_distance` of another point or cell, `interface_centroid` alone
        @potts_model IAx begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => axis_distance(a, b)
            @sweep Metropolis(; temperature = 6.0)
        end
        msg = refusal_text(() -> build(IAx))
        @test occursin("axis_distance(a, interface_centroid)", msg)
        @potts_model IC begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => 2 * interface_centroid
            @sweep Metropolis(; temperature = 6.0)
        end
        @test occursin("mean contact point", refusal_text(() -> build(IC)))
        # the interfaces names outside an interfaces term
        @potts_model IOut begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy cells(cell) => axis_distance(id, id)
            @sweep Metropolis(; temperature = 6.0)
        end
        @test compile_error(() -> build(IOut))
        msg = refusal_text(() -> build(IOut))
        @test occursin("only available in interfaces terms", msg)
        # `common_surface_area` of another pair
        @potts_model ICall begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => common_surface_area(a, a)
            @sweep Metropolis(; temperature = 6.0)
        end
        @test occursin("common_surface_area(a, b)", refusal_text(() -> build(ICall)))
        # `interface_links`: reserved for a per-link reading (D-386)
        @potts_model ILinks begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => sum(1 for l in interface_links)
            @sweep Metropolis(; temperature = 6.0)
        end
        e = refusal(() -> build(ILinks))
        @test e isa Potts.PottsCompileError
        @test occursin("D-386", sprint(showerror, e)) &&
            occursin("interface_links", sprint(showerror, e))
        # names that would collide with the store
        @potts_model IRes begin
            @kinds medium cell
            @variables pair_count(cell) = 0.0
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        msg = refusal_text(() -> build(IRes))
        @test occursin("columns of the per-pair contact store", msg)
        @potts_model IRel begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @relations contact_pairs = Moore(2)
            @energy interfaces(cell, cell) => common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        @test occursin("`contact_pairs` is reserved", refusal_text(() -> build(IRel)))
        # a weighted contact relation
        @potts_model IW begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @relations contact = Weighted(Moore(1), o -> 1 / sqrt(sum(abs2, o)))
            @energy interfaces(cell, cell) => common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        @test occursin("weighted", refusal_text(() -> build(IW)))
        # cell division: the store is not rebuilt
        @potts_model IDiv begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => common_surface_area
            @divide cells(cell) when = volume > 40
            @sweep Metropolis(; temperature = 6.0)
        end
        msg = refusal_text(() -> build(IDiv))
        @test occursin("@divide", msg) && occursin("not rebuilt", msg)
        # a kind change by `@transition` (a lifecycle phase too; #215 lifts this)
        @potts_model ITr begin
            @kinds medium cell other
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => common_surface_area
            @transition cells(cell) => other when = mcs == 2
            @sweep Metropolis(; temperature = 6.0)
        end
        msg = refusal_text(() -> build(ITr))
        @test occursin("@transition", msg) && occursin("not rebuilt", msg)
        # `interface_links` indexed or in arithmetic: the same refusal
        @potts_model ILinksIdx begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => interface_links[1] * common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        @potts_model ILinksMul begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy interfaces(cell, cell) => 2 * interface_links
            @sweep Metropolis(; temperature = 6.0)
        end
        for M in (ILinksIdx, ILinksMul)
            e = refusal(() -> build(M))
            @test e isa Potts.PottsCompileError && occursin("D-386", sprint(showerror, e))
        end
        # the pair's names outside an interfaces term
        @potts_model ICsaOut begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy cells(cell) => common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        @potts_model ICsaEdge begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy contacts => common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        @potts_model ICentOut begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy cells(cell) => 2 * interface_centroid
            @sweep Metropolis(; temperature = 6.0)
        end
        @potts_model ICsaDrive begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy contacts => 1.0
            @drive copy => 0.1 * common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        @potts_model ICsaCons begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy contacts => 1.0
            @constraint common_surface_area > 0
            @sweep Metropolis(; temperature = 6.0)
        end
        @potts_model ICsaCopy begin
            @kinds medium cell
            @variables y(cell) = 0.0
            @lattice Lattice((36, 30))
            @energy contacts => 1.0
            @on_copy y[new] ~ common_surface_area
            @sweep Metropolis(; temperature = 6.0)
        end
        @potts_model ICsaTemp begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy contacts => 1.0
            @sweep Metropolis(; temperature = 6.0 + common_surface_area)
        end
        # the copy-time scopes: energy terms, drives, constraints, @on_copy, the
        # temperature
        for (M, n) in (
                (ICsaOut, "common_surface_area"), (ICsaEdge, "common_surface_area"),
                (ICsaDrive, "common_surface_area"), (ICsaCons, "common_surface_area"),
                (ICsaCopy, "common_surface_area"), (ICsaTemp, "common_surface_area"),
                (ICentOut, "interface_centroid"),
            )
            e = refusal(() -> build(M))
            @test e isa Potts.PottsCompileError
            @test occursin("`$n` is bound only in interfaces terms", sprint(showerror, e))
        end
        # between sweeps the name is the between-sweep `common_surface_area(a, b)` (#172,
        # D-392): the model builds and the value is the interface with the medium
        @potts_model ICsaObs begin
            @kinds medium cell
            @lattice Lattice((36, 30))
            @energy contacts => 1.0
            @observed begin
                n(cell) ~ common_surface_area(id, 0)
                m(cell) ~
                    sum(common_surface_area(id, k) for k in neighbors(id; medium = true))
            end
            @sweep Metropolis(; temperature = 6.0)
        end
        @test refusal(() -> build(ICsaObs)) === nothing
        obs = ICsaObs(; name = :m)
        σo = zeros(Int32, 36, 30)
        σo[10:14, 10:14] .= 1
        po = PottsProblem(obs, [ownership => σo, kind => [1]], (0, 2))
        sol = solve(po, SequentialCPM())
        @test sol[obs.n][end][1] > 0 && sol[obs.n][end] == sol[obs.m][end]
        # `max_neighbors` below 1
        @test refusal(() -> Potts.interfaces(1, 1; max_neighbors = 0)) isa ArgumentError
        # control: the reference model builds
        @test refusal(() -> build(ZajacI)) === nothing
    end
end
