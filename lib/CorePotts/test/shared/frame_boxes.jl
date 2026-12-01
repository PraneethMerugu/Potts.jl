# The site walk's boxes recounted on the host (`src/site_walk.jl`, "Boxes"): per axis of
# length `E`, the least and the largest coordinate of a cell's sites in frame 0 (the
# 0-based coordinate `x`, rows `1:N`) and frame 1 (`(x + E ÷ 2) mod E`, rows `N + 1:2N`).

"""The two-frame boxes of the cells `cs` (columns in that order) from the ownership `σ`:
`(; lo, hi)`, `2N` rows; a cell without sites has an empty box (`typemax`, `typemin`)."""
function frame_boxes(σ, lat, cs)
    N = ndims(lat)
    lo = fill(typemax(Int32), 2N, length(cs))
    hi = fill(typemin(Int32), 2N, length(cs))
    col = Dict(Int(c) => j for (j, c) in enumerate(cs))
    for i in eachindex(σ)
        j = get(col, Int(σ[i]), 0)
        j == 0 && continue
        x = coordinates(lat, i) .- 1
        f = (x..., ntuple(k -> mod(x[k] + lat.dims[k] ÷ 2, lat.dims[k]), N)...)
        lo[:, j] .= min.(lo[:, j], f)
        hi[:, j] .= max.(hi[:, j], f)
    end
    return (; lo, hi)
end

"""Whether the region `reg` (`_walk_region`) holds every site of cell `c` in `σ`."""
function region_covers(reg, σ, lat, c)
    return all(eachindex(σ)) do i
        σ[i] == c || return true
        x = coordinates(lat, i)
        all(1:ndims(lat)) do k
            a, n, E = reg[k]
            mod(x[k] - a, E) < n
        end
    end
end

"""The least circular arc on an axis of length `E` that holds the 1-based coordinates
`xs` (the longest gap between neighbors left out); for a closed axis, `max - min + 1`."""
function least_arc(xs, E, periodic)
    u = sort(unique(xs))
    periodic || return u[end] - u[1] + 1
    gaps = [diff(u); u[1] + E - u[end]]
    return E - maximum(gaps) + 1
end
