# The Makie recipes of `pottsplot`, `pottsboundaries` and `contactmap` (stubs and
# docstrings: `src/plotting.jl`; D-410), and Makie's side of `plot(sol; idxs)`.
#
# A recipe computes its children's inputs with `map!` on the plot's compute graph, so a
# change of any attribute, the save number or the source reaches the screen (D-302). The
# path is: source and `index` → `Shot` (one state with its lattice) → `Plane` (the sites to
# draw: all, or a plane of a 3D lattice) → one value or one color per site.
module CorePottsMakieExt

# `import`: the recipes add methods to the parent's stubs
import CorePotts: pottsplot, pottsplot!, pottsboundaries, pottsboundaries!, contactmap,
    contactmap!
using CorePotts: CorePotts, CPMState, Closed, Hexagonal, Lattice, PottsFrames,
    PottsIntegrator, PottsProblem, PottsSolution, cell_generations,
    cell_kinds, centroid, current_state, embed, frozen_sites, initial_state, ownership,
    volumes
using LatticeFields: field_frame, frame_index
using Makie: Makie
using PrecompileTools: @setup_workload, @compile_workload
using SciMLBase: SciMLBase
using SymbolicIndexingInterface: ProblemState, NotSymbolic, getsym, is_variable,
    is_independent_variable, symbolic_container, symbolic_type, variable_index

const RGBAf = Makie.RGBAf
const CLEAR = RGBAf(0, 0, 0, 0)

# ---------------------------------------------------------------------------------------
# Sources

const Source = Union{PottsSolution, PottsFrames, PottsIntegrator, PottsProblem, CPMState}

# `pottsplot(prob, u)`: a state with the problem that holds its lattice
struct StateOf{P <: PottsProblem, U <: CPMState}
    prob::P
    u::U
end

_problem(x::Union{PottsSolution, PottsFrames, PottsIntegrator, StateOf}) = x.prob
_problem(prob::PottsProblem) = prob
_problem(::CPMState) = nothing

_save_number(::Union{Nothing, Makie.Automatic}) = nothing
_save_number(i::Integer) = Int(i)
function _save_number(i)
    throw(ArgumentError("`index` is the number of a save, an integer; got $(repr(i))"))
end

# the state of save `i` (the last for `nothing`) and its MCS
function _state(x::Union{PottsSolution, PottsFrames}, i)
    n = frame_index(i, length(x.t))
    return (x.u[n], x.t[n])
end
function _state(x, i)
    i === nothing || throw(
        ArgumentError("this source has no saves, so no `index = $i`; plot a solution")
    )
    return _state(x)
end
_state(integ::PottsIntegrator) = (current_state(integ), integ.t)
_state(prob::PottsProblem) = (prob.u0, first(prob.tspan))
_state(x::StateOf) = (x.u, first(x.prob.tspan))
_state(u::CPMState) = (u, 0)

# One state to draw. A bare `CPMState` gets a closed square lattice of spacing 1.
struct Shot{U <: CPMState, L <: Lattice, N}
    prob::Any               # a `PottsProblem`, or `nothing`
    p::Any
    u::U
    t::Int
    lattice::L
    spacing::NTuple{N, Float64}
end
function _shot(source, index = nothing)
    u, t = _state(source, _save_number(index))
    ownership(u) === nothing && throw(
        ArgumentError(
            "the run saved no `ownership` (`save_idxs`), so there is no lattice to draw"
        )
    )
    prob = _problem(source)
    lattice = prob === nothing ? Lattice(size(ownership(u)); boundary = Closed()) :
        prob.lattice
    h = prob === nothing ? nothing : prob.spacing
    spacing = h === nothing ? map(_ -> 1.0, lattice.dims) : map(Float64, Tuple(h))
    p = source isa PottsIntegrator ? source.p : prob === nothing ? nothing : prob.p
    return Shot(prob, p, u, Int(t), lattice, spacing)
end

function _lattice_size(source)
    prob = _problem(source)
    return prob === nothing ? size(_shot(source).u.ownership) : prob.lattice.dims
end

# the names of the kinds, the medium first, or `nothing`
_kind_names(shot::Shot) = shot.prob === nothing ? nothing : CorePotts._kind_names(shot.prob)
_kind_label(::Nothing, k) = k == 0 ? "medium" : "Kind $k"
_kind_label(names, k) = String(names[k + 1])
# the number of cell kinds: the declared ones, or the largest number in the state
function _kind_count(shot::Shot)
    names = _kind_names(shot)
    names === nothing || return length(names) - 1
    k, v = cell_kinds(shot.u), volumes(shot.u)
    return maximum((Int(k[c]) for c in eachindex(k) if v[c] > 0); init = 0)
end

# ---------------------------------------------------------------------------------------
# The sites to draw

# `slice = :z => k` as (axis number, k), or `nothing`, checked against the lattice size
_slice_plane(::Nothing, dims) = nothing
function _slice_plane(slice, dims)
    slice isa Pair{Symbol, <:Integer} && first(slice) in (:x, :y, :z) || throw(
        ArgumentError("`slice` is an axis and a number, `:z => 32`; got $(repr(slice))")
    )
    length(dims) == 3 || throw(
        ArgumentError("`slice` cuts a 3D lattice; this one is $(length(dims))D")
    )
    axis, k = findfirst(==(first(slice)), (:x, :y, :z)), Int(last(slice))
    1 <= k <= dims[axis] || throw(
        ArgumentError("`slice = $(repr(slice))` is outside 1:$(dims[axis])")
    )
    return (axis, k)
end
# the dimension of the plot, 2 or 3
function _plot_ndims(source, slice)
    dims = _lattice_size(source)
    N = _slice_plane(slice, dims) === nothing ? length(dims) : 2
    N in (2, 3) || throw(ArgumentError("only 2D and 3D lattices are drawn; got $(N)D"))
    return N
end

# The sites to draw: the whole lattice, or a plane of a 3D one. `obstacle` marks the medium
# sites that are frozen or outside the domain.
struct Plane{N, L <: Lattice{N}}
    owner::Array{Int32, N}
    obstacle::Array{Bool, N}
    lattice::L
    spacing::NTuple{N, Float64}
    cut::Union{Nothing, Tuple{Int, Int}}
end
_hexagonal(plane::Plane) = plane.lattice.geometry isa Hexagonal

function _plane(shot::Shot, slice)
    cut = _slice_plane(slice, shot.lattice.dims)
    owner = Array{Int32}(ownership(shot.u))
    obstacle = _obstacles(shot, owner)
    cut === nothing && return Plane(owner, obstacle, shot.lattice, shot.spacing, cut)
    σ = _cut(owner, cut)
    h = Tuple(shot.spacing[d] for d in 1:3 if d != cut[1])
    return Plane(σ, _cut(obstacle, cut), Lattice(size(σ); boundary = Closed()), h, cut)
end
_cut(A, ::Nothing) = A
_cut(A, (axis, k)::Tuple) = Array(selectdim(A, axis, k))
# the lattice coordinates of a drawn site
_site(plane::Plane, I) = _site(plane.cut, Tuple(I))
_site(::Nothing, x) = x
_site((axis, k)::Tuple, x) = ntuple(d -> d == axis ? k : x[d > axis ? d - 1 : d], 3)

# (the mask follows the state, D-081)
function _obstacles(shot::Shot, owner)
    frozen = shot.prob === nothing ? nothing : frozen_sites(shot.prob, shot.u)
    frozen === nothing && return zeros(Bool, size(owner))
    return Array{Bool}(Array(frozen) .& (owner .== 0))
end

# the shape of a plot is fixed when it is made: Makie keeps the child plots' types
_shape(plane::Plane{N}) where {N} = (N, _hexagonal(plane))
function _same_shape(plane::Plane{N}, shape) where {N}
    _shape(plane) == shape || throw(
        ArgumentError(
            "the plot draws a $(shape[1])D lattice and cannot change to another " *
                "geometry or to $(N)D; make a new plot"
        )
    )
    return plane
end

# ---------------------------------------------------------------------------------------
# Coordinates: site `i` covers `[(i - 1) h, i h]`, then `embed`

_position(lattice, h, x) = embed(lattice, h .* (x .- 0.5))

_center(p, I) = Makie.Point2f(_position(p.lattice, p.spacing, Tuple(I)))

_edges(n, h) = range(0.0, n * h; length = n + 1)

_sites_centers(p::Plane{2}) = vec(
    [_center(p, I) for I in CartesianIndices(p.owner)]
)

# The corners of a hexagonal tile around its center, in thirds of a lattice step, and the
# neighbors across the three edges between corners (1, 2), (2, 3) and (3, 4)
const HEX_CORNERS = ((2, -1), (1, 1), (-1, 2), (-2, 1), (-1, -1), (1, -2))
const HEX_EDGES = (((1, 0), 1, 2), ((0, 1), 2, 3), ((-1, 1), 3, 4))
function _hex_corners(p::Plane{2})
    return map(c -> Makie.Point2f(embed(p.lattice, p.spacing .* c ./ 3)), HEX_CORNERS)
end
function _hexagon(p::Plane{2})
    first, others... = _hex_corners(p)
    path = [Makie.MoveTo(first), map(Makie.LineTo, others)..., Makie.ClosePath()]
    return Makie.BezierPath(path)
end

# The outlines: every edge between two sites of different owners. The edge of the lattice
# has none, on a periodic axis too.
function _outlines(p::Plane{2})
    points = Makie.Point2f[]
    σ, (nx, ny), (hx, hy) = p.owner, size(p.owner), p.spacing
    if _hexagonal(p)
        corners = _hex_corners(p)
        for I in CartesianIndices(σ), (step, a, b) in HEX_EDGES
            J = I + CartesianIndex(step)
            checkbounds(Bool, σ, J) && σ[J] != σ[I] || continue
            c = _center(p, I)
            push!(points, c + corners[a], c + corners[b])
        end
        return points
    end
    for j in 1:ny, i in 1:nx
        i < nx && σ[i, j] != σ[i + 1, j] &&
            push!(points, (i * hx, (j - 1) * hy), (i * hx, j * hy))
        j < ny && σ[i, j] != σ[i, j + 1] &&
            push!(points, ((i - 1) * hx, j * hy), (i * hx, j * hy))
    end
    return points
end
# (a 3D plot has no outlines)
_outlines(::Plane{3}) = Makie.Point3f[]

# ---------------------------------------------------------------------------------------
# Links

# the relationships of a state: their names with their adjacency columns. `links` is the
# column of the one unnamed relationship.
function _relationships(u)
    prefix = String(CorePotts.adjacency_name(Symbol("")))
    names = Pair{Symbol, Symbol}[]
    for column in keys(u.cell)
        s = String(column)
        column === :links && push!(names, :links => column)
        startswith(s, prefix) && push!(names, Symbol(chopprefix(s, prefix)) => column)
    end
    return names
end
function _link_columns(u, links)
    links === false && return Symbol[]
    declared = _relationships(u)
    links === true && return last.(declared)
    wanted = links isa Symbol ? (links,) : links
    wanted isa Union{Tuple, AbstractVector} && all(x -> x isa Symbol, wanted) || throw(
        ArgumentError(
            "`links` is `true`, `false` or the name of a relationship; got $(repr(links))"
        )
    )
    return map(collect(wanted)) do name
        k = findfirst(d -> first(d) === name, declared)
        k === nothing && throw(
            ArgumentError(
                "`links = $(repr(name))`: the state has no such relationship; " *
                    _listing("it has", first.(declared))
            )
        )
        return last(declared[k])
    end
end
_listing(what, names) = isempty(names) ? "$what none" : "$what $(join(repr.(names), ", "))"

# The link segments, between the cells' centroids along the shortest image. A link across a
# periodic seam is two half segments, one from each cell. In a plane of a 3D lattice: the
# links between two cells that the plane cuts, seen along the axis.
function _link_segments(shot::Shot{U, L, N}, plane::Plane{M}, links) where {U, L, N, M}
    points = Makie.Point{M, Float32}[]
    columns = _link_columns(shot.u, links)
    isempty(columns) && return points
    lattice, cell = shot.lattice, shot.u.cell
    if !(haskey(cell, :anchor) && haskey(cell, :m1))
        σ = Array(ownership(shot.u))
        cell = merge(cell, CorePotts.init_moments(σ, lattice, length(cell.volume)))
    end
    shown = plane.cut === nothing ? nothing : Set(plane.owner)
    place(x) = _flat(plane.cut, _position(lattice, shot.spacing, x))
    for column in columns
        table = getfield(cell, column)
        pairs = Set(
            minmax(Int(table[I]), I[2]) for I in CartesianIndices(table) if table[I] > 0
        )
        for (a, b) in sort!(collect(pairs))
            cell.volume[a] > 0 && cell.volume[b] > 0 || continue
            shown === nothing || (a in shown && b in shown) || continue
            xa, xb = _inside(lattice, centroid(cell, lattice, a)),
                _inside(lattice, centroid(cell, lattice, b))
            δ = _unembed(
                lattice, CorePotts.centroid_separation(Float64, cell, lattice, b, a)
            )
            if all(abs.(xb .- xa .- δ) .< 1.0e-6)
                push!(points, place(xa), place(xb))
            else
                push!(points, place(xa), place(xa .+ δ ./ 2))
                push!(points, place(xb), place(xb .- δ ./ 2))
            end
        end
    end
    return points
end
_flat(::Nothing, x) = x
_flat((axis, _)::Tuple, x) = Tuple(x[d] for d in 1:3 if d != axis)
# a centroid on a periodic axis, moved into the drawn lattice, `[1/2, n + 1/2)`
function _inside(lattice, x)
    return map(x, lattice.dims, lattice.periodic) do c, n, periodic
        return periodic ? mod(c - 0.5, n) + 0.5 : c
    end
end
# the inverse of `embed`
_unembed(lattice, e) = lattice.geometry isa Hexagonal ?
    (e[1] - e[2] / sqrt(3), 2 * e[2] / sqrt(3)) : e

# ---------------------------------------------------------------------------------------
# Colors of cells and kinds (D-172)

function _hsv_rgb(h::Float64, s::Float64 = 0.62, v::Float64 = 0.88)
    sector = 6h
    i = floor(Int, sector)
    f = sector - i
    p, q, t = v * (1 - s), v * (1 - s * f), v * (1 - s * (1 - f))
    sectors = ((v, t, p), (q, v, p), (p, v, t), (p, q, v), (t, p, v), (v, p, q))
    return RGBAf(sectors[mod(i, 6) + 1]..., 1)
end

# splitmix64 finalizer (Steele, Lea & Flood 2014): a fixed bijection of UInt64, so colors
# never depend on Julia's `hash`, the session or the state.
function _splitmix64(x::UInt64)
    x += 0x9e3779b97f4a7c15
    x = (x ⊻ (x >> 30)) * 0xbf58476d1ce4e5b9
    x = (x ⊻ (x >> 27)) * 0x94d049bb133111eb
    return x ⊻ (x >> 31)
end

# The hue of a cell, from its number and generation only: the top 53 bits of the scrambled
# identity. (A golden-ratio hue of the raw identity gives ids two apart the same color.)
function _cell_hue(id::Integer, generation::Integer)
    key = (UInt64(id) << 32) ⊻ UInt64(generation)
    return Float64(_splitmix64(key) >> 11) * 2.0^-53
end
# Golden-ratio hues, which stay well apart for the first few kinds
_kind_hue(k::Integer) = mod(k * 0.6180339887498949, 1.0)

"""
    _cell_color(id, generation) -> RGBAf

The color of cell `id` with `color = :cell` (D-172). It depends on nothing else, so a cell
keeps its color in every save, and a reused number gets a new one.
"""
_cell_color(id::Integer, generation::Integer) = _hsv_rgb(_cell_hue(id, generation))

# the colors of kinds 0:K, the medium first
function _kind_colors(shot::Shot, colormap, medium_color)
    K = _kind_count(shot)
    colors = RGBAf[Makie.to_color(medium_color)]
    append!(colors, (_hsv_rgb(_kind_hue(k)) for k in 1:K))
    colormap === Makie.automatic && return colors
    if colormap isa AbstractVector{<:Pair}
        names = _kind_names(shot)
        for (kind, color) in colormap
            k = names === nothing ? kind : findfirst(==(kind), names)
            names === nothing || k === nothing || (k -= 1)
            k isa Integer && 0 <= k <= K || throw(
                ArgumentError(
                    "`colormap`: $(repr(kind)) is not a kind; " *
                        _listing("the kinds are", names === nothing ? (0:K) : names)
                )
            )
            colors[k + 1] = Makie.to_color(color)
        end
        return colors
    end
    list = Makie.to_colormap(colormap)
    length(list) >= K || throw(
        ArgumentError("`colormap` has $(length(list)) colors for $K cell kinds")
    )
    # a list gives its first colors; a gradient is sampled over its whole length
    at = colormap isa AbstractVector || K < 2 || length(list) < 32 ? (1:K) :
        round.(Int, range(1, length(list); length = K))
    colors[2:end] .= RGBAf.(list[at])
    return colors
end

# ---------------------------------------------------------------------------------------
# What `color` shows

# `mode` is `:none`, `:constant`, `:kind`, `:cell`, `:cluster` or `:quantity`. `read(shot)`
# gives the values of a quantity.
struct Paint
    mode::Symbol
    name::String
    read::Any
end
_valued(paint::Paint) = paint.mode === :quantity

# The `read` of values that the user gives: the same array for every state
struct Given{A <: AbstractArray}
    values::A
end
(given::Given)(_) = given.values

function _paint(source, color)
    color === nothing && return Paint(:none, "", nothing)
    color isa Makie.Colorant && return Paint(:constant, "", RGBAf(color))
    color in (:kind, :cell, :cluster) && return Paint(color, "", nothing)
    color isa AbstractArray{<:Union{Missing, Real, Makie.Colorant}} &&
        return Paint(:quantity, "value", Given(color))
    named = color isa Symbol ||
        !(color isa AbstractArray) && symbolic_type(color) != NotSymbolic()
    named || throw(
        ArgumentError(
            "`color` is `:kind`, `:cell`, `:cluster`, a quantity of the model, values, a " *
                "color such as `RGBf(1, 0, 0)` or `nothing`; got $(repr(color))"
        )
    )
    return Paint(:quantity, string(color), _reader(source, color, "color"))
end

# Whether the problem has a model that names its quantities: one with a symbolic container,
# or with its own `is_variable` (the generic method asks the container). A hand-written
# problem can have a `sys` that only holds, say, its frozen kinds.
_has_names(::Nothing) = false
function _has_names(prob::PottsProblem)
    sys = prob.f.sys
    sys === nothing && return false
    applicable(symbolic_container, sys) && return true
    own = which(is_variable, Tuple{typeof(sys), Symbol})
    return own != which(is_variable, Tuple{Any, Any})
end

# A function `shot -> value` that reads the quantity `x`. A run of a hand-written model and
# a bare state have no names but those of the state's columns.
function _reader(source, x, what)
    prob = _problem(source)
    if !_has_names(prob)
        u = first(_state(source, nothing))
        for part in (:cell, :site)
            x isa Symbol && haskey(getfield(u, part), x) &&
                return shot -> getfield(getfield(shot.u, part), x)
        end
        throw(
            ArgumentError(
                "`$what`: the state has no quantity `$x`; " *
                    _listing("it has", (keys(u.cell)..., keys(u.site)...))
            )
        )
    end
    # (an unknown name throws an `ArgumentError` that lists the model's quantities)
    read = getsym(prob, x)
    if is_variable(prob, x)
        i = variable_index(prob, x)
        i isa CorePotts.StateIndex && i.scope === :model && throw(_not_drawable(what, x))
    end
    return shot -> read(ProblemState(; shot.u, shot.p, shot.t))
end
function _not_drawable(what, x)
    return ArgumentError(
        "`$what`: `$x` has no value per cell or per site; plot a quantity with one value " *
            "per save with `plot(sol; idxs = :name)`"
    )
end

# The values as (scope, array): `:cell`, one per cell number, or `:site`, one per site
function _scoped(raw, shot::Shot, name, what)
    dims = shot.lattice.dims
    if raw isa AbstractVector && length(raw) >= maximum(ownership(shot.u); init = 0)
        return (:cell, Array(raw))
    elseif raw isa AbstractArray && size(raw) == dims
        return (:site, Array(raw))
    elseif raw isa AbstractArray && ndims(raw) == length(dims) > 1 &&
            all(size(raw) .> 0) && all(dims .% size(raw) .== 0)
        # a coarse field: a node covers a block of sites
        k = dims .÷ size(raw)
        A = Array(raw)
        node(I) = CartesianIndex(cld.(Tuple(I), k))
        return (:site, [A[node(I)] for I in CartesianIndices(dims)])
    elseif raw isa AbstractArray
        throw(
            ArgumentError(
                "`$what`: `$name` has size $(size(raw)); the lattice has size $dims and " *
                    "the state has $(length(cell_kinds(shot.u))) cells"
            )
        )
    end
    throw(_not_drawable(what, name))
end

_number(x::Real) = Float64(x)
_number(::Missing) = NaN

# One value and one color per drawn site. A site shows its color, or its value where the
# color is clear and the value is a number. (`missing_color`: a site without a value)
function _site_paint(shot, plane::Plane{N}, paint, kinds, constants) where {N}
    medium, obstacle, missing_color = constants
    values = fill(NaN, size(plane.owner))
    colors = fill(CLEAR, size(plane.owner))
    paint.mode === :none && return (values, colors)
    scope, data = if _valued(paint)
        _scoped(paint.read(shot), shot, paint.name, "color")
    else
        (:cell, _cell_colors(shot, paint, kinds))
    end
    scope === :site && (data = _cut(data, plane.cut))
    # the medium and the sites outside the domain do not hide the cells of a 3D plot
    N == 3 && (medium = CLEAR)
    outside(I) = N == 3 && plane.lattice.mask !== nothing && !plane.lattice.mask[I]
    for I in CartesianIndices(plane.owner)
        c = plane.owner[I]
        if plane.obstacle[I]
            colors[I] = outside(I) ? CLEAR : obstacle
        elseif c == 0 && (scope === :cell || N == 3)
            colors[I] = medium
        else
            x = scope === :cell ? data[c] : data[I]
            if x isa Makie.Colorant
                colors[I] = RGBAf(x)
            else
                values[I] = _number(x)
                isnan(values[I]) && (colors[I] = missing_color)
            end
        end
    end
    return (values, colors)
end

function _cell_colors(shot::Shot, paint, kinds)
    n = length(volumes(shot.u))
    paint.mode === :constant && return fill(paint.read, n)
    if paint.mode === :kind
        k = cell_kinds(shot.u)
        # (a free slot can hold any number)
        return [checkbounds(Bool, kinds, k[c] + 1) ? kinds[k[c] + 1] : CLEAR for c in 1:n]
    elseif paint.mode === :cell
        return [_cell_color(c, cell_generations(shot.u)[c]) for c in 1:n]
    end
    haskey(shot.u.cell, :cluster) || throw(
        ArgumentError("`color = :cluster`: the state has no clusters")
    )
    return [_cell_color(shot.u.cell.cluster[c], 0) for c in 1:n]
end

# ---------------------------------------------------------------------------------------
# The color limits of a quantity

# The range over every save of a solution in memory, so that the colors of a video keep
# their meaning; `nothing` for another source, or for limits given by the user
function _run_range(source, paint, colorrange, scale)
    _valued(paint) && colorrange === Makie.automatic && source isa PottsSolution ||
        return nothing
    # given values are the same at every save. They must fit the drawn save only: another
    # one can have more cells.
    paint.read isa Given && return _given_range(paint.read.values, scale)
    return foldl(eachindex(source.t); init = (Inf, -Inf)) do r, i
        shot = _shot(source, i)
        scope, data = _scoped(paint.read(shot), shot, paint.name, "color")
        eltype(data) <: Makie.Colorant && return r
        v = volumes(shot.u)
        return _extrema(
            r, scope === :site ? data : (data[c] for c in eachindex(v) if v[c] > 0), scale
        )
    end
end
_given_range(::AbstractArray{<:Makie.Colorant}, scale) = nothing
_given_range(values, scale) = _extrema((Inf, -Inf), Array(values), scale)
function _limits(run_range, values, colorrange, scale)
    colorrange === Makie.automatic || return Makie.Vec2d(colorrange)
    lo, hi = run_range === nothing ? _extrema((Inf, -Inf), values, scale) : run_range
    lo > hi && return Makie.Vec2d(0.1, 1)
    lo < hi && return Makie.Vec2d(lo, hi)
    pad = scale === identity ? 0.5 : abs(lo) / 10
    return Makie.Vec2d(lo - pad, hi + pad)
end
# (values outside the color scale's domain, zeros of a log scale, do not count)
function _extrema((lo, hi), values, scale)
    domain = Makie.defined_interval(scale)
    for x in values
        v = _number(x)
        isfinite(v) && v in domain || continue
        lo, hi = min(lo, v), max(hi, v)
    end
    return lo, hi
end

# ---------------------------------------------------------------------------------------
# Voxels

# The colors of the values, as Makie's heatmap maps them. (fewer colors than the 255 a voxel
# plot holds, so that the obstacles and clipped values keep theirs)
function _mapped(values, colors, colormap, limits, scale, lowclip, highclip)
    map = Makie.resample_cmap(colormap, 240)
    lo, hi = scale(limits[1]), scale(limits[2])
    under = lowclip in (nothing, Makie.automatic) ? first(map) : Makie.to_color(lowclip)
    over = highclip in (nothing, Makie.automatic) ? last(map) : Makie.to_color(highclip)
    return broadcast(values, colors) do v, c
        isnan(v) && return c
        v < limits[1] && return RGBAf(under)
        v > limits[2] && return RGBAf(over)
        f = (scale(v) - lo) / (hi - lo)
        return RGBAf(map[clamp(floor(Int, f * 240) + 1, 1, 240)])
    end
end

# The voxel ids and their colors. Id 0 is not drawn: a clear site, and with `cull` a site
# whose six neighbors are opaque. Makie draws every other voxel, and CairoMakie sorts them.
function _voxels(colors::Array{RGBAf, 3}, cull::Bool)
    ids, palette = _palette(colors)
    opaque(I) = colors[I].alpha >= 1
    faces = map(CartesianIndex, ((1, 0, 0), (0, 1, 0), (0, 0, 1)))
    inner = CartesianIndices(map(n -> 2:(n - 1), size(colors)))
    chunk = zeros(UInt8, size(colors))
    for I in CartesianIndices(colors)
        c = colors[I]
        c.alpha > 0 || continue
        cull && I in inner && all(f -> opaque(I + f) && opaque(I - f), faces) && continue
        chunk[I] = ids[c]
    end
    return (chunk, palette)
end
# The colors that show, as `color => id`, and the color of each id. A voxel plot holds 255
# ids. With more colors, each one is rounded to the finest grid that leaves at most 255: the
# last grid has 4 levels per color channel and 3 of alpha, so 192 colors.
function _palette(colors)
    shown = unique!(filter!(c -> c.alpha > 0, vec(copy(colors))))
    drawn, palette = shown, copy(shown)
    for n in (64, 32, 16, 8, 4, 3)
        length(palette) <= 255 && break
        drawn = _rounded.(shown, n)
        palette = unique(drawn)
    end
    id = Dict(c => UInt8(i) for (i, c) in enumerate(palette))
    ids = Dict(c => id[d] for (c, d) in zip(shown, drawn))
    isempty(palette) && push!(palette, CLEAR)
    return ids, palette
end
# (a color that shows keeps an alpha above 0)
function _rounded(c, n)
    level(x, least = 0) = clamp(round(x * n), least, n) / n
    return RGBAf(level(c.r), level(c.g), level(c.b), level(c.alpha, 1))
end

# ---------------------------------------------------------------------------------------
# `pottsplot`

# (full docstrings: the stubs')
"The recipe of `pottsplot`: the cells of a state, as sites in 2D and as voxels in 3D."
Makie.@recipe PottsPlot (source::Union{Source, StateOf},) begin
    "The number of the save to draw. The default is the last save."
    index = Makie.automatic
    "A plane of a 3D lattice, `:z => k`."
    slice = nothing
    "`:kind`, `:cell`, `:cluster`, a quantity, values, a color, or `nothing`."
    color = :kind
    "The colormap of values, or the colors of the kinds."
    colormap = Makie.automatic
    "The color limits of values. The default is the range over the saves of a solution."
    colorrange = Makie.automatic
    "Draw the cell outlines."
    boundaries = true
    "The color of the outlines."
    strokecolor = @inherit linecolor :black
    "The width of the outlines."
    strokewidth = @inherit linewidth 1.0
    "Draw the links of every relationship (`true`), or of one (its name)."
    links = false
    "The color of the links."
    linkcolor = :white
    "The width of the links."
    linkwidth = 1.5
    "The color of the medium."
    medium_color = :gray18
    "The color of frozen medium sites and of sites outside the domain."
    obstacle_color = :gray45
    "The quantities that `DataInspector` shows for a cell."
    inspect = (:volume,)
    Makie.mixin_colormap_attributes(; exclude = (:colormap, :colorrange))...
    Makie.mixin_generic_plot_attributes()...
end

# A node whose value can change its type: Makie types a node by its first value
_any(f::F) where {F} = (args...) -> Ref{Any}(f(args...))

# Makie's graph is lazy: read the nodes when the plot is made, so that a bad source or
# attribute throws its own error there, and not a wrapped one at the first draw
function _check(plot, nodes...)
    try
        foreach(node -> getproperty(plot, node)[], nodes)
    catch err
        # (`ComputePipeline.ResolveException` holds the error of the node in `error`)
        while hasproperty(err, :error) && err.error isa Exception
            err = err.error
        end
        throw(err)
    end
    return nothing
end

# the attributes of `plot` that its child of type `T` has too, but for the colors
function _shared(plot, ::Type{T}) where {T}
    return Makie.shared_attributes(plot, T; drop = [:color, :colormap, :colorrange])
end

function _state_nodes!(plot, shape)
    map!(_any(_shot), plot, [:source, :index], :shot)
    map!(plot, [:shot, :slice], :plane) do shot, slice
        return Ref{Any}(_same_shape(_plane(shot, slice), shape))
    end
    return nothing
end

function _plot_shape(plot)
    N = _plot_ndims(plot.source[], plot.slice[])
    prob = _problem(plot.source[])
    return (N, prob !== nothing && prob.lattice.geometry isa Hexagonal)
end

function Makie.plot!(plot::PottsPlot)
    N, hexagonal = shape = _plot_shape(plot)
    _state_nodes!(plot, shape)
    map!(_any(_paint), plot, [:source, :color], :paint)
    map!(
        plot, [:shot, :paint, :colormap, :medium_color], :kind_colors
    ) do shot, paint, colormap, medium
        paint.mode === :kind || return RGBAf[]
        return _kind_colors(shot, colormap, medium)
    end
    map!(
        plot,
        [
            :shot, :plane, :paint, :kind_colors, :medium_color, :obstacle_color, :nan_color,
        ],
        [:site_values, :site_colors]
    ) do shot, plane, paint, kinds, constants...
        medium, others... = map(c -> RGBAf(Makie.to_color(c)), constants)
        # (the medium is a kind: `colormap = [:medium => :white]`)
        isempty(kinds) || (medium = kinds[1])
        return _site_paint(shot, plane, paint, kinds, (medium, others...))
    end
    map!(
        _any(_run_range), plot, [:source, :paint, :colorrange, :colorscale], :run_range
    )
    map!(
        _limits, plot, [:run_range, :site_values, :colorrange, :colorscale], :value_limits
    )
    themed = Makie.theme(Makie.parent_scene(plot), :colormap; default = :viridis)
    map!(plot, [:paint, :colormap], :value_colormap) do paint, colormap
        chosen = !_valued(paint) || colormap === Makie.automatic ? themed : colormap
        return Ref{Any}(Makie.to_value(chosen))
    end
    _check(plot, :site_colors, :value_limits, :value_colormap)
    _inspector_node!(plot)
    _legend_node!(plot)
    if N == 3
        _draw_voxels!(plot)
    elseif hexagonal
        _draw_hexagons!(plot)
    else
        _draw_squares!(plot)
    end
    _draw_outlines!(plot, plot.strokecolor, plot.strokewidth)
    map!(_link_segments, plot, [:shot, :plane, :links], :link_points)
    _check(plot, :link_points)
    Makie.linesegments!(
        plot, _shared(plot, Makie.LineSegments), plot.link_points;
        color = plot.linkcolor, linewidth = plot.linkwidth, inspectable = false
    )
    return plot
end

# In 2D, two plots of the sites: the values, through Makie's own color mapping, and over
# them the colors, clear where a value shows. (Both are always there, so `color` can change
# after the plot is made.)
function _value_attributes(plot)
    return (;
        colormap = plot.value_colormap, colorrange = plot.value_limits,
        nan_color = :transparent, inspector_label = plot.labeler,
    )
end
function _draw_squares!(plot)
    map!(plot, :plane, [:xs, :ys]) do plane
        return _edges.(size(plane.owner), plane.spacing)
    end
    map!((xs, ys) -> (extrema(xs), extrema(ys)), plot, [:xs, :ys], [:xspan, :yspan])
    Makie.heatmap!(
        plot, _shared(plot, Makie.Heatmap), plot.xs, plot.ys, plot.site_values;
        _value_attributes(plot)...
    )
    Makie.image!(
        plot, _shared(plot, Makie.Image), plot.xspan, plot.yspan, plot.site_colors;
        interpolate = false, inspector_label = plot.labeler
    )
    return nothing
end
function _draw_hexagons!(plot)
    map!(_sites_centers, plot, :plane, :centers)
    map!(_hexagon, plot, :plane, :tile)
    map!(vec, plot, :site_values, :point_values)
    map!(vec, plot, :site_colors, :point_colors)
    # (the tiles overlap a little: CairoMakie leaves hairlines between exact ones)
    tile = (; marker = plot.tile, markersize = 1.02, markerspace = :data, strokewidth = 0)
    Makie.scatter!(
        plot, _shared(plot, Makie.Scatter), plot.centers;
        color = plot.point_values, tile..., _value_attributes(plot)...
    )
    Makie.scatter!(
        plot, _shared(plot, Makie.Scatter), plot.centers;
        color = plot.point_colors, tile..., inspector_label = plot.labeler
    )
    return nothing
end
function _draw_voxels!(plot)
    map!(plot, :plane, [:xspan, :yspan, :zspan]) do plane
        return map((n, h) -> (0.0, n * h), size(plane.owner), plane.spacing)
    end
    map!(
        _mapped, plot,
        [
            :site_values, :site_colors, :value_colormap, :value_limits, :colorscale,
            :lowclip, :highclip,
        ],
        :voxel_site_colors
    )
    # The inside shows through transparent voxels and through a clip plane: one that the
    # user gives, or one of the box that an `Axis3` clips its plots to. Before an `Axis3`
    # displays, its theme clip planes still hold the placeholder `[0, 1]^3` box; ignore that
    # placeholder until the axis updates limits.
    given = !isempty(Makie.to_value(get(plot.kw, :clip_planes, ())))
    scene = Makie.parent_scene(plot)
    map!(
        plot, [:alpha, :clip_planes, :model, :xspan, :yspan, :zspan], :solid
    ) do alpha, clip, model, spans...
        alpha >= 1 && !given || return false
        if scene !== nothing && clip == scene.theme.clip_planes[] &&
                spans != ((0.0, 1.0), (0.0, 1.0), (0.0, 1.0)) &&
                Tuple(model) == (2, 0, 0, 0, 0, 2, 0, 0, 0, 0, 2, 0, -1, -1, -1, 1)
            return true
        end
        return all(x -> _visible(clip, model, x), Iterators.product(spans...))
    end
    map!(_voxels, plot, [:voxel_site_colors, :solid], [:voxel_ids, :voxel_palette])
    Makie.voxels!(
        plot, _shared(plot, Makie.Voxels), plot.xspan, plot.yspan, plot.zspan,
        plot.voxel_ids; color = plot.voxel_palette, inspector_label = plot.labeler
    )
    return nothing
end
# whether a corner of the lattice is on the visible side of every clip plane
function _visible(clip, model, (x, y, z))
    X = model * Makie.Vec4d(x, y, z, 1)
    return all(clip) do plane
        n = plane.normal
        return n[1] * X[1] + n[2] * X[2] + n[3] * X[3] >= plane.distance - 1.0e-4
    end
end
function _draw_outlines!(plot, color, linewidth; kwargs...)
    map!(_outlines, plot, :plane, :outline_points)
    shown = if haskey(plot, :boundaries)
        map!(&, plot, [:visible, :boundaries], :outlines_visible)
        plot.outlines_visible
    else
        plot.visible
    end
    Makie.linesegments!(
        plot, _shared(plot, Makie.LineSegments), plot.outline_points;
        color, linewidth, visible = shown, inspectable = false, kwargs...
    )
    return nothing
end

# The plot covers the lattice. (The half of a link across a seam ends outside it.)
Makie.data_limits(plot::PottsPlot) = Makie.data_limits(plot.plots[1])
function Makie.boundingbox(plot::PottsPlot, space::Symbol = :data)
    return Makie.boundingbox(plot.plots[1], space)
end

# ---------------------------------------------------------------------------------------
# The color bar and the legend

function Makie.extract_colormap(plot::PottsPlot)
    _valued(plot.paint[]) || throw(
        ArgumentError(
            "this plot shows no values, so it has no color bar; `axislegend(ax)` shows " *
                "the kinds, and `color = :volume` colors the cells by a value"
        )
    )
    child = plot.plots[1]
    child isa Makie.Voxels || return Makie.extract_colormap(child)
    return Makie.ColorMapping(
        plot.site_values[], plot.site_values, plot.value_colormap, plot.value_limits,
        plot.colorscale, plot.alpha, plot.lowclip, plot.highclip, plot.nan_color
    )
end

# `label` is one entry per kind, with its color, unless the user gives one: `axislegend`
# reads it. (Makie knows `label` for every plot, so the recipe does not declare it. It is a
# node of the graph, so it follows the colors.)
function _legend_node!(plot)
    Makie.to_value(get(plot.kw, :label, Makie.automatic)) === Makie.automatic ||
        return nothing
    map!(
        _any(_legend_entries), plot,
        [:shot, :plane, :paint, :kind_colors, :obstacle_color], :label
    )
    return nothing
end
function _legend_entries(shot, plane::Plane{N}, paint, kinds, obstacle_color) where {N}
    entries = Pair{String, @NamedTuple{color::RGBAf}}[]
    paint.mode === :kind || return entries
    names = _kind_names(shot)
    # (a 3D plot does not draw the medium)
    for k in (N == 3 ? 1 : 0):(length(kinds) - 1)
        color = kinds[k + 1]
        color.alpha > 0 && push!(entries, _kind_label(names, k) => (; color))
    end
    drawn = N == 3 && plane.lattice.mask !== nothing ?
        plane.obstacle .& plane.lattice.mask : plane.obstacle
    color = RGBAf(Makie.to_color(obstacle_color))
    any(drawn) && push!(entries, "obstacle" => (; color))
    return entries
end
function Makie.get_plots(plot::PottsPlot)
    label = plot.label[]
    return label isa AbstractVector && isempty(label) ? Makie.AbstractPlot[] :
        Makie.AbstractPlot[plot]
end
function Makie.legendelements(plot::PottsPlot, legend)
    color = legend[:polycolor]
    return Makie.LegendElement[Makie.PolyElement(; plots = plot, color)]
end

# ---------------------------------------------------------------------------------------
# The text of `DataInspector`

function _inspector_node!(plot)
    map!(plot, [:source, :inspect], :inspected) do source, inspect
        names = inspect isa Union{Tuple, AbstractVector} ? inspect : (inspect,)
        return Ref{Any}([string(x) => _reader(source, x, "inspect") for x in names])
    end
    map!(
        plot, [:shot, :plane, :paint, :inspected, :inspector_label], :labeler
    ) do shot, plane, paint, inspected, custom
        custom === Makie.automatic || return Ref{Any}(custom)
        text(_, index, _) = _site_text(shot, plane, paint, inspected, _picked(plane, index))
        return Ref{Any}(text)
    end
    # the values are read once for a state, not at every move of the mouse
    _check(plot, :labeler)
    shot = plot.shot[]
    for (name, read) in plot.inspected[]
        _scoped(read(shot), shot, name, "inspect")
    end
    return nothing
end
# the drawn site of a child plot's index: a linear one, or a pair
_picked(plane, index::Integer) = CartesianIndices(plane.owner)[index]
_picked(plane, index) = CartesianIndex(Int.(Tuple(index)))

function _site_text(shot, plane, paint, inspected, I)
    site, c = _site(plane, I), Int(plane.owner[I])
    names = _kind_names(shot)
    lines = String[]
    if c == 0
        push!(lines, plane.obstacle[I] ? "obstacle" : _kind_label(names, 0))
    else
        push!(lines, "cell $c ($(_kind_label(names, cell_kinds(shot.u)[c])))")
        haskey(shot.u.cell, :cluster) && push!(lines, "cluster $(shot.u.cell.cluster[c])")
    end
    shown = _valued(paint) && !any(q -> first(q) == paint.name, inspected) ?
        [inspected; paint.name => paint.read] : inspected
    for (name, read) in shown
        scope, data = _scoped(read(shot), shot, name, "inspect")
        scope === :cell && c == 0 && continue
        x = scope === :cell ? data[c] : data[CartesianIndex(site)]
        push!(lines, "$name $(_number_text(x))")
    end
    push!(lines, "site ($(join(site, ", ")))")
    return join(lines, "\n")
end
_number_text(x::AbstractFloat) = string(round(x; sigdigits = 4))
_number_text(x) = string(x)

# Makie asks a recipe before its children: one method for the sites of every lattice.
# (Makie has none for voxels, and hides the text of a heatmap's `NaN`.)
function Makie.show_data(
        inspector::Makie.DataInspector, plot::PottsPlot, idx,
        child::Union{Makie.Heatmap, Makie.Image, Makie.Scatter, Makie.Voxels}
    )
    I = _picked_site(plot.plane[], child, idx)
    attributes = inspector.attributes
    attributes.indicator_visible[] && (attributes.indicator_visible[] = false)
    if I === nothing
        Makie.update!(inspector.plot; visible = false)
        return true
    end
    position = Makie.Point(_position(plot.plane[].lattice, plot.plane[].spacing, Tuple(I)))
    text = plot.labeler[](child, child isa Makie.Scatter ? idx : Tuple(I), position)
    pixel = Makie.Point2f(Makie.mouseposition_px(inspector.root))
    Makie.update_tooltip_alignment!(inspector, pixel; text)
    return true
end
function _picked_site(plane, child::Union{Makie.Scatter, Makie.Voxels}, idx)
    return checkbounds(Bool, plane.owner, idx) ? _picked(plane, idx) : nothing
end
function _picked_site(plane, child::Union{Makie.Heatmap, Makie.Image}, _)
    x = Makie.position_on_plot(child, -1; apply_transform = false)
    any(isnan, x) && return nothing
    I = CartesianIndex(ntuple(d -> floor(Int, x[d] / plane.spacing[d]) + 1, 2))
    return checkbounds(Bool, plane.owner, I) ? I : nothing
end

# ---------------------------------------------------------------------------------------
# `pottsboundaries`

"The recipe of `pottsboundaries`: the cell outlines of a 2D state, or of a plane."
Makie.@recipe PottsBoundaries (source::Union{Source, StateOf},) begin
    "The number of the save to draw. The default is the last save."
    index = Makie.automatic
    "A plane of a 3D lattice, `:z => k`."
    slice = nothing
    "The color of the outlines."
    color = @inherit linecolor :black
    "The width of the outlines."
    linewidth = @inherit linewidth 1.0
    "The line style, as in Makie's `linesegments`."
    linestyle = nothing
    Makie.mixin_generic_plot_attributes()...
    "The alpha value of the outlines."
    alpha = 1.0
end

function Makie.plot!(plot::PottsBoundaries)
    N, hexagonal = shape = _plot_shape(plot)
    N == 2 || throw(
        ArgumentError("the outlines of a 3D lattice need a plane: `slice = :z => k`")
    )
    _state_nodes!(plot, shape)
    _check(plot, :plane)
    _draw_outlines!(plot, plot.color, plot.linewidth)
    return plot
end

# ---------------------------------------------------------------------------------------
# `contactmap`

"The recipe of `contactmap`: the boundary length between every two kinds."
Makie.@recipe ContactMap (source::Union{Source, StateOf},) begin
    "The number of the save to draw. The default is the last save."
    index = Makie.automatic
    "Divide by the total boundary length of the state."
    normalize = false
    Makie.mixin_colormap_attributes()...
    Makie.mixin_generic_plot_attributes()...
end

# The boundary length between kinds `a - 1` and `b - 1`, a symmetric matrix. A bond is an
# unordered pair of neighbor sites with different owners, as in
# `PottsDynamics.boundary_lengths`.
function _contact_lengths(shot::Shot, normalize::Bool)
    prob = shot.prob
    prob === nothing && throw(
        ArgumentError(
            "a state alone holds no lattice or neighborhood; use `contactmap(prob, u)`"
        )
    )
    relation, lattice = prob.contact, shot.lattice
    CorePotts.is_symmetric(relation) || throw(
        ArgumentError(
            "the contact neighborhood is not symmetric, so its bonds are not pairs of sites"
        )
    )
    # each pair once: the offsets whose first nonzero component is positive
    forward = filter(1:length(relation)) do k
        o = relation.offsets[k]
        j = findfirst(!iszero, o)
        return j !== nothing && o[j] > 0
    end
    σ, kinds = Array(ownership(shot.u)), cell_kinds(shot.u)
    slot(c) = c == 0 ? 1 : Int(kinds[c]) + 1
    n = _kind_count(shot) + 1
    L = zeros(n, n)
    total = 0.0
    for i in eachindex(σ), k in forward
        inside, y = CorePotts.shift(
            lattice, CorePotts.coordinates(lattice, i), relation.offsets[k]
        )
        inside || continue
        c, d = σ[i], σ[CorePotts.linear_index(lattice, y)]
        c == d && continue
        a, b = slot(c), slot(d)
        w = Float64(CorePotts.weight(relation, k))
        L[a, b] += w
        a == b || (L[b, a] += w)
        total += w
    end
    return normalize && total > 0 ? L ./ total : L
end

function Makie.plot!(plot::ContactMap)
    map!(_any(_shot), plot, [:source, :index], :shot)
    map!(_contact_lengths, plot, [:shot, :normalize], :lengths)
    _check(plot, :lengths)
    map!(L -> (1:size(L, 1), 1:size(L, 2)), plot, :lengths, [:xs, :ys])
    map!(plot, [:shot, :lengths, :inspector_label], :labeler) do shot, L, custom
        custom === Makie.automatic || return Ref{Any}(custom)
        names = _kind_names(shot)
        function text(_, (a, b), _)
            kinds = sort!([_kind_label(names, k - 1) for k in (a, b)])
            return "$(join(kinds, ", "))\n$(_number_text(L[a, b]))"
        end
        return Ref{Any}(text)
    end
    Makie.heatmap!(
        plot, plot.attributes, plot.xs, plot.ys, plot.lengths;
        inspector_label = plot.labeler
    )
    return plot
end
Makie.extract_colormap(plot::ContactMap) = Makie.extract_colormap(plot.plots[1])

# ---------------------------------------------------------------------------------------
# Arguments and axes

const LatticePlot = Union{PottsPlot, PottsBoundaries, ContactMap}

Makie.convert_arguments(::Type{<:LatticePlot}, source::Source) = (source,)
# (a solution, whose arguments SciMLBase's time-series recipe takes otherwise)
Makie.convert_arguments(::Type{<:LatticePlot}, source::PottsSolution) = (source,)
Makie.convert_arguments(::Type{<:LatticePlot}, source::PottsIntegrator) = (source,)
function Makie.convert_arguments(::Type{<:LatticePlot}, prob::PottsProblem, u::CPMState)
    size(ownership(u)) == prob.lattice.dims || throw(
        ArgumentError(
            "the state has size $(size(ownership(u))) and the problem's lattice " *
                "$(prob.lattice.dims)"
        )
    )
    return (StateOf(prob, u),)
end
Makie.used_attributes(::Type{<:LatticePlot}, ::PottsSolution) = ()
Makie.used_attributes(::Type{<:LatticePlot}, ::PottsIntegrator) = ()

function Makie.preferred_axis_type(plot::Union{PottsPlot, PottsBoundaries})
    return _plot_ndims(plot.source[], plot.slice[]) == 2 ? Makie.Axis : Makie.Axis3
end
Makie.preferred_axis_type(::ContactMap) = Makie.Axis
function Makie.preferred_axis_attributes(
        ::Type{Makie.Axis}, ::Union{PottsPlot, PottsBoundaries}
    )
    return (; aspect = Makie.DataAspect())
end
Makie.preferred_axis_attributes(::Type{Makie.Axis3}, ::PottsPlot) = (; aspect = :data)
function Makie.preferred_axis_attributes(::Type{Makie.Axis}, plot::ContactMap)
    shot = _shot(plot.source[], plot.index[])
    names = _kind_names(shot)
    ticks = [_kind_label(names, k) for k in 0:_kind_count(shot)]
    at = (eachindex(ticks), ticks)
    return (; aspect = Makie.DataAspect(), xticks = at, yticks = at)
end

# ---------------------------------------------------------------------------------------
# `plot(sol; idxs)`: SciMLBase's time-series recipe, for quantities with one value per save.
# It would draw one curve of a quantity with a value per cell or per site, with no error.

# the plots that draw a curve or its points (`plot(sol)` is `lines`)
const SeriesPlot = Union{
    Makie.Plot{Makie.plot}, Makie.Lines, Makie.Scatter, Makie.ScatterLines, Makie.Stairs,
    Makie.Stem, Makie.BarPlot,
}

function Makie.convert_arguments(
        P::Type{<:SeriesPlot}, sol::PottsSolution; idxs = nothing, vars = nothing, kwargs...
    )
    x = something(idxs, vars, Some(nothing))
    # (throws the hint that names `idxs` and `pottsplot`)
    x === nothing && SciMLBase.plottable_indices(sol.prob.u0)
    isempty(sol.t) && throw(ArgumentError("the solution has no saves to plot"))
    foreach(y -> _check_series(sol, y), x isa Union{Tuple, AbstractArray} ? x : (x,))
    return invoke(
        Makie.convert_arguments,
        Tuple{Type{<:Makie.Plot}, SciMLBase.AbstractTimeseriesSolution},
        P, sol; idxs = x, kwargs...
    )
end

_check_series(sol, x::Union{Tuple, AbstractArray}) = foreach(y -> _check_series(sol, y), x)
_check_series(sol, ::Function) = nothing      # `(f, :a, :b)`
function _check_series(sol, x)
    x isa Integer && (
        x == 0 ? (return nothing) : throw(     # 0 is the time
                ArgumentError(
                    "`idxs = $x`: a Potts state has no numbered components; give a name, " *
                    "`plot(sol; idxs = :name)`"
                )
            )
    )
    is_independent_variable(sol, x) && return nothing
    value = sol[x, 1]
    value isa Number && return nothing
    per_site = value isa AbstractArray && size(value) == sol.prob.lattice.dims ||
        value isa AbstractArray && ndims(value) > 1
    throw(
        ArgumentError(
            per_site ?
                "`idxs = $x` has one value per site, not one per save; draw it with " *
                "`fieldplot(sol, $(repr(x)))` or `pottsplot(sol; color = $(repr(x)))`" :
                "`idxs = $x` has one value per cell, not one per save; plot a mean, " *
                "`@observed mv ~ mean($x for c in cells)`, or draw the cells with " *
                "`pottsplot(sol; color = $(repr(x)))`"
        )
    )
end

function Makie.convert_arguments(::Type{<:SeriesPlot}, ::PottsIntegrator; kwargs...)
    throw(
        ArgumentError(
            "an integrator holds one state, not a time series; use " *
                "`plot(integ.sol; idxs = :name)`, or draw the state with `pottsplot(integ)`"
        )
    )
end
# Only the plain `plot`: a user's own recipe can take a state
function Makie.convert_arguments(
        ::Type{<:Makie.Plot{Makie.plot}}, ::Union{CPMState, PottsFrames, PottsProblem};
        kwargs...
    )
    throw(
        ArgumentError(
            "`plot` draws time series, `plot(sol; idxs = :name)`; draw the lattice of a " *
                "state with `pottsplot`"
        )
    )
end

# ---------------------------------------------------------------------------------------
# Makie's own plots of a field of a run: `heatmap(sol, c; index, slice)`, as
# `LatticeFieldsMakieExt` has them for the solutions of a field problem

const FieldSource = Union{PottsSolution, PottsFrames, PottsIntegrator}
const GridPlot = Union{Makie.Heatmap, Makie.Contour, Makie.Contourf, Makie.Surface}

Makie.used_attributes(::Type{<:GridPlot}, ::FieldSource, ::Any) = (:index, :slice)
function Makie.convert_arguments(
        P::Type{<:GridPlot}, source::FieldSource, field; index = nothing, slice = nothing
    )
    frame = field_frame(source, field, _save_number(index))
    frame.hexagonal && throw(
        ArgumentError("this plot needs a square grid; use `fieldplot` for a hexagonal one")
    )
    cut = _slice_plane(slice, size(frame.values))
    values = _cut(frame.values, cut)
    ndims(values) == 2 || throw(
        ArgumentError(
            "this plot needs a 2D field; got a $(ndims(values))D one. Plot a plane of a " *
                "3D field with `slice = :z => k`"
        )
    )
    centers = cut === nothing ? frame.centers : _flat(cut, frame.centers)
    return Makie.convert_arguments(P, centers..., Float64.(values))
end

# A run is a vector, and Makie plots a vector with one of these: never a field's name
for T in (Function, Makie.Distributions.Distribution, Makie.StatsBase.ECDF)
    @eval function Makie.convert_arguments(
            ::Type{<:GridPlot}, ::PottsSolution, f::$T; kwargs...
        )
        throw(ArgumentError("a field is given by its name or variable; got $(repr(f))"))
    end
end

# ---------------------------------------------------------------------------------------
# The precompile workload: a small state in 2D, on a plane and in 3D, with a legend, a color
# bar and a change of save. It needs no backend, and nothing is rendered.

@setup_workload begin
    function workload_run(dims)
        σ = zeros(Int32, dims)
        selectdim(σ, 1, 2) .= 1
        selectdim(σ, 1, 3) .= 2
        zero_energy(st, p, prop, ctx) = 0.0
        f = CorePotts.CPMFunction(zero_energy; temperature = zero_energy)
        return PottsProblem(f, initial_state(σ, [1, 2]), Lattice(dims), (0, 1), (;))
    end
    flat, cube = workload_run((4, 4)), workload_run((4, 4, 4))
    @compile_workload begin
        fig, ax, plt = pottsplot(flat)
        Makie.axislegend(ax)
        plt.color = :cell
        Makie.update_state_before_display!(fig)
        fig, _, plt = pottsplot(flat; color = :volume)
        Makie.Colorbar(fig[1, 2], plt)
        contactmap(flat)
        pottsplot(cube)
        pottsplot(cube; slice = :z => 1)
        Makie.CURRENT_FIGURE[] = nothing
    end
end

end
