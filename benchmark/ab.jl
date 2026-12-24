# Paired A/B timing of gate cases, run for every change that can affect speed (D-157).
# Absolute baselines are informational; a slowdown is decided here, against two same-commit
# controls.
#
#     julia benchmark/ab.jl <base> <candidate> <cases> <backend> [rounds] [options]
#     julia benchmark/ab.jl --inprocess <checkout> <variants.jl> <backend> [rounds] \
#         [options]
#
# <base>, <candidate>: checkouts (each with its workspace Manifest.toml). <cases>: gate case
# names (`benchmark/gate.jl`), comma-separated, or `all`. <backend>: `cpu` (sequential and
# checkerboard, Float64), `rocm` or `metal` (checkerboard on the device, Float32).
#
# By default (each can be turned off):
#  - Two same-commit controls. Besides the base and the candidate, every round times
#    `<base>-abctl` and `<candidate>-abctl`: detached worktrees of the base's and the
#    candidate's commits (created or moved there; both checkouts must be clean). Two
#    checkouts of one commit read up to 16 % apart unseeded on Metal, so the
#    controls show what the A/B can resolve.
#  - Type cache seeding. Every timed process fills the global Tuple type cache to the same
#    number of entries before it builds anything (`machine.jl`, D-145; except ROCm
#    `--prepare`, which builds problems before AMDGPU loads and seeds after `GO` so the
#    parallel build can run without opening KFD).
#  - Interleaving. Each round runs every side once, each in a fresh process, and the order
#    rotates from round to round, so each side runs first equally often (default 16 rounds
#    on cpu, 8 on rocm/metal, for the 4 sides). By default, all sides in a round start
#    concurrently on distinct non-benchmark cores (`machine.jl` `compile_cpus`), load, seed
#    the type cache, build and compile every case (on ROCm, problems are built before READY,
#    while AMDGPU loading, Tuple cache seeding, and GPU kernel compile stay after `GO` so no
#    sibling holds a KFD handle during timing), print `READY <pid>`, and block on stdin.
#    Prepare runs outside the lock (only one A/B runs in the `ab` lane; peak memory 4 × 8G).
#    Once all are READY, the parent lets parallel-compile heat settle (2 s), acquires
#    `tools/exclusive.sh` and, in the round's rotated order, waits idle, moves each child
#    (all its threads, `taskset -a -cp`) to the benchmark core, sends `GO <cpu>
#    <sibling_pids>`, collects results until `DONE`, moves the finished child off the
#    benchmark core before closing stdin so heap teardown runs elsewhere, and waits for it
#    to exit inside the lock before starting the next side (an uncatchable parent SIGKILL
#    can still release the lock via stdin EOF). Pass `--serial` to run one child at a time
#    under the lock from process start (waiting inside the lock before loading).
#  - Identical environments. Every side runs `--project=<side>/benchmark` with its own test
#    project stacked on JULIA_LOAD_PATH (where the device packages come from), so no side
#    differs from another in what its environment provides.
#  - Waiting. Before spawning a round and inside the lock before each `GO` (or in
#    `--serial`, inside each child before loading), the harness waits while a CI job runs on
#    the machine (for rocm also while another process holds the GPU, excluding live sibling
#    A/B children), until one overall deadline (`--max-wait`, 4 h from the start). Just
#    before and after timing, each child reports what disturbed it (a CI job, another GPU
#    client excluding live sibling A/B children, a busy SMT sibling or another busy reserved
#    CPU); disturbed runs are counted in the verdict.
#  - Memory cap. On the NucBox every child runs under `systemd-run --user --scope -p
#    MemoryMax=8G` (`POTTS_BENCH_MEMMAX` to change, 0 for none): the machine is shared.
#  - Pinning. On a machine that pins (the NucBox, `machine.jl`), every timed process runs on
#    one reserved logical CPU (default 12) with its SMT sibling idle; precompilation runs on
#    the other CPUs (0-11,16-27). On rocm and metal the SMT sibling is in the mask too: the
#    device runtime waits on a helper thread, which on one logical CPU costs a scheduler
#    time slice per wait (`machine.jl` `timed_cpus`).
#
# When only the workload or the parameters change, run both in one process instead
# (`--inprocess`): <variants.jl> defines `AB_VARIANTS`, a vector of `label => T -> problem`
# (base first, candidate second), evaluated after `gate.jl` in the checkout's environment
# (example: `ab_variants_akeeb_mu.jl`). The controls are second copies of the base and of
# the candidate in the same process.
#
# The timed harness (`ab_one.jl`, `gate.jl`) is this checkout's for every side (its path and
# commit are printed), run in each side's environment, so an older base is timed with the
# same code. A side's own `ab_one.jl` is not used.
#
# Statistics, per case. Ratios: candidate/base, base-ctl/base and cand-ctl/candidate.
#  - `paired` (default for cpu and rocm): the median over rounds of the per-round ratio.
#    Sides run back to back within a round, so a slow drift of the machine cancels.
#  - `fastest` (default for metal): the ratio of the sides' fastest run medians, i.e. the
#    same power state on a GPU that switches between them (Metal, D-145).
#  - Interval: a 95 % bootstrap interval (rounds resampled with replacement, a fixed seed)
#    of the median paired ratio, for the candidate and for both controls.
# Verdict. `dev` is the largest control deviation |ratio - 1| over every case and both
# controls (0 without controls), and the pass margin is 1 + tolerance - dev, so a control
# that reads apart narrows what passes and never loosens it:
#   exit 0  pass: every candidate/base <= margin
#   exit 1  regression: some candidate/base > 1 + tolerance
#   exit 2  unreadable: some candidate/base between margin and 1 + tolerance (re-run, or
#           judge with the controls' range stated)
#   exit 3  some timed run was disturbed (listed; takes precedence: time again with the
#           machine idle)
#   exit 4  harness error (bad arguments, a dirty or misplaced checkout, a candidate that
#           skips a case, a child that crashed)
# A control whose interval excludes 1 is flagged per case (a per-checkout offset); it
# enters the verdict through `dev`.
#
# Options:
#   --alg=<sequential|checkerboard|boundary,…>  CPU algorithms (default
#                                               sequential,checkerboard)
#   --rounds=<n>        rounds (default 16 for cpu, 8 for rocm/metal; also the optional
#                       positional [rounds])
#   --stat=<paired|fastest>  the verdict statistic (default paired; fastest for metal)
#   --tolerance=<x>     regression tolerance (default 0.05)
#   --no-control        no controls (and an in-process run builds none)
#   --seed=<n>          Tuple type cache entries to seed to (default 500000); --no-seed
#   --cpu=<n>           the logical CPU to pin to (default 12 on the NucBox); --no-pin
#   --samples=<n>, --seconds=<s>  BenchmarkTools samples and time budget per case (60, 40)
#   --gctrial, --no-gctrial  BenchmarkTools' GC scrub in the children (three full
#                       collections once per trial). Default (D-252): off for cpu, on for
#                       rocm and metal. A GC inside a timed CPU sample counts as disturbed.
#   --wait=<all|gpu|none>  what each timed run waits for (default all: CI jobs and, for
#                       rocm, other GPU clients; gpu: other GPU clients only)
#   --max-wait=<hours>  the overall deadline for waiting (default 4)
#   --serial            run each side serially under the machine lock (disable parallel
#                       compile; also the default for custom `--child` scripts without
#                       `--parallel`)
#   --parallel          force the parallel-compile READY/GO/DONE protocol (e.g. for a custom
#                       `--child` stub that implements it)
#   --ready-timeout=<s> seconds to wait for all sides in a round to print READY (default
#   600;
#                       passing `--no-warm` can make 4 single-core precompiles exceed 600 s)
#   --no-warm           skip the untimed precompile run of each checkout
#   --child=<file>      the timed child script (default: this checkout's `ab_one.jl`); a
#                       relative path resolves in each side's checkout (the tests' stubs)
using Printf
isdefined(Main, :BenchMachine) || include(joinpath(@__DIR__, "machine.jl"))

const LOCK = joinpath(@__DIR__, "..", "tools", "exclusive.sh")
const CHILD = joinpath(@__DIR__, "ab_one.jl")

same_file(a, b) = isfile(a) && isfile(b) && realpath(a) == realpath(b)

# ------------------------------------------------------------------- arguments
function parse_ab(args)
    opts = Dict{String, String}()
    pos = String[]
    for a in args
        if startswith(a, "--")
            k, v = occursin('=', a) ? split(a[3:end], '='; limit = 2) : (a[3:end], "")
            opts[String(k)] = String(v)
        else
            push!(pos, a)
        end
    end
    inprocess = haskey(opts, "inprocess")
    n = inprocess ? 3 : 4
    length(pos) in (n, n + 1) || error(
        if inprocess
            "usage: ab.jl --inprocess <checkout> <variants.jl> <backend> [rounds] [options]"
        else
            "usage: ab.jl <base> <candidate> <cases> <backend> [rounds] [options] " *
                "(the backend is required: cpu, rocm or metal)"
        end
    )
    backend = pos[n]
    algs = get(opts, "alg", "sequential,checkerboard")
    backend in ("cpu", "metal", "rocm") ||
        error("backend must be cpu, metal or rocm; got $(repr(backend))")
    stat = get(opts, "stat", backend == "metal" ? "fastest" : "paired")
    stat in ("paired", "fastest") || error("--stat is paired or fastest")
    for a in split(algs, ',')
        a in ("sequential", "checkerboard", "boundary") ||
            error("--alg takes sequential, checkerboard and/or boundary; got $(repr(a))")
    end
    wait = get(opts, "wait", "all")
    wait in ("all", "gpu", "none") || error("--wait is all, gpu or none")
    haskey(opts, "serial") && haskey(opts, "parallel") &&
        error("--serial and --parallel cannot both be set")
    m = BenchMachine.machine()
    seed = if haskey(opts, "no-seed")
        0
    else
        parse(Int, get(opts, "seed", string(BenchMachine.SEED_ENTRIES)))
    end
    pin = !haskey(opts, "no-pin") && BenchMachine.pins(m)
    cpu = if pin
        haskey(opts, "cpu") ? parse(Int, opts["cpu"]) : BenchMachine.bench_cpu(m)
    else
        -1
    end
    child = get(opts, "child", CHILD)
    parallel = !haskey(opts, "serial") && !inprocess &&
        (
        haskey(opts, "parallel") || !haskey(opts, "child") ||
            (isabspath(child) && same_file(child, CHILD))
    )
    ready_timeout = parse(Float64, get(opts, "ready-timeout", "600"))
    ready_timeout > 0 || error("--ready-timeout must be positive")
    default_rounds = backend == "cpu" ? "16" : "8"
    return (;
        inprocess, pos, backend, variants = backend == "cpu" ? algs : backend,
        rounds = parse(
            Int, get(
                opts, "rounds", if length(pos) > n
                    pos[n + 1]
                else
                    default_rounds
                end
            )
        ),
        machine = m, seed, pin, cpu, stat, wait, parallel, ready_timeout,
        tolerance = parse(Float64, get(opts, "tolerance", "0.05")),
        control = !haskey(opts, "no-control"),
        maxwait = 3600 * parse(Float64, get(opts, "max-wait", "4")),
        samples = get(opts, "samples", "60"), seconds = get(opts, "seconds", "40"),
        gctrial = if haskey(opts, "gctrial")
            true
        elseif haskey(opts, "no-gctrial")
            false
        else
            backend != "cpu"
        end,
        warm = !haskey(opts, "no-warm"), child,
    )
end

# ------------------------------------------------------------------- checkouts
git(dir, args...) = readchomp(`git -C $dir $args`)
isclean(dir) = isempty(git(dir, "status", "--porcelain", "--untracked-files=no"))
common_dir(dir) = git(dir, "rev-parse", "--path-format=absolute", "--git-common-dir")

"""
`commit[+dirty]` of a checkout, or `?` outside git.
"""
function describe(dir)
    try
        return git(dir, "rev-parse", "--short=10", "HEAD") * (isclean(dir) ? "" : "+dirty")
    catch
        return "?"
    end
end

"""The canonical top level of the git checkout `dir`, or `nothing` (not inside one)."""
function toplevel(dir)
    t = try
        git(dir, "rev-parse", "--show-toplevel")
    catch
        return nothing
    end
    return realpath(t)
end

"""
`dir` must be the top level of its own git checkout, not a directory inside one.
"""
function require_toplevel(dir, what)
    t = toplevel(dir)
    t == realpath(dir) || error(
        "$what $dir is not the top level of a git checkout",
        t === nothing ? "" : " (it lies inside $t)"
    )
    return dir
end

"""
A second checkout of `dir`'s commit, `<dir>-abctl`. A missing one is added as a detached
worktree of `dir`'s repository (the one write into that repository's `.git`, announced
first); an existing one must be a clean worktree of the same repository, and is moved to the
commit. Both must be the top level of a checkout (`git rev-parse --show-toplevel`, so a
directory inside a repository is refused before anything is written), both must be clean,
and the control ends at exactly `dir`'s commit.
"""
function control_checkout(dir)
    dir = rstrip(normpath(abspath(dir)), '/')
    require_toplevel(dir, "the checkout")
    ctl = dir * "-abctl"
    isdir(ctl) && require_toplevel(ctl, "the control checkout")
    sha = git(dir, "rev-parse", "HEAD")
    isclean(dir) || error(
        "the checkout $dir has uncommitted changes: a same-commit control needs a ",
        "clean checkout (commit them, or pass --no-control)"
    )
    gitdir = common_dir(dir)
    if !isdir(ctl)
        println(
            "creating control $ctl: `git worktree add --detach` writes a worktree entry ",
            "into $gitdir"
        )
        run(`git -C $dir worktree add --quiet --detach $ctl $sha`)
    else
        common_dir(ctl) == gitdir ||
            error("$ctl is a checkout of another repository ($(common_dir(ctl)))")
        isclean(ctl) || error("control checkout $ctl has uncommitted changes")
        git(ctl, "rev-parse", "HEAD") == sha ||
            run(`git -C $ctl checkout --quiet --detach $sha`)
    end
    git(ctl, "rev-parse", "HEAD") == sha && isclean(ctl) ||
        error("control checkout $ctl is not a clean checkout of $sha")
    man = joinpath(dir, "Manifest.toml")
    cm = joinpath(ctl, "Manifest.toml")
    isfile(man) && (!isfile(cm) || read(cm) != read(man)) && cp(man, cm; force = true)
    return ctl
end

"""
The environment of a child run in checkout `dir`: the same shape for every side.
"""
function child_env(dir, o)
    sep = Sys.iswindows() ? ';' : ':'
    return merge(
        ENV,
        Dict{String, String}(
            "JULIA_NUM_THREADS" => "1",
            "POTTS_BENCH_PINNED" => o.pin ? "1" : "0",
            "JULIA_LOAD_PATH" => join(["@", joinpath(dir, "test"), "@stdlib"], sep)
        )
    )
end

julia_bin() = joinpath(Sys.BINDIR, Base.julia_exename())

function warm(dir, o)
    dev = if o.backend == "metal"
        "; import Metal"
    elseif o.backend == "rocm"
        "; import AMDGPU"
    else
        ""
    end
    code = "using BenchmarkTools, PottsDynamics, PottsModels, KernelAbstractions$dev"
    proj = joinpath(dir, "benchmark")
    cmd = `$(BenchMachine.mem_cmd(o.machine)) $(BenchMachine.work_cmd(o.machine)) \
        $(julia_bin()) --startup-file=no --project=$proj -e $code`
    println("precompiling $dir ...")
    flush(stdout)
    return run(setenv(cmd, child_env(dir, o); dir))
end

# ------------------------------------------------------------------- runs
function parse_child_line!(res, skips, dist, tcs, l)
    f = split(l)
    isempty(f) && return false
    if f[1] == "ABR"
        push!(res, String(f[2]) => (parse(Float64, f[3]), parse(Float64, f[4])))
    elseif f[1] == "TC"
        push!(tcs, join(f[2:end], "/"))
    elseif f[1] == "ABSKIP"
        push!(skips, String(f[2]))
    elseif f[1] == "DISTURBED"
        push!(dist, join(f[2:end], " "))
    elseif f[1] == "WAIT"
        println("   waited: ", join(f[2:end], " "))
        flush(stdout)
    end
    return true
end

function child_cmd(
        dir, childargs, o, deadline; pin_cpu = o.cpu, prepare = false,
        use_work = false
    )
    pin = if pin_cpu >= 0
        BenchMachine.pin_cmd(o.machine, pin_cpu; device = o.backend != "cpu")
    elseif use_work
        BenchMachine.work_cmd(o.machine)
    else
        ``
    end
    mem = BenchMachine.mem_cmd(o.machine)
    proj = joinpath(dir, "benchmark")
    prep = prepare ? ["--prepare"] : String[]
    return `$mem $pin $(julia_bin()) --startup-file=no --project=$proj $(o.child) \
        $childargs $prep --seed=$(o.seed) --samples=$(o.samples) --seconds=$(o.seconds) \
        --wait=$(o.wait) --deadline=$deadline $(o.gctrial ? "--gctrial" : "--no-gctrial")`
end

"""
Run one timed child under the machine lock. Returns `(results, skips, disturbances, tc)`:
`label => (median, minimum)` pairs, the skipped labels, the reasons the run was disturbed,
and the child's Tuple-cache lines.
"""
function child(dir, childargs, o, deadline)
    cmd = `$LOCK $(child_cmd(dir, childargs, o, deadline; pin_cpu = o.pin ? o.cpu : -1))`
    buf = IOBuffer()
    p = run(
        pipeline(
            ignorestatus(setenv(cmd, child_env(dir, o); dir)); stdout = buf,
            stderr = buf
        )
    )
    out = String(take!(buf))
    success(p) || (print(out); error("timed run in $dir failed (exit $(p.exitcode))"))
    res = Pair{String, Tuple{Float64, Float64}}[]
    skips, dist, tcs = String[], String[], String[]
    for l in split(out, '\n')
        parse_child_line!(res, skips, dist, tcs, l)
    end
    return res, skips, dist, tcs
end

"""
Run `f()` while holding the machine lock (`tools/exclusive.sh`).
"""
function with_machine_lock(f)
    inp = Pipe()
    outp = Pipe()
    errp = Pipe()
    proc = run(
        pipeline(
            `$LOCK sh -c 'echo LOCKED; read _'`;
            stdin = inp, stdout = outp, stderr = errp
        ); wait = false
    )
    close(inp.out)
    close(outp.in)
    close(errp.in)
    err_task = @async try
        s = read(errp, String)
        isempty(s) || print(stderr, s)
    catch
    end
    try
        line = try
            readline(outp)
        catch
            ""
        end
        strip(line) == "LOCKED" ||
            error("failed to acquire machine lock via $LOCK (got $(repr(line)))")
        return f()
    finally
        try
            isopen(inp) && close(inp)
        catch
        end
        try
            wait(proc)
        catch
        end
        try
            wait(err_task)
        catch
        end
    end
end

function spawn_prepare_child(side, dir, cases, o, deadline, comp_cpu)
    inp = Pipe()
    outp = Pipe()
    cmd = child_cmd(
        dir, [cases, o.variants], o, deadline;
        pin_cpu = comp_cpu, prepare = true, use_work = o.pin && comp_cpu < 0
    )
    proc = run(
        pipeline(
            ignorestatus(setenv(cmd, child_env(dir, o); dir));
            stdin = inp, stdout = outp, stderr = outp
        ); wait = false
    )
    close(inp.out)
    close(outp.in)
    pid = try
        process_running(proc) ? getpid(proc) : -1
    catch
        -1
    end
    return (;
        side, dir, inp, outp, proc,
        child_pid = Ref(pid), is_ready = Ref(false), alive = Ref(true),
        ch = Channel{String}(Inf), log = String[],
    )
end

function _start_reader(c, ev)
    return @async begin
        try
            for l in eachline(c.outp)
                push!(c.log, l)
                f = split(l)
                if !c.is_ready[] && !isempty(f) && f[1] == "READY"
                    c.is_ready[] = true
                    if length(f) >= 2
                        pid = tryparse(Int, f[2])
                        pid !== nothing && (c.child_pid[] = pid)
                    end
                    put!(ev, (:ready, c))
                elseif c.is_ready[]
                    put!(c.ch, l)
                elseif !isempty(f) && f[1] == "WAIT"
                    println("   ", c.side, " waited: ", join(f[2:end], " "))
                    flush(stdout)
                end
            end
        finally
            close(c.ch)
            c.is_ready[] || put!(ev, (:died, c))
        end
    end
end

function wait_all_ready!(children, o)
    ev = Channel{Any}(length(children) + 1)
    readers = [_start_reader(c, ev) for c in children]
    timer = Timer(o.ready_timeout) do _
        try
            put!(ev, (:timeout, nothing))
        catch
        end
    end
    try
        ready_n = 0
        while ready_n < length(children)
            kind, item = take!(ev)
            if kind === :ready
                ready_n += 1
            elseif kind === :died
                try
                    isopen(item.inp) && close(item.inp)
                catch
                end
                wait(item.proc)
                isempty(item.log) || println(join(item.log, "\n"))
                error("timed run in $(item.dir) ($(item.side)) exited before READY \
                    (exit $(item.proc.exitcode))")
            elseif kind === :timeout
                pending = [x for x in children if !x.is_ready[]]
                for x in pending
                    isempty(x.log) ||
                        println("--- output from $(x.side) ($(x.dir)) \
                            ---\n", join(x.log, "\n"))
                end
                error(
                    "timed out after $(o.ready_timeout) s waiting for READY from: " *
                        join(["$(x.side) ($(x.dir))" for x in pending], ", ")
                )
            end
        end
    finally
        close(timer)
    end
    return readers
end

function stop_child!(c)
    try
        isopen(c.inp) && close(c.inp)
    catch
    end
    if process_running(c.proc)
        t0 = time()
        while process_running(c.proc) && time() - t0 < 2.0
            sleep(0.05)
        end
        process_running(c.proc) && kill(c.proc)
    end
    try
        wait(c.proc)
    catch
    end
    c.alive[] = false
    return nothing
end

function run_go_child!(c, reader, children, idx, o, deadline; off_cpu = -1)
    live_siblings = [
        x.child_pid[]
            for (j, x) in enumerate(children)
            if j > idx && x.alive[] && x.child_pid[] > 0
    ]
    wait_dist = String[]
    if o.wait != "none"
        ok = BenchMachine.wait_idle(;
            gpu = o.backend == "rocm", ci = o.wait == "all",
            deadline, exclude = live_siblings,
            on_wait = msg -> (println("   waited: ", msg); flush(stdout))
        )
        ok || push!(wait_dist, "waited until the deadline; timed while busy")
    end
    if o.pin && o.cpu >= 0
        BenchMachine.repin!(c.child_pid[], o.cpu; device = o.backend != "cpu") ||
            error("failed to re-pin $(c.side) (PID $(c.child_pid[])) to CPU $(o.cpu)")
    end
    excl = [live_siblings; getpid()]
    go_msg = "GO $(o.cpu) $(join(excl, ','))"
    println(c.inp, go_msg)
    flush(c.inp)
    res = Pair{String, Tuple{Float64, Float64}}[]
    skips, dist, tcs = String[], String[], String[]
    append!(dist, wait_dist)
    got_done = false
    for l in c.ch
        f = split(l)
        !isempty(f) && f[1] == "DONE" && (got_done = true; break)
        parse_child_line!(res, skips, dist, tcs, l)
    end
    # Move the finished child off the benchmark core before it tears down its heap and
    # exits.
    off_cpu >= 0 && c.child_pid[] > 0 && BenchMachine.repin!(c.child_pid[], off_cpu)
    close(c.inp)
    wait(reader)
    wait(c.proc)
    c.alive[] = false
    if o.backend == "rocm" && !BenchMachine.wait_kfd_clear(; exclude = Int[])
        push!(dist, "KFD did not clear after exit")
    end
    if !got_done || !success(c.proc)
        isempty(c.log) || println(join(c.log, "\n"))
        error("timed run in $(c.dir) ($(c.side)) failed (exit $(c.proc.exitcode))")
    end
    return res, skips, dist, tcs
end

"""
side => key => [(median, minimum) per round]
"""
const Results = Dict{String, Dict{String, Vector{Tuple{Float64, Float64}}}}

function record!(R, side, res)
    for (k, v) in res
        d = get!(R, side, Dict{String, Vector{Tuple{Float64, Float64}}}())
        push!(get!(d, k, Tuple{Float64, Float64}[]), v)
    end
    return R
end

# the sides that may skip a case `all` names: the base and its control (an older checkout)
const MAY_SKIP = ("base", "base-ctl")

function record_side!(R, D, skipped, r, side, dir, res, skips, dist, tcs)
    isempty(skips) || side in MAY_SKIP || error(
        "the $side ($dir) skipped $(join(skips, ", ")): only the base and ",
        "its control may lack a case"
    )
    union!(skipped, skips)
    record!(R, side, res)
    isempty(dist) || push!(D, "round $r $side: " * join(dist, "; "))
    println(
        @sprintf("   %-9s Tuple cache (post-seed → end) %s  ", side, join(tcs, " → ")),
        join([@sprintf("%s %.2f", k, v[1]) for (k, v) in res], "  "),
        isempty(dist) ? "" : "  DISTURBED: " * join(dist, "; ")
    )
    flush(stdout)
    return nothing
end

function run_round_parallel!(R, D, skipped, r, order, cases, o, deadline)
    o.wait != "none" &&
        BenchMachine.wait_idle(;
        gpu = o.backend == "rocm", ci = o.wait == "all",
        deadline, on_wait = msg -> (println("   waited: ", msg); flush(stdout))
    )
    comp_cpus = if o.pin
        cc = BenchMachine.compile_cpus(
            o.machine, length(order);
            bench = unique([o.machine.bench; o.cpu])
        )
        isempty(cc) && isempty(o.machine.work) &&
            error("cannot pin compiling children: no non-benchmark cores in machine table")
        cc
    else
        Int[]
    end
    children = [
        spawn_prepare_child(
            side, dir, cases, o, deadline,
            isempty(comp_cpus) ? -1 : comp_cpus[i]
        )
            for (i, (side, dir)) in enumerate(order)
    ]
    try
        readers = wait_all_ready!(children, o)
        # Let parallel-compile heat/boost settle before the first child runs on the
        # benchmark core.
        sleep(2.0)
        with_machine_lock() do
            for (i, (c, reader)) in enumerate(zip(children, readers))
                try
                    off_cpu = isempty(comp_cpus) ? -1 : comp_cpus[i]
                    res, skips, dist, tcs = run_go_child!(
                        c, reader, children, i, o,
                        deadline; off_cpu
                    )
                    record_side!(R, D, skipped, r, c.side, c.dir, res, skips, dist, tcs)
                finally
                    stop_child!(c)
                end
            end
        end
    finally
        for c in children
            stop_child!(c)
        end
    end
    return nothing
end

function rounds_checkouts!(R, D, sides, cases, o, deadline)
    skipped = Set{String}()
    for r in 1:(o.rounds)
        order = circshift(sides, -(r - 1))
        println("round $r: ", join(first.(order), ", "))
        flush(stdout)
        if o.parallel
            run_round_parallel!(R, D, skipped, r, order, cases, o, deadline)
        else
            for (side, dir) in order
                res, skips, dist, tcs = child(dir, [cases, o.variants], o, deadline)
                record_side!(R, D, skipped, r, side, dir, res, skips, dist, tcs)
            end
        end
    end
    isempty(skipped) ||
        println("skipped (not in the base): ", join(sort(collect(skipped)), ", "))
    return R
end

function rounds_inprocess!(R, D, dir, file, o, deadline)
    println("in-process A/B in $dir: ", file)
    args = ["--variants=$(abspath(file))", o.variants, "--rounds=$(o.rounds)"]
    o.control || push!(args, "--no-control")
    res, skips, dist, tcs = child(dir, args, o, deadline)
    for (lk, v) in res
        side, key = split(lk, ':'; limit = 2)
        record!(R, String(side), [String(key) => v])
    end
    isempty(dist) || push!(D, "in-process run: " * join(dist, "; "))
    println(
        "   Tuple cache (post-seed → end) ",
        join(tcs, " → "),
        isempty(dist) ? "" : "  DISTURBED: " * join(dist, "; ")
    )
    return R
end

# ------------------------------------------------------------------- verdict
function mid(x)
    (s = sort(x); n = length(s); isodd(n) ? s[(n + 1) ÷ 2] : (s[n ÷ 2] + s[n ÷ 2 + 1]) / 2)
end
fastest(v) = minimum(first, v)
function ratios(a, b)
    length(a) == length(b) ||
        error("sides timed in different numbers of rounds ($(length(a)) and $(length(b)))")
    return [y[1] / x[1] for (x, y) in zip(a, b)]
end
paired(a, b) = mid(ratios(a, b))

"""
95 % percentile bootstrap interval of the median of `r` (resampled with replacement, `B`
times, from a fixed-seed generator, so the same data give the same interval).
"""
function boot_interval(r; B = 4000, level = 0.95)
    n = length(r)
    n == 0 && return (NaN, NaN)
    state = UInt64(0x9e3779b97f4a7c15)
    meds = Vector{Float64}(undef, B)
    x = similar(r)
    for b in 1:B
        for i in 1:n
            state = state * 0x5851f42d4c957f2d + 0x14057b7ef767814f   # 64-bit LCG
            x[i] = r[Int((state >> 33) % n) + 1]
        end
        meds[b] = mid(x)
    end
    sort!(meds)
    lo = meds[max(1, floor(Int, (1 - level) / 2 * B))]
    hi = meds[min(B, ceil(Int, (1 + level) / 2 * B))]
    return (lo, hi)
end

function verdict(R, D, o)
    none = Dict{String, Vector{Tuple{Float64, Float64}}}()
    b, c = get(R, "base", none), get(R, "candidate", none)
    ctls = if o.control
        [("base-ctl", "base"), ("cand-ctl", "candidate")]
    else
        Tuple{String, String}[]
    end
    keys_ = sort(
        [
            k
                for k in keys(b)
                if haskey(c, k) && all(haskey(get(R, s, none), k) for (s, _) in ctls)
        ]
    )
    isempty(keys_) && error("no case was timed on every side")
    point(x, y) = o.stat == "paired" ? paired(x, y) : fastest(y) / fastest(x)
    iv(x, y) = boot_interval(ratios(x, y))
    fmt(t) = @sprintf("[%.4f, %.4f]", t...)
    # the controls first: their largest deviation from 1 narrows what passes
    dev, half = 0.0, 0.0
    ctlv = Dict{Tuple{String, String}, Tuple{Float64, Tuple{Float64, Float64}}}()
    for k in keys_, (s, ref) in ctls
        x, y = R[ref][k], R[s][k]
        rk, (lo, hi) = point(x, y), iv(x, y)
        ctlv[(k, s)] = (rk, (lo, hi))
        dev = max(dev, abs(rk - 1))
        half = max(half, (hi - lo) / 2)
    end
    margin = 1 + o.tolerance - dev
    slow, unread = String[], String[]
    @printf(
        "\n%-34s %9s %9s | %-26s",
        "case (ns/site, fastest median)", "base", "candidate",
        "candidate/base ($(o.stat)) 95%"
    )
    for (s, ref) in ctls
        @printf(" | %-26s", "$s/$ref ($(o.stat)) 95%")
    end
    println()
    for k in keys_
        rc = point(b[k], c[k])
        flags = String[]
        if rc > 1 + o.tolerance
            push!(slow, k)
            push!(flags, "SLOWER")
        elseif rc > margin
            push!(unread, k)
            push!(flags, "UNREADABLE")
        end
        @printf(
            "%-34s %9.2f %9.2f | %.4f %s", k, fastest(b[k]), fastest(c[k]), rc,
            fmt(iv(b[k], c[k]))
        )
        for (s, ref) in ctls
            rk, (lo, hi) = ctlv[(k, s)]
            lo <= 1 <= hi || push!(flags, "$s interval excludes 1")
            @printf(" | %.4f %s", rk, fmt((lo, hi)))
        end
        println(isempty(flags) ? "" : "  " * join(flags, ", "))
    end
    nd = length(D)
    o.control &&
        @printf(
        "resolution: largest control deviation %.4f, largest control interval half-width \
            %.4f\n",
        dev, half
    )
    @printf(
        "pass margin: candidate/base <= %.4f (1 + tolerance %.3f - largest control \
            deviation %.4f)\n",
        margin, o.tolerance, dev
    )
    nd == 0 || println("disturbed runs ($nd):\n  ", join(D, "\n  "))
    code = if nd > 0
        3
    elseif !isempty(slow)
        1
    elseif !isempty(unread)
        2
    else
        0
    end
    msg = if code == 3
        "$nd disturbed run(s): time again with the machine idle"
    elseif code == 1
        "REGRESSION: " * join(slow, ", ")
    elseif code == 2
        "UNREADABLE: $(join(unread, ", ")) above the margin " *
            "$(@sprintf("%.4f", margin)): re-run, or judge with the controls' range stated"
    else
        "pass"
    end
    println("verdict ($(o.stat)): ", msg)
    return code
end

function ab_main(args)
    o = parse_ab(args)
    m = o.machine
    BenchMachine.pin_self_to_work!(m)     # the parent and the lock's keeper stay off 12–15
    harness = dirname(@__DIR__)
    deadline = time() + o.maxwait
    mode = if o.inprocess
        "; inprocess"
    elseif o.parallel
        "; parallel compile"
    else
        "; serial"
    end
    @printf(
        "machine %s (%s); backend %s (%s); %s; Tuple cache seeded to %s; %d rounds; wait \
            %s%s%s\n",
        m.key, BenchMachine.cpu_model(), o.backend, o.variants,
        o.pin ?
            "pinned to logical CPU $(o.cpu), siblings $(BenchMachine.siblings(o.cpu)) \
                $(o.backend == "cpu" ? "idle" : "for the device wait thread")" :
            "not pinned", o.seed > 0 ? string(o.seed) : "– (off)", o.rounds, o.wait,
        o.gctrial ? "; gctrial on" : "; gctrial off", mode
    )
    println("harness: $(o.child) (checkout $harness at $(describe(harness)))")
    R, D = Results(), String[]
    if o.inprocess
        dir, file = o.pos[1], o.pos[2]
        println("checkout: $dir at $(describe(dir))")
        o.warm && warm(dir, o)
        rounds_inprocess!(R, D, dir, file, o, deadline)
    else
        base, cand, cases = o.pos[1], o.pos[2], o.pos[3]
        sides = ["base" => base, "candidate" => cand]
        o.control && append!(
            sides, [
                "base-ctl" => control_checkout(base),
                "cand-ctl" => control_checkout(cand),
            ]
        )
        for (s, d) in sides
            println(@sprintf("%-9s %s at %s", s, d, describe(d)))
        end
        o.warm && foreach(d -> warm(d, o), unique(last.(sides)))
        rounds_checkouts!(R, D, sides, cases, o, deadline)
    end
    return verdict(R, D, o)
end

"""
`ab_main`, with any harness error (a dirty checkout, a candidate skip, a child that crashed,
bad arguments) reported and turned into exit code 4.
"""
function ab_cli(args)
    try
        return ab_main(args)
    catch e
        e isa InterruptException && rethrow()
        println(stderr, "ab.jl: harness error: ", sprint(showerror, e))
        return 4
    end
end

# When run as a script, stderr shares stdout's file description. A caller that sends both to
# one file by name (two opens, two offsets) would otherwise get stderr written over the
# report's first lines; with the shared description neither stream overwrites the other.
if abspath(PROGRAM_FILE) == (@__FILE__)
    redirect_stderr(stdout)
    exit(ab_cli(ARGS))
end
