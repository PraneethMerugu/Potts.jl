# # Cell sorting by differential adhesion
#
# This is a short tour of the model on the PottsDynamics.jl page <https://praneethmerugu.github.io/PottsDynamics.jl/dev/published/09_cell_sorting/>.
#
# - **Packages:** `PottsDynamics`, `PottsModels`, `CairoMakie`, `Statistics`. Install: <https://praneethmerugu.github.io/PottsDynamics.jl/dev/#Quickstart>.
# - **Run it:** `julia --project=. graner_glazier.jl`. Movies go to the folder `graner_glazier`. To
#   see the figures too, run it in an editor or a notebook.
# - **Open it as a notebook:** `slate graner_glazier.jl`, with KaimonSlate
#   (`pkg> app add KaimonSlate`).
#
# Mix two kinds of embryonic cells and they sort themselves out: one kind gathers into a
# core, and the other wraps around it. Can adhesion alone explain this? Graner and Glazier
# (1992) showed that it can, with the smallest complete cellular Potts model: two kinds of
# cells, an area constraint and contact energies that depend on the kinds.
#
# The video of the paper run is on the [model gallery](https://praneethmerugu.github.io/PottsDynamics.jl/dev/models/).
#
# **Papers:** Graner and Glazier, *Phys. Rev. Lett.* **69**, 2013 (1992),
# doi:[10.1103/PhysRevLett.69.2013](https://doi.org/10.1103/PhysRevLett.69.2013) (PRL
# below); Glazier and Graner, *Phys. Rev. E* **47**, 2128 (1993),
# doi:[10.1103/PhysRevE.47.2128](https://doi.org/10.1103/PhysRevE.47.2128) (PRE below).
# **Constructor:** `GranerGlazier`. **Checked against the papers:** partly
# ([results](https://praneethmerugu.github.io/PottsDynamics.jl/dev/published/09_cell_sorting/#Does-it-match?)).
#
# ## Quickstart
#
# This run has 200 cells instead of the paper's 1000. The second run lowers the energy of
# dark–light contacts from 11 to 5, below the mean of the two like contacts (8). Unlike
# contacts then cost less than like ones on average, and the kinds mix instead of sorting:

using PottsDynamics, PottsModels, CairoMakie

σ, kinds = graner_glazier_aggregate(200; seed = 1, margin = 10)
@named sorting = GranerGlazier(; lattice = size(σ))
prob = PottsProblem(sorting, [ownership => σ, kind => kinds], (0, 1600); seed = 1)
sol = solve(prob, SequentialCPM(); saveat = 0:32:1600)

mixing = remake(prob; p = [:J => [0 16 16; 16 2 5; 16 5 14]])
mixed = solve(mixing, SequentialCPM(); saveat = 0:32:1600)

fig = Figure(size = (760, 290))
panels = (
    "start" => (sol, 1), "J(dark, light) = 11" => (sol, 51),
    "J(dark, light) = 5" => (mixed, 51),
)
for (j, (title, (s, index))) in enumerate(panels)
    ax = Axis(fig[1, j]; title, aspect = DataAspect())
    pottsplot!(ax, s; index, boundaries = false)
    hidedecorations!(ax)
end
fig

# Dark cells are blue, light cells green (yellow in the video above) and the medium dark
# gray. `remake` changes a parameter without compiling the model again. After the first
# compilation, a run takes less than 1 s.
#
# ## The model at a glance
#
# Every site $i$ of a square lattice belongs to one cell $\sigma_i$, and each cell has a
# kind $\tau$. The energy is Eq. (2) of the PRL:
#
# $$
# H = \sum_{\langle i,j \rangle} J\big(\tau(\sigma_i), \tau(\sigma_j)\big)
#   \,(1 - \delta_{\sigma_i \sigma_j})
#   + \lambda \sum_{\sigma} (a_\sigma - A)^2 .
# $$
#
# | Mechanism | In the paper | In the model |
# |:--|:--|:--|
# | Differential adhesion | $J(\tau, \tau')$ per pair of unlike neighbors, 8 neighbors | `contacts => J[kind, neighbor_kind]`, `neighborhood = Moore(1)` |
# | Cells keep their area | $\lambda (a_\sigma - A)^2$, not for the medium | `cells(dark, light) => λ * (volume - V₀)^2` |
# | Membrane fluctuations | accept with $\min(1, e^{-\Delta H/T})$ (PRE Eq. 3) | `@sweep Metropolis(; temperature = T)` |
# | Copies | from "one of the eight neighboring sites" (PRE p. 2130) | `@neighborhoods proposal = Moore(1)` |
#
# The complete model:

@potts_model CellSorting begin
    @structural_parameters begin
        lattice = (72, 72)
    end
    @lattice Lattice(lattice; boundary = Periodic(), neighborhood = Moore(1))
    @neighborhoods proposal = Moore(1)
    @kinds medium dark light
    @parameters begin
        λ = 1.0
        V₀ = 40.0
        T = 10.0
        J[medium, medium] = 0
        J[medium, dark] = 16
        J[medium, light] = 16
        J[dark, dark] = 2
        J[dark, light] = 11
        J[light, light] = 14
    end
    @energy begin
        cells(dark, light) => λ * (volume - V₀)^2
        contacts => J[kind, neighbor_kind]
    end
    @sweep Metropolis(; temperature = T)
end

# `CellSorting` is the model that ships as `GranerGlazier`, under another name so that you
# can edit it. You never write the energy change of a copy: the compiler derives
# $\Delta H$ from $H$.
#
# **Why the cells sort.** The contact energies obey the PRL's hierarchy, Eq. (3):
#
# $$
# J(d,d) < \tfrac{1}{2}\big(J(d,d) + J(l,l)\big) < J(d,l) < J(l,l) < J(d,M) = J(l,M) .
# $$
#
# With 2, 8, 11, 14 and 16, a dark–light contact costs more than the mean of the two like
# contacts, so the kinds separate. A light layer around the dark cells costs less than dark
# cells at the medium, so the light cells end up outside.
#
# ## Results against the papers
#
# The papers follow the length of each type of boundary, as a share of the total. The lines
# show our full run: 1000 cells, 10 replicates (mean ± SD). The symbols are values read from
# the two papers' figures. One paper MCS is 16 of our MCS.

using Statistics: mean, std

record_dir = pkgdir(PottsModels, "reproductions", "data", "09", "full-2026-10-05")
function record_rows(file)
    rows = split.(readlines(joinpath(record_dir, file)), '\t')
    return [Dict(zip(rows[1], row)) for row in rows[2:end]]
end
runs, checks = record_rows("timeseries.tsv"), record_rows("verdicts.tsv")
times = sort(unique(parse(Int, r["paper_mcs"]) for r in runs))
function ours(key, t)
    return [parse(Float64, r[key]) for r in runs if r["paper_mcs"] == string(t)]
end
## the papers' curves, read at 10, 100, 1000 and 10000 paper MCS
function published(name, paper)
    points = Point2f[]
    for r in checks
        m = match(Regex("^V-PRE1 $name @ (\\d+)\$"), r["target"])
        v = m === nothing ? nothing : match(Regex("$paper ([0-9.]+)"), r["paper"])
        v === nothing || push!(points, (parse(Float64, m[1]), parse(Float64, v[1])))
    end
    return points
end
fig = Figure(size = (720, 400))
ax = Axis(
    fig[1, 1]; xscale = log10, xlabel = "time (paper MCS)",
    ylabel = "share of the boundary length",
    title = "Unlike contacts are lost, like contacts grow"
)
for (key, name, color) in (
        ("F_dd", "dark–dark", :royalblue4), ("F_ll", "light–light", :goldenrod2),
        ("F_dl", "heterotypic", :firebrick),
    )
    m, s = [mean(ours(key, t)) for t in times], [std(ours(key, t)) for t in times]
    band!(ax, times, m .- s, m .+ s; color = (color, 0.25))
    label = name == "heterotypic" ? "dark–light" : name
    lines!(ax, times, m; color, linewidth = 2.5, label)
    scatter!(ax, published(name, "PRE"); color, marker = :diamond, markersize = 13)
    scatter!(ax, published(name, "PRL"); color, marker = :utriangle, markersize = 12)
end
gray(marker) = MarkerElement(; marker, color = :gray40, markersize = 12)
Legend(
    fig[1, 2],
    [
        [
            LineElement(; color, linewidth = 2.5)
                for color in (:royalblue4, :goldenrod2, :firebrick)
        ],
        [gray(:diamond), gray(:utriangle)],
    ],
    [
        ["dark–dark", "light–light", "dark–light"],
        ["PRE 1993, Fig. 13", "PRL 1992, Fig. 2"],
    ],
    ["PottsDynamics.jl", "Papers"]; framevisible = false
)
fig

# In the run of 2026-10-05, all 12 of these shares are within the tolerances that were
# fixed before the run. Two results do not match:
#
# - **The last merger is late.** After 10⁴ paper MCS the largest dark cluster holds 82 % of
#   the dark cells on average, where the PRE shows one single cluster. The PRE shows one
#   run. Of 72 runs of ours, 34 had reached one cluster (at least 90 % of the dark cells).
# - **Cells survive high temperature.** At $T = 80$ and 500 paper MCS, 8 % of our cells
#   are gone. The target read from the PRE is more than half.
#
# Some targets are not run yet. [Paper models: status](https://praneethmerugu.github.io/PottsDynamics.jl/dev/status/) has the counts and
# the open deviations.
#
# ## Explore
#
# **Measure sorting.** `ownership(u)` gives the owner of every site of a saved state `u`,
# and `cell_kinds(u)` the kind of every cell. This function counts each pair of neighboring
# sites once, through the periodic edges:

function heterotypic_share(u)
    σ, k = ownership(u), cell_kinds(u)
    nx, ny = size(σ)
    unlike = total = 0
    for y in 1:ny, x in 1:nx, (dx, dy) in ((1, 0), (0, 1), (1, 1), (1, -1))
        a, b = σ[x, y], σ[mod1(x + dx, nx), mod1(y + dy, ny)]
        a == b && continue
        total += 1
        unlike += a != 0 && b != 0 && k[a] != k[b]
    end
    return unlike / total
end

fig = Figure(size = (520, 320))
ax = Axis(
    fig[1, 1]; xscale = log10, xlabel = "time (paper MCS)",
    ylabel = "dark–light share of the boundary", xticks = [2, 5, 10, 20, 50, 100]
)
lines!(ax, sol.t[2:end] ./ 16, heterotypic_share.(sol.u[2:end]); label = "J = 11 (sorts)")
lines!(ax, sol.t[2:end] ./ 16, heterotypic_share.(mixed.u[2:end]); label = "J = 5 (mixes)")
axislegend(ax; position = :lc)
fig

# **Record a movie** of the run with Makie's `record`:

mkpath("graner_glazier")
fig, ax, plt = pottsplot(
    sol; index = 1, boundaries = false,
    figure = (; size = (400, 400)), axis = (; title = "Cell sorting, 200 cells")
)
record(fig, "graner_glazier/sorting.mp4", eachindex(sol.t); framerate = 10) do i
    plt.index = i
end

# **Change the start.** `graner_glazier_aggregate(n)` builds a round aggregate of `n` cells,
# and `graner_glazier_state()` a relaxed one of 64 cells. To paint your own, see
# layouts.
#
# ## Reference
#
# Docstrings, in the REPL: `?GranerGlazier`, `?graner_glazier_aggregate`, `?graner_glazier_state`.
#
# ## Details: differences from the papers and provenance
#
# ### Differences from the papers
#
# Every energy, parameter, neighborhood and the temperature are the papers'. The rest:
#
# | | Paper | Here |
# |:--|:--|:--|
# | Time unit | 1 MCS = 16 copy attempts per site (PRL p. 2014) | 1 MCS = 1 attempt per site; the plots convert to paper MCS |
# | Run length | to $10^4$ paper MCS | 100 paper MCS for the runs on this page; $10^4$ in the video; $2 \cdot 10^4$ in the full run |
# | Cells | about 1000 | 200 for the runs on this page; 1000 in the video and the full run |
# | Starting aggregate | relaxed as one kind for 400 paper MCS before the kinds are assigned (PRE §II D3) | Voronoi cells of mean area 40, not relaxed, on this page and in the full run; relaxed by the PRE recipe in the video |
# | Shares of dark and light cells | not stated | equal |
# | Boundary | not stated | periodic, with a medium margin of 10 sites on this page and 60 in the video and the full run |
# | Measurement | on a copy annealed for 2 paper MCS at $T = 0$ (PRE p. 2134) | the same in the full run; on the raw states for the runs on this page |
# | Target area per kind | one value, except the cavity run (PRE Fig. 28) | one `V₀`; a per-kind table `V₀[kind]` gives the cavity run's targets |
#
# ### Provenance
#
# - The figure reads the record `lib/PottsModels/reproductions/data/09/full-2026-10-05`.
#   Its `verdicts.tsv` lists every check with its tolerance. The run at $T = 80$ is the
#   record `vpre7-2026-10-07` in the same folder, and the 72 runs are in `p6-1g-2026-10-06`.
# - The video is one run with seed 1. Its parameters, machine and commit are in
#   `docs/src/assets/paper_runs/graner_glazier.toml`, and its script is
#   `docs/paper_runs/graner_glazier.jl`. Each frame is a copy annealed for 2 paper MCS at
#   $T = 0$, as in the PRE's figures.
# - The test suite checks that `CellSorting` compiles to the same problem as
#   `GranerGlazier`.
