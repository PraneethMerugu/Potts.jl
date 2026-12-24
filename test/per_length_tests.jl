# Per-length contact and surface normalization (AUTHORING §12.1, issue #176):
# `contacts(…; per_length = true)` and `surface(; per_length = true)` divide by the
# relation's per-length constant (Magno, Grieneisen & Marée 2015). The oracle is the same
# model with the constants divided out by hand, from their closed forms.

@testsetup module PerLengthSetup
using PottsDynamics, Test
using PottsDynamics: CorePotts

# closed forms on the square lattice: (2/π) Σ ‖o‖ over half the offsets
const C1 = 4 / π                    # NeighborOrder(1)
const C2 = 4 * (1 + sqrt(2)) / π    # NeighborOrder(2)

@potts_model PLNormalized begin
    @kinds medium A
    @lattice Lattice((12, 12); boundary = Closed(), neighborhood = NeighborOrder(2))
    @neighborhoods near = NeighborOrder(1)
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
    @neighborhoods near = NeighborOrder(1)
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
    @neighborhoods near = NeighborOrder(1)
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

# every first-shell copy of state `u` (target t takes source s's owner)
function pl_props(prob, u)
    lat = prob.lattice
    vn = CorePotts.relation(VonNeumann(1), lat)
    σ = Array(u.ownership)
    out = CorePotts.Proposal{ndims(σ)}[]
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
# H agrees with the hand-scaled problem, and so does ΔH of every first-shell copy
function pl_agree(pn, ph)
    u = pn.u0
    props = pl_props(pn, u)
    isempty(props) && return false
    isapprox(total_energy(pn), total_energy(ph); rtol = 1.0e-12) || return false
    return maximum(
        abs(energy_change(pn, u, p) - energy_change(ph, ph.u0, p)) for p in props
    ) < 1.0e-9
end

# hexagonal, order 1: (2/√3)(2/π)·3 = 4√3/π (Morpheus 2.206)
const H1 = 4 * sqrt(3) / π

@potts_model PLHex begin
    @kinds medium A
    @lattice Lattice(
        (12, 12); boundary = Closed(), geometry = Hexagonal(),
        neighborhood = NeighborOrder(1)
    )
    @energy begin
        contacts(; per_length = true) => 2.0
        cells(A) => 0.3 * (surface(; per_length = true) - 6.0)^2
        cells(A) => (volume - 9.0)^2
    end
    @sweep Metropolis(; temperature = 1.0)
end

@potts_model PLHexByHand begin
    @kinds medium A
    @lattice Lattice(
        (12, 12); boundary = Closed(), geometry = Hexagonal(),
        neighborhood = NeighborOrder(1)
    )
    @energy begin
        contacts => 2.0 / H1
        cells(A) => 0.3 * (surface / H1 - 6.0)^2
        cells(A) => (volume - 9.0)^2
    end
    @sweep Metropolis(; temperature = 1.0)
end

# cubic: order 1 is 3/2 pairs per unit area, order 2 adds 12 · √2 / 4
const K1 = 1.5
const K2 = 1.5 + 3 * sqrt(2)

@potts_model PL3D begin
    @kinds medium A
    @lattice Lattice((7, 7, 7); boundary = Closed(), neighborhood = NeighborOrder(2))
    @neighborhoods near = NeighborOrder(1)
    @energy begin
        contacts(; per_length = true) => 2.0
        contacts(near; per_length = true) => 0.5
        cells(A) => 0.3 * (surface(; per_length = true) - 12.0)^2
        cells(A) => (volume - 8.0)^2
    end
    @sweep Metropolis(; temperature = 1.0)
end

@potts_model PL3DByHand begin
    @kinds medium A
    @lattice Lattice((7, 7, 7); boundary = Closed(), neighborhood = NeighborOrder(2))
    @neighborhoods near = NeighborOrder(1)
    @energy begin
        contacts => 2.0 / K2
        contacts(near) => 0.5 / K1
        cells(A) => 0.3 * (surface / K2 - 12.0)^2
        cells(A) => (volume - 8.0)^2
    end
    @sweep Metropolis(; temperature = 1.0)
end

function pl_state3()
    σ = zeros(Int32, 7, 7, 7)
    σ[2:3, 2:3, 2:3] .= 1
    σ[2:3, 4:5, 2:3] .= 2
    σ[5:6, 3:4, 4:6] .= 3
    return σ
end

# the problem of a model whose sections are `body`, in a fresh module; `spacing` is
# spliced into the lattice
function pl_eval_model(body::Expr; spacing = nothing)
    m = Module()
    Core.eval(m, :(using PottsDynamics))
    sp = spacing === nothing ? () : (Expr(:kw, :spacing, spacing),)
    lat = :(
        Lattice((12, 12); boundary = Closed(), neighborhood = NeighborOrder(2), $(sp...))
    )
    return Core.eval(
        m, quote
            @potts_model PLE begin
                @kinds medium A
                @variables x(cell) = 0.0
                @neighborhoods vn = VonNeumann(1)
                @lattice $lat
                $body
                @sweep Metropolis(; temperature = 1.0)
            end
            PLE(; name = :e)
        end
    )
end

# the error that `f()` throws, unwrapping `LoadError`s
function pl_error(f)
    try
        f()
    catch e
        while e isa LoadError
            e = e.error
        end
        return e
    end
    return nothing
end
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "per_length scale: closed forms of the Magno constants" tags = [
    :potts, :per_length,
] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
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
        # refusals: a weighted relation, an asymmetric one, a 1D lattice (D-292: the
        # type and one token)
        w = Weighted(Moore(1), o -> 1 / sqrt(sum(abs2, o)))
        msg(f) = try
            f()
            ""
        catch e
            e isa ArgumentError ? e.msg : "not an ArgumentError: $e"
        end
        @test occursin("unweighted", msg(() -> s(w)))
        @test occursin(
            "unweighted", msg(() -> CorePotts.per_length_scale(relation(w, sq), sq))
        )
        @test occursin("symmetric", msg(() -> s(Stencil([(1, 0)]))))
        @test occursin("1D", msg(() -> s(VonNeumann(1), Lattice((16,)))))
    end
end

@testitem "per_length scale: Morpheus's tables, orders 1–8" tags = [
    :potts, :per_length,
] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
    @testset "per_length scale: Morpheus's tables, orders 1–8" begin
        # `CPMShape::BoundaryLengthScaling`, Morpheus core/cpm_shape.cpp on branch `main`
        # (AUTHORING §12.9); printed to 4 significant figures, matched within 0.042 %
        tables = (
            (
                Lattice((24, 24)),
                [1.273, 3.074, 5.62, 11.31, 14.92, 18.74, 26.79, 35.97],
            ),
            (
                Lattice((24, 24); geometry = Hexagonal()),
                [2.206, 6.025, 10.44, 22.11, 28.72, 36.36, 52.26, 61.09],
            ),
            (
                Lattice((12, 12, 12)),
                [1.5, 5.742, 9.206, 12.21, 25.62, 40.32, 48.8, 71.3],
            ),
        )
        for (lat, want) in tables
            got = [CorePotts.per_length_scale(NeighborOrder(k), lat) for k in 1:8]
            @test all(isapprox.(got, want; rtol = 5.0e-4))
        end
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
            @neighborhoods wd = Weighted(Moore(1), o -> 1 / sqrt(sum(abs2, o)))
            @energy contacts(wd; per_length = true) => 1.0
            @sweep Metropolis(; temperature = 1.0)
        end
        err = try
            mtkcompile(PLWeighted(; name = :w))
            nothing
        catch e
            e
        end
        @test err isa PottsDynamics.PottsCompileError
        @test occursin("per_length", sprint(showerror, err))
        # a 1D lattice has no boundary length for surface
        @potts_model PLLine begin
            @kinds medium A
            @lattice Lattice((40,); boundary = Closed())
            @energy cells(A) => (surface(; per_length = true) - 2.0)^2
            @sweep Metropolis(; temperature = 1.0)
        end
        @test_throws PottsDynamics.PottsCompileError mtkcompile(PLLine(; name = :l))
        @test_throws ArgumentError PottsDynamics._surface(1, 2)
        # a pair count has no per-length form, keyword-only or with a relation
        for iter in (:(contacts(; per_length = true)), :(contacts(vn; per_length = true)))
            for body in (
                    :(@after_mcs x ~ count(true for _ in $iter)),
                    :(@energy cells(A) => count(true for _ in $iter)),
                )
                err = pl_error(() -> pl_eval_model(body))
                @test err isa ArgumentError
                @test occursin("per_length", sprint(showerror, err))
            end
        end
        # an unknown keyword or a non-literal `per_length`
        for body in (
                :(@energy contacts(; per_lenght = true) => 1.0),
                :(@energy contacts(vn; per_length = 1) => 1.0),
                :(@energy cells(A) => surface(; scale = true)),
                :(@energy cells(A) => surface(; per_length = :yes)),
            )
            err = pl_error(() -> pl_eval_model(body))
            @test err isa ArgumentError
            @test occursin("per_length", sprint(showerror, err))
        end
    end
end

@testitem "per_length = true on hexagonal and 3D lattices" setup = [PerLengthSetup] tags = [
    :potts, :per_length,
] begin
    @testset "per_length = true on hexagonal and 3D lattices" begin
        σ = zeros(Int32, 12, 12)
        σ[3:5, 3:5] .= 1
        σ[3:5, 7:9] .= 2
        σ[8:10, 4:6] .= 3
        @test pl_agree(pl_problem(PLHex, σ), pl_problem(PLHexByHand, σ))
        σ3 = pl_state3()
        @test pl_agree(pl_problem(PL3D, σ3), pl_problem(PL3DByHand, σ3))
    end
end

@testitem "per_length = true under CheckerboardCPM in Float32" setup = [
    PerLengthSetup,
] tags = [:potts, :per_length] begin
    @testset "per_length = true under CheckerboardCPM in Float32" begin
        σ = pl_state()
        probs = [
            PottsProblem(M(; name = :m), [ownership => σ], (0, 20); T = Float32, seed = 3)
                for M in (PLNormalized, PLByHand)
        ]
        @test all(p -> total_energy(p) isa Float32, probs)
        @test isapprox(total_energy(probs[1]), total_energy(probs[2]); rtol = 1.0e-5)
        sols = [solve(p, CheckerboardCPM()) for p in probs]
        @test all(PottsDynamics.SciMLBase.successful_retcode, sols)
        # the constants fold to the same Float32 model: one seed, one trajectory
        @test Array(sols[1].u[end].ownership) == Array(sols[2].u[end].ownership)
    end
end

@testitem "per_length = true and @lattice spacing" setup = [PerLengthSetup] tags = [
    :potts, :per_length,
] begin
    @testset "per_length = true and @lattice spacing" begin
        body = :(
            @energy begin
                contacts(; per_length = true) => 2.0
                cells(A) => 0.3 * (surface(; per_length = true) - 6.0)^2
            end
        )
        # isotropic spacing: lengths stay in lattice units, as `surface` counts pairs
        σ = pl_state()
        H(m) = total_energy(PottsProblem(m, [ownership => σ], (0, 1)))
        @test H(pl_eval_model(body; spacing = :((2.0, 2.0)))) ≈ H(pl_eval_model(body))
        # anisotropic spacing has no single lattice-unit length: refused (D-292)
        err = pl_error(() -> mtkcompile(pl_eval_model(body; spacing = :((1.0, 3.0)))))
        @test err isa PottsDynamics.PottsCompileError
        @test occursin("isotropic", sprint(showerror, err))
    end
end
