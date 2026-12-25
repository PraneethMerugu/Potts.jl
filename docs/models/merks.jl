# # [Blood vessel networks from chemotaxis](@id model-merks)
#
# Endothelial cells spread on Matrigel organize themselves into a polygonal network of
# cords, the first step of blood-vessel formation (vasculogenesis). The cells secrete a
# chemoattractant and climb its gradient, but in a model that pull alone gathers round cells
# into islands. Merks and coworkers found two ways to get a network instead: **long cells**
# (2006), and **chemotaxis that stops where cells touch** (2008).
#
# <<paper_run>>
#
# **Papers:** Merks, Brodsky, Goligorsky, Newman and Glazier, *Dev. Biol.* **289**, 44
# (2006), doi:[10.1016/j.ydbio.2005.10.003](https://doi.org/10.1016/j.ydbio.2005.10.003);
# Merks, Perryn, Shirinifard and Glazier, *PLoS Comput. Biol.* **4**, e1000163 (2008),
# doi:[10.1371/journal.pcbi.1000163](https://doi.org/10.1371/journal.pcbi.1000163).
# **Constructors:** `Merks2006`, `Merks2008`. **Checked against the papers:** yes, with
# open points ([results](#Results-against-the-papers)).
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
# chemoattractant ``c`` obeys Eq. (6):
#
# ```math
# H = \sum_{\langle i,j \rangle} J\big(\tau(\sigma_i), \tau(\sigma_j)\big)
#   \,(1 - \delta_{\sigma_i \sigma_j})
#   + \lambda \sum_\sigma (a_\sigma - A)^2 + \lambda_L \sum_\sigma (l_\sigma - L)^2 ,
# ```
# ```math
# \frac{\partial c}{\partial t} = D \nabla^2 c + \alpha\,[\text{cell}]
#   - \varepsilon\,c\,[\text{matrix}] .
# ```
#
# | Mechanism | In the 2006 paper | In the model |
# |:--|:--|:--|
# | Adhesion | ``J(\tau, \tau')``, 8 neighbors (Eq. 1) | `contacts => J[kind, neighbor_kind]` |
# | Cell area and cell length | ``\lambda (a - A)^2``, ``\lambda_L (l - L)^2`` (Eqs. 1, 4, 5) | `λ * (volume - A)^2 + λ_L * (major_length - L)^2` |
# | Secretion, diffusion, decay | Eq. (6) | the `PDESystem` that `@fields` couples |
# | Chemotaxis | ``\Delta H = \chi\,(c(x) - c(x'))`` for a copy from ``x`` to ``x'`` (Eq. 2) | `@drive copy => -χ * (c[target] - c[source])`, with saturation `s` |
# | Cells stay in one piece | a penalty ``E_0`` on copies that split a cell (p. 49) | `@drive connectivity(…; penalty = E₀)` |
# | Edge of the dish | frozen border cells, ``J(c, B) = 100`` | `border[frozen]`, and `c = 0` on it |
#
# The chemoattractant is a ModelingToolkit `PDESystem`. It reads three 0/1 fields: `cell`,
# `ecm` (the matrix) and `frame` (the border):

# <<shipped merks MerksField.merks2006>>

# The model couples the field and binds its inputs to the kinds:

# <<shipped merks Merks2006 as VesselNetwork>>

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

# <<figure>>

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
# [Paper models: status](@ref paper-status) lists all of this.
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

mkpath("merks") #hide
function movie(file, s, title)
    fig, ax, plt = pottsplot(
        s; index = 1, color = :cell, boundaries = false,
        figure = (; size = (400, 400)), axis = (; title)
    )
    return record(i -> plt.index = i, fig, file, eachindex(s.t); framerate = 15)
end
movie("merks/network.mp4", long, "Merks2006, long cells")
movie("merks/sprouts.mp4", inhibited, "Merks2008, contact-inhibited")
nothing #hide

# ```@raw html
# <video src="network.mp4" controls autoplay loop muted playsinline width="380"></video>
# <video src="sprouts.mp4" controls autoplay loop muted playsinline width="380"></video>
# ```
#
# **Go to the paper's size.** `Merks2006()` and `merks2006_layout()` default to it: 282
# cells on 500 × 500. The paper's 48 h are 5760 MCS.
#
# <<download>>
#
# ## Reference
#
# ```@docs
# Merks2006
# merks2006_layout
# merks_layout
# Merks2008
# merks2008_sprout_layout
# merks2008_denovo_layout
# ```
#
# ```@raw html
# <details><summary>Details: parameters, the 2008 model, the simplified variant and provenance</summary>
# ```
#
# ### Parameters and units
#
# One site is 2 µm and one MCS is 30 s. In these units the 2006 model has ``T = 50``,
# ``\lambda = 50``, ``A = 100``, ``\lambda_L = 5``, ``L = 50``, ``\chi = 1000``,
# ``D = 0.75``, ``\alpha = \varepsilon = 5.4 \cdot 10^{-3}``, ``J(c, M) = 20`` and
# ``J(c, c) = 40``. The field takes 15 explicit substeps of 2 s before each sweep. The
# values of ``\lambda``, ``A``, ``\lambda_L`` and ``E_0`` are not in the 2006 paper. They
# come from the authors' 2008 code.
#
# ### Differences from the papers
#
# | | Paper | Here |
# |:--|:--|:--|
# | Lattice and run length (2006) | 500 × 500, 282 cells, 50 h | the same in the video; 200 × 200, 100 cells and 5 h for the runs on this page |
# | Shape of the first cells (2006) | not stated | squares of 10 × 10 sites |
# | Target length (2006) | "about 100 µm"; the parameter files have ``L = 60`` | ``L = 50`` (pass `L = 60.0` for the files' value) |
# | Connectivity penalty (2006) | above 2000 | ``E_0 = 5000`` |
# | Field step (2006) | the authors' code splits the operators | one explicit Euler step for all terms |
#
# ### The 2008 model
#
# `Merks2008` also changes these parts: contacts and copies over 20 neighbors
# (`NeighborOrder(4)`), a border two sites thick, smaller cells (``A = 50``,
# ``\lambda = 25``), ``\chi(c, M) = 500`` and ``\alpha = \varepsilon = 0.03``. The option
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

# <<model>>

# It runs in the same way, from its own start:

@named simple = Vasculogenesis(; lattice = dims)
simple_prob = PottsProblem(
    simple, merks_state(; lattice = dims, region = (133, 133), n = 45), (0, 600); seed = 1,
    field_solver = ExplicitEuler(substeps = 15, lower_bound = 0.0)
)
simple_sol = solve(simple_prob, SequentialCPM(); save_everystep = false)
count(>(0), volumes(simple_sol.u[end]))         # the number of cells

# ```@docs
# MerksVasculogenesis
# merks_state
# ```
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
#
# ```@raw html
# </details>
# ```
