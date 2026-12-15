# Plain Makie `plot(u)`, `plot(sol)` and `plot!(ax, u)` of a state or a run: an error that
# names `renderframe` and the MakiePotts recipe of the state's dimension, not Makie's
# "No recipe" or SciMLBase's time-series recipe (#265 F22, D-396). Plain `plot` asks the
# one-argument `plottype(arg)` for the plot type; that method throws. Every recipe call
# (`pottsplot(u)`, `lines(sol)`, a user's `@recipe` on a state) asks the two-argument
# `plottype(P, args...)`, which for one argument falls back to `plottype(P, plottype(arg))`;
# the two-argument method below keeps the recipe's own type and never reaches the throw.
# The wording follows MakiePotts' `_not_a_frame_error` (a MakiePotts test pins the phrases
# they share).
module CorePottsMakieExt

using CorePotts: CPMState, PottsFrames, PottsSolution, ownership
using Makie: Makie

_saved_ndims(state::CPMState) = ndims(ownership(state))
function _saved_ndims(run::Union{PottsSolution, PottsFrames})
    isempty(run.t) && return nothing
    return ndims(ownership(run.u[end]))
end

function _plot_hint(given, u::String)
    have = _saved_ndims(given)
    type = "`CorePotts.$(nameof(typeof(given)))`"
    have === nothing && return ArgumentError(
        "`plot` draws a render frame, not a $type with no saved states. The run saved " *
            "no states, so there is nothing to draw."
    )
    head = "`plot` draws a render frame, not a $(have)D $type."
    have in (2, 3) || return ArgumentError("$head MakiePotts draws 2D and 3D states only.")
    recipe = have == 2 ? "pottsplot" : "pottsvolume"
    text = "$head Call `renderframe($u)` first: `$recipe(renderframe($u))`, or " *
        "`plot(renderframe($u))`."
    u == "sol" && (
        text *= " It takes the last saved state, and `renderframe(sol; index = i)` the " *
            "`i`-th."
    )
    have == 3 && (
        text *= " Draw a slice with `pottsplot(renderframe($u, " *
            "RenderRequest(; extent = OrthogonalSlice(3, k))))` (the plane z = k)."
    )
    names = have == 2 ? "`renderframe` and `pottsplot`" :
        "`renderframe`, `pottsvolume` and `pottsplot`"
    return ArgumentError("$text MakiePotts defines $names (`using MakiePotts`).")
end

const Given = Union{CPMState, PottsSolution, PottsFrames}

Makie.plottype(state::CPMState) = throw(_plot_hint(state, "u"))
Makie.plottype(run::Union{PottsSolution, PottsFrames}) = throw(_plot_hint(run, "sol"))
Makie.plottype(P::Type{<:Makie.Plot{F}}, ::Given) where {F} = P
# as Makie's `plottype(::Type{<:QQNorm}, args...)`, which is otherwise ambiguous with the
# method above
Makie.plottype(::Type{<:Makie.QQNorm}, ::Given) = Makie.QQPlot

end
