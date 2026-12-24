# The runs and the readers of the Makie tests (D-410). The items check what a user sees:
# the pixels of a figure against an oracle built from `ownership`, `cell_kinds` and
# `sol[x, i]`, or the data of the Makie plots that a recipe draws. No item calls a private
# function of the extensions, except the color function of the D-172 test
# (cell_colors_tests.jl).
#
# Every item that uses this setup is tagged `:makie`, and not `:potts`: loading CairoMakie
# is slow, and it adds methods to the plot functions of the process.

@testsetup module MakieSetup
using Test, PottsDynamics, CairoMakie
using PottsDynamics: CorePotts, LatticeFields, LatticePDE
using PottsDynamics.CorePotts: Closed, Hexagonal, Lattice, Periodic, initial_state
using CairoMakie: Makie

CairoMakie.activate!(type = "png")

isdefined(@__MODULE__, :FieldPDE) ||
    include(joinpath(@__DIR__, "..", "shared", "field_pde.jl"))

# ---------------------------------------------------------------------------------------
# Models

module MakiePDE
    using ..FieldPDE
    @variables c(..) m(..) [lattice_level = Coarse(4)] src(..)::Bool [input = true]
    const X_ = (t, x, y)
    function secreted()
        C, M, S = c(X_...), m(X_...), src(X_...)
        return pdesys(
            [Dt(C) ~ 0.1 * laplacian(C) - 0.2 * C + S, Dt(M) ~ C - M],
            [c(0, x, y) ~ 0.0, m(0, x, y) ~ 0.0], (16, 12), [C, M, S]
        )
    end
end

# 2D, with a fine and a coarse field, two relationships and observables
@potts_model MakieSheet begin
    @kinds medium dark light
    @parameters J[kind, kind] = [0 8 8; 8 2 6; 8 6 2]
    @variables begin
        strength(cell) = ifelse(kind == dark, 3.0, 1.0)
    end
    @relationship bond(cell, cell) capacity = 2
    @relationship tether(cell, cell) capacity = 2
    @lattice Lattice((16, 12); boundary = Closed(), neighborhood = Moore(1))
    @observed begin
        dark_volume ~ sum(volume for r in cells(dark))
        light_volume ~ sum(volume for r in cells(light))
    end
    @energy begin
        cells(dark, light) => (volume - 20.0)^2
        contacts => J[kind, neighbor_kind]
    end
    @fields MakiePDE.secreted() (MakiePDE.src => kind == dark)
    @sweep Metropolis(; temperature = 12.0)
end

function sheet_problem(; tspan = (0, 6), seed = 2)
    σ = zeros(Int32, 16, 12)
    σ[3:6, 3:7] .= 1
    σ[7:10, 3:7] .= 2
    σ[11:14, 3:7] .= 3
    op = [
        ownership => σ, kind => [:dark, :light, :dark], :bond => [(1, 2)],
        :tether => [(1, 3)],
    ]
    return PottsProblem(MakieSheet(; name = :sheet), op, tspan; seed)
end

# 2D, cells in two clusters: cells 1 and 2 are one cluster, 3 is another
@potts_model MakieClusters begin
    @kinds medium body
    @lattice Lattice((16, 8); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells => (volume - 16.0)^2
        contacts => ifelse(cluster[owner] == cluster[neighbor_owner], 2.0, 8.0)
    end
    @sweep Metropolis(; temperature = 4.0)
end

function cluster_problem()
    σ = zeros(Int32, 16, 8)
    σ[2:5, 3:6] .= 1
    σ[6:9, 3:6] .= 2
    σ[11:14, 3:6] .= 3
    op = [ownership => σ, kind => fill(:body, 3), cluster => [1, 1, 3]]
    return PottsProblem(MakieClusters(; name = :clusters), op, (0, 2); seed = 1)
end

# Hexagonal and periodic: the bond of cells 1 and 2 crosses the seam of the first axis
@potts_model MakieHex begin
    @kinds medium blob
    @relationship bond(cell, cell) capacity = 2
    @lattice Lattice((12, 8); geometry = Hexagonal(), neighborhood = Hex(1))
    @energy begin
        cells => 10.0 * (volume - 4.0)^2
        contacts => 1.0
    end
    @sweep Metropolis(; temperature = 2.0)
end

function hex_problem()
    σ = zeros(Int32, 12, 8)
    σ[1:2, 3:4] .= 1
    σ[11:12, 3:4] .= 2
    σ[6:7, 3:4] .= 3
    op = [ownership => σ, kind => fill(:blob, 3), :bond => [(1, 2)]]
    return PottsProblem(MakieHex(; name = :hex), op, (0, 2); seed = 1)
end

# 3D, with three different axis lengths, so an exchange of axes shows
@potts_model MakieBlock begin
    @kinds medium dark light
    @parameters J[kind, kind] = [0 2 2; 2 0 1; 2 1 0]
    @variables heat(site) = 0.0
    @lattice Lattice((10, 9, 8); boundary = Closed(), neighborhood = Moore(1))
    @energy begin
        cells(dark, light) => (volume - 48.0)^2
        contacts => J[kind, neighbor_kind]
    end
    @sweep Metropolis(; temperature = 10.0)
end

function block_problem()
    σ = zeros(Int32, 10, 9, 8)
    σ[2:5, 3:6, 3:5] .= 1
    σ[6:9, 3:6, 3:5] .= 2
    heat = [100.0 * i + 10.0 * j + k for i in 1:10, j in 1:9, k in 1:8]
    op = [ownership => σ, kind => [:dark, :light], :heat => heat]
    return PottsProblem(MakieBlock(; name = :block), op, (0, 4); seed = 3)
end

# A hand-written CorePotts model whose frozen kind changes during the run (D-081): cell 2 is
# frozen until MCS 5. Its sites are then free, and the medium that replaces it is not an
# obstacle. Two columns of the lattice are outside its domain: they are obstacles always.
struct ReleasedKind
    k::Int32
end
CorePotts.frozen_kinds(s::ReleasedKind) = (s.k,)

function released_problem()
    kindidx(st, c) = c == 0 ? 1 : Int(st.cell.kind[c]) + 1
    function dH(st, p, prop, ctx)
        J(a, b) = p.J[kindidx(st, a), kindidx(st, b)]
        return CorePotts.contact_delta(st.ownership, ctx, prop, J) +
            CorePotts.volume_delta(st.cell.volume, prop, (v, c) -> p.λ * (v - p.V0)^2)
    end
    domain = trues(30, 30)
    domain[1:2, :] .= false
    lat = Lattice((30, 30); domain)
    σ = zeros(Int32, 30, 30)
    σ[5:10, 5:10] .= 1
    σ[18:23, 18:23] .= 2
    st = CorePotts.with_capacity(
        initial_state(σ, Int32[1, 2]; cell = CorePotts.init_moments(σ, lat, 2)), 2
    )
    release = CorePotts.Lifecycle(
        (st, p, ctx, key, mcs, c) -> if mcs == 5 && c == 2
            CorePotts.EVENT_TRANSITION
        else
            CorePotts.EVENT_NONE
        end;
        kind = (st, p, ctx, key, mcs, c) -> Int32(1)
    )
    f = CorePotts.CPMFunction(
        dH; temperature = (st, p, prop, ctx) -> p.T, lifecycle = release,
        sys = ReleasedKind(2)
    )
    p = (; J = [0.0 16 16; 16 2 11; 16 11 14], λ = 1.0, V0 = 40.0, T = 10.0)
    return PottsProblem(f, st, lat, (0, 40), p; frozen = σ .== 2)
end

# ---------------------------------------------------------------------------------------
# Solutions, solved once per process (the items only read them)

solved(prob; kw...) = solve(prob, SequentialCPM(); kw...)
const sheet = OncePerProcess(() -> solved(sheet_problem(); saveat = 2))
const clustered = OncePerProcess(() -> solved(cluster_problem()))
const hex = OncePerProcess(() -> solved(hex_problem(); saveat = 1))
const block = OncePerProcess(() -> solved(block_problem(); saveat = 2))
const released = OncePerProcess(() -> solved(released_problem(); saveat = 10))

# Written frames kept in memory
struct KeptFrames
    t::Vector{Int}
    u::Vector{Any}
end
KeptFrames(sol) = KeptFrames(sol.t, sol.u)
CorePotts.frame_times(k::KeptFrames) = k.t
CorePotts.read_frame(k::KeptFrames, i) = k.u[i]

# ---------------------------------------------------------------------------------------
# Readers

const PX = 8      # pixels per site

"""
    site_figure(source...; dims, spacing, kw...) -> (fig, ax, plt)

`pottsplot!` of `source` on an axis that fills the figure, `PX` pixels per site and no
decorations, so `site_colors` can read the color of each site. No outlines unless asked.
"""
function site_figure(source...; dims, spacing = (1, 1), boundaries = false, kw...)
    fig = Figure(; size = PX .* dims, figure_padding = 0)
    ax = Axis(fig[1, 1])
    hidedecorations!(ax)
    hidespines!(ax)
    plt = pottsplot!(ax, source...; boundaries, kw...)
    limits!(ax, 0, dims[1] * spacing[1], 0, dims[2] * spacing[2])
    return fig, ax, plt
end

image(fig) = copy(Makie.colorbuffer(fig; px_per_unit = 1))

"""The color at the center of each site of a `site_figure`: `[x, y]`, `y` upward."""
function site_colors(fig, dims)
    img = image(fig)
    @assert size(img) == reverse(PX .* dims)
    at(s) = floor(Int, (s - 0.5) * PX) + 1
    return [Makie.RGBf(img[end + 1 - at(y), at(x)]) for x in 1:dims[1], y in 1:dims[2]]
end

rgb(c) = Makie.RGBf(Makie.to_color(c))
function same_color(a, b; tol = 2 / 255)
    a, b = rgb(a), rgb(b)
    return abs(a.r - b.r) <= tol && abs(a.g - b.g) <= tol && abs(a.b - b.b) <= tol
end
same_colors(A, B; kw...) = size(A) == size(B) && all(same_color.(A, B; kw...))

# Colors of the oracles: no two are close, and none is a default of Makie or PottsDynamics
const MEDIUM = Makie.RGBf(0.9, 0.9, 0.2)
const OBSTACLE = Makie.RGBf(0.1, 0.6, 0.6)
const DARK = Makie.RGBf(0.1, 0.1, 0.7)
const LIGHT = Makie.RGBf(0.9, 0.4, 0.1)
const KINDS = [:dark => DARK, :light => LIGHT]

"""The colors of a state by kind, from `ownership` and `cell_kinds` alone."""
function kind_oracle(u, colors = (DARK, LIGHT); medium = MEDIUM)
    k = cell_kinds(u)
    return map(s -> s == 0 ? medium : colors[k[s]], ownership(u))
end

"""The colors of values on a black-to-white scale over `(lo, hi)`."""
gray(v, (lo, hi)) = (g = clamp((v - lo) / (hi - lo), 0, 1); Makie.RGBf(g, g, g))
const GRAY = [:black, :white]

"""The value of `per_cell` at each site; the medium has the color `medium`."""
function cell_oracle(u, per_cell, limits; medium = MEDIUM)
    return map(s -> s == 0 ? medium : gray(per_cell[s], limits), ownership(u))
end

"""Every plot under `plt` (itself included) of the type `T`, in drawing order."""
function plots_of(T, plt)
    out = T[]
    plt isa T && push!(out, plt)
    for child in plt.plots
        append!(out, plots_of(T, child))
    end
    return out
end

"""The points of the visible line segments under `plt` that have the color `color`."""
function segments_of(plt, color)
    out = Makie.Point2d[]
    for s in plots_of(LineSegments, plt)
        (s.visible[] && !(s.color[] isa AbstractArray)) || continue
        same_color(s.color[], color) || continue
        append!(out, Makie.Point2d.(s[1][]))
    end
    return out
end

include(joinpath(@__DIR__, "..", "shared", "export_visible.jl"))
end
