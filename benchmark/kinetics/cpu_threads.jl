#     julia --project=benchmark -t <threads> benchmark/kinetics/cpu_threads.jl [<nmcs>]
# CheckerboardCPM on the CPU: MCS per second of SequentialCPM and of the checkerboard at
# this process's thread count, on Graner–Glazier tiles in 2D and cubes in 3D. Run it with
# `-t 1` and with more threads: the ratio of the checkerboard columns is the gain from
# threads by lattice size.
using CorePotts, Printf
include(joinpath(@__DIR__, "..", "models.jl"))
const NMCS = parse(Int, get(ARGS, 1, "20"))

function cubes(L, a)
    σ = zeros(Int32, L, L, L)
    c = 0
    for i in 1:a:(L - a + 1), j in 1:a:(L - a + 1), k in 1:a:(L - a + 1)
        σ[i:(i + a - 2), j:(j + a - 2), k:(k + a - 2)] .= (c += 1)
    end
    return σ, Int32[isodd(i) ? 1 : 2 for i in 1:c]
end
function problem3(L)
    s = cubes(L, 5)
    return PottsProblem(
        GRANER, initial_state(s...), Lattice((L, L, L)), (0, NMCS),
        merge(graner_params(), (; V0 = 64.0)); contact = Moore(1), seed = 5
    )
end

function rate(prob, alg)
    integ = init(prob, alg; save_start = false, save_end = false, save_everystep = false)
    step!(integ)
    step!(integ)                             # compile, warm
    t = @elapsed for _ in 1:NMCS
        step!(integ)
    end
    return NMCS / t, integ
end

println("threads = $(Threads.nthreads())")
@printf(
    "%-14s %9s %8s %10s %10s\n", "case", "sites", "blocks", "seq", "cb"
)
for (label, prob) in [
        ("2D 144²", graner_problem(; scale = 2)), ("2D 288²", graner_problem(; scale = 4)),
        ("2D 576²", graner_problem(; scale = 8)),
        ("2D 1152²", graner_problem(; scale = 16)),
        ("3D 40³", problem3(40)), ("3D 80³", problem3(80)), ("3D 160³", problem3(160)),
    ]
    s, _ = rate(prob, SequentialCPM(; proposal = Moore(1)))
    c, integ = rate(prob, CheckerboardCPM(; proposal = Moore(1)))
    nb = CorePotts.nblocks(integ.cache.layout)
    @printf(
        "%-14s %9d %8d %10.1f %10.1f\n", label, length(prob.u0.ownership), nb, s, c
    )
end
