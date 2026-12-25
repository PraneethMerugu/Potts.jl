# # Shear flow of a two-dimensional foam
#
# This is a short tour of the model on the PottsDynamics.jl page <https://praneethmerugu.github.io/PottsDynamics.jl/dev/published/04_foam/>.
#
# - **Packages:** `PottsDynamics`, `PottsModels`, `CairoMakie`. Install: <https://praneethmerugu.github.io/PottsDynamics.jl/dev/#Quickstart>.
# - **Run it:** `julia --project=. foam.jl`. Movies go to the folder `foam`. To
#   see the figures too, run it in an editor or a notebook.
# - **Open it as a notebook:** `slate foam.jl`, with KaimonSlate
#   (`pkg> app add KaimonSlate`).
#
# A dry foam is a packing of gas bubbles separated by thin walls, and it behaves both as a
# solid and as a liquid. Under slow shear it first stores energy in its walls, like an
# elastic solid. Then bubbles swap neighbors (T1 events), often several at once, the stored
# energy drops, and the foam flows. Jiang and coworkers (1999) modeled this with one Potts
# cell per bubble.
#
# **Paper:** Jiang, Swart, Saxena, Asipauskas and Glazier, "Hysteresis and avalanches in
# two-dimensional foam rheology simulations", *Phys. Rev. E* **59**, 5819 (1999),
# doi:[10.1103/PhysRevE.59.5819](https://doi.org/10.1103/PhysRevE.59.5819).
# **Constructor:** `ShearedFoam`. **Checked against the paper:** provisional, most checks
# fail ([results](https://praneethmerugu.github.io/PottsDynamics.jl/dev/published/04_foam/#Does-it-match?)).
#
# ## Quickstart
#
# The foam has 48 bubbles of 16 × 16 sites. It starts as a brick wall, is shaken for 10 MCS
# at `T = 3`, and relaxes for 300 MCS at almost zero temperature. Then the top and bottom
# rows are pushed in opposite directions for 4000 MCS. The push (`γ0 = 36`) is stronger than
# the paper's, so that bubbles swap neighbors within a short run:

using PottsDynamics, PottsModels, CairoMakie

dims = (128, 96)
@named foam = ShearedFoam(; lattice = dims, ytop = 96.0, ymid = 48.5)
start = sheared_foam_state(; lattice = dims)
prob = PottsProblem(foam, start, (0, 10); seed = 1)

## solve from the bubbles of the state `u`, with other parameters
function go_on(u, mcs; p = [], saveat = mcs)
    u0 = [ownership => Array(ownership(u)); start[2:3]]
    next = remake(prob; u0, p, tspan = (0, mcs))
    return solve(next, SequentialCPM(; skip_interior = true); saveat)
end
shaken = go_on(prob.u0, 10; p = [:T => 3.0])
relaxed = go_on(shaken.u[end], 300)
sheared = go_on(relaxed.u[end], 4000; p = [:γ0 => 36.0], saveat = 0:20:4000)

fig = Figure(size = (760, 230))
for (j, index) in enumerate((1, 101, 201))
    ax = Axis(fig[1, j]; title = "$(Int(sheared.t[index])) MCS", aspect = DataAspect())
    pottsplot!(ax, sheared; index, color = :cell, boundaries = false)
    hidedecorations!(ax)
end
fig

# `skip_interior = true` proposes copies only at the walls between bubbles, as the paper
# does. After the first compilation, the sheared run takes about 1 s.
#
# ## The model at a glance
#
# The energy is Eq. (1) of the paper: a wall energy for every pair of neighboring sites in
# different bubbles, and an area constraint for every bubble. Shear adds a bias to each copy
# in proportion to its step along $x$:
#
# $$
# H = \sum_{\langle i,j \rangle} J\,(1 - \delta_{\sigma_i \sigma_j})
#   + \Gamma \sum_\sigma (a_\sigma - A_\sigma)^2 ,
# \qquad
# \Delta H_\text{shear} = G(t)\,\gamma(y)\,(x_\text{target} - x_\text{source}) .
# $$
#
# | Mechanism | In the paper | In the model |
# |:--|:--|:--|
# | Wall energy | $J$ over 20 neighbors | `contacts => J`, `neighborhood = NeighborOrder(4)` |
# | Gas keeps its volume | $\Gamma (a - A)^2$ | `cells(bubble) => Γ * (volume - A)^2` |
# | Shear at the boundary | $\gamma = \pm\gamma_0$ on the top and bottom rows (Eq. 6) | `γ0`, with `bulk = 0` |
# | Shear in the bulk | $\gamma$ linear in $y$, rate $\beta$ (Eq. 7) | `β`, with `bulk = 1` |
# | Steady or periodic shear | $G = 1$ or $\sin \omega t$ | `periodic = 0` or `1`, and `ω` |
# | No thermal noise | $T = 0$ | `T = 1.0e-6` |
#
# The complete model:

@potts_model Foam begin
    @structural_parameters begin
        lattice = (256, 256)                       # sites (p.5822)
    end
    @kinds medium bubble                           # dry foam: no site is medium
    @parameters begin
        J = 3.0                                    # wall energy per unlike pair (p.5823)
        # area constraint (p.5823); Γ = 0 coarsens
        Γ = 1.0
        T = 1.0e-6                                 # T → 0⁺
        γ0 = 0.0                                   # boundary shear amplitude (Eq. 6)
        β = 0.0                                    # bulk shear rate (Eq. 7)
        bulk = 0.0                                 # 1: Eq. 7, else Eq. 6
        periodic = 0.0                             # 1: G = sin(ω mcs), else G = 1
        ω = 2π / 4000
        ytop = 256.0                               # the top row, L_y
        ymid = 128.5                               # the mid-plane, (L_y + 1)/2
    end
    @variables begin
        A(cell) = 256.0                            # target area, 16² (p.5823)
    end
    # x periodic, y closed walls (no wall cells, A-2)
    @lattice Lattice(
        lattice; boundary = (Periodic(), Closed()),
        neighborhood = NeighborOrder(4)
    )
    @neighborhoods proposal = NeighborOrder(4)
    @energy begin
        contacts => J
        cells(bubble) => Γ * (volume - A)^2
    end
    # γ > 0 biases copies towards −x: the top row moves +x and the bottom −x (Figs. 2, 4, 5)
    @drive copy =>
        ifelse(periodic > 0.5, sin(ω * mcs), 1.0) *
        ifelse(
        bulk > 0.5, -β * (position[target][2] - ymid),
        γ0 * (
            ifelse(position[target][2] < 1.5, 1.0, 0.0) -
                ifelse(position[target][2] > ytop - 0.5, 1.0, 0.0)
        )
    ) *
        direction[1]
    @sweep Metropolis(; temperature = T)
end

# `Foam` is the source of `ShearedFoam` under another name, so that you can edit it. A dry
# foam has no site in the medium. `direction[1]` is the step of the copy along $x$.
#
# ## Results against the paper
#
# The stored energy is the length of the walls, relative to the start. It rises while the
# foam deforms and drops when bubbles swap neighbors:

using PottsModels.Analysis: stored_energy, cell_graph, t1_events

lattice = Lattice(dims; boundary = (Periodic(), Closed()))
walls = [Array(ownership(u)) for u in sheared.u]
energy = [stored_energy(σ, lattice) for σ in walls]
graphs = [cell_graph(σ, lattice) for σ in walls]
swaps = [t1_events(graphs[i], graphs[i + 1]; unit = :t1) for i in 1:(length(graphs) - 1)]

fig = Figure(size = (760, 280))
ax = Axis(fig[1, 1]; xlabel = "MCS", ylabel = "stored energy / start")
lines!(ax, sheared.t, energy ./ energy[1])
ax = Axis(fig[1, 2]; xlabel = "MCS", ylabel = "T1 events so far")
lines!(ax, sheared.t, [0; cumsum(swaps)])
fig

# This run shows the mechanism, not the paper's numbers. The comparison with the paper is
# provisional. In the full run of 2026-10-09, 18 of 42 checks pass and 24 fail. All 4
# control runs behave as they must. The largest known cause is the shear term, with about 9
# of the failures. The paper's formula leaves its exact form open, and ours pins the foam at
# low shear rates, so that no bubbles swap there.
#
# Use this model to study how a Potts foam yields. Do not use it yet for the paper's
# avalanche statistics. [Paper models: status](https://praneethmerugu.github.io/PottsDynamics.jl/dev/status/) lists the failed checks.
#
# ## Explore
#
# **Shear the whole foam** instead of its boundary, with a bias that grows with the distance
# from the mid-plane. The rate (`β = 0.2`) is again above the paper's (at most 0.05):

bulk = go_on(relaxed.u[end], 1500; p = [:β => 0.2, :bulk => 1.0], saveat = 0:20:1500)

# **Record movies** that show the lattice only:

mkpath("foam")
function movie(file, s)
    fig, ax, plt = pottsplot(
        s; index = 1, color = :cell, boundaries = false,
        figure = (; size = 4 .* dims, figure_padding = 0),
        axis = (; limits = (0, dims[1], 0, dims[2]), titlevisible = false)
    )
    hidedecorations!(ax)
    hidespines!(ax)
    return record(i -> plt.index = i, fig, file, eachindex(s.t); framerate = 20)
end
movie("foam/boundary_shear.mp4", sheared)
movie("foam/bulk_shear.mp4", bulk)

# **Let the foam coarsen.** With `Γ = 0` gas moves between bubbles, and small bubbles
# vanish.
#
# ## Reference
#
# Docstrings, in the REPL: `?ShearedFoam`, `?sheared_foam_state`.
#
# ## Details: differences from the paper and provenance
#
# ### Differences from the paper
#
# | | Paper | Here |
# |:--|:--|:--|
# | Shear term (Eq. 2) | uses the position $x_i$; read literally, the bias grows with $x$ | uses the step $x_\text{target} - x_\text{source}$, with a calibrated scale: our $\gamma$ is 2.50 times the paper's |
# | Temperature | $T = 0$ | $T = 10^{-6}$: ties are accepted, uphill copies are not |
# | Copies | a boundary site and an unlike neighbor | a boundary site and any of its 20 neighbors, so one paper MCS is 3.45 of our MCS |
# | Boundary along $y$ | not stated | closed, without wall cells |
# | Runs on this page | not applicable | 128 × 96 sites, and a shear above the paper's |
#
# ### Provenance
#
# - The counts come from the record `lib/PottsModels/reproductions/data/04/full-2026-10-09`:
#   10 ordered and 30 disordered foams, and 5 replicates of every shear run. Its
#   `verdicts.tsv` lists every check with its band, and `deviations.tsv` the suspected cause
#   of each failure.
# - The listing of `Foam` is cut from `lib/PottsModels/src/foam.jl` when this page is built.
