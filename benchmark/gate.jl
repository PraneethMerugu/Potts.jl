# Performance gate (D-053, D-157): the zero-allocation check of a warm MCS for every
# published model, sequential and checkerboard on the CPU (and checkerboard on a device
# backend when one is named), with informational timings against this machine's rows of
# `benchmark/baseline.toml`. Whether a change is slower is decided by the paired A/B
# `benchmark/ab.jl` with its same-commit controls, not here.
#
#     julia --project=benchmark benchmark/gate.jl              # CPU rows
#     julia --project=benchmark benchmark/gate.jl rocm         # CPU rows, ROCm (AMDGPU.jl)
#     julia --project=benchmark benchmark/gate.jl metal        # CPU rows, Metal (Metal.jl)
#     julia --project=benchmark benchmark/gate.jl rocm update  # rewrite this machine's rows
#
# Exit 1 when a CPU row allocates in a warm MCS. Options:
#   --strict   also exit 1 when a CPU row is more than `TOLERANCE` slower than its baseline
#              (the rule before D-157; off by default, since absolute baselines are
#              informational)
#   --no-cpu   device rows only
#   --no-wait  do not wait for a running CI job (or, for rocm, another GPU client) to end
#              before timing (`machine.jl` `wait_idle`)
#
# `baseline.toml` is keyed by machine and backend (`[mac.cpu]`, `[mac.metal]`,
# `[nucbox.cpu]`, `[nucbox.rocm]`; machines in `machine.jl`), and each machine reads and
# `update`s only its own tables; a slow row is flagged `A/B`.
#
# On a machine that pins (the NucBox), the gate re-runs itself pinned to one reserved
# logical CPU, and on a device also to its SMT siblings (`machine.jl`, `timed_cpus`). Run
# it alone on the machine (on the Mac under `tools/exclusive.sh`): it runs single-threaded,
# so that what a threaded KernelAbstractions launch allocates (#240) cannot hide per-site
# allocations, and one thread gives steadier timings. Its Tuple type cache is seeded like
# an A/B side (D-145).
#
# On a device backend `step!` only enqueues kernels, so every device timing is `step!`
# followed by a wait for the device (`device_sync`: `KernelAbstractions.synchronize`), and
# each sample's setup waits for its own work too
# (D-090): the number is the GPU's cost, not the host's enqueue cost. CPU rows
# (`backend === nothing`) time `step!` alone.
using BenchmarkTools, Potts, PottsModels, TOML, Printf
import KernelAbstractions
isdefined(@__MODULE__, :BenchMachine) || include(joinpath(@__DIR__, "machine.jl"))

# The device backend named in ARGS ("" | "metal" | "rocm"), loaded through the test suites'
# shared helper (test/shared/devices.jl, D-157); including this file with no device in ARGS
# loads no GPU package.
function requested_device(args)
    toks = [t for a in args for t in split(a, r"[,=]")]
    d = unique(filter(in(("metal", "rocm")), toks))
    length(d) <= 1 || error("one device backend per process; got $(join(d, ", "))")
    return isempty(d) ? "" : String(only(d))
end
const DEVICE = requested_device(ARGS)
const _DEVICE_LOADED = Ref(false)

function load_device!(dev = DEVICE)
    (isempty(dev) || _DEVICE_LOADED[]) && return nothing
    ENV["POTTS_GPU"] = dev
    # The device packages are dependencies of the test projects, not of the
    # benchmark project, so that every A/B side has the same environment (`ab.jl` stacks the
    # side's test project on JULIA_LOAD_PATH). Run directly, stack this checkout's.
    let pkg = dev == "metal" ? "Metal" : "AMDGPU"
        Base.find_package(pkg) === nothing &&
            push!(LOAD_PATH, joinpath(@__DIR__, "..", "test"))
    end
    isdefined(@__MODULE__, :PottsDevices) ||
        include(joinpath(@__DIR__, "..", "test", "shared", "devices.jl"))
    # `PottsDevices` may be defined by the include above: read it in the latest world
    devpkg = Base.invokelatest(() -> PottsDevices.device_package())
    spins_for(dev, pkgversion(devpkg)) && define_spin!(devpkg)
    _DEVICE_LOADED[] = true
    return nothing
end

"""
The device backend object for `DEVICE` (`nothing` when none was named).
"""
function device_backend()
    # `PottsDevices` is newer than the caller's world (`load_device!`)
    isempty(DEVICE) && return nothing
    return Base.invokelatest(() -> PottsDevices.device_backend())
end

const TOLERANCE = 0.05
const BASELINE = joinpath(@__DIR__, "baseline.toml")
const BASELINE_HEADER = """
# Informational per-machine baselines (D-157): [<machine>.<backend>], rows <case>.<alg> \
in ns/site per warm MCS.
# Written by `gate.jl ... update`; machines are defined in machine.jl. A slowdown is \
decided by ab.jl, not by these.
"""

# ExplicitEuler with a lower clamp (the keyword is `lower` in older checkouts: an A/B base
# may be one) The old name is accepted only so an A/B can run against a base older than the
# renames; drop it once no base predates them.
function clamped_euler(n, lo)
    if :lower_bound in fieldnames(ExplicitEuler)
        return ExplicitEuler(; substeps = n, lower_bound = lo)
    else
        return ExplicitEuler(; substeps = n, lower = lo)
    end
end

# Compartments: a cytoplasm and its nucleus form one cluster, with cluster volume and
# surface energies (the copy step reads the cluster totals) and a lower contact energy
# inside a cluster. 10 × 10 cytoplasm boxes of 8 × 8 sites, each with a central nucleus of
# 4 × 4.
@potts_model GateCompartments begin
    @kinds medium cytoplasm nucleus
    @parameters begin
        J[kind, kind] = [0 16 16; 16 14 30; 16 30 14]
        Jint = 2.0
        V₀[kind] = [0.0, 48.0, 16.0]
        λ = 1.0
        λc = 1.0
        Vc = 64.0
        λs = 0.1
        Sc = 32.0
        T = 10.0
    end
    @lattice Lattice((100, 100); neighborhood = Moore(1))
    @energy begin
        cells => λ * (volume - V₀[kind])^2
        contacts =>
            ifelse(cluster[owner] == cluster[neighbor_owner], Jint, J[kind, neighbor_kind])
        clusters(cytoplasm) =>
            λc * (cluster_volume - Vc)^2 + λs * (cluster_surface - Sc)^2
    end
    @constraint no_extinction
    @sweep Metropolis(; temperature = T)
end
function compartments_state()
    σ = zeros(Int32, 100, 100)
    n = 0
    for i in 2:10:92, j in 2:10:92
        n += 1
        σ[i:(i + 7), j:(j + 7)] .= n
        σ[(i + 2):(i + 5), (j + 2):(j + 5)] .= 100 + n
    end
    return [
        ownership => σ, kind => vcat(fill(:cytoplasm, n), fill(:nucleus, n)),
        cluster => vcat(1:n, 1:n),
    ]
end

# Divisions: a full tiling of 10 × 10 cells of 10 × 10 sites that hold their size; a cell
# of at least 20 sites divides, so every cell divides in each of the first three MCS
# (100, 200, then 400 divisions; the timed MCS is the third: the lifecycle's event round).
@potts_model GateDivisions begin
    @kinds medium A
    @parameters begin
        J[kind, kind] = [0 12; 12 8]
        λ = 1.0
        V₀ = 100.0
        T = 10.0
    end
    @lattice Lattice((100, 100); neighborhood = Moore(1))
    @energy begin
        cells => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @divide cells(A) when = volume >= 20
    @sweep Metropolis(; temperature = T)
end
function divisions_state()
    σ = zeros(Int32, 100, 100)
    for i in 0:9, j in 0:9
        σ[10i .+ (1:10), 10j .+ (1:10)] .= 10i + j + 1
    end
    return [ownership => σ, kind => fill(:A, 100)]
end

# The division log (D-373): `GateDivisions` with cell serials (`@observed … ~ birth`), so
# the timed event round writes 400 records; and an event-heavy form whose cells also switch
# kind (A ↔ B, each with probability 1/2 per MCS): events without daughters, which add to
# the log's bound but write no record (`benchmark/division_log_drains.jl` counts its drains)
@potts_model GateDivisionsLogged begin
    @kinds medium A
    @parameters begin
        J[kind, kind] = [0 12; 12 8]
        λ = 1.0
        V₀ = 100.0
        T = 10.0
    end
    @lattice Lattice((100, 100); neighborhood = Moore(1))
    @energy begin
        cells => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @divide cells(A) when = volume >= 20
    @observed bth(cell) ~ birth
    @sweep Metropolis(; temperature = T)
end
@potts_model GateEventsLogged begin
    @kinds medium A B
    @parameters begin
        J[kind, kind] = [0 12 12; 12 8 8; 12 8 8]
        λ = 1.0
        V₀ = 100.0
        T = 10.0
    end
    @lattice Lattice((100, 100); neighborhood = Moore(1))
    @energy begin
        cells => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @transition cells(A) => B when = rand() < 0.5
    @transition cells(B) => A when = rand() < 0.5
    @divide cells(A, B) when = volume >= 20
    @observed bth(cell) ~ birth
    @sweep Metropolis(; temperature = T)
end

# Zajac 2003 (Model 12, W5.3d, D-386): 36 cells of 400 sites (P-Z5's nominal area) in a
# 6 × 6 block on a closed 150 × 150 lattice, with the polar-moment shape constraint and the
# `interfaces(cell, cell)` term at the mean contact point. P₀ = 31800 targets an ellipse of
# aspect ratio about 2 (P-Z5's nominal is 1.6). The copy step reads the per-pair contact
# store and the moment descriptors of both cells and of their partners.
@potts_model GateZajac begin
    @kinds medium cell
    @parameters begin
        λ = 1.0
        V₀ = 400.0
        κ = 1.0e-7
        P₀ = 31800.0
        α = 0.3
        T = 10.0
        J[kind, kind] = [0 16; 16 8]
    end
    @lattice Lattice((150, 150); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(cell) => λ * (volume - V₀)^2 + κ * (polar_moment - P₀)^2
        contacts => J[kind, neighbor_kind]
        interfaces(cell, cell) => -common_surface_area *
            (α * eccentricity[a] * axis_distance(a, interface_centroid)) *
            (α * eccentricity[b] * axis_distance(b, interface_centroid))
    end
    @sweep Metropolis(; temperature = T)
end
function zajac_state()
    σ = zeros(Int32, 150, 150)
    for i in 0:5, j in 0:5
        σ[15 + 20i .+ (1:20), 15 + 20j .+ (1:20)] .= 6i + j + 1
    end
    return [ownership => σ, kind => fill(:cell, 36)]
end

function cases(T)
    gg = graner_glazier_state()
    return [
        "graner_glazier_72" =>
            () -> PottsProblem(
            GranerGlazier(; name = :gg), [
                ownership => gg[1], kind => gg[2],
            ], (0, 10^6); T
        ),
        "wortel_act_100" =>
            () -> (
            σ = zeros(Int32, 100, 100); σ[40:62, 40:62] .= 1;
            PottsProblem(
                WortelAct(; name = :w, lattice = (100, 100)),
                [ownership => σ, kind => [:cell]], (0, 10^6); T
            )
        ),
        "merks_100" =>
            () -> PottsProblem(
            MerksVasculogenesis(; name = :m, lattice = (100, 100)),
            # 10² cells, ≈ 25 % cover
            merks_state(; lattice = (100, 100), n = 25), (0, 10^6); T,
            field_solver = clamped_euler(15, 0.0)
        ),
        "openvt_monolayer_100" =>
            () -> PottsProblem(
            OpenVTGrowingMonolayer(; name = :o, lattice = (100, 100), τ = 1.0e6),
            openvt_monolayer_state(; lattice = (100, 100)), (0, 10^6); T, capacity = 64
        ),
        "akeeb_99x60" =>
            () -> PottsProblem(
            AkeebInvasion(; name = :a, lattice = (99, 60)),
            akeeb_state(; lattice = (99, 60)), (0, 10^6); T, capacity = 1000
        ),
        # D-150: the Table S1 model, a 6 × 6 colony of 7 × 7 cells (every cell reads the two
        # contact folds after every MCS); X ≡ 2, so no cell reaches its threshold while
        # timed
        "openvt_reference_100" =>
            () -> (
            σ = zeros(Int32, 100, 100);
            foreach(
                ((k, (a, b)),) -> σ[29 + 7a .+ (1:7), 29 + 7b .+ (1:7)] .= k,
                enumerate(Iterators.product(0:5, 0:5))
            );
            PottsProblem(
                OpenVTReferenceMonolayer(; name = :r, lattice = (100, 100)),
                [ownership => σ, kind => fill(:cell, 36), :σ_X => 0.0], (0, 10^6); T,
                capacity = 128
            )
        ),
        # D-153: the 2006 set on merks_100's start inside its 1-site frame (soft E₀ drive,
        # length energy, absorbing field), and the 2008 sprout of the released files on 202²
        # (20 neighbours, 2-site frame) with the field on from MCS 0 (t_relax = 0)
        "merks2006_100" =>
            () -> PottsProblem(
            Merks2006(; name = :m6, lattice = (100, 100)),
            Potts.layout(merks2006_layout(; lattice = (100, 100), n = 25), (100, 100)), (
                0, 10^6,
            ); T,
            field_solver = ExplicitEuler(substeps = 15)
        ),
        "merks2008_202" =>
            () -> PottsProblem(
            Merks2008(; name = :m8),
            [Potts.layout(merks2008_sprout_layout(), (202, 202)); :t_relax => 0.0],
            (0, 10^6); T,
            field_solver = ExplicitEuler(substeps = 15)
        ),
        "divisions_100" =>
            () -> PottsProblem(
            GateDivisions(; name = :gd), divisions_state(), (0, 10^6); T, capacity = 1024
        ),
        "divisions_logged_100" =>
            () -> PottsProblem(
            GateDivisionsLogged(; name = :gl), divisions_state(), (0, 10^6); T,
            capacity = 1024
        ),
        "events_logged_100" =>
            () -> PottsProblem(
            GateEventsLogged(; name = :ge), divisions_state(), (0, 10^6); T,
            capacity = 1024
        ),
        # cluster models: compartments read their cluster totals in the copy step;
        # Fortuna (R = 10, φ_l = 0.05, 80 × 80 × 21) keeps cluster volumes by integer adds
        "compartments_100" =>
            () -> PottsProblem(
            GateCompartments(; name = :gc), compartments_state(), (0, 10^6); T
        ),
        "fortuna_80" =>
            () -> (
            sys = FortunaMigration(; name = :f, lattice = fortuna_dims(10, 0.05));
            PottsProblem(
                sys, [fortuna_state(10, sys); :R => 10.0; :φ_l => 0.05], (0, 10^6); T,
                field_solver = ExplicitEuler(substeps = 1)
            )
        ),
        "zajac_150" =>
            () -> PottsProblem(GateZajac(; name = :z), zajac_state(), (0, 10^6); T),
    ]
end

# a function barrier: `integ` is concretely typed here, so only `step!` is measured
function warm_allocs(integ)
    m = typemax(Int)
    for _ in 1:5
        m = min(m, @allocated step!(integ))
    end
    return m
end

# Wait for all work queued on a device backend: `KernelAbstractions.synchronize`, on every
# backend (D-403), except a ROCm run on AMDGPU older than 2.13 (below). (Until AMDGPU 2.13
# the ROCm wait was a `hipStreamQuery` spin here: AMDGPU's old default wait woke up through
# a HIP host callback, a few ms late; D-179.)
device_sync(backend) = (KernelAbstractions.synchronize(backend); nothing)

# TEMPORARY (D-403, coordinator ruling D3(b), 2026-12-15). An A/B runs this checkout's
# harness for every side, each in its own environment. A base older than AMDGPU 2.13 (any
# base that predates the KernelAbstractions 0.10 merge) would be waited on with that
# version's default synchronize, the slow wake-up of D-179, which slows the base and hides
# the candidate's regressions. So the ROCm wait of such a base spins on `hipStreamQuery`,
# as its own harness did. Delete `spins_for`, `define_spin!` and `SPIN_TIMEOUT` (and
# their test in `test/ab_harness.jl`) once no A/B base predates the merge.
const SPIN_TIMEOUT = 120.0
"""Whether the device wait of a run on device `dev` with device package version `version`
spins (ROCm with AMDGPU older than 2.13)."""
spins_for(dev, version) = dev == "rocm" && version !== nothing && version < v"2.13"
function define_spin!(amdgpu)
    @eval @__MODULE__() function device_sync(::$(amdgpu).ROCBackend)
        s = $(amdgpu).stream()
        t0 = time_ns()
        k = 0
        while !$(amdgpu).HIP.isdone(s)
            ccall(:jl_cpu_pause, Cvoid, ())
            ccall(:jl_gc_safepoint, Cvoid, ())
            k += 1
            if k & 0x3fff == 0
                yield()
                time_ns() - t0 > SPIN_TIMEOUT * 1.0e9 &&
                    error("ROCm stream not done after $(SPIN_TIMEOUT) s")
            end
        end
        $(amdgpu).synchronize(; blocking = true)
        return nothing
    end
    @info "device_sync: AMDGPU $(pkgversion(amdgpu)) < 2.13, the wait spins (D-403)"
    return nothing
end
if !isempty(DEVICE) && get(ENV, "POTTS_DEFER_DEVICE", "") != "1"
    load_device!(DEVICE)
end

# Wait until all work queued on `backend` has finished; nothing to wait for on the CPU rows.
settle(::Nothing) = nothing
settle(backend) = device_sync(backend)

# The timed expression of every gate and A/B measurement: one MCS, to completion.
timed_step!(integ, ::Nothing) = (step!(integ); nothing)
timed_step!(integ, backend) = (step!(integ); device_sync(backend); nothing)

# A warmed-up integrator (two MCS) with no work still in flight. No saves: a step is timed
# alone. (`save_everystep` only where `init` takes it, so that an A/B base before it runs
# this same file.)
function fresh_integrator(prob, alg, backend)
    kw = backend === nothing ? (;) : (; backend)
    nosave = if hasmethod(init, Tuple{typeof(prob), typeof(alg)}, (:save_everystep,))
        (; save_everystep = false)
    else
        (;)
    end
    integ = init(prob, alg; save_start = false, save_end = false, nosave..., kw...)
    step!(integ)
    step!(integ)
    settle(backend)
    return integ
end

function measure(make, alg; backend = nothing)
    prob = make()
    integ = fresh_integrator(prob, alg, backend)
    timed_step!(integ, backend)
    # measured in the world the benchmark runs in (BenchmarkTools defines new methods): in
    # an older world, the kernel lookup of KA 0.10's PoCL backend misses its fast path,
    # which allocates 16 B per launch (issue draft "KA 0.10 PoCL: the kernel lookup
    # allocates in an older world")
    allocs = backend === nothing ? Base.invokelatest(warm_allocs, integ) : 0
    b = run(
        @benchmarkable timed_step!(
            i,
            $backend
        ) setup = (
            i = fresh_integrator($prob, $alg, $backend)
        ) evals = 1 samples =
            40 seconds = 30
    )
    # `σ` is accepted only so an A/B can run against a base older than the renames; drop it
    # once no base predates them
    n = length(hasproperty(integ.state, :ownership) ? integ.state.ownership : integ.state.σ)
    return minimum(b).time / n, allocs
end

# The baseline table of one backend on one machine: `baseline.toml` → [machine.backend].
function rows(table, machine, backend)
    return get(get(table, machine, Dict{String, Any}()), backend, Dict{String, Any}())
end

function main(args; baseline = BASELINE)
    Threads.nthreads() == 1 || error("run the performance gate single-threaded (no -t)")
    m = BenchMachine.machine()
    code = BenchMachine.pin_or_reexec(m, args; device = !isempty(DEVICE))
    code === nothing || return code
    update = "update" in args
    strict = "--strict" in args
    "--no-wait" in args || BenchMachine.wait_idle(; gpu = DEVICE == "rocm")
    tc = BenchMachine.seed_type_cache!()
    algs = Pair{String, Any}[
        "sequential" => (SequentialCPM(), nothing, Float64),
        "checkerboard" => (CheckerboardCPM(), nothing, Float64),
        "boundary" => (SequentialCPM(; skip_interior = true), nothing, Float64),
    ]  # D-177, D-198
    "--no-cpu" in args && empty!(algs)
    isempty(DEVICE) || push!(algs, DEVICE => (CheckerboardCPM(), device_backend(), Float32))
    table = isfile(baseline) ? TOML.parsefile(baseline) : Dict{String, Any}()
    c = something(BenchMachine.allowed_cpus(), Int[])
    dist = if BenchMachine.pins(m)
        BenchMachine.disturbances(
            BenchMachine.timed_cpu(c), m.bench; gpu = DEVICE == "rocm"
        )
    else
        String[]
    end
    println(
        "machine $(m.key) ($(BenchMachine.cpu_model())); CPUs $(isempty(c) ? "all" : c); ",
        "Tuple cache $(tc.entries)/$(tc.capacity)", if isempty(dist)
            ""
        else
            "; DISTURBED: " * join(dist, "; ")
        end
    )
    new = Dict{String, Dict{String, Any}}()
    failed = String[]
    flagged = String[]
    for (aname, (alg, backend, T)) in algs, (name, make) in cases(T)
        bk = backend === nothing ? "cpu" : aname
        rkey = "$name.$(backend === nothing ? aname : "checkerboard")"
        key = "$name.$aname"
        ns, allocs = measure(make, alg; backend)
        get!(new, bk, Dict{String, Any}())[rkey] = round(ns; digits = 3)
        old = get(rows(table, m.key, bk), rkey, nothing)
        ratio = old === nothing ? NaN : ns / old
        slow = !update && old !== nothing && ratio > 1 + TOLERANCE
        bad = allocs > 0 || (strict && slow && backend === nothing)
        bad && push!(failed, key)
        slow && !bad && push!(flagged, key)
        @printf(
            "%-36s %8.2f ns/site  baseline %8s  ratio %6s  allocs %d%s\n", key, ns,
            old === nothing ? "–" : @sprintf("%.2f", old),
            isnan(ratio) ? "–" : @sprintf("%.3f", ratio), allocs,
            bad ? "  FAIL" : key in flagged ? "  A/B" : ""
        )
    end
    if update
        mt = get!(table, m.key, Dict{String, Any}())
        for (bk, r) in new
            merge!(get!(mt, bk, Dict{String, Any}()), r)
        end
        mt["meta"] = Dict(
            "cpu" => BenchMachine.cpu_model(), "threads" => Threads.nthreads(),
            "julia" => string(VERSION), "cpus" => isempty(c) ? "all" : join(c, ",")
        )
        open(baseline, "w") do io
            println(io, BASELINE_HEADER)
            TOML.print(io, table; sorted = true)
        end
        println("baseline written: ", baseline, " [", m.key, "]")
        isempty(failed) || (println("ALLOCATES: ", join(failed, ", ")); return 1)
        return 0
    end
    isempty(flagged) ||
        println("slower than the informational baseline, decide with \
            benchmark/ab.jl: ", join(flagged, ", "))
    isempty(failed) || (println("FAIL: ", join(failed, ", ")); return 1)
    println("performance gate: pass")
    return 0
end

abspath(PROGRAM_FILE) == (@__FILE__) && exit(main(ARGS))
