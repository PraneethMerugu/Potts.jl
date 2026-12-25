# # A crawling cell and its nucleus
#
# This is the script of the PottsDynamics.jl page <https://praneethmerugu.github.io/PottsDynamics.jl/dev/models/fortuna/>.
#
# - **Packages:** `PottsDynamics`, `PottsModels`, `CairoMakie`. Install: <https://praneethmerugu.github.io/PottsDynamics.jl/dev/#Quickstart>.
# - **Run it:** `julia --project=. fortuna.jl`. Movies go to the folder `fortuna`. To
#   see the figures too, run it in an editor or a notebook.
# - **Open it as a notebook:** `slate fortuna.jl`, with KaimonSlate
#   (`pkg> app add KaimonSlate`).
#
# A crawling cell pushes a thin sheet of actin, the lamellipodium, out over the substrate,
# and the nucleus follows. Fortuna and coworkers (2020) built such a cell in 3D from three
# compartments: a cytoplasm, a nucleus and a lamellipodium. The lamellipodium makes F-actin
# where it touches the substrate, and F-actin helps it to extend. From this loop alone the
# cell breaks its symmetry and crawls.
#
# **Paper:** Fortuna, Perrone, Krug, Susin, Belmonte, Thomas, Glazier and de Almeida,
# "CompuCell3D Simulations Reproduce Mesenchymal Cell Migration on Flat Substrates",
# *Biophys. J.* **118**, 2801–2815 (2020),
# doi:[10.1016/j.bpj.2020.04.024](https://doi.org/10.1016/j.bpj.2020.04.024).
# **Constructor:** `FortunaMigration`. **Checked against the paper:** not yet; the full
# comparison has not been run ([status](https://praneethmerugu.github.io/PottsDynamics.jl/dev/status/)).
#
# ## Quickstart
#
# The cell has radius `R = 10` sites and a target share of 20 % lamellipodium (`φ_l`). It
# starts as a ball on the substrate, without a lamellipodium, and runs for 6000 MCS, which
# takes about 30 s after the first compilation. The second run switches off the push of
# F-actin (`λ_F = 0`):

using PottsDynamics, PottsModels, CairoMakie
using PottsModels.Analysis: unwrap_track

R, φ_l = 10, 0.2
@named crawler = FortunaMigration(; lattice = fortuna_dims(R, φ_l))
start = [fortuna_state(R, crawler); :R => Float64(R); :φ_l => φ_l; :λ_F => 200.0]
prob = PottsProblem(
    crawler, start, (0, 6000); seed = 1, field_solver = ExplicitEuler(substeps = 1)
)
sol = solve(prob, SequentialCPM(); saveat = 0:50:6000)
passive = solve(remake(prob; p = [:λ_F => 0.0]), SequentialCPM(); saveat = 0:50:6000)

L = fortuna_dims(R, φ_l)[1]
## the path of the nucleus from its start, in cell radii, across the periodic edges
function nucleus_path(s)
    xy = [(observe(prob, :nx, u)[1], observe(prob, :ny, u)[1]) for u in s.u]
    path = unwrap_track(xy, (L, L), true)
    return [Point2f((p .- path[1]) ./ R) for p in path]
end
fig, ax, plt = lines(
    nucleus_path(sol); label = "λ_F = 200",
    figure = (; size = (560, 240)),
    axis = (; xlabel = "x / R", ylabel = "y / R", aspect = DataAspect())
)
lines!(ax, nucleus_path(passive); label = "λ_F = 0")
Legend(fig[1, 2], ax)
fig

# The plot shows the path of the nucleus, seen from above. The cell is slow, and in a short
# run the random motion of the control can look like crawling. We therefore ran both cells
# for 10⁴ MCS with the seeds 1 to 4: the nucleus ended 1.8 to 2.1 radii from its start with
# the drive, and 0.1 to 0.7 radii without it. The paper's runs are 10⁵ MCS long.
#
# We chose `φ_l = 0.2` and `λ_F = 200` to make the crawling visible in a short run; the
# constructor's values are `φ_l = 0.05` and `λ_F = 150`. A first draft of this page used
# those two values with `R = 10` for 3000 MCS, which is too short to tell the cell from its
# control: with seed 1 the nucleus ended 0.30 radii from its start with the drive and 0.21
# radii without it. After 10⁴ MCS (seeds 1 to 4) the same cell does crawl, 1.0 to 1.4 radii
# against 0.2 to 0.4. Of the four sets that we tried, the one on this page moved farthest on
# average. It is a point of the paper's own scan at `R = 10` (Fig. 5 and Table 2).
#
# ## The model at a glance
#
# The energy has contact energies over 32 neighbors (Eq. 4) and a volume constraint for each
# compartment (Eq. 5). F-actin obeys Eq. (6), and adds a bias (Eq. 7) when the
# lamellipodium extends into the medium:
#
# $$
# H = \sum_{\langle i,j \rangle} J(\tau_i, \tau_j)\,(1 - \delta_{\sigma_i \sigma_j})
#   + \lambda \sum_\sigma (V_\sigma - V_\sigma^\text{target})^2 ,
# \qquad
# \Delta H_F = \lambda_F \big(F(\text{target}) - F(\text{source})\big) ,
# $$
# $$
# \frac{\partial F}{\partial t} = D_F \nabla^2 F - k_\text{decay} F
#   + k_\text{source}\,[\text{lamellipodium site on the substrate}] .
# $$
#
# | Mechanism | In the paper | In the model |
# |:--|:--|:--|
# | Three compartments | shares $\phi_n$, $\phi_l$ and the rest of $V = 4\pi R^3/3$ | the kinds, and the default of `V_target(cell)` |
# | Volume constraint | Eq. (5) | `cells(cytoplasm, lamellipodium, nucleus) => λ * (volume - V_target)^2` |
# | Adhesion | Eq. (4), Table 1 | `contacts => J[kind, neighbor_kind]` |
# | F-actin | Eq. (6) | the `PDESystem` that `@fields` couples |
# | Protrusion force | Eq. (7) | `@drive copy => … λ_F * (F[target] - F[source])` |
# | New lamellipodium | cytoplasm on the substrate converts with $p = c\,(1 - V_3/(\phi_l V))$ | `@convert_sites protrusion clusters(cytoplasm)` |
#
# F-actin is a ModelingToolkit `PDESystem`. Its input `source` is a 0/1 field:

module FortunaField
    using PottsDynamics.ModelingToolkitBase: PDESystem, Differential, @variables,
        @parameters, t_nounits as t
    using PottsDynamics.LatticePDE: laplacian, lattice_domain
    const Dt = Differential(t)
    @parameters x y z
    @variables F(..) source(..)::Bool [input = true]

    # Eq 6: `∂F/∂t = D_F ΔF − k_decay F + k_source [source]`, on the whole lattice. The
    # periodic x and y axes and the closed z axis come from the model's lattice (no
    # condition: zero flux at the z faces).
    function factin(lattice)
        @parameters D_F = 1.0e-4 k_decay = 0.9 k_source = 0.9
        X, S = F(t, x, y, z), source(t, x, y, z)
        eq = Dt(X) ~ D_F * laplacian(X) - k_decay * X + k_source * S
        return PDESystem(
            [eq], [F(0, x, y, z) ~ 0.0], lattice_domain(t, (x, y, z), lattice),
            [t, x, y, z], [X, S], [D_F, k_decay, k_source]; name = :factin
        )
    end
end

# The complete model couples it:

@potts_model CrawlingCell begin
    @structural_parameters begin
        lattice = (120, 120, 31)                   # R = 15: int(8R)² × int(2.1R)
        drive = :extension_only                    # or :extension_retraction
        factin_source = :substrate_contact         # or :all_lamellipodium
    end
    @kinds medium substrate[frozen] lid[frozen] cytoplasm lamellipodium nucleus
    @parameters begin
        R = 15.0                                   # cell radius (sites)
        φ_n = 0.15                                 # nucleus volume fraction (Table 1)
        φ_l = 0.05                                 # lamellipodium volume fraction
        T = 100.0                                  # temperature (Table 1)
        λ = 10.0                                   # volume constraint, every compartment
        λ_F = 150.0                                # F-actin drive (Eq 7)
        c = 0.1                                    # protrusion rate; the authors' constant
        J[kind, kind] = 0.0                        # every pair not listed
        J[medium, substrate] = 20
        J[medium, cytoplasm] = 20
        J[medium, lamellipodium] = 40 / 3
        J[medium, nucleus] = 100
        J[substrate, cytoplasm] = 20
        J[substrate, lamellipodium] = 20 / 3
        J[substrate, nucleus] = 100
        J[cytoplasm, lamellipodium] = 20           # Table 1 (the authors' code uses 10)
        J[cytoplasm, nucleus] = 20
        J[lamellipodium, nucleus] = 40
        # the lid row, from the authors' code
        J[medium, lid] = -20
        J[lid, cytoplasm] = 20
        J[lid, lamellipodium] = 40 / 3
        J[lid, nucleus] = 100
    end
    @variables begin
        # fixed from t = 0; V = (4π/3)R³
        V_target(cell) = ifelse(
            kind == nucleus, φ_n,
            ifelse(
                kind == lamellipodium, φ_l,
                ifelse(kind == cytoplasm, 1 - φ_n - φ_l, 0.0)
            )
        ) * (4 / 3 * 3.141592653589793 * R^3)
        lam_births(model) = 0.0                    # lamellipodium creations
    end
    @lattice Lattice(
        lattice; boundary = (Periodic(), Periodic(), Closed()),
        neighborhood = NeighborOrder(4)
    )
    @neighborhoods proposal = VonNeumann(1)

    touches_substrate(s) = count(true for n in VonNeumann(1)(s) if kind[n] == substrate) > 0

    # Eq 6: the source on lamellipodium sites with a substrate face neighbor (the `ifelse`
    # skips the neighbor fold at the other sites); Thomas et al. (2022) Eq 9: the source
    # on every lamellipodium site
    factin_source in (:substrate_contact, :all_lamellipodium) || throw(
        ArgumentError(
            "FortunaMigration: `factin_source` must be one of :substrate_contact, \
            :all_lamellipodium, got $(repr(factin_source))"
        )
    )
    @fields F = FortunaField.factin(lattice) (
        FortunaField.source => (
            factin_source === :substrate_contact ?
                ifelse(kind == lamellipodium, touches_substrate(site), false) :
                kind == lamellipodium
        ),
    )
    @energy begin
        cells(cytoplasm, lamellipodium, nucleus) => λ * (volume - V_target)^2    # Eq 5
        contacts => J[kind, neighbor_kind]                                       # Eq 4
    end
    # Eq 7: the F-actin term on an extension (a lamellipodium copied into the medium); the
    # variant also applies it to a retraction (the medium copied into a lamellipodium)
    drive in (:extension_only, :extension_retraction) || throw(
        ArgumentError(
            "FortunaMigration: `drive` must be one of :extension_only, \
            :extension_retraction, got $(repr(drive))"
        )
    )
    if drive === :extension_only
        @drive copy => ifelse(
            (kind[new] == lamellipodium) & (old == 0), λ_F * (F[target] - F[source]), 0.0
        )
    else
        @drive copy => ifelse(
            ((kind[new] == lamellipodium) & (old == 0)) |
                ((kind[old] == lamellipodium) & (new == 0)),
            λ_F * (F[target] - F[source]), 0.0
        )
    end
    # p on the start-of-pass lamellipodium volume; clamped to [0, 1]; NaN converts nothing
    @convert_sites protrusion clusters(cytoplasm) begin
        to = sibling(lamellipodium)
        at = touches_substrate(site)
        p = c * (1 - volume[to] / (φ_l * (4 / 3 * 3.141592653589793 * R^3)))
        lam_births += created
    end
    @observed begin
        nx(cell) ~ centroid(sibling(nucleus), 1)
        ny(cell) ~ centroid(sibling(nucleus), 2)
        lx(cell) ~ centroid(sibling(lamellipodium), 1)
        ly(cell) ~ centroid(sibling(lamellipodium), 2)
        Πx(cell) ~ volume * minimum_image(centroid(1) - centroid(sibling(nucleus), 1), 1) /
            (volume + volume[sibling(nucleus)])
        Πy(cell) ~ volume * minimum_image(centroid(2) - centroid(sibling(nucleus), 2), 2) /
            (volume + volume[sibling(nucleus)])
        lam_cyto(cell) ~ integral(
            (kind == lamellipodium) *
                (count(true for n in VonNeumann(1)(site) if kind[n] == cytoplasm) > 0);
            over = cluster
        )
    end
    @sweep Metropolis(; temperature = T)
end

# `CrawlingCell` is the source of `FortunaMigration` under another name, so that you can
# edit it. `sibling(nucleus)` is the nucleus of the same cell. `@convert_sites` runs once
# per MCS and moves single sites from the cytoplasm to the lamellipodium. The `@observed`
# values are for reading results, such as `nx` and `ny`, the center of the nucleus.
#
# ## Results
#
# The lamellipodium grows to its target volume early in the run:

## the volume of the compartment of kind `k`; the lamellipodium is kind 4
kind_volume(u, k) = sum(v for (v, q) in zip(volumes(u), cell_kinds(u)) if q == k; init = 0)
target = φ_l * 4π / 3 * R^3
lines(
    sol.t, kind_volume.(sol.u, 4) ./ target;
    figure = (; size = (520, 300)),
    axis = (; xlabel = "MCS", ylabel = "lamellipodium volume / target")
)

# The model is built and tested, but the paper does not give the protrusion rate `c`. Its
# value here, 0.1, is the constant of the authors' code. The full comparison will first
# calibrate it. Until then, read speeds and persistence times from this model as
# provisional.
#
# ## Explore
#
# **Record a movie** from above and from the side. Each pixel shows the topmost (or
# nearest) compartment along the line of sight:

mkpath("fortuna")
## the kind seen along the axis `d`: 0 medium, 3 cytoplasm, 4 lamellipodium, 5 nucleus
function seen(u, d)
    σ, kinds = Array(ownership(u)), cell_kinds(u)
    body = [c > 0 && kinds[c] >= 3 ? Int(kinds[c]) : 0 for c in σ]
    return dropdims(maximum(body; dims = d); dims = d)
end
frame = Observable(1)
colors = cgrad([:white, :lightskyblue, :darkorange, :navy], 4; categorical = true)
shades = Dict(0 => 1, 3 => 2, 4 => 3, 5 => 4)
view_from(d) = @lift([shades[k] for k in seen(sol.u[$frame], d)])
fig = Figure(size = (640, 480))
ax = Axis(fig[1, 1]; title = "from above", aspect = DataAspect())
heatmap!(ax, view_from(3); colormap = colors, colorrange = (0.5, 4.5))
hidedecorations!(ax)
ax = Axis(fig[2, 1]; title = "from the side", aspect = DataAspect())
heatmap!(ax, view_from(2); colormap = colors, colorrange = (0.5, 4.5))
hidedecorations!(ax)
rowsize!(fig.layout, 2, Relative(0.25))
record(i -> frame[] = i, fig, "fortuna/crawling.mp4", eachindex(sol.t); framerate = 15)

# **Change the cell.** `fortuna_dims(R, φ_l)` gives the lattice for another radius and
# lamellipodium share. The paper uses `R` of 10, 15 and 20.
#
# ### Which way will the cell go?
#
# Thomas and coworkers (2022) ask which vector inside the cell best predicts its next move:
# *Physica A* **587**, 126511,
# doi:[10.1016/j.physa.2021.126511](https://doi.org/10.1016/j.physa.2021.126511). They
# choose $\Pi$, from the nucleus to the center of mass of cytoplasm and nucleus together.
# Their variant makes F-actin on every lamellipodium site and starts from a cubic nucleus.
# Both are options of the same model. This run keeps the quickstart's `R` and `φ_l`, but
# leaves `λ_F` at the constructor's 150, not at 200:

@named polarized = FortunaMigration(;
    lattice = fortuna_dims(R, φ_l), factin_source = :all_lamellipodium
)
start_p = [
    fortuna_state(R, polarized; nucleus = :cube); :R => Float64(R); :φ_l => φ_l
]
prob_p = PottsProblem(
    polarized, start_p, (0, 4000); seed = 2, field_solver = ExplicitEuler(substeps = 1)
)
integ = init(prob_p, SequentialCPM(); save_everystep = false)
value(name) = observe(prob_p, name, integ.u)[1]
nucleus, Π = NTuple{2, Float64}[], NTuple{2, Float64}[]
for t in 1:4000
    step!(integ)
    t > 1000 || continue                  # the paper's 1000-MCS warm-up
    push!(nucleus, (value(:nx), value(:ny)))
    push!(Π, (value(:Πx), value(:Πy)) ./ R)
end

# `polarization_statistics` compares $\Pi$ with the move that follows, over an interval
# $\delta$. At short intervals lattice noise hides the motion, so the mean speed $⟨u⟩$
# grows as $\delta$ falls. The speed along $\Pi$ stays finite (the paper's Figs. 3B and
# 7D):

using PottsModels.Analysis: polarization_statistics

path = [p ./ R for p in unwrap_track(nucleus, (L, L), true)]
δ = unique(round.(Int, exp10.(range(0, 3; length = 13))))
speed = [polarization_statistics(Π, path, d).u for d in δ]
along = [polarization_statistics(Π, path, d; unit = true).u_parallel for d in δ]
fig, ax, plt = lines(
    δ, speed; label = "mean speed ⟨u⟩", figure = (; size = (520, 320)),
    axis = (; xscale = log10, yscale = log10, xlabel = "δ (MCS)", ylabel = "R / MCS")
)
lines!(ax, δ, abs.(along); label = "|speed along Π|")
axislegend(ax; position = :rt)
fig

# This run is short, so the plot shows only the shape of the two curves. The logarithmic
# axis needs positive values, so the second curve is the absolute value.
#
# ## Reference
#
# Docstrings, in the REPL: `?FortunaMigration`, `?fortuna_dims`, `?fortuna_state`.
#
# ## Details: differences from the papers, polarization analysis and provenance
#
# ### Differences from the paper
#
# | | Paper | Here |
# |:--|:--|:--|
# | Protrusion rate $c$ | not stated | 0.1, the constant of the authors' code; provisional until the reproduction calibrates it |
# | $V_3$ in $p$ | the lamellipodium volume | the actual volume at the start of each protrusion pass |
# | Contact energy cytoplasm–lamellipodium | 20 (Table 1) | 20 (the authors' code uses 10) |
# | Lid | no lid | a frozen lid plane at $z = L_z$ with the contact row of the authors' code |
# | Field solver | not stated | one explicit Euler step per MCS, as in the authors' code |
# | Field boundary conditions | not stated | periodic in $x$ and $y$, zero flux in $z$, on the whole lattice including the substrate and lid planes, as in the authors' code |
# | Update order | not stated | sweep, then field step, then protrusion. The field step is the same update as the authors' code (CompuCell3D diffuses and decays, then secretes; with one explicit step per MCS and a source that does not depend on $F$ the two are identical). Secreting first would give $F ≈ 0.1$ |
# | Drive (Eq. 7) | extensions of the lamellipodium into the medium | the same (default); `drive = :extension_retraction` adds retractions, as in the authors' code |
# | Targets | $(1 - φ_n - φ_l)V$, $φ_n V$, $φ_l V$ | the same, fixed from $t = 0$ |
# | Start | concentric spheres centered at $(L_x/2, L_y/2, L_z/2)$ (supplement S1, p. 6), sizes not stated | the same; the outer ball of radius R (the whole cell volume) and the nucleus ball of 216 sites, strict inside, with the center R above the substrate's top face so that the lowest layer is z = 2 for every R (tangent in the continuum; the center at L_z/2 + 1 left an empty layer at R = 20); the lid cuts the top layer at R = 10 and 15; the volumes relax to the fixed targets (the authors' code puts a cube nucleus in a ball resting on the substrate) |
# | Lattice | $L \in [8R, 14R]$, $L_z = 2.1R$ | $8R$, or $10R$ when $R \ge 20$ and $φ_l \ge 0.2$, truncated (the rule of the authors' code) |
# | Nucleus track | the nucleus center of mass | the same, in $x$ and $y$ |
# | Runs on this page | $10^5$ MCS | single runs at $R = 10$ and $φ_l = 0.2$: the quickstart with $λ_F = 200$ for 6000 MCS, the polarization run with $λ_F = 150$ for 4000 MCS; the constructor has $R = 15$, $φ_l = 0.05$ and $λ_F = 150$ |
#
# ### The polarization study
#
# The functions are in `PottsModels.Analysis` and take plain vectors of 2D points.
# `furth_exponent(Δτ, S)` is the MSD slope $α$ of Eq. 12, `optimal_interval(S)` its
# maximum $(Δτ_\text{opt}, α_\text{opt})$, and `max_slope_interval(Δt, m)` the steepest
# slope of a measured MSD without a fit. `mean_velocity` is Eq. 13, and
# `polarization_statistics` gives $⟨u⟩$, $ε$ (Eq. 15), $ξ$ (Eq. 14), $σ_θ$ and
# $⟨u_∥⟩$ (Eq. 16) for one interval, pooled over the replicates. $Π_{L-N}$ and
# $Π_{L-CN} = Π_{L-N} - Π_{CN-N}$ come from the centroid observables `lx`, `ly`, `nx`,
# `ny` by minimum image.
#
# How our set-up differs from Thomas et al. (2022):
#
# | | Paper | Here |
# |:--|:--|:--|
# | F-actin source (Eq. 9) | every lamellipodium site | the same, `factin_source = :all_lamellipodium` (Fortuna et al. and the authors' code restrict it to lamellipodium sites on the substrate, the default) |
# | Start | a spherical cell resting on the substrate with a cubic nucleus, no lamellipodium; cube size not stated | the outer ball of the model above with a 6³ nucleus cube (`fortuna_state(R, sys; nucleus = :cube)`), the size of the authors' cube; with $m = L/2 + 1$ it spans $m-3{:}m+2$ in $x$ and $y$ (half a site off center) and $R-1{:}R+4$ in $z$; the authors' code centers it with `range(-3, 3)` on an integer point on all three axes, so $z$ differs by half a site |
# | Drive (Eq. 8) | on the lamellipodium–medium boundary, direction not stated | extensions only, as Eq. 7 of Fortuna et al.; `drive = :extension_retraction` adds retractions |
# | Other parameters | "as in Ref. [9]" | those of the model above, $c$ included (the reproduction uses the calibrated $c$) |
# | Warm-up | 1000 MCS | the same, in the protocol |
# | Tracked point $ρ$ | "the cell position", not defined | the nucleus center of mass in $x$ and $y$, the point Fortuna et al. fit $S$, $P$, $D$ on |
# | Natural units | $τ = t/P$, $ρ = r/\sqrt{2DP/(1-S)}$ with the fit of each set | the same, with the modified Fürth fit of the Fortuna reproduction |
# | $ξ$ (Eq. 14) | $⟨\cos θ⟩/⟨\sin θ⟩$ | $θ \in [0, π]$ unsigned, so $\sin θ \ge 0$; $σ_θ$ uses the signed angle |
# | $u_∥$ (Eq. 16) | $Π \cdot Δρ/δ$ | the same, not divided by $\lvert Π \rvert$; `unit = true` divides |
# | Fig. 5 power laws | fitted over the $S$ of every simulation of Fortuna et al. | `optimal_interval` matches the $α_\text{opt}$ law within 1 % at the $S$ of their Table 2; the $Δτ_\text{opt}$ law differs by up to 16 % at the smallest $S$: it is a least-squares fit in linear space over the same $S$, which weights the large $Δτ$ (our refit gives $1.948\,S^{0.4575}$, $R^2 = 0.9993$); the tests use 3 % for the $α_\text{opt}$ law and 20 % for the $Δτ_\text{opt}$ law, while both printed values (0.048, 0.672) agree to 0.001 |
#
# ### Provenance
#
# - The listings of `FortunaField` and `CrawlingCell` are cut from
#   `lib/PottsModels/src/fortuna.jl` when this page is built.
# - The protocols of both comparisons are fixed, but neither has been run at full size. They
#   are in `lib/PottsModels/reproductions/data/14`: `protocol.jl` for Fortuna et al. (2020)
#   and `polarization_protocol.jl` for Thomas et al. (2022), with the 36 parameter sets of
#   the paper and 10 replicates of $10^5$ MCS each.
