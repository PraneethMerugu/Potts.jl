# The library one-liners of AUTHORING §12.1-12.2 (issue #216): `HomophilicAdhesion`,
# `HeterophilicAdhesion`, `AdditiveAdhesion`, `Aspherity`, `DirectedMotion`,
# `ExternalPotential`, `Haptotaxis` and `FreezeMotion`. Each is sugar: a model written with
# it generates the same code as the model written by hand (and a sign-flipped hand model
# does not, the control).
# The oracles are independent: the contact energy summed by hand over the pairs, the
# CompuCell3D ΔE = λ·(Δc_new + Δc_old) from centroids computed before and after a copy, and
# the sites of a frozen cell, which never change.

@testsetup module LibrarySetup
using PottsDynamics, Test
using PottsDynamics: CorePotts

# the generated code without line numbers
_strip(x::Expr) = Base.remove_linenums!(deepcopy(x))
_strip(x::Union{Tuple, AbstractVector, NamedTuple}) = map(_strip, x)
_strip(x) = x
code(M) = _strip(generated_code(M(; name = :m)))
same_code(A, B) = code(A) == code(B)

# ---- adhesion molecules --------------------------------------------------------------

@potts_model LibAdhesion begin
    @kinds medium A B
    @parameters begin
        s = 2.0
        J[kind, kind] = [0.0 8.0 8.0; 8.0 4.0 6.0; 8.0 6.0 4.0]
    end
    @variables begin
        cad(cell) = 1.0
        r(cell) = 0.0
        l(cell) = 0.0
    end
    @lattice Lattice((24, 24); neighborhood = Moore(1))
    @energy begin
        cells(A, B) => (volume - 16.0)^2
        contacts => J[kind, neighbor_kind] + HomophilicAdhesion(cad; strength = s)
        contacts(; per_length = true) => HeterophilicAdhesion(r, l; strength = s)
        contacts => AdditiveAdhesion(cad; strength = 0.5)
    end
    @sweep Metropolis(; temperature = 4.0)
end
@potts_model HandAdhesion begin
    @kinds medium A B
    @parameters begin
        s = 2.0
        J[kind, kind] = [0.0 8.0 8.0; 8.0 4.0 6.0; 8.0 6.0 4.0]
    end
    @variables begin
        cad(cell) = 1.0
        r(cell) = 0.0
        l(cell) = 0.0
    end
    @lattice Lattice((24, 24); neighborhood = Moore(1))
    @energy begin
        cells(A, B) => (volume - 16.0)^2
        contacts => J[kind, neighbor_kind] - s * min(cad[owner], cad[neighbor_owner])
        contacts(; per_length = true) =>
            -s * (min(r[owner], l[neighbor_owner]) + min(l[owner], r[neighbor_owner]))
        contacts => -0.5 * (cad[owner] + cad[neighbor_owner]) / 2
    end
    @sweep Metropolis(; temperature = 4.0)
end
# control: the homophilic sign flipped
@potts_model FlipAdhesion begin
    @kinds medium A B
    @parameters begin
        s = 2.0
        J[kind, kind] = [0.0 8.0 8.0; 8.0 4.0 6.0; 8.0 6.0 4.0]
    end
    @variables begin
        cad(cell) = 1.0
        r(cell) = 0.0
        l(cell) = 0.0
    end
    @lattice Lattice((24, 24); neighborhood = Moore(1))
    @energy begin
        cells(A, B) => (volume - 16.0)^2
        contacts => J[kind, neighbor_kind] + s * min(cad[owner], cad[neighbor_owner])
        contacts(; per_length = true) =>
            -s * (min(r[owner], l[neighbor_owner]) + min(l[owner], r[neighbor_owner]))
        contacts => -0.5 * (cad[owner] + cad[neighbor_owner]) / 2
    end
    @sweep Metropolis(; temperature = 4.0)
end
# `HomophilicAdhesion` alone, for the energy oracle
@potts_model LibHomophilicAdhesion begin
    @kinds medium A
    @variables cad(cell) = 1.0
    @lattice Lattice((12, 12); boundary = Closed(), neighborhood = Moore(1))
    @energy contacts => HomophilicAdhesion(cad; strength = 1.5)
    @sweep Metropolis(; temperature = 4.0)
end

# `HeterophilicAdhesion` alone: receptor `r`, ligand `l`
@potts_model LibHeterophilicAdhesion begin
    @kinds medium A
    @variables begin
        r(cell) = 0.0
        l(cell) = 0.0
    end
    @lattice Lattice((14, 10); boundary = Closed(), neighborhood = Moore(1))
    @energy contacts => HeterophilicAdhesion(r, l; strength = 1.5)
    @sweep Metropolis(; temperature = 4.0)
end
# `AdditiveAdhesion` alone, on every contact or on cell-cell contacts only
@potts_model LibAdditiveAdhesion begin
    @structural_parameters cells_only = false
    @kinds medium A
    @variables g(cell) = 1.0
    @lattice Lattice((12, 12); boundary = Closed(), neighborhood = Moore(1))
    if cells_only
        @energy contacts => ifelse(
            (owner != 0) & (neighbor_owner != 0), AdditiveAdhesion(g; strength = 0.5), 0.0
        )
    else
        @energy contacts => AdditiveAdhesion(g; strength = 0.5)
    end
    @sweep Metropolis(; temperature = 4.0)
end

# ---- aspherity -----------------------------------------------------------------------

@potts_model LibAspherity begin
    @structural_parameters dims = (24, 24)
    @kinds medium A
    @lattice Lattice(dims; neighborhood = NeighborOrder(2))
    @energy begin
        cells(A) => (volume - 20.0)^2
        Aspherity(A; target = 1.2, strength = 0.5)
    end
    @sweep Metropolis(; temperature = 4.0)
end
@potts_model HandAspherity2 begin
    @kinds medium A
    @lattice Lattice((24, 24); neighborhood = NeighborOrder(2))
    @energy begin
        cells(A) => (volume - 20.0)^2
        cells(A) => 0.5 * (surface(; per_length = true) - 1.2 * (2 * sqrt(π * volume)))^2
    end
    @sweep Metropolis(; temperature = 4.0)
end
@potts_model HandAspherity3 begin
    @kinds medium A
    @lattice Lattice((10, 10, 10); neighborhood = NeighborOrder(2))
    @energy begin
        cells(A) => (volume - 20.0)^2
        cells(A) => 0.5 * (
            surface(; per_length = true) - 1.2 * (4 * π * (3 * volume / (4 * π))^(2 / 3))
        )^2
    end
    @sweep Metropolis(; temperature = 4.0)
end

# `Aspherity` alone, for the energy oracle
@potts_model LibAspherityOnly begin
    @structural_parameters dims = (16, 16)
    @kinds medium A
    @lattice Lattice(dims; boundary = Closed(), neighborhood = NeighborOrder(2))
    @energy Aspherity(A; target = 1.2, strength = 0.5)
    @sweep Metropolis(; temperature = 4.0)
end

# ---- hexagonal lattice ---------------------------------------------------------------

@potts_model LibHex begin
    @kinds medium A
    @parameters λx = 5.0
    @lattice Lattice((24, 24); geometry = Hexagonal(), neighborhood = Hex(1))
    @energy begin
        cells(A) => (volume - 20.0)^2
        Aspherity(A; target = 1.2, strength = 0.5)
    end
    @drive ExternalPotential((λx, 0.0))
    @drive DirectedMotion((1.0, 1.0); strength = 2.0, update_direction = :centroid)
    @sweep Metropolis(; temperature = 4.0)
end
@potts_model HandHex begin
    @kinds medium A
    @parameters λx = 5.0
    @lattice Lattice((24, 24); geometry = Hexagonal(), neighborhood = Hex(1))
    @energy begin
        cells(A) => (volume - 20.0)^2
        cells(A) => 0.5 * (surface(; per_length = true) - 1.2 * (2 * sqrt(π * volume)))^2
    end
    @drive copy => dot([λx, 0.0], displacement(new)) + dot([λx, 0.0], displacement(old))
    @drive copy => ifelse(
        new != 0, -2.0 * dot(normalize(displacement(new)), normalize([1.0, 1.0])), 0.0
    ) + ifelse(
        old != 0, -2.0 * dot(normalize(displacement(old)), normalize([1.0, 1.0])), 0.0
    )
    @sweep Metropolis(; temperature = 4.0)
end

# ---- centroid drives -----------------------------------------------------------------

# the three `update_direction` modes of `DirectedMotion`; directions and strengths that
# are expressions of cell variables (read at each cell)
@potts_model LibMotion begin
    @kinds medium A B
    @parameters begin
        μ = 20.0
        λx = 5.0
    end
    @variables begin
        p(cell)[1:2] = [1.0, 0.0]
        θ(cell) = 0.0
        w(cell) = 1.0
    end
    @lattice Lattice((24, 24); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(A, B) => (volume - 16.0)^2
        contacts => 4.0
    end
    @drive begin
        DirectedMotion(p; strength = μ)
        DirectedMotion((0.0, 1.0); strength = μ, kinds = (B,), update_direction = :centroid)
        DirectedMotion((cos(θ), sin(θ)); strength = w, update_direction = :mass)
        ExternalPotential((λx * w, 0.0); kinds = (A,))
    end
    @sweep Metropolis(; temperature = 6.0)
end
@potts_model HandMotion begin
    @kinds medium A B
    @parameters begin
        μ = 20.0
        λx = 5.0
    end
    @variables begin
        p(cell)[1:2] = [1.0, 0.0]
        θ(cell) = 0.0
        w(cell) = 1.0
    end
    @lattice Lattice((24, 24); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(A, B) => (volume - 16.0)^2
        contacts => 4.0
    end
    @drive begin
        copy => ifelse(
            new != 0, -μ * dot(normalize([direction[1], direction[2]]), normalize(p[new])),
            0.0
        ) + ifelse(
            old != 0, -μ * dot(normalize([direction[1], direction[2]]), normalize(p[old])),
            0.0
        )
        copy => ifelse(
            kind[new] == B, -μ * dot(normalize(displacement(new)), normalize([0.0, 1.0])),
            0.0
        ) + ifelse(
            kind[old] == B, -μ * dot(normalize(displacement(old)), normalize([0.0, 1.0])),
            0.0
        )
        copy => ifelse(
            new != 0,
            -w[new] * dot(
                volume[new] * displacement(new), normalize([cos(θ[new]), sin(θ[new])])
            ),
            0.0
        ) + ifelse(
            old != 0,
            -w[old] * dot(
                volume[old] * displacement(old), normalize([cos(θ[old]), sin(θ[old])])
            ),
            0.0
        )
        copy => ifelse(kind[new] == A, dot([λx * w[new], 0.0], displacement(new)), 0.0) +
            ifelse(kind[old] == A, dot([λx * w[old], 0.0], displacement(old)), 0.0)
    end
    @sweep Metropolis(; temperature = 6.0)
end
# control: the losing cell's term reads the gaining cell's direction (`θ[new]`)
@potts_model FlipMotion begin
    @kinds medium A B
    @parameters begin
        μ = 20.0
        λx = 5.0
    end
    @variables begin
        p(cell)[1:2] = [1.0, 0.0]
        θ(cell) = 0.0
        w(cell) = 1.0
    end
    @lattice Lattice((24, 24); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(A, B) => (volume - 16.0)^2
        contacts => 4.0
    end
    @drive begin
        copy => ifelse(
            new != 0, -μ * dot(normalize([direction[1], direction[2]]), normalize(p[new])),
            0.0
        ) + ifelse(
            old != 0, -μ * dot(normalize([direction[1], direction[2]]), normalize(p[old])),
            0.0
        )
        copy => ifelse(
            kind[new] == B, -μ * dot(normalize(displacement(new)), normalize([0.0, 1.0])),
            0.0
        ) + ifelse(
            kind[old] == B, -μ * dot(normalize(displacement(old)), normalize([0.0, 1.0])),
            0.0
        )
        copy => ifelse(
            new != 0,
            -w[new] * dot(
                volume[new] * displacement(new), normalize([cos(θ[new]), sin(θ[new])])
            ),
            0.0
        ) + ifelse(
            old != 0,
            -w[old] * dot(
                volume[old] * displacement(old), normalize([cos(θ[new]), sin(θ[new])])
            ),
            0.0
        )
        copy => ifelse(kind[new] == A, dot([λx * w[new], 0.0], displacement(new)), 0.0) +
            ifelse(kind[old] == A, dot([λx * w[old], 0.0], displacement(old)), 0.0)
    end
    @sweep Metropolis(; temperature = 6.0)
end
# `DirectedMotion` alone, one mode at a time, for the ΔE oracle: a direction of per-cell
# length `r` and angle `θ`, and a per-cell strength `s`
@potts_model LibDirected begin
    @structural_parameters mode = :copy
    @kinds medium A B
    @parameters κ[kind] = [0.0, 1.0, 2.5]
    @variables begin
        θ(cell) = 0.0
        r(cell) = 1.0
        s(cell) = 1.0
    end
    @lattice Lattice((24, 16); boundary = Closed(), neighborhood = Moore(1))
    @energy contacts => 0.0
    @drive DirectedMotion(
        (r * cos(θ), r * sin(θ)); strength = s * κ[kind], update_direction = mode
    )
    @sweep Metropolis(; temperature = 6.0)
end
# Morpheus's PigmentCells example (cell-mass-displacement): yellow cells move along their
# `direction` with strength 0.25, black cells away from it (`-direction`) with strength 1
@potts_model LibPigment begin
    @kinds medium yellow black
    @variables dir(cell)[1:2] = [0.0, 0.0]
    @lattice Lattice((120, 70); boundary = Closed(), neighborhood = NeighborOrder(2))
    @energy contacts => 0.0
    @drive begin
        DirectedMotion(dir; strength = 0.25, update_direction = :mass, kinds = (yellow,))
        DirectedMotion(-dir; strength = 1.0, update_direction = :mass, kinds = (black,))
    end
    @sweep Metropolis(; temperature = 1.0)
end
# one drift law at a time, for the run oracles
@potts_model LibDrift begin
    @structural_parameters law = :external
    @kinds medium A
    @parameters λ = 100.0
    @lattice Lattice((60, 16); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(A) => (volume - 25.0)^2
        contacts => 6.0
    end
    if law === :external
        @drive ExternalPotential((λ, 0.0))
    else
        @drive DirectedMotion((1.0, 0.0); strength = λ)
    end
    @sweep Metropolis(; temperature = 6.0)
end

# the potential alone (no energy terms), for the ΔE oracle; both axes
@potts_model LibPotential begin
    @kinds medium A
    @lattice Lattice((20, 16); boundary = Closed(), neighborhood = Moore(1))
    @energy contacts => 0.0
    @drive ExternalPotential((3.0, -2.0))
    @sweep Metropolis(; temperature = 6.0)
end

# refused: three components on a 2D lattice; `Aspherity` before `@lattice`
@potts_model LibBadLength begin
    @kinds medium A
    @lattice Lattice((8, 8))
    @energy cells(A) => (volume - 9.0)^2
    @drive ExternalPotential((1.0, 0.0, 0.0))
    @sweep Metropolis(; temperature = 1.0)
end
# refused: the direction reads `θ[new]`, which the losing cell's term would read too
@potts_model LibIndexedDirection begin
    @kinds medium A
    @variables θ(cell) = 0.0
    @lattice Lattice((8, 8))
    @energy cells(A) => (volume - 9.0)^2
    @drive DirectedMotion((cos(θ[new]), sin(θ[new])); strength = 1.0)
    @sweep Metropolis(; temperature = 1.0)
end
# refused: a strength that reads `kind[new]`
@potts_model LibIndexedKind begin
    @kinds medium A B
    @parameters κ[kind] = [0.0, 1.0, 2.0]
    @lattice Lattice((8, 8))
    @energy cells(A) => (volume - 9.0)^2
    @drive DirectedMotion((1.0, 0.0); strength = κ[kind[new]])
    @sweep Metropolis(; temperature = 1.0)
end
@potts_model LibEarlyAspherity begin
    @kinds medium A
    @energy Aspherity(A; target = 1.0)
    @lattice Lattice((8, 8))
    @sweep Metropolis(; temperature = 1.0)
end

# ---- haptotaxis ----------------------------------------------------------------------

@potts_model LibHaptotaxis begin
    @kinds medium A
    @variables fn(site) = 0.0
    @lattice Lattice((30, 16); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(A) => (volume - 25.0)^2
        contacts => 6.0
    end
    @drive Haptotaxis(fn; strength = 10.0)
    @drive Haptotaxis(fn; strength = 3.0, kinds = (A,), retraction = false)
    @sweep Metropolis(; temperature = 6.0)
end
@potts_model HandHaptotaxis begin
    @kinds medium A
    @variables fn(site) = 0.0
    @lattice Lattice((30, 16); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(A) => (volume - 25.0)^2
        contacts => 6.0
    end
    @drive copy => ifelse(new != 0, -10.0 * fn[target], 0.0) +
        ifelse(old != 0, 10.0 * fn[target], 0.0)
    @drive copy => ifelse(kind[new] == A, -3.0 * fn[target], 0.0)
    @sweep Metropolis(; temperature = 6.0)
end
# a per-kind strength (`κ[kind]`), read at each cell
@potts_model LibKindStrength begin
    @kinds medium A B
    @parameters κ[kind] = [0.0, 1.0, 2.0]
    @variables fn(site) = 0.0
    @lattice Lattice((30, 16); boundary = Closed(), neighborhood = Moore(1))
    @energy cells(A, B) => (volume - 25.0)^2
    @drive Haptotaxis(fn; strength = κ[kind])
    @drive DirectedMotion((1.0, 0.0); strength = κ[kind], update_direction = :centroid)
    @sweep Metropolis(; temperature = 6.0)
end
@potts_model HandKindStrength begin
    @kinds medium A B
    @parameters κ[kind] = [0.0, 1.0, 2.0]
    @variables fn(site) = 0.0
    @lattice Lattice((30, 16); boundary = Closed(), neighborhood = Moore(1))
    @energy cells(A, B) => (volume - 25.0)^2
    @drive copy => ifelse(new != 0, -κ[kind[new]] * fn[target], 0.0) +
        ifelse(old != 0, κ[kind[old]] * fn[target], 0.0)
    @drive copy => ifelse(
        new != 0,
        -κ[kind[new]] * dot(normalize(displacement(new)), normalize([1.0, 0.0])), 0.0
    ) + ifelse(
        old != 0,
        -κ[kind[old]] * dot(normalize(displacement(old)), normalize([1.0, 0.0])), 0.0
    )
    @sweep Metropolis(; temperature = 6.0)
end
# control: the losing cell reads the gaining cell's kind
@potts_model FlipKindStrength begin
    @kinds medium A B
    @parameters κ[kind] = [0.0, 1.0, 2.0]
    @variables fn(site) = 0.0
    @lattice Lattice((30, 16); boundary = Closed(), neighborhood = Moore(1))
    @energy cells(A, B) => (volume - 25.0)^2
    @drive copy => ifelse(new != 0, -κ[kind[new]] * fn[target], 0.0) +
        ifelse(old != 0, κ[kind[new]] * fn[target], 0.0)
    @drive copy => ifelse(
        new != 0,
        -κ[kind[new]] * dot(normalize(displacement(new)), normalize([1.0, 0.0])), 0.0
    ) + ifelse(
        old != 0,
        -κ[kind[old]] * dot(normalize(displacement(old)), normalize([1.0, 0.0])), 0.0
    )
    @sweep Metropolis(; temperature = 6.0)
end
# control: Chemotaxis-like (target minus source), not Morpheus's haptotaxis
@potts_model FlipHaptotaxis begin
    @kinds medium A
    @variables fn(site) = 0.0
    @lattice Lattice((30, 16); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(A) => (volume - 25.0)^2
        contacts => 6.0
    end
    @drive copy => ifelse(new != 0, -10.0 * (fn[target] - fn[source]), 0.0)
    @drive copy => ifelse(kind[new] == A, -3.0 * fn[target], 0.0)
    @sweep Metropolis(; temperature = 6.0)
end

# ---- freezing ------------------------------------------------------------------------

@potts_model LibFreeze begin
    @kinds medium A B
    @lattice Lattice((24, 24); neighborhood = Moore(1))
    @energy begin
        cells(A, B) => (volume - 30.0)^2
        contacts => 4.0
    end
    @constraint FreezeMotion(B)
    @constraint FreezeMotion(; when = c -> volume[c] > 40)
    @sweep Metropolis(; temperature = 8.0)
end
@potts_model HandFreeze begin
    @kinds medium A B
    @lattice Lattice((24, 24); neighborhood = Moore(1))
    @energy begin
        cells(A, B) => (volume - 30.0)^2
        contacts => 4.0
    end
    @constraint !((kind[new] == B) | (kind[old] == B))
    @constraint !(((new != 0) & (volume[new] > 40)) | ((old != 0) & (volume[old] > 40)))
    @sweep Metropolis(; temperature = 8.0)
end
# B freezes from the 11th MCS on (`mcs` is 10 during it)
@potts_model LibFreezeLater begin
    @kinds medium A B
    @lattice Lattice((24, 24); neighborhood = Moore(1))
    @energy begin
        cells(A, B) => (volume - 30.0)^2
        contacts => 4.0
    end
    @constraint FreezeMotion(B; when = c -> mcs >= 10)
    @sweep Metropolis(; temperature = 8.0)
end
# control: only copies into a frozen cell are refused
@potts_model FlipFreeze begin
    @kinds medium A B
    @lattice Lattice((24, 24); neighborhood = Moore(1))
    @energy begin
        cells(A, B) => (volume - 30.0)^2
        contacts => 4.0
    end
    @constraint !(kind[new] == B)
    @constraint !(((new != 0) & (volume[new] > 40)) | ((old != 0) & (volume[old] > 40)))
    @sweep Metropolis(; temperature = 8.0)
end

# ---- states and runs -----------------------------------------------------------------

# three 4×4 cells, of kinds `ks`, on a 24×24 lattice
function three_cells(ks = [:A, :B, :A]; dims = (24, 24))
    σ = zeros(Int32, dims)
    σ[4:7, 4:7] .= 1
    σ[8:11, 4:7] .= 2                 # touches cell 1
    σ[15:18, 12:15] .= 3
    return σ, ks
end

# one cell of kind A, 5×5, centered at x = `x`
function one_cell(dims, x)
    σ = zeros(Int32, dims)
    y = dims[2] ÷ 2
    σ[(x - 2):(x + 2), (y - 2):(y + 2)] .= 1
    return σ
end

centroid_x(σ, c = 1) = (I = findall(==(c), σ); sum(i[1] for i in I) / length(I))

# a model's declared variables by name
vars(sys) = Dict(
    PottsDynamics.info(v).name => v for v in PottsDynamics.declared_variables(sys)
)

# the sum of `f(a, b)` over the Moore(1) pairs of sites of different owners `a`, `b` of `σ`,
# each pair once, on a closed lattice
function pair_sum(f::F, σ) where {F}
    E = 0.0
    for i in CartesianIndices(σ), d in ((1, 0), (0, 1), (1, 1), (1, -1))
        j = i + CartesianIndex(d)
        checkbounds(Bool, σ, j) || continue
        σ[i] != σ[j] && (E += f(σ[i], σ[j]))
    end
    return E
end

const ALGS = (SequentialCPM(), CheckerboardCPM())

# a short run of `prob` with `alg`: the last state
last_state(prob, alg) = solve(prob, alg; save_everystep = false).u[end]

include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "library one-liners: same generated code as by hand" setup = [
    LibrarySetup,
] tags = [:potts, :library] begin
    @testset "adhesion molecules" begin
        @test same_code(LibAdhesion, HandAdhesion)
        @test !same_code(LibAdhesion, FlipAdhesion)               # control
    end
    @testset "Aspherity (2D and 3D)" begin
        @test code(HandAspherity2) == _strip(generated_code(LibAspherity(; name = :m)))
        @test code(HandAspherity3) ==
            _strip(generated_code(LibAspherity(; name = :m, dims = (10, 10, 10))))
        # control: the 2D model is not the 3D one
        @test code(HandAspherity2) != code(HandAspherity3)
    end
    @testset "DirectedMotion and ExternalPotential" begin
        @test same_code(LibMotion, HandMotion)
        @test !same_code(LibMotion, FlipMotion)                    # control
    end
    @testset "hexagonal lattice: the drives and Aspherity" begin
        @test same_code(LibHex, HandHex)
    end
    @testset "a per-kind strength, read at each cell" begin
        @test same_code(LibKindStrength, HandKindStrength)
        @test !same_code(LibKindStrength, FlipKindStrength)        # control
    end
    @testset "Haptotaxis" begin
        @test same_code(LibHaptotaxis, HandHaptotaxis)
        @test !same_code(LibHaptotaxis, FlipHaptotaxis)            # control
    end
    @testset "FreezeMotion" begin
        @test same_code(LibFreeze, HandFreeze)
        @test !same_code(LibFreeze, FlipFreeze)                    # control
    end
    @testset "the same compiled functions (fingerprint)" begin
        σ, ks = three_cells()
        op = [ownership => σ, kind => ks]
        fp(M) = PottsProblem(M(; name = :m), op, (0, 1)).f.fingerprint
        @test fp(LibAdhesion) == fp(HandAdhesion)
        @test fp(LibMotion) == fp(HandMotion)
        @test fp(LibFreeze) == fp(HandFreeze)
        @test fp(LibAdhesion) != fp(FlipAdhesion)                  # control
    end
end

@testitem "library one-liners: refusals" setup = [LibrarySetup] tags = [
    :potts, :library,
] begin
    # a vector with the wrong number of components names the helper (the model body runs
    # when the model is built)
    @test_throws "ExternalPotential" LibBadLength(; name = :b)
    @test_throws "@lattice" LibEarlyAspherity(; name = :b)
    @test_throws "nothing" PottsDynamics.DSL.Haptotaxis(
        1.0; strength = 1.0, protrusion = false, retraction = false
    )
    @test_throws "every cell" PottsDynamics.DSL.FreezeMotion()
    @test_throws "c -> volume[c] > 100" PottsDynamics.DSL.FreezeMotion(; when = true)
    @test_throws ":copy" PottsDynamics.DSL.DirectedMotion(
        (1.0, 0.0); strength = 1.0, update_direction = :up
    )
    # a direction that reads `θ[new]`: write `θ`, read at each cell
    @test_throws "write it bare" LibIndexedDirection(; name = :b)
    @test_throws "kind[new]" LibIndexedKind(; name = :b)
end

@testitem "HomophilicAdhesion: the contact energy summed by hand" setup = [
    LibrarySetup,
] tags = [:potts, :library] begin
    # two cells side by side with cad = 1 and 3: every pair between them binds min = 1;
    # pairs with the medium bind nothing (the medium has no cad); Moore(1) pairs counted
    # once
    σ = zeros(Int32, 12, 12)
    σ[3:5, 3:5] .= 1
    σ[6:8, 3:5] .= 2
    sys = LibHomophilicAdhesion(; name = :m)
    cad = only(
        filter(
            v -> PottsDynamics.info(v).name === :cad, PottsDynamics.declared_variables(sys)
        )
    )
    prob = PottsProblem(
        sys, [ownership => σ, kind => [:A, :A], cad => [1.0, 3.0]], (0, 1)
    )
    pairs = 0
    for i in CartesianIndices(σ), d in ((1, 0), (0, 1), (1, 1), (1, -1))
        j = i + CartesianIndex(d)
        checkbounds(Bool, σ, j) || continue
        a, b = σ[i], σ[j]
        pairs += (a != b && a != 0 && b != 0)
    end
    @test pairs == 3 + 2 + 2                     # faces and diagonals across the interface
    @test total_energy(prob) ≈ -1.5 * pairs * min(1.0, 3.0)
end

@testitem "library one-liners: adhesion and aspherity energies by hand" setup = [
    LibrarySetup,
] tags = [:potts, :library] begin
    @testset "HeterophilicAdhesion" begin
        # receptor cells 2 and 4 (r = 2); ligand cells 1 (l = 1) and 3 (l = 0.5) on both
        # sides of 2, so each orientation of a receptor-ligand pair occurs; 4 touches 2
        σ = zeros(Int32, 14, 10)
        σ[2:4, 2:4] .= 1
        σ[5:7, 2:4] .= 2
        σ[8:10, 2:4] .= 3
        σ[5:7, 5:7] .= 4
        r, l = [0.0, 2.0, 0.0, 2.0], [1.0, 0.0, 0.5, 0.0]
        r0(c) = c == 0 ? 0.0 : r[c]
        l0(c) = c == 0 ? 0.0 : l[c]
        sys = LibHeterophilicAdhesion(; name = :m)
        v = vars(sys)
        op = [ownership => σ, kind => fill(:A, 4), v[:r] => r, v[:l] => l]
        prob = PottsProblem(sys, op, (0, 1))
        n(a, b) = pair_sum((x, y) -> minmax(x, y) == (a, b), σ)
        @test n(2, 4) > 0 && n(1, 2) > 0 && n(2, 3) > 0
        # receptor next to receptor binds nothing; receptor next to ligand binds
        # −s·min(r, l) per pair, whichever side owns the pair
        E = -1.5 * (
            (n(1, 2) + n(1, 4)) * min(2.0, 1.0) + (n(2, 3) + n(3, 4)) * min(2.0, 0.5)
        )
        @test E ≈ pair_sum((a, b) -> -1.5 * (min(r0(a), l0(b)) + min(l0(a), r0(b))), σ)
        @test total_energy(prob) ≈ E
        # controls: one orientation only (`min(r[owner], l[neighbor_owner])`); receptors
        # binding each other (homophilic)
        @test !(total_energy(prob) ≈ pair_sum((a, b) -> -1.5 * min(r0(a), l0(b)), σ))
        @test !(total_energy(prob) ≈ E - 1.5 * n(2, 4) * 2.0)
    end
    @testset "AdditiveAdhesion (cells_only = $cells_only)" for cells_only in (false, true)
        # −s·(g[a] + g[b])/2 per pair; the medium reads g = 0, so without the filter the
        # cell-medium pairs count
        σ = zeros(Int32, 12, 12)
        σ[3:5, 3:5] .= 1
        σ[6:8, 3:5] .= 2
        g = [1.0, 3.0]
        g0(c) = c == 0 ? 0.0 : g[c]
        sys = LibAdditiveAdhesion(; name = :m, cells_only)
        op = [ownership => σ, kind => [:A, :A], vars(sys)[:g] => g]
        prob = PottsProblem(sys, op, (0, 1))
        all_pairs = pair_sum((a, b) -> -0.5 * (g0(a) + g0(b)) / 2, σ)
        cell_pairs = pair_sum((a, b) -> a * b == 0 ? 0.0 : -0.5 * (g[a] + g[b]) / 2, σ)
        @test cell_pairs ≈ -0.5 * (1.0 + 3.0) / 2 * 7          # the 7 pairs between 1 and 2
        @test all_pairs < cell_pairs                     # control: medium pairs count
        @test total_energy(prob) ≈ (cells_only ? cell_pairs : all_pairs)
    end
    @testset "Aspherity ($(length(dims))D)" for (dims, side) in
        (((16, 16), 6), ((10, 10, 10), 4))
        # a square or cube of `side`: E = λ·(S_len − a·S(V))², with S_len the surface
        # pairs over the pairs per unit boundary length of NeighborOrder(2), averaged over
        # orientations (ρ·⟨|cos|⟩·Σ|o|/2: 4(1 + √2)/π in 2D, (6 + 12√2)/4 in 3D), and
        # S(V) = 2√(πV) or 4π(3V/4π)^(2/3)
        N = length(dims)
        σ = zeros(Int32, dims)
        σ[ntuple(_ -> 3:(2 + side), N)...] .= 1
        V = side^N
        offs = [
            CartesianIndex(o) for o in Iterators.product(ntuple(_ -> -1:1, N)...)
                if 0 < sum(abs2, o) <= 2
        ]
        @test length(offs) == (N == 2 ? 8 : 18)
        npairs = count(σ[i + o] != 1 for i in findall(==(1), σ), o in offs)
        scale = N == 2 ? 4 * (1 + sqrt(2)) / π : (6 + 12 * sqrt(2)) / 4
        S(V, N) = N == 2 ? 2 * sqrt(π * V) : 4π * (3V / 4π)^(2 / 3)
        prob = PottsProblem(
            LibAspherityOnly(; name = :m, dims), [ownership => σ, kind => [:A]], (0, 1)
        )
        @test total_energy(prob) ≈ 0.5 * (npairs / scale - 1.2 * S(V, N))^2
        # control: the other dimension's sphere
        @test !(total_energy(prob) ≈ 0.5 * (npairs / scale - 1.2 * S(V, 5 - N))^2)
    end
end

@testitem "DirectedMotion: Morpheus's ΔE in each update_direction mode" setup = [
    LibrarySetup,
] tags = [:potts, :library] begin
    # Morpheus (directed_motion.cpp, cell_update.cpp, cpm_sampler.cpp): each cell c of the
    # copy that is not the medium, the gaining one (ADD) and the losing one (REMOVE), adds
    # −s_c·(u_c · d̂_c), d̂ = d/|d| (0 for d = 0), with u_c by mode:
    #   :copy      (x_t − x_s)/|x_t − x_s|, the same for both cells (source-to-target-norm)
    #   :centroid  Δc/|Δc| (cell-displacement-direction)
    #   :mass      V_c·Δc, V_c the volume before the copy (cell-mass-displacement)
    σ = zeros(Int32, 24, 16)
    σ[5:9, 6:10] .= 1
    σ[10:14, 6:10] .= 2
    σ[12, 11] = 2                      # not symmetric about the centroid
    σ[18:21, 4:7] .= 3                 # r = 0: no direction, so no bias
    θs, rs, ss = [0.3, 2.0, 1.0], [2.0, 0.5, 0.0], [1.5, 0.7, 3.0]
    ks = [:A, :B, :A]
    κ = [1.0, 2.5, 1.0]                # κ[kind[c]] for cells 1, 2, 3 (κ[A] = 1, κ[B] = 2.5)
    nrm(v) = (n = sqrt(sum(abs2, v)); n > 0 ? v ./ n : zero.(v))
    function centroid(a, c)
        I = findall(==(c), a)
        return [sum(i[1] for i in I), sum(i[2] for i in I)] ./ length(I)
    end
    # by hand, with strength s[c]·κ[kind[c]]; `crossed`: the losing cell reads the gaining
    # cell's direction and strength, `crossed_kind`: its kind only (when the gaining cell
    # is not the medium)
    function morpheus(mode, t, s, xt, xs; crossed = false, crossed_kind = false)
        after = copy(σ)
        after[t] = σ[s]
        E = 0.0
        for c in (σ[s], σ[t])
            c == 0 && continue
            Δc = centroid(after, c) .- centroid(σ, c)
            u = mode === :copy ? nrm(collect(xt .- xs)) :
                mode === :centroid ? nrm(Δc) : count(==(c), σ) .* Δc
            k = crossed && σ[s] != 0 ? σ[s] : c
            kk = (crossed || crossed_kind) && σ[s] != 0 ? σ[s] : c
            d = rs[k] .* [cos(θs[k]), sin(θs[k])]
            E += -ss[k] * κ[kk] * sum(u .* nrm(d))
        end
        return E
    end
    modes = (:copy, :centroid, :mass)
    @testset "$mode" for mode in modes
        sys = LibDirected(; name = :m, mode)
        v = vars(sys)
        op = [ownership => σ, kind => ks, v[:θ] => θs, v[:r] => rs, v[:s] => ss]
        prob = PottsProblem(sys, op, (0, 1))
        u, lat, ctx = prob.u0, prob.lattice, PottsDynamics._host_ctx(prob)
        checked, crossed, crossed_kind = 0, 0, 0
        other = Dict(m => 0 for m in modes if m !== mode)
        for t in eachindex(σ), s in eachindex(σ)
            σ[t] == σ[s] && continue
            xt, xs = CorePotts.coordinates(lat, t), CorePotts.coordinates(lat, s)
            maximum(abs.(xt .- xs)) == 1 || continue
            ΔH = prob.f.delta_H(u, prob.p, CorePotts.Proposal(t, s, xt, 1, σ[t], σ[s]), ctx)
            @test ΔH ≈ morpheus(mode, t, s, xt, xs) atol = 1.0e-9
            crossed += !isapprox(ΔH, morpheus(mode, t, s, xt, xs; crossed = true))
            crossed_kind += !isapprox(ΔH, morpheus(mode, t, s, xt, xs; crossed_kind = true))
            for m in keys(other)
                other[m] += !isapprox(ΔH, morpheus(m, t, s, xt, xs))
            end
            checked += 1
        end
        @test checked > 40
        # controls: the losing cell's own direction, strength and kind count; each mode is
        # its own law
        @test crossed > 0
        @test crossed_kind > 0
        @test all(>(0), values(other))
    end
    @testset "the port of Morpheus's PigmentCells (:mass)" begin
        # yellow cells (V = 500) move along `direction` with strength 0.25, black cells
        # (V = 2500) away from it (`-direction`) with strength 1. A copy that extends a cell
        # into the medium at x_t moves its centroid by (x_t − c)/(V + 1), so
        # ΔE = −μ·V·d̂·(x_t − c)/(V + 1) ≈ −μ·d̂·(x_t − c): a few units for a yellow cell,
        # about 29 for a black one
        τ = zeros(Int32, 120, 70)
        for i in CartesianIndices(τ)
            x, y = Tuple(i)
            (x - 25)^2 + (y - 35)^2 <= 12.6^2 && (τ[i] = 1)
            (x - 80)^2 + (y - 35)^2 <= 28.2^2 && (τ[i] = 2)
        end
        V = [count(==(c), τ) for c in 1:2]
        @test abs(V[1] - 500) < 15 && abs(V[2] - 2500) < 40
        c(k) = [sum(i[j] for i in findall(==(k), τ)) / V[k] for j in 1:2]
        sys = LibPigment(; name = :m)
        v = vars(sys)                         # `dir`'s components are `dir_1`, `dir_2`
        op = [
            ownership => τ, kind => [:yellow, :black], v[:dir_1] => [0.3, 0.0],
            v[:dir_2] => [0.0, 0.5],
        ]
        prob = PottsProblem(sys, op, (0, 1))
        lat, ctx = prob.lattice, PottsDynamics._host_ctx(prob)
        L = LinearIndices(τ)
        function ΔH(src, tgt)
            t, s = L[tgt...], L[src...]
            prop = CorePotts.Proposal(t, s, CorePotts.coordinates(lat, t), 1, τ[t], τ[s])
            return prob.f.delta_H(prob.u0, prob.p, prop, ctx)
        end
        # yellow: its +x edge grows by one site; d̂ = (1, 0)
        @test τ[37, 35] == 1 && τ[38, 35] == 0
        E_yellow = -0.25 * V[1] * (38 - c(1)[1]) / (V[1] + 1)
        @test ΔH((37, 35), (38, 35)) ≈ E_yellow
        @test -4.0 < E_yellow < -3.0
        # black: its −y edge grows by one site; d̂ = −(0, 1)
        @test τ[80, 7] == 2 && τ[80, 6] == 0
        E_black = -1.0 * V[2] * (c(2)[2] - 6) / (V[2] + 1)
        @test ΔH((80, 7), (80, 6)) ≈ E_black
        @test -30.0 < E_black < -28.0
    end
end

@testitem "ExternalPotential: CompuCell3D's ΔE from centroids" setup = [
    LibrarySetup,
] tags = [:potts, :library] begin
    # ΔE = λ·(c′_new − c_new) + λ·(c′_old − c_old), the centroids from the sites before
    # and after the copy (CompuCell3D's center-of-mass form)
    σ = one_cell((20, 16), 10)
    σ[13, 9] = 1                          # not symmetric about the centroid
    prob = PottsProblem(LibPotential(; name = :m), [ownership => σ, kind => [:A]], (0, 1))
    u = prob.u0
    lat = prob.lattice
    λ = (3.0, -2.0)
    function centroid(s, c)
        I = findall(==(c), s)
        return (sum(i[1] for i in I), sum(i[2] for i in I)) ./ length(I)
    end
    checked = 0
    for t in eachindex(σ), s in eachindex(σ)
        σ[t] == σ[s] && continue
        xt, xs = CorePotts.coordinates(lat, t), CorePotts.coordinates(lat, s)
        maximum(abs.(xt .- xs)) == 1 || continue
        prop = CorePotts.Proposal(t, s, xt, 1, σ[t], σ[s])
        after = copy(σ)
        after[t] = σ[s]
        cc3d = sum(
            sum(λ .* (centroid(after, c) .- centroid(σ, c)))
                for c in (σ[s], σ[t]) if c != 0;
            init = 0.0
        )
        @test prob.f.delta_H(u, prob.p, prop, PottsDynamics._host_ctx(prob)) ≈
            cc3d atol = 1.0e-9
        checked += 1
    end
    @test checked > 20
end

@testitem "library one-liners: short runs on both algorithms" setup = [
    LibrarySetup,
] tags = [:potts, :library] begin
    @testset "$(nameof(typeof(alg)))" for alg in ALGS
        σ, ks = three_cells()
        for M in (LibAdhesion, LibMotion, LibFreeze)
            prob = PottsProblem(
                M(; name = :m), [ownership => σ, kind => ks], (0, 10); seed = 3
            )
            u = last_state(prob, alg)
            @test all(>(0), u.cell.volume[1:3])
        end
        for dims in ((24, 24), (10, 10, 10))
            τ = zeros(Int32, dims)
            τ[ntuple(d -> 3:6, length(dims))...] .= 1
            prob = PottsProblem(
                LibAspherity(; name = :m, dims), [ownership => τ, kind => [:A]], (0, 10);
                seed = 3
            )
            @test last_state(prob, alg).cell.volume[1] > 0
        end
        # FreezeMotion: the B cell (2) keeps its sites; the others move
        op = [ownership => σ, kind => ks]
        prob = PottsProblem(LibFreeze(; name = :m), op, (0, 30); seed = 5)
        own = Array(last_state(prob, alg).ownership)
        @test (own .== 2) == (σ .== 2)
        @test (own .== 1) != (σ .== 1)
        # control: freezing only the gains, the B cell loses sites
        prob = PottsProblem(FlipFreeze(; name = :m), op, (0, 30); seed = 5)
        @test (Array(last_state(prob, alg).ownership) .== 2) != (σ .== 2)
        # FreezeMotion with `when`: B moves for 10 MCS, then keeps its sites
        prob = PottsProblem(LibFreezeLater(; name = :m), op, (0, 30); seed = 5)
        sol = solve(prob, alg; saveat = 10)
        B_at(t) = Array(sol.u[findfirst(≈(t), sol.t)].ownership) .== 2
        @test B_at(0) != B_at(10)
        @test B_at(10) == B_at(20) == B_at(30)
        # hexagonal lattice
        τ = zeros(Int32, 24, 24)
        τ[9:13, 9:13] .= 1
        op_hex = [ownership => τ, kind => [:A]]
        prob = PottsProblem(LibHex(; name = :m), op_hex, (0, 10); seed = 3)
        @test last_state(prob, alg).cell.volume[1] > 0
        # drift: ExternalPotential(λ > 0) toward x = 1, DirectedMotion((1, 0)) toward +x
        for (law, sgn) in ((:external, -1), (:directed, 1))
            τ = one_cell((60, 16), 30)
            prob = PottsProblem(
                LibDrift(; name = :m, law), [ownership => τ, kind => [:A]], (0, 100);
                seed = 7
            )
            Δx = centroid_x(Array(last_state(prob, alg).ownership)) - 30
            @test sgn * Δx > 10
        end
        # Haptotaxis: a cell on the edge of a substrate moves onto it
        τ = one_cell((30, 16), 15)
        fn0 = [x > 15 ? 1.0 : 0.0 for x in 1:30, y in 1:16]
        prob = PottsProblem(
            LibHaptotaxis(; name = :m), [ownership => τ, kind => [:A], :fn => fn0], (0, 60);
            seed = 9
        )
        own = Array(last_state(prob, alg).ownership)
        on = count(i -> own[i] == 1 && fn0[i] > 0, eachindex(own))
        @test on > 0.8 * count(==(1), own)
    end
end

@testitem "library one-liners on the device (Float32)" setup = [
    GpuSetup, LibrarySetup,
] tags = [:potts, :gpu, :device] begin
    # each helper's model runs on the device checkerboard; FreezeMotion keeps its oracle
    backend = PottsDevices.device_backend()
    dev(prob) = solve(prob, CheckerboardCPM(); backend, save_everystep = false).u[end]
    σ, ks = three_cells()
    for M in (LibAdhesion, LibMotion, LibFreeze)
        prob = PottsProblem(
            M(; name = :m), [ownership => σ, kind => ks], (0, 10); seed = 3, T = Float32
        )
        u = dev(prob)
        @test all(>(0), Array(u.cell.volume)[1:3])
        M === LibFreeze && @test (Array(u.ownership) .== 2) == (σ .== 2)
    end
    τ = zeros(Int32, 24, 24)
    τ[3:6, 3:6] .= 1
    prob = PottsProblem(
        LibAspherity(; name = :m), [ownership => τ, kind => [:A]], (0, 10); seed = 3,
        T = Float32
    )
    @test Array(dev(prob).cell.volume)[1] > 0
    τ = one_cell((30, 16), 15)
    fn0 = Float32[x > 15 ? 1 : 0 for x in 1:30, y in 1:16]
    prob = PottsProblem(
        LibHaptotaxis(; name = :m), [ownership => τ, kind => [:A], :fn => fn0], (0, 60);
        seed = 9, T = Float32
    )
    own = Array(dev(prob).ownership)
    @test count(i -> own[i] == 1 && fn0[i] > 0, eachindex(own)) > 0.8 * count(==(1), own)
end

@testitem "Aspherity: the old name `AspherityConstraint` is refused with the new name \
    (D-394)" tags = [:potts, :library] begin
    using PottsDynamics
    function build_err(term)
        mod = Module(:AspherityRename)
        Core.eval(mod, :(using PottsDynamics))
        ex = quote
            @potts_model AsRn begin
                @kinds medium A
                @lattice Lattice((16, 16); neighborhood = NeighborOrder(2))
                @energy begin
                    cells(A) => (volume - 20.0)^2
                    $term
                end
                @sweep Metropolis(; temperature = 4.0)
            end
            AsRn(; name = :m)
        end
        return try
            Core.eval(mod, ex)
            "built"
        catch err
            while err isa LoadError
                err = err.error
            end
            sprint(showerror, err)
        end
    end
    @test build_err(:(Aspherity(A; target = 1.2, strength = 0.5))) == "built"
    e = build_err(:(AspherityConstraint(A; target = 1.2, strength = 0.5)))
    @test occursin("`AspherityConstraint`", e) && occursin("`Aspherity(", e) &&
        !occursin("UndefVarError", e) || (println(e); false)
end
