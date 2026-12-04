# Writes kaimon.toml, the Kaimon test profiles (one per test group), at the root and in each
# lib/<Package> from its test/test_groups.toml. Run it after editing a test_groups.toml:
#
#     julia --project=test test/runner/kaimon_profiles.jl
#
# The test "every kaimon.toml is the generator's output" (test/test_runner_tests.jl) fails
# until the files match.
include(joinpath(@__DIR__, "PottsTestRunner.jl"))

let root = dirname(dirname(@__DIR__))
    libs = joinpath(root, "lib")
    dirs = [joinpath(root, "test")]
    for p in readdir(libs)
        dir = joinpath(libs, p, "test")
        isfile(joinpath(dir, "test_groups.toml")) && push!(dirs, dir)
    end
    for dir in dirs
        path = joinpath(dirname(dir), "kaimon.toml")
        write(path, PottsTestRunner.kaimon_toml(dir))
        println("wrote ", relpath(path, root))
    end
end
