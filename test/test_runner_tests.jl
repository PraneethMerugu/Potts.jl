# The test runner itself (test/runner/PottsTestRunner.jl): its group tables and their
# errors, the qa rule, shards, the item-name pattern and its flags. Nothing here runs test
# items: every check stops before ReTestItems runs.

@testsetup module TestRunnerSetup
using Test
include(joinpath(@__DIR__, "runner", "PottsTestRunner.jl"))

const ROOT = dirname(@__DIR__)
const TESTDIRS = Dict(
    "Potts" => joinpath(ROOT, "test"),
    (
        p => joinpath(ROOT, "lib", p, "test") for p in
            ("CorePotts", "LatticeFields", "LatticePDE", "MakiePotts", "PottsModels")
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
# it ends (lane, group, time, the variables a lane must and must not see), then sleeps and
# exits as its GROUP says: `fail` exits 3, `slow` sleeps 30 s, any other group sleeps 1 s.
const STUB = raw"""
#!/bin/bash
case " $* " in *Pkg.precompile*) echo "precompile" >> "$STUB_LOG"; exit 0 ;; esac
now() { date +%s.%N; }
echo "start $POTTS_LANE_NAME $GROUP $(now) shard=$POTTS_TEST_SHARD cpu=$POTTS_LANE_CPU \
run_id=${KAIMON_TEST_RUN_ID:-} profile=${KAIMON_TEST_PROFILE:-}" >> "$STUB_LOG"
case $GROUP in fail) s=0.5; code=3 ;; slow) s=30; code=0 ;; *) s=1; code=0 ;; esac
sleep "$s"
echo "end $POTTS_LANE_NAME $GROUP $(now)" >> "$STUB_LOG"
exit "$code"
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
    root = unknown("Potts")
    @test occursin("<Package>_<group>", root) && occursin("CorePotts", root)
end

@testitem "test runner: qa = false drops the qa groups from All" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    for pkg in ("CorePotts", "LatticeFields", "LatticePDE", "MakiePotts", "PottsModels")
        t = PottsTestRunner.load_groups(TESTDIRS[pkg])
        @test "qa" in PottsTestRunner.all_groups(t, true)
        @test !("qa" in PottsTestRunner.all_groups(t, false))
        @test PottsTestRunner.is_qa_group(t.groups["qa"])
    end
    # the root's All runs the packages, which drop their own qa groups
    root = PottsTestRunner.load_groups(TESTDIRS["Potts"])
    @test PottsTestRunner.all_groups(root, false) == root.settings["all"]
end

@testitem "test runner: a named qa group runs its items whatever qa says" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    selected = PottsTestRunner.selected
    core = PottsTestRunner.load_groups(TESTDIRS["CorePotts"])
    models = PottsTestRunner.load_groups(TESTDIRS["PottsModels"])
    root = PottsTestRunner.load_groups(TESTDIRS["Potts"])
    for (t, item) in ((core, [:corepotts, :qa]), (models, [:pottsmodels, :qa]))
        @test selected([t.groups["qa"]], item; qa = false)
        @test selected([t.groups["qa"]], item; qa = true)
    end
    # a group that does not name qa skips its :qa items when qa is false
    @test !selected([root.groups["Potts"]], [:potts, :qa]; qa = false)
    @test selected([root.groups["Potts"]], [:potts, :qa]; qa = true)
    @test selected([root.groups["Potts"]], [:potts, :units]; qa = false)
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
        for arg in ("group=gpu,rocm::lockless", "group=Potts_qa", " group=qa")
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
    root = PottsTestRunner.load_groups(TESTDIRS["Potts"])
    models = PottsTestRunner.load_groups(TESTDIRS["PottsModels"])
    heavy = (
        (root, "GPU"), (root, "PottsModels"), (root, "All"), (models, "core"),
        (models, "All"),
    )
    withenv("KAIMON_TEST_RUN_ID" => "7") do
        for (t, g) in heavy
            msg = argument_error(() -> check(t, g, nothing))
            @test occursin("GROUP=$g", msg) && occursin("profile = \"Gate\"", msg)
            @test check(t, g, r"lockless") === nothing          # with a pattern it runs
        end
        @test check(root, "Potts_core", nothing) === nothing    # not a heavy group
        @test check(root, "Gate", nothing) === nothing
        # the entry point of runtests.jl refuses before anything runs
        withenv("GROUP" => "GPU", "POTTS_TEST_NAME" => nothing) do
            run() = PottsTestRunner.run_tests(TESTDIRS["Potts"], String[])
            msg = argument_error(run)
            @test occursin("profile = \"Gate\"", msg)
        end
    end
    withenv("KAIMON_TEST_RUN_ID" => nothing) do
        for (t, g) in heavy
            @test check(t, g, nothing) === nothing              # outside Kaimon it runs
        end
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
    @test test_table("Potts")["env"]["GROUP"] == "Potts_core"
    for pkg in ("CorePotts", "LatticePDE", "MakiePotts", "PottsModels")
        @test test_table(pkg)["env"]["GROUP"] == "core"
    end
    @test !haskey(test_table("LatticeFields"), "env")            # it has no core group
    root = test_table("Potts")["profiles"]
    @test root["Multithreaded"]["threads"] == "4"                # min_threads
    @test !haskey(root["Potts"], "threads")
    @test haskey(root, "Gate")
    # no device variable: a device group finds the platform's device itself
    @test !any(p -> haskey(p["env"], "POTTS_GPU"), values(root))
end

@testitem "test runner: the gate table loads and its errors throw" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    t = PottsTestRunner.load_groups(TESTDIRS["Potts"])
    lanes = PottsTestRunner.gate_lanes(t, "Gate")
    models = ["PottsModels-$k-of-3" for k in 1:3]
    libs = ["CorePotts", "LatticeFields", "MakiePotts", "Multithreaded"]
    # longest first: a free core set takes the next lane, so the short ones fill the tail
    @test [l.name for l in lanes] == ["GPU", "Potts", "LatticePDE", models..., libs...]
    @test [l.set for l in lanes] == [
        "GPU", "Potts", "Libs", "PottsModels", "PottsModels", "PottsModels",
        "Libs", "Libs", "Libs", "Libs",
    ]
    # one group per lane: each library group gets its own lane and process
    @test all(l -> l.groups == [l.name], lanes[[1:3; 7:10]])
    @test [l.shard for l in lanes[4:6]] == ["1/3", "2/3", "3/3"]
    @test all(l -> l.threads == 4, lanes[4:6])
    @test !lanes[1].default && all(l -> l.default, lanes[2:end])
    @test t.groups["Gate"]["max_lanes"] == 5 && t.groups["Gate"]["lane_timeout"] == 5400
    # the gate is not a group of items, and All does not run it
    @test !PottsTestRunner.is_item_group(t.groups["Gate"])
    @test !("Gate" in t.settings["all"])
    # the test environments to compile first: the root's and each package that a lane runs
    envs = PottsTestRunner.precompile_envs(t, lanes)
    @test envs[1] == t.testdir
    @test Set(envs[2:end]) == Set(
        PottsTestRunner.package_dir(t, p) for p in
            ("CorePotts", "LatticeFields", "LatticePDE", "MakiePotts", "PottsModels")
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
end

@testitem "test runner: the gate's pattern selects lanes by their set" setup = [
    TestRunnerSetup,
] tags = [:potts, :test_runner] begin
    t = PottsTestRunner.load_groups(TESTDIRS["Potts"])
    lanes = PottsTestRunner.gate_lanes(t, "Gate")
    pick(p) = [l.name for l in PottsTestRunner.select_lanes(lanes, p)]
    models = ["PottsModels-$k-of-3" for k in 1:3]
    libs = ["CorePotts", "LatticeFields", "MakiePotts", "Multithreaded"]
    @test pick(nothing) == ["Potts", "LatticePDE", models..., libs...]  # the default lanes
    @test pick(r"GPU") == ["GPU"]
    @test pick(r"Potts|Libs") == ["Potts", "LatticePDE", libs...]  # a full match: no shards
    @test pick(r"Libs") == ["LatticePDE", libs...]
    @test pick(r"PottsModels") == models
    @test pick(r"gpu"i) == ["GPU"]
    @test pick(r"GPU|Potts|Libs|PottsModels") == [l.name for l in lanes]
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
            PottsTestRunner.run_tests(dir, ["L.*"])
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
