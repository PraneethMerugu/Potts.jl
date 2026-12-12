# The kernel-argument budget of CUDA (4 KiB), which bounds kernel fusion. Not verified on a
# device: written without an NVIDIA GPU.
module LatticeFieldsCUDAExt

using CUDA: CUDABackend
using LatticeFields: Exec

# CUDA documents 4096 bytes for a kernel's parameters before CUDA 12.1; 12.1 and later
# allow 32764 bytes on Volta and newer GPUs
# (https://developer.nvidia.com/blog/cuda-12-1-supports-large-kernel-parameters). 4096
# bytes holds on every supported toolkit and GPU.
Exec.kernel_argument_bytes(::CUDABackend) = 4096

end
