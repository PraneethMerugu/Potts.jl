# Frames on ROCm: a blocking copy could hang behind a user kernel that makes hostcalls

Draft (not opened). Parked by the #316 review (KA 0.10 port, PR 1).

## What

`FrameWritingCallback` copies each device leaf into a host buffer with
`KernelInterface.copyto!` (`lib/CorePotts/src/frames.jl:240`, called from `_LeafCopy` at
`:285-295`), without draining the queue first. The comment there says: "the library's
kernels make no hostcalls, and a drain would stop a truly async copy from overlapping the
run".

On AMDGPU 2.13 that copy is `hipMemcpyWithStream`, which blocks the host thread until the
copy is done (frames.jl header). If a kernel queued before the copy makes a hostcall (a
device `@print`, a device-side malloc, or any hostcall-backed feature in a user kernel
reached through a model's phases), the hostcall needs the host to serve it, while the host
thread is blocked in the copy. That would hang.

`to_host` and the counted copies drain first with the cooperative `_device_wait`
(`KernelAbstractions.synchronize`), which avoids this (D-403 "Device wait").

## Status

Not observed. The library's own kernels make no hostcalls. Untested on ROCm with a
user kernel that makes hostcalls.

## Options

1. Drain before the frame copy on ROCm too (costs the overlap, which AMDGPU 2.13's
   blocking copy does not give anyway).
2. Keep the copy undrained and document that models with hostcall kernels must not use
   `FrameWritingCallback` on ROCm.
3. A ROCm reproducer first: a phase kernel with a device `@print` plus a
   `FrameWritingCallback`, on the gfx1151 box.

Recommendation: 3, then 1 if it reproduces. The overlap is lost under AMDGPU 2.13 anyway.
