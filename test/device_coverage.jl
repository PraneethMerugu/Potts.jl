# Coverage of the full no-`double` scan (D-157): every device kernel (`@kernel`, as its
# `gpu_*` function) and every launch body (`*_body!`) defined in CorePotts must appear in
# the kernels the GPU group compiled on ROCm (the union of the CorePotts and PottsDynamics suites'
# scans, `test/shared/device_ir_scan.jl`), or be on the allowlist below with its reason. A
# new kernel or body that the GPU group never compiles fails here.
# Runs on ROCm after both suites, with `POTTS_DEVICE_IR_DIR` set: in `GROUP=GPU`, and once
# in the gate after its two GPU lanes (`rocm_check` in test/test_groups.toml, `D-375`).
using Test
using CorePotts: CorePotts

# name => why the ROCm GPU group cannot compile it (empty since the claiming checkerboard's
# bodies went with it)
const ALLOWLIST = Dict{String, String}()

@testset "device IR: every CorePotts kernel and launch body is scanned" begin
    dir = get(ENV, "POTTS_DEVICE_IR_DIR", "")
    files = if isempty(dir)
        String[]
    else
        filter(f -> endswith(f, ".txt"), readdir(dir; join = true))
    end
    @test length(files) == 2                                 # both suites wrote their scan
    sigs = join(read.(files, String), '\n')
    defined = sort!(
        [
            string(n)
                for n in names(CorePotts; all = true)
                if (startswith(string(n), "gpu_") || endswith(string(n), "_body!")) &&
                isdefined(CorePotts, n) && getfield(CorePotts, n) isa Function
        ]
    )
    function seen(n)
        return occursin(
            Regex("CorePotts\\." * replace(n, "!" => "\\!") * "(?![\\w!])"),
            sigs
        )
    end
    missing_ = filter(n -> !seen(n) && !haskey(ALLOWLIST, n), defined)
    stale = filter(n -> !(n in defined) || seen(n), collect(keys(ALLOWLIST)))
    @info "device IR coverage" defined = length(defined) scanned = count(
        seen,
        defined
    ) allowlisted = length(ALLOWLIST)
    # control: the enumeration finds them
    @test length(defined) > 20
    @test isempty(missing_)
    isempty(missing_) ||
        @error "device IR: kernels or bodies the GPU group never compiled" missing_
    # an allowlist entry that is now covered or gone
    @test isempty(stale)
    isempty(stale) || @error "device IR: stale allowlist entries" stale
end
