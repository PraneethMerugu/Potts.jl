# Batched device ensembles (`EnsembleBatched`, D-408) on symbolic models: 16 replicas of
# 40 MCS against solo runs of the same replicas. Graner–Glazier without a volume term is
# order-independent, so every replica equals its solo run bitwise; the volume- and
# cluster-coupled models (Graner–Glazier, compartments, WortelAct with its batched Act
# `SitePhase`) by their invariants, their mean acceptance and at least 2 replicas bitwise
# (D-370: device runs of such a model are not repeatable; two solo runs of a λ = 1 model
# agreed in 12 of 16 replicas, `lib/CorePotts/test/gpu_ensemble_tests.jl`). The Zajac
# term (coupled contact pairs) by its store against a rebuild and by its acceptance rate
# against solo runs.

@testitem "EnsembleBatched on the device: symbolic models against solo runs" setup = [
    GpuSetup,
] tags = [:potts, :gpu, :device] begin
    using PottsModels: GranerGlazier, WortelAct, graner_glazier_state
    using Statistics: mean, std
    using SciMLBase: ReturnCode
    CP = CorePotts
    backend = PottsDevices.device_backend()
    alg = CheckerboardCPM()
    nosave = (; save_start = false, save_everystep = false, save_end = false)
    rep(prob, r) = remake(prob; replica = prob.replica + UInt32(r))
    @potts_model BatchCompartments begin
        @kinds medium cytoplasm nucleus
        @parameters begin
            J[kind, kind] = [0 16 16; 16 14 30; 16 30 14]
            Jint = 2.0
            V₀[kind] = [0.0, 48.0, 16.0]
            Vc = 64.0
            Sc = 32.0
        end
        @lattice Lattice((60, 60); neighborhood = Moore(1))
        @energy begin
            cells => (volume - V₀[kind])^2
            contacts => ifelse(
                cluster[owner] == cluster[neighbor_owner], Jint, J[kind, neighbor_kind]
            )
            clusters(cytoplasm) => (cluster_volume - Vc)^2 + 0.1 * (cluster_surface - Sc)^2
        end
        @constraint no_extinction
        @sweep Metropolis(; temperature = 10.0)
    end
    cσ = zeros(Int32, 60, 60)
    nc = 0
    for i in 2:10:52, j in 2:10:52
        nc += 1
        cσ[i:(i + 7), j:(j + 7)] .= nc
        cσ[(i + 2):(i + 5), (j + 2):(j + 5)] .= 36 + nc
    end
    @potts_model BatchZajac begin
        @kinds medium cell
        @parameters begin
            λ = 2.0
            V₀ = 18.0
            J[kind, kind] = [0 8; 8 4]
            α = 1.5
        end
        @lattice Lattice((48, 48); neighborhood = Moore(1))
        @energy begin
            cells(cell) => λ * (volume - V₀)^2
            contacts => J[kind, neighbor_kind]
            interfaces(cell, cell) => -common_surface_area *
                (α * eccentricity[a] * axis_distance(a, interface_centroid)) *
                (α * eccentricity[b] * axis_distance(b, interface_centroid))
        end
        @sweep Metropolis(; temperature = 6.0)
    end
    zσ = zeros(Int32, 48, 48)
    for i in 0:5, j in 0:5
        zσ[3 + 8i .+ (1:5), 3 + 8j .+ (1:5)] .= 6i + j + 1
    end
    gg = graner_glazier_state()
    wσ = zeros(Int32, 100, 100)
    wσ[40:62, 40:62] .= 1
    cases = [
        "Graner–Glazier, λ = 0" => (
            PottsProblem(
                GranerGlazier(; name = :g0, λ = 0.0), [ownership => gg[1], kind => gg[2]],
                (0, 100); T = Float32
            ), true,
        ),
        "Graner–Glazier 72²" => (
            PottsProblem(
                GranerGlazier(; name = :gg), [ownership => gg[1], kind => gg[2]],
                (0, 100); T = Float32
            ), false,
        ),
        "compartments" => (
            PottsProblem(
                BatchCompartments(; name = :c), [
                    ownership => cσ, kind => [fill(:cytoplasm, 36); fill(:nucleus, 36)],
                    cluster => [1:36; 1:36],
                ], (0, 100); T = Float32
            ), false,
        ),
        "WortelAct (batched Act phase)" => (
            PottsProblem(
                WortelAct(; name = :w, lattice = (100, 100)),
                [ownership => wσ, kind => [:cell]], (0, 100); T = Float32
            ), false,
        ),
    ]
    R, N = 16, 40
    host(ig) = CP.Adapt.adapt(Array, current_state(ig))
    recount(u) = [count(==(c), Array(u.ownership)) for c in 1:length(u.cell.volume)]
    for (name, (prob, exact)) in cases
        @testset "$name" begin
            probs = [rep(prob, r) for r in 1:R]
            B = CP._batch_build(probs, alg; backend, nosave...)
            name == "WortelAct (batched Act phase)" && @test B.phases
            foreach(_ -> CP._bstep!(B), 1:N)
            stepped(B) = @allocated CP._bstep!(B)
            # a warm batched MCS allocates nothing (three more MCS on the batch only)
            foreach(_ -> stepped(B), 1:2)
            @test stepped(B) == 0
            same = 0
            acc_b, acc_s = Float64[], Float64[]
            for (r, q) in enumerate(probs)
                s = init(q, alg; backend, nosave...)
                foreach(_ -> step!(s), 1:(N + 3))
                b = B.integs[r]
                same += Array(b.state.ownership) == Array(s.state.ownership)
                for ig in (b, s)
                    CP._finish!(ig)
                    @test ig.retcode == ReturnCode.Success
                    u = host(ig)
                    @test u.cell.volume == recount(u)
                end
                push!(acc_b, b.stats.committed / (N + 3))
                push!(acc_s, s.stats.committed / (N + 3))
            end
            r1(x) = round(x; digits = 1)
            @info "EnsembleBatched, $name: $same/$R replicas bitwise; accepted per MCS \
                batched $(r1(mean(acc_b))) ± $(r1(std(acc_b))), \
                solo $(r1(mean(acc_s))) ± $(r1(std(acc_s)))"
            exact ? (@test same == R) : (@test same >= 2)
            @test abs(mean(acc_b) - mean(acc_s)) <= 3 * (std(acc_s) + 1) / sqrt(R)
        end
    end

    @testset "the Zajac term: the pair store and the acceptance rate" begin
        prob = PottsProblem(
            BatchZajac(; name = :z), [ownership => zσ, kind => fill(:cell, 36)], (0, 100);
            T = Float32
        )
        lat = prob.lattice
        function rows(cell)
            P, C, S = Array(cell.pair_cell), Array(cell.pair_count), Array(cell.pair_sum)
            return [
                sort(
                    [
                        (P[j, c], C[j, c], S[2j - 1, c], S[2j, c])
                            for j in axes(P, 1) if C[j, c] > 0
                    ]
                ) for c in axes(P, 2)
            ]
        end
        probs = [rep(prob, r) for r in 1:R]
        B = CP._batch_build(probs, alg; backend, nosave...)
        foreach(_ -> CP._bstep!(B), 1:N)
        acc_b, acc_s = Float64[], Float64[]
        for (r, q) in enumerate(probs)
            s = init(q, alg; backend, nosave...)
            foreach(_ -> step!(s), 1:N)
            b = B.integs[r]
            for ig in (b, s)
                CP._finish!(ig)
                @test ig.retcode == ReturnCode.Success
            end
            u = host(b)
            own = Array(u.ownership)
            @test u.cell.volume[1:36] == [count(==(c), own) for c in 1:36]
            h = CorePotts.contact_pair_state(
                own, lat, Moore(1), size(u.cell.pair_cell, 2);
                degree = size(u.cell.pair_cell, 1), anchor = Array(u.cell.anchor)
            ).cell
            @test rows(u.cell) == rows(h)
            push!(acc_b, b.stats.committed / N)
            push!(acc_s, s.stats.committed / N)
        end
        @info "EnsembleBatched, Zajac term: accepted per MCS batched \
            $(round(mean(acc_b); digits = 1)) ± $(round(std(acc_b); digits = 1)), solo \
            $(round(mean(acc_s); digits = 1)) ± $(round(std(acc_s); digits = 1))"
        @test abs(mean(acc_b) - mean(acc_s)) <= 3 * (std(acc_s) + 1) / sqrt(R)
    end
end
