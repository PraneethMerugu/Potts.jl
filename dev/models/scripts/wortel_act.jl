# # Actin-driven cell migration (the Act model)
#
# This is the script of the PottsDynamics.jl page <https://praneethmerugu.github.io/PottsDynamics.jl/dev/models/wortel_act/>.
#
# - **Packages:** `PottsDynamics`, `PottsModels`, `CairoMakie`, `Statistics`. Install: <https://praneethmerugu.github.io/PottsDynamics.jl/dev/#Quickstart>.
# - **Run it:** `julia --project=. wortel_act.jl`. Movies go to the folder `wortel_act`. To
#   see the figures too, run it in an editor or a notebook.
# - **Open it as a notebook:** `slate wortel_act.jl`, with KaimonSlate
#   (`pkg> app add KaimonSlate`).
#
# A crawling cell pushes its front forward by polymerizing actin, and the parts that have
# moved most recently push hardest. Niculescu, Textor and de Boer (2015) put this into a
# Potts model with one extra rule: every site remembers how recently its cell gained it, and
# the cell extends more easily from active sites. This feedback alone makes a cell polarize
# and crawl.
#
# The video of the paper run is on the [model page](https://praneethmerugu.github.io/PottsDynamics.jl/dev/models/wortel_act/).
#
# **Papers:** Niculescu, Textor and de Boer, "Crawling and gliding: a computational model
# for shape-driven cell migration", *PLoS Comput. Biol.* **11**, e1004280 (2015),
# doi:[10.1371/journal.pcbi.1004280](https://doi.org/10.1371/journal.pcbi.1004280); Wortel,
# Niculescu, Kolijn, Gov, de Boer and Textor, "Local actin dynamics couple speed and
# persistence in a cellular Potts model of cell migration", *Biophys. J.* **120**, 2609
# (2021), doi:[10.1016/j.bpj.2021.04.036](https://doi.org/10.1016/j.bpj.2021.04.036).
# **Constructor:** `WortelAct`. This page shows how to run the model. It does not compare
# the results with the papers' figures.
#
# ## Quickstart
#
# One cell of about 500 sites on a 200 × 200 torus, for 1000 MCS. The second run switches
# off the actin feedback (`λ_act = 0`):

using PottsDynamics, PottsModels, CairoMakie
using PottsDynamics.Layouts
using Statistics: mean

L = 200
@named crawler = WortelAct()
start = layout(Scattered(1, (22, 22); kinds = [:cell], seed = 1), crawler)
prob = PottsProblem(crawler, start, (0, 1000); seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 0:10:1000)
passive = solve(remake(prob; p = [:λ_act => 0.0]), SequentialCPM(); saveat = 0:10:1000)

## the center of the cell on the torus: a circular mean along each axis
function center(u)
    sites = findall(==(1), ownership(u))
    return map(1:2) do d
        θ = [2π * (I[d] - 1) / L for I in sites]
        mod(atan(mean(sin.(θ)), mean(cos.(θ))) * L / 2π, L)
    end
end
## the path from the start: the sum of the shortest steps across the periodic edges
function path(s)
    c = center.(s.u)
    steps = [(d = c[k + 1] .- c[k]; d .- L .* round.(d ./ L)) for k in 1:(length(c) - 1)]
    return Point2f.(cumsum([[[0.0, 0.0]]; steps]))
end
fig, ax, plt = lines(
    path(sol); label = "λ_act = 200", figure = (; size = (560, 340)),
    axis = (; xlabel = "x (sites)", ylabel = "y (sites)", aspect = DataAspect())
)
lines!(ax, path(passive); label = "λ_act = 0")
Legend(fig[1, 2], ax)
fig

# With the feedback the cell crawls away from its start. Without it, the cell stays where it
# is.
#
# ## The model at a glance
#
# Each site $x$ has an activity $\mathrm{Act}(x)$ between 0 and $\mathrm{Max_{Act}}$.
# A copy from a source site $u$ into a target site $v$ gets the extra term
#
# $$
# \Delta H_{\text{Act}} = -\frac{\lambda_{\text{Act}}}{\mathrm{Max_{Act}}}
#   \big(\mathrm{GM}(u) - \mathrm{GM}(v)\big),
# $$
#
# where $\mathrm{GM}(s)$ is the geometric mean of the activity over $s$ and its
# neighbors in the same cell (zero for the medium). Extending from an active region is
# favored, and retracting an active region is penalized.
#
# | Mechanism | In the papers | In the model |
# |:--|:--|:--|
# | Area and perimeter | constraints around 500 and 340 | `λ * (volume - V₀)^2 + λₛ * (surface - S₀)^2` |
# | Contact energy | $J$ per pair of unlike neighbors | `contacts => J[kind, neighbor_kind]` |
# | Local activity | $\mathrm{GM}(s)$ | the helper `act_mean(s)`, a `geomean` over `Moore(1; include_self = true)(s)` |
# | Push of the active front | $\Delta H_\text{Act}$ | `@drive copy => -(λ_act / max_act) * (…)` |
# | A gained site becomes active | $\mathrm{Act} = \mathrm{Max_{Act}}$ | `@on_copy act[target] ~ …` |
# | Activity fades | by 1 per MCS, down to 0 | `@after_mcs act ~ max(Pre(act) - 1, 0)` |
#
# The complete model:

@potts_model ActMigration begin
    @structural_parameters begin
        lattice = (200, 200)
        connected = false
    end
    @lattice Lattice(lattice; boundary = Periodic(), neighborhood = Moore(1))
    @neighborhoods proposal = Moore(1)
    @kinds medium cell
    @parameters begin
        λ = 50.0
        V₀ = 500.0
        λₛ = 2.0
        S₀ = 340.0
        λ_act = 200.0
        max_act = 20.0
        T = 20.0
        J[kind, kind] = [0.0 20.0; 20.0 100.0]
    end
    @variables act(site) = 0.0
    @energy begin
        cells(cell) => λ * (volume - V₀)^2 + λₛ * (surface - S₀)^2
        contacts => J[kind, neighbor_kind]
    end
    act_mean(s) = geomean(
        act[n]
            for n in Moore(1; include_self = true)(s) if owner[n] == owner[s]
    )
    @drive copy => -(λ_act / max_act) * (act_mean(source) - act_mean(target))
    @on_copy act[target] ~ ifelse(new != 0, max_act, 0.0)
    @after_mcs act ~ max(Pre(act) - 1, 0)
    if connected
        @constraint connectivity(cell; rule = ArcOrPair())
    end
    @sweep Metropolis(; temperature = T)
end

# `ActMigration` is the model that ships as `WortelAct`, under another name so that you can
# edit it. `connected = true` forbids copies that would split the cell. At high `λ_act` a
# cell can tear apart without it.
#
# ## Results
#
# The memory drives the motion. On the left is the cell on the torus, and on the right its
# activity: bright sites are new and mark the front, and dark sites are old:

activity = sol[:act]
function activity_window(i)            # 80 × 80 sites around the center of the cell
    a = [s == 1 ? x : NaN for (x, s) in zip(activity[i], ownership(sol.u[i]))]
    c = round.(Int, center(sol.u[i]))
    return circshift(a, (L ÷ 2 - c[1], L ÷ 2 - c[2]))[61:140, 61:140]
end
mkpath("wortel_act")
frame = Observable(1)
fig = Figure(size = (760, 380))
ax = Axis(fig[1, 1]; title = @lift("cell, MCS $(sol.t[$frame])"), aspect = DataAspect())
pottsplot!(ax, sol; index = frame, boundaries = false)
hidedecorations!(ax)
ax = Axis(
    fig[1, 2]; title = "activity in the cell", aspect = DataAspect(),
    backgroundcolor = :gray92
)
hm = heatmap!(
    ax, @lift(activity_window($frame)); colormap = :inferno, colorrange = (0, 20),
    nan_color = :transparent
)
hidedecorations!(ax)
Colorbar(fig[1, 3], hm; label = "Act")
record(i -> frame[] = i, fig, "wortel_act/act.mp4", eachindex(sol.t); framerate = 15)

# The net displacement after 1000 MCS, in sites, with and without the feedback:

net(s) = round(Float64(hypot(path(s)[end]...)); digits = 1)
(; feedback = net(sol), no_feedback = net(passive))

# These are single runs. Speed and persistence need many long tracks.
#
# ## Explore
#
# **Change the cell type.** The defaults are the amoeboid cell of Niculescu et al. A longer
# memory, `remake(prob; p = [:max_act => 80.0])`, gives the paper's keratocyte-like cell.
#
# **Add more cells.** `Scattered(10, (22, 22); kinds = [:cell], seed = 1)` starts ten.
#
# **Run replicates.** For statistics, solve an ensemble with different seeds: see
# Parameter scans.
#
# ## Reference
#
# Docstrings, in the REPL: `?WortelAct`.
#
# ## Details: differences from the papers and provenance
#
# ### Differences from the papers
#
# | | Niculescu et al. (2015) | Here |
# |:--|:--|:--|
# | Implementation | the Tissue Simulation Toolkit | the rules of Artistoo, the authors' later reference code (Wortel et al. 2021): activity written on copy, decay after each MCS, geometric mean over the Moore neighbors of the same cell |
# | Connectivity | used in the multicellular runs: a split is allowed when exactly two cells and no medium are on the ring | off by default; `connected = true` adds the same rule |
# | Run length | 30 000 MCS | 1000 MCS on this page; 30 000 in the video |
# | Shape of the first cell | not stated | a square: 22 × 22 on this page, 23 × 23 in the video |
#
# The lattice, temperature, contact energies, area and perimeter constraints and the Act
# parameters are the paper's amoeboid cell (Methods, Fig. 6).
#
# ### Provenance
#
# - The video is one run with seed 1. Its parameters and commit are in
#   `docs/src/assets/paper_runs/wortel_act.toml`, and its script is
#   `docs/paper_runs/wortel_act.jl`.
# - The test suite checks that `ActMigration` compiles to the same problem as `WortelAct`,
#   with and without `connected = true`.
