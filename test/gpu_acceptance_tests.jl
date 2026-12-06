# PottsModels acceptance files on device backends (each file's `:device` items, through
# shared/pottsmodels_test_file.jl) and standalone ROCm device IR scan (D-157). The host
# items of these files run in the PottsModels suite; here they would only repeat that work.

# The Boolean-network acceptance file (its device testset runs only where a
# device backend is loaded: here), then discrete components with couplings and model scope
# on the device.
@testitem "boolean network: the acceptance file on the device" setup = [GpuSetup] tags = [
    :potts, :gpu, :device,
] begin
    module BooleanNetworkOnDevice
    include(joinpath(@__DIR__, "shared", "pottsmodels_test_file.jl"))
    const N_ITEMS = PottsModelsTestFile.run_file(
        @__MODULE__,
        joinpath(
            @__DIR__, "..", "lib", "PottsModels", "test",
            "acceptance", "boolean_network_tests.jl"
        );
        tags = [:device]
    )
    end
    # the filter selected at least one item: a typo cannot make this item vacuous
    @test BooleanNetworkOnDevice.N_ITEMS >= 1
end

# The transfer-counter acceptance file, whose device testset runs only where
# a device backend is loaded (here)
@testitem "transfer counters: the acceptance file on the device" setup = [GpuSetup] tags = [
    :potts, :gpu, :device,
] begin
    module TransferCountersOnDevice
    include(joinpath(@__DIR__, "shared", "pottsmodels_test_file.jl"))
    const N_ITEMS = PottsModelsTestFile.run_file(
        @__MODULE__,
        joinpath(
            @__DIR__, "..", "lib", "PottsModels", "test",
            "acceptance", "transfer_counters_tests.jl"
        );
        tags = [:device]
    )
    end
    # the filter selected at least one item: a typo cannot make this item vacuous
    @test TransferCountersOnDevice.N_ITEMS >= 1
end

# The column-copy acceptance file (device testsets run only here)
@testitem "column copies: the acceptance file on the device" setup = [GpuSetup] tags = [
    :potts, :gpu, :device,
] begin
    module ColumnCopiesOnDevice
    include(joinpath(@__DIR__, "shared", "pottsmodels_test_file.jl"))
    const N_ITEMS = PottsModelsTestFile.run_file(
        @__MODULE__,
        joinpath(
            @__DIR__, "..", "lib", "PottsModels", "test",
            "acceptance", "column_copies_tests.jl"
        );
        tags = [:device]
    )
    end
    # the filter selected at least one item: a typo cannot make this item vacuous
    @test ColumnCopiesOnDevice.N_ITEMS >= 1
end

# The custom-rule refresh acceptance file (device testsets run only here)
@testitem "frozen kind refresh bytes: the acceptance file on the device" setup = [
    GpuSetup,
] tags = [
    :potts, :gpu, :device,
] begin
    module FrozenKindRefreshBytesOnDevice
    include(joinpath(@__DIR__, "shared", "pottsmodels_test_file.jl"))
    const N_ITEMS = PottsModelsTestFile.run_file(
        @__MODULE__,
        joinpath(
            @__DIR__, "..", "lib", "PottsModels", "test",
            "acceptance", "frozen_kind_refresh_bytes_tests.jl"
        );
        tags = [:device]
    )
    end
    # the filter selected at least one item: a typo cannot make this item vacuous
    @test FrozenKindRefreshBytesOnDevice.N_ITEMS >= 1
end

# The device-lifecycle acceptance file, whose device testsets run only where
# a device backend is loaded (here). On Metal it wraps `Metal.wait_cmdbuf!` for its own wait
# count; `transfer_counts.jl` below re-wraps it for its own.
@testitem "device lifecycle: the acceptance file on the device" setup = [GpuSetup] tags = [
    :potts, :gpu, :device,
] begin
    module DeviceLifecycleOnDevice
    include(joinpath(@__DIR__, "shared", "pottsmodels_test_file.jl"))
    const N_ITEMS = PottsModelsTestFile.run_file(
        @__MODULE__,
        joinpath(
            @__DIR__, "..", "lib", "PottsModels", "test",
            "acceptance", "device_lifecycle_tests.jl"
        );
        tags = [:device]
    )
    end
    # the filter selected at least one item: a typo cannot make this item vacuous
    @test DeviceLifecycleOnDevice.N_ITEMS >= 1
end

# The OpenVT algorithm comparison on the device: CheckerboardCPM (Float32, on the device)
# against SequentialCPM (CPU) on the reference monolayer's growth, with its negative control.
# Only the device item: the file's CPU items run in the PottsModels suite.
@testitem "openvt algorithms: the device comparison on the device" setup = [GpuSetup] tags = [
    :potts, :gpu, :device,
] begin
    module OpenVTAlgorithmsOnDevice
    include(joinpath(@__DIR__, "shared", "pottsmodels_test_file.jl"))
    const N_ITEMS = PottsModelsTestFile.run_file(
        @__MODULE__,
        joinpath(
            @__DIR__, "..", "lib", "PottsModels", "test", "openvt_algorithms_tests.jl"
        );
        only = r"on the device"
    )
    end
    # the filter selected at least one item: a typo cannot make this item vacuous
    @test OpenVTAlgorithmsOnDevice.N_ITEMS >= 1
end

# Launch fusion and no hidden GPU wait. The acceptance file's device
# testsets run only where a device backend is loaded (here); on Metal it wraps
# `Metal.wait_cmdbuf!` for its own wait count, and `transfer_counts.jl` below re-wraps it.
@testitem "launch fusion: the acceptance file on the device" setup = [GpuSetup] tags = [
    :potts, :gpu, :device,
] begin
    module LaunchFusionOnDevice
    include(joinpath(@__DIR__, "shared", "pottsmodels_test_file.jl"))
    const N_ITEMS = PottsModelsTestFile.run_file(
        @__MODULE__,
        joinpath(
            @__DIR__, "..", "lib", "PottsModels", "test",
            "acceptance", "launch_fusion_tests.jl"
        );
        tags = [:device]
    )
    end
    # the filter selected at least one item: a typo cannot make this item vacuous
    @test LaunchFusionOnDevice.N_ITEMS >= 1
end

# The library's device wait (D-179). The acceptance file's device testsets (the
# helper on the device, its allocations, results on every gate case; on ROCm hostcalls and
# the read-point timing) run only where a device backend is loaded (here)
@testitem "device wait: the acceptance file on the device" setup = [GpuSetup] tags = [
    :potts, :gpu, :device,
] begin
    module DeviceWaitOnDevice
    include(joinpath(@__DIR__, "shared", "pottsmodels_test_file.jl"))
    const N_ITEMS = PottsModelsTestFile.run_file(
        @__MODULE__,
        joinpath(
            @__DIR__, "..", "lib", "PottsModels", "test",
            "acceptance", "device_wait_tests.jl"
        );
        tags = [:device]
    )
    end
    # the filter selected at least one item: a typo cannot make this item vacuous
    @test DeviceWaitOnDevice.N_ITEMS >= 1
end

# The ODE-expansion acceptance file; its device testsets run only where a device backend is
# loaded (here).
@testitem "ODE expansion: the acceptance file on the device" setup = [GpuSetup] tags = [
    :potts, :gpu, :device,
] begin
    module ODEExpansionOnDevice
    include(joinpath(@__DIR__, "shared", "pottsmodels_test_file.jl"))
    const N_ITEMS = PottsModelsTestFile.run_file(
        @__MODULE__,
        joinpath(
            @__DIR__, "..", "lib", "PottsModels", "test",
            "acceptance", "ode_expansion_tests.jl"
        );
        tags = [:device]
    )
    end
    # the filter selected at least one item: a typo cannot make this item vacuous
    @test ODEExpansionOnDevice.N_ITEMS >= 1
end

# The staged-form handover after the fused `before` ran (D-108); device testsets here
@testitem "lifecycle launch fusion: the acceptance file on the device" setup = [
    GpuSetup,
] tags = [
    :potts, :gpu, :device,
] begin
    module LifecycleLaunchFusionOnDevice
    include(joinpath(@__DIR__, "shared", "pottsmodels_test_file.jl"))
    const N_ITEMS = PottsModelsTestFile.run_file(
        @__MODULE__,
        joinpath(
            @__DIR__, "..", "lib", "PottsModels", "test",
            "acceptance", "lifecycle_launch_fusion_tests.jl"
        );
        tags = [:device]
    )
    end
    # the filter selected at least one item: a typo cannot make this item vacuous
    @test LifecycleLaunchFusionOnDevice.N_ITEMS >= 1
end

# A population fold reading `time` inside a cell ODE (unhoisted) on the device (D-119);
# the acceptance file's device testsets run only where a device backend is loaded (here)
@testitem "time fold metal: the acceptance file on the device" setup = [GpuSetup] tags = [
    :potts, :gpu, :device,
] begin
    module TimeFoldMetalOnDevice
    include(joinpath(@__DIR__, "shared", "pottsmodels_test_file.jl"))
    const N_ITEMS = PottsModelsTestFile.run_file(
        @__MODULE__,
        joinpath(
            @__DIR__, "..", "lib", "PottsModels", "test",
            "acceptance", "time_fold_metal_tests.jl"
        );
        tags = [:device]
    )
    end
    # the filter selected at least one item: a typo cannot make this item vacuous
    @test TimeFoldMetalOnDevice.N_ITEMS >= 1
end

# Kind classes lower to constant kind comparisons, so the class gates compile for
# the device and match the CPU run in Float32 (D-135)
@testitem "kind classes: the acceptance file on the device" setup = [GpuSetup] tags = [
    :potts, :gpu, :device,
] begin
    module KindClassesOnDevice
    include(joinpath(@__DIR__, "shared", "pottsmodels_test_file.jl"))
    const N_ITEMS = PottsModelsTestFile.run_file(
        @__MODULE__,
        joinpath(
            @__DIR__, "..", "lib", "PottsModels", "test",
            "acceptance", "kind_classes_tests.jl"
        );
        tags = [:device]
    )
    end
    # the filter selected at least one item: a typo cannot make this item vacuous
    @test KindClassesOnDevice.N_ITEMS >= 1
end

# The topology/track acceptance file; its device testset (the ΔH track in
# Float32, no per-MCS sync) runs only where a device backend is loaded (here)
@testitem "topology tracking: the acceptance file on the device" setup = [GpuSetup] tags = [
    :potts, :gpu, :device,
] begin
    module TopologyTrackingOnDevice
    include(joinpath(@__DIR__, "shared", "pottsmodels_test_file.jl"))
    const N_ITEMS = PottsModelsTestFile.run_file(
        @__MODULE__,
        joinpath(
            @__DIR__, "..", "lib", "PottsModels", "test",
            "acceptance", "topology_tracking_tests.jl"
        );
        tags = [:device]
    )
    end
    # the filter selected at least one item: a typo cannot make this item vacuous
    @test TopologyTrackingOnDevice.N_ITEMS >= 1
end

# The OpenVT Table S1 file; its device testset (contact counts exact, draws per
# daughter and the model's free-surface fraction, CheckerboardCPM in Float32) runs only
# where a device backend is loaded (here)
@testitem "OpenVT Table S1: the acceptance file on the device" setup = [GpuSetup] tags = [
    :potts, :gpu, :device,
] begin
    module OpenVTTableS1OnDevice
    include(joinpath(@__DIR__, "shared", "pottsmodels_test_file.jl"))
    const N_ITEMS = PottsModelsTestFile.run_file(
        @__MODULE__,
        joinpath(
            @__DIR__, "..", "lib", "PottsModels", "test",
            "acceptance", "openvt_table_s1_tests.jl"
        );
        tags = [:device]
    )
    end
    # the filter selected at least one item: a typo cannot make this item vacuous
    @test OpenVTTableS1OnDevice.N_ITEMS >= 1
end

# Acceptance files whose device testsets (a cell ODE across cells,
# a partner killed during a device run, boundaries and the schedule) were not wired into the
# GPU group before D-157; they run only where a device backend is loaded (here)
@testitem "cell ODE Jacobi: the acceptance file on the device" setup = [GpuSetup] tags = [
    :potts, :gpu, :device,
] begin
    module CellODEJacobiOnDevice
    include(joinpath(@__DIR__, "shared", "pottsmodels_test_file.jl"))
    const N_ITEMS = PottsModelsTestFile.run_file(
        @__MODULE__,
        joinpath(
            @__DIR__, "..", "lib", "PottsModels", "test",
            "acceptance", "cell_ode_jacobi_tests.jl"
        );
        tags = [:device]
    )
    end
    # the filter selected at least one item: a typo cannot make this item vacuous
    @test CellODEJacobiOnDevice.N_ITEMS >= 1
end

@testitem "killing copy energy: the acceptance file on the device" setup = [
    GpuSetup,
] tags = [
    :potts, :gpu, :device,
] begin
    module KillingCopyEnergyOnDevice
    include(joinpath(@__DIR__, "shared", "pottsmodels_test_file.jl"))
    const N_ITEMS = PottsModelsTestFile.run_file(
        @__MODULE__,
        joinpath(
            @__DIR__, "..", "lib", "PottsModels", "test",
            "acceptance", "killing_copy_energy_tests.jl"
        );
        tags = [:device]
    )
    end
    # the filter selected at least one item: a typo cannot make this item vacuous
    @test KillingCopyEnergyOnDevice.N_ITEMS >= 1
end

@testitem "boundary schedule: the acceptance file on the device" setup = [GpuSetup] tags = [
    :potts, :gpu, :device,
] begin
    module BoundaryScheduleOnDevice
    include(joinpath(@__DIR__, "shared", "pottsmodels_test_file.jl"))
    const N_ITEMS = PottsModelsTestFile.run_file(
        @__MODULE__,
        joinpath(
            @__DIR__, "..", "lib", "PottsModels", "test",
            "acceptance", "boundary_schedule_tests.jl"
        );
        tags = [:device]
    )
    end
    # the filter selected at least one item: a typo cannot make this item vacuous
    @test BoundaryScheduleOnDevice.N_ITEMS >= 1
end

# D-157, ROCm: no `double` in any kernel this suite compiled (each kernel is checked when
# it is built; shared/device_ir_scan.jl). It is an item of its own, tagged `:device_scan`:
# it reports the verdicts after every other device item, in the process that compiled
# those kernels (the last pass of test/runner/PottsTestRunner.jl).
@testitem "device IR: no double in any kernel this suite compiled (ROCm)" setup = [
    GpuSetup,
] tags = [
    :potts, :gpu, :device, :gpu_only, :device_scan,
] begin
    if PottsDevices.device_name() == "rocm"
        isdefined(Main, :DeviceIRScan) ||
            Base.include(Main, joinpath(@__DIR__, "shared", "device_ir_scan.jl"))
        Base.invokelatest(Main.DeviceIRScan.check, "Potts")
    end
end
