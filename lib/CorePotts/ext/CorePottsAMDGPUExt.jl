# ROCm: the pinning and release of the host buffers that frames use, and the site walk's
# grid. Waits, copies and events go through KernelInterface on every backend (D-341).
# KernelInterface has no release of a pinned buffer, and AMDGPU keeps its pins until
# `Mem.unpin`, so frames pin only here, next to the release.
module CorePottsAMDGPUExt

using AMDGPU: AMDGPU, ROCBackend
using CorePotts: CorePotts
using KernelInterface: KernelInterface

CorePotts._pin!(b::ROCBackend, a::Array) = (KernelInterface.pagelock!(b, a); nothing)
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

end # module CorePottsAMDGPUExt
