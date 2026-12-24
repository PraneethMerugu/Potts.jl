# Top-level definitions for GPU device test suites (`gpu_tests.jl`, `gpu_fields_tests.jl`,
# `gpu_acceptance_tests.jl`).

@testsetup module GpuSetup
using PottsDynamics, Test
using PottsDynamics: CorePotts
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))
using PottsModels: PottsModels, OpenVTGrowingMonolayer, openvt_monolayer_state
using OrdinaryDiffEqTsit5: Tsit5
using PottsDynamics.ModelingToolkitBase: ShiftIndex, Clock
using StableRNGs: StableRNG
using Statistics: mean, var

# test-only models that the included acceptance files use by name (D-254)

isdefined(@__MODULE__, :SingleDivisionFixture) ||
    include(joinpath(@__DIR__, "..", "lib", "PottsModels", "test", "fixtures.jl"))
isdefined(@__MODULE__, :stat_accept) ||
    include(joinpath(@__DIR__, "shared", "stats_helpers.jl"))

# ROCm: devices.jl installs the build-time device IR check (shared/device_ir_scan.jl; the
# suite's last item reports the verdicts). The hook-based negative controls are their own
# item file, device_ir_tests.jl.

# Two relationships, each with its own store, law and shared read claims, on the device
@potts_model MetalSprings begin
    @kinds medium blob
    @parameters begin
        k₁ = 2.0
        k₂ = 2.0
        J[kind, kind] = [0 16; 16 2]
    end
    @variables begin
        rest(bond) = 12.0
        len(tether) = 18.0
    end
    @relationship bond(cell, cell) capacity = 1
    @relationship tether(cell, cell) capacity = 2
    @lattice Lattice((64, 30); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(blob) => (volume - 36)^2
        contacts => J[kind, neighbor_kind]
        links(bond) => k₁ * (distance - rest)^2
        links(tether) => k₂ * (distance - len)^2
    end
    @sweep Metropolis(; temperature = 10.0)
end

# Every fixed-step ODE system expanded in place. The acceptance file's device testsets
# (each rate shape compiles on the device and equals the CPU Float32 run; a gather ODE runs)
# `÷`/`div` in generated code stays in Float32 on the device (Base's Float32 `div`
# goes through Float64): a parameter, a variable, a literal and the Int32 `volume`, in an
# energy and in updates, against `div` on the host.
@potts_model MetalIntDiv begin
    @kinds medium A
    @parameters begin
        n = 7.5
    end
    @variables begin
        h(cell) = 0.0
        q(cell) = 0.0
        r(cell) = 0.0
        s(cell) = 9.5
    end
    @lattice Lattice((16, 16); neighborhood = VonNeumann(1))
    @energy cells(A) => (volume - n ÷ 2 - div(volume, 3))^2
    @after_mcs begin
        h ~ volume ÷ 2
        q ~ div(volume + 0.5, n)
        r ~ s ÷ 1.5
    end
    @sweep Metropolis(; temperature = 10.0)
end

# The moment-tensor descriptors (W5.3a) on the device: in a cell energy (exact after-copy
# values), in a drive (values before the copy) and in an after-MCS update
@potts_model MetalShape begin
    @structural_parameters geometry = Square()
    @kinds medium A
    @parameters begin
        μ = 2.0
        χ = 0.5
    end
    @variables begin
        e(cell) = 0.0
        o(cell) = 0.0
        m(cell) = 0.0
        pm(cell) = 0.0
    end
    @lattice Lattice((24, 24); geometry)
    @energy begin
        cells(A) => (volume - 20)^2 + 0.5 * (minor_length - 4)^2 + 0.02 * polar_moment -
            μ * eccentricity * cos(2 * orientation) + major_length
        contacts => 2.0 * (kind != neighbor_kind)
    end
    @drive copy => χ * (eccentricity[new] - orientation[old] + 0.01 * polar_moment[new])
    @after_mcs begin
        e ~ eccentricity
        o ~ orientation
        m ~ minor_length
        pm ~ polar_moment
    end
    @sweep Metropolis(; temperature = 6.0)
end

# The same on a 3D lattice, where the descriptors take the 3×3 eigensolver (`orientation`
# is 2D only). A low temperature and a stiff volume keep the cells compact, so their
# minimum images stay unambiguous for the host recompute.
@potts_model MetalShape3 begin
    @kinds medium A
    @parameters begin
        μ = 2.0
        χ = 0.5
    end
    @variables begin
        e(cell) = 0.0
        m(cell) = 0.0
        pm(cell) = 0.0
    end
    @lattice Lattice((16, 16, 16))
    @energy begin
        cells(A) => 4 * (volume - 48)^2 + 0.5 * (minor_length - 3)^2 +
            0.005 * polar_moment + μ * eccentricity + major_length
        contacts => 2.0 * (kind != neighbor_kind)
    end
    @drive copy => χ * (eccentricity[new] - minor_length[old] + 0.01 * polar_moment[new])
    @after_mcs begin
        e ~ eccentricity
        m ~ minor_length
        pm ~ polar_moment
    end
    @sweep Metropolis(; temperature = 2.0)
end

# Exact host-transfer counts of the current device paths: transfer_counts_tests.jl

include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end
