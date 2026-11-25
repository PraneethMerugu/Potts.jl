# Metal has no 64-bit atomic add (D-253): the mask counters and the `@convert` scratch of a
# lattice above 2³¹ − 1 sites need one, so `init` refuses such a run there, and the device
# lifecycle's counter (unused without a mask that follows the state) stays Int32.
module CorePottsMetalExt

using CorePotts: CorePotts
using KernelAbstractions: KernelAbstractions
using Metal: Metal, MetalBackend

CorePotts._atomic64(::MetalBackend) = false

# A launch whose threadgroup exceeds the pipeline's limit (Metal.jl's launch check)
CorePotts._workgroup_limit_error(e::ArgumentError) =
    startswith(e.msg, "Number of threads in group")

"""
The workgroups of `L` lanes that the GPU runs at once for the compiled kernel. Metal has
no residency query, so the pipeline's `maxTotalThreadsPerThreadgroup` (the threads one
threadgroup of this kernel may hold, limited by its registers) stands for the threads a
core holds for it: that many threads in workgroups of `L`, times the GPU cores (IOKit's
`gpu-core-count`, `Metal.num_gpu_cores`). Untested: written without a Mac.
"""
function CorePotts._concurrent_groups(::MetalBackend, obj, L, args...)
    ndrange, _, iterspace, _ = KernelAbstractions.launch_config(obj, L, nothing)
    ctx = KernelAbstractions.mkcontext(obj, ndrange, iterspace)
    k = Metal.@metal launch = false obj.f(ctx, args...)
    cores = Metal.num_gpu_cores()  # 0 when IOKit does not answer
    cores > 0 || throw(ArgumentError("Metal gives no GPU core count; pass `groups`"))
    return cores * max(1, Int(k.pipeline.maxTotalThreadsPerThreadgroup) ÷ L)
end

end
