# Per-length contact and surface normalization (AUTHORING §12.1, issue #176):
# `contacts(…; per_length = true)` and `surface(; per_length = true)` divide by the
# relation's per-length constant (Magno, Grieneisen & Marée 2015). The oracle is the same
# model with the constants divided out by hand, from their closed forms.

@testsetup module PerLengthSetup
using Potts, Test
using Potts: CorePotts

# closed forms on the square lattice: (2/π) Σ ‖o‖ over half the offsets
const C1 = 4 / π                    # NeighborOrder(1)
const C2 = 4 * (1 + sqrt(2)) / π    # NeighborOrder(2)

@potts_model PLNormalized begin
    @kinds medium A
    @lattice Lattice((12, 12); boundary = Closed(), neighborhood = NeighborOrder(2))
    @relations near = NeighborOrder(1)
    @energy begin
        contacts(; per_length = true) => 2.0
        contacts(near; per_length = true) => 0.5
        cells(A) => 0.3 * (surface(; per_length = true) - 6.0)^2
        cells(A) => (volume - 9.0)^2
    end
    @sweep Metropolis(; temperature = 1.0)
end

# the same model with the constants divided out by hand
@potts_model PLByHand begin
    @kinds medium A
    @lattice Lattice((12, 12); boundary = Closed(), neighborhood = NeighborOrder(2))
    @relations near = NeighborOrder(1)
    @energy begin
        contacts => 2.0 / C2
        contacts(near) => 0.5 / C1
        cells(A) => 0.3 * (surface / C2 - 6.0)^2
        cells(A) => (volume - 9.0)^2
    end
    @sweep Metropolis(; temperature = 1.0)
end

# negative control: no normalization
@potts_model PLRaw begin
    @kinds medium A
    @lattice Lattice((12, 12); boundary = Closed(), neighborhood = NeighborOrder(2))
    @relations near = NeighborOrder(1)
    @energy begin
        contacts => 2.0
        contacts(near) => 0.5
        cells(A) => 0.3 * (surface - 6.0)^2
        cells(A) => (volume - 9.0)^2
    end
    @sweep Metropolis(; temperature = 1.0)
end

function pl_state()
    σ = zeros(Int32, 12, 12)
    σ[3:5, 3:5] .= 1
    σ[3:5, 6:8] .= 2
    σ[8:10, 4:7] .= 3
    return σ
end

pl_problem(M, σ) = PottsProblem(M(; name = :m), [ownership => σ], (0, 1))

# every NeighborOrder(1) copy of state `u` (target t takes source s's owner)
function pl_props(prob, u)
    lat = prob.lattice
    vn = CorePotts.relation(VonNeumann(1), lat)
    σ = Array(u.ownership)
    out = CorePotts.Proposal{2}[]
    for t in eachindex(σ)
        x = CorePotts.coordinates(lat, t)
        for kk in 1:length(vn)
            ins, y = CorePotts.shift(lat, x, vn.offsets[kk])
            ins || continue
            s = CorePotts.linear_index(lat, y)
            σ[t] == σ[s] && continue
            push!(out, CorePotts.Proposal(t, s, x, 1, σ[t], σ[s]))
        end
    end
    return out
end
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "per_length scale: closed forms of the Magno constants" tags = [
    :potts, :per_length,
] begin
    using Potts
    using Potts: CorePotts
    @testset "per_length scale: closed forms of the Magno constants" begin
        sq = Lattice((16, 16))
        s(spec, l = sq) = CorePotts.per_length_scale(spec, l)
        # AUTHORING §12.1 / morpheus-gaps §2: square orders 1–4
        @test round.(s.(NeighborOrder.(1:4)); digits = 3) == [1.273, 3.074, 5.62, 11.314]
        @test s(VonNeumann(1)) ≈ 4 / π && s(Moore(1)) ≈ 4 * (1 + sqrt(2)) / π
        # the zero offset adds nothing
        @test s(NeighborOrder(2; include_self = true)) ≈ s(NeighborOrder(2))
        # 3D: ⟨|cos θ|⟩ = 1/2 on the sphere; order 1 is 3 pairs per unit area
        @test s(NeighborOrder(1), Lattice((8, 8, 8))) ≈ 1.5
        @test s(NeighborOrder(2), Lattice((8, 8, 8))) ≈ 1.5 + 3 * sqrt(2)
        # hex (unit spacing, density 2/√3): order 1 is 3 unit pairs
        hx = Lattice((16, 16); geometry = Hexagonal())
        @test s(Hex(1), hx) ≈ (2 / sqrt(3)) * (2 / π) * 3
        # a resolved relation gives the same value as its spec
        @test CorePotts.per_length_scale(relation(NeighborOrder(3), sq), sq) ≈
            s(NeighborOrder(3))
        # refusals: a weighted relation, an asymmetric one, a 1D lattice
        w = Weighted(Moore(1), o -> 1 / sqrt(sum(abs2, o)))
        @test_throws ArgumentError s(w)
        @test_throws ArgumentError CorePotts.per_length_scale(relation(w, sq), sq)
        @test_throws ArgumentError s(Stencil([(1, 0)]))
        @test_throws ArgumentError s(VonNeumann(1), Lattice((16,)))
    end
end

@testitem "contacts and surface with per_length = true" setup = [PerLengthSetup] tags = [
    :potts, :per_length,
] begin
    @testset "contacts and surface with per_length = true" begin
        σ = pl_state()
        pn, ph, pr = (pl_problem(M, σ) for M in (PLNormalized, PLByHand, PLRaw))
        Hn, Hh, Hr = total_energy(pn), total_energy(ph), total_energy(pr)
        @test Hn ≈ Hh rtol = 1.0e-12
        # negative control: the raw model differs
        @test !isapprox(Hn, Hr; rtol = 1.0e-3)
        # ΔH of every copy agrees with the hand-scaled model and with H(a) − H(u)
        u = pn.u0
        props = pl_props(pn, u)
        @test !isempty(props)
        @test maximum(
            abs(energy_change(pn, u, p) - energy_change(ph, ph.u0, p)) for p in props
        ) < 1.0e-9
        @test any(
            abs(energy_change(pn, u, p) - energy_change(pr, pr.u0, p)) > 1.0e-3
                for p in props
        )
    end
end

@testitem "per_length = true refusals" setup = [PerLengthSetup] tags = [
    :potts, :per_length,
] begin
    @testset "per_length = true refusals" begin
        # a weighted contact relation has no single per-length constant
        @potts_model PLWeighted begin
            @kinds medium A
            @lattice Lattice((12, 12); boundary = Closed())
            @relations wd = Weighted(Moore(1), o -> 1 / sqrt(sum(abs2, o)))
            @energy contacts(wd; per_length = true) => 1.0
            @sweep Metropolis(; temperature = 1.0)
        end
        err = try
            mtkcompile(PLWeighted(; name = :w))
            nothing
        catch e
            e
        end
        @test err isa Potts.PottsCompileError
        @test occursin("per_length", sprint(showerror, err))
        # a 1D lattice has no boundary length for surface
        @potts_model PLLine begin
            @kinds medium A
            @lattice Lattice((40,); boundary = Closed())
            @energy cells(A) => (surface(; per_length = true) - 2.0)^2
            @sweep Metropolis(; temperature = 1.0)
        end
        @test_throws Potts.PottsCompileError mtkcompile(PLLine(; name = :l))
        @test_throws ArgumentError Potts._surface(1, 2)
    end
end
