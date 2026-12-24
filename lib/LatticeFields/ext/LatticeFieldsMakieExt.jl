# The Makie recipe of `fieldplot` (stubs and docstrings: `src/plotting.jl`; D-410), and
# Makie's own `heatmap`, `contour`, `contourf` and `surface` of a field. Both read every
# source through `LatticeFields.field_frame`, so a package that adds a method for its
# solution type gets `fieldplot` for it.
module LatticeFieldsMakieExt

# `import`: the recipe adds methods to the parent's stubs
import LatticeFields: fieldplot, fieldplot!
using LatticeFields: LatticeFields, Problems, field_frame
using Makie: Makie
using PrecompileTools: @setup_workload, @compile_workload
using SciMLBase: SciMLBase

# (full docstring: the stub's)
# (typed, so that Makie takes the arguments as they are)
"The recipe of `fieldplot`: a line in 1D, a heatmap in 2D, a volume in 3D."
Makie.@recipe FieldPlot (source::Any, field::Any) begin
    "The number of the save to draw. The default is the last save."
    index = Makie.automatic
    "A plane of a 3D field, `:z => k`."
    slice = nothing
    "The color limits. The default is the range over the saves of the source."
    colorrange = Makie.automatic
    "The color of the line of a 1D field."
    color = @inherit linecolor :black
    "The width of the line of a 1D field."
    linewidth = @inherit linewidth 1.5
    "Smooth the heatmap of a 2D field."
    interpolate = false
    "The volume algorithm of a 3D field, as in Makie's `volume`."
    algorithm = :mip
    "The absorption of a 3D field, as in Makie's `volume`."
    absorption = 1.0f0
    Makie.mixin_colormap_attributes(; exclude = (:colorrange,))...
    Makie.mixin_generic_plot_attributes()...
end

# ---------------------------------------------------------------------------------------
# The grid to draw

_save_number(::Makie.Automatic) = nothing
_save_number(::Nothing) = nothing
_save_number(i::Integer) = Int(i)
function _save_number(i)
    throw(ArgumentError("`index` is the number of a save, an integer; got $(repr(i))"))
end

# `slice = :z => k` as (axis number, k), or `nothing`, checked against the grid size
_slice_plane(::Nothing, dims) = nothing
function _slice_plane(slice, dims)
    slice isa Pair{Symbol, <:Integer} && first(slice) in (:x, :y, :z) || throw(
        ArgumentError("`slice` is an axis and a number, `:z => 32`; got $(repr(slice))")
    )
    length(dims) == 3 || throw(
        ArgumentError("`slice` cuts a 3D field; this field is $(length(dims))D")
    )
    axis, k = findfirst(==(first(slice)), (:x, :y, :z)), Int(last(slice))
    1 <= k <= dims[axis] || throw(
        ArgumentError("`slice = $(repr(slice))` is outside 1:$(dims[axis])")
    )
    return (axis, k)
end

# the grid of one save, cut to the slice: its values, and its node centers on each axis
struct Grid{N}
    values::Array{Float64, N}
    centers::NTuple{N, Vector{Float64}}
    hexagonal::Bool
    saves::UnitRange{Int}
end
function _grid(source, field, index, slice)
    frame = field_frame(source, field, _save_number(index))
    values, centers = frame.values, frame.centers
    plane = _slice_plane(slice, size(values))
    if plane !== nothing
        axis, k = plane
        values = selectdim(values, axis, k)
        centers = Tuple(centers[d] for d in 1:3 if d != axis)
    end
    N = ndims(values)
    N in 1:3 || throw(ArgumentError("a field plot needs a 1D, 2D or 3D field; got $(N)D"))
    return Grid{N}(Array{Float64, N}(values), centers, frame.hexagonal, frame.saves)
end

# the shape of a plot is fixed when it is made: Makie keeps the child plot's type
_shape(g::Grid) = (ndims(g.values), g.hexagonal)
function _same_shape(g::Grid, shape)
    _shape(g) == shape || throw(
        ArgumentError(
            "the plot draws a $(shape[1])D grid and cannot change to a " *
                "$(ndims(g.values))D one; make a new plot"
        )
    )
    return g
end

# The range of the drawn values over every save of the source, so that the colors of a video
# keep their meaning; `nothing` for a source without saves, or for limits given by the user.
# It reads every save, so it must not depend on `index`.
function _run_range(source, field, slice, saves, colorrange, scale)
    colorrange === Makie.automatic && !isempty(saves) || return nothing
    return foldl(saves; init = (Inf, -Inf)) do r, i
        _extrema(r, _grid(source, field, i, slice).values, scale)
    end
end
# the color limits: as given, or the range of the run, or else of the grid drawn
function _limits(run_range, grid, colorrange, scale)
    colorrange === Makie.automatic || return Makie.Vec2d(colorrange)
    r = run_range === nothing ? _extrema((Inf, -Inf), grid.values, scale) : run_range
    return _padded(r, scale)
end
# (values outside the color scale's domain, zeros of a log scale, do not count)
function _extrema((lo, hi), values, scale)
    domain = Makie.defined_interval(scale)
    for v in values
        isfinite(v) && v in domain || continue
        lo, hi = min(lo, v), max(hi, v)
    end
    return lo, hi
end
# (no values, or one value: a range of nonzero width around it)
function _padded((lo, hi), scale)
    lo > hi && return Makie.Vec2d(0.1, 1)
    lo < hi && return Makie.Vec2d(lo, hi)
    pad = scale === identity ? 0.5 : abs(lo) / 10
    return Makie.Vec2d(lo - pad, hi + pad)
end

# the outer faces of the end nodes
function _extent(c::Vector{Float64})
    length(c) == 1 && return (c[1] - 0.5, c[1] + 0.5)
    return (c[1] - (c[2] - c[1]) / 2, c[end] + (c[end] - c[end - 1]) / 2)
end

# A hexagonal lattice: the node at lattice coordinates `(q, r)` lies at
# `(q + r / 2, √3 / 2 * r)`, and its tile is a hexagon of the node spacing.
_embed((q, r)) = Makie.Point2f(q + r / 2, sqrt(3) / 2 * r)
_node_points(g::Grid{2}) = [_embed((q, r)) for r in g.centers[2] for q in g.centers[1]]
function _hexagon(g::Grid{2})
    h = map(c -> length(c) > 1 ? c[2] - c[1] : 1.0, g.centers)
    # the corners in lattice coordinates, in thirds of a step
    corners = ((2, -1), (1, 1), (-1, 2), (-2, 1), (-1, -1), (1, -2))
    first, others... = map(c -> _embed(h .* c ./ 3), corners)
    path = [Makie.MoveTo(first), map(Makie.LineTo, others)..., Makie.ClosePath()]
    return Makie.BezierPath(path)
end

# ---------------------------------------------------------------------------------------
# The recipe

_grid(plot::FieldPlot) = _grid(plot.source[], plot.field[], plot.index[], plot.slice[])

function Makie.preferred_axis_type(plot::FieldPlot)
    return ndims(_grid(plot).values) == 3 ? Makie.LScene : Makie.Axis
end
function Makie.preferred_axis_attributes(::Type{Makie.Axis}, plot::FieldPlot)
    return ndims(_grid(plot).values) == 1 ? (;) : (; aspect = Makie.DataAspect())
end

function Makie.plot!(plot::FieldPlot)
    # Makie's graph is lazy: a bad source, field or slice throws its own error here, when
    # the plot is made, and not a wrapped one at the first draw
    first_grid = _grid(plot)
    shape = _shape(first_grid)
    N, hexagonal = shape
    map!(plot, [:source, :field, :index, :slice], :grid) do args...
        return _same_shape(_grid(args...), shape)
    end
    if N == 1
        map!(g -> Makie.Point2d.(g.centers[1], g.values), plot, :grid, :points)
        Makie.lines!(plot, plot.attributes, plot.points; color = plot.color)
        return plot
    end
    _limits(nothing, first_grid, plot.colorrange[], plot.colorscale[])
    # (a node whose value does not change leaves the nodes after it as they are: a change of
    # `index` changes `:grid` but not `:saves`, so `:run_range` is not computed again)
    map!(g -> g.saves, plot, :grid, :saves)
    map!(
        plot, [:source, :field, :slice, :saves, :colorrange, :colorscale], :run_range
    ) do args...
        return Ref{Any}(_run_range(args...))
    end
    map!(_limits, plot, [:run_range, :grid, :colorrange, :colorscale], :field_limits)
    map!(g -> g.values, plot, :grid, :field_values)
    colors = (; colorrange = plot.field_limits)
    if N == 2 && hexagonal
        map!(_node_points, plot, :grid, :points)
        map!(g -> vec(g.values), plot, :grid, :point_values)
        map!(_hexagon, plot, :grid, :tile)
        # (the tiles overlap a little: CairoMakie leaves hairlines between exact ones)
        Makie.scatter!(
            plot, plot.attributes, plot.points; color = plot.point_values,
            marker = plot.tile, markersize = 1.02, markerspace = :data, strokewidth = 0,
            colors...
        )
    elseif N == 2
        map!(g -> g.centers, plot, :grid, [:xs, :ys])
        Makie.heatmap!(
            plot, plot.attributes, plot.xs, plot.ys, plot.field_values; colors...
        )
    else
        map!(g -> map(_extent, g.centers), plot, :grid, [:xs, :ys, :zs])
        Makie.volume!(
            plot, plot.attributes, plot.xs, plot.ys, plot.zs, plot.field_values; colors...
        )
    end
    return plot
end

Makie.extract_colormap(plot::FieldPlot) = Makie.extract_colormap(plot.plots[1])

# ---------------------------------------------------------------------------------------
# Makie's own plots of a field: `heatmap(sol, c; index, slice)`

const FieldSource = Union{Problems.FieldSolution, Problems.LatticeSolution}
const GridPlot = Union{Makie.Heatmap, Makie.Contour, Makie.Contourf, Makie.Surface}

Makie.used_attributes(::Type{<:GridPlot}, ::FieldSource, ::Any) = (:index, :slice)
function Makie.convert_arguments(
        P::Type{<:GridPlot}, source::FieldSource, field; index = nothing, slice = nothing
    )
    return _grid_arguments(P, _grid(source, field, index, slice))
end
# A solution is a vector, and Makie plots a vector with one of these: never a field's name
for T in (Function, Makie.Distributions.Distribution, Makie.StatsBase.ECDF)
    @eval function Makie.convert_arguments(
            ::Type{<:GridPlot}, ::Problems.LatticeSolution, f::$T; kwargs...
        )
        throw(ArgumentError("a field is given by its name or variable; got $(repr(f))"))
    end
end
function _grid_arguments(P, g::Grid)
    N = ndims(g.values)
    N == 2 || throw(
        ArgumentError(
            "this plot needs a 2D field; got a $(N)D one. " *
                (N == 3 ? "Plot a plane with `slice = :z => k`" : "Use `fieldplot`")
        )
    )
    g.hexagonal && throw(
        ArgumentError("this plot needs a square grid; use `fieldplot` for a hexagonal one")
    )
    return Makie.convert_arguments(P, g.centers..., g.values)
end

# `plot(sol)` and `plot(sol; idxs = c)` of a field problem: SciMLBase's time-series recipe
# would draw one node of the grid, or fail
const SeriesPlot = Union{
    Makie.Plot{Makie.plot}, Makie.Lines, Makie.Scatter, Makie.ScatterLines, Makie.Stairs,
    Makie.Stem, Makie.BarPlot,
}
function Makie.convert_arguments(
        ::Type{<:SeriesPlot}, ::Problems.LatticeSolution; kwargs...
    )
    throw(
        ArgumentError(
            "a field has one value per node, not one curve; draw a save of field `c` " *
                "with `fieldplot(sol, c)`"
        )
    )
end

# ---------------------------------------------------------------------------------------
# The precompile workload: `fieldplot` of a 2D field and of a plane of a 3D field, with a
# color bar and a change of save. It needs no backend, and nothing is rendered or solved.

function _workload_solution(dims::NTuple{N, Int}) where {N}
    IR = LatticeFields.IR
    pb = IR.ProgramBuilder(IR.Grid(dims); periodic = ntuple(_ -> true, N), nparams = 1)
    u = IR.field!(pb, "u"; buffers = 2, storage = IR.F64)
    kb = IR.kernel(pb)
    IR.store(kb, u, IR.param(kb, 1) * IR.load(kb, u))
    IR.add!(pb, kb, "decay")
    index = Problems.LatticeIndex(;
        variables = [:u => Problems.FieldSlot(1:prod(dims), dims)], parameters = [:k => 1]
    )
    u0 = collect(range(0.0, 1.0; length = prod(dims)))
    prob = Problems.FieldProblem(
        IR.program(pb), u0, (0.0, 1.0), [0.5]; state = ["u"], kind = :rate, index
    )
    return Problems.FieldSolution(
        prob, [0.0, 1.0], [u0, u0 ./ 2], SciMLBase.ReturnCode.Success, 1, [1],
        Vector{Float64}[], (; solves = 0, budget = 0, floor = 0, newton_budget = 0)
    )
end

@setup_workload begin
    plane, cube = _workload_solution((4, 3)), _workload_solution((4, 3, 2))
    @compile_workload begin
        fig, _, plt = fieldplot(plane, :u)
        Makie.Colorbar(fig[1, 2], plt)
        plt.index = 1
        Makie.update_state_before_display!(fig)
        fieldplot(cube, :u; slice = :z => 1)
        Makie.heatmap(plane, :u; index = 1)
        Makie.CURRENT_FIGURE[] = nothing
    end
end

end
