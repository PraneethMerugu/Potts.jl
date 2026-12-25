# The test runner itself (test/runner/PottsTestRunner.jl): its group tables and their
# errors, the qa rule, shards, the item-name pattern and its flags. Nothing here runs test
# items through ReTestItems: every check stops before ReTestItems runs. The PottsModels
# file runner (shared/pottsmodels_test_file.jl) runs the items of a fixture file.

@testsetup module TestRunnerSetup
using Test
include(joinpath(@__DIR__, "runner", "PottsTestRunner.jl"))

const ROOT = dirname(@__DIR__)
const TESTDIRS = Dict(
    "PottsDynamics" => joinpath(ROOT, "test"),
    (
        p => joinpath(ROOT, "lib", p, "test") for p in
            ("CorePotts", "LatticeFields", "LatticePDE", "PottsModels")
    )...,
)

# a test directory with this test_groups.toml and nothing else
function table_dir(toml::AbstractString)
    dir = mktempdir()
    write(joinpath(dir, "test_groups.toml"), toml)
    return dir
end

# the ArgumentError that `f` throws, as text
function argument_error(f)
    try
        f()
    catch e
        e isa ArgumentError && return sprint(showerror, e)
        rethrow()
    end
    return error("no ArgumentError was thrown")
end

# A testset that keeps its results and records itself only into a parent of its own kind:
# the lane testsets of a gate run land here, and a failing lane does not fail the item.
mutable struct Collect <: Test.AbstractTestSet
    description::String
    results::Vector{Any}
end
Collect(description; kw...) = Collect(description, Any[])
Test.record(ts::Collect, t) = (push!(ts.results, t); t)
function Test.finish(ts::Collect; kw...)
    if Test.get_testset_depth() > 0
        parent = Test.get_testset()
        parent isa Collect && Test.record(parent, ts)
    end
    return ts
end

# A lane launcher for the gate tests: it logs one line when a process starts and one when
# it ends (lane, group (`-` for none), time, the variables a lane must and must not see),
# then sleeps and exits as its GROUP says: `fail` exits 3, `slow` sleeps 30 s, any other
# group sleeps 1 s. The groups `g1` and `g2` write `<group>.txt` into POTTS_DEVICE_IR_DIR,
# as the two device suites write their scans. Run on `check.jl` (the gate's device check),
# it exits 0 when that directory holds exactly two `.txt` files, else 4.
const STUB = raw"""
#!/bin/bash
case " $* " in *Pkg.precompile*) echo "precompile" >> "$STUB_LOG"; exit 0 ;; esac
now() { date +%s.%N; }
g=${GROUP:--}
echo "start $POTTS_LANE_NAME $g $(now) shard=${POTTS_TEST_SHARD:-} \
cpu=${POTTS_LANE_CPU:-} run_id=${KAIMON_TEST_RUN_ID:-} profile=${KAIMON_TEST_PROFILE:-} \
ir=${POTTS_DEVICE_IR_DIR:-}" >> "$STUB_LOG"
case $g in fail) s=0.5; code=3 ;; slow) s=30; code=0 ;; *) s=1; code=0 ;; esac
case $g in g1|g2) echo "scan of $g" > "$POTTS_DEVICE_IR_DIR/$g.txt" ;; esac
case " $* " in *check.jl*)
    n=$(find "$POTTS_DEVICE_IR_DIR" -maxdepth 1 -name '*.txt' | wc -l)
    s=0.2; [ "$n" -eq 2 ] && code=0 || code=4 ;;
esac
sleep "$s"
echo "end $POTTS_LANE_NAME $g $(now)" >> "$STUB_LOG"
exit "$code"
"""

# a gate table with a device check: two lanes of the set DEV that write the IR scans (only
# when a pattern selects them) and one host lane, all at once
const CHECK_FIXTURE = """
all = ["a"]
[a]
tags = ["a"]
[g1]
tags = ["g1"]
[g2]
tags = ["g2"]
[g_nowrite]
tags = ["g_nowrite"]
[fail]
tags = ["fail"]
[Gate]
max_lanes = 3
lane_timeout = 5
rocm_check = "check.jl"
rocm_check_set = "DEV"
[[Gate.lanes]]
name = "D1"
set = "DEV"
group = "g1"
default = false
[[Gate.lanes]]
name = "D2"
set = "DEV"
group = "g2"
default = false
[[Gate.lanes]]
name = "H1"
group = "a"
"""

# a gate table with five lanes, at most two at once, three seconds per process
const GATE_FIXTURE = """
all = ["a"]
[a]
tags = ["a"]
[b]
tags = ["b"]
[fail]
tags = ["fail"]
[slow]
tags = ["slow"]
[Gate]
max_lanes = 2
lane_timeout = 3
[[Gate.lanes]]
name = "L1"
group = "a"
[[Gate.lanes]]
name = "L2"
group = "fail"
[[Gate.lanes]]
name = "L3"
groups = ["a", "fail", "b"]
[[Gate.lanes]]
name = "L4"
group = "slow"
[[Gate.lanes]]
name = "L5"
group = "b"
shard = "2/3"
"""

# the stub's log as (event, lane, group, time, fields) tuples
function stub_events(log)
    out = []
    for line in readlines(log)
        line == "precompile" && continue
        w = split(line)
        push!(out, (w[1], w[2], w[3], parse(Float64, w[4]), join(w[5:end], ' ')))
    end
    return out
end

include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "test runner: every package's group table loads" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    for (pkg, dir) in TESTDIRS
        t = PottsTestRunner.load_groups(dir)
        @test !isempty(t.settings["all"])
        @test all(in(keys(t.groups)), t.settings["all"])
    end
end

@testitem "test runner: a group table with an error throws" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    load(toml) = argument_error(() -> PottsTestRunner.load_groups(table_dir(toml)))
    @test occursin("unknown key \"tag\"", load("all = [\"a\"]\n[a]\ntag = [\"x\"]\n"))
    @test occursin("unknown setting \"worker\"", load("all = [\"a\"]\nworker = 2\n[a]\n"))
    @test occursin("missing the `all` list", load("[a]\ntags = [\"x\"]\n"))
    @test occursin("unknown group \"b\"", load("all = [\"b\"]\n[a]\n"))
    nodir = mktempdir()
    @test occursin(
        "no test_groups.toml", argument_error(() -> PottsTestRunner.load_groups(nodir))
    )
end

@testitem "test runner: an unknown GROUP lists the groups of its runner" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    # a package's runner takes plain group names only
    unknown(pkg) =
        argument_error(() -> PottsTestRunner.run_tests(TESTDIRS[pkg]; group = "nope"))
    lib = unknown("CorePotts")
    @test occursin("Unknown test GROUP = \"nope\"", lib)
    @test occursin("core", lib) && occursin("qa", lib)
    @test !occursin("<Package>_<group>", lib)
    # the root also takes <Package>_<group>
    root = unknown("PottsDynamics")
    @test occursin("<Package>_<group>", root) && occursin("CorePotts", root)
end

@testitem "test runner: qa = false drops the qa groups from All" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    for pkg in ("CorePotts", "LatticeFields", "LatticePDE", "PottsModels")
        t = PottsTestRunner.load_groups(TESTDIRS[pkg])
        @test "qa" in PottsTestRunner.all_groups(t, true)
        @test !("qa" in PottsTestRunner.all_groups(t, false))
        @test PottsTestRunner.is_qa_group(t.groups["qa"])
    end
    # the root's All runs the packages, which drop their own qa groups
    root = PottsTestRunner.load_groups(TESTDIRS["PottsDynamics"])
    @test PottsTestRunner.all_groups(root, false) == root.settings["all"]
end

@testitem "test runner: a named qa group runs its items whatever qa says" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    selected = PottsTestRunner.selected
    core = PottsTestRunner.load_groups(TESTDIRS["CorePotts"])
    models = PottsTestRunner.load_groups(TESTDIRS["PottsModels"])
    root = PottsTestRunner.load_groups(TESTDIRS["PottsDynamics"])
    for (t, item) in ((core, [:corepotts, :qa]), (models, [:pottsmodels, :qa]))
        @test selected([t.groups["qa"]], item; qa = false)
        @test selected([t.groups["qa"]], item; qa = true)
    end
    # a group that does not name qa skips its :qa items when qa is false
    @test !selected([root.groups["PottsDynamics"]], [:potts, :qa]; qa = false)
    @test selected([root.groups["PottsDynamics"]], [:potts, :qa]; qa = true)
    @test selected([root.groups["PottsDynamics"]], [:potts, :units]; qa = false)
    # the :makie items run in the Makie group only, whatever other tags they have
    makie = root.groups["Makie"]
    for tags in ([:makie], [:potts, :makie], [:potts, :makie, :qa])
        @test selected([makie], tags)
        for g in (
                "PottsDynamics", "PottsDynamics_core", "PottsDynamics_fields",
                "PottsDynamics_symbolic", "PottsDynamics_qa",
            )
            @test !selected([root.groups[g]], tags)
        end
    end
    @test !selected([makie], [:potts, :units])
    # a file run (no group) follows qa
    @test !selected([], [:potts, :qa]; qa = false)
    @test selected([], [:potts, :qa]; qa = true)
end

@testitem "test runner: device items need a device" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    selected = PottsTestRunner.selected
    g = [Dict{String, Any}()]                      # a group of every item
    @test !selected(g, [:gpu_only])
    @test selected(g, [:gpu_only]; gpu = "rocm")
    @test !selected(g, [:rocm]; gpu = "metal")
    @test selected(g, [:device])                   # names a device, runs on the CPU too
    @test !selected(g, [:x, :multithreaded])       # only in a group that names it
    @test selected(g, [:a, :b]; tags = [:b]) && !selected(g, [:a]; tags = [:b])
end

# shared/pottsmodels_test_file.jl, the runner of PottsModels files inside other suites
# (test/gpu_acceptance_tests.jl): its `only` and `tags` filters and the count it returns
@testitem "test runner: run_file runs and counts the items its filters select" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    include(joinpath(@__DIR__, "shared", "pottsmodels_test_file.jl"))
    file = joinpath(mktempdir(), "fixture_tests.jl")
    write(
        file, raw"""
        @testsetup module RunFileSetup
        const RAN = String[]
        export RAN
        end
        @testitem "host one" setup = [RunFileSetup] tags = [:a] begin
            push!(RAN, "host one")
        end
        @testitem "device one" setup = [RunFileSetup] tags = [:a, :device] begin
            push!(RAN, "device one")
        end
        @testitem "device two on the device" setup = [RunFileSetup] tags = [
            :a, :device,
        ] begin
            push!(RAN, "device two")
        end
        @testitem "untagged" setup = [RunFileSetup] begin
            push!(RAN, "untagged")
        end
        """
    )
    # (count returned, items that ran) for a fresh module
    function ran(; kw...)
        into = Module()
        n = PottsModelsTestFile.run_file(into, file; kw...)
        setup = invokelatest(getglobal, into, :RunFileSetup)
        return n, copy(invokelatest(getglobal, setup, :RAN))
    end
    @test ran() == (4, ["host one", "device one", "device two", "untagged"])
    @test ran(; tags = [:device]) == (2, ["device one", "device two"])
    @test ran(; tags = [:a]) == (3, ["host one", "device one", "device two"])
    # control: a tag no item carries runs nothing, and the count says so
    @test ran(; tags = [:devcie]) == (0, String[])
    @test ran(; only = r"on the device") == (1, ["device two"])
    @test ran(; only = r"one", tags = [:device]) == (1, ["device one"])
    @test ran(; items = false) == (0, String[])
end

@testitem "test runner: shards deal every file exactly once" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    dir = mktempdir()
    files = ["f$(i)_tests.jl" for i in 1:11]
    write(
        joinpath(dir, "shard_weights.toml"),
        "[seconds]\n" * join(("\"$f\" = $(12 - i)" for (i, f) in enumerate(files)), '\n'),
    )
    for n in (1, 2, 3, 11, 13)
        parts = PottsTestRunner.shards(dir, files, n)
        @test length(parts) == n
        @test sort(reduce(vcat, parts)) == sort(files)
    end
    # longest first, each to the least loaded shard
    parts = PottsTestRunner.shards(dir, files, 2)
    @test "f1_tests.jl" in parts[1] && "f2_tests.jl" in parts[2]
end

@testitem "test runner: a shard holds the files that define its items' setups" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    # b and c use a setup that a_tests.jl defines; d uses one from a setup file, which
    # ReTestItems always loads; e uses nothing
    dir = mktempdir()
    src = Dict(
        "a_tests.jl" => """
            @testsetup module ASetup
            const X = 1
            end
            @testitem "a one" setup = [ASetup] begin end
            @testitem "a two" begin end
            """,
        "b_tests.jl" => "@testitem \"b one\" setup = [ASetup] begin end\n",
        "c_tests.jl" => "@testitem \"c one\" tags = [:x] setup = [ASetup] begin end\n",
        "d_tests.jl" => "@testitem \"d one\" setup = [DSetup] begin end\n",
        "d_testsetup.jl" => "@testsetup module DSetup\nend\n",
        "e_tests.jl" => "@testitem \"e one\" begin end\n",
    )
    for (f, text) in src
        write(joinpath(dir, f), text)
    end
    files = PottsTestRunner.test_files(dir)
    @test files == ["a_tests.jl", "b_tests.jl", "c_tests.jl", "d_tests.jl", "e_tests.jl"]
    @test PottsTestRunner.file_setups(joinpath(dir, "a_tests.jl")) ==
        ([:ASetup], [:ASetup], ["a one", "a two"])
    @test PottsTestRunner.setup_units(dir, files) ==
        [["a_tests.jl", "b_tests.jl", "c_tests.jl"], ["d_tests.jl"], ["e_tests.jl"]]
    for n in 1:4
        parts = PottsTestRunner.shards(dir, files, n)
        @test sort(reduce(vcat, parts)) == files
        unit = ["a_tests.jl", "b_tests.jl", "c_tests.jl"]
        @test count(p -> issubset(unit, p), parts) == 1
    end
    # a run of some files loads the files that define their setups, and skips their items
    paths, skip = PottsTestRunner.with_setup_files(dir, ["c_tests.jl", "d_tests.jl"])
    @test paths == joinpath.(dir, ["c_tests.jl", "d_tests.jl", "a_tests.jl"])
    @test skip == Set(["a one", "a two"])
    @test PottsTestRunner.with_setup_files(dir, ["e_tests.jl"]) ==
        ([joinpath(dir, "e_tests.jl")], Set{String}())
    # an item name in both cannot be filtered apart
    write(joinpath(dir, "f_tests.jl"), "@testitem \"a two\" setup = [ASetup] begin end\n")
    @test occursin(
        "move the setup to a *_testsetup.jl file",
        argument_error(() -> PottsTestRunner.with_setup_files(dir, ["f_tests.jl"])),
    )
end

@testitem "test runner: every shard of every package has the setups of its items" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    # the CI shard counts and more: no shard needs a file of another shard
    for (pkg, dir) in TESTDIRS
        files = PottsTestRunner.test_files(dir)
        index = PottsTestRunner.setup_index(dir)
        for n in 2:6, part in PottsTestRunner.shards(dir, files, n)
            paths, skip = PottsTestRunner.with_setup_files(dir, part; index)
            @test (pkg, n, length(paths), isempty(skip)) == (pkg, n, length(part), true)
        end
    end
end

@testitem "test runner: shard, workers and name are checked before anything runs" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    dir = TESTDIRS["CorePotts"]
    check(; kw...) = argument_error(() -> PottsTestRunner.run_tests(dir; kw...))
    @test occursin("need 1 ≤ k ≤ n", check(shard = (3, 2)))
    @test occursin("need 1 ≤ k ≤ n", check(shard = (0, 2)))
    @test occursin("tuple (k, n) of integers", check(shard = "2/3"))
    @test occursin("tuple (k, n) of integers", check(shard = (1.0, 2.0)))
    @test occursin("integer ≥ 0", check(workers = -1))
    @test occursin("Regex, a string or nothing", check(name = 3))
    withenv("POTTS_TEST_SHARD" => "2/x") do
        @test occursin("k/n with integers", check())
    end
    withenv("POTTS_TEST_SHARD" => "3/2") do
        @test occursin("need 1 ≤ k ≤ n", check())
    end
end

@testitem "test runner: the item-name pattern of runtests.jl" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    name_pattern = PottsTestRunner.name_pattern
    withenv("POTTS_TEST_NAME" => nothing) do
        @test name_pattern(String[]) === nothing
        @test name_pattern(["geometry"]) == r"geometry"
        two = argument_error(() -> name_pattern(["a", "b"]))
        @test occursin("at most one argument", two)
    end
    withenv("POTTS_TEST_NAME" => "units") do
        @test name_pattern(String[]) == r"units"
        @test occursin("set one of them", argument_error(() -> name_pattern(["geometry"])))
    end
end

@testitem "test runner: a Regex keeps its flags in a subprocess" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    inline = PottsTestRunner.inline_pattern
    @test inline(r"geometry") == "geometry"
    @test inline(r"Geo.Metry"i) == "(?i)Geo.Metry"
    # the subprocess reads the string back with Regex: the same names match
    r = r"^a.b$"ims
    back = Regex(inline(r))
    for s in ("A\nB", "a-b", "x\na\nb", "ab")
        @test occursin(r, s) == occursin(back, s)
    end
    @test occursin("cannot be written inline", argument_error(() -> inline(r"x"a)))
end


@testitem "test runner: a group= pattern throws and names profile=" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    # the selector syntax is gone (D-254): a group comes from Kaimon's profile, so an old
    # pattern cannot match no item and pass
    withenv("POTTS_TEST_NAME" => nothing, "GROUP" => nothing) do
        for arg in ("group=gpu,rocm::lockless", "group=PottsDynamics_qa", " group=qa")
            msg = argument_error(() -> PottsTestRunner.name_pattern([arg]))
            @test occursin("use `profile=`", msg)
            @test occursin(
                "use `profile=`", argument_error(
                    () -> PottsTestRunner.run_tests(TESTDIRS["CorePotts"], [arg])
                )
            )
        end
        @test PottsTestRunner.name_pattern(["groups of"]) == r"groups of"
    end
end

@testitem "test runner: under Kaimon a heavy group needs a pattern" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    check = PottsTestRunner.check_kaimon_rule
    root = PottsTestRunner.load_groups(TESTDIRS["PottsDynamics"])
    models = PottsTestRunner.load_groups(TESTDIRS["PottsModels"])
    heavy = (
        (root, "GPU"), (root, "GPU_corepde"), (root, "GPU_potts"), (root, "PottsModels"),
        (root, "All"), (models, "core"), (models, "All"),
    )
    withenv("KAIMON_TEST_RUN_ID" => "7") do
        for (t, g) in heavy
            msg = argument_error(() -> check(t, g, nothing))
            @test occursin("GROUP=$g", msg) && occursin("tools/kaimon.md", msg)
            @test check(t, g, r"lockless") === nothing          # with a pattern it runs
        end
        @test check(root, "PottsDynamics_core", nothing) === nothing    # not a heavy group
        for name in (nothing, r"GPU")                           # the gate never runs
            msg = argument_error(() -> check(root, "Gate", name))
            @test occursin("GROUP=Gate", msg) && occursin("tools/kaimon.md", msg)
        end
        # the entry point of runtests.jl refuses before anything runs
        withenv("GROUP" => "GPU", "POTTS_TEST_NAME" => nothing) do
            run() = PottsTestRunner.run_tests(TESTDIRS["PottsDynamics"], String[])
            msg = argument_error(run)
            @test occursin("tools/kaimon.md", msg)
        end
    end
    withenv("KAIMON_TEST_RUN_ID" => nothing) do
        for (t, g) in heavy
            @test check(t, g, nothing) === nothing              # outside Kaimon it runs
        end
        @test check(root, "Gate", nothing) === nothing
    end
    load(toml) = argument_error(() -> PottsTestRunner.load_groups(table_dir(toml)))
    @test occursin("kaimon", load("all = [\"a\"]\n[a]\nkaimon = \"always\"\n"))
    @test occursin("kaimon", load("all = [\"a\"]\nkaimon = \"nope\"\n[a]\n"))
end

@testitem "test runner: every kaimon.toml is the generator's output" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    TOML = PottsTestRunner.TOML
    for (pkg, dir) in TESTDIRS
        path = joinpath(dirname(dir), "kaimon.toml")
        @test isfile(path)
        # regenerate with: julia test/runner/kaimon_profiles.jl
        @test isfile(path) && read(path, String) == PottsTestRunner.kaimon_toml(dir)
        # one profile per group (and All), each setting GROUP to its own name
        t = PottsTestRunner.load_groups(dir)
        profiles = TOML.parse(PottsTestRunner.kaimon_toml(dir))["test"]["profiles"]
        @test sort!(collect(keys(profiles))) == sort!(["All"; collect(keys(t.groups))])
        @test all(p -> p.second["env"]["GROUP"] == p.first, profiles)
    end
    test_table(pkg) = TOML.parse(PottsTestRunner.kaimon_toml(TESTDIRS[pkg]))["test"]
    @test test_table("PottsDynamics")["env"]["GROUP"] == "PottsDynamics_core"
    for pkg in ("CorePotts", "LatticePDE", "PottsModels")
        @test test_table(pkg)["env"]["GROUP"] == "core"
    end
    @test !haskey(test_table("LatticeFields"), "env")            # it has no core group
    root = test_table("PottsDynamics")["profiles"]
    @test root["Multithreaded"]["threads"] == "4"                # min_threads
    @test !haskey(root["PottsDynamics"], "threads")
    @test haskey(root, "Gate")
    # no device variable: a device group finds the platform's device itself
    @test !any(p -> haskey(p["env"], "POTTS_GPU"), values(root))
end

@testitem "test runner: the gate table loads and its errors throw" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    t = PottsTestRunner.load_groups(TESTDIRS["PottsDynamics"])
    lanes = PottsTestRunner.gate_lanes(t, "Gate")
    models = ["PottsModels-$k-of-3" for k in 1:3]
    tail = ["LatticeFields", "Makie", "Multithreaded"]
    # longest first: a free core set takes the next lane, so the short ones fill the tail
    @test [l.name for l in lanes] == [
        "GPU-CorePDE", "PottsDynamics", "GPU-Potts", "LatticePDE", "CorePotts", models...,
        tail...,
    ]
    @test [l.set for l in lanes] == [
        "GPU", "PottsDynamics", "GPU", "Libs", "Libs", "PottsModels", "PottsModels",
        "PottsModels", "Libs", "Libs", "Libs",
    ]
    # one group per lane: each library group gets its own lane and process
    @test all(l -> l.groups == [l.name], lanes[[2; 4:5; 9:11]])
    @test lanes[1].groups == ["GPU_corepde"] && lanes[3].groups == ["GPU_potts"]
    @test [l.shard for l in lanes[6:8]] == ["1/3", "2/3", "3/3"]
    @test all(l -> l.threads == 4, lanes[6:8])
    # the GPU lanes run only when a pattern selects them
    @test all(l -> l.default == (l.set != "GPU"), lanes)
    gate = t.groups["Gate"]
    @test gate["max_lanes"] == 6 && gate["lane_timeout"] == 5400
    # no test dropped: the GPU lanes run the members of GROUP=GPU, each exactly once
    # a `<Package>_<group>` member is not a key of the root table: it is a leaf
    function leaves(g)
        members = get(get(t.groups, g, Dict{String, Any}()), "groups", nothing)
        return members === nothing ? [g] : reduce(vcat, leaves.(members))
    end
    gpu_lanes = [g for l in lanes if l.set == "GPU" for g in l.groups]
    lane_leaves = reduce(vcat, leaves.(gpu_lanes))
    @test sort(lane_leaves) == sort(leaves("GPU"))
    @test allunique(lane_leaves)
    @test Set(leaves("GPU")) ==
        Set(["LatticeFields_gpu", "LatticePDE_gpu", "CorePotts_gpu", "PottsDynamics_gpu"])
    # the halves run as GROUP=GPU does: on the device, without the :qa items
    for g in gpu_lanes
        @test t.groups[g]["device"] == true && t.groups[g]["qa"] == false
        @test !haskey(t.groups[g], "rocm_check")   # each half holds one of the two scans
    end
    # the two suites that write a device IR scan run in lanes of the check set, apart
    @test gate["rocm_check"] == t.groups["GPU"]["rocm_check"] == "device_coverage.jl"
    @test gate["rocm_check_set"] == "GPU"
    scans = ("CorePotts_gpu", "PottsDynamics_gpu")
    @test [count(l -> s in reduce(vcat, leaves.(l.groups)), lanes) for s in scans] == [1, 1]
    lane_of(s) = only(l for l in lanes if s in reduce(vcat, leaves.(l.groups)))
    @test all(s -> lane_of(s).set == gate["rocm_check_set"], scans)
    @test lane_of(scans[1]) !== lane_of(scans[2])
    # the gate is not a group of items, and All does not run it
    @test !PottsTestRunner.is_item_group(t.groups["Gate"])
    @test !("Gate" in t.settings["all"])
    # the test environments to compile first: the root's and each package that a lane runs
    envs = PottsTestRunner.precompile_envs(t, lanes)
    @test envs[1] == t.testdir
    @test Set(envs[2:end]) == Set(
        PottsTestRunner.package_dir(t, p) for p in
            ("CorePotts", "LatticeFields", "LatticePDE", "PottsModels")
    )

    base = "all = [\"a\"]\n[a]\ntags = [\"x\"]\n[b]\ntags = [\"y\"]\n[Gate]\n"
    lane(body) = "[[Gate.lanes]]\nname = \"x\"\n" * body
    load(toml) = argument_error(() -> PottsTestRunner.load_groups(table_dir(base * toml)))
    both = lane("group = \"a\"\ngroups = [\"b\"]\n")
    @test occursin("both `group` and `groups`", load(both))
    @test occursin("`group` or `groups`", load(lane("threads = 2\n")))
    @test occursin("unknown group \"zz\"", load(lane("group = \"zz\"\n")))
    @test occursin("unknown group \"zz\"", load(lane("groups = [\"a\", \"zz\"]\n")))
    @test occursin("shard", load(lane("group = \"a\"\nshard = \"2/1\"\n")))
    @test occursin("shard", load(lane("group = \"a\"\nshard = \"one\"\n")))
    @test occursin("\"x\" twice", load(lane("group = \"a\"\n") * lane("group = \"b\"\n")))
    @test occursin("unknown key \"grp\"", load(lane("grp = \"a\"\n")))
    @test occursin("threads", load(lane("group = \"a\"\nthreads = 0\n")))
    @test occursin("max_lanes", load("max_lanes = 0\n" * lane("group = \"a\"\n")))
    @test occursin("lane_timeout", load("lane_timeout = -1\n" * lane("group = \"a\"\n")))
    @test occursin("no lanes", load("max_lanes = 2\n"))
    # the device check: both keys, a lane set, and a script of the test directory
    function load_check(toml)
        dir = table_dir(base * toml)
        write(joinpath(dir, "check.jl"), "")
        return argument_error(() -> PottsTestRunner.load_groups(dir))
    end
    a_lane = lane("group = \"a\"\n")
    msg = load_check("rocm_check = \"check.jl\"\nrocm_check_set = \"nope\"\n" * a_lane)
    @test occursin("rocm_check_set = \"nope\" names no lane set", msg)
    @test occursin("the lane sets: x", msg)
    msg = load_check("rocm_check = \"gone.jl\"\nrocm_check_set = \"x\"\n" * a_lane)
    @test occursin("rocm_check = \"gone.jl\": no file", msg)
    msg = load_check("rocm_check_set = \"x\"\n" * a_lane)
    @test occursin("go together", msg) && occursin("rocm_check = nothing", msg)
    msg = load_check("rocm_check = \"check.jl\"\n" * a_lane)
    @test occursin("go together", msg) && occursin("rocm_check_set = nothing", msg)
    # control: the same table with both keys right loads
    dir = table_dir(base * "rocm_check = \"check.jl\"\nrocm_check_set = \"x\"\n" * a_lane)
    write(joinpath(dir, "check.jl"), "")
    @test only(PottsTestRunner.gate_lanes(PottsTestRunner.load_groups(dir), "Gate")).set ==
        "x"
end

@testitem "test runner: the gate's pattern selects lanes by their set" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    t = PottsTestRunner.load_groups(TESTDIRS["PottsDynamics"])
    lanes = PottsTestRunner.gate_lanes(t, "Gate")
    pick(p) = [l.name for l in PottsTestRunner.select_lanes(lanes, p)]
    models = ["PottsModels-$k-of-3" for k in 1:3]
    tail = ["LatticeFields", "Makie", "Multithreaded"]
    libs = ["LatticePDE", "CorePotts", tail...]
    @test pick(nothing) == ["PottsDynamics", "LatticePDE", "CorePotts", models..., tail...]
    @test pick(r"GPU") == ["GPU-CorePDE", "GPU-Potts"]
    @test pick(r"PottsDynamics|Libs") ==
        ["PottsDynamics", libs...]  # a full match: no shards
    @test pick(r"Libs") == libs
    @test pick(r"PottsModels") == models
    @test pick(r"gpu"i) == ["GPU-CorePDE", "GPU-Potts"]
    @test pick(r"GPU|PottsDynamics|Libs|PottsModels") == [l.name for l in lanes]
    msg = argument_error(() -> pick(r"Pott"))
    @test occursin("no lane", msg) && occursin("PottsModels", msg)
end

@testitem "test runner: the gate runs its lanes in parallel and reports each" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner, :subprocess] begin
    Sys.isunix() || return                   # the stub is a shell script
    dir = table_dir(GATE_FIXTURE)
    stub = joinpath(dir, "lane-stub.sh")
    write(stub, STUB)
    chmod(stub, 0o755)
    log, logs = joinpath(dir, "stub.log"), joinpath(dir, "logs")
    env = (
        "POTTS_LANE_JULIA" => stub, "STUB_LOG" => log, "POTTS_GATE_LOGS" => logs,
        "POTTS_LANE_CPUS" => "c1;c2;c3", "POTTS_LANE_GRACE" => "0",
        "KAIMON_TEST_RUN_ID" => "99", "KAIMON_TEST_PROFILE" => "Gate",
        "POTTS_TEST_NAME" => nothing, "GROUP" => "Gate",
    )
    t0 = time()
    ts = withenv(env...) do
        @testset Collect "probe" begin
            # not the entry point of runtests.jl, which refuses the gate under Kaimon
            PottsTestRunner.run_tests(dir; group = "Gate", name = r"L.*")
        end
    end
    @test time() - t0 < 25                    # the slow lane was stopped at its timeout

    # one testset per lane, under one gate testset; a lane passes when its exit code is 0
    gate = only(ts.results)
    byname = Dict(r.description => r for r in gate.results)
    @test sort!(collect(keys(byname))) == ["L1", "L2", "L3", "L4", "L5"]
    passed(name) = all(r -> r isa Test.Pass, byname[name].results)
    @test passed("L1") && passed("L5")
    @test !passed("L2") && !passed("L3") && !passed("L4")

    ev = stub_events(log)
    starts = [e for e in ev if e[1] == "start"]
    # the variables of the Kaimon run do not reach a lane; shard and cores do
    @test all(e -> occursin("run_id= profile=", e[5]), starts)
    cpu(e) = match(r"cpu=(\S*)", e[5])[1]
    l5 = only(e for e in starts if e[2] == "L5")
    @test occursin("shard=2/3", l5[5])
    @test occursin("shard=1/1 cpu=c1", only(e for e in starts if e[2] == "L1")[5])
    # the core sets are slots: max_lanes of them (c3 is spare), every process gets one,
    # and a lane that starts later takes the set a finished lane freed
    @test Set(cpu.(starts)) == Set(["c1", "c2"])
    @test cpu(l5) in ("c1", "c2")
    lanes_on(c) = unique(e[2] for e in starts if cpu(e) == c)
    @test length(lanes_on("c1")) >= 2 && length(lanes_on("c2")) >= 2
    # a lane of groups stops at its first failure
    @test [e[3] for e in starts if e[2] == "L3"] == ["a", "fail"]
    # at most max_lanes processes at once, and the cap was reached
    ends = Dict((e[2], e[3]) => e[4] for e in ev if e[1] == "end")
    spans = [(e[4], get(ends, (e[2], e[3]), e[4] + 3.0)) for e in starts]
    overlap(x) = count(s -> s[1] <= x < s[2], spans)
    peak = maximum(overlap(s[1]) for s in spans)
    @test peak == 2
    # two processes that run at once never share a core set (a killed process: 2 s at least)
    held = [(cpu(e), e[4], get(ends, (e[2], e[3]), e[4] + 2.0)) for e in starts]
    clash(x, y) = x !== y && x[1] == y[1] && x[2] < y[3] && y[2] < x[3]
    @test !any(clash(x, y) for x in held for y in held)
    # the slow lane never ended by itself, and the summary names it a timeout
    @test !haskey(ends, ("L4", "slow"))
    summary = readlines(joinpath(logs, "summary.txt"))
    line(name) = only(l for l in summary if startswith(l, name * " "))
    @test occursin("exit 0", line("L1")) && occursin("exit 3", line("L2"))
    @test occursin("timeout", line("L4")) && !occursin("timeout", line("L2"))
    @test occursin("exit 3", line("L3"))
    # a lane of groups lists each group it ran, as the old gate script did
    @test count(l -> startswith(l, "fail "), summary) == 1
    @test !any(l -> startswith(l, "b "), summary)
    # each lane has its own log
    @test all(n -> isfile(joinpath(logs, n * ".log")), ("L1", "L2", "L3", "L4", "L5"))
end

@testitem "test runner: the gate checks the device IR once, after its lanes" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner, :subprocess] begin
    Sys.isunix() || return                   # the stub is a shell script
    # One gate run of CHECK_FIXTURE (with `swap` applied to the table) on the device `gpu`,
    # with a stale scan of an earlier run in <logs>/device-ir. The gate's own environment
    # sets POTTS_DEVICE_IR_DIR, which a lane outside the check set must not see.
    function gate_run(; pattern = ["DEV|H1"], gpu = "rocm", swap = nothing)
        dir = table_dir(swap === nothing ? CHECK_FIXTURE : replace(CHECK_FIXTURE, swap))
        write(joinpath(dir, "check.jl"), "")
        stub = joinpath(dir, "lane-stub.sh")
        write(stub, STUB)
        chmod(stub, 0o755)
        log, logs = joinpath(dir, "stub.log"), joinpath(dir, "logs")
        irdir = mkpath(joinpath(logs, "device-ir"))
        write(joinpath(irdir, "old.txt"), "a scan of an earlier run")
        env = (
            "POTTS_LANE_JULIA" => stub, "STUB_LOG" => log, "POTTS_GATE_LOGS" => logs,
            "POTTS_LANE_CPUS" => "c1;c2;c3", "POTTS_LANE_GRACE" => "0", "GROUP" => "Gate",
            "POTTS_GPU" => gpu, "POTTS_DEVICE_IR_DIR" => joinpath(dir, "outer-ir"),
            "POTTS_TEST_NAME" => nothing, "KAIMON_TEST_RUN_ID" => nothing,
        )
        ts = withenv(env...) do
            @testset Collect "probe" begin
                PottsTestRunner.run_tests(dir, pattern)
            end
        end
        gate = only(ts.results)
        ev = stub_events(log)
        return (;
            byname = Dict(r.description => r for r in gate.results), irdir, ev,
            starts = Dict(e[2] => e for e in ev if e[1] == "start"),
            ends = Dict(e[2] => e[4] for e in ev if e[1] == "end"),
            summary = readlines(joinpath(logs, "summary.txt")),
        )
    end
    passed(r, name) = all(x -> x isa Test.Pass, r.byname[name].results)
    ir(e) = match(r"\bir=(\S*)", e[5])[1]
    line(r) = only(l for l in r.summary if startswith(l, "device-coverage "))
    check_runs(r) = count(e -> e[1] == "start" && e[2] == "device-coverage", r.ev)

    # both lanes of the set write their scan: the check runs once, after both, and passes
    ok = gate_run()
    @test sort!(collect(keys(ok.byname))) == ["D1", "D2", "H1", "device-coverage"]
    @test all(n -> passed(ok, n), keys(ok.byname))
    @test check_runs(ok) == 1
    @test ok.starts["device-coverage"][4] >= max(ok.ends["D1"], ok.ends["D2"])
    @test ir(ok.starts["D1"]) == ir(ok.starts["D2"]) == ok.irdir
    @test ir(ok.starts["device-coverage"]) == ok.irdir
    @test occursin("cpu=c1", ok.starts["device-coverage"][5])
    @test ir(ok.starts["H1"]) == ""          # a host lane gets no IR directory
    @test sort!(readdir(ok.irdir)) == ["g1.txt", "g2.txt"]   # the stale scan is gone
    @test occursin("exit 0", line(ok))

    # negative control: a lane of the set exits 0 without its scan; the check fails (the
    # stale scan would have made two files)
    nowrite = gate_run(; swap = "group = \"g2\"" => "group = \"g_nowrite\"")
    @test passed(nowrite, "D1") && passed(nowrite, "D2") && passed(nowrite, "H1")
    @test !passed(nowrite, "device-coverage")
    @test readdir(nowrite.irdir) == ["g1.txt"]
    @test occursin("exit 4", line(nowrite))

    # a lane of the set fails: the check does not run, the gate fails through that lane
    failed = gate_run(; swap = "group = \"g2\"" => "group = \"fail\"")
    @test sort!(collect(keys(failed.byname))) == ["D1", "D2", "H1"]
    @test !passed(failed, "D2") && passed(failed, "D1")
    @test check_runs(failed) == 0
    @test occursin("not run (failed: D2)", line(failed))

    # not on ROCm: the check is skipped and the summary says so
    metal = gate_run(; gpu = "metal")
    @test sort!(collect(keys(metal.byname))) == ["D1", "D2", "H1"]
    @test all(n -> passed(metal, n), keys(metal.byname))
    @test check_runs(metal) == 0
    @test occursin("not run (device metal, not rocm)", line(metal))

    # no lane of the set selected: no IR directory, no check, no summary line
    host = gate_run(; pattern = String[])
    @test collect(keys(host.byname)) == ["H1"]
    @test ir(host.starts["H1"]) == "" && check_runs(host) == 0
    @test !any(l -> startswith(l, "device-coverage "), host.summary)
    @test readdir(host.irdir) == ["old.txt"]
end

@testitem "test runner: rocm_check_skip names the filters of a run" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    skip = PottsTestRunner.rocm_check_skip
    sel(; name = nothing, tags = Symbol[], file = nothing, shard = (1, 1)) =
        PottsTestRunner.Selection(name, tags, file, false, nothing, shard)
    @test skip("rocm", sel()) === nothing
    # each filter alone narrows the items, so each alone skips the check
    @test occursin("name r\"device IR\"", skip("rocm", sel(name = r"device IR")))
    @test occursin("tags gpu,device", skip("rocm", sel(tags = [:gpu, :device])))
    @test occursin("file a_tests.jl", skip("rocm", sel(file = "a_tests.jl")))
    @test occursin("shard 2/3", skip("rocm", sel(shard = (2, 3))))
    @test all(
        s -> startswith(s, "filtered run (") && endswith(s, "only some kernels compiled"),
        [skip("rocm", sel(name = r"x")), skip("rocm", sel(tags = [:x], shard = (1, 2)))],
    )
    @test skip("metal", sel()) == "device metal, not rocm"
    @test skip("", sel()) == "device none, not rocm"
    # the items see the same rule as POTTS_TEST_FILTERED (read by the device IR scan)
    env(gpu, s) = Dict(PottsTestRunner.items_env(gpu, s))
    @test env("rocm", sel()) ==
        Dict("POTTS_GPU" => "rocm", "POTTS_TEST_FILTERED" => "false")
    @test env("", sel(name = r"x")) ==
        Dict("POTTS_GPU" => nothing, "POTTS_TEST_FILTERED" => "true")
    @test env("rocm", sel(shard = (1, 2)))["POTTS_TEST_FILTERED"] == "true"
    # the device IR scan reads it: only "true" with no kernel found skips its assertion;
    # "false", unset or any other value keeps it
    scan_skips(n, env) = PottsTestRunner.PottsDeviceSelect.skip_empty_scan(n, env)
    @test scan_skips(0, Dict("POTTS_TEST_FILTERED" => "true"))
    @test !scan_skips(3, Dict("POTTS_TEST_FILTERED" => "true"))
    @test !scan_skips(0, Dict("POTTS_TEST_FILTERED" => "false"))
    @test !scan_skips(0, Dict{String, String}())
    @test !scan_skips(0, Dict("POTTS_TEST_FILTERED" => "1"))
end

@testitem "test runner: a group of groups checks the device IR only unfiltered" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner, :subprocess] begin
    # A group of groups with no members and a check that writes a mark file: the check runs
    # in a Julia subprocess (`run_julia`), so the mark shows whether it ran.
    dir = table_dir(
        """
        all = ["a"]
        [a]
        tags = ["a"]
        [C]
        groups = []
        device = true
        qa = false
        rocm_check = "check.jl"
        """
    )
    write(joinpath(dir, "check.jl"), "write(ENV[\"CHECK_MARK\"], \"ran\")\n")
    function composite_run(gpu; kw...)
        mark = joinpath(mktempdir(), "mark")
        env = (
            "POTTS_GPU" => gpu, "CHECK_MARK" => mark, "POTTS_TEST_NAME" => nothing,
            "POTTS_TEST_TAGS" => nothing, "POTTS_TEST_SHARD" => nothing,
            "POTTS_DEVICE_IR_DIR" => mktempdir(), "KAIMON_TEST_RUN_ID" => nothing,
        )
        logs, _ = withenv(env...) do
            Test.collect_test_logs() do
                PottsTestRunner.run_tests(dir; group = "C", kw...)
            end
        end
        skipped = [l.message for l in logs if occursin("check.jl not run", l.message)]
        return (; ran = isfile(mark), skipped)
    end
    # unfiltered, on ROCm: the check runs and no skip line is logged
    whole = composite_run("rocm")
    @test whole.ran && isempty(whole.skipped)
    # filtered by name, tags or shard: no check, and one line that says why
    for kw in ((; name = "device IR"), (; tags = [:gpu]), (; shard = (1, 2)))
        r = composite_run("rocm"; kw...)
        @test !r.ran
        @test length(r.skipped) == 1
        @test startswith(only(r.skipped), "GROUP=C: check.jl not run (filtered run (")
    end
    # not on ROCm: no check
    metal = composite_run("metal")
    @test !metal.ran && only(metal.skipped) == "GROUP=C: check.jl not run (device metal, \
        not rocm)"
end

@testitem "test runner: the gate runs no more lanes at once than it has core sets" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner, :subprocess] begin
    Sys.isunix() || return                   # the stub is a shell script
    fixture = """
    all = ["a"]
    [a]
    tags = ["a"]
    [b]
    tags = ["b"]
    [Gate]
    max_lanes = 3
    lane_timeout = 3
    [[Gate.lanes]]
    name = "X1"
    group = "a"
    [[Gate.lanes]]
    name = "X2"
    group = "b"
    [[Gate.lanes]]
    name = "X3"
    group = "a"
    shard = "2/2"
    """
    dir = table_dir(fixture)
    stub = joinpath(dir, "lane-stub.sh")
    write(stub, STUB)
    chmod(stub, 0o755)
    log, logs = joinpath(dir, "stub.log"), joinpath(dir, "logs")
    env = (
        "POTTS_LANE_JULIA" => stub, "STUB_LOG" => log, "POTTS_GATE_LOGS" => logs,
        "POTTS_LANE_CPUS" => "c9", "POTTS_LANE_GRACE" => "0", "GROUP" => "Gate",
        "POTTS_TEST_NAME" => nothing, "KAIMON_TEST_RUN_ID" => nothing,
    )
    ts = withenv(env...) do
        @testset Collect "probe" begin
            PottsTestRunner.run_tests(dir, String[])
        end
    end
    gate = only(ts.results)
    @test all(r -> all(x -> x isa Test.Pass, r.results), gate.results)
    ev = stub_events(log)
    starts = [e for e in ev if e[1] == "start"]
    # one core set: every process is pinned to it, and the lanes run one after another
    @test length(starts) == 3 && all(e -> occursin("cpu=c9", e[5]), starts)
    ends = Dict(e[2] => e[4] for e in ev if e[1] == "end")
    order = sort(starts; by = e -> e[4])
    @test all(order[i + 1][4] >= ends[order[i][2]] for i in 1:2)
end
