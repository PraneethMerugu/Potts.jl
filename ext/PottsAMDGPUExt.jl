# Loading AMDGPU invalidates much of Potts' precompiled code (methods of Symbolics,
# GPUArrays and BFloat16s that AMDGPU's load brings in), so a session that loads it
# recompiled the whole symbolic pipeline on its first model (about 15 s on the PC; PG-11).
# This extension reruns Potts' compile workload with AMDGPU loaded, on the host, so that
# code is cached again.
#
# Potts loads before AMDGPU here, as in a session that follows the docs (`using Potts`, then
# the GPU package). An extension's precompile process loads its packages in the order of
# its `using` lines, and the cache keeps only the code that this order invalidated. Loading
# AMDGPU after Potts invalidates more of Potts' code than a cache check of Potts after
# AMDGPU rejects, so with AMDGPU first here, a Potts-first session recompiled about 7 s of
# the symbolic pipeline (construct, `mtkcompile`, `PottsProblem`). A session that loads
# AMDGPU first recompiles less than 1 s (Potts' initial state).
module PottsAMDGPUExt

using Potts: Potts
using AMDGPU: AMDGPU
using PrecompileTools: PrecompileTools

PrecompileTools.@compile_workload begin
    Potts._precompile_workload()
end

end
