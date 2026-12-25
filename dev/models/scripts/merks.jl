# # Blood vessel networks from chemotaxis
#
# This is a short tour of the model on the PottsDynamics.jl page <https://praneethmerugu.github.io/PottsDynamics.jl/dev/published/01_merks/>.
#
# - **Packages:** `PottsDynamics`, `PottsModels`, `CairoMakie`, `Statistics`. Install: <https://praneethmerugu.github.io/PottsDynamics.jl/dev/#Quickstart>.
# - **Run it:** `julia --project=. merks.jl`. Movies go to the folder `merks`. To
#   see the figures too, run it in an editor or a notebook.
# - **Open it as a notebook:** `slate merks.jl`, with KaimonSlate
#   (`pkg> app add KaimonSlate`).
#
# Endothelial cells spread on Matrigel organize themselves into a polygonal network of
# cords, the first step of blood-vessel formation (vasculogenesis). The cells secrete a
# chemoattractant and climb its gradient, but in a model that pull alone gathers round cells
# into islands. Merks and coworkers found two ways to get a network instead: **long cells**
# (2006), and **chemotaxis that stops where cells touch** (2008).
#
# The video of the paper run is on the [model gallery](https://praneethmerugu.github.io/PottsDynamics.jl/dev/models/).
#
# **Papers:** Merks, Brodsky, Goligorsky, Newman and Glazier, *Dev. Biol.* **289**, 44
# (2006), doi:[10.1016/j.ydbio.2005.10.003](https://doi.org/10.1016/j.ydbio.2005.10.003);
# Merks, Perryn, Shirinifard and Glazier, *PLoS Comput. Biol.* **4**, e1000163 (2008),
# doi:[10.1371/journal.pcbi.1000163](https://doi.org/10.1371/journal.pcbi.1000163).
# **Constructors:** `Merks2006`, `Merks2008`. **Checked against the papers:** yes, with
# open points ([results](https://praneethmerugu.github.io/PottsDynamics.jl/dev/published/01_merks/#Does-it-match?)).
#
# ## Quickstart
#
# This run has 100 cells on a 200 × 200 lattice, at the paper's cell density, for 5 h (600
# MCS of 30 s). The second run switches off the length constraint, so the cells stay round:

using PottsDynamics, PottsModels, CairoMakie
using PottsDynamics.Layouts

dims = (200, 200)
@named vessels = Merks2006(; lattice = dims)
start = layout(merks2006_layout(; lattice = dims, n = 100, seed = 1), dims)
prob = PottsProblem(
    vessels, start, (0, 600); seed = 1, field_solver = ExplicitEuler(substeps = 15)
)
long = solve(prob, SequentialCPM(); saveat = 0:10:600)
round_cells = solve(remake(prob; p = [:λ_L => 0.0]), SequentialCPM(); saveat = 0:10:600)

fig = Figure(size = (760, 400))
runs = ("long cells (λ_L = 5)" => long, "round cells (λ_L = 0)" => round_cells)
for (j, (title, s)) in enumerate(runs)
    ax = Axis(fig[1, j]; title, aspect = DataAspect())
    pottsplot!(ax, s; index = length(s.t), color = :cell, boundaries = false)
    hidedecorations!(ax)
end
fig

# Each cell has its own color, and the thin frame is the border. Long cells join into
# cords, and round cells gather into islands. After the first compilation, a run takes about
# 3 s.
#
# ## The model at a glance
#
# The energy is Eq. (1) of the 2006 paper plus the length constraint of Eq. (4). The
# chemoattractant $c$ obeys Eq. (6):
#
# $$
# H = \sum_{\langle i,j \rangle} J\big(\tau(\sigma_i), \tau(\sigma_j)\big)
#   \,(1 - \delta_{\sigma_i \sigma_j})
#   + \lambda \sum_\sigma (a_\sigma - A)^2 + \lambda_L \sum_\sigma (l_\sigma - L)^2 ,
# $$
# $$
# \frac{\partial c}{\partial t} = D \nabla^2 c + \alpha\,[\text{cell}]
#   - \varepsilon\,c\,[\text{matrix}] .
# $$
#
# | Mechanism | In the 2006 paper | In the model |
# |:--|:--|:--|
# | Adhesion | $J(\tau, \tau')$, 8 neighbors (Eq. 1) | `contacts => J[kind, neighbor_kind]` |
# | Cell area and cell length | $\lambda (a - A)^2$, $\lambda_L (l - L)^2$ (Eqs. 1, 4, 5) | `λ * (volume - A)^2 + λ_L * (major_length - L)^2` |
# | Secretion, diffusion, decay | Eq. (6) | the `PDESystem` that `@fields` couples |
# | Chemotaxis | $\Delta H = \chi\,(c(x) - c(x'))$ for a copy from $x$ to $x'$ (Eq. 2) | `@drive copy => -χ * (c[target] - c[source])`, with saturation `s` |
# | Cells stay in one piece | a penalty $E_0$ on copies that split a cell (p. 49) | `@drive connectivity(…; penalty = E₀)` |
# | Edge of the dish | frozen border cells, $J(c, B) = 100$ | `border[frozen]`, and `c = 0` on it |
#
# The chemoattractant is a ModelingToolkit `PDESystem`. It reads three 0/1 fields: `cell`,
# `ecm` (the matrix) and `frame` (the border):

module MerksField
    using PottsDynamics.ModelingToolkitBase: PDESystem, Differential, @variables,
        @parameters, t_nounits as t
    using PottsDynamics.LatticePDE: laplacian, masked, step_index, lattice_domain
    const Dt = Differential(t)
    @parameters x y
    @variables c(..) cell(..)::Bool [input = true] ecm(..)::Bool [input = true] frame(
        ..
    )::Bool [input = true]
    const C = c(t, x, y)

    # the same equation, held at `c = 0` on the border sites after every substep
    function merks2006(lattice)
        @parameters Dc = 0.75 α = 5.4e-3 ε = 5.4e-3
        eq = Dt(C) ~ Dc * laplacian(C) + α * cell(t, x, y) - ε * C * ecm(t, x, y)
        return PDESystem(
            [eq], [c(0, x, y) ~ 0.0, C ~ masked(frame(t, x, y), 0.0)],
            lattice_domain(t, (x, y), lattice),
            [t, x, y], [C, cell(t, x, y), ecm(t, x, y), frame(t, x, y)], [Dc, α, ε];
            name = :merks_field
        )
    end
end

# The model couples the field and binds its inputs to the kinds:

@potts_model VesselNetwork begin
    @structural_parameters begin
        lattice = (500, 500)
        rule = :soft
    end
    @kinds medium endothelial border[frozen]
    @parameters begin
        T = 50.0
        λ = 50.0
        A = 100.0
        λ_L = 5.0
        L = 50.0
        E₀ = 5000.0
        χcM = 1000.0
        χcc = 1000.0
        s = 0.0
    end
    @lattice Lattice(lattice; boundary = Closed(), neighborhood = Moore(1))
    @fields c = MerksField.merks2006(lattice) (
        MerksField.cell => kind == endothelial, MerksField.ecm => kind == medium,
        MerksField.frame => kind == border,
    )
    @parameters J[kind, kind] = [0.0 20.0 0.0; 20.0 40.0 100.0; 0.0 100.0 0.0]
    @neighborhoods proposal = Moore(1)
    @energy begin
        cells(endothelial) => λ * (volume - A)^2 + λ_L * (major_length - L)^2
        contacts => J[kind, neighbor_kind]
    end
    @drive copy =>
        -ifelse((old == 0) | (new == 0), χcM, χcc) *
        (c[target] / (1 + s * c[target]) - c[source] / (1 + s * c[source]))
    if rule === :soft
        @drive connectivity(endothelial; rule = ArcOrPair(), penalty = E₀)
    else
        @constraint connectivity(endothelial; rule = ArcOrPair())
    end
    @schedule fields, sweep
    @sweep Metropolis(; temperature = T)
end

# `VesselNetwork` is the source of `Merks2006` under another name, so that you can edit it.
# `rule = :hard` forbids copies that split a cell instead of penalizing them. The listing
# leaves out the check of this argument: `Merks2006` rejects any other value, but
# `VesselNetwork` treats it as `:hard`.
#
# ## Contact inhibition: `Merks2008`
#
# The 2008 paper drops the length constraint. Chemotaxis acts only where a cell touches the
# matrix (`χcc = 0`), and a compact cluster then grows sprouts. With `χcc = 500`, equal to
# `χcM`, the cluster stays compact:

@named sprout = Merks2008()
cluster = layout(merks2008_sprout_layout(; seed = 1), (202, 202))
prob08 = PottsProblem(
    sprout, cluster, (0, 600); seed = 1, field_solver = ExplicitEuler(substeps = 15)
)
inhibited = solve(prob08, SequentialCPM(); saveat = 0:10:600)
uninhibited = solve(
    remake(prob08; p = [:χcc => 500.0]), SequentialCPM(); saveat = 0:10:600
)

fig = Figure(size = (760, 400))
runs = (
    "contact-inhibited (χcc = 0)" => inhibited, "uninhibited (χcc = 500)" => uninhibited,
)
for (j, (title, s)) in enumerate(runs)
    ax = Axis(fig[1, j]; title, aspect = DataAspect())
    pottsplot!(ax, s; index = length(s.t), color = :cell, boundaries = false)
    hidedecorations!(ax)
end
fig

# Both runs start from one cluster of 128 cells and run for 600 MCS. The field is off for
# the first 100, as in the authors' code.
#
# ## Results against the papers
#
# The full run has 590 simulations at the papers' lattice sizes, with 5 or 10 replicates per
# point. Gray bands are the papers' values with the tolerance that was fixed before the run.
# *Compactness* is the area of the cells over the area of their convex hull: near 1 for a
# round cluster, low for a branched one.

record_dir = pkgdir(PottsModels, "reproductions", "data", "01", "full-2026-10-08")
function record_rows(file)
    rows = split.(readlines(joinpath(record_dir, file)), '\t')
    return [Dict(zip(rows[1], row)) for row in rows[2:end]]
end
checks, sweeps = record_rows("verdicts.tsv"), record_rows("points.tsv")
## networks out of 10 replicates, for the checks of one result
function networks(result)
    return [
        parse(Int, first(split(r["ours"], '/')))
            for r in checks if r["row"] == result && occursin("networks", r["check"])
    ]
end
function paper_band!(ax, x, low, high)
    return poly!(ax, Rect2f(x[1], low, x[2] - x[1], high - low); color = (:gray60, 0.4))
end
fig = Figure(size = (860, 600), fontsize = 13)
ax = Axis(
    fig[1, 1]; title = "Long cells form networks (2006, Fig. 6)",
    xlabel = "target cell length (µm)", ylabel = "networks in 10 runs, 48 h",
    xticks = (1:5, string.(20:20:100)), limits = (0.4, 5.6, 0, 10.8)
)
foreach(k -> paper_band!(ax, (k - 0.45, k + 0.45), (k <= 2 ? (0, 2) : (8, 10))...), 1:5)
barplot!(ax, 1:5, networks("V-E5"); color = :royalblue4, width = 0.5)
ax = Axis(
    fig[1, 2]; title = "Stronger adhesion keeps the network (2006, Fig. 7)",
    xlabel = "cell–cell contact energy J (low J: strong adhesion)",
    xticks = (1:3, ["20", "5", "1"]), limits = (0.4, 3.6, 0, 10.8)
)
foreach(k -> paper_band!(ax, (k - 0.45, k + 0.45), 8, 10), 1:3)
barplot!(ax, 1:3, networks("V-E6"); color = :royalblue4, width = 0.5)
function sweep!(ax, result, pattern; color, label)
    rows = [
        (match(pattern, r["point"]), r)
            for r in sweeps if r["row"] == result && occursin(pattern, r["point"])
    ]
    x = [parse(Float64, m[1]) for (m, _) in rows]
    y = [parse(Float64, r["mean_C_N"]) for (_, r) in rows]
    s = [parse(Float64, r["std_C_N"]) for (_, r) in rows]
    errorbars!(ax, x, y, s; color, whiskerwidth = 6)
    return scatterlines!(ax, x, y; color, label)
end
ax = Axis(
    fig[2, 1]; title = "Contact inhibition makes sprouts (2008, Fig. 5)",
    xlabel = "chemotaxis at cell–cell / cell–matrix contacts",
    ylabel = "compactness", limits = (nothing, (0, 1.05))
)
paper_band!(ax, (0.0, 0.4), 0.28, 0.42)
paper_band!(ax, (0.7, 1.0), 0.83, 0.97)
sweep!(ax, "V-C3", r"^ratio ([0-9.]+)$"; color = :royalblue4, label = "")
ax = Axis(
    fig[2, 2]; title = "Weak adhesion makes a compact cluster (2008, Fig. 7)",
    xlabel = "cell–cell contact energy J", limits = (nothing, (0, 1.05))
)
inhibited_points = ((20, 0.3), (40, 0.4), (80, 0.85))
uninhibited_points = ((0, 0.35), (15, 0.83), (20, 0.83), (40, 0.83))
for (x, y) in (inhibited_points..., uninhibited_points...)
    paper_band!(ax, (x - 2, x + 2), y - 0.1, y + 0.1)
end
sweep!(
    ax, "V-C4", r"^J_cc ([0-9.]+), CI true$"; color = :royalblue4,
    label = "contact-inhibited"
)
sweep!(
    ax, "V-C4", r"^J_cc ([0-9.]+), CI false$"; color = :darkorange3, label = "uninhibited"
)
axislegend(ax; position = :rb)
fig

# In the run of 2026-10-08, all 37 checks pass. One of them, the displacement ratio of the
# 2008 paper's Fig. 6E, failed at first. It passes since we measure from MCS 0, as the paper
# does; its band did not change. Two points are open:
#
# - **One curve lies high.** A second run compares 2008 figures point by point, with
#   narrower bands. There, 27 of 29 checks pass. The uninhibited curve of Fig. 7 (bottom
#   right) levels off near 0.92, where the paper's curve is near 0.83. The paper's own Figs.
#   8 and 9 give 0.92 at the same parameters.
# - **The target length has two values.** The 2006 text says "about 100 µm" (`L = 50`, used
#   here). The authors' parameter files have `L = 60`.
#
# Ten more targets are parked, because their set-up or analysis is not published.
# [Paper models: status](https://praneethmerugu.github.io/PottsDynamics.jl/dev/status/) lists all of this.
#
# ## Explore
#
# **Read the field and the cell shapes.** `sol[:c]` is the chemoattractant at every saved
# time, and `sol[:major_length]` the length of every cell:

using Statistics: mean

cells = findall(==(:endothelial), start[2].second)        # leave out the border cell
mean_length(s) = [mean(l[cells]) for l in s[:major_length]]
fig = Figure(size = (760, 340))
ax = Axis(fig[1, 1]; title = "chemoattractant, long cells, 5 h", aspect = DataAspect())
heatmap!(ax, long[:c][end])
hidedecorations!(ax)
ax = Axis(fig[1, 2]; xlabel = "time (h)", ylabel = "mean cell length (µm)")
lines!(ax, long.t ./ 120, 2 .* mean_length(long); label = "λ_L = 5")
lines!(ax, round_cells.t ./ 120, 2 .* mean_length(round_cells); label = "λ_L = 0")
axislegend(ax; position = :rc)
fig

# **Record movies** of the two mechanisms with Makie's `record`:

mkpath("merks")
function movie(file, s, title)
    fig, ax, plt = pottsplot(
        s; index = 1, color = :cell, boundaries = false,
        figure = (; size = (400, 400)), axis = (; title)
    )
    return record(i -> plt.index = i, fig, file, eachindex(s.t); framerate = 15)
end
movie("merks/network.mp4", long, "Merks2006, long cells")
movie("merks/sprouts.mp4", inhibited, "Merks2008, contact-inhibited")

# **Go to the paper's size.** `Merks2006()` and `merks2006_layout()` default to it: 282
# cells on 500 × 500. The paper's 48 h are 5760 MCS.
#
# ## Reference
#
# Docstrings, in the REPL: `?Merks2006`, `?merks2006_layout`, `?merks_layout`, `?Merks2008`, `?merks2008_sprout_layout`, `?merks2008_denovo_layout`.
#
# ## Details: parameters, the 2008 model, the simplified variant and provenance
#
# ### Parameters and units
#
# One site is 2 µm and one MCS is 30 s. In these units the 2006 model has $T = 50$,
# $\lambda = 50$, $A = 100$, $\lambda_L = 5$, $L = 50$, $\chi = 1000$,
# $D = 0.75$, $\alpha = \varepsilon = 5.4 \cdot 10^{-3}$, $J(c, M) = 20$ and
# $J(c, c) = 40$. The field takes 15 explicit substeps of 2 s before each sweep. The
# values of $\lambda$, $A$, $\lambda_L$ and $E_0$ are not in the 2006 paper. They
# come from the authors' 2008 code.
#
# ### Differences from the papers
#
# | | Paper | Here |
# |:--|:--|:--|
# | Lattice and run length (2006) | 500 × 500, 282 cells, 50 h | the same in the video; 200 × 200, 100 cells and 5 h for the runs on this page |
# | Shape of the first cells (2006) | not stated | squares of 10 × 10 sites |
# | Target length (2006) | "about 100 µm"; the parameter files have $L = 60$ | $L = 50$ (pass `L = 60.0` for the files' value) |
# | Connectivity penalty (2006) | above 2000 | $E_0 = 5000$ |
# | Field step (2006) | the authors' code splits the operators | one explicit Euler step for all terms |
#
# ### The 2008 model
#
# `Merks2008` also changes these parts: contacts and copies over 20 neighbors
# (`NeighborOrder(4)`), a border two sites thick, smaller cells ($A = 50$,
# $\lambda = 25$), $\chi(c, M) = 500$ and $\alpha = \varepsilon = 0.03$. The option
# `mode = :extension_only` applies chemotaxis to extensions only (Eq. 4 of the paper).
# `merks2008_denovo_layout()` gives the dispersed start of the paper's Fig. 2. Time counts
# from the authors' loop counter, which includes the 100 MCS without a field.
#
# ### A simplified variant: `MerksVasculogenesis`
#
# `MerksVasculogenesis` is an older and shorter form of the 2006 model. For a comparison
# with the papers, use `Merks2006` or `Merks2008`. The variant differs in these points:
#
# - copies that split a cell are forbidden, not penalized;
# - there is no border cell, and the field has zero flux at the edge;
# - the field steps after the sweep, and is clipped at 0;
# - one switch, `contact_inhibited = true`, limits chemotaxis to extensions into the matrix.
#   It keeps the 2006 cell size and 8 neighbors.
#
# Its whole definition:

using PottsDynamics.Fields: PDESystem, Differential, @variables, @parameters, laplacian,
    lattice_domain

function chemoattractant(lattice)
    t = PottsDynamics.t
    @parameters x y Dc = 0.75 σc = 5.4e-3 δc = 5.4e-3
    @variables c(..) cell(..)::Bool [input = true] ecm(..)::Bool [input = true]
    C = c(t, x, y)
    eq = Differential(t)(C) ~ Dc * laplacian(C) + σc * cell(t, x, y) - δc * C * ecm(t, x, y)
    return PDESystem(
        [eq], [c(0, x, y) ~ 0.0], lattice_domain(t, (x, y), lattice), [t, x, y],
        [C, cell(t, x, y), ecm(t, x, y)], [Dc, σc, δc]; name = :merks_field
    )
end

@potts_model Vasculogenesis begin
    @structural_parameters begin
        lattice = (500, 500)
        contact_inhibited = false
    end
    @lattice Lattice(lattice; boundary = Closed(), neighborhood = Moore(1))
    @neighborhoods proposal = Moore(1)
    @kinds medium endothelial
    @parameters begin
        λ = 50.0
        V₀ = 100.0
        λ_L = 5.0
        L = 50.0
        χ = 1000.0
    end
    @fields c = chemoattractant(lattice) (
        :cell => kind == endothelial, :ecm => kind == medium,
    )
    @parameters begin
        T = 50.0
        J[kind, kind] = [0.0 20.0; 20.0 40.0]
    end
    @energy begin
        cells(endothelial) => λ * (volume - V₀)^2 + λ_L * (major_length - L)^2
        contacts => J[kind, neighbor_kind]
    end
    if contact_inhibited
        @drive copy =>
            ifelse(
            (old == 0) && (kind[new] == endothelial), -χ * (c[target] - c[source]),
            0.0
        )
    else
        @drive copy => -χ * (c[target] - c[source])
    end
    @constraint connectivity(endothelial)
    @sweep Metropolis(; temperature = T)
end

# It runs in the same way, from its own start:

@named simple = Vasculogenesis(; lattice = dims)
simple_prob = PottsProblem(
    simple, merks_state(; lattice = dims, region = (133, 133), n = 45), (0, 600); seed = 1,
    field_solver = ExplicitEuler(substeps = 15, lower_bound = 0.0)
)
simple_sol = solve(simple_prob, SequentialCPM(); save_everystep = false)
count(>(0), volumes(simple_sol.u[end]))         # the number of cells

# Docstrings, in the REPL: `?MerksVasculogenesis`, `?merks_state`.
#
# ### Provenance
#
# - The figure reads the record `lib/PottsModels/reproductions/data/01/full-2026-10-08`.
#   Its `verdicts.tsv` lists every check with its tolerance. Two target values (one point
#   each of Figs. 7 and 8 of 2008) were read again from the paper after the run; both checks
#   passed before and after. The point-by-point run is the record `full-01b-2026-10-09` in
#   the same folder.
# - The video is one run with seed 1. Its parameters, machine and commit are in
#   `docs/src/assets/paper_runs/merks_vasculogenesis.toml`, and its script is
#   `docs/paper_runs/merks_vasculogenesis.jl`.
# - The listings of `MerksField` and `VesselNetwork` are cut from
#   `lib/PottsModels/src/merks.jl` when this page is built. The test suite checks that
#   `Vasculogenesis` compiles to the same problem as `MerksVasculogenesis`.
