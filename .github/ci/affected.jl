# The CPU test jobs of the GitHub-hosted workflows (docs/design/research/
# ci-shard-and-rocm-slim-plan.md §2.2, §2.8): the one table of jobs, and the jobs that a
# change affects.
#
#   julia --startup-file=no .github/ci/affected.jl [--all | --any] [--cov] [--base=REV]
#     [PATH...]
#
# Prints `matrix=<JSON>` and `count=<n>` lines for $GITHUB_OUTPUT, and on stderr the
# selected jobs and the reason for each. The changed paths are PATH..., else
# `git diff --name-only --no-renames REV HEAD` (REV defaults to HEAD^1: on a pull request
# the checkout is the merge commit, and its first parent is the base). `--all` selects every
# job (a dispatch of ci-cpu.yml), `--any` every job when the change selects at least one,
# else none (a push to `main`), and `--cov` adds `cov: true` to the jobs that collect
# coverage (post-merge only, plan §2.6).
#
# A job belongs to a package (`pkg`). The rules, first match per path, the union over paths:
#
# 1. The runner, its shared files, a `test_groups.toml`, a `Project.toml`, `.github/ci/**`,
#    `.github/actions/**` and the CPU workflows: every job.
# 2. `lib/<P>/src/**`, `lib/<P>/ext/**`: every job whose test environment loads `<P>`,
#    directly or through the workspace packages (from the `Project.toml` files).
# 3. `src/**`, `ext/**`: the same for PottsDynamics.
# 4. `lib/<P>/test/**`: the jobs of `<P>`; `test/makie/**`: Makie; the rest of `test/**`:
#    PottsDynamics and Multithreaded.
#    A file of a package that the change removes: every job.
# 5. `benchmark/**`, `docs/design/**`, `docs/agent-memory/**`, `.paseo/**`, and `*.md`
#    outside `docs/`: only the readers below. (The QA items read `docs/src` and
#    `docs/models`, so those fall to rule 6.)
# 6. Anything else: every job.
#
# Rules 4 and 5 add the readers of the path: the jobs of every test directory with a `.jl`
# file that names the changed file in a string (`"fixtures.jl"`, `"gpu-host-transfer-audit
# .md"`), and so on through the files that name such a file. The root tests include files
# of lib/PottsModels/test, lib/CorePotts/test and benchmark/, which include further files.
using TOML: TOML

const ROOT = normpath(joinpath(@__DIR__, "..", ".."))

# One CPU job. `group` runs `GROUP=<group> test/runtests.jl`; `cb` runs the package's own
# runner under --check-bounds=yes instead. `cov` marks the jobs that collect coverage with
# --cov (ci.yml's set: not PottsModels, not the check-bounds jobs).
job(name, id, pkg, envdir; kw...) = (; name, id, pkg, envdir, kw...)

const JOBS = [
    [
        job(
            "PottsDynamics $k/5", "pottsdynamics-$k-of-5", "PottsDynamics", "test";
            group = "PottsDynamics", shard = "$k/5", workers = "2", cov = true
        ) for k in 1:5
    ]...,
    [
        job(
            "LatticePDE $k/3", "latticepde-$k-of-3", "LatticePDE", "lib/LatticePDE/test";
            group = "LatticePDE", shard = "$k/3", workers = "2", cov = true
        ) for k in 1:3
    ]...,
    # QA runs in pr-fast.yml (CorePotts_qa) and in the check-bounds jobs
    [
        job(
            "CorePotts $k/2", "corepotts-$k-of-2", "CorePotts", "lib/CorePotts/test";
            group = "CorePotts", shard = "$k/2", workers = "3", qa = "false", cov = true
        ) for k in 1:2
    ]...,
    [
        job(
            "PottsModels $k/4", "pottsmodels-$k-of-4", "PottsModels",
            "lib/PottsModels/test"; group = "PottsModels", shard = "$k/4", threads = "4"
        ) for k in 1:4
    ]...,
    # the `:one_thread` items again on one thread, where CheckerboardCPM's exact and
    # cross-run checks run (D-403)
    job(
        "PottsModels 1 thread", "pottsmodels-one-thread", "PottsModels",
        "lib/PottsModels/test"; group = "PottsModels_one_thread", threads = "1"
    ),
    job(
        "LatticeFields", "latticefields", "LatticeFields", "lib/LatticeFields/test";
        group = "LatticeFields", workers = "3", cov = true
    ),
    # the plots of the Makie extensions (test/makie/), in the root's test environment
    job(
        "Makie", "makie", "Makie", "test"; group = "Makie", workers = "2", cov = true
    ),
    job(
        "Multithreaded", "multithreaded", "Multithreaded", "test";
        group = "Multithreaded", threads = "4", cov = true
    ),
    job(
        "LatticeFields check-bounds", "latticefields-cb", "LatticeFields",
        "lib/LatticeFields/test"; cb = "LatticeFields", workers = "3"
    ),
    [
        job(
            "CorePotts check-bounds $k/2", "corepotts-cb-$k-of-2", "CorePotts",
            "lib/CorePotts/test"; cb = "CorePotts", shard = "$k/2", workers = "3"
        ) for k in 1:2
    ]...,
]

"""
Each test directory, with the `pkg` of the jobs that run its items. The first directory
that holds a file owns it, so `test/makie` is before `test`.
"""
const TESTDIRS = [
    "test/makie" => ["Makie"],
    "test" => ["PottsDynamics", "Multithreaded"],
    "lib/LatticeFields/test" => ["LatticeFields"], "lib/LatticePDE/test" => ["LatticePDE"],
    "lib/CorePotts/test" => ["CorePotts"], "lib/PottsModels/test" => ["PottsModels"],
]

const CPU_WORKFLOWS = (".github/workflows/pr-tests.yml", ".github/workflows/ci-cpu.yml")

"""The workspace packages: name => directory, relative to `root`."""
function packages(root)
    out = Dict("PottsDynamics" => "")
    for d in readdir(joinpath(root, "lib"))
        f = joinpath(root, "lib", d, "Project.toml")
        isfile(f) && (out[TOML.parsefile(f)["name"]] = "lib/$d")
    end
    return out
end

"""The workspace packages that the environment `envdir` loads, directly or indirectly."""
function loads(root, envdir, pkgs = packages(root))
    seen = Set{String}()
    todo = [envdir]
    while !isempty(todo)
        project = TOML.parsefile(joinpath(root, pop!(todo), "Project.toml"))
        for d in keys(get(project, "deps", Dict{String, Any}()))
            (haskey(pkgs, d) && !(d in seen)) || continue
            push!(seen, d)
            push!(todo, pkgs[d])
        end
    end
    return seen
end

"""The `pkg` of every job whose test environment loads the package `p`."""
function dependents(root, p)
    pkgs = packages(root)
    return Set(j.pkg for j in JOBS if p in loads(root, j.envdir, pkgs))
end

const ALL = Set(j.pkg for j in JOBS)

"""The `.jl` files of the test directories and of `benchmark/`: relative path => text."""
function sources(root)
    out = Dict{String, String}()
    for dir in [first.(TESTDIRS); "benchmark"]
        isdir(joinpath(root, dir)) || continue
        for (r, _, files) in walkdir(joinpath(root, dir)), f in files
            endswith(f, ".jl") || continue
            out[relpath(joinpath(r, f), root)] = read(joinpath(r, f), String)
        end
    end
    return out
end

"""The `pkg` of the jobs that run the items of the test directory that holds `file`."""
function owners(file)
    i = findfirst(d -> startswith(file, first(d) * "/"), TESTDIRS)
    return i === nothing ? Set{String}() : Set(last(TESTDIRS[i]))
end

"""
    readers(root, path, files = sources(root)) -> Set{String}

The `pkg` of the jobs whose test directory has a `.jl` file that names the file of `path`
in a string, such as
`joinpath(@__DIR__, "..", "lib", "PottsModels", "test", "fixtures.jl")`, or names such a
file, to any depth (`test/lifecycle_clusters_threads_tests.jl` includes
`lib/CorePotts/test/shared/lifecycle_clusters.jl`, which includes `"gg_model.jl"`). A name
is matched by its basename, so a file of the same name elsewhere selects too: more jobs,
never fewer.
"""
function readers(root, path, files = sources(root))
    out = Set{String}()
    seen = Set([path])
    todo = [path]
    while !isempty(todo)
        needle = string('"', basename(pop!(todo)), '"')
        for (f, text) in files
            (f in seen || !occursin(needle, text)) && continue
            push!(seen, f)
            push!(todo, f)
            union!(out, owners(f))
        end
    end
    return out
end

"""
    affected(root, path, files = sources(root)) -> (Set{String}, String)

The `pkg` of the jobs that the changed `path` selects, and the rule that selected them.
"""
function affected(root, path, files = sources(root))
    m(re) = match(re, path)
    if startswith(path, "test/runner/") || startswith(path, "test/shared/") ||
            basename(path) in ("test_groups.toml", "Project.toml") ||
            startswith(path, ".github/ci/") || startswith(path, ".github/actions/") ||
            path in CPU_WORKFLOWS
        return copy(ALL), "the runner, an environment or the CI jobs"
    elseif (r = m(r"^lib/([^/]+)/(src|ext|test)/")) !== nothing &&
            !isfile(joinpath(root, "lib", r[1], "Project.toml"))
        return copy(ALL), "a file of a removed package"
    elseif (r = m(r"^lib/([^/]+)/(src|ext)/")) !== nothing
        p = TOML.parsefile(joinpath(root, "lib", r[1], "Project.toml"))["name"]
        return dependents(root, p), "the source of $p"
    elseif startswith(path, "src/") || startswith(path, "ext/")
        return dependents(root, "PottsDynamics"), "the source of PottsDynamics"
    elseif (r = m(r"^lib/([^/]+)/test/")) !== nothing
        p = TOML.parsefile(joinpath(root, "lib", r[1], "Project.toml"))["name"]
        return push!(readers(root, path, files), p), "a test file of $p"
    elseif startswith(path, "test/")
        return union(owners(path), readers(root, path, files)), "a test file of PottsDynamics"
    elseif startswith(path, "benchmark/") || startswith(path, "docs/design/") ||
            startswith(path, "docs/agent-memory/") || startswith(path, ".paseo/") ||
            (endswith(path, ".md") && !startswith(path, "docs/"))
        return readers(root, path, files), "the tests that read it"
    end
    return copy(ALL), "no rule: every job"
end

"""The jobs (in table order) of the `pkg`s, with `cov` only when `cov` is true."""
function jobs(pkgs; cov = false)
    out = [j for j in JOBS if j.pkg in pkgs]
    return [
        cov && get(j, :cov, false) ? j : Base.structdiff(j, NamedTuple{(:cov,)})
            for j in out
    ]
end

json(s::AbstractString) = string('"', escape_string(s), '"')
json(b::Bool) = string(b)
function json(nt::NamedTuple)
    fields = (string(json(String(k)), ':', json(v)) for (k, v) in pairs(nt))
    return string('{', join(fields, ','), '}')
end
json(v::AbstractVector) = string('[', join(map(json, v), ','), ']')

"""The changed paths: `git diff --name-only --no-renames base HEAD` in `root`."""
changed(root, base) =
    readlines(`git -C $root diff --name-only --no-renames $base HEAD`)

"""
    selection(root, paths; any = false, io = stderr) -> Set{String}

The `pkg` of the jobs that the changed `paths` select, with the reason for each path on
`io`. With `any`, every job when at least one is selected.
"""
function selection(root, paths; any = false, io = stderr)
    files = sources(root)
    pkgs = Set{String}()
    for p in paths
        sel, why = affected(root, p, files)
        what = isempty(sel) ? "nothing" : join(sort!(collect(sel)), ", ")
        println(io, p, ": ", why, " => ", what)
        union!(pkgs, sel)
    end
    if any && !isempty(pkgs)
        union!(pkgs, ALL)
        println(io, "--any: the change selects a job, so every job")
    end
    return pkgs
end

function main(args)
    all, any, cov, base, paths = false, false, false, "HEAD^1", String[]
    for a in args
        if a == "--all"
            all = true
        elseif a == "--any"
            any = true
        elseif a == "--cov"
            cov = true
        elseif startswith(a, "--base=")
            base = a[8:end]
        elseif startswith(a, "--")
            throw(ArgumentError("unknown option $a"))
        else
            push!(paths, a)
        end
    end
    if all
        pkgs = copy(ALL)
        println(stderr, "--all: every job")
    else
        pkgs = selection(ROOT, isempty(paths) ? changed(ROOT, base) : paths; any)
    end
    js = jobs(pkgs; cov)
    println(stderr, length(js), " jobs: ", join((j.name for j in js), ", "))
    println("matrix=", json((; include = js)))
    println("count=", length(js))
    return nothing
end

abspath(PROGRAM_FILE) == @__FILE__() && main(ARGS)
