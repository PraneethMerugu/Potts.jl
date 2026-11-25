# ROCm device waits (D-179). AMDGPU.jl's default `synchronize`, which `KernelAbstractions.
# synchronize` and every `copyto!` to the host make, spins 256 times and then waits for a
# HIP host callback through Julia's event loop: a read point right after `step!` took
# ~13 ms on the OpenVT lifecycle models (2026-10-08, NucBox). Here the host spins on the
# stream's `hipStreamQuery` (`CorePotts._spin_until`: a GC safepoint every turn, a `yield`
# every few thousand, an error after the timeout) and then calls `hipStreamSynchronize`,
# which returns at once and reports a stream error; device→host copies are enqueued
# `async = true` and waited for the same way. The HIP entry points are called raw through
# their addresses: AMDGPU's wrappers (`HIP.isdone`, `synchronize(; blocking = true)`)
# allocate 16 B per call, and a warm wait here allocates nothing.
module CorePottsAMDGPUExt

using AMDGPU: AMDGPU, ROCArray, ROCBackend
using CorePotts: CorePotts
using KernelAbstractions: KernelAbstractions

const HIP_SUCCESS = UInt32(0)
const HIP_ERROR_NOT_READY = UInt32(600)

"""Addresses of `hipStreamQuery` and `hipStreamSynchronize` (resolved on first use: the
library is found when AMDGPU initializes, and not at all without ROCm)."""
struct HIPCalls
    query::Ptr{Cvoid}
    sync::Ptr{Cvoid}
end
const HIP_CALLS = Ref(HIPCalls(C_NULL, C_NULL))

function hip_calls()
    h = HIP_CALLS[]
    h.query == C_NULL || return h
    return HIP_CALLS[] = resolve_hip_calls()
end
@noinline function resolve_hip_calls()
    Libdl = Base.Libc.Libdl
    lib = Libdl.dlopen(AMDGPU.libhip)
    return HIPCalls(
        Libdl.dlsym(lib, :hipStreamQuery),
        Libdl.dlsym(lib, :hipStreamSynchronize)
    )
end

"""`done()` for `_spin_until`: the stream has no work left (any answer but "not ready":
an error is then reported by the synchronize that follows)."""
struct StreamDone
    query::Ptr{Cvoid}
    stream::Ptr{Cvoid}
end
(d::StreamDone)() = ccall(d.query, UInt32, (Ptr{Cvoid},), d.stream) != HIP_ERROR_NOT_READY

@noinline hip_failed(code) = throw(AMDGPU.HIP.HIPError(AMDGPU.HIP.hipError_t(code)))

function CorePotts._device_wait(::ROCBackend; timeout::Real = CorePotts.DEVICE_WAIT_TIMEOUT)
    s = AMDGPU.stream()
    h = hip_calls()
    handle = Ptr{Cvoid}(s.stream)
    CorePotts._spin_until(StreamDone(h.query, handle), timeout)
    code = ccall(h.sync, UInt32, (Ptr{Cvoid},), handle)
    code == HIP_SUCCESS || hip_failed(code)
    # a kernel exception, as `synchronize` reports it
    AMDGPU.throw_if_exception(s.device)
    return nothing
end

# Device→host copies: enqueued on the task's stream without AMDGPU's wait, then waited for.
# The stream is drained first: an async copy into pageable host memory may itself block in
# HIP until earlier work finishes, with no yield (a hostcall kernel would deadlock) and no
# timeout, so the copy is only enqueued on an idle stream.
function CorePotts._copy_to_host!(
        dst::Array{T}, doff::Integer, src::ROCArray{T}, soff::Integer, n::Integer
    ) where {T}
    CorePotts._device_wait(ROCBackend())
    copyto!(dst, doff, src, soff, n; async = true)
    CorePotts._device_wait(ROCBackend())
    return dst
end
function CorePotts._copy_to_host!(dst::Array{T}, src::ROCArray{T}) where {T}
    return CorePotts._copy_to_host!(dst, 1, src, 1, length(src))
end
function CorePotts._host_copy(a::ROCArray{T, N}) where {T, N}
    return CorePotts._copy_to_host!(Array{T, N}(undef, size(a)), a)
end

# Frames (`FrameWritingCallback`): the copy into a pinned host buffer is enqueued on the
# task's stream without a wait, and an event recorded after it tells the writer task when
# the copies are done. The writer task spins on the event (`_spin_until`: it yields, so a
# single thread still runs the rest of the program). AMDGPU has no public API for events or
# for unpinning: `HIP.HIPEvent`, `HIP.isdone` and `Mem.unpin` are its internals, kept here.
# Pinning goes through KernelAbstractions' documented `pagelock!` (AMDGPU's `Mem.pin`), and
# it is done only here, next to the unpin.
function CorePotts._frame_copy_async!(dst::Array{T}, src::ROCArray{T}) where {T}
    copyto!(dst, 1, src, 1, length(src); async = true)
    return nothing
end
CorePotts._frame_copied(::ROCBackend) = AMDGPU.HIP.HIPEvent(AMDGPU.stream())

"""`done()` for `_spin_until`: the event's work is done (an error is raised by `isdone`)."""
struct EventDone
    event::AMDGPU.HIP.HIPEvent
end
(d::EventDone)() = AMDGPU.HIP.isdone(d.event)

function CorePotts._wait_frame_copied(e::AMDGPU.HIP.HIPEvent)
    CorePotts._spin_until(EventDone(e), CorePotts.DEVICE_WAIT_TIMEOUT)
    return nothing
end
function CorePotts._pin!(b::ROCBackend, a::Array)
    KernelAbstractions.pagelock!(b, a)
    return nothing
end
CorePotts._unpin!(::ROCBackend, a::Array) = (AMDGPU.Mem.unpin(pointer(a)); nothing)

# A launch whose workgroup exceeds the kernel's limit: HIP refuses its configuration
# (`hipErrorInvalidConfiguration` or `hipErrorInvalidValue`) or its resources
# (`hipErrorLaunchOutOfResources`)
function CorePotts._workgroup_limit_error(e::AMDGPU.HIP.HIPError)
    H = AMDGPU.HIP
    return e.code in (
        H.hipErrorInvalidConfiguration, H.hipErrorInvalidValue,
        H.hipErrorLaunchOutOfResources,
    )
end

"""
The workgroups of `L` lanes that the device runs at once for the compiled kernel: HIP's
resident workgroups per compute unit for the kernel's registers and workgroup memory
(`hipModuleOccupancyMaxActiveBlocksPerMultiprocessor`, no dynamic workgroup memory)
times the device's compute units.
"""
function CorePotts._concurrent_groups(
        obj::KernelAbstractions.Kernel{<:ROCBackend}, L, args...
    )
    ndrange, _, iterspace, _ = KernelAbstractions.launch_config(obj, L, nothing)
    ctx = KernelAbstractions.mkcontext(obj, ndrange, iterspace)
    k = AMDGPU.@roc launch = false obj.f(ctx, args...)
    n = Ref{Cint}(0)
    H = AMDGPU.HIP
    H.hipModuleOccupancyMaxActiveBlocksPerMultiprocessor(n, k.fun, Cint(L), Csize_t(0))
    units = H.attribute(AMDGPU.device(), H.hipDeviceAttributeMultiprocessorCount)
    return Int(n[]) * Int(units)
end

end # module CorePottsAMDGPUExt
