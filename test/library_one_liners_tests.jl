# The library one-liners of AUTHORING §12.1-12.2 (issue #216): `HomophilicAdhesion`,
# `HeterophilicAdhesion`, `AdditiveAdhesion`, `AspherityConstraint`, `DirectedMotion`,
# `ExternalPotential`, `Haptotaxis` and `FreezeMotion`. Each is sugar: a model written with
# it generates the same code as the model written by hand (and a sign-flipped hand model
# does not, the control).
# The oracles are independent: the contact energy summed by hand over the pairs, the
# CompuCell3D ΔE = λ·(Δc_new + Δc_old) from centroids computed before and after a copy, and
# the sites of a frozen cell, which never change.

@testsetup module LibrarySetup
using Potts, Test
using Potts: CorePotts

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

# ---- aspherity -----------------------------------------------------------------------

@potts_model LibAspherity begin
    @structural_parameters dims = (24, 24)
    @kinds medium A
    @lattice Lattice(dims; neighborhood = NeighborOrder(2))
    @energy begin
        cells(A) => (volume - 20.0)^2
        AspherityConstraint(A; target = 1.2, strength = 0.5)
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

# ---- centroid drives -----------------------------------------------------------------

@potts_model LibMotion begin
    @kinds medium A B
    @parameters begin
        μ = 20.0
        λx = 5.0
    end
    @variables p(cell)[1:2] = [1.0, 0.0]
    @lattice Lattice((24, 24); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(A, B) => (volume - 16.0)^2
        contacts => 4.0
    end
    @drive begin
        DirectedMotion(p; strength = μ)
        DirectedMotion((0.0, 1.0); strength = μ, kinds = (B,))
        ExternalPotential((λx, 0.0); kinds = (A,))
    end
    @sweep Metropolis(; temperature = 6.0)
end
@potts_model HandMotion begin
    @kinds medium A B
    @parameters begin
        μ = 20.0
        λx = 5.0
    end
    @variables p(cell)[1:2] = [1.0, 0.0]
    @lattice Lattice((24, 24); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(A, B) => (volume - 16.0)^2
        contacts => 4.0
    end
    @drive begin
        copy => -μ * (dot(p[new], displacement(new)) + dot(p[old], displacement(old)))
        copy => -μ * (
            ifelse(kind[new] == B, dot([0.0, 1.0], displacement(new)), 0.0) +
                ifelse(kind[old] == B, dot([0.0, 1.0], displacement(old)), 0.0)
        )
        copy => ifelse(kind[new] == A, dot([λx, 0.0], displacement(new)), 0.0) +
            ifelse(kind[old] == A, dot([λx, 0.0], displacement(old)), 0.0)
    end
    @sweep Metropolis(; temperature = 6.0)
end
# control: the external potential with Authoring's old sign (−λ)
@potts_model FlipMotion begin
    @kinds medium A B
    @parameters begin
        μ = 20.0
        λx = 5.0
    end
    @variables p(cell)[1:2] = [1.0, 0.0]
    @lattice Lattice((24, 24); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(A, B) => (volume - 16.0)^2
        contacts => 4.0
    end
    @drive begin
        copy => -μ * (dot(p[new], displacement(new)) + dot(p[old], displacement(old)))
        copy => -μ * (
            ifelse(kind[new] == B, dot([0.0, 1.0], displacement(new)), 0.0) +
                ifelse(kind[old] == B, dot([0.0, 1.0], displacement(old)), 0.0)
        )
        copy => -ifelse(kind[new] == A, dot([λx, 0.0], displacement(new)), 0.0) -
            ifelse(kind[old] == A, dot([λx, 0.0], displacement(old)), 0.0)
    end
    @sweep Metropolis(; temperature = 6.0)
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

# refused: three components on a 2D lattice; `AspherityConstraint` before `@lattice`
@potts_model LibBadLength begin
    @kinds medium A
    @lattice Lattice((8, 8))
    @energy cells(A) => (volume - 9.0)^2
    @drive ExternalPotential((1.0, 0.0, 0.0))
    @sweep Metropolis(; temperature = 1.0)
end
@potts_model LibEarlyAspherity begin
    @kinds medium A
    @energy AspherityConstraint(A; target = 1.0)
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
    @testset "AspherityConstraint (2D and 3D)" begin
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
    @test_throws "nothing" Potts.DSL.Haptotaxis(
        1.0; strength = 1.0, protrusion = false, retraction = false
    )
    @test_throws "every cell" Potts.DSL.FreezeMotion()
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
    cad = only(filter(v -> Potts.info(v).name === :cad, Potts.declared_variables(sys)))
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
        @test prob.f.delta_H(u, prob.p, prop, Potts._host_ctx(prob)) ≈ cc3d atol = 1.0e-9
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
