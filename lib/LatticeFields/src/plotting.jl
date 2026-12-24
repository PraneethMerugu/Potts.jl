# Plotting without Makie: the functions that `LatticeFieldsMakieExt` adds its recipe to, and
# the grid the recipe draws. `fieldplot` and `fieldplot!` have no methods here. The recipe
# defines `fieldplot(args...; kw...)`, and a fallback method here would be overwritten, so
# the extension could not precompile. The hint of `__init__` names the backend to load.

"""
    fieldplot(source, c; index = automatic, slice = nothing, kwargs...)
    fieldplot(position, source, c; kwargs...)

Plot field `c` of a solution or a run at one save.

The dimension of the field sets the plot: a line in 1D, a heatmap in 2D and a volume in 3D.
CairoMakie draws no volumes: with it, plot a plane of a 3D field with `slice`. Load a
Makie backend first (`using CairoMakie` or `using GLMakie`).

The axes show lattice coordinates. A node is drawn at its site center, and a node of a
coarse field covers its block of sites. A solution without coordinates counts nodes
instead, with node `i` centered at `i`.

# Arguments
- `source`: a lattice field solution (`LatticeSolution` or `FieldSolution`), or a Potts run
  (`PottsSolution`, `PottsFrames` or `PottsIntegrator`). An `Observable` of one also works.
  `PottsFrames` need their problem: `PottsFrames(path; prob)`.
- `c`: any key that `sol[c]` takes, for example `:c` or the variable. It must name a field.
- `position`: a figure position, for example `fig[1, 2]`.

# Keyword Arguments
- `index = automatic`: the number of the save to draw, an `Int` or an `Observable`. The
  default is the last save. An integrator has no saves: it draws its current state.
- `slice = nothing`: a plane of a 3D field, `axis => k`. The axis is `:x`, `:y` or `:z`, and
  `k` is the node number on it: `slice = :z => 32`.
- `colormap`: the colormap.
- `colorrange = automatic`: the color limits. The default is the range over every save of a
  solution, so colors keep their meaning in a video. For `PottsFrames` and an integrator, it
  is the range of the grid drawn.
- `kwargs...`: Makie's generic plot attributes, for example `alpha`, `colorscale`,
  `nan_color` and `visible`.

# Returns
- `fieldplot(source, c)`: a `Makie.FigureAxisPlot`, which unpacks as `fig, ax, plt`.
- `fieldplot(position, source, c)`: a `Makie.AxisPlot`, which unpacks as `ax, plt`.

`plt.index = i` draws save `i`. `Colorbar(fig[1, 2], plt)` adds the color bar.

Throws an `ArgumentError` when `c` is not a field, when the source has no saves, or when
`index` is not one of them.

# Makie's own plots
`heatmap`, `contour`, `contourf` and `surface`, and their forms with `!`, take the same
`source` and `c`: `contour(source, c; index, slice, kwargs...)`. They need a 2D field on a
square lattice, or a `slice` of a 3D one. `index` and `slice` are as above, and `kwargs...`
are the attributes of Makie's plot. Their automatic color range is that of the grid drawn,
not of the run: set `colorrange` in a video.

# Examples
```julia
using LatticePDE, CairoMakie
fig, ax, plt = fieldplot(sol, :c)
Colorbar(fig[1, 2], plt; label = "c")

# a video
record(fig, "c.mp4", eachindex(sol.t); framerate = 12) do i
    plt.index = i
end

# contour lines of save 3 over its heatmap
fig, ax, plt = heatmap(sol, :c; index = 3)
contour!(ax, sol, :c; index = 3, color = :white)
```

See also [`fieldplot!`](@ref).
"""
function fieldplot end

"""
    fieldplot!(ax, source, c; kwargs...)
    fieldplot!(source, c; kwargs...)

Add a [`fieldplot`](@ref) of field `c` to an axis.

Without `ax`, the plot goes to Makie's current axis. Load a Makie backend first
(`using CairoMakie` or `using GLMakie`).

# Arguments
- `ax`: a Makie axis or scene.
- `source`, `c`: as for [`fieldplot`](@ref).

# Keyword Arguments
- `kwargs...`: as for [`fieldplot`](@ref).

# Returns
- The plot, a `Makie.Plot`.

# Examples
```julia
using LatticePDE, CairoMakie
fig = Figure()
i = Observable(1)
fieldplot!(Axis(fig[1, 1]), sol, :c; index = i)
i[] = 5          # draws save 5
```

See also [`fieldplot`](@ref).
"""
function fieldplot! end

"""
    LatticeFields.field_frame(source, field, index = nothing) -> NamedTuple

Return one grid of `field` with the coordinates to draw it at.

[`fieldplot`](@ref) reads every source through this function. A package adds a method for
its own solution type to make `fieldplot` draw it.

# Arguments
- `source`: a `FieldSolution` or a `LatticeSolution`. CorePotts adds methods for a
  `PottsSolution`, `PottsFrames` and a `PottsIntegrator`.
- `field`: any key that `source[field]` takes.
- `index = nothing`: the save number. `nothing` is the last save, or the current state of an
  integrator.

# Returns
A `NamedTuple` with these entries:
- `values::Array`: a host copy of the grid, one axis per lattice axis.
- `centers::Tuple`: the node centers on each axis, one `Vector{Float64}` per axis
  ([`LatticeFields.frame_centers`](@ref)).
- `hexagonal::Bool`: `true` on a hexagonal lattice. The centers are then lattice
  coordinates, and the node at `(q, r)` lies at `(q + r / 2, √3 / 2 * r)`.
- `t`: the time of the grid.
- `saves::UnitRange{Int}`: the saves that an automatic color range covers. It is empty for
  a source that keeps no saves in memory.

Throws an `ArgumentError` when `field` is not a field of the source, and when `index` is not
a save of it.

# Examples
```julia
frame = LatticeFields.field_frame(sol, :c, 3)
frame.values == sol[:c][3]
```

See also [`LatticeFields.frame_index`](@ref).
"""
function field_frame end

function field_frame(
        sol::Union{Problems.FieldSolution, Problems.LatticeSolution}, field,
        index::Union{Nothing, Integer} = nothing
    )
    n = length(sol.t)
    i = frame_index(index, n)
    s = Problems.field_series(sol, field)
    values = Array(s[i, ntuple(_ -> Colon(), ndims(s) - 1)...])
    return (;
        values, centers = frame_centers(Problems.site_centers(sol), size(values)),
        hexagonal = _is_hexagonal(sol), t = sol.t[i], saves = 1:n,
    )
end

# the grid geometry is in the program that the solution's symbol table holds
function _is_hexagonal(sol)
    ix = Problems._lindex(sol)
    prog = ix isa Problems.LatticeIndex ? ix.program[] : nothing
    return prog !== nothing && first(prog.hierarchy).grid.geometry == IR.HEX
end

"""
    LatticeFields.frame_index(index, n) -> Int

Return the save number that `index` names among `n` saves.

# Arguments
- `index`: a save number, or `nothing` for the last save.
- `n`: the number of saves.

# Returns
- `Int`: the save number. Throws an `ArgumentError` when there are no saves, or when `index`
  is outside `1:n`.

# Examples
```jldoctest
julia> using LatticeFields

julia> LatticeFields.frame_index(nothing, 5), LatticeFields.frame_index(2, 5)
(5, 2)
```
"""
function frame_index(index::Union{Nothing, Integer}, n::Integer)
    n > 0 || throw(ArgumentError("the source has no saved states to draw"))
    i = index === nothing ? n : index
    1 <= i <= n || throw(ArgumentError("save `index = $i` is outside 1:$n"))
    return Int(i)
end

"""
    LatticeFields.frame_centers(sites, dims) -> Tuple

Return the node centers on each axis of a grid of size `dims`.

# Arguments
- `sites`: the site centers of the lattice, one range per axis, or `nothing` when the
  source has no coordinates.
- `dims`: the size of the grid.

# Returns
- One `Vector{Float64}` per axis. An axis with one node per site has the site centers. An
  axis whose nodes each cover a block of `k` sites has the block centers. Any other axis
  counts its nodes, `1:n`.

# Examples
```jldoctest
julia> using LatticeFields

julia> LatticeFields.frame_centers((0.5:1.0:7.5,), (2,))
([2.0, 6.0],)
```
"""
function frame_centers(sites::Tuple, dims::Tuple)
    length(sites) == length(dims) || return frame_centers(nothing, dims)
    return map(sites, dims) do r, n
        length(r) == n && return collect(Float64, r)
        (n > 0 && length(r) % n == 0) || return collect(Float64, 1:n)
        # `length(r) > n ≥ 1`, so the step is defined
        k = length(r) ÷ n
        h = Float64(r[2] - r[1])
        return [Float64(first(r)) + ((j - 1) * k + (k - 1) / 2) * h for j in 1:n]
    end
end
frame_centers(::Nothing, dims::Tuple) = map(n -> collect(Float64, 1:n), dims)

# A call of `fieldplot` with no Makie loaded is a `MethodError` of a function with no
# methods: say what to load. A call with keywords fails in `Core.kwcall`, whose second
# argument is the function.
function _makie_hint(io::IO, e::MethodError, _, _)
    f = e.f === Core.kwcall && e.args isa Tuple ? e.args[2] : e.f
    (f === fieldplot || f === fieldplot!) && isempty(methods(f)) && print(
        io, "\n`", nameof(f), "` needs a Makie backend: load one with ",
        "`using CairoMakie` or `using GLMakie`."
    )
    return nothing
end

function __init__()
    Base.Experimental.register_error_hint(_makie_hint, MethodError)
    return nothing
end
