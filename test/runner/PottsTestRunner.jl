"""
    PottsTestRunner

The one test runner of the monorepo. Every package's `test/runtests.jl` calls
[`run_tests`](@ref) with its own test directory, and so do people at a REPL
(`test/runner/session.jl`) and agents. What runs is chosen by environment variables, with
one exception: `runtests.jl` reads its one command-line argument, when given, as the
item-name pattern (see [`name_pattern`](@ref)).

| Variable | Meaning | Default |
|---|---|---|
| `GROUP` | a group of the package's `test_groups.toml` | `All` |
| `POTTS_TEST_NAME` | regex on item names | all items |
| `POTTS_TEST_TAGS` | comma list; items with any of these tags | all items |
| `POTTS_TEST_QA` | `false` skips the `:qa` items, except in a qa group named in `GROUP` | `true` |
| `POTTS_TEST_WORKERS` | worker processes; `0` runs the items in this process | the package's `workers` |
| `POTTS_TEST_SHARD` | `k/n`: the k-th of n shards of the test files | `1/1` |
| `POTTS_GPU` | device backend: `rocm`, `metal` or empty | empty |

Tooling variables: `POTTS_TEST_ORDER` (`default`, `reverse` or `random[:seed]`, the order of
the test files), `POTTS_TEST_PASSLOG` (a file that gets one line per top-level testset) and
`POTTS_TEST_END_EXPR_FILE` (a file whose expression runs after every item). The runner
sets `POTTS_TEST_FILTERED` (`true` when a name pattern, tags, a file or a shard narrows the
items) for the items it runs.

`GROUP` takes the groups of the package's own table. At the root it also takes
`<Package>_<group>`, a group of a package that the root runs; a package's runner does not.

Kaimon's `run_tests` tool is a supported route: its `profile` is the group (one profile
per group in the package's generated `kaimon.toml`, see [`kaimon_toml`](@ref)) and its
pattern is the argument (test/README.md). `GROUP=Gate` at the root runs the full gate in
parallel lanes (see [`run_gate`](@ref)).

test/README.md describes the `test_groups.toml` schema and the rules below in full.
"""
module PottsTestRunner

using ReTestItems: ReTestItems
using Pkg: Pkg
using TOML: TOML
using Test: Test, @test, @testset

export run_tests

# ---------------------------------------------------------------------------------------
# Settings from the environment

envstr(key) = String(strip(get(ENV, key, "")))

env_group() = (g = envstr("GROUP"); isempty(g) ? "All" : g)
env_name() = (n = envstr("POTTS_TEST_NAME"); isempty(n) ? nothing : Regex(n))

"""
    name_pattern(args) -> Union{Regex, Nothing}

The item-name pattern of a `runtests.jl` run: `POTTS_TEST_NAME`, or the one command-line
argument (the form in which `Pkg.test(; test_args)` and Kaimon's `run_tests` pass a
pattern). An argument selects names only: `GROUP` and the other selections stay environment
variables. Setting both the argument and `POTTS_TEST_NAME` throws an `ArgumentError`, so
that neither silently wins.
"""
function name_pattern(args)
    length(args) <= 1 || throw(
        ArgumentError(
            "runtests.jl takes at most one argument, an item-name pattern; got \
            $(length(args)): $(join(args, ' ')). GROUP and the other selections are \
            environment variables (test/README.md)"
        )
    )
    arg = isempty(args) ? "" : String(strip(only(args)))
    env = envstr("POTTS_TEST_NAME")
    (isempty(arg) || isempty(env)) || throw(
        ArgumentError(
            "both POTTS_TEST_NAME (\"$env\") and the argument (\"$arg\") set the \
            item-name pattern; set one of them"
        )
    )
    pattern = isempty(arg) ? env : arg
    startswith(pattern, "group=") && throw(
        ArgumentError(
            "the pattern \"$pattern\" selects a group, which a pattern no longer does: use \
            `profile=` in Kaimon's run_tests (one profile per group, kaimon.toml) or set \
            GROUP (test/README.md)"
        )
    )
    return isempty(pattern) ? nothing : Regex(pattern)
end
env_tags() = Symbol.(filter!(!isempty, strip.(split(envstr("POTTS_TEST_TAGS"), ','))))
env_qa() = parse_bool("POTTS_TEST_QA", true)
env_workers() = (w = envstr("POTTS_TEST_WORKERS"); isempty(w) ? nothing : parse(Int, w))
env_shard() = (s = envstr("POTTS_TEST_SHARD"); isempty(s) ? (1, 1) : parse_shard(s))

# the one rule for POTTS_GPU, shared with the test fixtures (test/shared/devices.jl)
include(joinpath(@__DIR__, "..", "shared", "device_select.jl"))
requested_device() = PottsDeviceSelect.requested()
platform_device() = Sys.isapple() ? "metal" : "rocm"

function parse_bool(key, default)
    v = lowercase(envstr(key))
    isempty(v) && return default
    v in ("true", "1") && return true
    v in ("false", "0") && return false
    throw(ArgumentError("$key must be true or false; got \"$v\""))
end

function parse_shard(s::AbstractString)
    parts = split(s, '/')
    length(parts) == 2 || throw(ArgumentError("POTTS_TEST_SHARD must be k/n; got \"$s\""))
    k, n = tryparse.(Int, parts)
    (k === nothing || n === nothing) &&
        throw(ArgumentError("POTTS_TEST_SHARD must be k/n with integers k, n; got \"$s\""))
    return (k, n)
end

# `shard` is a tuple `(k, n)` of integers with 1 ≤ k ≤ n; the one check of both the keyword
# and POTTS_TEST_SHARD
function as_shard(s)
    s isa Tuple{Integer, Integer} || throw(
        ArgumentError("shard must be a tuple (k, n) of integers; got $(repr(s))")
    )
    k, n = Int(s[1]), Int(s[2])
    1 <= k <= n || throw(ArgumentError("shard = ($k, $n): need 1 ≤ k ≤ n"))
    return (k, n)
end

function as_workers(w)
    w === nothing && return nothing
    (w isa Integer && w >= 0) ||
        throw(ArgumentError("workers must be an integer ≥ 0 or nothing; got $(repr(w))"))
    return Int(w)
end

as_regex(::Nothing) = nothing
as_regex(r::Regex) = r
as_regex(s::AbstractString) = Regex(s)
function as_regex(x)
    throw(ArgumentError("name must be a Regex, a string or nothing; got $(repr(x))"))
end

"""
    inline_pattern(r::Regex) -> String

The pattern of `r` with its flags written inline (`r"abc"i` gives `"(?i)abc"`), so that a
package's subprocess that reads it from `POTTS_TEST_NAME` matches the same names. Only the
flags `i`, `m`, `s` and `x` can be written inline; another throws an `ArgumentError`.
"""
function inline_pattern(r::Regex)
    flags = match(r"\"([a-z]*)\z", repr(r))
    f = flags === nothing ? "" : flags[1]
    all(in("imsx"), f) || throw(
        ArgumentError(
            "the name pattern $(repr(r)) has a flag that cannot be written inline \
            (only i, m, s and x can); pass the pattern as a string"
        )
    )
    return isempty(f) ? r.pattern : "(?$f)" * r.pattern
end

as_tags(t::Symbol) = [t]
as_tags(t::AbstractString) = Symbol.(filter!(!isempty, strip.(split(t, ','))))
as_tags(t) = Symbol[Symbol(x) for x in t]

# ---------------------------------------------------------------------------------------
# test_groups.toml

"""
The test groups of one package: the settings at the top of its `test_groups.toml` and one
table per group.
"""
struct GroupTable
    testdir::String
    settings::Dict{String, Any}
    groups::Dict{String, Dict{String, Any}}
end

const SETTING_KEYS = (
    "all", "workers", "worker_threads", "testitem_timeout", "memory_threshold", "logs",
    "kaimon", "kaimon_default",
)
const GROUP_KEYS = (
    "tags", "exclude_tags", "dirs", "files", "exclude_files", "package", "groups",
    "device", "workers", "min_threads", "qa", "rocm_check", "kaimon",
    "lanes", "max_lanes", "lane_timeout", "rocm_check_set",
)
const LANE_KEYS = ("name", "set", "group", "groups", "shard", "threads", "default")

"""
    load_groups(testdir) -> GroupTable

The groups of `testdir/test_groups.toml`. An unknown key or setting, a missing `all` list,
or an `all` entry that is not a group throws an `ArgumentError`.
"""
function load_groups(testdir::AbstractString)
    path = joinpath(testdir, "test_groups.toml")
    isfile(path) || throw(ArgumentError("no test_groups.toml in $testdir"))
    raw = TOML.parsefile(path)
    settings = Dict{String, Any}()
    groups = Dict{String, Dict{String, Any}}()
    for (key, val) in raw
        if val isa AbstractDict
            for k in keys(val)
                k in GROUP_KEYS ||
                    throw(ArgumentError("$path: unknown key \"$k\" in group \"$key\""))
            end
            groups[key] = Dict{String, Any}(val)
        else
            key in SETTING_KEYS || throw(ArgumentError("$path: unknown setting \"$key\""))
            settings[key] = val
        end
    end
    haskey(settings, "all") || throw(ArgumentError("$path: missing the `all` list"))
    for g in settings["all"]
        haskey(groups, g) || throw(ArgumentError("$path: `all` names unknown group \"$g\""))
        is_gate(groups[g]) && throw(ArgumentError("$path: `all` names the gate \"$g\""))
    end
    check_kaimon_mark(path, "the setting", get(settings, "kaimon", nothing))
    default = get(settings, "kaimon_default", nothing)
    (default === nothing || haskey(groups, default)) || throw(
        ArgumentError("$path: kaimon_default names unknown group $(repr(default))")
    )
    for (name, opts) in groups
        check_kaimon_mark(path, "group \"$name\"", get(opts, "kaimon", nothing))
        is_gate(opts) && parse_lanes(path, groups, name, opts)
    end
    return GroupTable(abspath(testdir), settings, groups)
end

# `kaimon = "pattern"`: under Kaimon the group runs only with a pattern (check_kaimon_rule)
function check_kaimon_mark(path, where, mark)
    (mark === nothing || mark == "pattern") && return nothing
    msg = "$path: $where has kaimon = $(repr(mark)); the one value is \"pattern\""
    throw(ArgumentError(msg))
end

function valid_groups(t::GroupTable)
    return join(["All"; sort!(collect(keys(t.groups)))], ", ")
end

# The group of a warm session (runner/session.jl): `All` when it runs only this package's
# items, else the first group of `all` that does (at the root: PottsDynamics, not every
# package).
function session_group(testdir::AbstractString)
    t = load_groups(testdir)
    local_groups = filter(g -> is_item_group(t.groups[g]), t.settings["all"])
    length(local_groups) == length(t.settings["all"]) && return "All"
    return isempty(local_groups) ? "All" : first(local_groups)
end

# a group of this package's items (not another package's suite, not a group of groups, not
# the gate)
is_item_group(opts) = !haskey(opts, "package") && !haskey(opts, "groups") && !is_gate(opts)

# the gate: a group of lanes (GROUP=Gate)
is_gate(opts) = haskey(opts, "lanes") || haskey(opts, "max_lanes") ||
    haskey(opts, "lane_timeout") || haskey(opts, "rocm_check_set")

# a group whose tags name `qa`: its `:qa` items run whatever `qa` says when it is named
is_qa_group(opts) = "qa" in get(opts, "tags", String[])

"""
    all_groups(t, qa) -> Vector{String}

The groups of `GROUP=All`: the `all` list of the table, without the qa groups (groups whose
`tags` name `qa`) when `qa` is false.
"""
function all_groups(t::GroupTable, qa::Bool)
    return [g for g in t.settings["all"] if qa || !is_qa_group(t.groups[g])]
end

package_dir(t::GroupTable, pkg) = joinpath(dirname(t.testdir), "lib", pkg, "test")

# GROUP = "<Package>_<group>" for a package that a group of this table runs
function split_package_group(t::GroupTable, name::AbstractString)
    for opts in values(t.groups)
        pkg = get(opts, "package", nothing)
        pkg === nothing && continue
        prefix = pkg * "_"
        startswith(name, prefix) && return (pkg, name[(lastindex(prefix) + 1):end])
    end
    return nothing
end

# ---------------------------------------------------------------------------------------
# The selection of one run

"""What the caller asked for: the keywords of `run_tests`."""
struct Selection
    name::Union{Regex, Nothing}
    tags::Vector{Symbol}
    file::Union{String, Nothing}
    qa::Bool
    workers::Union{Int, Nothing}
    shard::Tuple{Int, Int}
end

"""
    run_tests(testdir = <the active test project's directory>;
              group, name, tags, file, qa, workers, shard)

Run the test items of the package whose test directory is `testdir`. Each keyword's default
comes from the environment (see [`PottsTestRunner`](@ref)), so CI, the gates, a REPL and an
agent differ only in the variables they set.

- `group`: a group of `testdir/test_groups.toml` or `"All"`. At the root, also
  `"<Package>_<group>"`: a group of a package that a group of the root table runs.
- `name`: a `Regex` or a regex string on item names. A `Regex` passes to a package's
  subprocess with its flags inline (`r"x"i` as `"(?i)x"`).
- `tags`: items that carry any of these tags (`Symbol`s, or a comma list).
- `file`: a test file, relative to `testdir`: every item of that file. `group` and `shard`
  are not used.
- `qa`: `false` skips the `:qa` items and drops the qa groups (groups whose `tags` name
  `qa`) from `All`. A qa group named in `group` runs its items either way.
- `workers`: worker processes (an integer ≥ 0); `0` runs the items in this process.
- `shard`: a tuple `(k, n)` of integers, 1 ≤ k ≤ n: only the k-th of n shards of the test
  files.

Kaimon's `run_tests` tool runs `runtests.jl` with its profile's `GROUP` and its pattern as
the one argument (see [`name_pattern`](@ref)), so it is a supported route too.
"""
function run_tests(
        testdir::AbstractString = dirname(Base.active_project());
        group::AbstractString = env_group(), name = env_name(), tags = env_tags(),
        file::Union{AbstractString, Nothing} = nothing, qa::Bool = env_qa(),
        workers = env_workers(), shard = env_shard()
    )
    sel = Selection(
        as_regex(name), as_tags(tags), file === nothing ? nothing : String(file), qa,
        as_workers(workers), as_shard(shard),
    )
    t = load_groups(testdir)
    if sel.file !== nothing
        path = joinpath(t.testdir, sel.file)
        isfile(path) || throw(ArgumentError("no test file $path"))
        paths, skip = with_setup_files(t.testdir, [sel.file])
        return run_items(t, Dict{String, Any}[], sel; paths, skip)
    end
    return run_group(t, String(group), sel)
end

"""
    run_tests(testdir::AbstractString, args::AbstractVector{<:AbstractString})

The entry point of `runtests.jl`: `args` is at most one item-name pattern (see
[`name_pattern`](@ref)); `GROUP` and the other selections come from the environment. Under
Kaimon, a group marked `kaimon = "pattern"` needs a pattern and `Gate` does not run (see
[`check_kaimon_rule`](@ref)).
"""
function run_tests(testdir::AbstractString, args::AbstractVector{<:AbstractString})
    name = name_pattern(args)
    group = env_group()
    check_kaimon_rule(load_groups(testdir), group, name)
    return run_tests(testdir; group, name)
end

"""
    check_kaimon_rule(t, group, name)

Under Kaimon (`KAIMON_TEST_RUN_ID` set), a group that `test_groups.toml` marks
`kaimon = "pattern"` (a heavy suite: the setting marks `All`) runs only with an item-name
pattern, and `Gate` does not run: its parallel lanes would share the one memory scope of a
Kaimon run. Otherwise this throws an `ArgumentError`: a whole heavy suite runs outside
Kaimon.
"""
function check_kaimon_rule(t::GroupTable, group::AbstractString, name)
    isempty(envstr("KAIMON_TEST_RUN_ID")) && return nothing
    group == "Gate" && throw(
        ArgumentError(
            "GROUP=Gate does not run under Kaimon: its parallel lanes would share one \
            memory scope. Run one group with a pattern, or a whole suite with Julia \
            directly (tools/kaimon.md)"
        )
    )
    name === nothing || return nothing
    mark = if group == "All"
        get(t.settings, "kaimon", nothing)
    else
        get(get(t.groups, group, Dict{String, Any}()), "kaimon", nothing)
    end
    mark == "pattern" || return nothing
    throw(
        ArgumentError(
            "GROUP=$group in $(t.testdir) is a heavy suite: under Kaimon it runs only with \
            an item-name pattern. Run the whole suite with Julia directly \
            (tools/kaimon.md)"
        )
    )
end

# the test files are included into `Main`, which must know the macros
function ensure_testitem_macros()
    isdefined(Main, Symbol("@testitem")) ||
        Core.eval(Main, :(using ReTestItems: @testitem, @testsetup))
    return nothing
end

function run_group(t::GroupTable, name::String, sel::Selection)
    if name == "All"
        return run_sequence(t, all_groups(t, sel.qa), sel)
    elseif haskey(t.groups, name)
        is_gate(t.groups[name]) && return run_gate(t, name, sel)
        return run_sequence(t, [name], sel)
    end
    split = split_package_group(t, name)
    if split === nothing
        packages = sort!([o["package"] for o in values(t.groups) if haskey(o, "package")])
        more = isempty(packages) ? "" :
            ", or <Package>_<group> for a group of $(join(packages, ", "))"
        throw(
            ArgumentError(
                "Unknown test GROUP = \"$name\" in $(t.testdir). Valid groups: \
                $(valid_groups(t))$more."
            )
        )
    end
    return run_package(t, split[1], split[2], sel)
end

# Groups in order; consecutive groups of items run as one ReTestItems run, except that a
# group with file rules runs alone.
function run_sequence(t::GroupTable, names, sel::Selection)
    shard = shard_files(t, names, sel)
    batch = Dict{String, Any}[]
    function flush()
        if !isempty(batch)
            paths, skip = run_paths(t, batch, shard)
            run_items(t, batch, sel; paths, skip)
        end
        return empty!(batch)
    end
    for n in names
        opts = t.groups[n]
        if haskey(opts, "package")
            flush()
            run_package(t, opts["package"], "All", sel)
        elseif haskey(opts, "groups")
            flush()
            run_composite(t, n, opts, sel)
        else
            has_file_rules(opts) && flush()
            push!(batch, merge(opts, Dict{String, Any}("name" => n)))
            has_file_rules(opts) && flush()
        end
    end
    flush()
    return nothing
end

"""
    selection_filters(sel) -> Vector{String}

The parts of the selection `sel` that narrow the items of a group: a name pattern, tags, a
file or a shard, one line each (empty for a whole group). A filtered run compiles only the
kernels of the items it selects, so the device IR checks that need every kernel of a suite
do not apply to it (see [`rocm_check_skip`](@ref) and `POTTS_TEST_FILTERED`).
"""
function selection_filters(sel::Selection)
    filters = String[]
    sel.name === nothing || push!(filters, "name $(repr(sel.name))")
    isempty(sel.tags) || push!(filters, "tags $(join(sel.tags, ','))")
    sel.file === nothing || push!(filters, "file $(sel.file)")
    sel.shard == (1, 1) || push!(filters, "shard $(sel.shard[1])/$(sel.shard[2])")
    return filters
end

"""
    rocm_check_skip(gpu, sel) -> Union{String, Nothing}

Why a group of groups does not run its `rocm_check` on the device `gpu` for the selection
`sel`, or `nothing` when it runs it. The check reads the device IR scans of the whole
group, so it runs only on ROCm and only when no name pattern, tags, file or shard narrows
the items (see [`selection_filters`](@ref)): a filtered run compiles only some kernels,
and the check would fail.
"""
function rocm_check_skip(gpu, sel::Selection)
    gpu == "rocm" || return "device $(isempty(gpu) ? "none" : gpu), not rocm"
    filters = selection_filters(sel)
    isempty(filters) && return nothing
    return "filtered run ($(join(filters, "; "))): only some kernels compiled"
end

# A group of groups (GROUP=GPU): its members run in turn, on one device, then its check
# (see `rocm_check_skip`).
function run_composite(t::GroupTable, name, opts, sel::Selection)
    device = get(opts, "device", false) == true
    gpu = requested_device()
    device && isempty(gpu) && (gpu = platform_device())
    irdir = envstr("POTTS_DEVICE_IR_DIR")
    isempty(irdir) ? (irdir = mktempdir()) : mkpath(irdir)
    qa = sel.qa && get(opts, "qa", true) == true
    sub = Selection(sel.name, sel.tags, nothing, qa, sel.workers, sel.shard)
    @info "GROUP=$name" device = gpu
    withenv("POTTS_GPU" => gpu, "POTTS_DEVICE_IR_DIR" => irdir) do
        for member in opts["groups"]
            run_group(t, member, sub)
        end
        check = get(opts, "rocm_check", nothing)
        skip = check === nothing ? nothing : rocm_check_skip(gpu, sel)
        if skip !== nothing
            @info "GROUP=$name: $check not run ($skip)"
        elseif check !== nothing
            run_julia(t.testdir, joinpath(t.testdir, check), sub)
        end
    end
    return nothing
end

# another package's suite, in its own test environment, in a subprocess
function run_package(t::GroupTable, pkg, group, sel::Selection)
    dir = package_dir(t, pkg)
    isdir(dir) || throw(ArgumentError("no test directory $dir for package $pkg"))
    return withenv("GROUP" => group) do
        run_julia(dir, joinpath(dir, "runtests.jl"), sel)
    end
end

function run_julia(project, script, sel::Selection)
    bounds = Base.JLOptions().check_bounds == 0 ? ["--check-bounds=auto"] : String[]
    # the package's process gets the caller's threads, so its workers do too (README)
    threads = "--threads=$(Threads.nthreads())"
    julia = Base.julia_cmd()
    cmd = `$julia --startup-file=no $bounds $threads --project=$project $script`
    @info "Running $script" GROUP = get(ENV, "GROUP", "")
    return run(addenv(cmd, selection_env(sel)...))
end

# the selection, passed on to a subprocess as its environment
function selection_env(sel::Selection)
    env = Pair{String, String}[
        "POTTS_TEST_NAME" => sel.name === nothing ? "" : inline_pattern(sel.name),
        "POTTS_TEST_TAGS" => join(sel.tags, ','),
        "POTTS_TEST_QA" => string(sel.qa),
        "POTTS_TEST_SHARD" => "$(sel.shard[1])/$(sel.shard[2])",
    ]
    sel.workers === nothing || push!(env, "POTTS_TEST_WORKERS" => string(sel.workers))
    return env
end

# ---------------------------------------------------------------------------------------
# The gate (GROUP=Gate): whole suites in parallel lanes, one Julia process per group

"""
One lane of the gate: the groups it runs in turn, one process each, stopping at the first
failure. `set` is the name the gate's pattern matches; a lane with `default = false` runs
only when a pattern selects it.
"""
struct Lane
    name::String
    set::String
    groups::Vector{String}
    composite::Bool                  # given as `groups`: the summary lists each group
    shard::String
    threads::Int
    default::Bool
end

function lane_shard(s)
    s isa AbstractString || return nothing
    parts = split(s, '/')
    length(parts) == 2 || return nothing
    k, n = tryparse.(Int, parts)
    (k === nothing || n === nothing || !(1 <= k <= n)) && return nothing
    return (k, n)
end

# The lanes of the gate `gate` of a table, checked; an error throws an ArgumentError.
function parse_lanes(path, groups, gate, opts)
    at = "$path: group \"$gate\""
    cap = get(opts, "max_lanes", 5)
    (cap isa Integer && cap >= 1) ||
        throw(ArgumentError("$at: max_lanes must be an integer ≥ 1; got $(repr(cap))"))
    limit = get(opts, "lane_timeout", 5400)
    (limit isa Real && limit > 0) ||
        throw(ArgumentError("$at: lane_timeout must be seconds > 0; got $(repr(limit))"))
    raw = get(opts, "lanes", Any[])
    (raw isa AbstractVector && !isempty(raw)) ||
        throw(ArgumentError("$at has no lanes ([[$gate.lanes]] tables)"))
    lanes = Lane[]
    for l in raw
        l isa AbstractDict || throw(ArgumentError("$at: a lane must be a table"))
        for k in keys(l)
            k in LANE_KEYS || throw(ArgumentError("$at: unknown key \"$k\" in a lane"))
        end
        name = get(l, "name", "")
        (name isa AbstractString && !isempty(name)) ||
            throw(ArgumentError("$at: every lane needs a `name`"))
        any(x -> x.name == name, lanes) &&
            throw(ArgumentError("$at names the lane \"$name\" twice"))
        single, many = haskey(l, "group"), haskey(l, "groups")
        single && many &&
            throw(ArgumentError("$at: lane \"$name\" sets both `group` and `groups`"))
        single || many ||
            throw(ArgumentError("$at: lane \"$name\" needs `group` or `groups`"))
        members = single ? [string(l["group"])] : [string(g) for g in l["groups"]]
        isempty(members) && throw(ArgumentError("$at: lane \"$name\" has no groups"))
        for g in members
            (haskey(groups, g) && !is_gate(groups[g])) ||
                throw(ArgumentError("$at: lane \"$name\" names unknown group \"$g\""))
        end
        shard = get(l, "shard", "1/1")
        lane_shard(shard) === nothing && throw(
            ArgumentError(
                "$at: lane \"$name\" has shard = $(repr(shard)); need \"k/n\" with \
                integers 1 ≤ k ≤ n"
            )
        )
        threads = get(l, "threads", 1)
        (threads isa Integer && threads >= 1) || throw(
            ArgumentError("$at: lane \"$name\": threads must be an integer ≥ 1")
        )
        default = get(l, "default", true)
        default isa Bool ||
            throw(ArgumentError("$at: lane \"$name\": default must be true or false"))
        set = string(get(l, "set", name))
        push!(lanes, Lane(name, set, members, many, shard, Int(threads), default))
    end
    check_gate_check(at, dirname(path), opts, lanes)
    return lanes
end

# The gate's `rocm_check` (a script of the test directory) and `rocm_check_set` (the lane
# set whose lanes write the device IR it reads) go together; an error throws an
# ArgumentError.
function check_gate_check(at, testdir, opts, lanes)
    check = get(opts, "rocm_check", nothing)
    set = get(opts, "rocm_check_set", nothing)
    check === nothing && set === nothing && return nothing
    (check isa AbstractString && set isa AbstractString) || throw(
        ArgumentError(
            "$at: rocm_check and rocm_check_set go together (the script, and the lane \
            set whose lanes write the device IR it reads); got rocm_check = \
            $(repr(check)), rocm_check_set = $(repr(set))"
        )
    )
    any(l -> l.set == set, lanes) || throw(
        ArgumentError(
            "$at: rocm_check_set = $(repr(set)) names no lane set; the lane sets: \
            $(join(unique(l.set for l in lanes), ", "))"
        )
    )
    file = joinpath(testdir, check)
    isfile(file) ||
        throw(ArgumentError("$at: rocm_check = $(repr(check)): no file $file"))
    return nothing
end

"""
    gate_lanes(t, gate) -> Vector{Lane}

The lanes of the gate group `gate` of `t`, in table order (the order they start in).
"""
function gate_lanes(t::GroupTable, gate::AbstractString)
    path = joinpath(t.testdir, "test_groups.toml")
    return parse_lanes(path, t.groups, gate, t.groups[gate])
end

"""
    select_lanes(lanes, pattern) -> Vector{Lane}

The lanes a gate run starts: with no pattern, the lanes whose `default` is true; else the
lanes whose `set` the pattern matches in full. A pattern that matches no set throws an
`ArgumentError` that lists the sets.
"""
function select_lanes(lanes, pattern::Union{Regex, Nothing})
    pattern === nothing && return filter(l -> l.default, lanes)
    full = Regex("\\A(?:" * inline_pattern(pattern) * ")\\z")
    picked = filter(l -> occursin(full, l.set), lanes)
    isempty(picked) && throw(
        ArgumentError(
            "no lane of the gate matches $(repr(pattern)) (a pattern matches a lane set \
            in full); the lane sets: $(join(unique(l.set for l in lanes), ", "))"
        )
    )
    return picked
end

"""
    precompile_envs(t, lanes) -> Vector{String}

The test environments that the processes of `lanes` load: the root's first, then each
package's that a lane's groups run (through a package group, a group of groups, or a
`<Package>_<group>` member). The gate compiles them before any lane starts.
"""
function precompile_envs(t::GroupTable, lanes)
    envs = [t.testdir]
    add(dir) = (dir in envs || push!(envs, dir); nothing)
    function visit(g)
        if haskey(t.groups, g)
            opts = t.groups[g]
            haskey(opts, "package") && add(package_dir(t, opts["package"]))
            haskey(opts, "groups") && foreach(visit, opts["groups"])
        else
            split = split_package_group(t, g)
            split === nothing || add(package_dir(t, split[1]))
        end
        return nothing
    end
    for l in lanes
        foreach(visit, l.groups)
    end
    return envs
end

# The variables of a Kaimon run, and the selection of the gate run itself, do not reach a
# lane: a lane runs its whole group. POTTS_TEST_QA, POTTS_TEST_WORKERS and
# POTTS_TEST_PASSLOG pass through on purpose (a pass log is one file per process).
const LANE_UNSET = (
    "KAIMON_TEST_RUN_ID", "KAIMON_TEST_PROFILE", "POTTS_TEST_NAME", "POTTS_TEST_TAGS",
    "POTTS_TEST_SHARD", "POTTS_LANE_CPUS", "POTTS_LANE_CPU", "GROUP",
)

function lane_env(vars::Pair...)
    env = Dict{String, String}(ENV)
    foreach(k -> delete!(env, k), LANE_UNSET)
    for (k, v) in vars
        isempty(v) ? delete!(env, k) : (env[k] = v)
    end
    return env
end

# Run `cmd` with its output in `io`, and kill it `limit + grace` seconds after it starts.
# The code of a process ended by a signal is 128 + the signal, as in a shell. A run is a
# timeout when this kill fired, or when it failed after `limit` seconds (the launcher's own
# `timeout` killed it).
function run_limited(cmd, io, limit, grace)
    t0 = time()
    proc = run(pipeline(cmd; stdout = io, stderr = io); wait = false)
    fired = Ref(false)
    timer = Timer(limit + grace) do _
        fired[] = true
        try
            process_running(proc) && kill(proc, 9)
        catch
        end
    end
    wait(proc)
    close(timer)
    secs = time() - t0
    code = proc.termsignal != 0 ? 128 + Int(proc.termsignal) : Int(proc.exitcode)
    return (; code, secs, timeout = fired[] || (code != 0 && secs >= limit))
end

# The launcher of the lanes' processes: POTTS_LANE_JULIA (a script that takes Julia's
# arguments, for example to pin the lane's cores or cap its memory), else this Julia.
function lane_launcher()
    l = envstr("POTTS_LANE_JULIA")
    return isempty(l) ? (Base.julia_cmd(), false) : (Cmd([l]), true)
end

function lane_grace(launcher::Bool)
    g = envstr("POTTS_LANE_GRACE")
    return isempty(g) ? (launcher ? 60.0 : 0.0) : parse(Float64, g)
end

function gate_logs(t::GroupTable)
    d = envstr("POTTS_GATE_LOGS")
    return isempty(d) ? joinpath(tempdir(), "gate-" * basename(dirname(t.testdir))) : d
end

# One lane: its groups in turn, all into `<logs>/<lane>.log`, stopping at the first failure.
# `irdir` is the lane's POTTS_DEVICE_IR_DIR: the gate's IR directory for a lane of the
# check set, else "" (the variable is unset, so the lane cannot write a scan there).
function run_lane(t::GroupTable, l::Lane, julia, cpu, limit, grace, logs, irdir)
    script = joinpath(t.testdir, "runtests.jl")
    subs = []
    open(joinpath(logs, l.name * ".log"), "w") do io
        for g in l.groups
            threads = max(l.threads, get(t.groups[g], "min_threads", 1))
            env = lane_env(
                "GROUP" => g, "POTTS_TEST_SHARD" => l.shard, "POTTS_LANE_CPU" => cpu,
                "POTTS_LANE_NAME" => l.name, "POTTS_DEVICE_IR_DIR" => irdir,
                "POTTS_LANE_TIMEOUT" => string(round(Int, limit)),
            )
            project = t.testdir
            cmd = `$julia --startup-file=no --threads=$threads --project=$project $script`
            println(io, "== GROUP=$g shard $(l.shard), $threads threads, cores $cpu")
            flush(io)
            r = run_limited(setenv(cmd, env; dir = dirname(t.testdir)), io, limit, grace)
            push!(subs, (; group = g, r...))
            r.code == 0 || break
        end
    end
    return (;
        lane = l, code = last(subs).code, secs = sum(s.secs for s in subs),
        timeout = any(s.timeout for s in subs), subs,
    )
end

function precompile_gate(t::GroupTable, lanes, julia, grace, logs)
    path = joinpath(logs, "precompile.log")
    return open(path, "w") do io
        for env in precompile_envs(t, lanes)
            vars = lane_env(
                "POTTS_LANE_NAME" => "precompile", "POTTS_LANE_TIMEOUT" => "1800"
            )
            cmd = `$julia --startup-file=no --project=$env -e "using Pkg; Pkg.precompile()"`
            println(io, "== precompile $env")
            flush(io)
            r = run_limited(setenv(cmd, vars; dir = dirname(t.testdir)), io, 1800, grace)
            r.code == 0 || return (; r..., env)
        end
        return (; code = 0, secs = 0.0, timeout = false, env = "")
    end
end

# A line of summary.txt, in the format of the gate script it replaces
function summary_line(name, code, secs, timeout)
    s = round(Int, secs)
    return rpad(name, 22) * " exit " * rpad(string(code), 3) * " " *
        lpad(string(div(s, 60)), 3) * " min " * lpad(string(rem(s, 60)), 2, '0') * " s" *
        (timeout ? " timeout" : "")
end

function print_tail(path, n = 40)
    isfile(path) || return nothing
    lines = readlines(path)
    println("---- the last $(min(n, length(lines))) lines of $path")
    foreach(println, lines[max(1, end - n + 1):end])
    println("----")
    return nothing
end

# The gate's IR directory: `<logs>/device-ir`, emptied, when a selected lane is in the check
# set; else "" (no lane gets one). Emptied so that a scan of an earlier run never counts.
function gate_irdir(opts, lanes, logs)
    set = get(opts, "rocm_check_set", nothing)
    (set !== nothing && any(l -> l.set == set, lanes)) || return ""
    dir = joinpath(logs, "device-ir")
    rm(dir; recursive = true, force = true)
    return mkpath(dir)
end

# The gate's `rocm_check`, after the lanes: on ROCm, when every selected lane of the check
# set passed, the script runs once on the IR directory, through the lane launcher, into
# `<logs>/device-coverage.log`. Returns `ran`, the run's result fields when it ran, and
# `line`, its summary line (the reason when it did not run; `nothing` without a check).
function run_gate_check(t::GroupTable, opts, lanes, results, julia, cpu, grace, logs, irdir)
    isempty(irdir) && return (; ran = false, line = nothing)
    name = "device-coverage"
    gpu = requested_device()
    isempty(gpu) && (gpu = platform_device())
    gpu == "rocm" ||
        return (; ran = false, line = rpad(name, 22) * " not run (device $gpu, not rocm)")
    set = opts["rocm_check_set"]
    failed = [l.name for l in lanes if l.set == set && results[l.name].code != 0]
    isempty(failed) || return (;
        ran = false, line = rpad(name, 22) * " not run (failed: $(join(failed, ", ")))",
    )
    script = joinpath(t.testdir, opts["rocm_check"])
    limit = 900
    env = lane_env(
        "POTTS_DEVICE_IR_DIR" => irdir, "POTTS_LANE_NAME" => name,
        "POTTS_LANE_CPU" => cpu, "POTTS_LANE_TIMEOUT" => string(limit),
    )
    cmd = `$julia --startup-file=no --project=$(t.testdir) $script`
    r = open(joinpath(logs, name * ".log"), "w") do io
        println(io, "== $script on $irdir ($(join(readdir(irdir), ", ")))")
        flush(io)
        run_limited(setenv(cmd, env; dir = dirname(t.testdir)), io, limit, grace)
    end
    return (; ran = true, r..., line = summary_line(name, r.code, r.secs, r.timeout))
end

"""
    run_gate(t, gate, sel)

`GROUP=Gate`: the lanes of the `[Gate]` table that `sel.name` selects (see
[`select_lanes`](@ref)), each lane in its own Julia processes, at most `max_lanes` at once,
longest first (table order): a lane takes the first free slot and frees it when it ends.
The test environments compile first. Each lane's output goes to `<logs>/<lane>.log`
(`POTTS_GATE_LOGS`, else `<tempdir>/gate-<worktree>`), and `<logs>/summary.txt` gets one
line per lane and per group of a `groups` lane.

With `rocm_check` and `rocm_check_set` set and a lane of that set selected, the lanes of
the set get `POTTS_DEVICE_IR_DIR = <logs>/device-ir` (emptied first) and every other lane
runs without it. After the lanes, on ROCm (`POTTS_GPU`, else the platform's device), when
every selected lane of the set passed, the `rocm_check` script runs once on that directory
(testset and summary line `device-coverage`, log `<logs>/device-coverage.log`); otherwise
the summary says why it did not run.

The run records one testset per lane, with `@test exitcode == 0`; a failed lane prints the
end of its log. A lane process is `POTTS_LANE_JULIA` (else this Julia) with
`POTTS_LANE_CPU` (its slot: one core set of the `;` list `POTTS_LANE_CPUS`, whose first
`max_lanes` entries are the slots; fewer entries run fewer lanes at once),
`POTTS_LANE_TIMEOUT` and `POTTS_LANE_NAME` set, and without the variables of a Kaimon run.
The runner kills a process `lane_timeout` seconds after it starts (plus
`POTTS_LANE_GRACE`, 60 s with a launcher, which enforces the timeout itself). With a
launcher, this backup kill reaches only the process the runner started (on the PC, the
`timeout` inside the lane's scope), not Julia. The in-scope `timeout -s KILL` has ended
Julia by then; a Julia that outlives it stops when the gate's scope ends (`BindsTo=`).
"""
function run_gate(t::GroupTable, gate::AbstractString, sel::Selection)
    opts = t.groups[gate]
    every = gate_lanes(t, gate)
    lanes = select_lanes(every, sel.name)
    cap = Int(get(opts, "max_lanes", 5))
    limit = Float64(get(opts, "lane_timeout", 5400))
    julia, launcher = lane_launcher()
    grace = lane_grace(launcher)
    slots = lane_slots(cap)
    logs = mkpath(gate_logs(t))
    rm(joinpath(logs, "summary.txt"); force = true)
    @info "GROUP=$gate: $(length(lanes)) lanes, at most $(length(slots)) at once" lanes =
        [l.name for l in lanes] logs
    summary = String[]
    @testset "$gate" begin
        pre = precompile_gate(t, lanes, julia, grace, logs)
        if pre.code != 0
            print_tail(joinpath(logs, "precompile.log"))
            push!(summary, summary_line("precompile", pre.code, pre.secs, pre.timeout))
            @testset "precompile" begin
                exitcode = pre.code
                @test exitcode == 0
            end
        else
            irdir = gate_irdir(opts, lanes, logs)
            set = get(opts, "rocm_check_set", nothing)
            function start(l, cpu)
                dir = l.set == set ? irdir : ""
                return run_lane(t, l, julia, cpu, limit, grace, logs, dir)
            end
            function record(r)
                @testset "$(r.lane.name)" begin
                    exitcode = r.code
                    exitcode == 0 || print_tail(joinpath(logs, r.lane.name * ".log"))
                    @test exitcode == 0
                end
                return nothing
            end
            results = run_lanes(start, record, lanes, slots)
            for l in lanes
                r = results[l.name]
                push!(summary, summary_line(l.name, r.code, r.secs, r.timeout))
            end
            for l in lanes, s in (l.composite ? results[l.name].subs : ())
                push!(summary, summary_line(s.group, s.code, s.secs, s.timeout))
            end
            cpu = isempty(slots) ? "" : first(slots)
            c = run_gate_check(t, opts, lanes, results, julia, cpu, grace, logs, irdir)
            c.line === nothing || push!(summary, c.line)
            if c.ran
                @testset "device-coverage" begin
                    exitcode = c.code
                    exitcode == 0 || print_tail(joinpath(logs, "device-coverage.log"))
                    @test exitcode == 0
                end
            end
        end
        write(joinpath(logs, "summary.txt"), join(summary, '\n') * '\n')
        println("GROUP=$gate summary ($logs):")
        foreach(println, summary)
    end
    return nothing
end

# The slots of a gate run: the core sets of `POTTS_LANE_CPUS` (a `;` list), at most `cap`
# of them; without the variable, `cap` slots with no cores.
function lane_slots(cap::Integer)
    cpus = filter!(!isempty, String.(strip.(split(envstr("POTTS_LANE_CPUS"), ';'))))
    return isempty(cpus) ? fill("", cap) : first(cpus, cap)
end

# `f(lane, slot)` for each lane, in order, as many at once as there are slots: a lane
# takes the first free slot (its core set) and frees it when it ends. `record(result)` runs
# in this task as each lane ends (testsets are task-local). A lane whose `f` throws ends
# with code -1 and its error logged.
function run_lanes(f::F, record::R, lanes, slots) where {F, R}
    free = Channel{String}(length(slots))
    foreach(s -> put!(free, s), slots)
    done = Channel{Any}(length(lanes))
    feeder = @async for l in lanes
        slot = take!(free)
        @async try
            put!(done, f(l, slot))
        catch e
            @error "lane $(l.name) failed to run" exception = (e, catch_backtrace())
            put!(done, (; lane = l, code = -1, secs = 0.0, timeout = false, subs = []))
        finally
            put!(free, slot)
        end
    end
    results = Dict{String, Any}()
    for _ in lanes
        r = take!(done)
        results[r.lane.name] = r
        record(r)
    end
    wait(feeder)
    return results
end

"""
    kaimon_toml(testdir) -> String

The `kaimon.toml` of the package whose test directory is `testdir` (written next to that
directory by `test/runner/kaimon_profiles.jl`): one Kaimon test profile per group of its
`test_groups.toml` and `All`, each setting `GROUP`, with `threads` from the group's
`min_threads`. `[test]` sets the group of a run without a profile, `kaimon_default`.
"""
function kaimon_toml(testdir::AbstractString)
    t = load_groups(testdir)
    io = IOBuffer()
    println(io, "# Kaimon test profiles: run_tests(profile = \"<group>\") runs")
    println(io, "# GROUP=<group> of test/test_groups.toml. Generated from that table by")
    println(io, "# test/runner/kaimon_profiles.jl: edit the table, then run the script.")
    println(io)
    println(io, "[test]")
    default = get(t.settings, "kaimon_default", nothing)
    if default !== nothing
        println(io, "# a run without a profile")
        println(io, "env = { GROUP = \"$default\" }")
    end
    for name in ["All"; sort!(collect(keys(t.groups)))]
        opts = name == "All" ? t.settings : t.groups[name]
        println(io)
        println(io, "[test.profiles.$name]")
        get(opts, "kaimon", nothing) == "pattern" &&
            println(io, "# heavy: under Kaimon it needs a pattern; the gate runs it whole")
        println(io, "env = { GROUP = \"$name\" }")
        haskey(opts, "min_threads") && println(io, "threads = \"$(opts["min_threads"])\"")
    end
    return String(take!(io))
end

# ---------------------------------------------------------------------------------------
# One ReTestItems run over the items of some groups

has_tag(ti, tag) = tag in ti.tags
tagset(opts, key) = Symbol.(get(opts, key, String[]))

function file_rules(opts)
    return (
        get(opts, "dirs", String[]), get(opts, "files", String[]),
        get(opts, "exclude_files", String[]),
    )
end
has_file_rules(opts) = any(!isempty, file_rules(opts))

function file_in_group(opts, rel::AbstractString)
    dirs, files, excl = file_rules(opts)
    rel in excl && return false
    (isempty(dirs) && isempty(files)) && return true
    return any(d -> startswith(rel, d * "/"), dirs) || rel in files
end

# ReTestItems shows a filter only an item's name and tags: a group's files are chosen by the
# paths of its run (`run_paths`), so a group with file rules runs on its own
function item_in_group(opts, tags)
    want = tagset(opts, "tags")
    (isempty(want) || any(in(tags), want)) || return false
    any(in(tags), tagset(opts, "exclude_tags")) && return false
    # items that need the process's threads run only in a group that names them
    return !(:multithreaded in tags) || :multithreaded in want
end

"""Every test file under `testdir`, relative to it, in a fixed order."""
function test_files(testdir)
    out = String[]
    for (root, _, files) in walkdir(testdir), f in files
        is_test_file(f) && push!(out, relpath(joinpath(root, f), testdir))
    end
    return sort!(replace.(out, '\\' => '/'))
end

function is_test_file(f)
    return endswith(f, "_tests.jl") || endswith(f, "_test.jl") ||
        endswith(f, "-tests.jl") || endswith(f, "-test.jl")
end

"""
    shards(testdir, files, n) -> Vector{Vector{String}}

Deal `files` (relative to `testdir`) to `n` shards, longest first by the weights of
`shard_weights.toml`. A file and the files whose items use a `@testsetup` it defines are
dealt as one unit (see [`setup_units`](@ref)), so every item's setups are in its shard.
"""
function shards(testdir, files, n)
    p = joinpath(testdir, "shard_weights.toml")
    weights = if isfile(p)
        Dict{String, Float64}(k => Float64(v) for (k, v) in TOML.parsefile(p)["seconds"])
    else
        Dict{String, Float64}()
    end
    known = [weights[f] for f in files if haskey(weights, f)]
    fallback = isempty(known) ? 1.0 : sort(known)[cld(length(known), 2)]
    w(f) = get(weights, f, fallback)
    units = setup_units(testdir, files)
    wu(u) = sum(w, u; init = 0.0)
    load = zeros(n)
    shard = Dict{String, Int}()
    for u in sort(units; by = u -> (-wu(u), first(u)))        # longest first, ties by name
        j = argmin(load)
        for f in u
            shard[f] = j
        end
        load[j] += wu(u)
    end
    return [[f for f in files if shard[f] == j] for j in 1:n]
end

# The paths of a run, and the names of the items not to run: the test directory, or its
# files when a group picks files or the files are sharded. A run of files also loads the
# files that define the setups of their items (`with_setup_files`).
function run_paths(t::GroupTable, batch, shard)
    (shard === nothing && !any(has_file_rules, batch)) && return [t.testdir], Set{String}()
    in_batch(f) = any(g -> file_in_group(g, f), batch)
    in_shard(f) = shard === nothing || f in shard
    files = filter(f -> in_batch(f) && in_shard(f), test_files(t.testdir))
    return with_setup_files(t.testdir, files)
end

# The files of this shard (`nothing` when the run is not sharded). The files of all the item
# groups of the run are dealt together, so that every file runs in exactly one shard.
function shard_files(t::GroupTable, names, sel::Selection)
    k, n = sel.shard
    n == 1 && return nothing
    local_groups = [t.groups[g] for g in names if is_item_group(t.groups[g])]
    files = filter(f -> any(g -> file_in_group(g, f), local_groups), test_files(t.testdir))
    mine = shards(t.testdir, files, n)[k]
    @info "Shard $k/$n: $(length(mine)) of $(length(files)) files" mine
    return Set(mine)
end

# ---------------------------------------------------------------------------------------
# Test setups across files
#
# ReTestItems loads every `*_testsetup.jl` / `*_testsetups.jl` file of the project, but it
# reads a `@testsetup` that a `*_tests.jl` file defines only when that file is among the
# paths of the run. An item whose setup is missing does not fail the scan: it errors when it
# runs, with an `UndefVarError` for the setup module. A run of a subset of the files (a
# shard, a group with file rules, a `file` run) must therefore bring the defining files.

_macro(ex) = ex isa Expr && ex.head === :macrocall ? ex.args[1] : nothing

# the value of the keyword `key = [...]` of a `@testitem` expression, as symbols
function _item_list(ex, key)
    for a in ex.args
        a isa Expr && a.head === :(=) && a.args[1] === key && a.args[2] isa Expr &&
            return Symbol[s for s in a.args[2].args if s isa Symbol]
    end
    return Symbol[]
end

"""
    file_setups(path) -> (defines, uses, items)

The `@testsetup` modules that the test file `path` defines, the setups that its items use,
and the names of its items. Only top-level macro calls count, as in ReTestItems. A file that
is missing or does not parse gives nothing (ReTestItems reports the parse error).
"""
function file_setups(path)
    defines, uses, items = Symbol[], Symbol[], String[]
    isfile(path) || return defines, uses, items
    top = try
        Meta.parseall(read(path, String); filename = path)
    catch
        return defines, uses, items
    end
    for ex in top.args
        m = _macro(ex)
        if m === Symbol("@testsetup")
            mod = ex.args[end]
            mod isa Expr && mod.head === :module && push!(defines, mod.args[2])
        elseif m === Symbol("@testitem")
            name = findfirst(a -> a isa String, ex.args)
            name === nothing || push!(items, ex.args[name])
            append!(uses, _item_list(ex, :setup))
        end
    end
    return defines, unique!(uses), items
end

const NO_SETUPS = (Symbol[], Symbol[], String[])

"""
    setup_index(testdir) -> Dict{String, Tuple}

[`file_setups`](@ref) of every test file of `testdir`, by its path relative to `testdir`.
"""
function setup_index(testdir)
    return Dict(f => file_setups(joinpath(testdir, f)) for f in test_files(testdir))
end

# setup name => the test files that define it (the setup files, which ReTestItems always
# loads, are not test files)
function setup_definers(index)
    out = Dict{Symbol, Vector{String}}()
    for f in sort!(collect(keys(index))), s in index[f][1]
        push!(get!(out, s, String[]), f)
    end
    return out
end

"""
    setup_units(testdir, files; index = setup_index(testdir)) -> Vector{Vector{String}}

`files` partitioned into units: two files are in one unit when one of them uses a
`@testsetup` that the other defines (and so on, transitively). Each unit keeps the order of
`files`.
"""
function setup_units(testdir, files; index = setup_index(testdir))
    pos = Dict(f => i for (i, f) in enumerate(files))
    parent = collect(eachindex(files))
    root(i) = parent[i] == i ? i : (parent[i] = root(parent[i]))
    defs = setup_definers(index)
    for (i, f) in enumerate(files), s in get(index, f, NO_SETUPS)[2]
        for d in get(defs, s, String[])
            j = get(pos, d, 0)
            j == 0 || (parent[root(j)] = root(i))
        end
    end
    units = Dict{Int, Vector{String}}()
    for (i, f) in enumerate(files)
        push!(get!(units, root(i), String[]), f)
    end
    return sort!(collect(values(units)); by = u -> pos[first(u)])
end

"""
    with_setup_files(testdir, files; index = setup_index(testdir)) -> (paths, skip)

The paths of a run of `files` (relative to `testdir`): `files`, plus the other test files
that define a `@testsetup` their items use (transitively). The items of those added files
must not run, so `skip` holds their names. An item name in both an added file and a file of
the run cannot be told apart by a ReTestItems filter (it sees names, not files), so it
throws an `ArgumentError` that names the setup to move.
"""
function with_setup_files(testdir, files; index = setup_index(testdir))
    defs = setup_definers(index)
    have = Set{String}(files)
    added = String[]
    todo = collect(String, files)
    while !isempty(todo)
        f = pop!(todo)
        for s in get(index, f, NO_SETUPS)[2], d in get(defs, s, String[])
            d in have && continue
            push!(have, d)
            push!(added, d)
            push!(todo, d)
        end
    end
    paths = [joinpath(testdir, f) for f in files]
    skip = Set{String}()
    isempty(added) && return paths, skip
    run_names = Set{String}(n for f in files for n in get(index, f, NO_SETUPS)[3])
    for d in sort!(added)
        for n in index[d][3]
            n in run_names && throw(
                ArgumentError(
                    "$d defines a @testsetup that this run needs, and its item \"$n\" \
                    has the name of an item of the run: move the setup to a \
                    *_testsetup.jl file in $testdir"
                )
            )
            push!(skip, n)
        end
        push!(paths, joinpath(testdir, d))
    end
    @info "Loading the setups of $(length(added)) more files (their items do not run)" added
    return paths, skip
end

function run_items(t::GroupTable, batch, sel::Selection; paths, skip = Set{String}())
    isempty(paths) && return nothing
    names = [g["name"] for g in batch]
    device = any(g -> get(g, "device", false) == true, batch)
    gpu = requested_device()
    device && isempty(gpu) && (gpu = platform_device())
    for g in batch
        need = get(g, "min_threads", 1)
        Threads.nthreads() >= need || error(
            "GROUP=$(g["name"]) needs at least $need Julia threads (got \
            $(Threads.nthreads())); run with `julia -t $need`"
        )
    end
    fixed = [g["workers"] for g in batch if haskey(g, "workers")]
    workers = if device
        0                            # a device group: one process on the device
    elseif !isempty(fixed)
        first(fixed)                 # the group needs this process (its threads)
    else
        something(sel.workers, get(t.settings, "workers", 0))
    end
    function keep(ti)
        ti.name in skip && return false
        return selected(batch, ti.tags; qa = sel.qa, tags = sel.tags, gpu)
    end
    on_device(ti) = !isempty(gpu) && device_item(ti.tags)
    isempty(names) ||
        @info "Running $(join(names, ", ")) in $(t.testdir)" device = gpu workers
    return withenv(items_env(gpu, sel)...) do
        run_passes(t, keep, on_device, workers, paths, sel)
    end
end

# The environment of the items of one run: the device (`nothing` unsets POTTS_GPU), and
# POTTS_TEST_FILTERED, which tells the device IR scan (test/shared/device_ir_scan.jl) that
# the items may compile none of the suite's kernels
function items_env(gpu, sel::Selection)
    return (
        "POTTS_GPU" => (isempty(gpu) ? nothing : gpu),
        "POTTS_TEST_FILTERED" => string(!isempty(selection_filters(sel))),
    )
end

# an item that uses the device when one is selected
device_item(tags) = any(in(tags), (:gpu, :gpu_only, :device, :device_scan))

"""
    selected(batch, item_tags; qa = true, tags = Symbol[], gpu = "") -> Bool

Whether an item with the tags `item_tags` runs in a run of the item groups `batch` (the
group tables; empty for a `file` run), with the selection `qa` and `tags` and the device
`gpu` (`""` for none). A `:qa` item runs when `qa` is true, or in a qa group: `GROUP=All`
drops the qa groups when `qa` is false (see [`all_groups`](@ref)), so a qa group in a run
was named explicitly.
"""
function selected(batch, item_tags; qa::Bool = true, tags = Symbol[], gpu = "")
    # items for the device run only when a device is selected; `:rocm` ones on ROCm only
    (:gpu in item_tags || :gpu_only in item_tags) && isempty(gpu) && return false
    :rocm in item_tags && gpu != "rocm" && return false
    qa_ok(g) = qa || !(:qa in item_tags) || (g !== nothing && is_qa_group(g))
    if isempty(batch)
        qa_ok(nothing) || return false
    else
        any(g -> item_in_group(g, item_tags) && qa_ok(g), batch) || return false
    end
    return isempty(tags) || any(in(item_tags), tags)
end

# With a device selected, the items that use it (`device_item`) run in this process, after
# the host items. Items that time code in-process (`:timing`) or start Julia subprocesses
# (`:subprocess`) run after the others of their kind (host or device), one at a time, on
# uncontended cores. The scan of the device code (`:device_scan`) reads the kernel cache of
# the process that compiled the device items, so it runs last, in this process too.
serial(ti) = has_tag(ti, :timing) || has_tag(ti, :subprocess)
scan(ti) = has_tag(ti, :device_scan)

function run_passes(t::GroupTable, keep, on_device, workers, paths, sel::Selection)
    host(ti) = keep(ti) && !on_device(ti) && !scan(ti)
    device(ti) = keep(ti) && on_device(ti) && !scan(ti)
    passes = (
        (ti -> host(ti) && !serial(ti), workers),
        (ti -> host(ti) && serial(ti), min(workers, 1)),
        (ti -> device(ti) && !serial(ti), 0),
        (ti -> device(ti) && serial(ti), 0),
        (ti -> keep(ti) && scan(ti), 0),
    )
    errs = Tuple{Any, Any}[]                     # (exception, backtrace), in pass order
    empty_passes = 0
    for (pred, n) in passes
        try
            retestitems(t, pred, ordered_paths(paths), n, sel)
        catch e
            e isa ReTestItems.NoTestException && (empty_passes += 1; continue)
            push!(errs, (e, catch_backtrace()))
        end
    end
    # a selection that matches nothing is a result (0 items), not a failure
    if empty_passes == length(passes)
        @info "0 test items match the selection in $(t.testdir)"
    end
    # report every pass that failed, and fail the run with the first one (its stack is the
    # cause; a later pass's error is usually the same failure seen again)
    for (e, bt) in errs[2:end]
        @error "a later pass failed too" exception = (e, bt)
    end
    isempty(errs) && return nothing
    e, bt = first(errs)
    @error "the run failed" exception = (e, bt)
    throw(e)
end

# `ReTestItems.runtests` in the active test environment. ReTestItems refuses to activate the
# test environment of an unnamed project; ours is the workspace's test project, already
# active, and ReTestItems treats a run as `Pkg.test`'s (in the current environment) when the
# task-local `SOURCE_PATH` is that project's `runtests.jl`. `Pkg.Operations.testfile` is an
# internal Pkg API: check it on dependency updates.
function retestitems(t::GroupTable, pred, paths, nworkers, sel::Selection)
    s = t.settings
    kw = (;
        nworkers, name = sel.name, retries = 0,
        testitem_timeout = get(s, "testitem_timeout", 3600),
        nworker_threads = string(get(s, "worker_threads", Threads.nthreads())),
        test_end_expr = end_expr(),
    )
    if haskey(s, "memory_threshold")
        kw = (; kw..., memory_threshold = s["memory_threshold"])
    end
    haskey(s, "logs") && (kw = (; kw..., logs = Symbol(s["logs"])))
    ensure_testitem_macros()
    proj = ReTestItems.identify_project(t.testdir)
    return task_local_storage(:SOURCE_PATH, Pkg.Operations.testfile(dirname(proj))) do
        ReTestItems.runtests(pred, paths...; kw...)
    end
end

# ---------------------------------------------------------------------------------------
# Tooling: file order, per-testset pass log, end expression

function shuffle!(v::AbstractVector, seed::Integer)
    state = UInt64(seed) == 0 ? UInt64(0x9e3779b97f4a7c15) : UInt64(seed)
    for i in length(v):-1:2
        state ⊻= state >> 12
        state ⊻= state << 25
        state ⊻= state >> 27
        r = (state * UInt64(0x2545f4914f6cdd1d)) % UInt64(i)
        j = Int(r) + 1
        v[i], v[j] = v[j], v[i]
    end
    return v
end

"""The paths in the order that `POTTS_TEST_ORDER` asks for (`default`: as given)."""
function ordered_paths(
        paths, spec::AbstractString = get(ENV, "POTTS_TEST_ORDER", "default")
    )
    s = lowercase(strip(String(spec)))
    (isempty(s) || s == "default") && return paths
    files = String[]
    for p in paths
        isdir(p) ? append!(files, joinpath.(p, test_files(p))) : push!(files, String(p))
    end
    if s == "reverse"
        reverse!(files)
    elseif s == "random" || startswith(s, "random:")
        seed = if s == "random"
            Int(time_ns() & 0x7fffffff)
        else
            parse(Int, s[(length("random:") + 1):end])
        end
        @info "test file order" order = "random" seed
        shuffle!(files, seed)
    else
        throw(
            ArgumentError(
                "Unknown POTTS_TEST_ORDER=$(repr(spec)); expected default, reverse, or \
                random[:seed]"
            )
        )
    end
    return files
end

"""The expression that runs after every item: the pass log and the end-expression file."""
function end_expr()
    ex = Expr(:block)
    append!(ex.args, passlog_expr().args)
    file = envstr("POTTS_TEST_END_EXPR_FILE")
    isempty(file) || push!(ex.args, Meta.parse("begin\n" * read(file, String) * "\nend"))
    return ex
end

# POTTS_TEST_PASSLOG=<file>: after each item, one line per top-level testset of the item
# (item, testset, pass, fail, error, broken). Each process writes `<file>.<pid>`; nothing
# merges them, so a reader concatenates `<file>.*`.
#
# The expression is evaluated in the item's module in a *worker process*, and ReTestItems
# serializes it there: it must be code with only literals in it. Interpolating a function
# of this module makes the payload a reference to a module the worker does not have, and
# the worker dies while deserializing its first item (the coordinator then fails with
# ECONNRESET on the next write).
function passlog_expr()
    path = envstr("POTTS_TEST_PASSLOG")
    isempty(path) && return Expr(:block)
    return quote
        let ts = Test.get_testset()
            # the counts of a testset's subtree: its passes are cumulative, its failures
            # are direct
            function counts(results, n_passed)
                p, f, e, b = n_passed, 0, 0, 0
                for r in results
                    if r isa Test.AbstractTestSet
                        q = counts(r.results, r.n_passed)
                        p += q[1]
                        f += q[2]
                        e += q[3]
                        b += q[4]
                    elseif r isa Test.Fail
                        f += 1
                    elseif r isa Test.Error
                        e += 1
                    elseif r isa Test.Broken
                        b += 1
                    end
                end
                return (p, f, e, b)
            end
            # one file per process (the coordinator and each worker), merged after the
            # run: two processes appending to one file split a row when a write lands in
            # two pieces
            emit(parts...) = open(string($path, ".", getpid()), "a") do io
                write(io, join(parts, '\t'), '\n')
            end
            for r in ts.results
                r isa Test.AbstractTestSet || continue
                emit(ts.description, r.description, counts(r.results, r.n_passed)...)
            end
            # results outside any testset of the item (a bare @test, an error): one row
            d = (
                0, count(r -> r isa Test.Fail, ts.results),
                count(r -> r isa Test.Error, ts.results),
                count(r -> r isa Test.Broken, ts.results),
            )
            d[2] + d[3] + d[4] > 0 && emit(ts.description, "(item level)", d...)
        end
    end
end

end # module PottsTestRunner
