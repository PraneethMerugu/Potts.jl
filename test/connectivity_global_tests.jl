# Whole-cell connectivity beside the acceptance file
# lib/PottsModels/test/acceptance/global_connectivity_tests.jl: the build check of every
# shell-based quantity on a periodic axis of length 1 (the shell wraps onto the target), and
# `reinit!` clearing the checkerboard's deferred-refusal counter.

# in-plane relations: a z offset would itself wrap onto the origin on the thin axis

@testsetup module ConnectivityGlobalSetup
using PottsDynamics, Test
using PottsDynamics: CorePotts
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))
const CG_INPLANE = :(Stencil([(1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0)]))

const CG_THIN = :(
    Lattice(
        (5, 5, 1); boundary = (Closed(), Closed(), Periodic()),
        neighborhood = $CG_INPLANE
    )
)

const CG_PLANE = :(
    Lattice(
        (5, 5, 2); boundary = (Closed(), Closed(), Closed()),
        neighborhood = $CG_INPLANE
    )
)

const CG_RULES = [
    "Local" => :(@constraint connectivity(A; rule = Local())),
    "ArcOrPair" => :(@constraint connectivity(A; rule = ArcOrPair())),
    "Simple" => :(@constraint connectivity(A; rule = Simple())),
    "Global" => :(@constraint connectivity(A; rule = Global())),
    "Global" => :(@drive copy => 2.0 * !connected(old; rule = Global())),
    "pieces/largest_piece" => :(@energy cells => 0.5 * pieces + 0.25 * largest_piece),
    "local_components" => :(@drive copy => 0.5 * local_components),
    "euler" => :(@energy cells => 0.5 * euler)
]

cg_sigma(dims) = (σ = zeros(Int32, dims); σ[1:3, 2, 1] .= 1; σ)

for (i, (_, line)) in enumerate(CG_RULES),
        (tag, lat) in (("Thin", CG_THIN), ("Plane", CG_PLANE))

    @eval @potts_model $(Symbol("CGShell", tag, i)) begin
        @kinds medium A
        @lattice $lat
        @neighborhoods proposal = $CG_INPLANE
        @energy cells => 0.0625 * (volume - 3)^2
        $line
        @sweep Metropolis(; temperature = 2.0)
    end
end

@eval @potts_model CGNoShellThin begin
    @kinds medium A
    @lattice $CG_THIN
    @neighborhoods proposal = $CG_INPLANE
    @energy cells => 0.0625 * (volume - 3)^2
    @sweep Metropolis(; temperature = 2.0)
end

@potts_model CGWindow begin
    @kinds medium A
    @lattice Lattice((24, 24); boundary = Periodic(), neighborhood = Moore(1))
    @neighborhoods proposal = Moore(1)
    @energy cells => 0.0625 * (volume - 60)^2
    @constraint connectivity(A; rule = Global(; window = 1))
    @sweep Metropolis(; temperature = 4.0)
end
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "shell-based quantities refuse a periodic axis of length 1" setup = [
    ConnectivityGlobalSetup,
] tags = [
    :potts, :connectivity_global,
] begin
    @testset "shell-based quantities refuse a periodic axis of length 1" begin
        for (i, (name, _)) in enumerate(CG_RULES)
            thin = getfield(@__MODULE__, Symbol("CGShellThin", i))
            err = try
                PottsProblem(
                    thin(; name = :t), [
                        ownership => cg_sigma((5, 5, 1)), kind => [:A],
                    ], (0, 1)
                )
                nothing
            catch e
                e
            end
            @test err isa ArgumentError
            # the control: the same model on a lattice without a thin periodic axis builds
            plane = getfield(@__MODULE__, Symbol("CGShellPlane", i))
            @test PottsProblem(
                plane(; name = :p), [
                    ownership => cg_sigma((5, 5, 2)), kind => [:A],
                ], (0, 1)
            ) isa
                PottsProblem
        end
        # a model reading no shell quantity is unaffected by the thin axis
        @test PottsProblem(
            CGNoShellThin(; name = :n),
            [ownership => cg_sigma((5, 5, 1)), kind => [:A]], (0, 1)
        ) isa
            PottsProblem
        # the one check, in CorePotts (also `recompute_euler`'s)
        lat = PottsDynamics.CorePotts.Lattice(
            (5, 5, 1);
            boundary = (
                PottsDynamics.CorePotts.Closed(), PottsDynamics.CorePotts.Closed(),
                PottsDynamics.CorePotts.Periodic(),
            )
        )
        @test_throws ArgumentError PottsDynamics.CorePotts.check_shell_lattice(
            lat, "Global"
        )
        @test_throws ArgumentError PottsDynamics.CorePotts.recompute_euler(
            cg_sigma((5, 5, 1)), lat,
            Val(:face), 1
        )
        @test PottsDynamics.CorePotts.check_shell_lattice(
            PottsDynamics.CorePotts.Lattice(
                (5, 5, 1); boundary = PottsDynamics.CorePotts.Closed()
            ),
            "Global"
        ) === nothing
    end
end

@testitem "reinit! clears the deferred-refusal counter" setup = [
    ConnectivityGlobalSetup,
] tags = [
    :potts, :connectivity_global,
] begin
    @testset "reinit! clears the deferred-refusal counter" begin
        σ = zeros(Int32, 24, 24)
        σ[5:12, 5:12] .= 1
        σ[14:20, 6:14] .= 2
        prob = PottsProblem(
            CGWindow(; name = :w), [ownership => σ, kind => [:A, :A]], (
                0, 20,
            ); seed = 4
        )
        integ = init(prob, CheckerboardCPM(); save_start = false, save_end = false)
        # an old run's refusals, still on the counter (not yet read)
        integ.cache.serial.deferred .= UInt32(7)
        integ.cache.serial.count .= UInt32(3)
        integ.cache.serial.filled .= UInt32(1)
        reinit!(integ)
        @test all(iszero, integ.cache.serial.deferred) &&
            all(iszero, integ.cache.serial.count) && all(iszero, integ.cache.serial.filled)
        PottsDynamics.CorePotts.current_state(integ)
        @test integ.stats.connectivity_deferred == 0
        # and the new run counts from 0: the same as a fresh integrator with the same seed
        solve!(integ)
        fresh = init(prob, CheckerboardCPM(); save_start = false, save_end = false)
        solve!(fresh)
        @test integ.stats.connectivity_deferred == fresh.stats.connectivity_deferred
        @test fresh.stats.connectivity_deferred > 0            # the window does refuse here
    end
end

# D-253: the flood stacks (`FloodScratch.stack`, the window's `MVector`) hold site indices
# in `site_index_type`, Int64 above 2³¹ − 1 sites. Forced on 24² (`_FORCE_WIDE_SITES`, read
# when the scratch is built), the exact flood (SequentialCPM) and the windowed search
# (CheckerboardCPM) must give the Int32 run exactly, refusals included.
@testitem "the flood stacks at the Int64 site width" setup = [
    ConnectivityGlobalSetup,
] tags = [
    :potts, :connectivity_global,
] begin
    @testset "the flood stacks at the Int64 site width" begin
        σ = zeros(Int32, 24, 24)
        σ[5:12, 5:12] .= 1
        σ[14:20, 6:14] .= 2
        prob = PottsProblem(
            CGWindow(; name = :w), [ownership => σ, kind => [:A, :A]], (
                0, 20,
            ); seed = 4
        )
        function wide(f)
            PottsDynamics.CorePotts._FORCE_WIDE_SITES[] = true
            return try
                f()
            finally
                PottsDynamics.CorePotts._FORCE_WIDE_SITES[] = false
            end
        end
        for alg in (SequentialCPM(), CheckerboardCPM())
            a = solve(prob, alg; saveat = 1)
            b = wide(() -> solve(prob, alg; saveat = 1))
            @test all(i -> a.u[i].ownership == b.u[i].ownership, eachindex(a.u))
            @test a.stats.accepted == b.stats.accepted &&
                a.stats.connectivity_deferred == b.stats.connectivity_deferred
            @test eltype(wide(() -> init(prob, alg)).ctx.flood.stack) === Int64
            @test eltype(init(prob, alg).ctx.flood.stack) === Int32
        end
        # the window is exercised
        @test solve(prob, CheckerboardCPM()).stats.connectivity_deferred > 0
    end
end
