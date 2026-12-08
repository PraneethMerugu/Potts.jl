# A sibling of the 08b nutrient shift (FBCA, Fortuna et al. 2022 p.287; ROADMAP W3.2 G8),
# built from public primitives only: when a copy lands on a site, the site's nutrient goes
# in equal parts to the empty sites around it, an `@on_copy` neighbor write. Here on a
# hexagonal lattice over the target's shell and on a cubic lattice over `Moore(1)`, where
# the 2D square tests do not reach. The shift conserves the total on `SequentialCPM` and
# `CheckerboardCPM`, and the model passes the ΔH self-check.

@testsetup module NeighborWriteSiblingSetup
include(joinpath(@__DIR__, "shared", "common.jl"))
include(joinpath(@__DIR__, "shared", "selfcheck.jl"))
using StableRNGs: StableRNG

@potts_model HexNutrientShift begin
    @kinds medium cell
    @parameters begin
        λ = 2.0
        V₀ = 14.0
        T = 6.0
        J[kind, kind] = [0 8; 8 2]
    end
    @variables O2(site) = 0.0
    @lattice Lattice((30, 30); geometry = Hexagonal(), neighborhood = Hex(1))
    @energy begin
        cells(cell) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @on_copy begin
        (
            O2[n] += O2[target] / max(count(owner[m] == 0 for m in shell(target)), 1)
                for n in shell(target) if owner[n] == 0
        )
        O2[target] ~ ifelse(count(owner[m] == 0 for m in shell(target)) > 0, 0.0, O2[target])
    end
    @sweep Metropolis(; temperature = T)
end

@potts_model CubeNutrientShift begin
    @kinds medium cell
    @parameters begin
        λ = 2.0
        V₀ = 30.0
        T = 8.0
        J[kind, kind] = [0 8; 8 2]
    end
    @variables O2(site) = 0.0
    @lattice Lattice((16, 16, 16); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(cell) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @on_copy begin
        (
            O2[n] += O2[target] / max(count(owner[m] == 0 for m in Moore(1)(target)), 1)
                for n in Moore(1)(target) if owner[n] == 0
        )
        O2[target] ~ ifelse(
            count(owner[m] == 0 for m in Moore(1)(target)) > 0, 0.0, O2[target]
        )
    end
    @sweep Metropolis(; temperature = T)
end

function nws_state(dims, side, rng)
    σ = zeros(Int32, dims)
    id = 0
    for c in CartesianIndices(ntuple(d -> 3:(side + 4):(dims[d] - side - 1), length(dims)))
        id += 1
        σ[ntuple(d -> c[d]:(c[d] + side - 1), length(dims))...] .= id
    end
    return [ownership => σ, kind => fill(:cell, id), :O2 => rand(rng, dims...)]
end

# The shift by hand on `O2` after the ownership write `σ`, over the offsets `offs` from the
# target `t`; `div` is the divisor's offset (1 loses a part: the negative control)
function nws_oracle!(O2, σ, lat, offs, t; div = 0)
    x = CorePotts.coordinates(lat, t)
    ns = Int[]
    for o in offs
        ins, y = CorePotts.shift(lat, x, o)
        ins && push!(ns, CorePotts.linear_index(lat, y))
    end
    free = filter(n -> σ[n] == 0, ns)
    for n in free
        O2[n] += O2[t] / (max(length(free), 1) + div)
    end
    isempty(free) || (O2[t] = 0.0)
    return O2
end

# `n` single copies from a short run: (state before the copy, proposal)
function nws_proposals(prob, sol, rng; n = 400)
    lat = prob.lattice
    offs = CorePotts.shell_offsets(lat)
    out = Tuple{Any, Any}[]
    for u in sol.u, _ in 1:n
        t = rand(rng, 1:length(u.ownership))
        x = CorePotts.coordinates(lat, t)
        d = rand(rng, 1:length(offs))
        ins, y = CorePotts.shift(lat, x, offs[d])
        ins || continue
        s = CorePotts.linear_index(lat, y)
        u.ownership[t] == u.ownership[s] && continue
        push!(out, (u, CorePotts.Proposal(t, s, x, d, u.ownership[t], u.ownership[s])))
    end
    return out
end

include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "neighbor-write sibling: hexagonal and cubic nutrient shifts" setup = [
    NeighborWriteSiblingSetup,
] tags = [:pottsmodels, :core] begin
    @testset "nutrient shift: $name, $alg" for (name, model, dims, side) in (
                ("hexagonal", HexNutrientShift, (30, 30), 3),
                ("cubic", CubeNutrientShift, (16, 16, 16), 3),
            ),
            alg in (SequentialCPM(), CheckerboardCPM())

        sys = mtkcompile(model(; name = :s))
        prob = PottsProblem(sys, nws_state(dims, side, StableRNG(1)), (0, 20))
        # one write radius: the shell or `Moore(1)` around the target
        @test prob.f.footprint.write == 1
        @test selfcheck(prob) < 1.0e-9
        sol = solve(prob, alg)
        u0, u = sol.u[1], sol.u[end]
        @test sol.stats.accepted > 100
        @test sum(u.site.O2) ≈ sum(u0.site.O2) rtol = 1.0e-12
        @test u.site.O2 != u0.site.O2
    end
end

@testitem "neighbor-write sibling: each hexagonal copy matches a Julia oracle" setup = [
    NeighborWriteSiblingSetup,
] tags = [:pottsmodels, :core] begin
    sys = mtkcompile(HexNutrientShift(; name = :s))
    prob = PottsProblem(sys, nws_state((30, 30), 3, StableRNG(2)), (0, 10))
    sol = solve(prob, SequentialCPM(); saveat = [0, 5, 10])
    lat = prob.lattice
    ctx = (; lattice = lat, contact = prob.contact, prob.relations...)
    hex = CorePotts.shell_offsets(lat)
    @test length(hex) == 6
    # the 8 offsets of a square Moore(1) ring: the wrong geometry on this lattice
    square = [Int32.((i, j)) for i in -1:1 for j in -1:1 if (i, j) != (0, 0)]
    worst, leak, wrong, shifted = 0.0, 0.0, 0.0, 0
    for (u, prop) in nws_proposals(prob, sol, StableRNG(3))
        a = deepcopy(u)
        a.ownership[prop.target] = prop.new
        O2, σ, t = a.site.O2, a.ownership, prop.target
        want = nws_oracle!(copy(O2), σ, lat, hex, t)
        # negative controls: a divisor one too large, and the square ring's offsets
        bad = nws_oracle!(copy(O2), σ, lat, hex, t; div = 1)
        leak = max(leak, maximum(abs, bad .- want))
        wrong = max(wrong, maximum(abs, nws_oracle!(copy(O2), σ, lat, square, t) .- want))
        prob.f.commit!(a, prob.p, prop, ctx)
        worst = max(worst, maximum(abs, a.site.O2 .- want))
        shifted += a.site.O2[t] == 0
    end
    @test worst < 1.0e-12
    @test shifted > 50
    @test leak > 1.0e-3 && wrong > 1.0e-3
end
