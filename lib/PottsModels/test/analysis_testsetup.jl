# The setup of the PottsModels.Analysis tests (`analysis_tests.jl`,
# `analysis_morphology_tests.jl`): brute-force oracles for the definitions. It is a
# `*_testsetup.jl` file because several files use it: ReTestItems loads such a file in
# every run, also when a sharded run leaves out the files that use it.

@testsetup module AnalysisSetup
include(joinpath(@__DIR__, "shared", "common.jl"))
using Random: MersenneTwister
const AN = PottsModels.Analysis
# --- independent oracles (definitions, not the SciPy scans)
# ------------------------------------

# peaks: every maximal run of equal samples [l, r], strictly inside the signal, higher than
# both its neighbours; the peak is its midpoint (l + r) ÷ 2
function oracle_maxima(x)
    out = Int[]
    l = 1
    while l <= length(x)
        r = l
        while r < length(x) && x[r + 1] == x[l]
            r += 1
        end
        l > 1 && r < length(x) && x[l - 1] < x[l] && x[r + 1] < x[l] &&
            push!(out, (l + r) ÷ 2)
        l = r + 1
    end
    return out
end
# prominence: the samples reachable from the peak without passing a higher one, on each
# side; the base is the minimum there, the one nearest the peak on ties
function oracle_prominence(x, p)
    a = p
    while a > 1 && x[a - 1] <= x[p]
        a -= 1
    end
    b = p
    while b < length(x) && x[b + 1] <= x[p]
        b += 1
    end
    lmin, rmin = minimum(x[a:p]), minimum(x[p:b])
    lb = findlast(==(lmin), x[a:p]) + a - 1
    rb = findfirst(==(rmin), x[p:b]) + p - 1
    return x[p] - max(lmin, rmin), lb, rb
end
# width: the last sample at or below the reference height on each side (or the base), then
# the linear crossing between it and its inner neighbour
function oracle_width(x, p, rel)
    prom, lb, rb = oracle_prominence(x, p)
    h = x[p] - prom * rel
    i = something(findlast(j -> x[j] <= h, lb:p), 1) + lb - 1
    j = something(findfirst(k -> x[k] <= h, p:rb), rb - p + 1) + p - 1
    l = x[i] < h ? i + (h - x[i]) / (x[i + 1] - x[i]) : Float64(i)
    r = x[j] < h ? j - (h - x[j]) / (x[j - 1] - x[j]) : Float64(j)
    return r - l, l, r
end
# the distance filter on distinct heights: greedy from the highest peak
function oracle_distance(x, peaks, d)
    keep = Int[]
    for p in peaks[sortperm(x[peaks]; rev = true)]
        all(q -> abs(p - q) >= ceil(d), keep) && push!(keep, p)
    end
    return sort!(keep)
end
randperm_signal(rng, n) = Float64.(sortperm(rand(rng, n)))
# Brute-force contact graph: every pair of lattice-neighbour sites, per axis wrap.
function oracle_graph(σ, per, offs)
    n = maximum(σ; init = 0)
    g = [Set{Int}() for _ in 1:n]
    for i in CartesianIndices(σ), o in offs
        j = Tuple(i) .+ o
        all(d -> per[d] || 1 <= j[d] <= size(σ, d), 1:ndims(σ)) || continue
        j = map((x, m) -> mod1(x, m), j, size(σ))
        a, b = σ[i], σ[j...]
        a != 0 && b != 0 && a != b && push!(g[a], b)
    end
    return [sort!(collect(s)) for s in g]
end
const VN4 = [(1, 0), (-1, 0), (0, 1), (0, -1)]
const MOORE8 = [(a, b) for a in -1:1 for b in -1:1 if (a, b) != (0, 0)]
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end
