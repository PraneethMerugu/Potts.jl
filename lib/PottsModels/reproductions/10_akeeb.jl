# # [Leader–follower tumor invasion (Akeeb, Marcus & Jiang 2026)](@id model-akeeb)
#
# In many carcinomas a minority of *leader* cells climbs cues in the matrix and pulls a
# majority of *follower* cells behind it. What decides whether such a tumor stays put,
# sheds single cells, or invades as fingers and detached clusters? The paper varies three
# parameters: leader–follower adhesion ``J_{LF}``, leader chemotaxis ``\lambda`` and the
# proliferating fraction ``PP``. They are enough to produce all four patterns.
#
# > **Paper reproduction** · S. Akeeb, A.I. Marcus, Y. Jiang, "Clusters, fingers, and
# > singles: A mechanical landscape of tumor invasion", *PLoS Comput. Biol.* **22**(9),
# > e1014747 (2026), doi:[10.1371/journal.pcbi.1014747](https://doi.org/10.1371/journal.pcbi.1014747)
# > · shipped as [`AkeebInvasion`](@ref) · one open deviation, at the no-invasion point
# > ([audit](@ref audit-akeeb))
#
# ## The four invasion modes at paper scale
#
# Leaders are red and followers green, on 500 × 300 sites for 701 MCS (1 site ≈ 2.5 µm).
#
# ```@raw html
# <div style="display:grid;grid-template-columns:1fr 1fr;gap:12px;">
#   <figure><video src="https://github.com/PraneethMerugu/PottsDynamics.jl/releases/download/reproductions-2026-10-07-akeeb/10_akeeb_full-2026-10-07_P1_replicate1.mp4" controls loop muted playsinline width="100%"></video>
#   <figcaption><b>Multimodal invasion</b> (J_LF = 2, λ = 24): fingers, single leaders and detached clusters appear together.</figcaption></figure>
#   <figure><video src="https://github.com/PraneethMerugu/PottsDynamics.jl/releases/download/reproductions-2026-10-07-akeeb/10_akeeb_full-2026-10-07_P4_replicate1.mp4" controls loop muted playsinline width="100%"></video>
#   <figcaption><b>Bulk invasion</b> (J_LF = −2, λ = 15): strong leader–follower adhesion keeps every cell attached, and the front grows fingers.</figcaption></figure>
#   <figure><video src="https://github.com/PraneethMerugu/PottsDynamics.jl/releases/download/reproductions-2026-10-07-akeeb/10_akeeb_full-2026-10-07_P5_replicate1.mp4" controls loop muted playsinline width="100%"></video>
#   <figcaption><b>Single-cell invasion</b> (J_LF = 5, λ = 3): with weak adhesion a few leaders leave alone.</figcaption></figure>
#   <figure><video src="https://github.com/PraneethMerugu/PottsDynamics.jl/releases/download/reproductions-2026-10-07-akeeb/10_akeeb_full-2026-10-07_P6_replicate1.mp4" controls loop muted playsinline width="100%"></video>
#   <figcaption><b>No invasion</b> (J_LF = −2, λ = 6): strong adhesion and weak chemotaxis keep the slab together.</figcaption></figure>
# </div>
# ```
#
# ## Run this in 10 seconds
#
# This is the authors' sample run at full size: a 500 × 21 slab of 3 × 3 followers with
# one-site leaders inserted until they are a quarter of all cells. `remake` then makes
# leader–follower adhesion strong and chemotaxis weaker, and the same slab invades as a
# bulk front. On an AMD Ryzen AI Max+ 395 (CPU, one thread) the two
# runs take about 6 s after compilation.

using PottsDynamics, PottsModels, CairoMakie
CairoMakie.activate!(type = "png") #hide

@named akeeb = AkeebInvasion()
prob = PottsProblem(akeeb, akeeb_state(; seed = 1), (0, 701); capacity = 4000, seed = 1)
sol = solve(prob, SequentialCPM(; proposal = VonNeumann(1)); save_everystep = false)
bulk = solve(
    remake(prob; p = [:J => akeeb_contacts(-2.0), :μ => 15.0]),
    SequentialCPM(; proposal = VonNeumann(1)); save_everystep = false
)
fig = Figure(size = (840, 300))
for (j, (s, title)) in enumerate(
        ((sol, "Multimodal (J_LF = 2, λ = 24)"), (bulk, "Bulk (J_LF = −2, λ = 15)"))
    )
    ax = Axis(fig[1, j]; title, aspect = DataAspect())
    hidedecorations!(ax)
    pottsplot!(
        ax, s; index = lastindex(s.u), color = :kind, boundaries = false,
        medium_color = :white, colormap = [:leader => :red3, :follower => :forestgreen]
    )
end
fig

# ## The model at a glance
#
# Contact energies between kinds and an area constraint towards a per-cell target make up
# the energy of the paper's Eq. (1):
#
# ```math
# H = \sum_{\langle i,j\rangle} J(\tau(\sigma_i), \tau(\sigma_j))
#   \,(1 - \delta_{\sigma_i\sigma_j})
#   + \sum_\sigma \lambda_V (V_\sigma - V_{T,\sigma})^2
# ```
#
# Leaders also climb a static cue ``c(x, y)``. A copy that a leader gains or loses costs
# ``\Delta H_\text{chem} = -\lambda\,[c(\text{target}) - c(\text{source})]``.
#
# | Biological mechanism | Source | Statement in the model |
# |:---|:---|:---|
# | Adhesion between kinds, over 8 neighbors | Eq. (1), Table 1 | `contacts => J[kind, neighbor_kind]` |
# | Followers grow towards a target area | Eq. (1), Table 1 | `cells => λᵥ * (volume - V_target)^2`, with `@after_mcs V_target ~ …` |
# | Leaders climb the cue | released code | `@drive copy => ifelse(…, -μ * (cue[target] - cue[source]), 0.0)` |
# | Cells stay whole and are never lost | released code | `@constraint connectivity(leader, follower)`, `@constraint no_extinction` |
# | A proliferating fraction of followers divides | p.6, released code | `@divide cells(follower) when = …, along = RandomPlane()` |
#
# Where the authors' released CompuCell3D code differs from the text, the model follows the
# code, because the paper's numbers come from it. The deviations table in the
# [audit](@ref audit-akeeb) lists each case. This is the complete model, the same as the
# shipped constructor:

@potts_model AkeebInvasion begin
    @structural_parameters begin
        lattice = (500, 300)                      # sites; 1 site ≈ 2.5 µm
    end
    @kinds medium leader follower
    @parameters begin
        λᵥ = 2.0                                  # area constraint (Table 1)
        μ = 24.0                                  # leader chemotaxis, the paper's λ
        T = 10.0
        V_max = 20.0                              # growth cap and division size
        clock_min = 75.0                          # division gate: clock > 75 + 50 U
        clock_spread = 50.0
        pp = 0.5                                  # PP: P(a follower has a clock)
        ## J_LF = 2; scan with akeeb_contacts
        J[kind, kind] = [0.0 2.0 10.0; 2.0 16.0 2.0; 10.0 2.0 5.0]
    end
    @variables begin
        V_target(cell) = 10.0
        ## a follower has a clock (drawn from 0:74) with probability pp; −1: never divides
        clock(cell) = ifelse(kind == follower, ifelse(rand() <= pp, rand(0:74), -1.0), -1.0)
        rate(cell) = ifelse(kind == follower, 0.015, 0.0)  # target growth per MCS
        cue(site) = position[2] - 1.0             # c(x, y) = y − 1 (coordinates from 1)
    end
    ## x periodic, y a closed wall; contacts over 8 neighbors, copies from the 4 nearest
    @lattice Lattice(lattice; boundary = (Periodic(), Closed()), neighborhood = Moore(1))
    @neighborhoods proposal = VonNeumann(1)
    @energy begin
        cells => λᵥ * (volume - V_target)^2
        contacts => J[kind, neighbor_kind]
    end
    ## CompuCell3D's chemotaxis: any copy that a leader gains or loses climbs the cue
    @drive copy =>
        ifelse(
        (kind[new] == leader) || (kind[old] == leader),
        -μ * (cue[target] - cue[source]), 0.0
    )
    @constraint connectivity(leader, follower)   # cells stay in one piece
    @constraint no_extinction
    @after_mcs begin
        V_target ~ ifelse(Pre(V_target) < V_max, Pre(V_target) + rate, Pre(V_target))
        clock ~ ifelse(Pre(clock) >= 0, Pre(clock) + 1, Pre(clock))
    end
    ## a fresh uniform draw every MCS, as in the authors' code
    @divide cells(follower) when = (clock >= 0) && (volume > V_max) &&
        (clock > clock_min + clock_spread * rand()),
        along = RandomPlane(), V_target => Halve(), clock => 0.0
    @sweep Metropolis(; temperature = T)
end
nothing #hide

# ## Visual validation against the authors' data
#
# Gray is the authors' released data, 10 runs per point. Color is our full run at the same
# points, also 10 runs each. This page reads the committed results and does not rerun them.

using PottsDynamics.Layouts #hide
using Statistics: mean, std #hide
using Markdown #hide
rec_dir = joinpath( #hide
    pkgdir(PottsModels), "reproductions", "data", "10", #hide
    "full-2026-10-07" #hide
) #hide
rec_rows(file) = ( #hide
    l = split.(readlines(joinpath(rec_dir, file)), '\t'); #hide
    [Dict(zip(l[1], r)) for r in l[2:end]] #hide
) #hide
rec_page, rec_sweep = rec_rows("verdicts.tsv"), rec_rows("verdicts_sweep.tsv") #hide
rec(rows, target) = only(r for r in rows if r["target"] == target) #hide
rec_runs = rec_rows("sweep.tsv") #hide
rec_ts = rec_rows("timeseries.tsv") #hide
pm(s) = Tuple(parse.(Float64, match(r"^(-?[0-9.]+) ± ([0-9.]+)", s).captures)) #hide
const MET = (:invasive, :infiltrative, :singles, :fingers, :detached, :clusters) #hide
const PNAMES = ["P$k" for k in 1:9] #hide
const PLABELS = [ #hide
    "Multi 1", "Multi 2", "Weak J", "Bulk", "Single", "None", "PP = 0", "λ = 0", #hide
    "PP = 1", #hide
] #hide
const MLABELS = ( #hide
    invasive = "Invasive area (px²)", infiltrative = "Infiltrative area (px²)", #hide
    singles = "Single leaders", fingers = "Fingers", detached = "Detached cells", #hide
    clusters = "Detached clusters", #hide
) #hide
ts_vals( #hide
    point, t, #hide
    m #hide
) = [ #hide
    parse(Float64, r[string(m)]) #hide
        for r in rec_ts if r["point"] == point && r["paper_mcs"] == string(t) #hide
] #hide
ref_row(point, m) = rec(rec_page, (point == "P9" ? "V-A7" : "V-A2") * " $point $m") #hide
nothing #hide

# ### The invasion landscape (paper Fig. 5B)
#
# Left: the share of each invasion mode over the whole (J_LF, λ, PP) grid, 13,310 runs,
# ours against the authors'. Middle and right: the dominant mode at each adhesion and
# chemotaxis for PP = 0.5, authors and ours. Both data sets go through the same
# classifier. It is provisional, because the paper does not state its own.

cp( #hide
    joinpath(rec_dir, "10_akeeb_phenotypes.png"), "10_akeeb_phenotypes.png"; #hide
    force = true #hide
) #hide
nothing #hide

# ```@raw html
# <img src="../10_akeeb_phenotypes.png" alt="Phenotype fractions and the dominant phenotype over (J_LF, λ) at PP = 0.5, authors and ours" style="max-width:100%">
# ```
#
# ### Six invasion metrics across nine conditions
#
# Mean ± SD at MCS 700. A red point lies outside the band that was fixed before the run.
#
# | Label | (J_LF, λ, PP) | Condition |
# |:---|:---|:---|
# | Multi 1 | (2, 24, 0.5) | multimodal, the authors' sample run |
# | Multi 2 | (2, 30, 0.5) | multimodal, stronger chemotaxis |
# | Weak J | (5, 30, 0.5) | weak adhesion, strong chemotaxis |
# | Bulk | (−2, 15, 0.5) | bulk invasion |
# | Single | (5, 3, 0.5) | single-cell invasion |
# | None | (−2, 6, 0.5) | no invasion |
# | PP = 0 | (2, 24, 0) | control: no follower divides |
# | λ = 0 | (2, 0, 0.5) | control: no chemotaxis |
# | PP = 1 | (2, 24, 1) | every follower can divide |

let f = Figure(size = (900, 520)) #hide
    for (j, m) in enumerate(MET) #hide
        ax = Axis( #hide
            f[(j - 1) ÷ 3 + 1, (j - 1) % 3 + 1]; title = MLABELS[m], #hide
            xticks = (1:9, PLABELS), xticklabelrotation = π / 4 #hide
        ) #hide
        A = [pm(ref_row(p, m)["paper"]) for p in PNAMES] #hide
        O = [ts_vals(p, 700, m) for p in PNAMES] #hide
        bad = [ref_row(p, m)["result"] == "FAIL" for p in PNAMES] #hide
        errorbars!(ax, (1:9) .- 0.15, first.(A), last.(A); color = :gray55) #hide
        scatter!(ax, (1:9) .- 0.15, first.(A); color = :gray55, marker = :diamond) #hide
        errorbars!( #hide
            ax, (1:9) .+ 0.15, mean.(O), std.(O); #hide
            color = ifelse.(bad, :red3, :dodgerblue4) #hide
        ) #hide
        scatter!( #hide
            ax, (1:9) .+ 0.15, mean.(O); #hide
            color = ifelse.(bad, :red3, :dodgerblue4) #hide
        ) #hide
    end #hide
    Legend( #hide
        f[3, 1:3], [ #hide
            MarkerElement(; marker = :diamond, color = :gray55), #hide
            MarkerElement(; marker = :circle, color = :dodgerblue4), #hide
            MarkerElement(; marker = :circle, color = :red3), #hide
        ], ["authors (n = 10)", "ours (n = 10)", "ours (outside band)"]; #hide
        orientation = :horizontal, framevisible = false #hide
    ) #hide
    f #hide
end #hide

# ### How invasion unfolds in time
#
# The multimodal sample run (Multi 1) at the authors' snapshots, mean ± SD of 10 runs.

let f = Figure(size = (900, 520)) #hide
    for (j, m) in enumerate(MET) #hide
        ax = Axis( #hide
            f[(j - 1) ÷ 3 + 1, (j - 1) % 3 + 1]; title = MLABELS[m], #hide
            xlabel = "MCS (authors' count)" #hide
        ) #hide
        ref = [ #hide
            pm(rec(rec_page, "V-A0 $m @ 0")["paper"]); #hide
            [pm(rec(rec_page, "V-A11 $m @ $t")["paper"]) for t in (100, 300, 500)]; #hide
            [pm(ref_row("P1", m)["paper"])] #hide
        ] #hide
        ts = [0, 100, 300, 500, 700] #hide
        O = [ts_vals("P1", t, m) for t in ts] #hide
        errorbars!(ax, ts .- 8.0, first.(ref), last.(ref); color = :gray55) #hide
        scatter!(ax, ts .- 8.0, first.(ref); color = :gray55, marker = :diamond) #hide
        errorbars!(ax, ts .+ 8.0, mean.(O), std.(O); color = :dodgerblue4) #hide
        scatter!(ax, ts .+ 8.0, mean.(O); color = :dodgerblue4) #hide
    end #hide
    Legend( #hide
        f[3, 1:3], #hide
        [ #hide
            MarkerElement(; marker = :diamond, color = :gray55), #hide
            MarkerElement(; marker = :circle, color = :dodgerblue4), #hide
        ], #hide
        ["authors (n = 10)", "ours (n = 10)"]; orientation = :horizontal, #hide
        framevisible = false #hide
    ) #hide
    f #hide
end #hide

# ### Does it match?

let rows = [ #hide
        filter(r -> r["target"] != "V-A6 phenotype fractions", rec_page); #hide
        filter(r -> r["class"] == "FULL", rec_sweep) #hide
    ] #hide
    cnt(k) = count(r -> r["result"] == k, rows) #hide
    none = rec(rec_page, "V-A2 P6 invasive") #hide
    area(x) = join(round.(Int, pm(x)), " ± ") #hide
    Markdown.parse( #hide
        "**$(cnt("PASS")) of $(cnt("PASS") + cnt("FAIL")) checks with a verdict " * #hide
            "pass.** The $(cnt("FAIL")) failures are one deviation: at the " * #hide
            "no-invasion point our invasive area is $(area(none["ours"])) px², and " * #hide
            "the authors' is $(area(none["paper"])) px². No cell detaches there, so the " * #hide
            "invasive and infiltrative areas are the same quantity and both fail. " * #hide
            "We read this as sampling in the reference value. " * #hide
            "$(cnt("PARKED")) targets are not tested, the paper's cluster sizes " * #hide
            "and its leader speed, because the paper does not define how they were " * #hide
            "measured." #hide
    ) #hide
end #hide

# The [audit](@ref audit-akeeb) compares our area with a larger sample: 110 of the authors'
# runs at the same adhesion and chemotaxis, pooled over all 11 values of PP.
#
# ## Explore and measure
#
# `akeeb_observables` measures a state as the authors' analysis code does:

akeeb_observables(sol.u[end])

# To scan the landscape, `remake` the problem with a contact table and a chemotaxis
# strength, as the bulk run above does, and set the proliferating fraction with `pp`:
#
# ```julia
# remake(prob; p = [:J => akeeb_contacts(5.0), :μ => 3.0])   # single-cell invasion
# remake(prob; p = [:pp => 0.3])                             # fewer dividing followers
# ```
#
# The followers' clocks are drawn when the problem is built, from its `seed`. The authors'
# "MCS 700" is our state after 701 MCS.
#
# !!! tip "Take this model with you"
#     **[Download the script `akeeb.jl`](../models/scripts/akeeb.jl)**: a short tour of
#     this model in one plain Julia file, with a quickstart, the model's source and more to
#     try. It has the main results of the full run, but not the audit below.
#
#     - **Run it** in a project that has the packages
#       ([Installation](../index.md#Installation)): `julia --project=. akeeb.jl`.
#     - **Open it as a notebook** in
#       [KaimonSlate](https://github.com/kahliburke/KaimonSlate.jl). Install it once with
#       `pkg> app add KaimonSlate`, then run `slate akeeb.jl` in a terminal, in the same
#       project folder.
#     - **Work on it with an agent.** With
#       [Kaimon](https://github.com/kahliburke/Kaimon.jl) running, an agent can read, edit
#       and run the cells of the open notebook.
#
# ```@docs
# AkeebInvasion
# akeeb_state
# akeeb_layout
# akeeb_contacts
# akeeb_observables
# ```
#
# ## [Verification, provenance and parameter audit](@id audit-akeeb)
#
# ```@raw html
# <details><summary>Deviations table, pass rules, every verdict, parameter sources, seeds and provenance (click to open)</summary>
# ```
#
# ### The record
#
# Every result in the validation section comes from the committed full run
# `lib/PottsModels/reproductions/data/10/full-2026-10-07/`. It holds 9 parameter points × 10
# runs, the PP = 0.5 slice (1210 runs) and a separate 13,310-run sweep of the whole
# (J_LF, λ, PP) grid. **Every pre-registered target passes except V-A2 at the no-invasion
# point P6**, where our invasive area is 23 % above the authors' reference (one deviation,
# read as sampling in the reference value).
#
# The figures label the pre-registered points by condition: Multi 1 = P1, Multi 2 = P2,
# Weak J = P3, Bulk = P4, Single = P5, None = P6, PP = 0 is P7, λ = 0 is P8 and PP = 1 is
# P9. The metrics figure shows V-A2 and V-A7, the time course V-A0 and V-A11, and the
# landscape V-A6; "outside band" means that the point fails rule R1 (Validation, below).
# Authors' values are dataset A (`Data/invasion_metrics.csv` of the authors' release, 10
# runs per point at MCS 700) and dataset B (an independent sweep with snapshots every 100
# MCS). The landscape figure is committed with the record (`analyse.jl`). It uses the
# area-equality classifier (deviations table).

const FULL = get(ENV, "POTTS_FULL_REPRODUCTION", "false") == "true"
nothing #hide

# ### Deviations
#
# One row per failed, parked or provisional target and per difference from the paper or
# the released code. The columns are our value, the paper's value (with the
# released code's where it differs), the suspected cause and the status of the question
# to the authors: "not an author question", "not asked" (the question is on our open
# question list, spec 10 §7 and model-specs README §5), "asked on ⟨date⟩" or
# "answered → ⟨D-entry⟩". Source keys: S = the authors' Python steppables, X = their CC3D
# XML (spec 10 §1).

aq(q) = "not asked (on our open question list: spec 10 §7 $q; README §5)" #hide
rec_p6 = [ #hide
    parse(Float64, r["invasive"]) #hide
        for r in rec_runs if r["J_LF"] == "-2.0" && r["lambda"] == "6.0" #hide
] #hide
rec_p6s = [ #hide
    parse(Float64, r["invasive"]) #hide
        for r in rec_runs #hide
        if r["J_LF"] == "-2.0" && r["lambda"] == "6.0" && r["PP"] == "0.5" #hide
] #hide
rfmt(x) = string(round(Int, x)) #hide
## pass rule R1 of the protocol (spec 10 §5.3.3), defined here because the deviations #hide
## table uses it #hide
r1(μA, sA, nA, μB, sB, nB, f) = abs(μB - μA) <= #hide
    max(3 * sqrt(sA^2 / nA + sB^2 / nB), 0.1 * abs(μA), f) #hide
tol1(μA, sA, nA, sB, nB, f) = max(3 * sqrt(sA^2 / nA + sB^2 / nB), 0.1 * abs(μA), f) #hide
## dataset A at (J_LF, λ) = (−2, 6) pooled over its 11 PP levels #hide
## (`Data/invasion_metrics.csv`; PP does not matter, V-A7): invasive mean, SD, n #hide
const A_P6_POOLED = (2381, 383, 110) #hide
va6 = [ #hide
    rec(rec_sweep, "V-A6 $p fraction") #hide
        for p in ("No invasion", "Single-cell", "Bulk", "Multimodal") #hide
] #hide
va6_ours = join([first(split(r["ours"], " %")) for r in va6], " / ") * " %" #hide
va6_result = all(r -> r["result"] == "PASS", va6) ? "PASS" : "FAIL" #hide
va8 = [ #hide
    rec(rec_page, "V-A8 $p mean cluster size; leader fraction") #hide
        for p in ("P1", "P2") #hide
] #hide
p6 = rec(rec_page, "V-A2 P6 invasive") #hide
## A at P6, n = 10 #hide
p6A = parse.(Float64, match(r"^([0-9.]+) ± ([0-9.]+)", p6["paper"]).captures) #hide
p6s_band = #hide
    r1( #hide
        p6A..., 10, mean(rec_p6s), std(rec_p6s), length(rec_p6s), #hide
        0.0 #hide
    ) ? "in band (R1)" : "out of band (R1)" #hide
dev_rows = [ #hide
    "| Item | Ours | Paper | Suspected cause | Author question |", #hide
    "|---|---|---|---|---|", #hide
    "| V-A2 P6 (−2, 6, 0.5) invasive = infiltrative (**FAIL**, full run) " * #hide
        "| $(p6["ours"]); the same point in the full sweep (other " * #hide
        "seeds): $(rfmt(mean(rec_p6s))) ± $(rfmt(std(rec_p6s))) (n " * #hide
        "= $(length(rec_p6s))), $p6s_band; pooled over all 11 PP at (−2, " * #hide
        "6): $(rfmt(mean(rec_p6))) ± $(rfmt(std(rec_p6))) (n = $(length(rec_p6))) " * #hide
        "| $(p6["paper"]), tolerance $(p6["tolerance"]); A pooled over all 11 PP " * #hide
        "at (−2, 6): $(A_P6_POOLED[1]) ± $(A_P6_POOLED[2]) (n = $(A_P6_POOLED[3])) " * #hide
        "| reference sampling: A's PP = 0.5 cell is low against A's own (−2, 6) " * #hide
        "runs, and PP does not matter (V-A7); pooled, ours " * #hide
        "is $(round(100 * (mean(rec_p6) / A_P6_POOLED[1] - 1); digits = 1)) % " * #hide
        "above A, inside the 10 % floor. Both FAIL rows of the full run are this " * #hide
        "one deviation: at P6 invasive and infiltrative are the same quantity (no " * #hide
        "detached cells) | not an author question |", #hide
    "| V-A6 phenotype fractions (provisional classifier; **$va6_result**, full " * #hide
        "sweep) " * #hide
        "| $va6_ours (N " * #hide
        "= $(last(split(first(split(va6[1]["ours"], ")")), "N = "))) classified " * #hide
        "runs) | 22 / 1 / 23 / 54 % (p.13, Fig. 5B) " * #hide
        "| provisional: the area-equality classifier (`akeeb_phenotype`), " * #hide
        "identified from the released notebooks as the one behind Fig. 5B and S1 " * #hide
        "Table; Fig. 5A uses a fingers/singles/clusters rule (spec 10 §5.3.5). The " * #hide
        "paper does not say. R3's floor of 5 percentage points means the " * #hide
        "Single-cell row (≈ 1 %) cannot fail: it is a check on the other three " * #hide
        "| $(aq("q1")) |", #hide
    "| V-A8 (paper) cluster composition (**PARKED**) | V-A8 binds on the released " * #hide
        "`cluster_data.csv` instead: P1 $(va8[1]["ours"]), P2 $(va8[2]["ours"]) " * #hide
        "($(va8[1]["result"]), $(va8[2]["result"]), full run) " * #hide
        "| mean ≈ 7 cells, 60–70 % leaders, median 4 L / 3 F (p.14–17); the " * #hide
        "released cluster tables give ≈ 4.6 cells and 55 % leaders " * #hide
        "| the subset or weighting behind the paper's values is not stated " * #hide
        "| $(aq("q8")) |", #hide
    "| V-A9 leader speed (**PARKED**) | not run (no measurement to reproduce) " * #hide
        "| 0.4 px/MCS at λ = 20 (p.6) | no definition, code or data | $(aq("q6")) |", #hide
    "| Chemotaxis term (D6) | the code: CC3D Merks ΔH = −λ[c(tgt) − c(src)] if the " * #hide
        "new or old cell is a leader | absolute potential −λ Σ c(x) over leader " * #hide
        "sites, Eq. (1) | the paper's numbers come from the code (paper-vs-code " * #hide
        "item A3; spec 10 §2.1) | $(aq("q2")) |", #hide
    "| Leader creation (D1) | the code: new one-site leaders inserted into " * #hide
        "followers until 25 % of the inventory (`akeeb_state`, S:64–75); planned " * #hide
        "variant `leaders = :reassign` (paper-vs-code item A1) " * #hide
        "| 25 % of the followers \"reassigned\" (p.5) " * #hide
        "| the 1559 cells in the authors' files come from the code (spec 10 §4 " * #hide
        "#23) | not an author question |", #hide
    "| Missed seeding draws (MD-1) | the authors' count (≈ 382 painted of 390 " * #hide
        "counted), no ghost cell allocated; variant `akeeb_state(; seeding = " * #hide
        ":retry)` paints exactly 390 | — (code: a draw on a leader leaves an " * #hide
        "empty \"ghost\" leader in the inventory, S:68–75) " * #hide
        "| emulates the released code (spec 10 §5.3.6) | $(aq("q7")) |", #hide
    "| Division timer (D3) | the code: clock > 75 + U{0…49}, redrawn every MCS " * #hide
        "(S:143–146) | one U(25, 125) draw per cycle (p.6) " * #hide
        "| the paper's numbers come from the code (paper-vs-code item A2) " * #hide
        "| not an author question |", #hide
    "| Competent followers (D4) | the code: Bernoulli(PP) per follower (S:131) " * #hide
        "| a subset of size PP × N_FC (p.6) | the paper's numbers come from the " * #hide
        "code (spec 10 §2.4) | not an author question |", #hide
    "| Growth (D5) | the code: every follower grows while its target is below 20 " * #hide
        "(S:113–115) | f_grow only (Table 1) | the paper's numbers come from the " * #hide
        "code (spec 10 §2.4) | not an author question |", #hide
    "| Connectivity (D7) | a hard constraint, plus no extinction " * #hide
        "| not mentioned (code: penalty 10⁵ on copies that break the losing cell's " * #hide
        "8-ring arc, X:29–31) | e^(−10⁴) at T = 10: the soft penalty is never " * #hide
        "paid; the plugin also protects one-site cells (spec 10 §7.1 P2) " * #hide
        "| not an author question |", #hide
    "| Closed bottom edge (D7) | ring positions off the lattice read as nothing " * #hide
        "| not mentioned (code: CompuCell3D reads ring positions off the lattice " * #hide
        "as the cell at pixel (0, 0, 0)) | a CompuCell3D source artifact we do not " * #hide
        "reproduce; suspected small, affects bottom-wall cells only; unmeasured " * #hide
        "| not an author question |", #hide
    "| Metrics (D12–D17) | the code (`akeeb_observables`, spec 10 §5.3.3 O1–O8): " * #hide
        "per-column areas above the lowest main top; no spline; `distance = 10` " * #hide
        "then merge `> 15`; singles = leaders only; FC-seeded clusters " * #hide
        "(S:458–671); planned: paper-definition observables (paper-vs-code item " * #hide
        "A4) | invasive area = main-tumor volume; infiltrative = convex hull; " * #hide
        "spline-smoothed front; fingers ≥ 20 px apart; singles of either kind; " * #hide
        "leader-only satellites counted | the paper's numbers reproduce only from " * #hide
        "the code's quantities (spec 10 §7 D12) | $(aq("q5")) |", #hide
    "| Main-tumor seed row (D19) | the code: x ∈ 1:499, y = 2 (1-based; S:496, x ∈ " * #hide
        "0…498) | all cells at y = 1 (p.7) | negligible | not an author question |", #hide
    "| Time (A6) | 701 MCS, read as the authors' 700 | 700 MCS (p.4); code: 701 " * #hide
        "steps, sweep first (X:15) | settled by the authors' MCS-0 data (spec 10 " * #hide
        "§5.3.2) | not an author question |", #hide
    "| μ default (A5) | 24 (`μ` keyword) | λ = 24 for the sample; code 24 (S:25) " * #hide
        "| none (paper-vs-code item A5) | not an author question |", #hide
    "| RNG (D11) | `StableRNG` layouts, counter-based Potts streams; seeds listed " * #hide
        "in the Details (`seed`) | seeds 0–9 (p.6); the code sets no seed " * #hide
        "| ensemble agreement only | not an author question |", #hide
    "| CC3D version (D9) | CC3D 4.6.0 semantics | 4.6.0 (p.3); XML header 4.3.1 " * #hide
        "(X:1) | which release produced the runs (spec 10 §7) | $(aq("q3")) |", #hide
] #hide
Markdown.parse(join(dev_rows, "\n")) #hide

# ### Verdicts at a glance

let #hide
    ## the page at FULL, with its parked V-A6 row replaced by the full sweep's V-A6 #hide
    ## and V-A7 rows #hide
    rows = [ #hide
        filter(r -> r["target"] != "V-A6 phenotype fractions", rec_page); #hide
        filter(r -> r["class"] == "FULL", rec_sweep) #hide
    ] #hide
    function fam(t) #hide
        if t == "default μ" #hide
            return "μ default" #hide
        elseif startswith(t, "invariants") #hide
            return "per-run invariants" #hide
        else #hide
            return match(r"^(V-[AC]\d+)", t)[1] #hide
        end #hide
    end #hide
    what = Dict( #hide
        "μ default" => "default λ = 24", "V-A0" => "front after one sweep", #hide
        "V-A1" => "inventory, leaders, divisions", #hide
        "V-A2" => "six metrics at P1–P8", #hide
        "V-A3" => "fingers, singles, clusters over the PP = 0.5 slice", #hide
        "V-A4" => "invasive and infiltrative over the slice; order; ratios", #hide
        "V-A5" => "cluster incidence and size", #hide
        "V-A6" => "phenotype fractions, full sweep", #hide
        "V-A7" => "PP barely matters (P9; full-sweep r)", #hide
        "V-A8" => "cluster composition", "V-A9" => "leader speed", #hide
        "V-A10" => "morphology (videos)", #hide
        "V-A11" => "time course at P1", "V-C1" => "PP = 0 control", #hide
        "V-C2" => "λ = 0 control", #hide
        "per-run invariants" => "infiltrative ≥ invasive, detached ≥ singles" #hide
    ) #hide
    order = unique(fam(r["target"]) for r in rows) #hide
    cnt(k) = count(r -> r["result"] == k, rows) #hide
    function summ(f) #hide
        rs = filter(r -> fam(r["target"]) == f, rows) #hide
        nf = count(r -> r["result"] == "FAIL", rs) #hide
        np = count(r -> r["result"] == "PASS", rs) #hide
        res = if nf > 0 #hide
            "$np PASS, **$nf FAIL**" #hide
        elseif np == length(rs) #hide
            "all PASS" #hide
        else #hide
            join( #hide
                [ #hide
                    "$(count(r -> r["result"] == k, rs)) $k" #hide
                        for k in unique(r["result"] for r in rs) #hide
                ], #hide
                ", " #hide
            ) #hide
        end #hide
        return "| $f | $(get(what, f, "")) | $(length(rs)) | $res |" #hide
    end #hide
    head = [ #hide
        rec(rec_page, "V-A2 P6 invasive"), rec(rec_page, "V-A2 P6 infiltrative"), #hide
        rec(rec_page, "V-A2 P1 invasive"), #hide
        rec(rec_page, "V-A1 (c) divisions by MCS 700"), #hide
        rec(rec_page, "V-A4 order of invasive area"), #hide
        rec(rec_page, "V-A5 cluster incidence, all"), #hide
        rec(rec_sweep, "V-A6 Multimodal fraction"), #hide
        rec(rec_sweep, "V-A7 r(PP, invasive), full sweep"), #hide
        rec(rec_page, "V-C2 λ = 0: no cluster"), #hide
    ] #hide
    cell(x) = replace(x, "|" => "\\|") #hide
    Markdown.parse( #hide
        "**$(cnt("PASS")) PASS, $(cnt("FAIL")) FAIL, $(cnt("PARKED")) " * #hide
            "PARKED, $(cnt("reported")) reported.** The two FAIL rows are one " * #hide
            "deviation: at P6 no cell detaches, so invasive and infiltrative area " * #hide
            "are the same quantity.\n\n| Target | Checks | Rows | Result " * #hide
            "|\n|---|---|---|---|\n" * #hide
            join(summ.(order), "\n") * "\n\n" * #hide
            "Headline rows:\n\n| Target | Authors / paper | Ours | Tolerance " * #hide
            "| Result |\n|---|---|---|---|---|\n" * #hide
            join( #hide
            [ #hide
                "| $(cell(r["target"])) | $(cell(r["paper"])) | $(cell(r["ours"])) " * #hide
                    "| $(cell(r["tolerance"])) | " * #hide
                    (r["result"] == "FAIL" ? "**FAIL**" : r["result"]) * " |" #hide
                    for r in head #hide
            ], "\n" #hide
        ) #hide
    ) #hide
end #hide

# Every row, with its tolerance, is under Validation below.
#
# ### The full-run videos
#
# Replicate 1 at each of our phenotype points (P4 is the paper's named bulk point, p.11; P1
# is the authors' sample run; P5 and P6 are our on-grid choices), 500 × 300, 701 MCS, every
# 10 MCS. Leaders are red and followers green, colored by type on a white matrix, without
# cell outlines. P6 is the failing point. The points (J_LF, λ, PP) are P1 = (2, 24, 0.5),
# P4 = (−2, 15, 0.5), P5 = (5, 3, 0.5) and P6 = (−2, 6, 0.5).
#
# The files are on the pre-release
# [`reproductions-2026-10-07-akeeb`](https://github.com/PraneethMerugu/PottsDynamics.jl/releases/tag/reproductions-2026-10-07-akeeb).
#
# !!! warning "Reduced run"
#     The docs build runs a reduced ensemble (`POTTS_FULL_REPRODUCTION` unset): 4 runs at
#     the reference point and 2 at each control point. Only the rows of class SMOKE+FULL
#     carry a verdict there; the tables below are a smoke check, not validation. The full
#     run (`POTTS_FULL_REPRODUCTION=true`) runs the spec's ensembles: 10 runs at each of
#     nine parameter points and 10 at each of the 121 points of the PP = 0.5 slice. The
#     committed full-run record is `lib/PottsModels/reproductions/data/10/full-2026-10-07/`
#     (verdicts, time series, provenance). It holds the page at FULL and a separate
#     13,310-run sweep of the whole (J_LF, λ, PP) grid for V-A6 and the full-sweep form of
#     V-A7; "The full run" below reads its verdicts from there.
#
# ### Paper and sources
#
# - S. Akeeb, A.I. Marcus, Y. Jiang, "Clusters, fingers, and singles: A mechanical
#   landscape of tumor invasion", *PLoS Comput. Biol.* **22**(9), e1014747 (2026).
#   doi:[10.1371/journal.pcbi.1014747](https://doi.org/10.1371/journal.pcbi.1014747).
#   Read in the version of record (24 pp.). Erratum status: none known; not checked against
#   the journal's correction notices.
# - Released code and data: `https://github.com/Jiang-Lab/Leader_Follower_Invasion_Model`
#   at commit `0b9673faa736b2ee54bb200142546ade9e841093` (21 Nov 2025). The model
#   is `Implementation/Main_Simulation_Scan/cclc_math_path/Simulation/` (`CCIecm.xml`,
#   `CCIecmSteppables.py`, `CCIecm.py`; cited as X:, S: and P: with line numbers). The
#   paper gives a second URL (`Tumor_Invasion_Model`, p.7), not read (spec 10 §1).
# - The authors' data, which this page is validated against (spec 10 §5.3.1):
#   - **A**, `Data/invasion_metrics.csv`: 13,310 runs of the full scan (11 J_LF × 11 λ ×
#     11 PP × 10 replicates; 5 rows blank), metrics at MCS 700. The paper's text numbers
#     come from A.
#   - **B**, `Data/Invasion_Metrics_By_MCS/invasion_metrics_{0..700}_mcs.csv`: an
#     independent sweep with snapshots every 100 MCS.
#   - **C**, `Data/NEW/`: a third independent sweep, with per-cluster compositions
#     (`cluster_data.csv`).
# - Spec: `docs/design/research/model-specs/10_akeeb_invasion.md` (§2 mechanics, §5
#   validation targets, §5.3 the pre-registration audit, §7 paper–code differences).
# - Reproducibility grade: **A**. The CompuCell3D XML and steppables are released, and so
#   is the full sweep output (model-specs README §1).
#
# The paper maps how leader–follower adhesion J_LF, leader chemotaxis λ and the
# proliferation fraction PP decide how a slab of cells invades: not at all, as single
# cells, as fingers of the bulk, or in several modes at once with detached clusters. This
# page reproduces the per-point ensemble statistics of the authors' own runs at nine
# parameter points, the time course at the reference point, the sweep-level marginals of
# the PP = 0.5 slice, the cluster compositions, and two negative controls (no
# proliferation, no chemotaxis).

# ### The model, term by term
#
# Eq. (1), p.4:
#
# ```math
# H = \sum_{\langle i,j\rangle} J(\tau(\sigma_i), \tau(\sigma_j))
#   \,(1 - \delta_{\sigma_i\sigma_j})
#   + \sum_\sigma \lambda_V (V_\sigma - V_{T,\sigma})^2
#   - \sum_x \lambda\, c(x)\,\delta_{\sigma(x),\mathrm{LC}}
# ```
#
# The released code implements the third term as CompuCell3D's default (Merks)
# chemotaxis, not as written (spec 10 §2.1, D6). The model follows the code:
#
# | Paper / code | `AkeebInvasion` statement |
# |---|---|
# | contact term, 8 neighbors (`<NeighborOrder>2</NeighborOrder>`, X:59) | `contacts => J[kind, neighbor_kind]` on `Lattice((500, 300); boundary = (Periodic(), Closed()), neighborhood = Moore(1))` |
# | volume term, λ_V = 2, target 10 (S:86–88) | `cells => λᵥ * (volume - V_target)^2` |
# | chemotaxis: ΔH = −λ[c(target) − c(source)] when the copying or the replaced cell is a leader (CC3D 4.6.0 `ChemotaxisPlugin`, X:66–73) | `@drive copy => ifelse((kind[new] == leader) \|\| (kind[old] == leader), -μ * (cue[target] - cue[source]), 0.0)` |
# | static cue c(x, y) = y (S:78–83; p.6) | the per-site variable `cue`, the default `position[2] − 1` (coordinates from 1) |
# | `Connectivity` penalty 10⁵ (X:29–31), which also keeps one-site cells alive | `@constraint connectivity(leader, follower)` and `@constraint no_extinction` |
# | copies from the 4 nearest neighbors (`<NeighborOrder>1</NeighborOrder>`, X:17) | `@neighborhoods proposal = VonNeumann(1)` |
# | Metropolis at T = 10, Eq. (2), p.4 | `@sweep Metropolis(; temperature = T)` |
# | followers' target grows 0.015 per MCS while below 20 (S:111–115) | `@after_mcs V_target ~ ifelse(Pre(V_target) < V_max, Pre(V_target) + rate, Pre(V_target))` |
# | clock +1 per MCS; divide when volume > 20 and clock > 75 + U{0…49}, redrawn every MCS (S:136–147) | `@after_mcs clock ~ …` and `@divide cells(follower) when = … (clock > clock_min + clock_spread * rand())` |
# | random division plane; target halved, clocks reset (S:151–163) | `along = RandomPlane(), V_target => Halve(), clock => 0.0` |
#
# The authors' 2D XMLs set the connectivity `<Penalty>` to 10⁵, which CompuCell3D 4.3.1 and
# 4.6.0 honor, so it acts as a veto at T = 10; CompuCell3D 4.7.0 and later ignore the value
# and use a hard-coded 64, so re-running the XML on current CompuCell3D gives a soft penalty
# of about 1.7 × 10⁻³ acceptance per violation at T = 10.
#

# The listing above is the shipped constructor. Both compile to the same code and give the same
# run, cell for cell:

let small = akeeb_state(; lattice = (99, 60)), alg = SequentialCPM(;
        proposal = VonNeumann(1)
    )
    function run(M)
        return solve(
            PottsProblem(
                M(; name = :akeeb, lattice = (99, 60)), small, (0, 701);
                capacity = 1000, seed = 7
            ), alg; save_everystep = false
        )
    end
    a, b = run(AkeebInvasion), run(PottsModels.AkeebInvasion)
    ownership(a.u[end]) == ownership(b.u[end]) && a.stats.lifecycle.divisions ==
        b.stats.lifecycle.divisions > 0
end

# The published constructor carries the defaults; the scan parameters J_LF, λ and PP are
# set per run:

base = PottsProblem(
    PottsModels.AkeebInvasion(; name = :akeeb), akeeb_state(; seed = 1),
    (0, 701); capacity = 4000, seed = 1
)
par(name) = getp(base, name)(base)
J = par(:J)
parameters_md = """
| Symbol | Value | Units | Meaning | Source | Status |
|---|---|---|---|---|---|
| lattice | 500 × 300, x periodic, y closed | sites (1 site ≈ 2.5 µm) | domain | p.4, Table 1; X:14, X:18–19 | stated (y wall: code only) |
| T | $(par(:T)) | energy | temperature | Table 1; X:16 | stated |
| `J_ML`, `J_MF` | $(J[1, 2]), $(J[1, 3]) | energy | medium–leader, medium–follower | Table 1; X:53, X:56 | stated |
| `J_LL`, `J_FF` | $(J[2, 2]), $(J[3, 3]) | energy | leader–leader, follower–follower | Table 1; X:57, X:55 | stated |
| J_LF | $(J[2, 3]) (default); scanned over −5…5 | energy | leader–follower adhesion | p.6, Table 1; S:37 | stated |
| λ_V | $(par(:λᵥ)) | energy / site² | volume constraint | p.6, Table 1; S:88 | stated |
| V_T (start) | 10 | sites | target volume | p.6, Table 1; S:87 | stated |
| λ (`μ`) | $(par(:μ)) (default); scanned over 0, 3, …, 30 | energy / site | leader chemotaxis | p.6, Table 1; S:25, S:38 | stated; default 24 = the reference sample (paper-vs-code item A5) |
| f_grow | 0.015 | sites / MCS | follower target growth while < V_max | Table 1; S:20, S:111–115 | rate stated; cap and "all followers" code only |
| V_max | $(par(:V_max)) | sites | growth cap and division size | p.6; S:113, S:143 | stated |
| clock gate | > $(par(:clock_min)) + $(par(:clock_spread)) U, fresh U each MCS | MCS | division timer | S:143–146 (paper: U(25, 125), p.6) | code (D3) |
| PP (`pp`) | $(par(:pp)) (default); scanned over 0…1 | — | P(follower has a clock), per follower | p.6, Table 1; S:131 | stated (paper: a fixed-size subset, D4) |
| leaders | 25 % of the counted inventory | — | one-site leaders inserted into followers | p.5; S:64–75 | code (D1, MD-1) |
| duration | 701 sweeps, measured as "MCS 700" | MCS | — | p.4, p.7; X:15 | stated; mapping from the data (spec 10 §5.3.2) |
"""
Markdown.parse(parameters_md)

# **Units and time.** Lengths are lattice sites, areas are px² (the paper's µm² are px² ×
# 6.25). One MCS is N copy attempts, N the number of sites, as in CompuCell3D (p.4). Each
# CompuCell3D step is a sweep followed by growth and division, and the authors' "MCS t"
# snapshot comes after t + 1 sweeps: its MCS-0 invasive area is never 0 in 13,310 runs,
# though the start is flat (spec 10 §2.2, §5.3.2). So the authors' MCS t is our state
# after t + 1 MCS, and every comparison below follows that rule.

ours(t) = t + 1                         # our MCS for the authors' snapshot t
nothing #hide

# ### Build and run
#
# One run at the reference point (J_LF, λ, PP) = (2, 24, 0.5), the authors' sample run,
# for 701 MCS on the CPU, timed after a warm-up:

alg = SequentialCPM(; proposal = VonNeumann(1))
function run_prob(point, seed; tmax = 701)
    return remake(
        base; u0 = akeeb_state(; seed),
        p = [:μ => point[2], :J => akeeb_contacts(point[1]), :pp => point[3]], seed,
        tspan = (0, tmax)
    )
end
## warm-up (compilation)
solve(run_prob((2.0, 24.0, 0.5), 1; tmax = 2), alg; save_everystep = false)
t_one = @elapsed sol_one = solve(run_prob((2.0, 24.0, 0.5), 1), alg; save_everystep = false)
const MACHINE =
    "$(strip(Sys.cpu_info()[1].model)) ($(Sys.MACHINE)), CPU backend, one thread"
Markdown.parse(
    "One run, 500 × 300, 701 MCS, `SequentialCPM`: " *
        "**$(round(t_one; digits = 1)) s** on $MACHINE \
            ($(sol_one.stats.lifecycle.divisions) divisions)."
)

# The scan is ordinary parameter `remake`: a contact table and a chemotaxis strength per
# point. The bulk point P4 (−2, 15, 0.5), named in the paper (p.11), and the variant seeding
# that paints the full 390 leaders:

prob_bulk = remake(base; p = [:J => akeeb_contacts(-2.0), :μ => 15.0])
op_retry = akeeb_state(; seeding = :retry)
count(==(:leader), op_retry[2].second), count(==(:leader), akeeb_state()[2].second)

# #### Measurement (spec 10 §5.3.3, O1–O8)
#
# `akeeb_observables(u)` is the authors' metric code at one state: the main tumor is the
# set of cells connected (by von Neumann contacts, x periodic) to the cells in the
# authors' row y = 1 (our y = 2); the invasive and infiltrative areas integrate the
# per-column tops of the main tumor and of any cell above the main tumor's lowest top;
# fingers are SciPy 1.7 `find_peaks(prominence = 10, distance = 10, width = 5)` on the
# main-tumor profile followed by the authors' merge (`PottsModels.Analysis`);
# singles are leaders with no neighbor above the main tumor's lowest cell
# centroid; detached cells are all cells outside the main tumor above that line; clusters
# are components outside the main tumor of at least two cells with at least one
# follower.

akeeb_observables(sol_one.u[end])

# ### Validation
#
# #### Pre-registered targets
#
# The targets are spec 10 §5.2 as audited in §5.3 (12 READY rows, 3 PARKED). Pass rules
# (§5.3.3):
#
# - **R1** (per point): `|μ_B − μ_A| ≤ max(3·√(s_A²/n_A + s_B²/n_B), 0.10·|μ_A|, f_m)`, with
#   `f_m` = 0 for areas and 1.0 for the counts (singles, fingers, detached, clusters). A is
#   the authors' reference, B our ensemble.
# - **R2** (slice marginal): R1 with SE = SD_runs/√N on both sides.
# - **R3** (incidence): `|p_B − p_A| ≤ max(3·√(p_A(1−p_A)/N_A + p_B(1−p_B)/N_B), 0.05)`.
#
# The rules pass the authors' independent ensembles against each other (R1: B and C
# against A at P1–P8, 96/96; B against C over MCS 0–500, 24/24; R2, R3 on B and C against
# A); the test `lib/PottsModels/test/reproductions/10_akeeb_tests.jl` repeats that
# check when the data are on disk. Verdict classes: **SMOKE+FULL** rows bind in both
# builds; **FULL** rows bind only in the full run and are reported as "in band" or "out
# of band" here.
#
# | Target | Source | Pass rule (spec 10 §5.2, §5.3.5) | Class | Status |
# |---|---|---|---|---|
# | V-A0 one-sweep front at P1: invasive 499.4 ± 5.3 px², infiltrative = invasive, counts 0 | B, MCS 0 | R1, ours n = 10 × 1 MCS; a state before any sweep (0) must fail | SMOKE+FULL | READY |
# | V-A1 (a) 1169 followers (3 × 3 tiles, last column 2 × 3); leader inventory 390 | sample `CellCount_2_24_0.5.csv`; S:64–75; X:121–131 | exact (inventory as counted, MD-1) | SMOKE+FULL | READY |
# | V-A1 (b) leaders never divide and are never lost | S:124–163 | exact | SMOKE+FULL | READY |
# | V-A1 (c) divisions by the MCS-700 snapshot: 578 | sample (2137 − 1559) | \|mean − 578\| ≤ 55 (n = 10; reduced build n = 4) | SMOKE+FULL | READY |
# | V-A2 six metrics at P1–P8 | A (§5.3.4) | R1, 48 tests, n = 10 per point | FULL | READY |
# | V-A3 fingers, singles, clusters marginals over the PP = 0.5 slice | A slice; p.10–11 | R2, 1210 runs | FULL | READY |
# | V-A4 invasive and infiltrative marginals | A slice; p.10 | R2 on seven means; [−1, 2] > (> 2) > (≤ −2) strictly; both λ ratios within ±15 % | FULL | READY |
# | V-A5 cluster incidence 28.3 % (N 1209), 71.5 % at λ ≥ 24 (N 330); 4.85 ± 0.24 when present | A slice; p.10–11 | R3; R2 | FULL | READY |
# | V-A6 phenotype fractions 22 / 1 / 23 / 54 % | p.13, Fig. 5B; A classified (13,263 runs) | the area-equality classifier `akeeb_phenotype` (provisional, spec 10 §5.3.5) on the full sweep, 13,310 runs; R3 per phenotype | FULL record | READY (un-parked) |
# | V-A7 PP barely matters: P1, P7, P9 each match their own reference | A; p.10–11 | R1 (P9 adds 6 tests) | FULL | READY |
# | V-A7 (full sweep) \|r(PP, metric)\| < 0.05 for the six metrics | A; p.10–11 (\|r\| < 0.03) | the full sweep, 13,310 runs | FULL record | READY |
# | V-A8 cluster composition: P1 mean size 5.79 (SD 3.75, 75 clusters), leader fraction 0.578; P2 5.56 (3.71, 143), 0.517 | C `cluster_data.csv` | R1 with clusters as the units; pooled leader fraction ± 0.10 | FULL | READY |
# | V-A8 (paper) mean ≈ 7 cells, 60–70 % leaders, median 4 L / 3 F | p.14–17 | — | — | **PARKED** (not reproducible from the release; author question 8) |
# | V-A9 leader speed 0.4 px/MCS at λ = 20 | p.6 | — | — | **PARKED** (undefined; author question 6) |
# | V-A10 morphology at 0, 350, 700 MCS per phenotype | Fig. 4 | videos, not gating | reported | READY (not gating) |
# | V-A11 time course at P1, MCS 100 / 300 / 500 | B | R1, 18 tests (the P1 runs, snapshotted) | FULL | READY |
# | V-C1 PP = 0 (P7): no division ever; live count constant | S:131; samples at PP = 0 | exact; control: every P1 run divides | SMOKE+FULL | READY |
# | V-C2 λ = 0 (P8): clusters 0 in every run; singles, fingers, detached mean ≤ 1 | A, all 1209 λ = 0 runs | exact (SMOKE+FULL); mean ≤ 1 (FULL); control: P8 fails P1's invasive R1 | SMOKE+FULL / FULL | READY |
# | per run: infiltrative ≥ invasive, detached ≥ singles | A, B, C | exact, every run and save | SMOKE+FULL | READY |
#
# The points (spec 10 §5.3.4), with their role in the authors' data:

const POINTS = (
    P1 = (2.0, 24.0, 0.5), P2 = (2.0, 30.0, 0.5), P3 = (5.0, 30.0, 0.5),
    P4 = (-2.0, 15.0, 0.5),
    P5 = (5.0, 3.0, 0.5), P6 = (-2.0, 6.0, 0.5), P7 = (2.0, 24.0, 0.0),
    P8 = (2.0, 0.0, 0.5), P9 = (2.0, 24.0, 1.0),
)
const ROLE = (
    P1 = "multimodal; the reference sample", P2 = "multimodal (p.11 representative)",
    P3 = "weak adhesion, high λ", P4 = "bulk (p.11 representative)",
    P5 = "single-cell (best on-grid point)",
    P6 = "no invasion", P7 = "V-C1 (PP = 0)", P8 = "V-C2 (λ = 0)", P9 = "V-A7 (PP = 1)",
)
const METRICS = (:invasive, :infiltrative, :singles, :fingers, :detached, :clusters)
const FLOOR = (;
    invasive = 0.0, infiltrative = 0.0, singles = 1.0, fingers = 1.0,
    detached = 1.0, clusters = 1.0,
)
## dataset A at MCS 700, mean and SD per metric (spec 10 §5.3.4; "= invasive" copies
## invasive)
const REF_A = (
    P1 = (
        (15734, 1362), (44029, 1669), (204.5, 9.3), (12.0, 1.2), (239.4, 11.1),
        (5.5, 2.3),
    ),
    P2 = (
        (12903, 1185), (50860, 1827), (246.8, 9.8), (10.4, 1.3), (312.2, 14.1),
        (11.2, 2.7),
    ),
    P3 = ((4771, 935), (54495, 981), (290.3, 6.7), (4.5, 1.1), (320.5, 12.2), (1.4, 1.1)),
    P4 = ((4897, 826), (4897, 826), (0, 0), (4.2, 1.5), (0, 0), (0, 0)),
    P5 = ((2707, 282), (2950, 289), (6.7, 2.4), (0.7, 0.8), (6.7, 2.4), (0, 0)),
    P6 = ((2155, 261), (2155, 261), (0, 0), (0.1, 0.3), (0, 0), (0, 0)),
    P7 = (
        (15319, 1873), (46006, 1286), (204.3, 7.9), (11.1, 1.4), (249.9, 16.1),
        (7.0, 2.1),
    ),
    P8 = ((1963, 300), (1963, 300), (0, 0), (0, 0), (0, 0), (0, 0)),
    P9 = (
        (16493, 2294), (42656, 2889), (201.8, 6.4), (11.7, 1.9), (228.4, 12.5),
        (4.5, 1.8),
    ),
)
const N_A = 10
## dataset B at P1 (spec 10 §5.3.4 time course), n = 10
const REF_B = Dict(
    0 => ((499.4, 5.3), (499.4, 5.3), (0, 0), (0, 0), (0, 0), (0, 0)),
    100 => ((3666, 515), (3765, 499), (3.2, 1.5), (3.8, 1.1), (3.2, 1.5), (0, 0)),
    300 => ((9261, 1576), (12657, 1708), (57.7, 4.5), (9.3, 1.6), (58.8, 5.3), (0.1, 0.3)),
    500 => (
        (15108, 933), (28345, 1187), (139.2, 7.1), (10.8, 1.3), (148.1, 6.3),
        (1.4, 0.5),
    )
)
const N_B = 10
const DIVISIONS, DIVISIONS_TOL = 578, 55                     # V-A1 (c)
const SETS = (
    J_mid = k -> -1 <= k[1] <= 2, J_strong = k -> k[1] <= -2, J_weak = k -> k[1] > 2,
    λ_high = k -> k[2] >= 20, λ_low = k -> k[2] < 10, λ_24 = k -> k[2] >= 24,
)
const SET_TEXT = (
    J_mid = "J_LF ∈ [−1, 2]", J_strong = "J_LF ≤ −2", J_weak = "J_LF > 2",
    λ_high = "λ ≥ 20",
    λ_low = "λ < 10", λ_24 = "λ ≥ 24", all = "all",
)
## V-A3 / V-A4: (metric, set, mean, SE) over the PP = 0.5 slice of A (spec 10 §5.2)
const REF_SLICE = [
    (:fingers, :J_mid, 7.2, 0.24), (:fingers, :λ_high, 9.78, 0.15),
    (:fingers, :J_strong, 3.99, 0.22),
    (:fingers, :J_weak, 6.08, 0.2),
    (:singles, :J_weak, 175.94, 6.6), (:singles, :J_strong, 1.46, 0.22),
    (:singles, :J_mid, 52.94, 3.37),
    (:clusters, :J_mid, 1.63, 0.15), (:clusters, :J_weak, 1.77, 0.16),
    (:invasive, :J_strong, 5381, 206), (:invasive, :J_mid, 10301, 335),
    (:invasive, :J_weak, 6658, 192),
    (:invasive, :λ_high, 12173, 275), (:invasive, :λ_low, 2866, 53),
    (:infiltrative, :λ_high, 30351, 860), (:infiltrative, :λ_low, 3545, 133),
]
const RATIO = (invasive = 4.25, infiltrative = 8.56)
const INCIDENCE = ((:all, 0.283, 1209), (:λ_24, 0.715, 330))
const CLUSTERS_WHEN_PRESENT = (4.85, 0.24)
## V-A8, dataset C: mean size, per-cluster SD, number of clusters, pooled leader fraction
const REF_C = (P1 = (5.79, 3.75, 75, 0.578), P2 = (5.56, 3.71, 143, 0.517))
const SLICE = [(Float64(j), Float64(l), 0.5) for j in -5:5 for l in 0:3:30]
nothing #hide

## status of this page, read from git
page = joinpath(pkgdir(PottsModels), "reproductions", "10_akeeb.jl")
function git(args...)
    return try
        readchomp(Cmd(`git $args`; dir = dirname(page)))
    catch
        ""
    end
end
page_commit = git("log", "-1", "--format=%h %cs", "--", basename(page))
page_dirty = !isempty(git("status", "--porcelain", "--", basename(page)))
Markdown.parse(
    "This table was last changed in commit " *
        (isempty(page_commit) ? "(git unavailable)" : "`$page_commit`") *
        (page_dirty ? ", with uncommitted edits in this build" : "") * "."
)

# #### Ensembles
#
# Pre-registered seeds: run i at point Pk uses seed 10 000·k + i for both the start
# (`akeeb_state(; seed)` and the clocks of the problem) and the Monte Carlo stream; the
# V-A0 runs use 100 000 + i; run i at slice point j (J_LF-major order) uses
# 1 000 000 + 100·j + i.
# Every run is `SequentialCPM(; proposal = VonNeumann(1))`, saved at our MCS 1, 101,
# 301, 501 and 701 (the authors' 0, 100, 300, 500 and 700).

seed_of(k, i) = 10_000k + i
const SAVES = [1, 101, 301, 501, 701]
r2(μA, seA, μB, seB, f) = abs(μB - μA) <= max(3 * sqrt(seA^2 + seB^2), 0.1 * abs(μA), f)
function r3(pA, NA, pB, NB)
    return abs(pB - pA) <=
        max(3 * sqrt(pA * (1 - pA) / NA + pB * (1 - pB) / NB), 0.05)
end
sd(v) = length(v) > 1 ? std(v) : 0.0

## one record per run: observables at each save, keyed by the authors' MCS, and the
## division and leader bookkeeping of V-A1 (b) and V-C1
function ensemble(point, seeds; tmax = 701, saves = SAVES)
    prob_func(q, ctx) = run_prob(point, seeds[ctx.sim_id]; tmax)
    ens = solve(
        EnsembleProblem(base; prob_func), alg, EnsembleThreads();
        trajectories = length(seeds),
        saveat = saves
    )
    return map(enumerate(ens.u)) do (i, sol)
        kinds0 = layout(akeeb_layout(; seed = seeds[i]), (500, 300))[2].second
        u0, u1 = sol.u[findfirst(==(0), sol.t)], sol.u[end]
        L = findall(==(:leader), kinds0)
        lc = cell_kinds(u0)[first(L)]
        alive1 = falses(length(cell_kinds(u1)))
        for c in ownership(u1)
            c > 0 && (alive1[c] = true)
        end
        (;
            obs = Dict(
                Int(t) - 1 => akeeb_observables(sol.u[findfirst(==(t), sol.t)])
                    for t in saves
            ),
            divisions = sol.stats.lifecycle.divisions,
            live0 = length(unique(filter(>(0), vec(ownership(u0))))),
            live1 = count(alive1), ncells0 = length(kinds0), painted = length(L),
            leaders_kept = all(c -> cell_kinds(u0)[c] == lc && alive1[c], L) &&
                count(c -> alive1[c] && cell_kinds(u1)[c] == lc, eachindex(alive1)) ==
                length(L),
            final = i == 1 ? ownership(u1) : nothing,
        )        # replicate 1, for the video check
    end
end
values_at(runs, t, m) = [Float64(getproperty(r.obs[t], m)) for r in runs]

n_point = (name) -> if FULL
    10
elseif name === :P1
    4
elseif name in (:P7, :P8)
    2
else
    0
end
runs = Dict(
    name => ensemble(POINTS[name], seed_of.(k, 1:n_point(name)))
        for (k, name) in enumerate(keys(POINTS)) if n_point(name) > 0
)
runs_va0 = ensemble(POINTS.P1, 100_000 .+ (1:10); tmax = 1, saves = [1])
Markdown.parse(
    "Runs at each point ($(Threads.nthreads()) thread(s)): " *
        join(
        ["$name $(length(runs[name]))" for name in keys(POINTS) if haskey(runs, name)],
        ", "
    ) *
        "; V-A0: $(length(runs_va0)) one-MCS runs." *
        (FULL ? " The PP = 0.5 slice: 121 × 10 runs (below)." : "")
)

# Side by side with the authors' time course at P1 (dataset B, mean ± SD, n = 10; MCS 700
# from dataset A): our runs (mean ± SD) at the same snapshots.

fig = Figure(size = (900, 520))
for (j, m) in enumerate(METRICS)
    ax = Axis(
        fig[(j - 1) ÷ 3 + 1, (j - 1) % 3 + 1]; title = string(m),
        xlabel = "MCS (authors' count)"
    )
    tB = [0, 100, 300, 500]
    μB, sB = [REF_B[t][j][1] for t in tB], [REF_B[t][j][2] for t in tB]
    errorbars!(
        ax, [tB; 700] .- 8, [μB; REF_A.P1[j][1]], [sB; REF_A.P1[j][2]];
        color = :gray
    )
    scatter!(ax, [tB; 700] .- 8, [μB; REF_A.P1[j][1]]; color = :gray, marker = :diamond)
    ts = [0, 100, 300, 500, 700]
    v = [values_at(runs[:P1], t, m) for t in ts]
    errorbars!(ax, ts .+ 8, mean.(v), sd.(v); color = :red3)
    scatter!(ax, ts .+ 8, mean.(v); color = :red3)
end
Legend(
    fig[3, 1:3],
    [
        MarkerElement(; marker = :diamond, color = :gray),
        MarkerElement(; marker = :circle, color = :red3),
    ],
    ["authors (B; A at 700)", "ours, n = $(length(runs[:P1]))"]; orientation = :horizontal,
    framevisible = false
)
fig

# Replicate 1 at each of our phenotype points (V-A10, not gating; only P4 is a named paper
# point, p.11): the
# multimodal reference P1, bulk P4, single-cell P5 and no invasion P6, every 10 MCS.
# Leaders red, followers green, medium white, no cell outlines. Each video
# re-solves its point's replicate 1 with dense saves; saving does not change a run, which
# the last line checks against the ensemble where that replicate was run.

videos = String[]
for name in (:P1, :P4, :P5, :P6)
    k = findfirst(==(name), keys(POINTS))
    v = solve(run_prob(POINTS[name], seed_of(k, 1)), alg; saveat = 1:10:701)
    file = "10_akeeb_$(name).mp4"
    local fig, ax, plt = pottsplot(
        v; index = 1, color = :kind, boundaries = false, medium_color = :white,
        colormap = [:leader => :red3, :follower => :forestgreen],
        figure = (; size = (640, 420)), axis = (; title = "$name $(POINTS[name]): $(ROLE[name])")
    )
    record(fig, file, eachindex(v.t); framerate = 12) do i
        plt.index = i
    end
    haskey(runs, name) && @assert ownership(v.u[end]) == runs[name][1].final
    push!(videos, file)
end
# This build's videos are below. The full run's are release assets (the same seeds and
# rendering):
# [P1](https://github.com/PraneethMerugu/PottsDynamics.jl/releases/download/reproductions-2026-10-07-akeeb/10_akeeb_full-2026-10-07_P1_replicate1.mp4),
# [P4](https://github.com/PraneethMerugu/PottsDynamics.jl/releases/download/reproductions-2026-10-07-akeeb/10_akeeb_full-2026-10-07_P4_replicate1.mp4),
# [P5](https://github.com/PraneethMerugu/PottsDynamics.jl/releases/download/reproductions-2026-10-07-akeeb/10_akeeb_full-2026-10-07_P5_replicate1.mp4),
# [P6](https://github.com/PraneethMerugu/PottsDynamics.jl/releases/download/reproductions-2026-10-07-akeeb/10_akeeb_full-2026-10-07_P6_replicate1.mp4).
#
# ```@raw html
# <video src="../10_akeeb_P1.mp4" controls autoplay loop muted playsinline width="640"></video>
# <video src="../10_akeeb_P4.mp4" controls autoplay loop muted playsinline width="640"></video>
# <video src="../10_akeeb_P5.mp4" controls autoplay loop muted playsinline width="640"></video>
# <video src="../10_akeeb_P6.mp4" controls autoplay loop muted playsinline width="640"></video>
# ```

# #### The PP = 0.5 slice (full build only)

slice_runs = if FULL
    [
        (k = pt, runs = ensemble(pt, [1_000_000 + 100j + i for i in 1:10]; saves = [701]))
            for (j, pt) in enumerate(SLICE)
    ]
else
    nothing
end
function marginal(m, set)
    return [
        Float64(getproperty(r.obs[700], m)) for s in slice_runs
            if set === :all || SETS[set](s.k) for r in s.runs
    ]
end
Markdown.parse(
    if FULL
        "121 points × 10 runs at MCS 700 (authors' count)."
    else
        "Not run in the reduced build: the V-A3, V-A4 and V-A5 rows below are pending the \
            full run."
    end
)

# #### Pass/fail table

pf(ok) = ok ? "PASS" : "FAIL"
binding(class) = class == "SMOKE+FULL" || (class == "FULL" && FULL)
function verdict(ok, class)
    if ok === nothing
        return "pending full run"
    elseif class == "reported"
        return "reported"
    elseif binding(class)
        return pf(ok)
    else
        return "info: $(ok ? "in band" : "out of band")"
    end
end
fmt(x) = string(round(x; digits = abs(x) >= 100 ? 0 : 2))
rows = []
function addrow!(target, paper, ours, tol, class, ok)
    return push!(
        rows,
        (; target, paper, ours, tol, class, ok, result = verdict(ok, class))
    )
end

## μ default
addrow!(
    "default μ", "24 (S:25; paper-vs-code item A5)", string(par(:μ)), "= 24",
    "SMOKE+FULL", par(:μ) == 24.0
)

## V-A0 and its negative control
for (j, m) in enumerate(METRICS)
    v, (μA, sA) = values_at(runs_va0, 0, m), REF_B[0][j]
    addrow!(
        "V-A0 $m @ 0", "$μA ± $sA (B)",
        "$(fmt(mean(v))) ± $(fmt(sd(v))) (n = $(length(v)))",
        "± $(fmt(tol1(μA, sA, N_B, sd(v), length(v), FLOOR[m])))", "SMOKE+FULL",
        r1(μA, sA, N_B, mean(v), sd(v), length(v), FLOOR[m])
    )
end
before = [akeeb_observables(run_prob(POINTS.P1, s).u0).invasive for s in 100_000 .+ (1:10)]
addrow!(
    "V-A0 control: invasive before any sweep", "fails R1 (spec 10 §5.2)", fmt(mean(before)),
    "must fail", "SMOKE+FULL",
    !r1(499.4, 5.3, N_B, mean(before), sd(before), length(before), 0.0)
)

## V-A1 (a): the layouts of the P1 runs
layouts = [
    layout(akeeb_layout(; seed = seed_of(1, i)), (500, 300); report = true)
        for i in 1:length(runs[:P1])
]
inv_ok = all(layouts) do (point, report)
    t = only(r for r in report if r.type === :InsertUntil)
    kinds = point[2].second
    count(==(:follower), kinds) == 1169 && t.painted == count(==(:leader), kinds) &&
        t.painted + t.misses == t.counted && 390 <= t.counted <= 390 + t.misses
end
inventory = [only(r for r in rep if r.type === :InsertUntil) for (_, rep) in layouts]
addrow!(
    "V-A1 (a) followers; leader inventory", "1169; 390 (sample)",
    "1169; counted $(join(unique(getproperty.(inventory, :counted)), "/")), \
        painted $(fmt(mean(getproperty.(inventory, :painted))))",
    "exact", "SMOKE+FULL", inv_ok
)
## V-A1 (b), (c)
addrow!(
    "V-A1 (b) leaders never divide, never lost", "S:124–163",
    all(r -> r.leaders_kept, runs[:P1]) ? "all runs" : "violated",
    "exact", "SMOKE+FULL",
    all(
        r -> r.leaders_kept && r.live0 == r.ncells0 && r.live1 - r.live0 == r.divisions,
        runs[:P1]
    )
)
divs = [r.divisions for r in runs[:P1]]
addrow!(
    "V-A1 (c) divisions by MCS 700", "578 (one sample run)",
    "$(fmt(mean(divs))) ± $(fmt(sd(divs))) (n = $(length(divs)))",
    "± $DIVISIONS_TOL", "SMOKE+FULL", abs(mean(divs) - DIVISIONS) <= DIVISIONS_TOL
)

## V-A2 and V-A7: per point, per metric; points not run are pending
for name in keys(POINTS), (j, m) in enumerate(METRICS)
    row = name === :P9 ? "V-A7" : "V-A2"
    μA, sA = REF_A[name][j]
    if !haskey(runs, name)
        addrow!("$row $name $m", "$μA ± $sA (A)", "not run", "R1", "FULL", nothing)
        continue
    end
    v = values_at(runs[name], 700, m)
    addrow!(
        "$row $name $m", "$μA ± $sA (A)",
        "$(fmt(mean(v))) ± $(fmt(sd(v))) (n = $(length(v)))",
        "± $(fmt(tol1(μA, sA, N_A, sd(v), length(v), FLOOR[m])))", "FULL",
        r1(μA, sA, N_A, mean(v), sd(v), length(v), FLOOR[m])
    )
end

## V-A11: the P1 runs at the authors' 100, 300, 500
for t in (100, 300, 500), (j, m) in enumerate(METRICS)
    v, (μA, sA) = values_at(runs[:P1], t, m), REF_B[t][j]
    addrow!(
        "V-A11 $m @ $t", "$μA ± $sA (B)", "$(fmt(mean(v))) ± $(fmt(sd(v)))",
        "± $(fmt(tol1(μA, sA, N_B, sd(v), length(v), FLOOR[m])))", "FULL",
        r1(μA, sA, N_B, mean(v), sd(v), length(v), FLOOR[m])
    )
end

## V-A8: pooled cluster composition at P1 and P2
for name in (:P1, :P2)
    μA, sA, nA, fA = REF_C[name]
    if !haskey(runs, name)
        addrow!(
            "V-A8 $name mean cluster size; leader fraction",
            "$μA (SD $sA, $nA clusters); $fA (C)", "not run",
            "R1; ± 0.10", "FULL", nothing
        )
        continue
    end
    os = [r.obs[700] for r in runs[name]]
    sizes = Float64[
        l + f for o in os
            for (l, f) in zip(o.cluster_leaders, o.cluster_followers)
    ]
    frac = sum(o -> sum(o.cluster_leaders), os) / max(1, sum(sizes))
    ok = length(sizes) >= 2 &&
        r1(μA, sA, nA, mean(sizes), std(sizes), length(sizes), 0.0) && abs(frac - fA) <= 0.1
    addrow!(
        "V-A8 $name mean cluster size; leader fraction",
        "$μA (SD $sA, $nA clusters); $fA (C)",
        if length(sizes) >= 2
            "$(fmt(mean(sizes))) (SD $(fmt(std(sizes))), $(length(sizes)) \
                clusters); $(fmt(frac))"
        else
            "$(length(sizes)) clusters"
        end, "R1 (clusters as units); ± 0.10", "FULL", length(sizes) >= 2 ? ok : false
    )
end

## V-A3, V-A4, V-A5 over the slice
for (m, set, μA, seA) in REF_SLICE
    tag = m in (:invasive, :infiltrative) ? "V-A4" : "V-A3"
    if !FULL
        addrow!(
            "$tag $m, $(SET_TEXT[set])", "$μA ± $seA (A, SE)", "not run", "R2", "FULL",
            nothing
        )
        continue
    end
    v = marginal(m, set)
    addrow!(
        "$tag $m, $(SET_TEXT[set])", "$μA ± $seA (A, SE)",
        "$(fmt(mean(v))) ± $(fmt(std(v) / sqrt(length(v)))) (N = $(length(v)))",
        "R2", "FULL", r2(μA, seA, mean(v), std(v) / sqrt(length(v)), FLOOR[m])
    )
end
if FULL
    inv_mean(set) = mean(marginal(:invasive, set))
    addrow!(
        "V-A4 order of invasive area", "[−1, 2] > (> 2) > (≤ −2)",
        "$(fmt(inv_mean(:J_mid))) > $(fmt(inv_mean(:J_weak))) \
            > $(fmt(inv_mean(:J_strong)))", "strict", "FULL",
        inv_mean(:J_mid) > inv_mean(:J_weak) > inv_mean(:J_strong)
    )
    for m in (:invasive, :infiltrative)
        ρ = mean(marginal(m, :λ_high)) / mean(marginal(m, :λ_low))
        addrow!(
            "V-A4 $m ratio λ ≥ 20 / λ < 10", string(RATIO[m]), fmt(ρ), "± 15 %", "FULL",
            abs(ρ / RATIO[m] - 1) <= 0.15
        )
    end
    for (set, pA, NA) in INCIDENCE
        v = marginal(:clusters, set)
        p = count(>=(1), v) / length(v)
        addrow!(
            "V-A5 cluster incidence, $(SET_TEXT[set])", "$pA (N = $NA)",
            "$(fmt(p)) (N = $(length(v)))", "R3", "FULL",
            r3(pA, NA, p, length(v))
        )
    end
    present = filter(>=(1), marginal(:clusters, :λ_24))
    addrow!(
        "V-A5 clusters when present, λ ≥ 24", "4.85 ± 0.24 (SE)",
        "$(fmt(mean(present))) ± $(fmt(std(present) / sqrt(length(present))))",
        "R2", "FULL",
        r2(
            CLUSTERS_WHEN_PRESENT..., mean(present),
            std(present) / sqrt(length(present)), 1.0
        )
    )
else
    addrow!(
        "V-A4 order and ratios", "[−1, 2] > (> 2) > (≤ −2); 4.25, 8.56", "not run",
        "strict; ± 15 %", "FULL", nothing
    )
    addrow!(
        "V-A5 incidence and size when present", "28.3 %, 71.5 %; 4.85 ± 0.24",
        "not run", "R3; R2", "FULL", nothing
    )
end

## V-C1 and V-C2, with their controls
addrow!(
    "V-C1 PP = 0: no division, live count constant", "1559 on all 701 rows (samples)",
    "divisions $(join(unique(r.divisions for r in runs[:P7]), "/"))", "exact", "SMOKE+FULL",
    all(r -> r.divisions == 0 && r.live1 == r.live0, runs[:P7])
)
addrow!(
    "V-C1 control: P1 runs divide", "—", "min $(minimum(divs))", "> 0 in every run",
    "SMOKE+FULL", all(>(0), divs)
)
cl8 = values_at(runs[:P8], 700, :clusters)
addrow!(
    "V-C2 λ = 0: no cluster", "0 in all 1209 λ = 0 runs (A)", "max $(fmt(maximum(cl8)))",
    "0 in every run", "SMOKE+FULL",
    all(iszero, cl8)
)
addrow!(
    "V-C2 control: P1 runs form clusters", "—",
    "max $(fmt(maximum(values_at(runs[:P1], 700, :clusters))))", "> 0 in some run",
    "SMOKE+FULL", any(>(0), values_at(runs[:P1], 700, :clusters))
)
for m in (:singles, :fingers, :detached)
    v = values_at(runs[:P8], 700, m)
    addrow!("V-C2 λ = 0: mean $m", "0 (A)", fmt(mean(v)), "≤ 1", "FULL", mean(v) <= 1)
end
inv8 = values_at(runs[:P8], 700, :invasive)
addrow!(
    "V-C2 control: P8 invasive against P1's reference", "15734 ± 1362 (A, P1)",
    fmt(mean(inv8)), "must fail R1", "SMOKE+FULL",
    !r1(REF_A.P1[1]..., N_A, mean(inv8), sd(inv8), length(inv8), 0.0)
)

## per-run invariants
allruns = [runs_va0; reduce(vcat, collect(values(runs)))]
FULL && append!(allruns, reduce(vcat, [s.runs for s in slice_runs]))
inv_all = all(
    r -> all(o -> o.infiltrative >= o.invasive && o.detached >= o.singles, values(r.obs)),
    allruns
)
addrow!(
    "invariants: infiltrative ≥ invasive, detached ≥ singles", "every run of A, B, C",
    "$(length(allruns)) runs, every save",
    "exact", "SMOKE+FULL", inv_all
)

## parked and reported rows
## V-A6 and the full-sweep V-A7: read from the committed full sweep (they need all 13,310
## runs, which no docs build makes); class "FULL record"
for r in rec_sweep
    (startswith(r["target"], "V-A6") || startswith(r["target"], "V-A7")) && r["class"] ==
        "FULL" || continue
    push!(
        rows, (;
            target = r["target"], paper = r["paper"], ours = r["ours"],
            tol = r["tolerance"], class = "FULL record",
            ok = r["result"] == "PASS", result = r["result"],
        )
    )
end
addrow!(
    "V-A8 (paper) cluster sizes", "≈ 7 cells, 60–70 % leaders (p.14–17)", "—", "—",
    "parked", nothing
)
addrow!("V-A9 leader speed", "0.4 px/MCS at λ = 20 (p.6)", "—", "—", "parked", nothing)
addrow!("V-A10 morphology", "Fig. 4", "videos above", "—", "reported", true)

heading = if FULL
    "Validation (full ensembles)"
else
    "**Smoke check (reduced) — not validation.** Only the SMOKE+FULL rows carry a verdict \
        here; the validation result is the pending full run."
end
display_result(r) = r.class == "parked" ? "PARKED" : r.result
Markdown.parse(
    """
    $heading

    | Target | Authors / paper | Ours | Tolerance | Class | Result |
    |---|---|---|---|---|---|
    """ * join(
        [
            "| $(r.target) | $(r.paper) | $(r.ours) | $(r.tol) | $(r.class) " *
                "| $(display_result(r)) |" for r in rows
        ],
        "\n"
    )
)

# Rows of class "FULL record" are read from the committed full sweep
# (`data/10/full-2026-10-07/verdicts_sweep.tsv`), whatever this build runs. Rows that fail
# or fall out of band:

failing = filter(r -> r.ok === false, rows)
Markdown.parse(
    if isempty(failing)
        "None in this run."
    else
        join(["- $(r.target): ours $(r.ours), tolerance $(r.tol)." for r in failing], "\n")
    end
)

# #### The full run (committed record)
#
# The verdicts of the full run, read from `data/10/full-2026-10-07/`. The page at
# FULL (`verdicts.tsv`) and the full sweep (`verdicts_sweep.tsv`) were run with the machine,
# threads and wall time below (`provenance.toml`, `sweep_provenance.toml`):

## top-level keys of a provenance file (tables such as `[first_session]` are not read)
function prov(file)
    return Dict(
        m[1] => m[2] for m in eachmatch(
                r"^(\w+) = \"?([^\"\n]*)\"?$"m,
                first(split(read(joinpath(rec_dir, file), String), "\n["))
            )
    )
end
pp, ps = prov("provenance.toml"), prov("sweep_provenance.toml")
tally = Dict(
    k => count(r -> r["result"] == k, rec_page)
        for k in unique(r["result"] for r in rec_page)
)
failing_rows = join(
    [
        "$(r["target"]) ($(r["ours"]) against $(r["paper"]))"
            for r in rec_page if r["result"] == "FAIL"
    ],
    "; "
)
Markdown.parse(
    """
    - **Page at FULL:** commit `$(pp["commit"][1:8])`, $(pp["cpu"]) ($(pp["machine"])), \
    CPU backend, $(pp["threads"]) threads, $(pp["wall_s"]) s wall time. Verdicts \
    (tally of the page as run, before V-A6 was \
    un-parked): $(join(["$(tally[k]) $k" for k in sort(collect(keys(tally)))], ", ")). \
    Failing: $failing_rows (one deviation; the deviations table).
    - **Full sweep:** commit `$(ps["commit"][1:8])`, $(ps["cpu"]) ($(ps["machine"])), CPU \
    backend, $(ps["threads"]) threads, $(ps["points"]) points × $(ps["replicates"]) \
    runs; $(ps["wall_s_last_session"]) s wall time for the last session (PP = \
    0.2–1.0; PP = 0.0 and 0.1 were written by an earlier session, see the \
    record's README).
    """
)

# Fig. 5B side by side: the phenotype fractions of the authors' dataset A (Fig. 5B values,
# NB:`Phenotypes.ipynb` cell 7, as recorded in `verdicts_sweep.tsv`) and of our full
# sweep, by the same classifier. R3's floor of 5 percentage points (Validation) makes the
# Single-cell comparison (≈ 1 %) unable to fail; the other three carry the verdict.

let names = ["none", "single", "bulk", "multimodal"],
        ## A's fractions, read from verdicts_sweep.tsv
        A = [parse(Float64, match(r"A ([0-9.]+) %", r["paper"])[1]) for r in va6]
    ph = [r["phenotype"] for r in rec_runs if r["phenotype"] != "unclassified"]
    ours = [100 * count(==(n), ph) / length(ph) for n in names]
    f = Figure(size = (520, 340))
    ax = Axis(
        f[1, 1]; ylabel = "% of classified runs",
        xticks = (1:4, ["No invasion", "Single-cell", "Bulk", "Multimodal"])
    )
    barplot!(
        ax, (1:4) .- 0.2, A; width = 0.38, color = :gray60,
        label = "authors (A, Fig. 5B)"
    )
    barplot!(
        ax, (1:4) .+ 0.2, ours; width = 0.38, color = :red3,
        label = "ours (full sweep)"
    )
    axislegend(ax; position = :lt, framevisible = false)
    f
end

# Reported, not gating: the paper's correlations and full-sweep marginals (p.10–11),
# which only the full sweep can compute, and the sweep's own PP = 0.5 slice as a second,
# independent replicate of V-A3 and V-A4. "info" rows carry no verdict; their bands are in
# the table.

Markdown.parse(
    """
    | Quantity | Paper / authors | Ours (full sweep) | Band | Result |
    |---|---|---|---|---|
    """ * join(
        [
            "| $(r["target"]) | $(r["paper"]) | $(r["ours"]) | $(r["tolerance"]) " *
                "| $(r["result"]) |" for r in rec_sweep if r["class"] == "info"
        ],
        "\n"
    )
)

# ### Known limitations and open questions
#
# Open questions on the paper and the released code (spec 10 §7; model-specs README §5):
#
# - Which classifier produced Fig. 5 and S1 Table? The released notebooks suggest that
#   Fig. 5B and S1 Table use the area-equality classifier (`ResultExtraction.ipynb` cell
#   3, first function) and Fig. 5A the probability map of the fingers/singles/clusters
#   classifier (spec 10 §5.3.5). The answer confirms or replaces V-A6's provisional
#   classifier.
# - Is the third term of Eq. (1) shorthand for CompuCell3D's per-copy chemotaxis? The
#   answer replaces the chemotaxis row of the deviations table.
# - Which repository and commit produced the 13,310 runs? The release holds three
#   independent sweeps, and no single one matches every number in the text (spec 10
#   §5.3.1). The answer fixes which dataset the per-point targets use.
# - Is the `NeighborTracker` adjacency the von Neumann rule the paper states (p.7)? The
#   answer confirms O1 or adds a variant.
# - How was the leader speed of 0.4 px/MCS measured, and were the off-grid λ = 5, 10, 20
#   runs separate? The answer unparks V-A9.
# - Did `new_cell` on missed seeding draws leave zero-site leaders in the published runs
#   (spec 10 §5.3.6)? The answer confirms the missed-draws row of the deviations table.
# - Which subset or weighting of clusters gives "mean ≈ 7 cells, 60–70 % leaders, median
#   4 L / 3 F" (p.14–17)? The released cluster tables give about 4.6 cells and 55 %
#   leaders. The answer unparks the paper's cluster values of V-A8.
#
# Answers are recorded as a new row in the deviations table and a dated changelog entry
# below.
#
# ### How to cite
#
# Cite Akeeb, Marcus & Jiang (2026) first, then PottsModels at the version and commit of
# this build:

build_commit = git("rev-parse", "--short", "HEAD")
build_dirty = !isempty(git("status", "--porcelain"))
Markdown.parse(
    "PottsModels $(pkgversion(PottsModels)), commit " *
        (isempty(build_commit) ? "(git unavailable)" : "`$build_commit`") *
        (build_dirty ? " with uncommitted changes" : "") * "."
)

# This is an independent reimplementation; it has not been reviewed or endorsed by the
# authors.
#
# | Date | Change | Reason |
# |---|---|---|
# | 2026-10-05 | First version: targets pre-registered from spec 10 §5.3 (reduced run) | pre-registration |
# | 2026-10-07 | Deviations table in the four-column form (ours, paper, suspected cause, author question), with the parked targets as rows; the timing names machine and backend; cells drawn without outlines. No target, tolerance or verdict changed | deviations as a table per model; the rendering policy |
# | 2026-10-07 | The full-run record (`data/10/full-2026-10-07/`): V-A6 un-parked with the provisional area-equality classifier and V-A7's full-sweep form, both read from the committed sweep; the V-A2 P6 deviation; reported correlations and marginals; links to the full-run videos | the run and rendering policy |
# | 2026-10-08 | Rewritten in the order shared by the paper-model pages: intro, the `@potts_model` code (checked against the shipped `AkeebInvasion`), a minimal run, the results (key figures against the paper and the authors' data from the record `data/10/full-2026-10-07/`, the full-run videos, a verdict summary, the deviations table) and this collapsed Details section with everything else; contact wording removed. No target, tolerance, seed or verdict changed | one layout for every paper-model page |
# | 2026-12-25 | Layout and prose only: the biology, the videos, a quickstart and the model come first; the figures name conditions instead of P1–P9; the deviations table, every verdict and the provenance are in this audit. Code comments that split the `@potts_model` listing are repaired. No target, tolerance, seed, run length, record or verdict changed | one showcase layout for every paper-model page |
#
# ```@raw html
# </details>
# ```
