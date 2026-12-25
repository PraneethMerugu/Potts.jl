# # Leader–follower tumor invasion
#
# This is a short tour of the model on the PottsDynamics.jl page <https://praneethmerugu.github.io/PottsDynamics.jl/dev/published/10_akeeb/>.
#
# - **Packages:** `PottsDynamics`, `PottsModels`, `CairoMakie`, `Statistics`. Install: <https://praneethmerugu.github.io/PottsDynamics.jl/dev/#Quickstart>.
# - **Run it:** `julia --project=. akeeb.jl`. Movies go to the folder `akeeb`. To
#   see the figures too, run it in an editor or a notebook.
# - **Open it as a notebook:** `slate akeeb.jl`, with KaimonSlate
#   (`pkg> app add KaimonSlate`).
#
# Tumors invade the tissue around them as single cells, as fingers, or as detached clusters.
# In many carcinomas a minority of *leader* cells follows cues in the matrix and pulls a
# majority of *follower* cells behind it. Akeeb, Marcus and Jiang (2026) ask what decides
# the pattern. Two things do: how strongly leaders and followers adhere, and how strongly
# leaders follow the cue. Proliferation has almost no effect.
#
# The video of the paper run is on the [model gallery](https://praneethmerugu.github.io/PottsDynamics.jl/dev/models/).
#
# **Paper:** Akeeb, Marcus and Jiang, "Clusters, fingers, and singles: A mechanical
# landscape of tumor invasion", *PLoS Comput. Biol.* **22**, e1014747 (2026),
# doi:[10.1371/journal.pcbi.1014747](https://doi.org/10.1371/journal.pcbi.1014747).
# **Constructor:** `AkeebInvasion`. **Checked against the paper:** yes, with one deviation
# ([results](https://praneethmerugu.github.io/PottsDynamics.jl/dev/published/10_akeeb/#Does-it-match?)).
#
# ## Quickstart
#
# This is the paper's own size and run length: 500 × 300 sites and about 1550 cells, for 701
# MCS. The second run makes leaders and followers adhere more strongly (a contact energy of
# −2 instead of 2) and weakens the cue:

using PottsDynamics, PottsModels, CairoMakie

@named invasion = AkeebInvasion()
start = akeeb_state()
prob = PottsProblem(invasion, start, (0, 701); seed = 1, capacity = 4000)
sol = solve(prob, SequentialCPM(); saveat = [0; 1:10:701])

cohesive = remake(prob; p = [:J => akeeb_contacts(-2.0), :μ => 15.0])
bulk = solve(cohesive, SequentialCPM(); saveat = [0; 1:10:701])

look = (;
    colormap = [:leader => :red3, :follower => :forestgreen], medium_color = :white,
)
fig = Figure(size = (760, 270))
runs = ("weak adhesion, strong cue" => sol, "strong adhesion, weaker cue" => bulk)
for (j, (title, s)) in enumerate(runs)
    ax = Axis(fig[1, j]; title, aspect = DataAspect())
    pottsplot!(ax, s; index = length(s.t), look..., boundaries = false)
    hidedecorations!(ax)
end
fig

# Leaders are red and followers green. On the left, leaders escape alone and in clusters. On
# the right, the front moves as one mass with fingers. After the first compilation, a run
# takes about 2 s.
#
# ## The model at a glance
#
# The paper's energy, Eq. (1), has a target volume $V_{T,\sigma}$ for each cell and a cue
# $c(x)$ that leader cells (LC) climb:
#
# $$
# H = \sum_{\langle i,j \rangle} J\big(\tau(\sigma_i), \tau(\sigma_j)\big)
#   \,(1 - \delta_{\sigma_i \sigma_j})
#   + \sum_\sigma \lambda_V (V_\sigma - V_{T,\sigma})^2
#   - \sum_x \lambda\, c(x)\, \delta_{\sigma(x), \text{LC}} .
# $$
#
# | Mechanism | In the paper | In the model |
# |:--|:--|:--|
# | Differential adhesion | $J(\tau, \tau')$ (Table 1); $J_{LF}$ is scanned from −5 to 5 | `contacts => J[kind, neighbor_kind]`; `akeeb_contacts(J_LF)` |
# | Cell volume | $\lambda_V (V - V_T)^2$ | `cells => λᵥ * (volume - V_target)^2` |
# | Leaders climb the cue | $\lambda\,c(x)$, $c = y - 1$ | `@drive copy => … -μ * (cue[target] - cue[source])` if a leader gains or loses the site |
# | Followers grow | 0.015 per MCS up to 20 | `@after_mcs V_target ~ …` |
# | Followers divide | after a random time, at volume 20 | `@divide cells(follower) when = …, along = RandomPlane()` |
# | Proliferating share $PP$ | 0 to 1 | the parameter `pp`, drawn once per cell in the default of `clock` |
# | Cells stay whole and alive | in the authors' code | `@constraint connectivity(…)`, `@constraint no_extinction` |
#
# The complete model:

@potts_model LeaderFollowerInvasion begin
    @structural_parameters begin
        lattice = (500, 300)
    end
    @lattice Lattice(lattice; boundary = (Periodic(), Closed()), neighborhood = Moore(1))
    @neighborhoods proposal = VonNeumann(1)
    @kinds medium leader follower
    @parameters begin
        λᵥ = 2.0
        μ = 24.0
        T = 10.0
        V_max = 20.0
        clock_min = 75.0
        clock_spread = 50.0
        pp = 0.5
        J[medium, medium] = 0.0
        J[medium, leader] = 2.0
        J[medium, follower] = 10.0
        J[leader, leader] = 16.0
        J[leader, follower] = 2.0
        J[follower, follower] = 5.0
    end
    @variables begin
        V_target(cell) = 10.0
        clock(cell) = ifelse(kind == follower, ifelse(rand() <= pp, rand(0:74), -1.0), -1.0)
        rate(cell) = ifelse(kind == follower, 0.015, 0.0)
        cue(site) = position[2] - 1.0
    end
    @energy begin
        cells => λᵥ * (volume - V_target)^2
        contacts => J[kind, neighbor_kind]
    end
    @drive copy => ifelse(
        (kind[new] == leader) || (kind[old] == leader), -μ *
            (cue[target] - cue[source]), 0.0
    )
    @constraint connectivity(leader, follower)
    @constraint no_extinction
    @after_mcs begin
        V_target ~ ifelse(Pre(V_target) < V_max, Pre(V_target) + rate, Pre(V_target))
        clock ~ ifelse(Pre(clock) >= 0, Pre(clock) + 1, Pre(clock))
    end
    @divide cells(follower) when = (clock >= 0) && (volume > V_max) &&
        (clock > clock_min + clock_spread * rand()),
        along = RandomPlane(), V_target => Halve(), clock => 0.0
    @sweep Metropolis(; temperature = T)
end

# `LeaderFollowerInvasion` is the model that ships as `AkeebInvasion`, under another name so
# that you can edit it. Three parts go beyond contact and volume energies:
#
# - **Variables.** `V_target(cell)` and `clock(cell)` have one value per cell, and
#   `cue(site)` one per site. Their defaults are evaluated when the problem is built.
#   `rand()` is then drawn once per cell.
# - **Growth.** `@after_mcs` runs after every MCS. `Pre(x)` is the value before the update.
# - **Division.** A follower with a running clock divides when it is large and old enough.
#   `Halve()` shares the target volume between the daughters.
#
# ## Results against the paper
#
# The figure compares our full run with the authors' released data at MCS 700. The first
# four panels are nine parameter points with 10 runs each (mean ± SD). The last panel is the
# whole sweep of 13 310 runs.

using Statistics: mean, std

record_dir = pkgdir(PottsModels, "reproductions", "data", "10", "full-2026-10-07")
function record_rows(file)
    rows = split.(readlines(joinpath(record_dir, file)), '\t')
    return [Dict(zip(rows[1], row)) for row in rows[2:end]]
end
runs, checks = record_rows("timeseries.tsv"), record_rows("verdicts.tsv")
sweep = record_rows("verdicts_sweep.tsv")
points = ["P$k" for k in 1:9]
names9 = [
    "multimodal", "multimodal,\nstronger cue", "multimodal,\nweak adhesion",
    "bulk", "single cell", "no invasion", "no division", "no cue", "all divide",
]
function ours(point, measure)
    return [
        parse(Float64, r[measure])
            for r in runs if r["point"] == point && r["paper_mcs"] == "700"
    ]
end
## mean ± SD of the authors' 10 runs, as the record's verdict table quotes them
function authors(point, measure)
    r = only(r for r in checks if endswith(r["target"], " $point $measure"))
    return parse.(Float64, match(r"^([0-9.]+) ± ([0-9.]+)", r["paper"]).captures)
end
fig = Figure(size = (900, 640))
for (j, (measure, title)) in enumerate(
        (
            "invasive" => "Area behind the main front (sites)",
            "infiltrative" => "Area behind the farthest cell (sites)",
            "singles" => "Single leader cells",
            "clusters" => "Detached clusters with a follower",
        )
    )
    ax = Axis(
        fig[(j - 1) ÷ 2 + 1, (j - 1) % 2 + 1]; title, xticks = (1:9, names9),
        xticklabelrotation = π / 4, xticklabelsize = 11
    )
    theirs = [authors(p, measure) for p in points]
    x = (1:9) .- 0.13
    errorbars!(ax, x, first.(theirs), last.(theirs); color = :gray50)
    scatter!(ax, x, first.(theirs); color = :gray50, marker = :diamond, markersize = 12)
    mine = [ours(p, measure) for p in points]
    x = (1:9) .+ 0.13
    errorbars!(ax, x, mean.(mine), std.(mine); color = :royalblue4)
    scatter!(ax, x, mean.(mine); color = :royalblue4, markersize = 10)
end
## the share of each invasion mode over the whole sweep, in percent
modes = ["No invasion", "Single-cell", "Bulk", "Multimodal"]
shares = map(modes) do mode
    r = only(r for r in sweep if r["target"] == "V-A6 $mode fraction")
    parse.(
        Float64,
        (match(r"A ([0-9.]+) %", r["paper"])[1], match(r"^([0-9.]+) %", r["ours"])[1])
    )
end
ax = Axis(
    fig[3, 1:2]; title = "Share of each invasion mode over the whole sweep (%)",
    xticks = (1:4, lowercase.(modes)), height = 110
)
barplot!(
    ax, repeat(1:4; inner = 2), collect(Iterators.flatten(shares));
    dodge = repeat(1:2, 4), color = repeat([:gray50, :royalblue4], 4)
)
Legend(
    fig[4, 1:2],
    [
        MarkerElement(; marker = :diamond, color = :gray50, markersize = 12),
        MarkerElement(; marker = :circle, color = :royalblue4, markersize = 12),
    ],
    ["authors", "PottsDynamics.jl"]; orientation = :horizontal, framevisible = false
)
fig

# In the run of 2026-10-07, the mode shares agree within 0.2 percentage points. All six
# measures of the front agree at eight of the nine points. The exception is "no invasion":
# our invasive area there is 2642 ± 392 sites, against 2155 ± 261. Over all values of
# $PP$, which should not matter there, both sides have 110 runs and agree within 5 %.
#
# The rule that sorts a run into a mode is our reading of the authors' notebooks, because
# the paper does not state it. The clocks are now drawn in another way than in this record,
# with the same distribution. [Paper models: status](https://praneethmerugu.github.io/PottsDynamics.jl/dev/status/) lists the open
# points.
#
# ## Explore
#
# **Measure a front** as the authors' analysis code does: the areas behind the front, the
# fingers, single leaders, detached cells and clusters that contain a follower:

akeeb_observables(sol.u[end])


akeeb_observables(bulk.u[end])

# **Follow the two kinds.** Leaders move ahead of the followers:

using Statistics: mean

function mean_height(u, k)
    σ, kinds = ownership(u), cell_kinds(u)
    return mean(I[2] for I in CartesianIndices(σ) if σ[I] > 0 && kinds[σ[I]] == k)
end
fig = Figure(size = (520, 320))
ax = Axis(fig[1, 1]; xlabel = "MCS", ylabel = "mean height (sites)")
lines!(ax, sol.t, mean_height.(sol.u, 1); label = "leaders", color = :red3)
lines!(ax, sol.t, mean_height.(sol.u, 2); label = "followers", color = :forestgreen)
axislegend(ax; position = :lt)
fig

# **Record a movie** with Makie's `record`:

mkpath("akeeb")
fig, ax, plt = pottsplot(
    sol; index = 1, look..., boundaries = false,
    figure = (; size = (640, 420)), axis = (; title = "Leader–follower invasion")
)
record(fig, "akeeb/invasion.mp4", eachindex(sol.t); framerate = 15) do i
    plt.index = i
end

# **Scan the landscape.** `remake` takes any adhesion, cue strength and proliferating share:
# `p = [:J => akeeb_contacts(5.0), :μ => 3.0, :pp => 0.3]` is a single-cell point.
#
# **Build the start yourself.** The slab is two layout layers: a tiling of 3 × 3 followers,
# and one-site leaders inserted until they are a quarter of all cells. This is what
# `akeeb_layout()` returns:

using PottsDynamics.Layouts

slab = overlay(
    Tiling((3, 3); region = (1:500, 1:21), kinds = [:follower], partial = :clip),
    InsertUntil(
        :leader; into = [:follower], fraction = 1 // 4, seed = 0x05cd2609, misses = :count,
        region = (2:500, 2:20), splits = :allow
    )
)
last.(layout(slab, (500, 300))) == last.(layout(akeeb_layout(), (500, 300)))

# ## Reference
#
# Docstrings, in the REPL: `?AkeebInvasion`, `?akeeb_state`, `?akeeb_layout`, `?akeeb_contacts`, `?akeeb_observables`.
#
# ## Details: differences from the paper and provenance
#
# ### Differences from the paper
#
# The model follows the authors' CompuCell3D code where it differs from the text. The
# paper's numbers come from that code.
#
# | | Paper text | Here (the authors' code) |
# |:--|:--|:--|
# | Leader cue | a potential $-\lambda \sum_x c(x)$ over leader sites (Eq. 1) | CompuCell3D's chemotaxis per copy, $-\mu\,(c(\text{target}) - c(\text{source}))$ when a leader gains or loses the site |
# | Leaders at the start | 25 % of the followers "reassigned" (p. 5) | one-site leaders inserted into followers; draws that miss are counted, so about 382 are painted for 390 counted |
# | Division time | one draw from $U(25, 125)$ MCS per cycle (p. 6) | a new test every MCS: clock $> 75 + 50\,U$ |
# | Neighborhoods | not stated | contacts over 8 neighbors, copies from 4 (CompuCell3D orders 2 and 1) |
# | $y$ boundary | not stated | a closed wall (the CompuCell3D default) |
# | Connectivity | not mentioned | every cell kept in one piece (CompuCell3D `Connectivity`) |
# | Time | 700 MCS (701 CompuCell3D steps) | 701 MCS; the authors' MCS $t$ is our state after $t + 1$ |
#
# The lattice, temperature, contact energies, volume constraint, growth rate and division
# size are the paper's (Table 1). `splits = :allow` in the layout silences a warning: two
# leaders inside one follower can cut it in two, as in the authors' slab.
#
# ### Provenance
#
# - The figure reads the record `lib/PottsModels/reproductions/data/10/full-2026-10-07`.
#   Its `verdicts.tsv` and `verdicts_sweep.tsv` list every check with its tolerance, and its
#   `README.md` describes the change of the clocks.
# - The video is one run with seed 1. Its parameters, machine and commit are in
#   `docs/src/assets/paper_runs/akeeb_invasion.toml`, and its script is
#   `docs/paper_runs/akeeb_invasion.jl`.
# - The test suite checks that `LeaderFollowerInvasion` compiles to the same problem as
#   `AkeebInvasion`.
