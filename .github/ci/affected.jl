# The CPU test jobs of the GitHub-hosted workflows (docs/design/research/
# ci-shard-and-rocm-slim-plan.md §2.2, §2.8): the one table of jobs, and the jobs that a
# change affects.
#
#   julia --startup-file=no .github/ci/affected.jl [--all] [--cov] [--base=REV] [PATH...]
#
# Prints `matrix=<JSON>` and `count=<n>` lines for $GITHUB_OUTPUT, and on stderr the
# selected jobs and the reason for each. The changed paths are PATH..., else
# `git diff --name-only --no-renames REV HEAD` (REV defaults to HEAD^1: on a pull request
# the checkout is the merge commit, and its first parent is the base). `--all` selects every
# job (ci-cpu.yml on `main`), and `--cov` adds `cov: true` to the jobs that collect
# coverage (post-merge only, plan §2.6).
#
# A job belongs to a package (`pkg`). The rules, first match per path, the union over paths:
#
# 1. `docs/design/**`, `docs/agent-memory/**`, `.paseo/**`, and `*.md` outside `docs/`:
#    nothing. (The QA items read `docs/src` and `docs/models`, so those run every job.)
# 2. The runner, its shared files, a `test_groups.toml`, a `Project.toml`, `.github/ci/**`,
#    `.github/actions/**` and the CPU workflows: every job.
# 3. `lib/<P>/src/**`, `lib/<P>/ext/**`: every job whose test environment loads `<P>`,
#    directly or through the workspace packages (from the `Project.toml` files).
# 4. `src/**`, `ext/**`: the same for Potts.
# 5. `lib/<P>/test/**`: the jobs of `<P>`; `test/**`: Potts and Multithreaded.
# 6. `benchmark/**`: nothing.
# 7. Anything else: every job.
#
# Rules 5 and 6 also select the jobs of every test directory with a `.jl` file that names the
# changed file in a string ("fixtures.jl"): the root tests include files of
# lib/PottsModels/test, lib/CorePotts/test and benchmark/.
using TOML: TOML

const ROOT = normpath(joinpath(@__DIR__, "..", ".."))

# One CPU job. `group` runs `GROUP=<group> test/runtests.jl`; `cb` runs the package's own
# runner under --check-bounds=yes instead. `cov` marks the jobs that collect coverage with
# --cov (ci.yml's set: not PottsModels, not the check-bounds jobs).
job(name, id, pkg, envdir; kw...) = (; name, id, pkg, envdir, kw...)

const JOBS = [
    [
        job(
            "Potts $k/5", "potts-$k-of-5", "Potts", "test";
            group = "Potts", shard = "$k/5", workers = "2", cov = true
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
    job(
        "LatticeFields", "latticefields", "LatticeFields", "lib/LatticeFields/test";
        group = "LatticeFields", workers = "3", cov = true
    ),
    job(
        "MakiePotts", "makiepotts", "MakiePotts", "lib/MakiePotts/test";
        group = "MakiePotts", workers = "2", cov = true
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

"""Each test directory, with the `pkg` of the jobs that run its items."""
const TESTDIRS = [
    "test" => ["Potts", "Multithreaded"],
    "lib/LatticeFields/test" => ["LatticeFields"], "lib/LatticePDE/test" => ["LatticePDE"],
    "lib/CorePotts/test" => ["CorePotts"], "lib/MakiePotts/test" => ["MakiePotts"],
    "lib/PottsModels/test" => ["PottsModels"],
]

const CPU_WORKFLOWS = (".github/workflows/pr-tests.yml", ".github/workflows/ci-cpu.yml")

"""The workspace packages: name => directory, relative to `root`."""
function packages(root)
    out = Dict("Potts" => "")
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

"""Whether a `.jl` file under `dir` contains `needle`."""
function mentions(dir, needle)
    for (r, _, files) in walkdir(dir), f in files
        endswith(f, ".jl") && occursin(needle, read(joinpath(r, f), String)) && return true
    end
    return false
end

"""
    readers(root, path) -> Set{String}

The `pkg` of the jobs whose test directory has a `.jl` file, outside the directory of
`path`, that names the file of `path` in a string, such as
`joinpath(@__DIR__, "..", "lib", "PottsModels", "test", "fixtures.jl")`.
"""
function readers(root, path)
    needle = string('"', basename(path), '"')
    out = Set{String}()
    for (dir, pkgs) in TESTDIRS
        startswith(path, dir * "/") && continue
        mentions(joinpath(root, dir), needle) && union!(out, pkgs)
    end
    return out
end

"""
    affected(root, path) -> (Set{String}, String)

The `pkg` of the jobs that the changed `path` selects, and the rule that selected them.
"""
function affected(root, path)
    m(re) = match(re, path)
    if startswith(path, "docs/design/") || startswith(path, "docs/agent-memory/") ||
            startswith(path, ".paseo/") || (endswith(path, ".md") && !startswith(path, "docs/"))
        return Set{String}(), "no tests read it"
    elseif startswith(path, "test/runner/") || startswith(path, "test/shared/") ||
            basename(path) in ("test_groups.toml", "Project.toml") ||
            startswith(path, ".github/ci/") || startswith(path, ".github/actions/") ||
            path in CPU_WORKFLOWS
        return copy(ALL), "the runner, an environment or the CI jobs"
    elseif (r = m(r"^lib/([^/]+)/(src|ext)/")) !== nothing
        p = TOML.parsefile(joinpath(root, "lib", r[1], "Project.toml"))["name"]
        return dependents(root, p), "the source of $p"
    elseif startswith(path, "src/") || startswith(path, "ext/")
        return dependents(root, "Potts"), "the source of Potts"
    elseif (r = m(r"^lib/([^/]+)/test/")) !== nothing
        p = TOML.parsefile(joinpath(root, "lib", r[1], "Project.toml"))["name"]
        return push!(readers(root, path), p), "a test file of $p"
    elseif startswith(path, "test/")
        return union(Set(["Potts", "Multithreaded"]), readers(root, path)),
            "a test file of Potts"
    elseif startswith(path, "benchmark/")
        return readers(root, path), "a benchmark file"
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
json(nt::NamedTuple) =
    string('{', join((string(json(String(k)), ':', json(v)) for (k, v) in pairs(nt)), ','), '}')
json(v::AbstractVector) = string('[', join(map(json, v), ','), ']')

"""The changed paths: `git diff --name-only --no-renames base HEAD` in `root`."""
changed(root, base) =
    readlines(`git -C $root diff --name-only --no-renames $base HEAD`)

function main(args)
    all, cov, base, paths = false, false, "HEAD^1", String[]
    for a in args
        if a == "--all"
            all = true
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
    pkgs = Set{String}()
    if all
        union!(pkgs, ALL)
        println(stderr, "--all: every job")
    else
        isempty(paths) && (paths = changed(ROOT, base))
        for p in paths
            sel, why = affected(ROOT, p)
            what = isempty(sel) ? "nothing" : join(sort!(collect(sel)), ", ")
            println(stderr, p, ": ", why, " => ", what)
            union!(pkgs, sel)
        end
    end
    js = jobs(pkgs; cov)
    println(stderr, length(js), " jobs: ", join((j.name for j in js), ", "))
    println("matrix=", json((; include = js)))
    println("count=", length(js))
    return nothing
end

abspath(PROGRAM_FILE) == @__FILE__() && main(ARGS)
