# Moment-tensor descriptors in the DSL (W5.3a): `minor_length`, `eccentricity`,
# `orientation`, `polar_moment` as cell energies (exact ΔH), drives (values before the
# copy), observables and population folds, and their refusals.

@testsetup module ShapeSetup
using PottsDynamics, Test
using PottsDynamics: CorePotts
using LinearAlgebra: Symmetric, eigvals

# two cells of kind A on a 2D (square or hexagonal) or a 3D lattice
function shape_state(dims)
    if length(dims) == 2
        σ = zeros(Int32, dims)
        σ[3:8, 4:5] .= 1
        σ[10:12, 9:13] .= 2
        σ[12, 14] = 2
        return σ
    end
    σ = zeros(Int32, dims)
    σ[2:5, 2:3, 2:3] .= 1
    σ[6:7, 5:7, 4:6] .= 2
    return σ
end

shape_problem(M, dims; tspan = (0, 20), seed = 1, kw...) = PottsProblem(
    M(; name = :m, lattice = dims, kw...),
    [ownership => shape_state(dims), kind => fill(1, 2)], tspan; seed
)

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

"""Brute force over cell `c`'s sites, in Cartesian coordinates (unwrapped around its first
site): `(; major, minor, eccentricity, orientation, polar)` from the eigenvalues of the
covariance (`orientation` is `nothing` in 3D)."""
function brute_shape(σ, lat::CorePotts.Lattice{N}, c) where {N}
    sites = [CorePotts.coordinates(lat, i) for i in eachindex(σ) if σ[i] == c]
    ref = first(sites)
    X = [
        collect(Float64, CorePotts.embed(lat, ref .+ CorePotts.min_image(lat, x, ref)))
            for x in sites
    ]
    μ = sum(X) / length(X)
    C = sum((x - μ) * (x - μ)' for x in X) / length(X)
    λ = max.(sort(eigvals(Symmetric(C)); rev = true), 0.0)
    major, minor = N == 2 ? (4sqrt(λ[1]), 4sqrt(λ[end])) :
        (2sqrt(5λ[1]), 2sqrt(5λ[end]))
    return (;
        major, minor, eccentricity = λ[1] > 0 ? sqrt(1 - λ[end] / λ[1]) : 0.0,
        orientation = N == 2 ? atan(2C[1, 2], C[1, 1] - C[2, 2]) / 2 : nothing,
        polar = sum(sum(abs2, x - μ) for x in X),
    )
end

# every descriptor in a cell energy; `orientation` (2D only) in its own model
@potts_model ShapeEnergy begin
    @structural_parameters begin
        lattice = (16, 16)
        geometry = Square()
    end
    @kinds medium A
    @parameters begin
        λv = 8.0
        λm = 1.5
        m0 = 3.0
        λe = 4.0
        λp = 0.05
        p0 = 30.0
    end
    @lattice Lattice(lattice; geometry)
    @energy begin
        cells(A) => λv * (volume - 12)^2 + λm * (minor_length - m0)^2 +
            λe * eccentricity^2 + λp * (polar_moment - p0)^2
        contacts => 1.0 * (kind != neighbor_kind)
    end
    @observed begin
        mnr(cell) ~ minor_length
        ecc(cell) ~ eccentricity
        pol(cell) ~ polar_moment
        tot_pol ~ sum(polar_moment for n in cells)
    end
    @sweep Metropolis(; temperature = 4.0)
end

@potts_model ShapeAngle begin
    @structural_parameters begin
        lattice = (16, 16)
        geometry = Square()
    end
    @kinds medium A
    @parameters μ = 3.0
    @lattice Lattice(lattice; geometry)
    @energy begin
        cells(A) => (volume - 12)^2 - μ * eccentricity * cos(2 * orientation - 1)
        contacts => 1.0 * (kind != neighbor_kind)
    end
    @observed ori(cell) ~ orientation
    @sweep Metropolis(; temperature = 4.0)
end

# a drive reading every descriptor of the two cells of the copy, before the copy
@potts_model ShapeDrive begin
    @structural_parameters begin
        lattice = (16, 16)
        geometry = Square()
    end
    @kinds medium A
    @parameters μ = 1.0
    @lattice Lattice(lattice; geometry)
    @energy begin
        cells(A) => (volume - 12)^2
        contacts => 1.0 * (kind != neighbor_kind)
    end
    @drive copy => μ * (
        eccentricity[new] + 2 * orientation[old] + 0.1 * polar_moment[new] -
            minor_length[old] + 0.5 * major_length[owner[source]]
    )
    @sweep Metropolis(; temperature = 4.0)
end

# a model that reads no moments: `sol[PottsDynamics.B.eccentricity]` is refused after the run
@potts_model ShapeNone begin
    @structural_parameters lattice = (16, 16)
    @kinds medium A
    @lattice Lattice(lattice)
    @energy cells(A) => (volume - 12)^2
    @sweep Metropolis(; temperature = 4.0)
end

# refusals: an index that is not a cell, a bare descriptor in a drive, a read through a
# reference
@potts_model ShapeAtSite begin
    @structural_parameters lattice = (16, 16)
    @kinds medium A
    @lattice Lattice(lattice)
    @energy cells(A) => (volume - 12)^2
    @drive copy => orientation[target]
    @sweep Metropolis(; temperature = 4.0)
end

@potts_model ShapeBare begin
    @structural_parameters lattice = (16, 16)
    @kinds medium A
    @lattice Lattice(lattice)
    @energy cells(A) => (volume - 12)^2
    @drive copy => eccentricity
    @sweep Metropolis(; temperature = 4.0)
end

@potts_model ShapeThroughRef begin
    @structural_parameters begin
        lattice = (16, 16)
        through = true
    end
    @kinds medium A
    @variables begin
        partner(cell)::CellRef
        s(cell) = 0.0
    end
    @lattice Lattice(lattice)
    @energy cells(A) => (volume - 12)^2
    if through
        @drive copy => 0.1 * eccentricity[partner[old]]
    else
        @drive copy => 0.1 * s[partner[old]]
    end
    @after_mcs s ~ eccentricity
    @sweep Metropolis(; temperature = 4.0)
end

include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "shape descriptors in cell energies: exact ΔH (square, hex, 3D)" setup = [
    ShapeSetup,
    SymbolicSetup,
] tags = [
    :potts, :symbolic,
] begin
    @testset "shape descriptors in cell energies: exact ΔH (square, hex, 3D)" begin
        for (dims, geometry) in (
                ((16, 16), Square()), ((16, 16), Hexagonal()), ((10, 10, 10), Square()),
            )
            p = shape_problem(ShapeEnergy, dims; geometry)
            # ΔH equals the difference of the brute-force energy, off and after a run
            @test selfcheck(p) < 1.0e-9
            # the observables equal `cell_shape` and a brute-force sum over the sites
            sol = solve(p, SequentialCPM())
            u = sol.u[end]
            σ = Array(u.ownership)
            for c in 1:2
                b = brute_shape(σ, p.lattice, c)
                s = CorePotts.cell_shape(u.cell, p.lattice, c)
                @test sol[:mnr][end][c] ≈ s.minor_length atol = 1.0e-9
                @test sol[:mnr][end][c] ≈ b.minor atol = 1.0e-9
                @test sol[:ecc][end][c] ≈ s.eccentricity atol = 1.0e-9
                @test sol[:ecc][end][c] ≈ b.eccentricity atol = 1.0e-9
                @test sol[:pol][end][c] ≈ b.polar
            end
            # a population fold reads the descriptor of each cell
            @test sol[:tot_pol][end] ≈ sum(c -> brute_shape(σ, p.lattice, c).polar, 1:2)
            # a query after the run, not declared in the model
            @test sol[PottsDynamics.B.eccentricity][end] ≈ sol[:ecc][end]
            # negative control: the hexagonal polar moment is not the square one
            if geometry isa Hexagonal
                sq = CorePotts.Lattice(dims)
                @test !(sol[:pol][end][1] ≈ brute_shape(σ, sq, 1).polar)
            end
        end
        for geometry in (Square(), Hexagonal())
            p = shape_problem(ShapeAngle, (16, 16); geometry)
            @test selfcheck(p) < 1.0e-9
            sol = solve(p, SequentialCPM())
            u = sol.u[end]
            for c in 1:2
                θ = sol[:ori][end][c]
                θs = CorePotts.cell_shape(u.cell, p.lattice, c).orientation
                @test θ ≈ θs atol = 1.0e-12
                @test θ ≈ brute_shape(Array(u.ownership), p.lattice, c).orientation atol =
                    1.0e-12
            end
        end
    end
end

@testitem "shape descriptors in drives: values before the copy" setup = [
    ShapeSetup,
    SymbolicSetup,
] tags = [
    :potts, :symbolic,
] begin
    for geometry in (Square(), Hexagonal())
        @testset "shape descriptors in drives: values before the copy ($geometry)" begin
            p = shape_problem(ShapeDrive, (16, 16); geometry)
            p0 = remake(p; p = [:μ => 0.0])
            ctx = ctx_of(p)
            at(f, u, lat, c) = c == 0 ? 0.0 : f(Float64, u.cell, lat, c)
            function oracle(u, prop, lat)
                return at(CorePotts.eccentricity, u, lat, prop.new) +
                    2 * at(CorePotts.orientation, u, lat, prop.old) +
                    0.1 * at(CorePotts.polar_moment, u, lat, prop.new) -
                    at(CorePotts.minor_length, u, lat, prop.old) +
                    0.5 * at(CorePotts.major_length, u, lat, prop.new)
            end
            # the oracle on a square lattice of the same size: on hex it must disagree
            sq = CorePotts.Lattice((16, 16))
            worst, off, n, total = 0.0, 0.0, 0, 0
            for (u, prop) in proposal_states(p; mcs = (0, 10), n = 200)
                # ΔH with drives (`f.delta_H`); `energy_change` is the energy alone
                drive = p.f.delta_H(u, p.p, prop, ctx) - p0.f.delta_H(u, p0.p, prop, ctx)
                @test energy_change(p, u, prop) == energy_change(p0, u, prop)
                want = oracle(u, prop, p.lattice)
                worst = max(worst, abs(drive - want))
                off = max(off, abs(drive - oracle(u, prop, sq)))
                n += want != 0
                total += 1
            end
            @test worst < 1.0e-9
            # negative controls: the drive is not zero on the sampled copies, and on hex it
            # reads the Cartesian (hexagonal) moments, not the square ones
            @test total > 20 && n == total
            geometry isa Hexagonal && @test off > 1.0e-3
            @test selfcheck(p0) < 1.0e-9
        end
    end
end

@testitem "shape descriptors: trackers under CheckerboardCPM" setup = [
    ShapeSetup,
] tags = [
    :potts, :symbolic,
] begin
    @testset "shape descriptors: trackers under CheckerboardCPM" begin
        for (dims, geometry) in (((16, 16), Hexagonal()), ((10, 10, 10), Square()))
            p = shape_problem(ShapeEnergy, dims; geometry, tspan = (0, 30))
            sol = solve(p, CheckerboardCPM())
            u = sol.u[end]
            σ = Array(u.ownership)
            # (the volume term keeps each cell in one piece, narrower than half the lattice,
            # where the brute-force unwrap around one site is unambiguous)
            @test all(c -> count(==(c), σ) > 6, 1:2)
            for c in 1:2
                b = brute_shape(σ, p.lattice, c)
                @test sol[:mnr][end][c] ≈ b.minor atol = 1.0e-9
                @test sol[:ecc][end][c] ≈ b.eccentricity atol = 1.0e-9
                @test sol[:pol][end][c] ≈ b.polar atol = 1.0e-9
            end
            # the run moved the cells: the check is not of the initial state
            @test σ != shape_state(dims)
        end
    end
end

@testitem "shape descriptors: refusals" setup = [
    ShapeSetup,
] tags = [
    :potts, :symbolic,
] begin
    @testset "shape descriptors: refusals" begin
        # `orientation` on a 3D lattice, in a model and in a query
        e = refusal(() -> shape_problem(ShapeAngle, (10, 10, 10)))
        @test e isa PottsDynamics.PottsCompileError
        msg = sprint(showerror, e)
        @test occursin("2D lattices only", msg) && occursin("eccentricity", msg)
        @test refusal(() -> shape_problem(ShapeAngle, (16, 16))) === nothing  # control
        p3 = shape_problem(ShapeEnergy, (10, 10, 10); tspan = (0, 1))
        sol3 = solve(p3, SequentialCPM())
        e = refusal(() -> sol3[PottsDynamics.B.orientation])
        @test e isa ArgumentError && occursin("2D lattices only", sprint(showerror, e))
        @test refusal(() -> sol3[PottsDynamics.B.eccentricity]) === nothing          # control
        # a descriptor indexed by a site
        msg = refusal_text(() -> shape_problem(ShapeAtSite, (16, 16)))
        @test occursin("needs a cell", msg) && occursin("owner[s]", msg)
        @test refusal(() -> shape_problem(ShapeAtSite, (16, 16))) isa
            PottsDynamics.PottsCompileError
        # a bare descriptor in a drive (no cell is in scope)
        e = refusal(() -> shape_problem(ShapeBare, (16, 16)))
        @test e isa PottsDynamics.PottsCompileError
        @test occursin("eccentricity", sprint(showerror, e)) &&
            occursin("not available", sprint(showerror, e))
        # a read through a reference; the remedy (a cell variable) builds
        e = refusal(() -> shape_problem(ShapeThroughRef, (16, 16)))
        @test e isa PottsDynamics.PottsCompileError
        msg = sprint(showerror, e)
        @test occursin("through a reference", msg) && occursin("@after_mcs", msg)
        @test refusal(() -> shape_problem(ShapeThroughRef, (16, 16); through = false)) ===
            nothing
        # a query that reads moments the model never tracked
        sol = solve(shape_problem(ShapeNone, (16, 16); tspan = (0, 1)), SequentialCPM())
        e = refusal(() -> sol[PottsDynamics.B.eccentricity])
        @test e isa ArgumentError
        msg = sprint(showerror, e)
        @test occursin("no moment trackers", msg) && occursin("@observed", msg)
        @test refusal(() -> sol[PottsDynamics.B.volume]) === nothing                 # control
    end
end
