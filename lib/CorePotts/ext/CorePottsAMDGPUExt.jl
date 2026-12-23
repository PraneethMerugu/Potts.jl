# ROCm: the pinning and release of the host buffers that frames use, and the site walk's
# grid. Waits, copies and events go through KernelAbstractions on every backend (D-341).
# KernelAbstractions has no release of a pinned buffer, and AMDGPU keeps its pins until
# `Mem.unpin`, so frames pin only here, next to the release.
module CorePottsAMDGPUExt

using AMDGPU: AMDGPU, ROCBackend
using CorePotts: CorePotts
using KernelAbstractions: KernelAbstractions

CorePotts._pin!(b::ROCBackend, a::Array) = (KernelAbstractions.pagelock!(b, a); nothing)
CorePotts._unpin!(::ROCBackend, a::Array) = (AMDGPU.Mem.unpin(pointer(a)); nothing)

"""
The workgroups of `L` lanes that the device runs at once for the compiled kernel: HIP's
resident workgroups per compute unit for the kernel's registers and workgroup memory
(`hipModuleOccupancyMaxActiveBlocksPerMultiprocessor`, no dynamic workgroup memory)
times the device's compute units.
"""
function CorePotts._concurrent_groups(::ROCBackend, obj, L, args...)
    ctx = CorePotts._launch_context(obj, L)
    k = AMDGPU.@roc launch = false obj.f(ctx, args...)
    n = Ref{Cint}(0)
    H = AMDGPU.HIP
    H.hipModuleOccupancyMaxActiveBlocksPerMultiprocessor(n, k.fun, Cint(L), Csize_t(0))
    units = H.attribute(AMDGPU.device(), H.hipDeviceAttributeMultiprocessorCount)
    return Int(n[]) * Int(units)
end

# Batched ensembles (ensembles.jl): the arena's arrays are views of its memory
# (`GPUArrays.derive`, the arena's own buffer, no copy), and a device array moves by a byte
# offset to another replica's record. The moved array keeps the size limit that the
# replica's own array converts with (`maxsize - offset` of its parent), so the two are
# equal bit for bit.
CorePotts._arena_supported(::ROCBackend) = true
# tested: `solve` without an ensemble algorithm may batch on ROCm (`_default_ensemble`)
CorePotts._auto_batched_supported(::ROCBackend) = true
# the free device memory bounds the replicas of one batch (`_batch_replica_max`)
CorePotts._device_free_memory(::ROCBackend) = AMDGPU.info()[1]
function CorePotts._arena_slice_array(
        arena::AMDGPU.ROCArray{UInt8, 1}, ::Type{T}, dims::Dims, off::Int
    ) where {T}
    return AMDGPU.GPUArrays.derive(T, arena, dims, div(off, CorePotts._esize(T)))
end
@inline function CorePotts._slice_device_array(
        a::AMDGPU.ROCDeviceArray{T, N, A}, off::Int
    ) where {T, N, A}
    return AMDGPU.ROCDeviceArray{T, N, A}(a.dims, a.ptr + off, a.maxsize - off)
end

end # module CorePottsAMDGPUExt
