# Plotting without Makie: the functions that `CorePottsMakieExt` adds its recipes to, and
# what the recipes read from a run (the kind names, the grid of a field). The plot functions
# have no methods here. A recipe defines `pottsplot(args...; kw...)`, and a fallback method
# here would be overwritten, so the extension could not precompile. The hint of `__init__`
# names the backend to load.

"""
    pottsplot(source; index = automatic, slice = nothing, color = :kind, kwargs...)
    pottsplot(prob, u; kwargs...)
    pottsplot(position, source; kwargs...)

Draw the cells of a Potts state on the lattice.

A 2D lattice is drawn as colored sites with cell outlines. A 3D lattice is drawn as voxels,
and `slice` draws one plane of it as a 2D plot. Load a Makie backend first
(`using CairoMakie` or `using GLMakie`).

# Arguments
- `source`: a `PottsSolution`, `PottsFrames`, a `PottsIntegrator` (its current state), a
  `PottsProblem` (its initial state) or a `CPMState`. An `Observable` of one also works.
- `prob`, `u`: a problem and a host state of it, for a state that is not in a solution.
- `position`: a figure position, for example `fig[1, 2]`.

A `CPMState` alone holds no lattice, obstacles or names. It is drawn on square sites of
width 1, with the kinds labeled by number. For a hexagonal lattice, use
`pottsplot(prob, u)`.

# Keyword Arguments
- `index = automatic`: the number of the save to draw, an `Int` or an `Observable`. The
  default is the last save. A source without saves refuses it.
- `slice = nothing`: a plane of a 3D lattice, `axis => k`. The axis is `:x`, `:y` or `:z`,
  and `k` is the site number on it: `slice = :z => 32`. After the plot is made, `k` can
  change, but the plot stays 2D.
- `color = :kind`: what the color of a site shows.
  - `:kind`, `:cell` or `:cluster`: one color per kind, cell or cluster.
  - Any other `Symbol`, or a symbolic variable: a quantity of the model, read as
    `sol[x, i]`. It can have one value per cell or one per site. A `Symbol` is never a color
    name: `color = :red` is an error.
  - A vector with one value per cell, or an array with one value per site.
  - A color, for example `RGBf(1, 0, 0)`: every cell in that color.
  - `nothing`: no site colors, to draw outlines and links over another plot.
- `colormap = automatic`: a colormap for values. For kinds, it is a list of colors, or
  pairs such as `[:dark => :navy, :light => :orange]`.
- `colorrange = automatic`: the color limits for values. The default is the range over every
  save of a solution, so colors keep their meaning in a video. For the other sources, it is
  the range of the state drawn.
- `boundaries = true`: draw the cell outlines.
- `strokecolor`, `strokewidth`: the color and the width of the outlines.
- `links = false`: `true` draws the links of every relationship. A name such as `:bond`
  draws the links of that relationship.
- `linkcolor`, `linkwidth`: the color and the width of the links.
- `medium_color`: the color of the medium.
- `obstacle_color`: the color of frozen medium sites and of sites outside the domain.
- `inspect = (:volume,)`: the quantities that Makie's `DataInspector` shows for a cell,
  beside its number and kind.
- `label = automatic`: the labels in `axislegend(ax)`. The default is the kind names.
- `kwargs...`: Makie's generic plot attributes, for example `alpha`, `colorscale`,
  `nan_color` and `visible`.

# Returns
- `pottsplot(source)`: a `Makie.FigureAxisPlot`, which unpacks as `fig, ax, plt`.
- `pottsplot(position, source)`: a `Makie.AxisPlot`, which unpacks as `ax, plt`.

`plt.index = i` draws save `i`. `axislegend(ax)` adds the legend of the kinds, and
`Colorbar(fig[1, 2], plt)` adds the color bar of a quantity.

Throws an `ArgumentError` when `index` is not a save, when `slice` does not fit the lattice,
or when `color` is not a quantity of the model.

# Examples
```julia
using Potts, CairoMakie
sol = solve(prob, SequentialCPM(); saveat = 10)
fig, ax, plt = pottsplot(sol)                      # the last save, colored by kind
axislegend(ax)

fig, ax, plt = pottsplot(sol; color = :volume, index = 1)
Colorbar(fig[1, 2], plt; label = "volume")

# a video
record(fig, "run.mp4", eachindex(sol.t); framerate = 12) do i
    plt.index = i
end
```

See also [`pottsplot!`](@ref), [`pottsboundaries`](@ref), [`contactmap`](@ref).
"""
function pottsplot end

"""
    pottsplot!(ax, source; kwargs...)
    pottsplot!(ax, prob, u; kwargs...)
    pottsplot!(source; kwargs...)

Add a [`pottsplot`](@ref) of a Potts state to an axis.

Without `ax`, the plot goes to Makie's current axis. Load a Makie backend first
(`using CairoMakie` or `using GLMakie`).

# Arguments
- `ax`: a Makie axis or scene.
- `source`, or `prob` and `u`: as for [`pottsplot`](@ref).

# Keyword Arguments
- `kwargs...`: as for [`pottsplot`](@ref).

# Returns
- The plot, a `Makie.Plot`.

# Examples
```julia
using Potts, CairoMakie
fig = Figure()
i = Observable(1)
pottsplot!(Axis(fig[1, 1]), sol; index = i)
i[] = 5          # draws save 5
```

See also [`pottsplot`](@ref).
"""
function pottsplot! end

"""
    pottsboundaries(source; index = automatic, slice = nothing, kwargs...)
    pottsboundaries(prob, u; kwargs...)
    pottsboundaries(position, source; kwargs...)

Draw only the cell outlines of a 2D Potts state, or of a plane of a 3D state.

An outline is every edge between two sites with different cell numbers. The edge of the
lattice has no outline. [`pottsplot`](@ref) draws the same outlines. Load a Makie backend
first (`using CairoMakie` or `using GLMakie`).

# Arguments
- `source`, or `prob` and `u`: as for [`pottsplot`](@ref).
- `position`: a figure position, for example `fig[1, 2]`.

# Keyword Arguments
- `index = automatic`, `slice = nothing`: as for [`pottsplot`](@ref). A 3D lattice needs a
  `slice`.
- `color`, `linewidth`, `linestyle`: the line style, as in Makie's `linesegments`.
- `kwargs...`: Makie's generic plot attributes, for example `alpha` and `visible`.

# Returns
- `pottsboundaries(source)`: a `Makie.FigureAxisPlot`, which unpacks as `fig, ax, plt`.
- `pottsboundaries(position, source)`: a `Makie.AxisPlot`, which unpacks as `ax, plt`.

Throws an `ArgumentError` when `index` is not a save, or when a 3D lattice has no `slice`.

# Examples
```julia
using Potts, CairoMakie
fig, ax, plt = fieldplot(sol, :c)
pottsboundaries!(ax, sol; color = :white)
```

See also [`pottsboundaries!`](@ref), [`pottsplot`](@ref).
"""
function pottsboundaries end

"""
    pottsboundaries!(ax, source; kwargs...)
    pottsboundaries!(ax, prob, u; kwargs...)
    pottsboundaries!(source; kwargs...)

Add the cell outlines of a Potts state to an axis.

Without `ax`, the plot goes to Makie's current axis. Load a Makie backend first
(`using CairoMakie` or `using GLMakie`).

# Arguments
- `ax`: a Makie axis or scene.
- `source`, or `prob` and `u`: as for [`pottsplot`](@ref).

# Keyword Arguments
- `kwargs...`: as for [`pottsboundaries`](@ref).

# Returns
- The plot, a `Makie.Plot`.

See also [`pottsboundaries`](@ref).
"""
function pottsboundaries! end

"""
    contactmap(source; index = automatic, normalize = false, kwargs...)
    contactmap(prob, u; kwargs...)
    contactmap(position, source; kwargs...)

Draw the boundary length between every two kinds as a heatmap, with the kind names on the
axes.

A bond is a pair of neighboring sites in the problem's contact neighborhood. It counts for
the kinds of its two owners when the owners differ, with the neighborhood's weight. The map
is symmetric: entries `(a, b)` and `(b, a)` show the same length. Load a Makie backend first
(`using CairoMakie` or `using GLMakie`).

# Arguments
- `source`: a `PottsSolution`, `PottsFrames` with their problem, a `PottsIntegrator` or a
  `PottsProblem`. An `Observable` of one also works. A `CPMState` alone holds no lattice or
  neighborhood: use `contactmap(prob, u)`.
- `prob`, `u`: a problem and a host state of it.
- `position`: a figure position, for example `fig[1, 2]`.

# Keyword Arguments
- `index = automatic`: the number of the save, as for [`pottsplot`](@ref).
- `normalize = false`: with `true`, divide by the total boundary length of the state. Each
  pair of kinds counts once in the total.
- `colormap`, `colorrange` and `kwargs...`: as in Makie's `heatmap`.

# Returns
- `contactmap(source)`: a `Makie.FigureAxisPlot`, which unpacks as `fig, ax, plt`.
- `contactmap(position, source)`: a `Makie.AxisPlot`, which unpacks as `ax, plt`.

`Colorbar(fig[1, 2], plt)` adds the color bar.

# Examples
```julia
using Potts, CairoMakie
fig, ax, plt = contactmap(sol; normalize = true)
Colorbar(fig[1, 2], plt; label = "fraction of the boundary length")
```

See also [`contactmap!`](@ref), [`pottsplot`](@ref).
"""
function contactmap end

"""
    contactmap!(ax, source; kwargs...)
    contactmap!(ax, prob, u; kwargs...)
    contactmap!(source; kwargs...)

Add a [`contactmap`](@ref) to an axis.

Without `ax`, the plot goes to Makie's current axis. The kind names are on the axes only
when `contactmap` makes the axis. Load a Makie backend first (`using CairoMakie` or
`using GLMakie`).

# Arguments
- `ax`: a Makie axis or scene.
- `source`, or `prob` and `u`: as for [`contactmap`](@ref).

# Keyword Arguments
- `kwargs...`: as for [`contactmap`](@ref).

# Returns
- The plot, a `Makie.Plot`.

See also [`contactmap`](@ref).
"""
function contactmap! end

# ---------------------------------------------------------------------------------------
# What the recipes read from a run

"""
    CorePotts._kind_names(x) -> Union{Nothing, Vector{Symbol}}

Return the kind names of a run in kind-number order, the medium first, or `nothing` when it
has no names.

The Makie recipes label kind `k` with entry `k + 1`, and with `"Kind k"` for `nothing`. A
symbolic layer adds a method for its model description (`CPMFunction.sys`).

# Arguments
- `x`: a problem, integrator, solution or frames, read through to their model description.
  Anything else has no names.

# Returns
- `Vector{Symbol}`, or `nothing`.
"""
_kind_names(::Any) = nothing
_kind_names(x::Union{PottsProblem, PottsIntegrator}) = _kind_names(x.f.sys)
_kind_names(x::Union{PottsSolution, PottsFrames}) = _kind_names(x.prob)

# `LatticeFields.field_frame` of a run: the grid of a site quantity, for `fieldplot`
function LatticeFields.field_frame(
        sol::PottsSolution, field, index::Union{Nothing, Integer} = nothing
    )
    n = length(sol.t)
    i = LatticeFields.frame_index(index, n)
    return _field_frame(sol.prob, sol.prob.p, field, sol.u[i], sol.t[i], 1:n)
end
# (written frames are read from disk one at a time, so no color range covers them all)
function LatticeFields.field_frame(
        frames::PottsFrames, field, index::Union{Nothing, Integer} = nothing
    )
    prob = frames.prob
    prob === nothing && throw(
        ArgumentError(
            "written frames hold no model, so they have no field names; give the run's " *
                "problem, `PottsFrames(path; prob)`"
        )
    )
    i = LatticeFields.frame_index(index, length(frames.t))
    return _field_frame(prob, prob.p, field, frames.u[i], frames.t[i], 1:0)
end
function LatticeFields.field_frame(
        integ::PottsIntegrator, field, index::Union{Nothing, Integer} = nothing
    )
    index === nothing || throw(
        ArgumentError(
            "an integrator has no save $index: it draws its current state; for a save, " *
                "use `integ.sol`"
        )
    )
    return _field_frame(integ.prob, integ.p, field, current_state(integ), integ.t, 1:0)
end

# the site quantity `field` on the host state `u` at MCS `t`
function _field_frame(prob::PottsProblem, p, field, u, t, saves)
    S = SymbolicIndexingInterface
    values = S.getsym(prob, field)(S.ProblemState(; u, p, t))
    _is_site_quantity(prob, field, values) || throw(
        ArgumentError(
            "`$field` is not a field: it has no value per site; plot a quantity with one " *
                "value per save with `plot(sol; idxs = :name)`, and color cells by one " *
                "with `pottsplot(sol; color = :name)`"
        )
    )
    return (;
        values = Array(values),
        centers = LatticeFields.frame_centers(_site_centers(prob), size(values)),
        hexagonal = prob.lattice.geometry isa Hexagonal, t, saves,
    )
end
# A state variable has its scope (a coarse field is smaller than the lattice). Any other
# quantity is evaluated on the lattice's sites.
function _is_site_quantity(prob, field, values)
    S = SymbolicIndexingInterface
    i = S.is_variable(prob, field) ? S.variable_index(prob, field) : nothing
    i isa StateIndex && return i.scope === :site
    return values isa AbstractArray && size(values) == prob.lattice.dims
end
# site `i` covers `[(i - 1) h, i h]`, with the lattice's spacing `h`
function _site_centers(prob::PottsProblem)
    dims = prob.lattice.dims
    h = something(prob.spacing, map(_ -> 1.0, dims))
    return map((n, s) -> range(Float64(s) / 2; step = Float64(s), length = n), dims, h)
end

# A call of a plot function with no Makie loaded is a `MethodError` of a function with no
# methods: say what to load. A call with keywords fails in `Core.kwcall`, whose second
# argument is the function.
const _PLOT_FUNCTIONS = (
    pottsplot, pottsplot!, pottsboundaries, pottsboundaries!, contactmap, contactmap!,
)
function _makie_hint(io::IO, e::MethodError, _, _)
    f = e.f === Core.kwcall && e.args isa Tuple ? e.args[2] : e.f
    any(g -> g === f, _PLOT_FUNCTIONS) && isempty(methods(f)) && print(
        io, "\n`", nameof(f), "` needs a Makie backend: load one with ",
        "`using CairoMakie` or `using GLMakie`."
    )
    return nothing
end
