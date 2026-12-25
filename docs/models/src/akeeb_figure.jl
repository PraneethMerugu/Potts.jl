# The record figure of docs/models/akeeb.jl (its `<<figure>>`): the committed full run at
# the nine compared parameter points, and the phenotype fractions of the full sweep.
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
