# Loading AMDGPU invalidates much of the precompiled code of the models (see PottsDynamics'
# PottsDynamicsAMDGPUExt; PG-11). This extension reruns PottsModels' compile workload with AMDGPU
# loaded, on the host, so the first problem and MCS of a session reuse cached code again.
# PottsModels loads before AMDGPU, as in a session that follows the docs: the cache keeps
# the code that this order invalidates (see PottsDynamicsAMDGPUExt).
module PottsModelsAMDGPUExt

using PottsModels: PottsModels
using AMDGPU: AMDGPU
using PrecompileTools: PrecompileTools

PrecompileTools.@compile_workload begin
    PottsModels._precompile_workload()
end

end
