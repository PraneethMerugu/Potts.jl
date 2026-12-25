# The record figure of docs/models/merks.jl (its `<<figure>>`): four results of the papers
# in the committed full run. Gray bands are the papers' values with the tolerances fixed
# before the run (lib/PottsModels/reproductions/01_merks.jl).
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
