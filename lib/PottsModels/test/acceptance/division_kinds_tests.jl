# cell division and cluster division in one model, per
# rule domain.

@testsetup module DivisionKindsSetup
include(joinpath(@__DIR__, "..", "shared", "common.jl"))
include(joinpath(@__DIR__, "..", "shared", "selfcheck.jl"))
using PottsDynamics: CorePotts
@potts_model MixedDivision begin
    @kinds medium cytoplasm nucleus free
    @parameters begin
        J[kind, kind] = [0 16 16 16; 16 14 30 16; 16 30 14 16; 16 16 16 14]
        Jint = 2.0
        V₀[kind] = [0.0, 48.0, 16.0, 25.0]
        λ = 1.0
        λc = 1.0
        Vc = 64.0
        T = 10.0
    end
    @variables mass(cell) = 2.0
    @lattice Lattice((40, 30); neighborhood = Moore(1))
    @energy begin
        cells => λ * (volume - V₀[kind])^2
        contacts =>
            ifelse(cluster[owner] == cluster[neighbor_owner], Jint, J[kind, neighbor_kind])
        clusters(cytoplasm) => λc * (cluster_volume - Vc)^2
    end
    @constraint no_extinction
    @divide clusters(cytoplasm) when = (mcs == 2) && (cluster_volume >= 56), normal = (
            1.0, 0.0,
        ),
        mass => Halve()
    @divide cells(free) when = (mcs == 2) && (volume >= 12), normal = (0.0, 1.0),
        mass => Halve()
    @sweep Metropolis(; temperature = T)
end
# nine 8×8 cytoplasm/nucleus clusters in 30×30, three free 5×5 cells in rows 32:36
function mixed_division_state()
    σ = zeros(Int32, 40, 30)
    n = 0
    for i in 1:10:21, j in 1:10:21
        n += 1
        σ[i:(i + 7), j:(j + 7)] .= n
    end
    for c in 1:n
        lo = minimum(findall(==(c), σ))
        σ[(lo[1] + 2):(lo[1] + 5), (lo[2] + 2):(lo[2] + 5)] .= n + c
    end
    for (k, j) in enumerate((2, 12, 22))
        σ[32:36, j:(j + 4)] .= 2n + k
    end
    kinds = vcat(fill(:cytoplasm, n), fill(:nucleus, n), fill(:free, 3))
    return σ, kinds, vcat(1:n, 1:n, (2n + 1):(2n + 3))
end
include(joinpath(@__DIR__, "..", "shared", "export_visible.jl"))
end

@testitem "division kinds: cell and cluster division in one model" setup = [
    DivisionKindsSetup,
] tags = [
    :pottsmodels, :acceptance,
] begin
    @testset "division kinds: cell and cluster division in one model" begin
        σ, kinds, groups = mixed_division_state()
        prob = PottsProblem(
            MixedDivision(; name = :mixed),
            [ownership => σ, kind => kinds, cluster => groups], (0, 4)
        )
        @test selfcheck(remake(prob; tspan = (0, 1))) < 1.0e-9
        for alg in (
                SequentialCPM(; proposal = Moore(1)), CheckerboardCPM(;
                    proposal = Moore(1)
                ),
            )
            v = solve(prob, alg).u[end]
            live = findall(>(0), Array(v.cell.volume))
            kd = Array(v.cell.kind)
            cl = Array(v.cell.cluster)
            free = filter(c -> kd[c] == 3, live)
            members = filter(c -> kd[c] != 3, live)
            roots = unique(cl[members])
            # every cluster divided as a unit
            @test length(roots) == 18
            @test all(r -> sort(kd[filter(c -> cl[c] == r, members)]) == [1, 2], roots)
            # every free cell divided alone
            @test length(free) == 6
            # free daughters are singletons
            @test all(c -> cl[c] == c, free)
            # every divided cell split its mass
            @test sort(Array(v.cell.mass)[live]) == fill(1.0, 42)
            # trackers stay exact through both kinds of division
            @test Array(v.cell.cluster_volume) ==
                CorePotts.recompute_cluster_volume(Array(v.ownership), cl)
        end
    end
end

@testitem "division kinds: one kind cannot be divided by both a cell rule and a cluster \
    rule" setup = [DivisionKindsSetup] tags = [
    :pottsmodels, :acceptance,
] begin
    @testset "division kinds: one kind cannot be divided by both a cell rule and a \
        cluster rule" begin
        base = MixedDivision(; name = :m)
        @test_throws PottsDynamics.PottsCompileError mtkcompile(
            PottsDynamics.PottsSystem(;
                name = :x, kinds = [:medium, :ka],
                lattice = PottsDynamics.lattice_spec((8, 8)),
                sweep = PottsDynamics.sweep_spec(:metropolis; temperature = 1.0),
                divisions = [
                    PottsDynamics.divide(PottsDynamics.cells(1); when = PottsDynamics.B.volume > 1),
                    PottsDynamics.divide(PottsDynamics.clusters(1); when = PottsDynamics.B.volume > 1),
                ]
            )
        )
        @test mtkcompile(base) isa PottsDynamics.CompiledPottsSystem
    end
end
