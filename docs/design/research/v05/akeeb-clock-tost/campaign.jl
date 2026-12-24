# D-397 end-to-end check: the Akeeb clocks drawn by the model's `clock` default (arm N)
# against the clocks of the old `akeeb_state` (arm O), paired by seed at the published
# point (500 × 300, J_LF = 2, μ = 24, PP = 0.5, 700 MCS, SequentialCPM with VonNeumann(1)
# proposals, capacity 4000). Design: docs/design/research/v05/akeeb-defaults-design-2026-12-13.md
# §3.2 and §3.3.
#
# Both arms use the layout `akeeb_state(; seed = s)` and the run seed `s`. Arm O passes the
# old clocks in the operating point (`PottsDynamics.layer_rng(s, :clock)`, the recipe of
# `akeeb_state` at main 4f70d6b94); a column given in the operating point is not drawn.
# Arm N leaves the clocks to the default. The arms differ only in the clock source.
#
# The statistics are those of the papers band (lib/PottsModels/test/papers_tests.jl, the
# Akeeb item): `akeeb_metrics(...).divisions` (live cells − initial cells) and
# `core_singles(...).singles` at the end of `(0, 700)`.
#
#   1. pilot: seeds 1:40, both arms; σ̂ of the paired differences and of singles
#   2. n = max(⌈24.4 σ̂_d²/δ²⌉) over the two statistics, clamped to 40:600; arm O and the
#      control over 1:n, arm N over 1:max(n, 200) (the band re-baseline needs 200)
#   3. paired TOSTs on d = N − O, α = 5e-4 each: divisions δ = 6, singles δ = 0.37 σ̂
#   4. negative control: arm N at pp = 0.45 against arm O; divisions must fail the TOST
#   5. the band re-baseline from arm N over seeds 1:200 (§3.3)
#   6. continuity with D-082 (reported, not tested): at 99 × 60, seeds 1:120 per arm, the
#      first division MCS, the seeds with no division by MCS 200, and divisions by MCS 300
#
# Run (heavy-models lane, from the worktree root):
#   ~/potts-queue/heavy-model.sh <wt> 7200 <log> julia -t 12 --startup-file=no \
#       --project=lib/PottsModels/test docs/design/research/v05/akeeb-clock-tost/campaign.jl
# Outputs next to this file: runs.tsv (one row per run; the run resumes from it) and
# results.toml (statistics and provenance).

using PottsDynamics, PottsModels, TOML, Dates
using Printf: @sprintf

include(
    joinpath(
        @__DIR__, "..", "..", "..", "..", "..", "lib", "PottsModels", "test",
        "akeeb_metrics.jl"
    )
)

const HERE = @__DIR__
const RUNS = joinpath(HERE, "runs.tsv")
const LAT = (500, 300)
const TMAX = 700
const PILOT = 40
const NMAX = 600
const NBAND = 200
const Z_TOST = 3.290526731491926          # one-sided normal quantile at 5e-4
const K_N = 24.4                          # (z(1 − 5e-4) + z(0.95))², rounded as in §3.2
const DELTA_DIV = 6.0

# the old clock recipe (akeeb_state at main 4f70d6b94)
function old_clocks(kinds, pp, seed)
    rng = PottsDynamics.layer_rng(seed, :clock)
    return [
        k === :leader || rand(rng) > pp ? -1.0 : Float64(rand(rng, 0:74)) for k in kinds
    ]
end
function arm_op(arm, seed, lattice)
    pp = arm === :C ? 0.45 : 0.5
    o = akeeb_state(; lattice, seed)
    arm === :O && return [o; :pp => pp; :clock => old_clocks(o[2].second, 0.5, seed)]
    return [o; :pp => pp]
end

function one_run(arm::Symbol, seed::Int)
    pp = arm === :C ? 0.45 : 0.5
    op = arm_op(arm, seed, LAT)
    kinds = op[2].second
    prob = PottsProblem(
        AkeebInvasion(; name = :akeeb, lattice = LAT), op, (0, TMAX); capacity = 4000,
        seed
    )
    clocked = count(>=(0), Array(prob.u0.cell.clock)[eachindex(kinds)])
    t = @elapsed sol = solve(
        prob, SequentialCPM(; proposal = VonNeumann(1)); save_everystep = false
    )
    u = sol.u[end]
    m = merge(
        akeeb_metrics(Array(u.ownership), Array(u.cell.kind) .== 1, length(kinds)),
        core_singles(Array(u.ownership))
    )
    return (;
        arm, seed, pp, clocked, divisions = m.divisions, singles = m.singles,
        detached = m.detached, leader_front = m.leader_front,
        outer_front = m.outer_front, lifecycle_divisions = sol.stats.lifecycle.divisions,
        wall_s = t,
    )
end

# D-082's onset statistics at 99 × 60 (300 MCS, a save every MCS)
function onset_run(arm::Symbol, seed::Int)
    op = arm_op(arm, seed, (99, 60))
    n0 = length(op[2].second)
    sol = solve(
        PottsProblem(
            AkeebInvasion(; name = :akeeb, lattice = (99, 60)), op, (0, 300);
            capacity = 1000, seed
        ), SequentialCPM(; proposal = VonNeumann(1)); saveat = 1:300
    )
    live(u) = length(setdiff!(Set(Array(u.ownership)), 0))
    i = findfirst(u -> live(u) > n0, sol.u)
    return (; onset = i === nothing ? nothing : sol.t[i], by300 = live(sol.u[end]) - n0)
end

const COLS = (
    :arm, :seed, :pp, :clocked, :divisions, :singles, :detached, :leader_front,
    :outer_front, :lifecycle_divisions, :wall_s,
)
function load_runs()
    d = Dict{Tuple{Symbol, Int}, NamedTuple}()
    isfile(RUNS) || return d
    for line in Iterators.drop(eachline(RUNS), 1)
        f = split(line, '\t')
        r = (;
            arm = Symbol(f[1]), seed = parse(Int, f[2]), pp = parse(Float64, f[3]),
            clocked = parse(Int, f[4]), divisions = parse(Int, f[5]),
            singles = parse(Int, f[6]), detached = parse(Int, f[7]),
            leader_front = parse(Int, f[8]), outer_front = parse(Int, f[9]),
            lifecycle_divisions = parse(Int, f[10]), wall_s = parse(Float64, f[11]),
        )
        d[(r.arm, r.seed)] = r
    end
    return d
end
function save_run(io, r)
    println(io, join((string(getfield(r, c)) for c in COLS), '\t'))
    return flush(io)
end

# run the missing (arm, seed) pairs on all threads, appending each row as it finishes
function ensure!(runs, todo)
    todo = [t for t in todo if !haskey(runs, t)]
    isempty(todo) && return runs
    new = !isfile(RUNS)
    lk = ReentrantLock()
    open(RUNS, "a") do io
        new && println(io, join(string.(COLS), '\t'))
        Threads.@threads :greedy for (arm, seed) in todo
            r = one_run(arm, seed)
            lock(lk) do
                runs[(arm, seed)] = r
                save_run(io, r)
            end
        end
    end
    return runs
end

mean_(x) = sum(x) / length(x)
sd_(x) = (m = mean_(x); sqrt(sum(abs2, x .- m) / (length(x) - 1)))
function tost(d, δ)
    m, se = mean_(d), sd_(d) / sqrt(length(d))
    z = min((m + δ) / se, (δ - m) / se)
    return (; n = length(d), mean = m, sd = sd_(d), delta = δ, z, pass = z >= Z_TOST)
end
paired(runs, a, b, f, seeds) = [
    Float64(getfield(runs[(a, s)], f) - getfield(runs[(b, s)], f)) for s in seeds
]
values_(runs, a, f, seeds) = [Float64(getfield(runs[(a, s)], f)) for s in seeds]

started = now()
runs = load_runs()
# 1. pilot
ensure!(runs, [(a, s) for s in 1:PILOT for a in (:O, :N)])
sd_div = sd_(paired(runs, :N, :O, :divisions, 1:PILOT))
sd_sgl = sd_(paired(runs, :N, :O, :singles, 1:PILOT))
sigma_singles = sqrt(
    (
        sd_(values_(runs, :N, :singles, 1:PILOT))^2 +
            sd_(values_(runs, :O, :singles, 1:PILOT))^2
    ) / 2
)
delta_sgl = 0.37 * sigma_singles
n_div = ceil(Int, K_N * sd_div^2 / DELTA_DIV^2)
n_sgl = ceil(Int, K_N * sd_sgl^2 / delta_sgl^2)
n = clamp(max(n_div, n_sgl), PILOT, NMAX)
@info "pilot" sd_div sd_sgl sigma_singles delta_sgl n_div n_sgl n
# 2. the main runs and the control
ensure!(
    runs,
    vcat(
        [(:O, s) for s in 1:n], [(:N, s) for s in 1:max(n, NBAND)],
        [(:C, s) for s in 1:n]
    )
)
# 3. the paired TOSTs, 4. the control
t_div = tost(paired(runs, :N, :O, :divisions, 1:n), DELTA_DIV)
t_sgl = tost(paired(runs, :N, :O, :singles, 1:n), delta_sgl)
t_ctl = tost(paired(runs, :C, :O, :divisions, 1:n), DELTA_DIV)
# 5. the band re-baseline (§3.3): arm N over 1:200
bd = values_(runs, :N, :divisions, 1:NBAND)
m200, s200 = mean_(bd), sd_(bd)
band = (m200 - 3.5 * s200 / 2, m200 + 3.5 * s200 / 2)
sg = values_(runs, :N, :singles, 1:NBAND)
lead = count(s -> runs[(:N, s)].leader_front == runs[(:N, s)].outer_front, 1:NBAND)
first4 = mean_(bd[1:4])
# 6. continuity with D-082
cont = Dict{String, Any}()
for arm in (:O, :N)
    rs = Vector{Any}(undef, 120)
    Threads.@threads :greedy for s in 1:120
        rs[s] = onset_run(arm, s)
    end
    on = [Float64(r.onset) for r in rs if r.onset !== nothing]
    cont[string(arm)] = Dict(
        "onset_mean" => mean_(on), "onset_sd" => sd_(on),
        "no_division_by_200" => count(r -> r.onset === nothing || r.onset > 200, rs),
        "divisions_by_300" => mean_([Float64(r.by300) for r in rs]),
    )
end
nt(x) = Dict(string(k) => v for (k, v) in pairs(x))
commit = readchomp(`git -C $HERE rev-parse HEAD`)
dirty = !isempty(readchomp(`git -C $HERE status --porcelain -- :/lib :/src`))
results = Dict(
    "provenance" => Dict(
        "commit" => commit, "dirty_lib_src" => dirty, "julia" => string(VERSION),
        "threads" => Threads.nthreads(), "host" => gethostname(),
        "cpu" => Sys.cpu_info()[1].model, "started" => string(started),
        "finished" => string(now()), "lattice" => collect(LAT), "tmax" => TMAX,
        "alg" => "SequentialCPM(; proposal = VonNeumann(1))", "capacity" => 4000,
        "design" => "docs/design/research/v05/akeeb-defaults-design-2026-12-13.md §3.2-3.3",
    ),
    "pilot" => Dict(
        "seeds" => PILOT, "sd_d_divisions" => sd_div, "sd_d_singles" => sd_sgl,
        "sigma_singles" => sigma_singles, "delta_singles" => delta_sgl,
        "n_divisions" => n_div, "n_singles" => n_sgl, "n" => n,
    ),
    "tost_divisions" => nt(t_div),
    "tost_singles" => nt(t_sgl),
    "control_pp045_divisions" => nt(t_ctl),
    "means" => Dict(
        "O_divisions" => mean_(values_(runs, :O, :divisions, 1:n)),
        "N_divisions" => mean_(values_(runs, :N, :divisions, 1:n)),
        "C_divisions" => mean_(values_(runs, :C, :divisions, 1:n)),
        "O_singles" => mean_(values_(runs, :O, :singles, 1:n)),
        "N_singles" => mean_(values_(runs, :N, :singles, 1:n)),
        "O_clocked" => mean_(values_(runs, :O, :clocked, 1:n)),
        "N_clocked" => mean_(values_(runs, :N, :clocked, 1:n)),
        "C_clocked" => mean_(values_(runs, :C, :clocked, 1:n)),
    ),
    "continuity_d082_99x60" => cont,
    "band" => Dict(
        "seeds" => NBAND, "mean" => m200, "sd" => s200, "lo" => band[1], "hi" => band[2],
        "paper_578_inside" => band[1] <= 578 <= band[2],
        "mean_seeds_1_4" => first4, "seeds_1_4_inside" => band[1] <= first4 <= band[2],
        "singles_min" => minimum(sg), "singles_max" => maximum(sg),
        "singles_150_300" => count(x -> 150 <= x <= 300, sg),
        "leader_front_is_outer" => lead,
    ),
)
open(io -> TOML.print(io, results; sorted = true), joinpath(HERE, "results.toml"), "w")
@info "done" t_div t_sgl t_ctl band m200 s200
println(
    @sprintf(
        "divisions d = %.2f (z = %.2f, %s); singles d = %.2f (z = %.2f, %s); control z = %.2f (%s)",
        t_div.mean, t_div.z, t_div.pass ? "PASS" : "FAIL", t_sgl.mean, t_sgl.z,
        t_sgl.pass ? "PASS" : "FAIL", t_ctl.z, t_ctl.pass ? "PASS (bad)" : "fails (good)"
    )
)
