# Loading AMDGPU invalidates much of PottsDynamics' precompiled code (methods of Symbolics,
# GPUArrays and BFloat16s that AMDGPU's load brings in), so a session that loads it
# recompiled the whole symbolic pipeline on its first model (about 15 s on the PC; PG-11).
# This extension reruns PottsDynamics' compile workload with AMDGPU loaded, on the host, so
# that code is cached again.
#
# PottsDynamics loads before AMDGPU here, as in a session that follows the docs
# (`using PottsDynamics`, then the GPU package). An extension's precompile process loads its
# packages in the order of its `using` lines, and the cache keeps only the code that this
# order invalidated. Loading AMDGPU after PottsDynamics invalidates more of PottsDynamics'
# code than a cache check of PottsDynamics after AMDGPU rejects, so with AMDGPU first here,
# a PottsDynamics-first session recompiled about 7 s of the symbolic pipeline (construct,
# `mtkcompile`, `PottsProblem`). A session that loads AMDGPU first now recompiles 1.11 s in
# its first `PottsProblem` (0.48 → 2.83 s) and 0.56 s in `init`; its total to the first MCS
# still drops (D-409, cost 2).
module PottsDynamicsAMDGPUExt

using PottsDynamics: PottsDynamics
using AMDGPU: AMDGPU
using PrecompileTools: PrecompileTools

PrecompileTools.@compile_workload begin
    PottsDynamics._precompile_workload()
end

end
