# Metal has no 64-bit atomic add (D-253): the mask counters and the `@convert_sites` scratch
# of a lattice above 2³¹ − 1 sites need one, so `init` refuses such a run there, and the
# device lifecycle's counter (unused without a mask that follows the state) stays Int32.
module CorePottsMetalExt

using CorePotts: CorePotts
using Metal: Metal, MetalBackend

CorePotts._atomic64(::MetalBackend) = false

"""
The workgroups of `L` lanes that the GPU runs at once for the compiled kernel. Metal has
no residency query, so the pipeline's `maxTotalThreadsPerThreadgroup` (the threads one
threadgroup of this kernel may hold, limited by its registers) stands for the threads a
core holds for it: that many threads in workgroups of `L`, times the GPU cores (IOKit's
`gpu-core-count`, `Metal.num_gpu_cores`). Untested: written without a Mac.
"""
function CorePotts._concurrent_groups(::MetalBackend, obj, L, args...)
    ctx = CorePotts._launch_context(obj, L)
    k = Metal.@metal launch = false obj.f(ctx, args...)
    cores = Metal.num_gpu_cores()  # 0 when IOKit does not answer
    cores > 0 || throw(ArgumentError("Metal gives no GPU core count; pass `groups`"))
    return cores * max(1, Int(k.pipeline.maxTotalThreadsPerThreadgroup) ÷ L)
end

# Batched ensembles (ensembles.jl), as on ROCm: the arena's arrays are views of its
# memory, and a device array moves by a byte offset to another replica's record. Untested:
# written without a Mac, so a Metal ensemble batches only with an explicit
# `EnsembleBatched()` (no `_auto_batched_supported` method).
CorePotts._arena_supported(::MetalBackend) = true
function CorePotts._arena_slice_array(
        arena::Metal.MtlArray{UInt8, 1}, ::Type{T}, dims::Dims, off::Int
    ) where {T}
    return Metal.GPUArrays.derive(T, arena, dims, div(off, CorePotts._esize(T)))
end
@inline function CorePotts._slice_device_array(
        a::Metal.MtlDeviceArray{T, N, A}, off::Int
    ) where {T, N, A}
    return Metal.MtlDeviceArray{T, N, A}(a.shape, a.ptr + off, a.maxsize - off)
end

end
