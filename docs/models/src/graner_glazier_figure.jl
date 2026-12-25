# The record figure of docs/models/graner_glazier.jl (its `<<figure>>`): the boundary
# fractions of the committed full run, with the papers' values from its verdict table.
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
