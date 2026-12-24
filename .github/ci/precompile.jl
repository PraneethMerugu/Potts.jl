# Precompile test environments for a CPU runner without the GPU packages.
# Usage: julia --startup-file=no .github/ci/precompile.jl ENV...
#
# `Pkg.precompile()` builds every dependency of an environment and every extension whose
# triggers are in it, so on a CPU runner it builds AMDGPU, Metal, GPUCompiler's GPU targets
# and the AMDGPU extensions of PottsDynamics and PottsModels, which no CPU test loads
# (test/shared/devices.jl loads a GPU package only when POTTS_GPU names one). This script
# passes the direct dependencies of each environment without the GPU packages to
# `Pkg.precompile(names)`, which builds those packages, their dependencies, and only the
# extensions whose triggers are all among them. A test that loads anything else compiles it
# when it loads it. The process's flags apply, so `julia --check-bounds=yes` builds the
# check-bounds caches.
using Pkg: Pkg
using TOML: TOML

const GPU_PACKAGES = ("AMDGPU", "Metal", "CUDA", "oneAPI", "ROCmDeviceLibs_jll")

function cpu_deps(env::AbstractString)
    project = TOML.parsefile(joinpath(env, "Project.toml"))
    names = sort!(collect(keys(get(project, "deps", Dict{String, Any}()))))
    # the package itself, when the environment is a package
    haskey(project, "name") && push!(names, project["name"])
    return filter(n -> !(n in GPU_PACKAGES), names)
end

function main(envs)
    isempty(envs) && throw(ArgumentError("give at least one environment"))
    for env in envs
        names = cpu_deps(env)
        println("Precompiling $env without ", join(GPU_PACKAGES, ", "))
        Pkg.activate(env; io = devnull)
        Pkg.precompile(names)
    end
    return nothing
end

abspath(PROGRAM_FILE) == @__FILE__() && main(ARGS)
