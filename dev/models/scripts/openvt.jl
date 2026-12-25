# # A growing cell monolayer (OpenVT)
#
# This is the script of the PottsDynamics.jl page <https://praneethmerugu.github.io/PottsDynamics.jl/dev/models/openvt/>.
#
# - **Packages:** `PottsDynamics`, `PottsModels`, `CairoMakie`. Install: <https://praneethmerugu.github.io/PottsDynamics.jl/dev/#Quickstart>.
# - **Run it:** `julia --project=. openvt.jl`. Movies go to the folder `openvt`. To
#   see the figures too, run it in an editor or a notebook.
# - **Open it as a notebook:** `slate openvt.jl`, with KaimonSlate
#   (`pkg> app add KaimonSlate`).
#
# One cell on a dish grows and divides, its daughters do the same, and a colony spreads.
# Where cells are crowded they stop growing: this is contact inhibition. The OpenVT project
# (Open Virtual Tissues) uses this colony as a benchmark. Every simulation framework
# implements the same growth, division and inhibition rules, and the colonies are compared.
#
# The video of the paper run is on the [model page](https://praneethmerugu.github.io/PottsDynamics.jl/dev/models/openvt/).
#
# **Source:** the OpenVT consortium, *Reference Model for the Simulation of a Growing Tissue
# Monolayer with Contact Inhibition*, manuscript in preparation; its Table S1 fixes the
# parameters. **Constructor:** `OpenVTReferenceMonolayer`. This page shows how to run the
# model. It does not compare the results with the manuscript's.
#
# ## Quickstart
#
# One cell grows for five cell cycles of 775 MCS. The second run adds contact inhibition: a
# cell grows only while its area is at least 90 % of its target (`β = 0.9`):

using PottsDynamics, PottsModels, CairoMakie

dims = (160, 160)
@named monolayer = OpenVTReferenceMonolayer(; lattice = dims)
start = openvt_reference_state(; lattice = dims)
prob = PottsProblem(monolayer, start, (0, 5 * 775); seed = 1, capacity = 512)
free = solve(prob, SequentialCPM(); saveat = 0:25:(5 * 775))
inhibited = solve(
    remake(prob; p = [:β => 0.9]), SequentialCPM(); saveat = 0:25:(5 * 775)
)

number(s) = [count(>(0), v) for v in s[:volume]]
fig = Figure(size = (760, 290))
runs = ("free growth" => free, "contact-inhibited (β = 0.9)" => inhibited)
for (j, (title, s)) in enumerate(runs)
    ax = Axis(fig[1, j]; title, aspect = DataAspect())
    pottsplot!(ax, s; index = length(s.t), color = :cell, boundaries = false)
    hidedecorations!(ax)
end
ax = Axis(fig[1, 3]; xlabel = "cell cycles", ylabel = "cells", yscale = log2)
lines!(ax, free.t ./ 775, number(free); label = "free")
lines!(ax, inhibited.t ./ 775, number(inhibited); label = "inhibited")
lines!(ax, free.t ./ 775, 2 .^ (free.t ./ 775); color = :gray50, linestyle = :dash)
axislegend(ax; position = :lt)
fig

# The dashed line doubles once per cycle. After the first compilation, a run takes about
# 2 s.
#
# ## The model at a glance
#
# Each cell has a reference area $A^*_i$. The energy is
#
# $$
# H = \sum_{\langle i,j \rangle} J(\tau_i, \tau_j)\,(1 - \delta_{\sigma_i \sigma_j})
#   + \lambda \sum_i (A_i - A^*_i)^2 .
# $$
#
# | Mechanism | In the manuscript | In the model |
# |:--|:--|:--|
# | Area constraint | $\lambda (A_i - A^*_i)^2$ | `cells(cell) => λ * (volume - A_star)^2` |
# | No net adhesion | $J_{cc} = 20$, $J_{cM} = 10$ | `contacts => J[kind, neighbor_kind]` |
# | Growth | $A^*_i$ gains $\alpha = 50/775$ per MCS | `@after_mcs … A_star ~ …` |
# | Inhibition by area (type 1) | grow only while $A_i/A^*_i \ge \beta$ | `volume / Pre(A_star) >= β` |
# | Inhibition by contact (type 2) | grow only while the free share of the surface $f_i \ge \gamma$ | `f >= γ`, with `f` counted over `contacts` |
# | Division | at area $X_i A^*(0)$, $X_i \sim N(2, 0.4)$, along a random plane | `@divide cells(cell) when = volume >= X * A₀` |
# | Daughters | each gets half of $A^*$ and draws its own $X$ | `A_star => Halve()`, `X => randn(μ_X, σ_X; …)` |
#
# The complete model:

@potts_model Monolayer begin
    @structural_parameters begin
        lattice = (1400, 1400)
    end
    @kinds medium cell
    @parameters begin
        A₀ = 50.0
        λ = 2.0
        T = 20.0
        α = 50 / 775
        μ_X = 2.0
        σ_X = 0.4
        β = 0.0
        γ = 0.0
        J[kind, kind] = [0.0 10.0; 10.0 20.0]
    end
    @variables begin
        A_star(cell) = A₀
        X(cell) = 0.0                  # 0: not drawn yet (drawn at the first MCS)
        f(cell) = 1.0
    end
    @lattice Lattice(lattice; boundary = Closed(), neighborhood = Moore(1))
    @neighborhoods proposal = Moore(1)
    @energy begin
        cells(cell) => λ * (volume - A_star)^2
        contacts => J[kind, neighbor_kind]
    end
    @before_mcs X ~ ifelse(Pre(X) > 0, Pre(X), randn(μ_X, σ_X; lower_bound = 0.0))
    @after_mcs begin
        f ~ ifelse(
            count(true for _ in contacts) > 0,
            count(neighbor_kind == medium for _ in contacts) /
                count(true for _ in contacts),
            1.0
        )
        A_star ~
            ifelse((volume / Pre(A_star) >= β) && (f >= γ), Pre(A_star) + α, Pre(A_star))
    end
    @divide cells(cell) when = volume >= X * A₀, along = RandomPlane(), A_star => Halve(),
        X => randn(μ_X, σ_X; lower_bound = 0.0)
    @sweep Metropolis(; temperature = T)
end

# `Monolayer` is the source of `OpenVTReferenceMonolayer` under another name, so that you
# can edit it. `f` counts the contacts of a cell with the medium, over all its contacts with
# others. A draw of `X` at or below 0 is made again (`lower_bound = 0.0`).
#
# ## Results
#
# The benchmark describes each colony by its outline: the mean radius `r`, the roughness `w`
# and the ratios `C_rel` (perimeter over that of a circle of equal area) and `w_rel`
# (`w / r`). `openvt_metrics` computes them from the cell centers, in units of the first
# cell's radius:

using PottsModels.Analysis: concave_hull

snapshot = PottsModels.openvt_snapshot(free.u[end])
metrics = openvt_metrics(snapshot.x, snapshot.y, ones(Int, length(snapshot.x)))


outline = concave_hull(zip(snapshot.x, snapshot.y); concavity = 1.5)
fig = Figure(size = (400, 400))
ax = Axis(fig[1, 1]; aspect = DataAspect(), xlabel = "x / R", ylabel = "y / R")
scatter!(ax, snapshot.x, snapshot.y; markersize = 6, color = :gray50)
lines!(ax, Point2f.([outline; outline[1:1]]); color = :firebrick)
fig

# ## Explore
#
# **Stop a run** at a number of cells, or when a cell comes near the edge. The benchmark
# stops at 10⁴ cells, on a lattice of 1400 × 1400 (the constructor's default):

guards = CallbackSet(
    PottsModels.edge_guard(5; terminate = true), PottsModels.stop_at_cells(20)
)
stopped = solve(prob, SequentialCPM(); save_everystep = false, callback = guards)
(; stopped.retcode, cells = count(>(0), volumes(stopped.u[end])))

# **Write the benchmark's files.** `openvt_frame` gives one row per cell (center, inhibition
# code, number of neighbors), and `write_openvt` writes it:

rows = PottsModels.openvt_frame(inhibited.u[end]; beta = 0.9, gamma = 0.0)
file = IOBuffer()
write_openvt(file, :O1, rows)
print(join(first(split(String(take!(file)), '\n'), 4), '\n'))

# **Record a movie** with Makie's `record`:

mkpath("openvt")
fig, ax, plt = pottsplot(
    free; index = 1, color = :cell, boundaries = false,
    figure = (; size = (440, 440)), axis = (; title = "Free growth, five cycles")
)
record(fig, "openvt/colony.mp4", eachindex(free.t); framerate = 15) do i
    plt.index = i
end

# The growth tutorial explains growth and division step by step.
#
# ## Reference
#
# Docstrings, in the REPL: `?OpenVTReferenceMonolayer`, `?openvt_reference_state`, `?openvt_metrics`, `?openvt_metrics_line`, `?openvt_neighbor_histogram`, `?openvt_inhibition_code`, `?openvt_inhibition_fractions`, `?write_openvt`, `?read_openvt`, `?openvt_filename`.
#
# ## Details: the 2024 variant, the colony metrics and provenance
#
# ### The 2024 variant: `OpenVTGrowingMonolayer`
#
# Before the manuscript fixed Table S1, the benchmark used the parameters of its Artistoo
# implementation (2024). `OpenVTGrowingMonolayer` keeps that set. It is lighter, and the
# growth tutorial and the workshop use it. For the benchmark, use
# `OpenVTReferenceMonolayer`.
#
# | | `OpenVTGrowingMonolayer` (2024) | `OpenVTReferenceMonolayer` (Table S1) |
# |:--|:--|:--|
# | $J_{cc}$ / $J_{cM}$ | 20 / 20 | 20 / 10 |
# | $\lambda$, $A^*(0)$ | 20, 25 | 2, 50 |
# | Growth | $A_0/\tau$ per MCS, $\tau = 84$ | 50/775 per MCS |
# | Division size | exactly $2A_0$ (the Artistoo file: $N(2, 0.4) \cdot A_0$) | $X_i A^*(0)$, $X_i \sim N(2, 0.4)$ |
# | Daughters' target | reset to $A_0$ | half the mother's $A^*$ |
# | Contact inhibition | type 1 | types 1 and 2 |
# | First cell | a 5 × 5 square | a disc of 52 sites |
# | Lattice | 400 × 400 (the Artistoo file: 1100 × 1100) | 1400 × 1400 |
#
# Its whole definition:

@potts_model GrowingMonolayer begin
    @structural_parameters begin
        lattice = (400, 400)
    end
    @lattice Lattice(lattice; boundary = Closed(), neighborhood = Moore(1))
    @neighborhoods proposal = Moore(1)
    @kinds medium cell
    @parameters begin
        A₀ = 25.0
        λ = 20.0
        τ = 84.0
        β = 0.0
        T = 20.0
        J[kind, kind] = [0.0 20.0; 20.0 20.0]
    end
    @variables V_target(cell) = A₀
    @energy begin
        cells(cell) => λ * (volume - V_target)^2
        contacts => J[kind, neighbor_kind]
    end
    @after_mcs V_target ~
        ifelse(volume >= β * Pre(V_target), Pre(V_target) + A₀ / τ, Pre(V_target))
    @divide cells(cell) when = volume >= 2A₀, along = RandomPlane(), V_target => A₀
    @sweep Metropolis(; temperature = T)
end

# It runs in the same way, from its own start. Eight doubling times:

@named light = GrowingMonolayer(; lattice = (200, 200))
light_prob = PottsProblem(
    light, openvt_monolayer_state(; lattice = (200, 200)), (0, 8 * 84); seed = 1,
    capacity = 1024
)
light_sol = solve(light_prob, SequentialCPM(); save_everystep = false)
count(>(0), volumes(light_sol.u[end]))         # the number of cells

# There are fewer than $2^8 = 256$ cells, because a cell's area lags behind its growing
# target.
#
# Docstrings, in the REPL: `?OpenVTGrowingMonolayer`, `?openvt_monolayer_state`.
#
# ### The colony metrics
#
# `openvt_metrics` is a port of the consortium's `metrics.cpp`. The outline is a concave
# hull of the cell centers (`PottsModels.Analysis.concave_hull`). On purpose, the port
# differs from the C++ program in two cases where that program's outline depends on
# accidents of the input: centers in line with the start point of the hull, and candidates
# next to nearly parallel edges. `openvt_metrics_line` prints the program's output line.
#
# ### Provenance
#
# - The video is one run with seed 15001, without contact inhibition. Its parameters,
#   machine and commit are in `docs/src/assets/paper_runs/openvt_monolayer.toml`, and its
#   script is `docs/paper_runs/openvt_monolayer.jl`.
# - The listing of `Monolayer` is cut from `lib/PottsModels/src/openvt_reference.jl` when
#   this page is built. The test suite checks that `GrowingMonolayer` compiles to the same
#   problem as `OpenVTGrowingMonolayer`.
# - An earlier comparison with the manuscript was removed with its records, and is not
#   rerun. It did not pass all its checks: see [Paper models: status](https://praneethmerugu.github.io/PottsDynamics.jl/dev/status/).
