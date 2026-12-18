# Kernel data errors (D-403): a copy-step function that captures a host object cannot run in
# a CheckerboardCPM kernel. The launch raises a short `_KernelDataError` that names the
# field, its type and the fix; the compiler's error follows. The check matches GPUCompiler's
# error names (2.29.0, src/kernel_errors.jl): if an update renames them, the original error
# comes through and this item fails.

@testsetup module CP_kernel_data
using Test, CorePotts
using CorePotts: commit_volume!
include("shared/gg_model.jl")
include("shared/export_all.jl")
end

@testitem "kernel data errors: a commit! that captures a host Vector" setup = [
    CP_kernel_data,
] tags = [:corepotts, :kernel_data] begin
    σ, kinds = blocks((30, 30), 5)
    lat = Lattice((30, 30))
    # a closure over a host array (the item's top level is global scope: build it in a
    # function so that `seen` is captured, not read as a global)
    function counting_commit(seen)
        return function (st, p, prop, ctx)
            commit_volume!(st, p, prop, ctx)
            seen[prop.target] += 1.0
            return nothing
        end
    end
    f = CPMFunction(
        gg_delta_H; commit! = counting_commit(zeros(900)), temperature = gg_temperature
    )
    prob = PottsProblem(f, initial_state(σ, kinds), lat, (0, 3), gg_params())
    err = try
        solve(prob, CheckerboardCPM())
        nothing
    catch e
        e
    end
    @test err isa CorePotts._KernelDataError
    if err isa CorePotts._KernelDataError
        text = sprint(showerror, err)
        line = first(split(text, '\n'))
        @test startswith(line, "KernelDataError: a kernel argument is not plain data: \
            `f.commit!` is a closure")
        @test occursin("whose field `seen` is a `Vector{Float64}`, a host object", line)
        @test endswith(line, CorePotts._FIX_CAPTURE)
        # GPUCompiler prints "GPU compilation of … failed" and then the KernelError
        @test occursin("The compiler's error:\nGPU compilation of", text)
        @test occursin("\nKernelError: passing non-bitstype argument", text)
        @test occursin("Stacktrace:", text)
    end
    # the same commit on the host path (SequentialCPM) runs
    @test solve(prob, SequentialCPM()).retcode == ReturnCode.Success
end

@testitem "kernel data errors: a host object in the parameters" setup = [
    CP_kernel_data,
] tags = [:corepotts, :kernel_data] begin
    σ, kinds = blocks((30, 30), 5)
    lat = Lattice((30, 30))
    # a `Dict` stays a host object (KernelAbstractions 0.10 converts a `Ref` to a device
    # reference, which is plain data)
    p = (; gg_params()..., k = Dict(:a => 1.0))
    prob = PottsProblem(GG, initial_state(σ, kinds), lat, (0, 3), p)
    err = try
        solve(prob, CheckerboardCPM())
        nothing
    catch e
        e
    end
    @test err isa CorePotts._KernelDataError
    if err isa CorePotts._KernelDataError
        line = first(split(sprint(showerror, err), '\n'))
        @test occursin("`p.k` is a `Dict{Symbol, Float64}`", line)
        @test occursin("a host object", line)
        @test endswith(line, CorePotts._FIX_PARAMS)
    end
end

@testitem "kernel data errors: other compile errors pass through" setup = [
    CP_kernel_data,
] tags = [:corepotts, :kernel_data] begin
    # kernel code that fails to compile for a reason other than data (a dynamic call): the
    # compiler's error reaches the caller as it is
    dyn_temperature(st, p, prop, ctx) = Float64(Base.inferencebarrier(p.T))
    σ, kinds = blocks((30, 30), 5)
    lat = Lattice((30, 30))
    f = CPMFunction(gg_delta_H; temperature = dyn_temperature)
    prob = PottsProblem(f, initial_state(σ, kinds), lat, (0, 3), gg_params())
    err = try
        solve(prob, CheckerboardCPM())
        nothing
    catch e
        e
    end
    @test !(err isa CorePotts._KernelDataError)
    @test nameof(typeof(err)) === :InvalidIRError
    @test nameof(Base.moduleroot(parentmodule(typeof(err)))) === :GPUCompiler
end
