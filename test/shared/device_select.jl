# Which device backend the environment requests (D-157), without loading any GPU package:
# `POTTS_GPU` = "" | "metal" | "rocm". The one resolution rule, used by `devices.jl` (which
# then loads the package) and by the test runner (test/runner/PottsTestRunner.jl, which
# must not load one). Also the rule of the device IR scan (device_ir_scan.jl) for a filtered
# run, here so that the runner's tests check it without a device.
module PottsDeviceSelect

function requested(env = ENV)
    gpu = lowercase(strip(get(env, "POTTS_GPU", "")))
    gpu in ("", "metal", "rocm") ||
        error("POTTS_GPU must be \"\", \"metal\" or \"rocm\"; got \"$gpu\"")
    return gpu
end

# Whether a device IR scan that found `nreal` kernels of its suite records its "at least one
# kernel" assertion as skipped: only when it found none and the test runner marked the run
# filtered (POTTS_TEST_FILTERED = "true": a name pattern, tags, a file or a shard narrows
# the items, which may then compile no kernel of the suite). Unset or any other value keeps
# the assertion.
skip_empty_scan(nreal::Integer, env = ENV) =
    nreal == 0 && get(env, "POTTS_TEST_FILTERED", "") == "true"

end # module PottsDeviceSelect
