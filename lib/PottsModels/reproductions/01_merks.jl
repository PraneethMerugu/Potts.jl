# # [Blood-vessel networks from chemotaxis (Merks et al. 2006, 2008)](@id model-merks)
#
# Endothelial cells on Matrigel secrete a chemoattractant and climb its gradient.
# Chemotaxis alone only gathers round cells into islands. What else do the cells need to
# build a vascular network? Two cellular Potts models give two answers. **Elongated cells**
# form a polygonal network that coarsens slowly, as in vitro (2006). **Contact inhibition**,
# chemotaxis only where a cell touches the matrix, lets a dispersed population form a
# network and a compact cluster sprout (2008).
#
# > **Paper reproduction** · Merks et al. (2006), *Dev. Biol.* **289**, 44–54,
# > doi:[10.1016/j.ydbio.2005.10.003](https://doi.org/10.1016/j.ydbio.2005.10.003), shipped
# > as [`Merks2006`](@ref) · Merks et al. (2008), *PLoS Comput. Biol.* **4**(9), e1000163,
# > doi:[10.1371/journal.pcbi.1000163](https://doi.org/10.1371/journal.pcbi.1000163), shipped
# > as [`Merks2008`](@ref) · all 37 pre-registered checks of the full run pass, one of them
# > only after its definition was amended; one curve of the 2008 paper's Fig. 7 differs
# > ([audit](@ref audit-merks))
#
# ## A network and a sprout at paper scale
#
# ```@raw html
# <div style="display:grid;grid-template-columns:1fr 1fr;gap:12px;">
#   <figure><video src="https://github.com/PraneethMerugu/PottsDynamics.jl/releases/download/reproductions-2026-10-08-merks/01_merks_full-2026-10-08_E1_std_s1001_cells.mp4" controls loop muted playsinline width="100%"></video>
#   <figcaption><b>Elongated cells build a network</b> (2006 model): 282 cells on 500 × 500 sites over 48 hours.</figcaption></figure>
#   <figure><video src="https://github.com/PraneethMerugu/PottsDynamics.jl/releases/download/reproductions-2026-10-08-merks/01_merks_full-2026-10-08_C3_r0_s3101_cells.mp4" controls loop muted playsinline width="100%"></video>
#   <figcaption><b>Contact inhibition makes a cluster sprout</b> (2008 model): 128 cells on 202 × 202 sites over 84 hours.</figcaption></figure>
# </div>
# ```
#
# ## Run this in 10 seconds
#
# One cluster of 128 cells sprouts for 600 MCS (5 hours) under the 2008 model. `remake`
# then removes contact inhibition with `χcc = 500`, and the same cluster stays compact. On
# an AMD Ryzen AI Max+ 395 (CPU, one thread) the two runs take about 6 s after compilation.

using PottsDynamics, PottsModels, CairoMakie
using PottsDynamics.Layouts
CairoMakie.activate!(type = "png") #hide

prob = PottsProblem(
    Merks2008(; name = :m8), layout(merks2008_sprout_layout(; seed = 1), (202, 202)), (0, 600);
    field_solver = ExplicitEuler(substeps = 15), seed = 1
)
sol = solve(prob, SequentialCPM(); saveat = 0:10:600)
compact = solve(remake(prob; p = [:χcc => 500.0]), SequentialCPM(); saveat = 600)

fig = Figure(; size = (760, 380))
for (j, (s, title)) in enumerate(
        ((sol, "contact inhibition: sprouts"), (compact, "no contact inhibition: compact"))
    )
    ax = Axis(fig[1, j]; title, aspect = DataAspect())
    hidedecorations!(ax)
    pottsplot!(ax, s; color = :cell, medium_color = :white, boundaries = false)
end
fig

# Each cell has its own color. `record` turns the saved states into a video:

fig, ax, plt = pottsplot(
    sol; index = 1, color = :cell, medium_color = :white, boundaries = false,
    figure = (; size = (420, 440)), axis = (; title = "Merks2008 sprout, 600 MCS")
)
record(fig, "01_merks_minimal.mp4", eachindex(sol.t); framerate = 15) do i
    plt.index = i
end
nothing #hide

# ```@raw html
# <video src="../01_merks_minimal.mp4" controls autoplay loop muted playsinline width="420"></video>
# ```
#
# ## The model at a glance
#
# The energy has a contact term, an area constraint and, in the 2006 model, a length
# constraint. The cells secrete a chemoattractant ``c`` that decays only in the matrix:
#
# ```math
# H = \sum_{\langle i,j\rangle} J(\tau_i, \tau_j)\,(1 - \delta_{\sigma_i\sigma_j})
#   + \lambda \sum_\sigma (a_\sigma - A)^2 + \lambda_L \sum_\sigma (l_\sigma - L)^2,
# \qquad
# \frac{\partial c}{\partial t} = D\,\nabla^2 c + \alpha\,[\text{cell}]
#   - \varepsilon\,c\,[\text{matrix}]
# ```
#
# | Biological mechanism | Paper | Statement in the model |
# |:---|:---|:---|
# | Cell–cell and cell–matrix adhesion | 2006 Eq. 1; 2008 Eq. 2 | `contacts => J[kind, neighbor_kind]` |
# | Cells keep their area | 2006 Eq. 1; 2008 Eq. 2 | `λ * (volume - A)^2` |
# | Cells are elongated (2006 only) | 2006 Eqs. 4, 5 | `λ_L * (major_length - L)^2` |
# | Secretion, diffusion and decay of the chemoattractant | 2006 Eq. 6; 2008 Eq. 1 | `@fields c = MerksField.merks2006(lattice) …` |
# | Chemotaxis up the gradient | 2006 Eq. 2; 2008 Eq. 3 | `@drive copy => …` with `χcM` |
# | Contact inhibition (2008 only) | 2008 Eq. 3 | the same `@drive`, with `χcc = 0` |
# | Cells do not break apart (2006 only) | 2006 p. 49 | `@drive copy => E₀ * …` |
#
# Both models are ordinary `@potts_model` definitions in `lib/PottsModels/src/merks.jl`.
# They are shown here condensed, with the docstrings and argument checks left out. Units are
# lattice units: one site is 2 µm and one MCS is 30 s.
#
# ```julia
# # the chemoattractant as a plain MTK PDESystem (module `MerksField`); its inputs `cell`, `ecm`
# # and `frame` are bound to kind tests where the model couples it with `@fields`
# function merks2006(lattice)
#     @parameters Dc = 0.75 α = 5.4e-3 ε = 5.4e-3  # diffusion, secretion, decay
#     eq = Dt(C) ~ Dc * laplacian(C) + α * cell(t, x, y) - ε * C * ecm(t, x, y)  # Eq. 6
#     return PDESystem([eq], [c(0, x, y) ~ 0.0, C ~ masked(frame(t, x, y), 0.0)],  # absorbing ring, as in the authors' code
#         lattice_domain(t, (x, y), lattice), [t, x, y], [C, cell(t, x, y), ecm(t, x, y), frame(t, x, y)], [Dc, α, ε];
#         name = :merks_field)
# end
#
# @potts_model Merks2006 begin
#     @structural_parameters begin
#         lattice = (500, 500)
#         rule = :soft                       # connectivity: :soft (penalty E₀) or :hard (veto)
#     end
#     @kinds medium endothelial border[frozen] # the border is a frozen frame cell
#     @parameters begin
#         T = 50.0; λ = 50.0; A = 100.0      # temperature; area strength and target area
#         λ_L = 5.0; L = 50.0                # length strength; target length ("about 100 µm")
#         E₀ = 5000.0                        # penalty for breaking a cell (p. 49: "E0 > 2000")
#         χcM = 1000.0; χcc = 1000.0; s = 0.0  # chemotaxis at cell–matrix / cell–cell copies; saturation
#         J[kind, kind] = [0.0 20.0 0.0; 20.0 40.0 100.0; 0.0 100.0 0.0]  # medium, endothelial, border
#     end
#     @lattice Lattice(lattice; boundary = Closed(), neighborhood = Moore(1))
#     @fields c = MerksField.merks2006(lattice) (MerksField.cell => kind == endothelial,  # the chemoattractant
#         MerksField.ecm => kind == medium, MerksField.frame => kind == border)
#     @neighborhoods proposal = Moore(1)
#     @energy begin                           # Eqs. 1, 4, 5
#         cells(endothelial) => λ * (volume - A)^2 + λ_L * (major_length - L)^2
#         contacts => J[kind, neighbor_kind]
#     end
#     # chemotaxis (Eq. 2), f(c) = c / (1 + s c), at every copy
#     @drive copy => -ifelse((old == 0) | (new == 0), χcM, χcc) *
#                    (c[target] / (1 + s * c[target]) - c[source] / (1 + s * c[source]))
#     if rule === :soft                       # the authors' ring test on the losing cell
#         @drive copy => E₀ * ((kind[old] == endothelial) & !((ring_arcs <= 1) | ((ring_cells == 2) & (ring_medium == 0))))
#     else
#         @constraint connectivity(endothelial; rule = ArcOrPair())
#     end
#     @schedule fields, sweep                 # the field steps before each sweep
#     @sweep Metropolis(; temperature = T)
# end
#
# @potts_model Merks2008 begin
#     @structural_parameters begin
#         lattice = (202, 202)
#         mode = :extension_retraction       # or :extension_only (2008 Eq. 4)
#     end
#     @kinds medium endothelial border[frozen]
#     @parameters begin
#         T = 50.0; λ = 25.0; A = 50.0
#         χcM = 500.0; χcc = 0.0; s = 0.0     # χcc = 0 is contact inhibition; χcc = χcM removes it
#         J[kind, kind] = [0.0 20.0 0.0; 20.0 40.0 100.0; 0.0 100.0 0.0]
#     end
#     @lattice Lattice(lattice; boundary = Closed(), neighborhood = NeighborOrder(4))  # 20 neighbors
#     # `MerksField.merks2008`: as `merks2006` with `α = ε = 0.03`, and off for the first `t_relax = 100`
#     # MCS (the authors' relaxation): `Dt(C) ~ ifelse(step_index(t) >= t_relax, rate, 0.0)`
#     @fields c = MerksField.merks2008(lattice) (MerksField.cell => kind == endothelial,
#         MerksField.ecm => kind == medium, MerksField.frame => kind == border)
#     @neighborhoods proposal = NeighborOrder(4)
#     @energy begin                           # no length term
#         cells(endothelial) => λ * (volume - A)^2
#         contacts => J[kind, neighbor_kind]
#     end
#     if mode === :extension_retraction       # 2008 Eq. 3
#         @drive copy => -ifelse((old == 0) | (new == 0), χcM, χcc) *
#                        (c[target] / (1 + s * c[target]) - c[source] / (1 + s * c[source]))
#     else                                    # 2008 Eq. 4: no chemotaxis on retractions
#         @drive copy => ifelse(new == 0, 0.0,
#             -ifelse(old == 0, χcM, χcc) * (c[target] / (1 + s * c[target]) - c[source] / (1 + s * c[source])))
#     end
#     @schedule fields, sweep
#     @sweep Metropolis(; temperature = T)
# end
# ```
#
# The starting states are layouts: `merks2006_layout()` scatters 282 cells of 10 × 10 sites
# over the central 333² sites of 500² inside a 1-site frame. `merks2008_sprout_layout()` is one Eden
# blob of 128 cells on 202² inside a 2-site frame. `merks2008_denovo_layout()` gives the dispersed
# start of 2008 Fig. 2.
#
# ## Visual validation against the papers
#
# Gray is the paper's value with the tolerance that was fixed before the runs. Color is our
# full run at the papers' lattice sizes, mean ± SD of 10 replicates per point (100 for the
# curves over time). This page reads the committed results and does not rerun them. One
# panel differs: in "How far cells migrate" the gray bands are ±1.5 µm around the paper's
# values, as a visual reference. The check there (V-C12) is the ratio of the two
# displacements, which must lie in [1.5, 2.5].
#
# ```@raw html
# <details><summary>Code: load the full-run record and draw the figures</summary>
# ```

using Statistics: mean, std
using Markdown
using TOML

## FULL record: begin
const RECORD = joinpath(pkgdir(PottsModels), "reproductions", "data", "01", "full-2026-10-08")
function record_tsv(file)
    lines = filter(!isempty, readlines(joinpath(RECORD, file)))
    head = split(lines[1], '\t')
    return [Dict(String(h) => String(v) for (h, v) in zip(head, split(l, '\t'; keepempty = true))) for l in lines[2:end]]
end
record_prov = TOML.parsefile(joinpath(RECORD, "provenance.toml"))
record_verdicts = record_tsv("verdicts.tsv")
record_points = record_tsv("points.tsv")
record_causes = record_tsv("deviations.tsv")        # cause and question status of each failing check
full_verdicts_md = "| Target | Paper | Ours | Tolerance | Class | Result |\n|---|---|---|---|---|---|\n" *
    join(
    [
        "| $(v["row"]) $(v["check"]) | $(v["paper"]) | $(v["ours"]) | $(v["rule"]) | FULL record | $(v["result"]) |"
            for v in record_verdicts
    ], "\n"
)
function deviation_row(v)
    c = findfirst(d -> d["row"] == v["row"] && d["check"] == v["check"], record_causes)
    cause = c === nothing ? "not yet diagnosed" : record_causes[c]["suspected_cause"]
    status = c === nothing ? "not an author question" : record_causes[c]["author_question"]
    return "| $(v["row"]) $(v["check"]) (FAIL; full run) | $(v["ours"]) | $(v["paper"]) | $cause | $status |"
end
full_deviation_rows = [deviation_row(v) for v in record_verdicts if v["result"] == "FAIL"]
## FULL record: end
nothing #hide

fig_checks = let
    xval(p) = parse(Float64, match(r"^\S+ ([0-9.]+)", p["point"])[1])
    isci(p) = occursin("CI true", p["point"])
    pts(row, keep = p -> true) = sort(filter(p -> p["row"] == row && keep(p), record_points); by = xval)
    m(ps) = [parse(Float64, p["mean_C_N"]) for p in ps]
    sd(ps) = [parse(Float64, p["std_C_N"]) for p in ps]
    grey, ours, ours2 = (:gray70, 0.45), :red3, :black
    paperband!(ax, x0, x1, lo, hi) = poly!(ax, Rect(x0, lo, x1 - x0, hi - lo); color = grey)
    function oursline!(ax, x, ps; color = ours, label = nothing)
        errorbars!(ax, x, m(ps), sd(ps); color, whiskerwidth = 6)
        return scatterlines!(ax, x, m(ps); color, label)
    end
    fig = Figure(; size = (1200, 640))
    ## V-C3, 01b Fig. 5: compactness against the χcc/χcM ratio
    ax = Axis(
        fig[1, 1]; title = "Contact inhibition",
        subtitle = "2008 Fig. 5", xlabel = "χcc / χcM", ylabel = "compactness C", limits = (nothing, (0, 1.05))
    )
    paperband!(ax, 0.0, 0.4, 0.28, 0.42)
    paperband!(ax, 0.7, 1.0, 0.83, 0.97)
    vspan!(ax, 0.45, 0.65; color = (:gray85, 0.5))
    p3 = pts("V-C3")
    oursline!(ax, xval.(p3), p3)
    ## V-C4, 01b Fig. 7: compactness against J(c,c), with and without contact inhibition
    ax = Axis(
        fig[1, 2]; title = "Cell–cell adhesion",
        subtitle = "2008 Fig. 7", xlabel = "J(c,c)", limits = (nothing, (0, 1.05))
    )
    for (x, y) in ((20, 0.3), (40, 0.4), (80, 0.85), (0, 0.35), (15, 0.83), (20, 0.83), (40, 0.83))
        paperband!(ax, x - 2, x + 2, y - 0.1, y + 0.1)
    end
    oursline!(ax, xval.(pts("V-C4", isci)), pts("V-C4", isci); label = "CI")
    oursline!(ax, xval.(pts("V-C4", !isci)), pts("V-C4", !isci); color = ours2, label = "no CI")
    axislegend(ax; position = :rb)
    ## V-C5, 01b Fig. 8: compactness against χ(c,M)
    ax = Axis(
        fig[1, 3]; title = "Chemotaxis strength",
        subtitle = "2008 Fig. 8", xlabel = "χ(c,M)", xticks = (1:3, ["0", "500", "5000"]),
        limits = ((0.5, 3.5), (0, 1.05))
    )
    for (k, y) in ((1, 0.9), (2, 0.4), (3, 0.2), (1, 0.95), (3, 0.7))
        paperband!(ax, k - 0.15, k + 0.15, y - 0.1, y + 0.1)
    end
    oursline!(ax, 1:3, pts("V-C5", isci))
    oursline!(ax, [1, 3], pts("V-C5", !isci); color = ours2)
    ## V-C7, 01b Fig. 9: compactness against the saturation s
    ax = Axis(
        fig[1, 4]; title = "Chemotaxis saturation",
        subtitle = "2008 Fig. 9", xlabel = "s", limits = (nothing, (0, 1.05))
    )
    vspan!(ax, 0.07, 0.15; color = (:gray85, 0.5))
    paperband!(ax, -0.01, 0.26, 0.85, 1.05)
    oursline!(ax, xval.(pts("V-C7", isci)), pts("V-C7", isci))
    oursline!(ax, xval.(pts("V-C7", !isci)), pts("V-C7", !isci); color = ours2)
    ## V-C9, 01b Fig. 11: temperature and chemotaxis mode
    p9 = filter(p -> p["row"] == "V-C9", record_points)
    ax = Axis(
        fig[2, 1]; title = "Temperature and mode",
        subtitle = "2008 Fig. 11", ylabel = "compactness C", limits = ((0.5, 4.5), (0, 1.05)),
        xticks = (
            1:4, replace.(
                getindex.(p9, "point"), "extension_only" => "ext.-only", "extension_retraction" => "ext.-retr.",
                "T " => "T = ", ".0, " => "\n"
            ),
        )
    )
    for (k, (lo, hi)) in enumerate(((0.85, 1.0), (0.0, 0.5), (0.0, 0.3), (0.0, 0.3)))
        paperband!(ax, k - 0.3, k + 0.3, lo, hi)
    end
    errorbars!(ax, 1:4, m(p9), sd(p9); color = ours, whiskerwidth = 6)
    scatter!(ax, 1:4, m(p9); color = ours)
    ## V-C12, 01b Fig. 6E: mean displacement from MCS 0 to code MCS 19 300
    rep = record_tsv("vc12_mcs0.tsv")
    dmu(ci) = 2 .* [parse(Float64, r["displacement_sites_0"]) for r in rep if r["CI"] == ci]   # 2 µm per site
    ax = Axis(
        fig[2, 2]; title = "How far cells migrate",
        subtitle = "2008 Fig. 6E", ylabel = "displacement from MCS 0 (µm)", xticks = (1:2, ["CI", "no CI"]),
        limits = ((0.4, 2.6), (0, 100))
    )
    for (k, y) in ((1, 85.0), (2, 42.0))
        paperband!(ax, k - 0.3, k + 0.3, y - 1.5, y + 1.5)
    end
    barplot!(ax, 1:2, [mean(dmu("true")), mean(dmu("false"))]; color = (ours, 0.7), width = 0.45)
    errorbars!(ax, 1:2, [mean(dmu("true")), mean(dmu("false"))], [std(dmu("true")), std(dmu("false"))]; color = :black)
    ## V-E5 and V-E6, 01a Figs. 6 and 7: networks out of 10 replicates at 48 h
    nets(v) = parse(Int, first(split(v["ours"], '/')))
    e5 = filter(v -> v["row"] == "V-E5", record_verdicts)
    ax = Axis(
        fig[2, 3]; title = "Cell length",
        subtitle = "2006 Fig. 6", xlabel = "target length (µm)", ylabel = "networks of 10 at 48 h",
        xticks = (1:5, ["20", "40", "60", "80", "100"]), limits = ((0.4, 5.6), (0, 10.5))
    )
    for k in 1:5
        k <= 2 ? paperband!(ax, k - 0.4, k + 0.4, 0, 2) : paperband!(ax, k - 0.4, k + 0.4, 8, 10)
    end
    barplot!(ax, 1:5, nets.(e5); color = (ours, 0.7), width = 0.5)
    e6 = filter(v -> v["row"] == "V-E6" && occursin("networks", v["check"]), record_verdicts)
    ax = Axis(
        fig[2, 4]; title = "Adhesion strength",
        subtitle = "2006 Fig. 7", xlabel = "J(c,c)", xticks = (1:3, ["20", "5", "1"]),
        limits = ((0.4, 3.6), (0, 10.5))
    )
    for k in 1:3
        paperband!(ax, k - 0.4, k + 0.4, 8, 10)
    end
    barplot!(ax, 1:3, nets.(e6); color = (ours, 0.7), width = 0.5)
    Legend(
        fig[3, :], [
            PolyElement(; color = grey), MarkerElement(; marker = :circle, color = ours),
            MarkerElement(; marker = :circle, color = ours2),
        ],
        [
            "paper ± tolerance", "ours, mean ± SD (2008: with contact inhibition, CI)",
            "ours, no contact inhibition",
        ];
        orientation = :horizontal, framevisible = false
    )
    fig
end

const RECORD_01B = let d = joinpath(pkgdir(PottsModels), "reproductions", "data", "01")
    r = filter(n -> startswith(n, "full-01b-") && isdir(joinpath(d, n)), readdir(d))
    isempty(r) ? nothing : joinpath(d, only(r))
end
function tsv01b(path)
    lines = filter(!isempty, readlines(path))
    head = split(lines[1], '\t')
    return [Dict(String(h) => String(v) for (h, v) in zip(head, split(l, '\t'; keepempty = true))) for l in lines[2:end]]
end
const DIGI_01B = joinpath(pkgdir(PottsModels), "test", "reproductions", "data", "01b")
b01_verdicts = RECORD_01B === nothing ? Dict{String, String}[] : tsv01b(joinpath(RECORD_01B, "verdicts.tsv"))
b01_causes = if RECORD_01B === nothing || !isfile(joinpath(RECORD_01B, "deviations.tsv"))
    Dict{String, String}[]
else
    tsv01b(joinpath(RECORD_01B, "deviations.tsv"))
end
b01_rows = filter(v -> !startswith(v["check"], "point ") && v["control"] == "false", b01_verdicts)
b01_ctls = filter(v -> v["control"] == "true", b01_verdicts)
mdcell(s) = replace(s, "|" => "\\|")

fig_curves = let
    curvecolor = Dict(zip(["CI", "noCI", "CI1024", "noCI128", "ER50", "ER200", "EO200"], Makie.wong_colors()))
    curvecolor["CI128"] = curvecolor["CI"]
    curvecolor["noCI128"] = curvecolor["noCI"]
    curvecolor["EO200"] = Makie.wong_colors()[4]          # yellow is too faint on white
    curvename = Dict(
        "CI" => "CI", "noCI" => "no CI", "CI128" => "CI, 128 cells", "CI1024" => "CI, 1024 cells",
        "noCI128" => "no CI, 128 cells", "ER50" => "ext.-retr., T = 50", "ER200" => "ext.-retr., T = 200",
        "EO200" => "ext.-only, T = 200"
    )
    num(s) = parse(Float64, s)
    sweeps = RECORD_01B === nothing ? Dict{String, String}[] : tsv01b(joinpath(RECORD_01B, "sweeps.tsv"))
    series = RECORD_01B === nothing ? Dict{String, String}[] : tsv01b(joinpath(RECORD_01B, "series.tsv"))
    function paper!(ax, file, curve; scale = 1.0)
        rows = sort(filter(r -> r["curve"] == curve, tsv01b(joinpath(DIGI_01B, file))); by = r -> num(r["x"]))
        x, y, c = num.(getindex.(rows, "x")), scale .* num.(getindex.(rows, "y")), curvecolor[curve]
        sd = filter(r -> r["sd"] != "NA", rows)
        isempty(sd) || errorbars!(
            ax, num.(getindex.(sd, "x")), num.(getindex.(sd, "y")), num.(getindex.(sd, "sd"));
            color = (c, 0.5), whiskerwidth = 4
        )
        lines!(ax, x, y; color = c, linestyle = :dash)
        return scatter!(ax, x, y; color = :white, strokecolor = c, strokewidth = 1.5, markersize = 8, label = curvename[curve])
    end
    function ours!(ax, fig, curve)
        rows = filter(r -> r["fig"] == fig && r["curve"] == curve, sweeps)
        isempty(rows) && return
        xs = sort(unique(num.(getindex.(rows, "x"))))
        C = [num.(getindex.(filter(r -> num(r["x"]) == x, rows), "C_N")) for x in xs]
        c = curvecolor[curve]
        errorbars!(ax, xs, mean.(C), std.(C); color = c, whiskerwidth = 4)
        return scatterlines!(ax, xs, mean.(C); color = c, markersize = 7)
    end
    function ours_t!(ax, arm, col; scale = 1.0)
        rows = filter(r -> r["arm"] == arm, series)
        isempty(rows) && return
        ts = sort(unique(num.(getindex.(rows, "t"))))
        v = [scale .* num.(getindex.(filter(r -> num(r["t"]) == t, rows), col)) for t in ts]
        band!(ax, ts, mean.(v) .- std.(v), mean.(v) .+ std.(v); color = (curvecolor[arm], 0.2))
        return lines!(ax, ts, mean.(v); color = curvecolor[arm], linewidth = 2)
    end
    fig = Figure(; size = (1200, 680))
    panels = [
        ("F5", "fig05.tsv", ["CI"], "χcc / χcM", "Contact inhibition", "2008 Fig. 5, 10⁴ MCS"),
        ("F7", "fig07.tsv", ["CI", "noCI"], "J(c,c)", "Cell–cell adhesion", "2008 Fig. 7"),
        ("F8", "fig08.tsv", ["CI", "noCI"], "χ(c,M)", "Chemotaxis strength", "2008 Fig. 8"),
        ("F9", "fig09.tsv", ["CI", "noCI"], "s", "Chemotaxis saturation", "2008 Fig. 9"),
        (
            "F10", "fig10.tsv", ["CI128", "CI1024", "noCI128"], "D (10⁻¹³ m²/s)", "Diffusion",
            "2008 Fig. 10",
        ),
    ]
    for (k, (f, file, curves, xl, title, subtitle)) in enumerate(panels)
        ax = Axis(
            fig[(k - 1) ÷ 4 + 1, (k - 1) % 4 + 1]; title, subtitle, xlabel = xl,
            ylabel = k in (1, 5) ? "compactness C at N" : "", limits = (nothing, (0, 1.05))
        )
        for c in curves
            paper!(ax, file, c)
            ours!(ax, f, c)
        end
        length(curves) > 1 && axislegend(ax; position = f in ("F8",) ? :rt : :rb, labelsize = 10, framevisible = false)
    end
    ax12 = Axis(
        fig[2, 2]; title = "Shape over time", subtitle = "2008 Fig. 12",
        xlabel = "code MCS", ylabel = "C", limits = (nothing, (0.3, 1.05))
    )
    ax13 = Axis(
        fig[2, 3]; title = "Energy change", subtitle = "2008 Fig. 13",
        xlabel = "code MCS", ylabel = "Σ ΔH (10⁸)"
    )
    for arm in ("ER50", "ER200", "EO200")
        paper!(ax12, "fig12.tsv", arm)
        ours_t!(ax12, arm, "C")
        paper!(ax13, "fig13.tsv", arm)
        ours_t!(ax13, arm, "dH"; scale = 1.0e-8)
    end
    axislegend(ax12; position = :rt, labelsize = 10, framevisible = false)
    Legend(
        fig[2, 4], [
            MarkerElement(; marker = :circle, color = :white, strokecolor = :black, strokewidth = 1.5),
            [LineElement(; color = :black), MarkerElement(; marker = :circle, color = :black)],
        ],
        ["paper (digitized) ± its SD", "ours, mean ± SD"]; framevisible = false, tellwidth = false
    )
    fig
end
nothing #hide

# ```@raw html
# </details>
# ```
#
# ### What makes a network, and what makes a sprout
#
# Compactness is the area of the cells over the area of their convex hull: a round cluster
# is near 1, and a sprouting one near 0.3. A network is one connected cluster of cells with
# several enclosed gaps.

fig_checks #hide

# - **Elongation (2006).** Cells of 20 and 40 µm stay in islands. Cells of 60 µm and more
#   form a network at 48 hours, and stronger cell–cell adhesion does not prevent it.
# - **Contact inhibition (2008).** The cluster sprouts while chemotaxis at cell–cell
#   contacts is weak, and stays compact above about half of the strength at the matrix.
# - **Migration (2008).** Contact-inhibited cells move about twice as far as uninhibited
#   ones.
#
# ### Full curves of the 2008 paper
#
# Open markers on a dashed line are the paper's curves, digitized. Filled markers on a
# solid line are ours. "Extension only" is a variant in which only extending cells feel the
# gradient.

fig_curves #hide

# ### Does it match?

let passed(vs) = count(v -> v["result"] == "PASS", vs) #hide
    n, m = length(record_verdicts), length(b01_rows) #hide
    Markdown.parse( #hide
        "**Yes, with one open difference.** $(passed(record_verdicts)) of $n " * #hide
            "pre-registered checks against the two papers pass. Against the digitized " * #hide
            "curves of the 2008 paper, $(passed(b01_rows)) of $m rows pass. The " * #hide
            "$(m - passed(b01_rows)) that fail are one difference: without contact " * #hide
            "inhibition, our clusters in the adhesion sweep (Fig. 7) are more compact " * #hide
            "than the paper's, about 0.92 against 0.83. The paper's own Figs. 8 and 9 " * #hide
            "give 0.92 for the same parameters. This difference is under review." #hide
    ) #hide
end #hide

# One of the passes came after a change of definition. V-C12, the displacement ratio, was
# first read from MCS 100 and failed: 1.26, against a band of [1.5, 2.5]. Read from MCS 0,
# the origin of the paper's Fig. 6E, it is 2.02 and passes. The band did not change. The
# [audit](@ref audit-merks) gives both readings and the detail of the open difference.
#
# Two choices matter if you compare your own runs. The 2006 text gives a target length of
# about 100 µm (`L = 50`, our default), and the released parameter files use `L = 60`. Our
# 2008 runs make 39 204 copy attempts per MCS, 2 % fewer than the paper's 40 000.
#
# ## Explore and measure
#
# Variants are keywords or parameters:
#
# ```julia
# Merks2008(; name = :m8, mode = :extension_only)     # only extending cells feel the gradient
# remake(prob; p = [:χcc => 500.0])                   # no contact inhibition
# Merks2006(; name = :m6)                             # the 2006 network, with
# layout(merks2006_layout(), (500, 500))              # its starting state
# ```
#
# The chemoattractant is a field of the solution, `sol[:c]`, with one array per save:

let f = Figure(; size = (440, 380))
    ax = Axis(f[1, 1]; title = "chemoattractant after 600 MCS", aspect = DataAspect())
    hidedecorations!(ax)
    plt = fieldplot!(ax, sol, :c; index = lastindex(sol.u))
    Colorbar(f[1, 2], plt)
    f
end

# !!! tip "Take this model with you"
#     **[Download the script `merks.jl`](../models/scripts/merks.jl)**: a short tour of
#     this model in one plain Julia file, with a quickstart, the model's source and more to
#     try. It has the main results of the full run, but not the audit below.
#
#     - **Run it** in a project that has the packages
#       ([Installation](../index.md#Installation)): `julia --project=. merks.jl`.
#     - **Open it as a notebook** in
#       [KaimonSlate](https://github.com/kahliburke/KaimonSlate.jl). Install it once with
#       `pkg> app add KaimonSlate`, then run `slate merks.jl` in a terminal, in the same
#       project folder.
#     - **Work on it with an agent.** With
#       [Kaimon](https://github.com/kahliburke/Kaimon.jl) running, an agent can read, edit
#       and run the cells of the open notebook.
#
# ```@docs
# Merks2006
# Merks2008
# merks2006_layout
# merks2008_sprout_layout
# merks2008_denovo_layout
# ```
#
# ## [Verification, provenance and parameter audit](@id audit-merks)
#
# ```@raw html
# <details><summary>Deviations table, every verdict, protocol, parameter sources, seeds and provenance (click to open)</summary>
# ```
#
# ### The record
#
# Every result in the validation section comes from the committed full run
# `lib/PottsModels/reproductions/data/01/full-2026-10-08/`. It covers 590 runs at the papers'
# lattice sizes and replicate counts, at commit `3f1c441a`, on an AMD Ryzen AI Max+ 395 (CPU
# backend, 12 threads). The page reads the record and does not rerun it. **All 37
# pre-registered checks pass.** V-C12, the displacement ratio, is read from MCS 0 as in the
# paper's figure, from the record's stored snapshots without new runs.
#
# The record holds its verdicts, which are the frozen FULL rules applied to its 590
# per-replicate rows, the sweep means at both clocks (`points.tsv`) and the diagnosis of
# each failing check. In this audit, 01a is the 2006 paper and 01b the 2008 paper.
#
# The first validation figure shows, from left to right, V-C3, V-C4, V-C5 and V-C7 (top) and
# V-C9, V-C12, V-E5 and V-E6 (bottom). Gray marks the paper's value with the pre-registered
# tolerance, which is the band the verdict uses. The 2008 sweeps are read at the binding
# clock, the code counter at 10⁴ MCS (V-C3) or 5000 MCS (the others). "Every check of the
# full run" below gives the other clock.
#
# The 2006 runs reproduce the claim of 01a: elongated cells make a network (V-E1, V-E5)
# and adhesion is not needed for it (V-E6). The 2008 sweeps follow the papers' curves within
# tolerance at every read point. In V-C12 the contact-inhibited cells move 82.8 µm from
# where they started and the uninhibited ones 41.1 µm, a ratio of 2.02, where the paper has
# about 85 and 42 µm.

const FULL = get(ENV, "POTTS_FULL_REPRODUCTION", "false") == "true"
const SOLVER = ExplicitEuler(substeps = 15)          # 15 × Δt = 2 s per MCS (01a p.49; 01b p.12)
nothing #hide

# ### The 01b digitized curves
#
# The pre-registered 01b test reads 133 points read off 01b Figs. 5, 7–10 and 12, Fig. 13's Σ ΔH, and
# 16 shape rows (the files, reading method and uncertainty are in
# `test/reproductions/data/01b/`). Each color is one curve. Open markers on a dashed line
# are the paper's digitized values, with its ± 1 SD where the figure draws one. Filled
# markers on a solid line are ours, the mean ± sd of the replicates in the record
# `data/01/full-01b-*` (10 per point; 100 per arm in Figs. 12 and 13). A curve passes when at
# most max(1, ⌊0.1 n⌋) of its n points fall outside the paper's band.

function b01_deviation_row(v)
    c = findfirst(d -> d["row"] == v["row"] && d["check"] == v["check"], b01_causes)
    cause = c === nothing ? "not yet diagnosed" : b01_causes[c]["suspected_cause"]
    status = c === nothing ? "not an author question" : b01_causes[c]["author_question"]
    return "| 01b $(v["row"]) $(v["check"]) (FAIL) | $(mdcell(v["ours"])) | $(mdcell(v["rule"])) | $cause | $status |"
end
b01_deviation_rows = [b01_deviation_row(v) for v in b01_rows if v["result"] == "FAIL"]
if RECORD_01B === nothing
    Markdown.parse(
        "**Provisional.** The 01b record (1330 runs) has not landed yet, so the panels show " *
            "the paper's digitized curves alone and no 01b verdict is claimed."
    )
else
    p01b = TOML.parsefile(joinpath(RECORD_01B, "provenance.toml"))
    Markdown.parse(
        "**$(count(v -> v["result"] == "PASS", b01_rows)) of $(length(b01_rows)) 01b rows pass**, and " *
            "$(count(v -> v["result"] == "FAIL", b01_ctls)) of $(length(b01_ctls)) negative controls fail as " *
            "required. Record `$(basename(RECORD_01B))`: commit `$(p01b["commit"][1:8])`, $(p01b["cpu"]) " *
            "($(p01b["threads"]) threads), $(p01b["jobs"]) runs. Every 01b check is listed below."
    )
end

# Seven inferred set-ups (I1–I7) stand in for what 01b does not state; each is a
# provisional row of the deviations table below.
#
# ### The field scheme
#
# The quickstart's final state also checks the field scheme.
# One MCS of our unsplit Euler step is compared
# with the authors' split step (secretion and decay, then diffusion; vessel.cpp:151-168,
# pde.cpp:178-219), written out here. The result feeds the "Field scheme" deviation below.

function field_mcs(c, σ, p; split)
    X, Y = size(c)
    h = 1 / 15
    ec, med, ring = σ .>= 2, σ .== 0, σ .== 1
    function lap(c, x, y)
        return sum(
            ((a, b),) -> (1 <= x + a <= X && 1 <= y + b <= Y) ? c[x + a, y + b] - c[x, y] : 0.0,
            ((1, 0), (-1, 0), (0, 1), (0, -1))
        )
    end
    for _ in 1:15
        if split
            r = c .+ h .* (p.α .* ec .- p.ε .* c .* med)
            c = [r[x, y] + h * p.Dc * lap(r, x, y) for x in 1:X, y in 1:Y]
        else
            c = [c[x, y] + h * (p.Dc * lap(c, x, y) + p.α * ec[x, y] - p.ε * c[x, y] * med[x, y]) for x in 1:X, y in 1:Y]
        end
        c[ring] .= 0.0
    end
    return c
end
dev_u = sol.u[end]
dev_c, dev_σ = Float64.(Array(sol[:c][end])), Int.(Array(ownership(dev_u)))
dev_p = (; α = getp(prob, :α)(prob), ε = getp(prob, :ε)(prob), Dc = getp(prob, :Dc)(prob))
split_rel = maximum(abs, field_mcs(dev_c, dev_σ, dev_p; split = true) .- field_mcs(dev_c, dev_σ, dev_p; split = false)) /
    maximum(dev_c)
Markdown.parse("Largest difference after one MCS: **$(round(100 * split_rel; digits = 2)) %** of max c.")

# ### Deviations
#
# The table has one row per failed, parked or provisional target, and one per difference
# from the papers or the released files. The full run's failing checks come last,
# with their diagnosis from the record (`deviations.tsv`). The columns are:
#
# - our value;
# - the paper's value, with the released files' value where it differs;
# - the suspected cause;
# - the status of the question to the authors: "not an author question", "not asked" (the
#   question is on our open question list, model-specs README §5 and the open questions
#   below), "asked on ⟨date⟩" or "answered → ⟨D-entry⟩".
#
# Provisional defaults ship labeled.

aq(item) = "not asked (on our open question list: README §5, Merks item $item; Details below)"
deviations_md = """
| Item | Ours | Paper | Suspected cause | Author question |
|---|---|---|---|---|
| 2006 target length L (provisional) | 50 px; variant `Merks2006(; L = 60.0)` | "about 100 µm" = 50 px (01a p.50); 60 px in every 2006-labeled file | the text and the files conflict (paper-vs-code item M2) | $(aq(1)) |
| 2006 connectivity E₀ | E₀ = 5000 drive (≡ TST's threshold shift under Metropolis); variants `E₀ = 2000`, `rule = :hard` | soft, "E0 > 2000" (01a p.49); files: `conn_diss` 5000 (`longcells.par`) or 2000 (`default.par`) | the files disagree (spec D-13; paper-vs-code item M3) | $(aq(1)) |
| 2006 seeding | 282 squares of 10² (= A), `merks2006_layout` (`Scattered`); any layout | 282 cells over 333² of 500², shape unstated; files: 100 point seeds × 10 Eden rounds on 200² | unstated in the paper (paper-vs-code item M11; spec A-15) | $(aq(1)) |
| V-E5/V-E6 classification time (provisional) | 48 h (5760 MCS), the last Fig. 4 time | unstated (01a Figs. 6–7) | unstated | not asked (on our open question list: Details below) |
| 2008 time origin | TST's loop counter, which includes the 100 relaxation MCS; every 2008 value also reported at N + 100 | — (relaxation not mentioned; Dataset S1 `relaxation = 100`) | unstated whether figure times include the relaxation (spec A-19; paper-vs-code item M6) | $(aq(2)) |
| 01b Fig. 2 set-up | the paper's: `merks2008_denovo_layout(; lattice = (502, 502), n = 1000, region = (85:417, 85:417))`; the files' as `merks2008_denovo_layout()` | 1000 cells over 333² in a ~500² lattice; files: 360 seeds × 10 Eden rounds on 200² | the enclosing lattice is printed ambiguously (paper-vs-code item M10; spec A-9) | $(aq(5)) |
| Field scheme | unsplit explicit Euler, 15 substeps, before the sweep | "finite-difference", 15 steps of 2 s; files: FTCS 5-point, split secretion/decay then diffusion, before the sweep | one MCS differs from the split scheme by $(round(100 * split_rel; digits = 2)) % of max c on a developed sprout, within the scheme's own first-order error (paper-vs-code item M5) | not an author question |
| ΔH arithmetic | Float | real; files: integer, each term truncated | performance over exactness (paper-vs-code item M9) | not an author question |
| χ(c,c) | a real parameter (`χcc`) | a continuous ratio swept (01b Fig. 5); files: boolean, χ(c,c) ∈ {0, χ(c,M)} | the sweep's code is not released (paper-vs-code item M7; spec A-20) | $(aq(4)) |
| Parameter sets | `Merks2006`, `Merks2008`, no shared values; keywords on either | two papers, two sets (spec A-17); files: `longcells.par` (2006-labeled), Dataset S1 (2008) | none (paper-vs-code item M1) | not an author question |
| 2008 seeding | one Eden blob, 50 rounds, 7 divisions → 128 cells (`merks2008_sprout_layout`; variant `divisions = 8`, 256 cells) | "rounded clusters" (01b p.5); the files as ours | none (paper-vs-code item M11) | not an author question |
| 2008 attempts per MCS | 39 204 = 198², one per mobile site of the framed 202² lattice, as TST (ca.cpp:385) | N = the number of lattice sites (01b p.11), 200² = 40 000 on the 200² lattice of the 01b parameter files (Dataset S1) | we followed TST; our MCS is 2 % shorter than the paper's, a 2 % difference in time scale. The paper is the target: the next full run uses its N through `attempts`, not a re-run for this alone | not an author question |
| Border | 1-site frame (2006); 2-site frame on 202² (2008) | frozen pixels, J(c,B) = 100; files: a 1-px frame, the 20-site stencil reading the off-lattice ring as border | none: the same contacts and attempts (paper-vs-code item M4) | not an author question |
| Copy proposal | random source, random target among its neighbors | source among the neighbors of a random target (files the same) | the same ordered-pair law away from the frame (spec D-8) | not an author question |
| Compactness | TST's `Compactness()`: all cell sites over the hull of their centers | A_cluster / A_hull (01b p.5); the files' function is never called | the analysis scripts are not released (spec D-18, A-14) | $(aq(3)) |
| PARKED: V-E2–V-E4 (lacunae and branch points; decay vs in vitro) | not run | 01a Fig. 5 | the 01a morphometry pipeline and its pixel scale are not released (spec A-18) | $(aq(3)) |
| PARKED: V-E7, V-E9 (lacuna size vs cell size; cell speed) | not run | 01a Fig. 8 ("not shown"); ≈ 5 µm/h (01a p.50) | the metric and the measurement interval are not stated | not asked (not yet on our open question list) |
| PARKED: V-E8 (alternative mechanisms) | not run | 01a Figs. 9–10 | the parameter sets conflict with the files (spec D-14, D-15) | not asked (not yet on our open question list) |
| PARKED: V-C6, V-C8, V-C10, V-C11 (cord width; C vs D at 1024 cells; C(t) and ΔH on 500²) | not run | 01b p.8, Figs. 10, 12, 13 | cord width undefined; no 1024-cell or Fig. 12 set-up (spec D-2, A-10); Figs. 10, 12 and 13 enter through the 01b digitized targets on inferred set-ups (I1, I2 below) | $(aq(4)) |
| 01b I1: Figs. 12–13 start (provisional) | 256 cells, 71 Eden rounds, 8 divisions, on 502² | 256 cells (caption); no file | unstated set-up (inferred set-up I1; spec D-2) | $(aq(4)) |
| 01b I2: Fig. 10 1024-cell start (provisional) | 1024 cells, 141 rounds, 10 divisions, on 402² | "400×400-pixel lattices"; no file | unstated set-up (inferred set-up I2; spec A-10) | $(aq(4)) |
| 01b I3: replicates in Figs. 7–10 (provisional) | n = 10 per point | not stated (Fig. 5 states 10) | unstated (inferred set-up I3) | $(aq(4)) |
| 01b I4: "no contact inhibition" (provisional) | χcc = χcM | the files' `vecadherinknockout` | the text does not define it (inferred set-up I4) | $(aq(4)) |
| 01b I5: Fig. 13 H − H₀ (provisional) | Float Σ ΔH of accepted copies, chemotaxis included; sign, order and magnitude within √10 pinned | integer-truncated terms in the files | ΔH arithmetic (inferred set-up I5; paper-vs-code item M9) | $(aq(3)) |
| 01b I6: time axis (provisional) | includes the 100 relaxation MCS | not stated | as the 2008 time origin row (inferred set-up I6) | $(aq(2)) |
| 01b I7: Fig. 10 legend (provisional) | the flatter solid curve read as 1024 cells | the legend and the caption disagree | a figure inconsistency (inferred set-up I7) | $(aq(4)) |
$(join([full_deviation_rows; b01_deviation_rows], "\n"))
"""
Markdown.parse(deviations_md)

# ### Verdicts at a glance

let n = length(record_verdicts)
    pass(vs) = count(v -> v["result"] == "PASS", vs)
    e = filter(v -> startswith(v["row"], "V-E"), record_verdicts)
    c = filter(v -> startswith(v["row"], "V-C"), record_verdicts)
    pick(row, check) = record_verdicts[findfirst(v -> v["row"] == row && startswith(v["check"], check), record_verdicts)]
    head = [
        pick("V-E1", "network at 1440"), pick("V-E1", "control"), pick("V-E5", "L = 30"), pick("V-E10", "elongated"),
        pick("V-C1", "CI:"), pick("V-C2", "mean C"), pick("V-C3", "low plateau"), pick("V-C3", "high plateau"),
        pick("V-C3", "midpoint"), pick("V-C12", "displacement"),
    ]
    Markdown.parse(
        "**$(pass(record_verdicts)) of $n checks pass**: $(pass(e)) of $(length(e)) for 2006 and " *
            "$(pass(c)) of $(length(c)) for 2008. Headline checks:\n\n" *
            "| Check | Paper | Ours | Rule | Result |\n|---|---|---|---|---|\n" *
            join(
            [
                "| $(v["row"]) $(v["check"]) | $(v["paper"]) | $(v["ours"]) | $(v["rule"]) | " *
                    (v["result"] == "FAIL" ? "**FAIL**" : "PASS") * " |" for v in head
            ], "\n"
        )
    )
end

# V-C3 was the at-risk row before the full run. Its low plateau now passes at
# 0.377. V-C12 measures each cell's centroid displacement from MCS 0, the start before the
# 100 relaxation MCS, to code MCS 19 300, as 01b Fig. 6E does: its curves start at 0 and
# jump within the first hour. That jump is the relaxation. The fragments of the initial
# cluster inflate to the target area and push outwards, about 26 µm in the first 100 MCS in
# both arms. Measured from MCS 0 the jump adds to the inhibited cells' outward sprouting and
# is largely undone by the uninhibited cluster's contraction. Our first reading started at
# MCS 100, after the jump, and gave 68.1 against 54.0 µm, a ratio of 1.26 that failed the
# band [1.5, 2.5]. The paper is the target, so the definition moved to its origin; the band is
# unchanged. The record's snapshots hold MCS 0, 100 and 19 300 only, so the end stays at
# 19 300, where the paper's axis runs to about 19 800. Every check is
# listed below.
#
# ### The full-run videos
#
# Two replicates of the record were rerun with dense saves. Their final states were checked
# against the record. Each cell has its own color, without outlines. The first is
# Merks2006, 500², 282 cells, 0 to 48 h (5760 MCS), seed 1001 (01a Fig. 4). The second is
# Merks2008, contact-inhibited sprout, 202², 128 cells, to code MCS 10 100 (10⁴ MCS after
# relaxation), seed 3101 (01b Figs. 4, 5).
#
# The files are on the release
# [`reproductions-2026-10-08-merks`](https://github.com/PraneethMerugu/PottsDynamics.jl/releases/tag/reproductions-2026-10-08-merks).
#
# ### Papers and sources
#
# - **01a.** R.M.H. Merks, S.V. Brodsky, M.S. Goligorsky, S.A. Newman, J.A. Glazier, "Cell
#   elongation is key to in silico replication of in vitro vasculogenesis and subsequent
#   remodeling", *Developmental Biology* **289**, 44–54 (2006).
#   doi:[10.1016/j.ydbio.2005.10.003](https://doi.org/10.1016/j.ydbio.2005.10.003).
#   Read in the version of record; the PMC author manuscript (PMC2562951) has the same text for every value used
#   here. The supplementary methods cited in the Fig. 2 caption could not be located.
# - **01b.** R.M.H. Merks, E.D. Perryn, A. Shirinifard, J.A. Glazier, "Contact-Inhibited
#   Chemotaxis in De Novo and Sprouting Blood-Vessel Growth", *PLoS Comput. Biol.* **4**(9),
#   e1000163 (2008). doi:[10.1371/journal.pcbi.1000163](https://doi.org/10.1371/journal.pcbi.1000163).
#   Read in the version of record.
# - Erratum status: none recorded in the spec; not checked against the journals.
# - Released code: Tissue Simulation Toolkit 0.1.3 (01b Protocol S1) and the 12
#   parameter files of 01b Dataset S1.
#   No code was released with 01a; the TST files headed "Cf. Fig. 4 of Merks et al. 2006"
#   are 2008-release values, assumed for 2006 (spec 01 §7.8).
# - Spec: `docs/design/research/model-specs/01_merks.md` (§2, §3, §5, §7, §8); the paper-vs-code
#   items M1–M11 (model-specs README §4.1).
# - Reproducibility grade: **A** for 2008 (Dataset S1 and TST fix every parameter of the
#   Figs. 5–11 runs) and **C** for 2006 (λ, A, λ_L, E₀, the field boundary and scheme are
#   absent from the paper; the target length conflicts with the files).
#
# Merks et al. (2006) show that autocrine chemotaxis alone gathers endothelial cells into
# round islands, and that elongated cells instead form a polygonal network that coarsens
# slowly, as in vitro. Merks et al. (2008) replace elongation with contact inhibition:
# chemotaxis acts only at cell–matrix interfaces, which makes a dispersed population form a
# network and a compact cluster sprout. This page reproduces both, from two published
# constructors that share no parameter values (spec 01 §8 A-17).
#
# ### The model, term by term
#
# Both models are ordinary `@potts_model` constructors. The terms, with their sources:
#
# | Source | `Merks2006` (Variant E) | `Merks2008` (Variant CI) |
# |---|---|---|
# | adhesion Σ J(1 − δ) (01a Eq. 1; 01b Eq. 2) over "the eight second-order neighbors" (01a p.47) / "twenty, first- to fourth-nearest neighbors" (01b p.11) | `contacts => J[kind, neighbor_kind]` on `Moore(1)` | `contacts => J[kind, neighbor_kind]` on `NeighborOrder(4)` |
# | area λ(a − A)² (01a Eq. 1; 01b Eq. 2) | `cells(endothelial) => λ * (volume - A)^2` | same |
# | length λ_L(l − L)², l = 4√(λ_max/a) (01a Eq. 4, Eq. 5, p.48–49) | `+ λ_L * (major_length - L)^2` | — (no length term, Dataset S1 `lambda2 = 0`) |
# | chemotaxis −χ(f(c(x′)) − f(c(x))), f(c) = c/(1 + s c) (01a Eq. 2; 01b Eq. 3) | χ(c,M) = χ(c,c) = γ = 1000: every copy (spec A-7) | χ(c,M) = 500 at cell–medium copies, χ(c,c) = 0 (contact inhibition) |
# | extension-only chemotaxis (01b Eq. 4) | — | `mode = :extension_only` |
# | connectivity penalty E₀ on ring-breaking copies of the losing cell (01a p.49; ca.cpp:442-448, :1166-1226) | `@drive copy => E₀ * <TST ring test>`, E₀ = 5000; `rule = :hard` vetoes instead | — (`conn_diss = 0`) |
# | frozen border B, J(c,B) = 100 (01a p.48; 01b p.11), J(M,B) = 0 (ca.cpp:236-238) | `border[frozen]`, 1-site `Border` | 2-site `Border` on 202² (TST's stencil reaches the off-lattice ring) |
# | ∂c/∂t = α[cell] − ε c[ECM] + D∇²c (01b Eq. 1; 01a Eq. 6 as prose, A-4) | `Dt(C) ~ Dc * laplacian(C) + α * cell(t, x, y) - ε * C * ecm(t, x, y)`, `cell => kind == endothelial`, `ecm => kind == medium` | the same, off for the first `t_relax` MCS |
# | absorbing c = 0 ring, c₀ = 0 (pde.cpp:104-106, :189-194) | `C ~ masked(frame(t, x, y), 0.0)`, `frame => kind == border` | same |
# | 15 diffusion steps of Δt = 2 s per MCS, before the CPM sweep (01a p.49; vessel.cpp:86-94) | `@schedule fields, sweep` and `field_solver = ExplicitEuler(substeps = 15)` | same |
# | relaxation: 100 MCS without the field (Dataset S1 `relaxation = 100`; not in the paper) | — | `t_relax = 100` |
# | Metropolis at T = 50 (01a p.48; 01b p.11) | `@sweep Metropolis(; temperature = T)` | same |
#
# The parameters, read from the constructed problems (lattice units: Δx = 2 µm, 1 MCS = 30 s):

function frame_op(dims, w)
    σ = zeros(Int32, dims)
    for I in CartesianIndices(σ)
        (min(I[1], I[2], dims[1] + 1 - I[1], dims[2] + 1 - I[2]) <= w) && (σ[I] = 1)
    end
    return [ownership => σ, kind => [:border]]
end
p06 = PottsProblem(Merks2006(; name = :m6, lattice = (20, 20)), frame_op((20, 20), 1), (0, 1); field_solver = SOLVER)
p08 = PottsProblem(Merks2008(; name = :m8, lattice = (20, 20)), frame_op((20, 20), 2), (0, 1); field_solver = SOLVER)
v6(n) = getp(p06, n)(p06)
v8(n) = getp(p08, n)(p08)
J6, J8 = v6(:J), v8(:J)
parameters_md = """
| Symbol | 2006 | 2008 | Units | Meaning | Source | Status |
|---|---|---|---|---|---|---|
| J(c,c), J(c,M), J(c,B), J(M,B) | $(J6[2, 2]), $(J6[1, 2]), $(J6[2, 3]), $(J6[1, 3]) | $(J8[2, 2]), $(J8[1, 2]), $(J8[2, 3]), $(J8[1, 3]) | energy | adhesion | 01a p.48; 01b p.11; J(M,B) ca.cpp:236-238 | stated; J(M,B) code-only |
| T | $(v6(:T)) | $(v8(:T)) | energy | temperature | 01a p.48; 01b p.11 | stated |
| λ | $(v6(:λ)) | $(v8(:λ)) | energy/site² | area strength | longcells.par:9 (2006); 01b p.11 | 2006: code, assumed |
| A | $(v6(:A)) | $(v8(:A)) | sites | target area | longcells.par:7 (2006; inferred from 01a Fig. 8); 01b p.11 | 2006: code, assumed |
| λ_L | $(v6(:λ_L)) | — | energy/site² | length strength | longcells.par:10 | code, assumed |
| L | $(v6(:L)) | — | sites | target length, "about 100 µm" | 01a p.50 (60 in longcells.par:8: author question) | stated (text) |
| E₀ | $(v6(:E₀)) | — | energy | connectivity penalty | 01a p.49 "E0 > 2000"; longcells.par:12 | code (5000), paper-vs-code item M3 |
| χ(c,M), χ(c,c) | $(v6(:χcM)), $(v6(:χcc)) | $(v8(:χcM)), $(v8(:χcc)) | energy/conc. | chemotaxis | 01a Eq. 2 (γ); 01b p.12 | stated |
| s | $(v6(:s)) | $(v8(:s)) | 1/conc. | saturation | 01b p.12 | stated |
| D | $(v6(:Dc)) | $(v8(:Dc)) | sites²/MCS | 10⁻¹³ m² s⁻¹ × 30 s / (2 µm)² | 01a p.49; 01b p.3 | derived |
| α = ε | $(v6(:α)) | $(v8(:α)) | 1/MCS | 1.8·10⁻⁴ s⁻¹ (2006), 10⁻³ s⁻¹ (2008), × 30 s | 01a p.49; 01b p.3 | derived |
| t_relax | — | $(v8(:t_relax)) | MCS | relaxation without the field | sprout_*.par:40 | code-only (paper-vs-code item M6) |
| lattice | 500 × 500, frame 1 | 202 × 202, frame 2 | sites | domain incl. frozen frame | 01a Fig. 4; sprout_*.par:34-35 | stated / code |
"""
Markdown.parse(parameters_md)

# **Units.** One site is 2 µm × 2 µm; one MCS is 30 s (01a p.50; 01b p.11), the 15 field
# substeps of 2 s. One of our MCS is one copy attempt per mobile site, the frozen frame
# excluded: (500 − 2)² = 248 004 attempts on the 2006 lattice (1-site frame) and
# (202 − 4)² = 39 204 on the 2008 one (2-site frame). That is exactly TST's
# (sizex − 2)(sizey − 2) attempts per MCS (ca.cpp:385) on its 500² and 200² lattices. The
# 2008 paper sets N, the attempts per MCS, to the number of lattice sites (01b p.11); its
# parameter files (Dataset S1) use a 200² lattice, so N = 200² = 40 000, 2 % more than ours.
# The paper is the target, so this is a row of the deviations table, and the next
# full run uses the paper's N.
#
# **Clocks.** The 2008 runs relax for 100 MCS without the field. Plots of 2008 runs
# use the time from the end of relaxation as their primary axis; the code's MCS counter
# (TST's loop counter) is that time + 100, noted on each axis. The pass/fail rows bind on
# the code counter, as frozen (spec 01 §8 A-19), and the full run also reports them
# at the end-of-relaxation reading.
#
# ### Pre-registered targets
#
# The targets are spec 01 §5 as audited before the first run: rows whose observable and set-up
# are fixed by the paper or the released files are READY; the others are PARKED with the
# reason. The binding rules are those of the test
# `lib/PottsModels/test/reproductions/01_merks_tests.jl`. Verdict classes: **SMOKE+FULL** rows
# bind in both builds (at the reduced size in this build); **FULL** rows bind only in the
# full run.
#
# | Target | Source | Pass rule | Class | Status |
# |---|---|---|---|---|
# | V-E1 network at 12 h, coarser at 48 h | 01a Fig. 4 | network in ≥ 8/10 at 1440 MCS; mean lacunae fall from 12 to 48 h, share ≥ 0.9 at 48 h; λ_L = 0 control share lower by ≥ 0.2 | SMOKE+FULL | READY |
# | V-E2, V-E3 lacunae and branch points vs time | 01a Fig. 5 | — | — | **PARKED** (01a morphometry pipeline, pixel scale unknown: A-18) |
# | V-E4 normalized decay vs in vitro | 01a Fig. 5 | — | — | **PARKED** (needs V-E2/V-E3) |
# | V-E5 L = 20, 40 µm islands; L ≥ 60 µm network | 01a Fig. 6 | at 48 h (time not stated), per L ≥ 8/10 replicates classified as stated | FULL | READY |
# | V-E6 adhesion keeps the network | 01a Fig. 7 | network ≥ 8/10 for J_cc = 20, 5, 1 at 48 h; lacunae at J_cc = 1 ≤ standard | FULL | READY |
# | V-E7 lacuna size independent of cell size | 01a Fig. 8 | — | — | **PARKED** (metric "not shown") |
# | V-E8 alternative mechanisms converge fast | 01a Figs. 9–10 | — | — | **PARKED** (parameter sets conflict with the files: D-14, D-15) |
# | V-E9 cell speed ≈ 5 µm/h | 01a p.50 | — | — | **PARKED** (measurement interval not stated) |
# | V-E10 elongated cells walk along their long axis | 01a Fig. 11 | isolated cells, no chemotaxis: anisotropy > 1.2; round control (L = 10, λ_L = 50) < 1.2 and below | SMOKE+FULL | READY |
# | V-C1 1000 cells: islands without CI, network with CI | 01b Fig. 2 | network ≥ 4/5 (CI); share < 0.5 in ≥ 4/5 (no CI); 502², 10⁴ MCS | FULL | READY |
# | V-C2 the cluster sprouts with CI only | 01b Fig. 4 | C(CI) < C(no CI) − 0.3 at 10⁴ MCS | SMOKE+FULL | READY |
# | V-C3 C vs χcc/χcM | 01b Fig. 5 | plateaus 0.35 ± 0.07 (ratio ≤ 0.4) and 0.9 ± 0.07 (≥ 0.7); midpoint in [0.45, 0.65] | FULL | READY |
# | V-C4 C vs J(c,c) | 01b Fig. 7 | ± 0.1 at the read points; both curves rise by > 0.3 | FULL | READY |
# | V-C5 C vs χ(c,M) | 01b Fig. 8 | ± 0.1 at χ(c,M) = 0, 500, 5000 (CI) and 0, 5000 (no CI) | FULL | READY |
# | V-C6 cord width | 01b p.8 | — | — | **PARKED** (cord width undefined) |
# | V-C7 C vs s | 01b Fig. 9 | CI transition in s ∈ [0.07, 0.15]; no CI 0.95 ± 0.1 | FULL | READY |
# | V-C8 C vs D, 128 vs 1024 cells | 01b Fig. 10 | — | — | **PARKED** (no 1024-cell set-up: D-2, A-10) |
# | V-C9 C vs T, both modes | 01b Fig. 11 | ext-only > 0.85 and ext-retr < 0.5 at T = 50; both < 0.3 at T = 800 | SMOKE+FULL | READY |
# | V-C10 C(t), 256 cells on 500² | 01b Fig. 12 | — | — | **PARKED** (no Fig. 12 set-up, inferred only: D-2) |
# | V-C11 cumulative ΔH | 01b Fig. 13 | — | — | **PARKED** (Fig. 12 set-up; bookkeeping D-17) |
# | V-C12 displacement CI vs no CI over 160 h | 01b Fig. 6E | from MCS 0 to code MCS 19 300 (was MCS 100): ratio in [1.5, 2.5] | FULL | READY |
#
# The reduced (SMOKE) forms: V-E1 on the density-matched 200² at 12 h, one seed; V-C2 and
# V-C9 at 1000 MCS, one seed, with margins of 0.2; V-E10 over 1000 MCS (one elongated,
# two round seeds).

page = joinpath(pkgdir(PottsModels), "reproductions", "01_merks.jl")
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

# ### Measurement
#
# Compactness is TST's `Compactness()` (ca.cpp:1376-1448): the number of endothelial sites
# over the area of the convex hull of their site centers. The network measures are ours
# (the 01a morphometry pipeline is not reproduced, spec A-18): the share of endothelial
# sites in the largest 8-connected cluster, and the lacunae, enclosed 4-connected matrix
# regions of at least 10 sites; a network has share ≥ 0.9 and at least 3 lacunae.

cross2(o, a, b) = (a[1] - o[1]) * (b[2] - o[2]) - (a[2] - o[2]) * (b[1] - o[1])
function hull_area(pts)
    P = sort(unique(pts))
    length(P) < 3 && return 0.0
    function chain(Q)
        return foldl(Q; init = eltype(Q)[]) do h, q
            while length(h) >= 2 && cross2(h[end - 1], h[end], q) <= 0
                pop!(h)
            end
            push!(h, q)
        end
    end
    h = [chain(P)[1:(end - 1)]; chain(reverse(P))[1:(end - 1)]]
    length(h) < 3 && return 0.0
    return abs(sum(k -> h[k][1] * h[mod1(k + 1, end)][2] - h[mod1(k + 1, end)][1] * h[k][2], eachindex(h))) / 2
end
compactness(σ) = (pts = [(I[1], I[2]) for I in findall(>=(2), σ)]; length(pts) / hull_area(pts))
function components(mask, offs)
    X, Y = size(mask)
    lab, sizes, stack = zeros(Int, X, Y), Int[], Tuple{Int, Int}[]
    for x in 1:X, y in 1:Y
        (mask[x, y] && lab[x, y] == 0) || continue
        push!(sizes, 0)
        k = length(sizes)
        lab[x, y] = k
        push!(stack, (x, y))
        while !isempty(stack)
            i, j = pop!(stack)
            sizes[k] += 1
            for (a, b) in offs
                p, q = i + a, j + b
                (1 <= p <= X && 1 <= q <= Y && mask[p, q] && lab[p, q] == 0) || continue
                lab[p, q] = k
                push!(stack, (p, q))
            end
        end
    end
    return sizes, lab
end
const N8 = [(a, b) for a in -1:1 for b in -1:1 if (a, b) != (0, 0)]
const N4 = [(1, 0), (-1, 0), (0, 1), (0, -1)]
function network(σ)
    occ, _ = components(σ .>= 2, N8)
    med, lab = components(σ .== 0, N4)
    touch = falses(length(med))
    for I in findall(==(1), σ), (a, b) in N4
        p, q = I[1] + a, I[2] + b
        (checkbounds(Bool, lab, p, q) && lab[p, q] > 0) && (touch[lab[p, q]] = true)
    end
    return (; share = maximum(occ) / sum(occ), lacunae = count(k -> !touch[k] && med[k] >= 10, eachindex(med)))
end
isnetwork(r) = r.share >= 0.9 && r.lacunae >= 3
σs(sol) = [Int.(Array(ownership(u))) for u in sol.u]
nothing #hide

# ### Ensembles
#
# Seeds are pre-registered (layout seed = Monte Carlo seed). Reduced build: V-E1 90001,
# V-C2/V-C9 90011, V-E10 90021 (elongated) and 90021–90022 (round), 1000 MCS. Full build: V-E1 1001–1010 (λ_L = 0 control
# 1101–1110), V-E5 1200 + 10(k − 1) + i, V-E6 1300 + 10(k − 1) + i, V-E10 1401–1420,
# V-C3 3000 + 100j + i, V-C4 4000 + 100k + i, V-C5 5000 + 100k + i, V-C7 7000 + 100k + i
# (no CI 7500 + 100k + i), V-C9 9000 + 100k + i, V-C12 12001–12010 and 12101–12110, V-C1
# 20001–20005 and 20101–20105.

function tmap(f, xs)
    out = Vector{Any}(undef, length(xs))
    Threads.@threads(
        for i in eachindex(xs)
            out[i] = f(xs[i])
        end
    )
    return out
end
function run06(seed, saves; lattice = (500, 500), n = 282, p = Pair[])
    prob = PottsProblem(
        Merks2006(; name = :m6, lattice), [layout(merks2006_layout(; lattice, n, seed), lattice); p...],
        (0, maximum(saves)); field_solver = SOLVER, seed
    )
    sol = solve(prob, SequentialCPM(); saveat = saves)
    return Dict(Int(t) => Int.(Array(ownership(u))) for (t, u) in zip(sol.t, sol.u))
end
function run08(seed, saves; p = Pair[], mode = :extension_retraction, denovo = false)
    lattice = denovo ? (502, 502) : (202, 202)
    l = denovo ? merks2008_denovo_layout(; lattice, n = 1000, region = (85:417, 85:417), seed) : merks2008_sprout_layout(; seed)
    prob = PottsProblem(
        Merks2008(; name = :m8, lattice, mode), [layout(l, lattice); p...], (0, maximum(saves));
        field_solver = SOLVER, seed
    )
    sol = solve(prob, SequentialCPM(); saveat = saves)
    return Dict(Int(t) => Int.(Array(ownership(u))) for (t, u) in zip(sol.t, sol.u))
end
function anisotropy(σs)
    par = perp = 0.0
    for k in 1:(length(σs) - 1), c in 2:maximum(σs[k])
        A, B = findall(==(c), σs[k]), findall(==(c), σs[k + 1])
        (isempty(A) || isempty(B)) && continue
        ma, mb = (mean(I[1] for I in A), mean(I[2] for I in A)), (mean(I[1] for I in B), mean(I[2] for I in B))
        sxx, syy = mean((I[1] - ma[1])^2 for I in A), mean((I[2] - ma[2])^2 for I in A)
        sxy = mean((I[1] - ma[1]) * (I[2] - ma[2]) for I in A)
        λ = (sxx + syy) / 2 + sqrt(((sxx - syy) / 2)^2 + sxy^2)
        e = if abs(sxy) > 1.0e-12
            (λ - syy, sxy)
        elseif sxx >= syy
            (1.0, 0.0)
        else
            (0.0, 1.0)
        end
        e = e ./ hypot(e...)
        d = mb .- ma
        pa = (d[1] * e[1] + d[2] * e[2])^2
        par += pa
        perp += d[1]^2 + d[2]^2 - pa
    end
    return par / perp
end
function walk(seed; p = Pair[], tend = 2000)
    G = (160, 160)
    prob = PottsProblem(
        Merks2006(; name = :m6, lattice = G),
        [layout(merks2006_layout(; lattice = G, region = (120, 120), n = 9, seed), G); :χcM => 0.0; :χcc => 0.0; p...],
        (0, tend); field_solver = SOLVER, seed
    )
    return anisotropy(σs(solve(prob, SequentialCPM(); saveat = 200:10:tend)))
end
function crossing(xs, ys, level)
    for k in 1:(length(xs) - 1)
        a, b = ys[k] - level, ys[k + 1] - level
        a == 0 && return xs[k]
        a * b < 0 && return xs[k] + (xs[k + 1] - xs[k]) * a / (a - b)
    end
    return nothing
end
Jm(Jcc) = [0.0 20.0 0.0; 20.0 Jcc 100.0; 0.0 100.0 0.0]
nothing #hide

# The runs (reduced build: the SMOKE set; full build: every READY row):

e1 = if FULL
    std_runs = tmap(s -> run06(s, [480, 1080, 1440, 2880, 5760]), 1001:1010)
    (; std = std_runs, round = tmap(s -> run06(s, [1440]; p = [:λ_L => 0.0]), 1101:1110), t12 = 1440, t48 = 5760)
else
    (;
        std = [run06(s, [1440]; lattice = (200, 200), n = 100) for s in 90001:90001],
        round = [run06(s, [1440]; lattice = (200, 200), n = 100, p = [:λ_L => 0.0]) for s in 90001:90001], t12 = 1440, t48 = nothing,
    )
end
smoke08 = if FULL
    nothing
else
    (;
        ci = [compactness(run08(s, [1000])[1000]) for s in 90011:90011],
        noci = [compactness(run08(s, [1000]; p = [:χcc => 500.0])[1000]) for s in 90011:90011],
        eo = [compactness(run08(s, [1000]; mode = :extension_only)[1000]) for s in 90011:90011],
    )
end
walks = (;
    el = tmap(s -> walk(s; tend = FULL ? 2000 : 1000), FULL ? (1401:1410) : (90021:90021)),
    ro = tmap(s -> walk(s; p = [:L => 10.0, :λ_L => 50.0], tend = FULL ? 2000 : 1000), FULL ? (1411:1420) : (90021:90022)),
)
nothing #hide

# Full build only: the 2006 sweeps and the 2008 compactness sweeps.

full = if FULL
    ve5 = Dict(
        L => tmap(i -> network(run06(1200 + 10(k - 1) + i, [5760]; p = [:L => L])[5760]), 1:10)
            for (k, L) in enumerate((10.0, 20.0, 30.0, 40.0, 50.0))
    )
    ve6 = Dict(
        J => tmap(i -> network(run06(1300 + 10(k - 1) + i, [5760]; p = [:J => Jm(J)])[5760]), 1:10)
            for (k, J) in enumerate((20.0, 5.0, 1.0))
    )
    ratios = collect(0.0:0.1:1.0)
    vc3 = [tmap(i -> run08(3000 + 100j + i, [10_000, 10_100]; p = [:χcc => 500.0 * r]), 1:10) for (j, r) in enumerate(ratios)]
    C5(seed; p) = (r = run08(seed, [5000, 5100]; p); (compactness(r[5000]), compactness(r[5100])))
    pts4 = [
        (0.0, true), (20.0, true), (40.0, true), (60.0, true), (80.0, true),
        (0.0, false), (5.0, false), (10.0, false), (15.0, false), (20.0, false), (40.0, false),
    ]
    vc4 = Dict(
        pt => tmap(i -> C5(4000 + 100k + i; p = [:J => Jm(pt[1]); pt[2] ? Pair[] : [:χcc => 500.0]]), 1:10)
            for (k, pt) in enumerate(pts4)
    )
    pts5 = [((0.0, true), 0.9), ((500.0, true), 0.4), ((5000.0, true), 0.2), ((0.0, false), 0.95), ((5000.0, false), 0.7)]
    vc5 = [
        (pt, want, tmap(i -> C5(5000 + 100k + i; p = [:χcM => pt[1]; pt[2] ? Pair[] : [:χcc => pt[1]]]), 1:10))
            for (k, (pt, want)) in enumerate(pts5)
    ]
    ss = [0.0, 0.025, 0.05, 0.075, 0.1, 0.125, 0.15, 0.175, 0.2, 0.25]
    vc7 = [tmap(i -> C5(7000 + 100k + i; p = [:s => s]), 1:10) for (k, s) in enumerate(ss)]
    vc7n = [tmap(i -> C5(7500 + 100k + i; p = [:s => s, :χcc => 500.0]), 1:10) for (k, s) in enumerate((0.0, 0.1, 0.25))]
    vc9 = Dict(
        (T, mode) => tmap(
            i -> (
                r = run08(9000 + 100k + i, [5000, 5100]; p = [:T => T], mode);
                (compactness(r[5000]), compactness(r[5100]))
            ), 1:10
        )
            for (k, (T, mode)) in enumerate(
                (
                    (50.0, :extension_only), (50.0, :extension_retraction),
                    (800.0, :extension_only), (800.0, :extension_retraction),
                )
            )
    )
    function disp(seed; p)
        r = run08(seed, [0, 19_300]; p)
        return mean(
            ((a, b),) -> hypot((b .- a)...),            # from MCS 0
            zip(
                [(mean(I[1] for I in findall(==(c), r[0])), mean(I[2] for I in findall(==(c), r[0]))) for c in 2:129],
                [(mean(I[1] for I in findall(==(c), r[19_300])), mean(I[2] for I in findall(==(c), r[19_300]))) for c in 2:129]
            )
        )
    end
    vc12 = (; ci = tmap(i -> disp(12_000 + i; p = Pair[]), 1:10), no = tmap(i -> disp(12_100 + i; p = [:χcc => 500.0]), 1:10))
    vc1 = (;
        ci = tmap(i -> network(run08(20_000 + i, [10_000, 10_100]; denovo = true)[10_000]), 1:5),
        no = tmap(i -> network(run08(20_100 + i, [10_000, 10_100]; denovo = true, p = [:χcc => 500.0])[10_000]), 1:5),
    )
    (; ve5, ve6, ratios, vc3, vc4, pts5, vc5, ss, vc7, vc7n, vc9, vc12, vc1)
else
    nothing
end
nothing #hide

# ### The reduced build (docs smoke check)
#
# The docs build also runs a reduced set (SMOKE): a density-matched 200² version of the 2006
# run, 1000-MCS sprouts and short random walks. Only the rows of class SMOKE+FULL carry a
# verdict there. These runs are a smoke check, not validation; the full run is the
# validation.
#
# The 2006 run. The reduced build uses a density-matched 200² lattice (100 cells of 10²,
# about the paper's 282 · 100 sites over 333²); the full build runs the paper's 500².

lat06, n06 = FULL ? ((500, 500), 282) : ((200, 200), 100)
m06 = Merks2006(; name = :m6, lattice = lat06)
prob06 = PottsProblem(
    m06, layout(merks2006_layout(; lattice = lat06, n = n06, seed = 1), lat06), (0, FULL ? 5760 : 1440);
    field_solver = SOLVER, seed = 1
)
t06 = @elapsed sol06 = solve(prob06, SequentialCPM(); saveat = 0:20:(FULL ? 5760 : 1440))
const MACHINE = "$(strip(Sys.cpu_info()[1].model)) ($(Sys.MACHINE)), CPU backend, one thread"
Markdown.parse(
    "One run, $(join(lat06, " × ")), $(Int(last(sol06.t))) MCS ($(Int(last(sol06.t)) ÷ 120) h), " *
        "`SequentialCPM`: **$(round(t06; digits = 1)) s** on $MACHINE (not warmed up: includes compilation)."
)

# One color per cell (the frozen frame is a cell too), the matrix white, every 20
# MCS (10 min); cells are drawn without outlines:

fig, ax, plt = pottsplot(
    sol06; index = 1, color = :cell, medium_color = :white, boundaries = false,
    figure = (; size = (600, 620)), axis = (; title = "Merks2006, $(lat06[1])²")
)
record(fig, "01_merks_2006.mp4", eachindex(sol06.t); framerate = 15) do i
    plt.index = i
end
# ```@raw html
# <video src="../01_merks_2006.mp4" controls autoplay loop muted playsinline width="600"></video>
# ```

# The same run drawn as 01a Fig. 4 draws it: the chemoattractant c in grayscale on a
# logarithmic scale (three decades below the run's maximum) and ten green isolines at
# 5 %, 15 %, …, 95 % of the frame's maximum (01a Fig. 4 caption, p.48). The paper draws the
# cell outlines on top; we draw the cells as a translucent red fill instead, since cell
# outlines are never drawn here. The field is the model's own `c`, read from the
# saved states.

function field_video(file, sol; title, figsize, every = 1)
    cs = sol[:c]
    field(i) = Float64.(Array(cs[i]))
    nx, ny = size(field(1))
    cmax = max(maximum(i -> maximum(field(i)), eachindex(sol.u)), 1.0e-12)
    k = Observable(1)
    fig = Figure(; size = figsize)
    ax = Axis(fig[1, 1]; title, aspect = DataAspect())
    fieldplot!(
        ax, sol, :c; index = k, colormap = :grays, colorscale = log10,
        colorrange = (1.0e-3 * cmax, cmax)
    )
    contour!(
        ax, (1:nx) .- 0.5, (1:ny) .- 0.5, @lift(field($k));
        levels = @lift(collect(range(0.05, 0.95; length = 10)) .* max(maximum(field($k)), 1.0e-12)),
        color = :green, linewidth = 0.8
    )
    ## the endothelial cells only: the medium and the frozen frame are transparent
    pottsplot!(
        ax, sol; index = k, color = :kind, boundaries = false, medium_color = :transparent,
        colormap = [:endothelial => (:red3, 0.45), :border => :transparent]
    )
    record(fig, file, 1:every:length(sol.u); framerate = 15) do i
        k[] = i
    end
    return file
end
field_video(
    "01_merks_2006_field.mp4", sol06; title = "Merks2006, $(lat06[1])²: c (log gray), isolines, cells",
    figsize = (520, 540), every = 2
)                      # every 40 MCS (20 min), to keep the file small
# ```@raw html
# <video src="../01_merks_2006_field.mp4" controls autoplay loop muted playsinline width="520"></video>
# ```

# The 2008 sprout: 128 cells on 202², with contact inhibition (the default), without it
# (`χcc = χcM`, an ordinary parameter `remake`), and with extension-only chemotaxis (a
# structural keyword, so a new model):

t08 = FULL ? 10_100 : 1000
op08 = layout(merks2008_sprout_layout(; seed = 1), (202, 202))
prob_ci = PottsProblem(Merks2008(; name = :m8), op08, (0, t08); field_solver = SOLVER, seed = 1)
prob_noci = remake(prob_ci; p = [:χcc => 500.0])
prob_eo = PottsProblem(Merks2008(; name = :m8, mode = :extension_only), op08, (0, t08); field_solver = SOLVER, seed = 1)
t_ci = @elapsed sol_ci = solve(prob_ci, SequentialCPM(); saveat = 0:20:t08)
sol_noci = solve(prob_noci, SequentialCPM(); saveat = 0:20:t08)
sol_eo = solve(prob_eo, SequentialCPM(); saveat = 0:20:t08)
const T_RELAX = Int(v8(:t_relax))
Markdown.parse(
    "One sprout run, 202 × 202, $t08 code MCS ($(t08 - T_RELAX) MCS after relaxation): " *
        "**$(round(t_ci; digits = 1)) s** on $MACHINE."
)

#-
for (file, sol, title) in (
        ("01_merks_2008_ci.mp4", sol_ci, "contact-inhibited (χcc = 0)"),
        ("01_merks_2008_noci.mp4", sol_noci, "no contact inhibition (χcc = χcM)"),
        ("01_merks_2008_eo.mp4", sol_eo, "extension only"),
    )
    local fig, ax, plt = pottsplot(
        sol; index = 1, color = :cell, medium_color = :white, boundaries = false,
        figure = (; size = (520, 540)), axis = (; title)
    )
    record(fig, file, eachindex(sol.t); framerate = 15) do i
        plt.index = i
    end
end
# ```@raw html
# <video src="../01_merks_2008_ci.mp4" controls autoplay loop muted playsinline width="520"></video>
# <video src="../01_merks_2008_noci.mp4" controls autoplay loop muted playsinline width="520"></video>
# <video src="../01_merks_2008_eo.mp4" controls autoplay loop muted playsinline width="520"></video>
# ```

# The contact-inhibited sprout with its field, in the style of 01a Fig. 4 (the field is 0
# during the 100 relaxation MCS):

field_video(
    "01_merks_2008_ci_field.mp4", sol_ci; title = "contact-inhibited sprout: c (log gray), isolines, cells",
    figsize = (520, 540)
)
# ```@raw html
# <video src="../01_merks_2008_ci_field.mp4" controls autoplay loop muted playsinline width="520"></video>
# ```

# Compactness of the three sprouts over time (01b Fig. 12 shows the same three regimes for
# 256 cells; our reduced build stops at 1000 code MCS). The axis is the time from the end of
# relaxation; the relaxation itself is drawn at negative times:

fig = Figure(; size = (640, 360))
ax = Axis(fig[1, 1]; xlabel = "MCS after relaxation (code MCS = this + $T_RELAX)", ylabel = "compactness C")
vlines!(ax, [0]; color = :gray70, linestyle = :dash)
for (sol, lab, col) in (
        (sol_ci, "contact-inhibited", :red3), (sol_noci, "no contact inhibition", :black),
        (sol_eo, "extension only", :steelblue),
    )
    lines!(ax, sol.t .- T_RELAX, compactness.(σs(sol)); label = lab, color = col)
end
axislegend(ax; position = :lb)
fig

# #### Pass/fail table of the reduced build

pf(ok) = ok ? "PASS" : "FAIL"
binding(class) = class == "SMOKE+FULL" || (class == "FULL" && FULL)
function verdict(ok, class)
    if ok === nothing
        return "see the FULL record table"
    elseif binding(class)
        return pf(ok)
    else
        return "info"
    end
end
fmt(x) = string(round(x; digits = 3))
ms(v) = length(v) > 1 ? "$(fmt(mean(v))) ± $(fmt(std(v))) (n = $(length(v)))" : "$(fmt(mean(v))) (n = 1)"
rows = []
addrow!(target, paper, ours, tol, class, ok) = push!(rows, (; target, paper, ours, tol, class, result = verdict(ok, class)))

## V-E1
n12 = [network(r[e1.t12]) for r in e1.std]
nr = [network(r[1440]) for r in e1.round]
addrow!(
    "V-E1 network at 12 h" * (FULL ? "" : " (200², reduced)"), "network (01a Fig. 4)",
    "$(count(isnetwork, n12))/$(length(n12)) networks; share $(ms(getproperty.(n12, :share))), lacunae $(ms(getproperty.(n12, :lacunae)))",
    FULL ? "≥ 8/10" : "all", "SMOKE+FULL", FULL ? count(isnetwork, n12) >= 8 : all(isnetwork, n12)
)
addrow!(
    "V-E1 control: λ_L = 0 share", "round islands (01a p.50)", ms(getproperty.(nr, :share)),
    "≤ elongated − 0.2", "SMOKE+FULL", mean(getproperty.(nr, :share)) <= mean(getproperty.(n12, :share)) - 0.2
)
if FULL
    n48 = [network(r[5760]) for r in e1.std]
    addrow!(
        "V-E1 coarser at 48 h", "lacunae fall (01a Figs. 4, 5)", "lacunae $(ms(getproperty.(n48, :lacunae))); share $(ms(getproperty.(n48, :share)))",
        "mean lacunae < 12 h; share ≥ 0.9", "FULL", mean(getproperty.(n48, :lacunae)) < mean(getproperty.(n12, :lacunae)) &&
            mean(getproperty.(n48, :share)) >= 0.9
    )
    for L in (10.0, 20.0, 30.0, 40.0, 50.0)
        k = count(isnetwork, full.ve5[L])
        addrow!(
            "V-E5 L = $(Int(2L)) µm at 48 h", L <= 20 ? "islands" : "network", "$k/10 networks", "≥ 8/10",
            "FULL", L <= 20 ? 10 - k >= 8 : k >= 8
        )
    end
    for J in (20.0, 5.0, 1.0)
        k = count(isnetwork, full.ve6[J])
        addrow!(
            "V-E6 J_cc = $J at 48 h", "network", "$k/10 networks; lacunae $(ms(getproperty.(full.ve6[J], :lacunae)))",
            J == 1.0 ? "≥ 8/10; lacunae ≤ standard" : "≥ 8/10", "FULL",
            k >= 8 && (J != 1.0 || mean(getproperty.(full.ve6[J], :lacunae)) <= mean(getproperty.(n48, :lacunae)))
        )
    end
else
    addrow!("V-E1 coarser at 48 h", "lacunae fall", "not run", "", "FULL", nothing)
    addrow!("V-E5, V-E6", "islands / network", "not run", "", "FULL", nothing)
end
## V-E10
addrow!("V-E10 anisotropy, elongated", "> 1 (01a Fig. 11)", ms(walks.el), "> 1.2", "SMOKE+FULL", mean(walks.el) > 1.2)
addrow!(
    "V-E10 control: round (L = 10, λ_L = 50)", "isotropic", ms(walks.ro), "< 1.2 and < elongated", "SMOKE+FULL",
    mean(walks.ro) < 1.2 && mean(walks.ro) < mean(walks.el)
)
## 2008
if FULL
    C10 = [[compactness(r[10_000]) for r in runs] for runs in full.vc3]
    C10b = [[compactness(r[10_100]) for r in runs] for runs in full.vc3]
    m3 = mean.(C10)
    addrow!(
        "V-C2 C(CI) vs C(no CI) at 10⁴ MCS", "sprouts vs compact (01b Fig. 4)", "$(fmt(m3[1])) vs $(fmt(m3[end]))",
        "difference > 0.3", "SMOKE+FULL", m3[1] < m3[end] - 0.3
    )
    low, high = mean(m3[1:5]), mean(m3[8:11])
    mid = crossing(full.ratios, m3, (low + high) / 2)
    addrow!(
        "V-C3 plateaus", "0.35 / 0.9 (01b Fig. 5)", "$(fmt(low)) / $(fmt(high))", "± 0.07", "FULL",
        abs(low - 0.35) <= 0.07 && abs(high - 0.9) <= 0.07
    )
    addrow!(
        "V-C3 transition midpoint", "≈ 0.5 (01b p.6)", mid === nothing ? "none" : fmt(mid), "[0.45, 0.65]", "FULL",
        mid !== nothing && 0.45 <= mid <= 0.65
    )
    addrow!(
        "V-C3 at 10⁴ + 100 MCS (time from the end of relaxation)", "—", "plateaus $(fmt(mean(mean.(C10b)[1:5]))) / $(fmt(mean(mean.(C10b)[8:11])))",
        "—", "reported", nothing
    )
    c4(pt) = mean(first.(full.vc4[pt]))
    addrow!(
        "V-C4 CI at J_cc = 20, 40, 80", "0.3, 0.4, 0.85 (01b Fig. 7)", join(fmt.(c4.(((20.0, true), (40.0, true), (80.0, true)))), ", "),
        "± 0.1", "FULL", abs(c4((20.0, true)) - 0.3) <= 0.1 && abs(c4((40.0, true)) - 0.4) <= 0.1 && abs(c4((80.0, true)) - 0.85) <= 0.1
    )
    addrow!(
        "V-C4 no CI at J_cc = 0, 15, 20, 40", "0.35, 0.83, 0.83, 0.83", join(fmt.(c4.(((0.0, false), (15.0, false), (20.0, false), (40.0, false)))), ", "),
        "± 0.1", "FULL", abs(c4((0.0, false)) - 0.35) <= 0.1 && all(J -> abs(c4((J, false)) - 0.83) <= 0.1, (15.0, 20.0, 40.0))
    )
    addrow!(
        "V-C4 rise", "monotone", "CI $(fmt(c4((80.0, true)) - c4((0.0, true)))); no CI $(fmt(c4((40.0, false)) - c4((0.0, false))))",
        "> 0.3 both", "FULL", c4((80.0, true)) - c4((0.0, true)) > 0.3 && c4((40.0, false)) - c4((0.0, false)) > 0.3
    )
    for (pt, want, v) in full.vc5
        got = mean(first.(v))
        addrow!("V-C5 χ(c,M) = $(pt[1]), $(pt[2] ? "CI" : "no CI")", "$want (01b Fig. 8)", fmt(got), "± 0.1", "FULL", abs(got - want) <= 0.1)
    end
    m7 = [mean(first.(v)) for v in full.vc7]
    mid7 = crossing(full.ss, m7, (m7[1] + m7[end]) / 2)
    addrow!(
        "V-C7 CI transition in s", "≈ 0.08–0.13 (01b Fig. 9)", mid7 === nothing ? "none" : fmt(mid7), "[0.07, 0.15]", "FULL",
        mid7 !== nothing && 0.07 <= mid7 <= 0.15
    )
    m7n = [mean(first.(v)) for v in full.vc7n]
    addrow!("V-C7 no CI at s = 0, 0.1, 0.25", "0.93–0.97", join(fmt.(m7n), ", "), "0.95 ± 0.1", "FULL", all(x -> abs(x - 0.95) <= 0.1, m7n))
    c9(T, mode) = mean(first.(full.vc9[(T, mode)]))
    addrow!(
        "V-C9 T = 50", "ext-only ≈ 1, ext-retr sprouts (01b Fig. 11)",
        "ext-only $(fmt(c9(50.0, :extension_only))); ext-retr $(fmt(c9(50.0, :extension_retraction)))", "> 0.85; < 0.5", "SMOKE+FULL",
        c9(50.0, :extension_only) > 0.85 && c9(50.0, :extension_retraction) < 0.5
    )
    addrow!(
        "V-C9 T = 800", "break-up", "ext-only $(fmt(c9(800.0, :extension_only))); ext-retr $(fmt(c9(800.0, :extension_retraction)))",
        "both < 0.3", "FULL", c9(800.0, :extension_only) < 0.3 && c9(800.0, :extension_retraction) < 0.3
    )
    ratio12 = mean(full.vc12.ci) / mean(full.vc12.no)
    addrow!(
        "V-C12 displacement CI / no CI, MCS 0 to 19 300", "85 / 42 µm ≈ 2.0 (01b Fig. 6E)",
        "$(fmt(2mean(full.vc12.ci))) / $(fmt(2mean(full.vc12.no))) µm = $(fmt(ratio12))", "[1.5, 2.5]", "FULL", 1.5 <= ratio12 <= 2.5
    )
    addrow!("V-C1 1000 cells, CI", "network (01b Fig. 2D)", "$(count(isnetwork, full.vc1.ci))/5 networks", "≥ 4/5", "FULL", count(isnetwork, full.vc1.ci) >= 4)
    addrow!(
        "V-C1 1000 cells, no CI", "islands (01b Fig. 2C)", "shares $(join(fmt.(getproperty.(full.vc1.no, :share)), ", "))",
        "share < 0.5 in ≥ 4/5", "FULL", count(r -> r.share < 0.5, full.vc1.no) >= 4
    )
else
    addrow!(
        "V-C2 (1000 MCS, reduced)", "CI sprouts, no CI compact", "CI $(ms(smoke08.ci)); no CI $(ms(smoke08.noci))",
        "difference > 0.2", "SMOKE+FULL", mean(smoke08.ci) < mean(smoke08.noci) - 0.2
    )
    addrow!(
        "V-C9 (1000 MCS, reduced, T = 50)", "ext-only stays compact", "ext-only $(ms(smoke08.eo)); ext-retr $(ms(smoke08.ci))",
        "difference > 0.2", "SMOKE+FULL", mean(smoke08.eo) - mean(smoke08.ci) > 0.2
    )
    for t in ("V-C1", "V-C3", "V-C4", "V-C5", "V-C7", "V-C9 (T = 50, 800)", "V-C12")
        addrow!(t, "01b", "not run", "", "FULL", nothing)
    end
end
Markdown.parse(
    """
    | Target | Paper | Ours | Tolerance | Class | Result |
    |---|---|---|---|---|---|
    """ * join(["| $(r.target) | $(r.paper) | $(r.ours) | $(r.tol) | $(r.class) | $(r.result) |" for r in rows], "\n")
)

# ### Every check of the full run
#
# Every check of the frozen FULL tier, applied to the record's per-replicate rows
# (`replicates.tsv`) by its evaluator and recomputed from those rows by the frozen page
# test. Verdicts bind on the code counter (TST's loop counter, which includes the 100
# relaxation MCS). This table is the same in every build:

Markdown.parse(full_verdicts_md)

# The record's provenance:

Markdown.parse(
    "Commit `$(record_prov["commit"][1:8])`, $(record_prov["cpu"]) (" *
        "$(record_prov["threads"]) threads, Julia $(record_prov["julia"])); $(record_prov["jobs"]) runs; " *
        "the record's stamp of the test file's sha256 `$(record_prov["frozen_test_sha256"][1:12])…`. V-C12 was re-read from MCS 0 " *
        "on $(record_prov["vc12_mcs0"]["date"]) ($(record_prov["vc12_mcs0"]["decision"])) from the stored snapshots, " *
        "with no new runs, at commit `$(record_prov["vc12_mcs0"]["commit"][1:8])` (`vc12_mcs0.jl`, `vc12_mcs0.tsv`); " *
        "the amended record's stamp of the test file's sha256 is `$(record_prov["vc12_mcs0"]["frozen_test_sha256"][1:12])…`."
)

# The 2008 sweep means at both clocks (`points.tsv`). The binding reading is the
# code counter N; the other is N + 100 code MCS, which is N MCS after relaxation:

Markdown.parse(
    "| Row | Point | n | mean C at N code MCS | mean C at N MCS after relaxation (code MCS = N + 100) |\n|---|---|---|---|---|\n" *
        join(
        [
            "| $(p["row"]) | $(p["point"]) | $(p["n"]) | $(p["mean_C_N"]) ± $(p["std_C_N"]) | $(p["mean_C_N+100"]) ± $(p["std_C_N+100"]) |"
                for p in record_points
        ], "\n"
    )
)

# V-C3 (01b Fig. 5) from the record, at both clocks:

let pts = filter(p -> p["row"] == "V-C3", record_points)
    x = [parse(Float64, split(p["point"])[end]) for p in pts]
    fig = Figure(; size = (640, 360))
    ax = Axis(
        fig[1, 1]; xlabel = "χcc / χcM", ylabel = "compactness C",
        title = "V-C3: 10⁴ MCS after relaxation (code MCS 10 100) and code MCS 10⁴"
    )
    band!(ax, [0.0, 0.4], [0.28, 0.28], [0.42, 0.42]; color = (:gray80, 0.6))
    band!(ax, [0.7, 1.0], [0.83, 0.83], [0.97, 0.97]; color = (:gray80, 0.6))
    scatterlines!(ax, x, [parse(Float64, p["mean_C_N+100"]) for p in pts]; label = "10⁴ MCS after relaxation", color = :red3)
    scatterlines!(ax, x, [parse(Float64, p["mean_C_N"]) for p in pts]; label = "code MCS 10⁴ (binding)", color = :black)
    axislegend(ax; position = :lt)
    fig
end

# The gray bands are the pre-registered plateaus (0.35 ± 0.07, 0.9 ± 0.07).
#
# Rows that fail:

failing = [
    ["- $(r.target): ours $(r.ours), tolerance $(r.tol)." for r in rows if r.result == "FAIL"];
    ["- $(v["row"]) $(v["check"]) (full run): ours $(v["ours"]), tolerance $(v["rule"])." for v in record_verdicts if v["result"] == "FAIL"]
]
Markdown.parse(isempty(failing) ? "None." : join(failing, "\n"))

# ### 01b: every check
#
# Every row and negative control of the frozen 01b test, as the record's
# `verdicts.tsv` gives them; the frozen record tier recomputes each from `sweeps.tsv` and
# `series.tsv`. Controls must fail.

Markdown.parse(
    RECORD_01B === nothing ? "No 01b record yet (provisional)." :
        "| Row | Check | Ours | Rule | Result |\n|---|---|---|---|---|\n" *
        join(
            [
                "| $(v["row"]) | $(v["check"]) | $(mdcell(v["ours"])) | $(mdcell(v["rule"])) | " *
                (v["control"] == "true" ? "$(v["result"]) (control; must fail)" : v["result"]) * " |"
                for v in b01_verdicts
            ], "\n"
        )
)

# ### Open questions for the authors
#
# The questions on our open question list (model-specs README §5), blocking ones first:
#
# - **[B]** The 01a supplementary methods: the target length (50 px from "about 100 µm",
#   or the 60 px of every 2006-labeled file), E₀ (2000 or 5000) and the real Fig. 4
#   geometry and seeding. The answer changes the 2006 defaults (`L`, `E₀`) and the seeding
#   row of the deviations table, and may unpark V-E2–V-E4.
# - **[B]** Do the paper's MCS counts include the 100 relaxation MCS? The answer fixes the
#   time axis of every 2008 row (we bind on the counter that includes them and report both).
# - The analysis scripts for compactness and H − H₀, and the morphometry code (01a p.46).
#   They would unpark V-E2–V-E4 and V-C11 and confirm our compactness.
# - Parameter files for 01b Figs. 3, 5, 7–10, 12–13 and the code for the continuous
#   χ(c,c)/χ(c,M) sweep. They would unpark V-C8, V-C10 and V-C11.
# - The enclosing lattice of 01b Fig. 2 and the Fig. 10/12 lattices.
# - At what time were the 01a Fig. 6 (cell length) and Fig. 7 (adhesion) snapshots
#   taken? We classify them at 48 h, the last Fig. 4 time (V-E5, V-E6); the answer moves
#   those rows to the stated time.
#
# Answers are recorded as a new row in the deviations table and a dated changelog entry
# below.
#
# ### Provenance and how to cite
#
# Cite Merks et al. (2006) and Merks et al. (2008) first, then PottsModels at the version
# and commit of this build:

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
# | 2026-10-05 | First version: targets pre-registered from spec 01 §5 (reduced run) | pre-registration |
# | 2026-10-07 | Deviations table in the four-column form (ours, paper, suspected cause, author question), seeded from the pre-registration review rows, with the parked targets as rows; the "Attempts per MCS" row dropped and the Units paragraph corrected (our attempts per MCS equal TST's); timings name machine and backend; cells drawn without outlines, the field videos with a translucent cell fill. No target, tolerance or verdict changed | the pre-registration review; the rendering policy |
# | 2026-10-08 | The full-run record `data/01/full-2026-10-08/` (590 runs, the frozen FULL tier): its verdicts in §5, its failing checks in the deviations table, the sweep means at both clocks; the "at risk" V-C3 row replaced by the record's verdict; one color per cell in the cell videos; two full-run replicates as release videos. No target, tolerance or seed changed | full runs are offline and their records committed; one color per cell |
# | 2026-10-08 | Rewritten in the order shared by the paper-model pages: intro, the `@potts_model` code, a minimal run, the results (key figures against the papers from the record `data/01/full-2026-10-08/`, the full-run videos of `reproductions-2026-10-08-merks`, a verdict summary, the deviations table) and this collapsed Details section with everything else; contact wording removed. No target, tolerance, seed or verdict changed | one layout for every paper-model page |
# | 2026-10-09 | V-C12 measured from MCS 0, the origin of 01b Fig. 6E, instead of MCS 100. The frozen definition was amended and the band kept. The record's stored snapshots were re-read, with no new runs (`vc12_mcs0.tsv` in `data/01/full-2026-10-08/`). The ratio is 2.017 and passes (it was 1.26 and failed), so 37 of 37 checks pass. The attempts-per-MCS deviation row was added: the paper's 40 000 against our 39 204 | the paper, not the authors' code, is the target |
# | 2026-10-09 | The 01b digitized targets (Figs. 5, 7–10, 12, 13): a §3 section drawing the paper's digitized curves against the record `data/01/full-01b-*` once it lands (provisional until then), the inferred set-ups I1–I7 as provisional deviation rows, and every 01b check in the Details. No 2006/2008 target, tolerance, seed or verdict changed | the 01b targets, pre-registered |
# | 2026-10-13 | V-C4's CI target at J(c,c) = 40 is 0.4 (was 0.3) and V-C5's CI target at χ(c,M) = 500 is 0.4 (was 0.35), both ± 0.1. The record's values (0.378 and 0.399) pass as before, re-derived with no new runs. The attempts-per-MCS row now credits N = 200² to the paper's rule (N = the number of lattice sites) on the lattice of its parameter files, not to the paper's text | paper audit: 01b Figs. 7 and 8 at 400 dpi read ≈ 0.40 at both points (digitized 0.401 and 0.396) |
# | 2026-12-25 | Layout and prose only: the biology, the videos, a quickstart and the model come first; the figures name mechanisms instead of check ids; the deviations table, every verdict and the provenance are in this audit. No target, tolerance, seed, run length, record or verdict changed | one showcase layout for every paper-model page |
#
# ```@raw html
# </details>
# ```
