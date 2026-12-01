# CUDA's answer to the site walk's grid (`CorePotts._concurrent_groups`). Untested: written
# without an NVIDIA GPU.
module CorePottsCUDAExt

using CorePotts: CorePotts
using CUDA: CUDA, CUDABackend
using KernelAbstractions: KernelAbstractions

"""
The workgroups of `L` lanes that the device runs at once for the compiled kernel: CUDA's
resident blocks per multiprocessor for the kernel's registers and shared memory
(`cuOccupancyMaxActiveBlocksPerMultiprocessor`, no dynamic shared memory) times the
device's multiprocessors.
"""
function CorePotts._concurrent_groups(::CUDABackend, obj, L, args...)
    ndrange, _, iterspace, _ = KernelAbstractions.launch_config(obj, L, nothing)
    ctx = KernelAbstractions.mkcontext(obj, ndrange, iterspace)
    k = CUDA.@cuda launch = false obj.f(ctx, args...)
    n = CUDA.active_blocks(k.fun, L; shmem = 0)
    units = CUDA.attribute(CUDA.device(), CUDA.DEVICE_ATTRIBUTE_MULTIPROCESSOR_COUNT)
    return Int(n) * Int(units)
end

end # module CorePottsCUDAExt
