# Kernel data errors (D-403): model code that runs in a kernel takes plain data, constant
# globals, or `p`. A launch that fails to compile because model code reads a non-constant
# global, or reads a constant that is not plain data (on a device), raises a short
# `_KernelDataError`: its first line names the global or the type, the user function, and
# the fix for that case; the compiler's error follows. The checks match GPUCompiler's error
# names (2.29.0, `lib/CorePotts/src/kernel_errors.jl`): if an update renames them, the
# original error comes through and these items fail.

@testsetup module KernelDataSetup
using PottsDynamics, Test
using PottsDynamics: CorePotts, Symbolics
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))

KD_TABLE = [20.0, 25.0, 30.0]                 # a non-constant global array
const KD_CONST = [20.0, 25.0, 30.0]           # a constant global array
kd_scale(x) = x * KD_TABLE[2] / 25.0
kd_scale_const(x) = x * KD_CONST[2] / 25.0
Symbolics.@register_symbolic kd_scale(x)
Symbolics.@register_symbolic kd_scale_const(x)

@potts_model KdEnergy begin
    @kinds medium A
    @parameters T = 5.0
    @variables g(cell) = 20.0
    @lattice Lattice((24, 24); neighborhood = Moore(1))
    @energy begin
        cells => (volume - kd_scale(g))^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @sweep Metropolis(; temperature = T)
end
@potts_model KdEnergyConst begin
    @kinds medium A
    @parameters T = 5.0
    @variables g(cell) = 20.0
    @lattice Lattice((24, 24); neighborhood = Moore(1))
    @energy begin
        cells => (volume - kd_scale_const(g))^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @sweep Metropolis(; temperature = T)
end
@potts_model KdTrigger begin
    @kinds medium A
    @parameters T = 5.0
    @variables g(cell) = 20.0
    @lattice Lattice((24, 24); neighborhood = Moore(1))
    @energy begin
        cells => (volume - 20.0)^2
        contacts => 4.0 * (kind != neighbor_kind)
    end
    @divide cells(A) when = volume > 1000.0 * kd_scale(g)
    @sweep Metropolis(; temperature = T)
end

function kd_problem(sys; T = Float64)
    op = PottsDynamics.layout(
        PottsDynamics.Tiling((4, 4); region = (5:20, 5:20), spacing = 2, kinds = [:A]), sys
    )
    return PottsProblem(sys, op, (0, 3); seed = 1, T)
end

# the error of `f()`, or `nothing`
kd_error(f) = try
    f()
    nothing
catch err
    err
end

# the first line and the whole text of a kernel data error
function kd_text(err)
    s = sprint(showerror, err)
    return first(split(s, '\n')), s
end

export KdEnergy, KdEnergyConst, KdTrigger, kd_problem, kd_error, kd_text
end

@testitem "kernel data errors: a non-constant global in the energy or a trigger" setup = [
    KernelDataSetup,
] tags = [:potts, :kernel_data] begin
    using PottsDynamics, Test
    using PottsDynamics: CorePotts
    # The energy runs first in the sweep kernel of `step!`, so `init` succeeds. A trigger
    # runs in the lifecycle kernels, which `init` launches when it sizes their work groups
    # (`_kernel_groupsize`), so `init`'s handler raises the error.
    cases = (
        ("the energy, CheckerboardCPM", KdEnergy(; name = :e), CheckerboardCPM(), false),
        ("a trigger, SequentialCPM", KdTrigger(; name = :t), SequentialCPM(), true),
        ("a trigger, CheckerboardCPM", KdTrigger(; name = :t), CheckerboardCPM(), true),
    )
    @testset "$label" for (label, sys, alg, at_init) in cases
        prob = kd_problem(sys)
        if at_init
            @test kd_error(() -> init(prob, alg)) isa CorePotts._KernelDataError
        else
            @test init(prob, alg) isa CorePotts.PottsIntegrator
        end
        for run in (() -> solve(prob, alg), () -> (i = init(prob, alg); step!(i); step!(i)))
            err = kd_error(run)
            @test err isa CorePotts._KernelDataError
            err isa CorePotts._KernelDataError || continue
            line, text = kd_text(err)
            @test startswith(line, "KernelDataError: model code that runs in a kernel \
                reads the non-constant global `")
            @test occursin("KD_TABLE", line)
            @test occursin("kd_scale", line)          # the user function, file and line
            @test occursin("kernel_data_errors_tests.jl:", line)
            @test endswith(line, CorePotts._FIX_NONCONST)
            # the compiler's error follows, with its backtrace
            @test occursin("The compiler's error:\nInvalidIRError", text)
            @test occursin("Stacktrace:", text)
        end
    end
    # the same model with a constant global array runs on the CPU
    @test solve(kd_problem(KdEnergyConst(; name = :c)), CheckerboardCPM()).retcode ==
        PottsDynamics.SciMLBase.ReturnCode.Success
end

@testitem "kernel data errors on the device" setup = [GpuSetup, KernelDataSetup] tags = [
    :potts, :gpu, :device, :kernel_data,
] begin
    using PottsDynamics, Test
    using PottsDynamics: CorePotts
    backend = PottsDevices.device_backend()
    # a non-constant global: the same error as on the CPU
    err = kd_error(
        () -> solve(
            kd_problem(KdEnergy(; name = :e); T = Float32), CheckerboardCPM(); backend
        )
    )
    @test err isa CorePotts._KernelDataError
    if err isa CorePotts._KernelDataError
        line, text = kd_text(err)
        @test occursin("the non-constant global `", line) && occursin("KD_TABLE", line)
        @test endswith(line, CorePotts._FIX_NONCONST)
    end
    # a constant global array, which the CPU reads, is not plain data on a device
    err = kd_error(
        () -> solve(
            kd_problem(KdEnergyConst(; name = :c); T = Float32), CheckerboardCPM(); backend
        )
    )
    @test err isa CorePotts._KernelDataError
    if err isa CorePotts._KernelDataError
        line, text = kd_text(err)
        @test occursin("reads a constant that holds a `Vector{Float64}`", line)
        @test occursin("kd_scale_const", line)
        @test endswith(line, CorePotts._FIX_CONSTANT)
    end
end
