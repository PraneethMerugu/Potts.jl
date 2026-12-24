# No `double` in any kernel a GPU suite compiled (D-157; extends D-047), ROCm only. Metal
# refuses such kernels itself; ROCm would run them, so this stands in for Metal while Metal
# verification is deferred.
#
# Each kernel is checked when AMDGPU builds it. This file adds a method of GPUCompiler's
# `mcgen` (machine-code generation) for AMDGPU's jobs: it scans the kernel's LLVM module
# for the type `double`, then runs the GCN target's own `mcgen` on the module unchanged.
# GPUCompiler calls `mcgen` with the final module, after optimization, clean-up and every
# `finish_ir!` (AMDGPU's included), so the scan reads the IR that becomes the kernel's
# machine code. Neither GPUCompiler nor AMDGPU defines `mcgen` for AMDGPU's jobs; if one
# does, loading this file fails instead of replacing that method. Only a verdict per kernel
# is kept: the signature and the first offending lines. The compiled code is not held.
#
# The suite's last item (`check`) lists the kernels AMDGPU compiled and loaded in this
# process (`compiled_kernels`, kernel_listing.jl; compile-only launches included) and
# tests the verdict of each. A listed kernel with no verdict (built before this file was
# loaded) is rebuilt with the device's default config and its `code_llvm` module scanned
# then, so every listed kernel is checked either way.
#
# Loaded once per process, into `Main`, by test/shared/devices.jl, which every GPU test
# setup includes first: on ROCm, in a process with the test runner (not the benchmarks).
#
# Negative control in the same route: two Float64-touching kernels and their Float32 twin
# are launched first, so they are built while the check is in place; the check must flag
# exactly the Float64 ones, at build time (with test/device_ir_tests.jl's three hook
# controls, in the PottsDynamics suite, alike).
#
# The kernel signatures seen are written to `$POTTS_DEVICE_IR_DIR/<suite>.txt` when that
# variable is set (the `GROUP=GPU` runner sets it); `test/device_coverage.jl` then checks
# that every CorePotts kernel and launch body appears in the union of both suites.
module DeviceIRScan
using Test
include(joinpath(@__DIR__, "device_select.jl"))   # PottsDeviceSelect.skip_empty_scan
import AMDGPU
const GPUCompiler = AMDGPU.GPUCompiler
const LLVM = GPUCompiler.LLVM
const KA = Base.loaded_modules[
    Base.PkgId(
        Base.UUID("63c18a36-062a-441e-b654-da1e3ab1ce7c"), "KernelAbstractions"
    ),
]

include(joinpath(@__DIR__, "kernel_listing.jl"))

# the LLVM type token `double`, not part of a name (`%double`, `@julia_double_1`, `.double`)
const DOUBLE = r"(?<![%@.\w\"])double(?![\w.\"])"
# runtime Julia allocation, dynamic dispatch, or throw calls inside device LLVM IR
const RUNTIME_CALL = r"\bcall\b.*@(?:i?jl_(?:alloc\w*|gc_(?:pool|big)_alloc\w*|apply_generic|throw))\b"
# a debug-info node (`!7 = !DIBasicType(...)`); `code_llvm` strips these, so the scan skips
# them
const DEBUG_NODE = r"^!\d+ = (?:distinct )?!DI"
# what a verdict keeps of the offending IR lines
const MAX_LINES = 8
const MAX_LINE_LENGTH = 300

"""The lines of `ir` that mention `double`, outside debug-info nodes."""
function doubles(ir)
    return filter(l -> occursin(DOUBLE, l) && !occursin(DEBUG_NODE, l), split(ir, '\n'))
end

"""The lines of `ir` calling runtime Julia alloc, generic dispatch, or throw."""
function runtime_calls(ir)
    return filter(
        l -> occursin(RUNTIME_CALL, l) && !occursin(DEBUG_NODE, l), split(ir, '\n')
    )
end

"""
A kernel's check: its signature `Tuple{F, args...}`, counts of `double` and runtime-call
lines in its LLVM module, and copies of the first `MAX_LINES` offending lines.
"""
struct Verdict
    sig::String
    ndouble::Int
    nruntime::Int
    lines::Vector{String}
    runtime_lines::Vector{String}
end

# The verdicts by the kernel's `specTypes`, over all the configs it was built with. An
# entry holds copies of a few lines, never the module.
const VERDICTS = Dict{Any, Verdict}()
const VERDICTS_LOCK = ReentrantLock()
# modules checked at build time, and errors the check itself raised (reported by `check`)
const BUILT = Ref(0)
const CHECK_ERRORS = String[]

function record!(job, mod)
    spec = job.source.specTypes
    ir = string(mod)
    d = doubles(ir)
    r = runtime_calls(ir)
    lines = String[first(l, MAX_LINE_LENGTH) for l in first(d, MAX_LINES)]
    rlines = String[first(l, MAX_LINE_LENGTH) for l in first(r, MAX_LINES)]
    lock(VERDICTS_LOCK) do
        BUILT[] += 1
        old = get(VERDICTS, spec, nothing)
        if old === nothing ||
                (old.ndouble == 0 && !isempty(d)) ||
                (old.nruntime == 0 && !isempty(r))
            nd = old === nothing ? length(d) : max(old.ndouble, length(d))
            nr = old === nothing ? length(r) : max(old.nruntime, length(r))
            keep_d = !isempty(lines) ? lines : (old === nothing ? lines : old.lines)
            keep_r = !isempty(rlines) ? rlines :
                (old === nothing ? rlines : old.runtime_lines)
            VERDICTS[spec] = Verdict(string(spec), nd, nr, keep_d, keep_r)
        end
    end
    return nothing
end

# `mcgen` for AMDGPU's jobs, added only if no package defines it: a method of the same
# signature would replace that package's
const HIP_MCGEN = Tuple{
    typeof(GPUCompiler.mcgen), AMDGPU.Compiler.HIPCompilerJob, LLVM.Module, Any,
}
for m in methods(GPUCompiler.mcgen)
    m.sig == HIP_MCGEN && parentmodule(m) !== (@__MODULE__) && error(
        "$(parentmodule(m)) defines `mcgen` for AMDGPU's jobs; the device IR check \
        would replace it (test/shared/device_ir_scan.jl)"
    )
end

function GPUCompiler.mcgen(
        @nospecialize(job::AMDGPU.Compiler.HIPCompilerJob), mod::LLVM.Module, format
    )
    # a failed check must not fail the build: `check` reports it
    try
        record!(job, mod)
    catch e
        lock(() -> push!(CHECK_ERRORS, sprint(showerror, e)), VERDICTS_LOCK)
    end
    return invoke(
        GPUCompiler.mcgen,
        Tuple{GPUCompiler.CompilerJob{GPUCompiler.GCNCompilerTarget}, LLVM.Module, Any},
        job, mod, format
    )
end

KA.@kernel function scan_f64_literal!(a)
    i = KA.@index(Global, Linear)
    @inbounds a[i] = a[i] * 1.000000001          # Float32 * Float64 literal → Float64
end
KA.@kernel function scan_f64_convert!(a)
    i = KA.@index(Global, Linear)
    @inbounds a[i] = Float32(sqrt(Float64(a[i])))
end
KA.@kernel function scan_f32!(a)
    i = KA.@index(Global, Linear)
    @inbounds a[i] = a[i] * 1.000000001f0
end

"""Launch the three control kernels (so that they are built and listed)."""
function run_controls!()
    backend = AMDGPU.ROCBackend()
    for k in (scan_f64_literal!, scan_f64_convert!, scan_f32!)
        k(backend)(AMDGPU.ROCArray(ones(Float32, 8)); ndrange = 8)
    end
    AMDGPU.synchronize()
    return nothing
end

"""
`[(signature, lines with double, runtime call lines, checked at build)]` of every kernel
in the kernel listing. A kernel with no verdict is rebuilt here and its `code_llvm` module
scanned.
"""
function verdicts()
    # rebuilt with the default compiler configuration; under KernelAbstractions 0.10 a
    # launch passes `maxthreads`, so the launched configuration (and its IR) may differ
    config = AMDGPU.Compiler.compiler_config(AMDGPU.device())
    out = Tuple{String, Vector{String}, Vector{String}, Bool}[]
    for (F, TT) in compiled_kernels(AMDGPU)
        mi = GPUCompiler.methodinstance(F, TT)
        v = lock(() -> get(VERDICTS, mi.specTypes, nothing), VERDICTS_LOCK)
        at_build = v !== nothing
        lines, rlines = if at_build
            v.lines, v.runtime_lines
        else
            job = GPUCompiler.CompilerJob(mi, config)
            ir = sprint(io -> GPUCompiler.code_llvm(io, job; dump_module = true))
            d_ir = doubles(ir)
            r_ir = runtime_calls(ir)
            (
                String[first(l, MAX_LINE_LENGTH) for l in first(d_ir, MAX_LINES)],
                String[first(l, MAX_LINE_LENGTH) for l in first(r_ir, MAX_LINES)],
            )
        end
        push!(out, (string(Tuple{F, TT.parameters...}), lines, rlines, at_build))
    end
    return out
end

# the deliberate controls: this file's and the hook-based ones of test/device_ir_tests.jl
# (PottsDynamics)
function iscontrol(sig)
    return occursin("DeviceIRScan.gpu_scan_", sig) ||
        occursin(r"DeviceIR(?:#\d+\")?\.gpu_devir_", sig)
end

# The D-157 carve-out: kernels whose Float64 a user declared (a group's
# `compute_type` or `solver_type`, a field's `lattice_storage` of Float64) are registered in
# LatticeFields' Exec registry, and the check skips exactly those
function _exec()
    k = findfirst(id -> id.name == "LatticeFields", collect(keys(Base.loaded_modules)))
    return if k === nothing
        nothing
    else
        Base.loaded_modules[collect(keys(Base.loaded_modules))[k]].Exec
    end
end
registered(sig) = (E = _exec(); E !== nothing && E.float64_registered(sig))

"""Run the controls, test every listed kernel's verdict; record the signatures for the
coverage check."""
function check(suite::AbstractString)
    @testset "device IR: no `double` or runtime calls in compiled kernels ($suite)" begin
        run_controls!()
        res = verdicts()
        # the check itself raised no error while a kernel was built
        @test isempty(CHECK_ERRORS)
        isempty(CHECK_ERRORS) ||
            @error "device IR: the build-time check failed" errors = first(CHECK_ERRORS, 4)
        ctl = filter(r -> iscontrol(r[1]), res)
        # control: all three listed, and checked when they were built
        scan_ctl = filter(r -> occursin("DeviceIRScan.gpu_scan_", r[1]), ctl)
        @test length(scan_ctl) == 3
        @test all(r -> r[4], scan_ctl)
        @test count(r -> !isempty(r[2]), ctl) == count(r -> occursin("f64", r[1]), ctl) >= 2
        # flagged ⇔ Float64; controls must also emit zero runtime Julia calls
        @test all(r -> occursin("f64", r[1]) == !isempty(r[2]), ctl)
        @test all(r -> isempty(r[3]), ctl)
        reg = filter(r -> !iscontrol(r[1]) && registered(r[1]), res)
        real = filter(r -> !iscontrol(r[1]) && !registered(r[1]), res)
        # a filtered run (POTTS_TEST_FILTERED, set by the test runner) may compile none of
        # the suite's kernels: then only the controls are checked
        if PottsDeviceSelect.skip_empty_scan(length(real))
            @info "device IR ($suite): no kernel of the suite compiled on this filtered \
                run; only the controls were checked"
            @test_skip length(real) > 0
        else
            @test length(real) > 0
        end
        if !isempty(reg)
            # the carve-out is used (a registered kernel holds `double`), and without the
            # registry those kernels are flagged (negative control: the registry entries
            # removed)
            @test any(r -> !isempty(r[2]), reg)
            E = _exec()
            saved = copy(E.FLOAT64_KERNELS)
            empty!(E.FLOAT64_KERNELS)
            flagged = count(r -> !isempty(r[2]) && !registered(r[1]), reg)
            union!(E.FLOAT64_KERNELS, saved)
            @test flagged > 0
            @info "device IR: declared Float64 kernels skipped ($suite)" kernels = length(
                reg
            ) with_double = count(
                r -> !isempty(r[2]), reg
            )
        end
        for (sig, d, rt, _) in real
            @test isempty(d)
            isempty(d) ||
                @error "device IR: `double` in a \
                    kernel" kernel = first(sig, 2000) lines = d
            @test isempty(rt)
            isempty(rt) ||
                @error "device IR: runtime Julia call in a \
                    kernel" kernel = first(sig, 2000) lines = rt
        end
        @info "device IR ($suite)" kernels = length(real) with_double = count(
            r -> !isempty(r[2]), real
        ) with_runtime = count(r -> !isempty(r[3]), real) checked_at_build = count(
            r -> r[4], res
        ) rebuilt = count(r -> !r[4], res) builds = BUILT[]
        dir = get(ENV, "POTTS_DEVICE_IR_DIR", "")
        isempty(dir) || write(joinpath(dir, "$suite.txt"), join((r[1] for r in real), '\n'))
    end
    return nothing
end

end # module DeviceIRScan
