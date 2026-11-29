# Acceptance laws and algorithms.

abstract type AbstractAcceptanceLaw end

"""
    Metropolis(; offset = 0)

The Metropolis rule: accept a copy attempt with probability
`min(1, exp(-(ΔH - offset)/T))`.

At `T ≤ 0` a copy is accepted if `ΔH < offset`, and a tie (`ΔH == offset`) with
probability ½, as in CompuCell3D. Morpheus's yield `Y` corresponds to `offset = -Y`. When
the backend's default float type is not `Float64` (on a device), a `Float64` offset is
stored as `Float32`.

# Keywords
- `offset = 0`: the shift of the energy change.

# Examples
```jldoctest
julia> using CorePotts

julia> Metropolis(; offset = 2.0).offset
2.0
```

See also [`Barker`](@ref), [`CPMFunction`](@ref).
"""
struct Metropolis{T} <: AbstractAcceptanceLaw
    offset::T
end
Metropolis(; offset = 0) = Metropolis(offset)

# The acceptance law: the algorithm's, else the model's, else Metropolis().
_law(alg, f) = something(alg.acceptance, f.acceptance, Metropolis())

# Device code stays in the default float type (`Exec.default_float`, a policy): Float32 on
# every device, so backends without doubles (Metal) never see a Float64 field.
_device_law(law, backend) = law
function _device_law(law::Metropolis{Float64}, backend)
    return Exec.default_float(backend) <: Float64 ? law : Metropolis(Float32(law.offset))
end

"""
    Barker(; offset = 0)

The Barker (heat-bath) rule: accept a copy attempt with probability
`1 / (1 + exp((ΔH - offset)/T))`.

The offset shifts ΔH as in [`Metropolis`](@ref), so at `T ≤ 0` the two rules agree: a copy
is accepted if `ΔH < offset`, and a tie with probability ½. When the backend's default
float type is not `Float64` (on a device), a `Float64` offset is stored as `Float32`.

# Keywords
- `offset = 0`: the shift of the energy change.

# Examples
```jldoctest
julia> using CorePotts

julia> Barker().offset
0
```

See also [`Metropolis`](@ref), [`CPMFunction`](@ref).
"""
struct Barker{T} <: AbstractAcceptanceLaw
    offset::T
end
Barker(; offset = 0) = Barker(offset)

function _device_law(law::Barker{Float64}, backend)
    return Exec.default_float(backend) <: Float64 ? law : Barker(Float32(law.offset))
end

"""
    MetropolisHastings(; offset = 0)

The Metropolis-Hastings rule: accept a copy attempt with probability
`min(1, R · exp(-(ΔH - offset)/T))`, where `R` is the proposal ratio of the copy.

`R` is the probability of the reverse copy over the probability of the copy, both under the
proposal law ([`UnlikeNeighbor`](@ref) or a plain relation). With `R`, the chain satisfies
detailed balance with respect to the Boltzmann distribution `exp(-H/T)` on the states that
the moves connect: plain [`Metropolis`](@ref) does not, because the neighbor-copy proposal
is not symmetric. The models of the literature run the uncorrected chain, and their
kinetics depend on it. Use this rule when the stationary distribution matters, not the
kinetics. It is an algorithm choice (`SequentialCPM(; acceptance = MetropolisHastings())`),
not a model law.

Let the target site `t` hold cell `a` and the source hold cell `b`. Of the on-lattice,
mobile proposal neighbors of `t` (the site itself excluded), `m` are counted, `n_a` belong
to `a` and `n_b` to `b`. Then:

- a plain relation (one neighbor drawn uniformly): `R = n_a / n_b`;
- `UnlikeNeighbor`: `R = (n_a / (m - n_b)) / (n_b / (m - n_a))`.

With `n_a = 0`, `R = 0`: the reverse copy is impossible, so the copy is refused. Under this
rule a cell never loses its last site.

At `T ≤ 0` the rule takes the limit `T → 0`: a copy with `ΔH < offset` is accepted if
`R > 0`, a tie (`ΔH == offset`) with probability `min(R, 1)/2` (½ for `R ≥ 1`, as
`Metropolis`), and any other copy is refused. When the backend's default float type is
not `Float64` (on a device), a `Float64` offset is stored as `Float32`.

# Keywords
- `offset = 0`: the shift of the energy change.

# Examples
```jldoctest
julia> using CorePotts

julia> MetropolisHastings(; offset = 2.0).offset
2.0
```

See also [`UnlikeNeighbor`](@ref), [`Metropolis`](@ref), [`SequentialCPM`](@ref).
"""
struct MetropolisHastings{T} <: AbstractAcceptanceLaw
    offset::T
end
MetropolisHastings(; offset = 0) = MetropolisHastings(offset)

function _device_law(law::MetropolisHastings{Float64}, backend)
    return Exec.default_float(backend) <: Float64 ? law :
        MetropolisHastings(Float32(law.offset))
end

@inline function accept(law::Metropolis, dH::T, temperature::T, u::T) where {T}
    x = dH - T(law.offset)
    if temperature <= zero(T)
        return x < zero(T) || (x == zero(T) && u < T(0.5))
    end
    return x <= zero(T) || u < exp(-x / temperature)
end

@inline function accept(law::Barker, dH::T, temperature::T, u::T) where {T}
    x = dH - T(law.offset)
    temperature <= zero(T) && return x < zero(T) || (x == zero(T) && u < T(0.5))
    return u < inv(one(T) + exp(x / temperature))
end

# `ratio`: the proposal ratio R ≥ 0 of the copy (`proposal_ratio`)
@inline function accept(
        law::MetropolisHastings, dH::T, temperature::T, u::T, ratio::T
    ) where {T}
    x = dH - T(law.offset)
    if temperature <= zero(T)
        tie = x == zero(T) && u < min(ratio, one(T)) / 2
        return (x < zero(T) && ratio > zero(T)) || tie
    end
    return u < ratio * exp(-x / temperature)
end

abstract type AbstractCPMAlgorithm <: SciMLBase.AbstractSciMLAlgorithm end

# Potts dynamics advance in whole MCS: a discrete-time algorithm (D-075 Q2). Keep this
# method when the planned `AbstractPottsAlgorithm <: AbstractDEAlgorithm` lands: it
# overrides SciMLBase's default `false`.
SciMLBase.isdiscrete(::AbstractCPMAlgorithm) = true

"""
    SequentialCPM(; acceptance = nothing, proposal = nothing, skip_interior = false)

Random-site sequential dynamics on the host: the reference algorithm for kinetics.

One MCS is `k · N` copy attempts at mobile sites drawn with replacement, `k` the model's
`attempts` (`CPMFunction(…; attempts)`, default 1). `N` is the number of mobile (not
frozen) sites, which can change during a run when the frozen mask follows the state. Each
attempt draws a source among the target's proposal neighbors (uniformly, or by the
[`UnlikeNeighbor`](@ref) law) and commits an accepted copy at once.

With `skip_interior = true`, only boundary sites are drawn: mobile sites with a mobile
proposal neighbor in another cell. Every other pick would propose a copy of its own cell
number (a null attempt), so the run of such picks between two boundary picks is drawn at
once, from a geometric law in the boundary fraction. One MCS is still `k · N` attempts
(`stats.attempts`), and a skip run ends at the MCS end. So the law of the state after every
MCS is the same as with `skip_interior = false`, but the random stream differs: the results
are equal in distribution, not bitwise. It is fastest on lattices that are mostly medium.
Each MCS also pays one pass over all sites that compares the state with the boundary set's
copy.

# Keywords
- `acceptance = nothing`: the acceptance rule ([`Metropolis`](@ref), [`Barker`](@ref) or
  [`MetropolisHastings`](@ref)). `nothing` uses the model's (`CPMFunction(…;
  acceptance)`), else `Metropolis()`.
- `proposal = nothing`: the proposal relation, or a proposal law such as
  `UnlikeNeighbor(VonNeumann(1))`. `nothing` uses the problem's (`PottsProblem(…;
  proposal)`, default `VonNeumann(1)`).
- `skip_interior = false`: draw only boundary sites, as above. It accepts no
  [`Repeat`](@ref) with `n > 1`.

# Examples
```jldoctest
julia> using CorePotts

julia> SequentialCPM(; skip_interior = true)
SequentialCPM(; skip_interior = true)
```

See also [`CheckerboardCPM`](@ref), [`PottsProblem`](@ref).
"""
struct SequentialCPM{A, R, S} <: AbstractCPMAlgorithm
    acceptance::A
    proposal::R
    skip_interior::Bool
    # `S === skip_interior`: the option is part of the type, so the sweep is chosen at
    # compile time and the default compiles to the plain sequential loop
    function SequentialCPM(acceptance::A, proposal::R, skip_interior::Bool) where {A, R}
        return new{A, R, skip_interior}(acceptance, proposal, skip_interior)
    end
end
function SequentialCPM(;
        acceptance = nothing, proposal = nothing,
        skip_interior::Bool = false
    )
    return SequentialCPM(acceptance, proposal, skip_interior)
end

# Printed as the keyword call that rebuilds it (the type parameter `S` is not a keyword);
# keywords at their defaults are left out.
function Base.show(io::IO, a::SequentialCPM)
    print(io, "SequentialCPM(")
    kw = String[]
    a.acceptance === nothing ||
        push!(kw, "acceptance = " * repr(a.acceptance; context = io))
    a.proposal === nothing || push!(kw, "proposal = " * repr(a.proposal; context = io))
    a.skip_interior && push!(kw, "skip_interior = true")
    isempty(kw) || print(io, "; ", join(kw, ", "))
    print(io, ")")
    return nothing
end

"""
    CheckerboardCPM(; acceptance = nothing, proposal = nothing, parts = nothing,
                    region = nothing, switches = 1,
                    fused_lifecycle_max_sites = 65536, fused_lifecycle_max_cells = 8192)

Lockless parallel block dynamics on the CPU or a GPU (KernelAbstractions), after Sultan et
al.

The lattice is cut into blocks, and each block into `parts` sub-regions along each axis,
each `region` sites wide. A phase activates the same sub-region in every block. One work
item per block makes its attempts there one after another, each against the current state,
and commits an accepted copy at once. Nothing is locked: per-cell totals change by atomic
adds and are read as they are. Each MCS draws `parts^d · switches · k` phases at random
(`k` the model's `attempts`), so every site is attempted `k` times per MCS on average, as
with [`SequentialCPM`](@ref).

Cell trackers stay exact: moments add atomically and re-center once per MCS, pieces
trackers add their changes, and an `@on_copy` write that reads its own cell value adds the
difference. On a device, a float-valued column summed by concurrent commits can differ in
its last bits from run to run; an integer column is exact. `stats.accepted` and
`stats.committed` count the copies (they are equal) and are brought up to date at the host
read points. A copy whose decision needs a whole-cell search (a `Global` veto without a
window, or pieces off their local fast path) is decided after its phase by one work item,
with no copy in flight.

On the CPU, every phase is checked before it runs. A phase where two work items can change
one cell (possible when a cell is wider than `(parts - 1) · region + 1`) runs inline, one
item after another. An item can change the cells of its copy zone: the owners of its
mobile sites and of their mobile proposal neighbors. When the copy step reads or writes
other cells too ([`Footprint`](@ref)`(; other_cells = true)`: contact-count and Euler
trackers, links, relationships, or a drive that reads `volume[owner[n]]`), every cell
within the spacing of a mobile site counts. An item
whose copy zone lies in one cell can make only null copies and changes nothing. A phase
where one item reads a cell that another item can change runs inline too: the copy step's
read sets (the `reads` of [`CPMFunction`](@ref)) list the link partners of an edge energy,
the chain neighbors two links deep of an angle term, referenced cells, and every cell for
a fold over the cells in a drive, constraint or `@on_copy` update. Every other phase is a
coloring: its items share no cell that a decision or commit touches, and read no cell that
another item changes. It runs as one launch, and its whole-cell searches run after it, so
its decisions do not depend on the order of its items. A phase that runs on one task
anyway (at most 256 blocks, or one thread) is not checked: it runs inline, and decides its
whole-cell searches in place. When a copy step
reads a cluster total or adds non-integer values to one (compartments: the cluster volume
and surface; [`Footprint`](@ref)`(; cluster_roots = true)`), the check also claims the
cluster of every cell that an item's copies can change, so two items that can change one
cluster's totals make the phase run inline. So on the CPU, every copy-time read is exact
and the energy change of each copy is exact. A CPU run is reproducible from its seed on
the same machine and thread count.

On a device, nothing is checked and every phase is one launch. A copy reads the cells of
its read sets, and the cells it shares with another item, as they are while other items
change them, so those reads, and the energy change, are not exact there. A device run
depends on the timing of the work items and is not reproducible.
Because these phases run inline, cells wider than the spacing, and models whose read sets
span blocks, gain nothing from threads. How many phases run inline depends on the layout
and the state. With the default 2D layout (spacing 8 sites), in measured Graner-Glazier
tilings of a 240 × 240 lattice, square cells of side 10 or 5 ran every phase inline, and
cells of side 3 with one medium site between them ran about 40 % of the phases inline.

On the CPU, a coloring phase runs in workgroups of 256 blocks, spread over the Julia
threads; a phase of at most 256 blocks runs on the calling task. In a threaded ensemble,
the workgroups of each trajectory's phases share the threads with the other trajectories.

The kinetics match `SequentialCPM` within the statistical resolution of the project's
checkerboard kinetics checks (foam, cell sorting, the OpenVT chain and monolayer, Akeeb
invasion, a 3D RPE sheet and the Act cell's persistence). In the project's Act-cell check
(one cell, CPU, 64 seeds), the cell moves up to 6 % faster at weak activity
(λ_act = 100); see `docs/design/research/checkerboard-kinetics.md`.

# Keywords
- `acceptance = nothing`: the acceptance rule; `nothing` uses the model's, as for
  `SequentialCPM`.
- `proposal = nothing`: the proposal relation or law; `nothing` uses the problem's. With
  [`UnlikeNeighbor`](@ref), a target with no neighbor in another cell is a null attempt
  that still counts, as with `SequentialCPM`.
- `parts = nothing`: sub-regions per block along each axis, at least 2. The default gives
  about 64 phases per MCS: 8 in 2D and 4 in 3D. More parts mean fewer copies in flight at
  once.
- `region = nothing`: the side of a sub-region, in sites. The default is the smallest with
  `(parts - 1) · region` at least the distance that a copy reads and writes around its
  target, including the window of a windowed `Global` search. A smaller value throws an
  `ArgumentError`.
- `switches = 1`: phases per sub-region per MCS, at least 1. Each phase makes
  `1/switches` of the sub-region's attempts.
- `fused_lifecycle_max_sites = 65536`, `fused_lifecycle_max_cells = 8192`: devices only.
  Up to this many sites and cell slots, the device lifecycle runs as one launch. A larger
  problem launches one kernel per stage, and `0` always does.

# Examples
```jldoctest
julia> using CorePotts

julia> CheckerboardCPM(; parts = 4, switches = 2)
CheckerboardCPM(; parts = 4, switches = 2)
```

# References
- Sultan, Devi, Mueller and Textor, "A parallelized cellular Potts model that enables
  simulations at tissue scale", arXiv:2312.09317 (2023).

See also [`SequentialCPM`](@ref), [`Footprint`](@ref).
"""
Base.@kwdef struct CheckerboardCPM{A, R} <: AbstractCPMAlgorithm
    acceptance::A = nothing
    proposal::R = nothing
    region::Union{Nothing, Int} = nothing
    parts::Union{Nothing, Int} = nothing
    switches::Int = 1
    fused_lifecycle_max_sites::Int = _FUSED_LIFECYCLE_MAX_SITES
    fused_lifecycle_max_cells::Int = _FUSED_LIFECYCLE_MAX_CELLS
    function CheckerboardCPM{A, R}(
            acceptance, proposal, region, parts, switches,
            fused_lifecycle_max_sites, fused_lifecycle_max_cells
        ) where {A, R}
        for (k, v) in (
                (:fused_lifecycle_max_sites, fused_lifecycle_max_sites),
                (:fused_lifecycle_max_cells, fused_lifecycle_max_cells),
            )
            v >= 0 || throw(ArgumentError("CheckerboardCPM(; $k = $v): use at least 0"))
        end
        return new{A, R}(
            acceptance, proposal, region, parts, switches,
            fused_lifecycle_max_sites, fused_lifecycle_max_cells
        )
    end
end
function CheckerboardCPM(acceptance::A, proposal::R, args...) where {A, R}
    return CheckerboardCPM{A, R}(acceptance, proposal, args...)
end

# printed as the keyword call that rebuilds it; keywords at their defaults are left out
function Base.show(io::IO, a::CheckerboardCPM)
    kw = String[]
    for (k, d) in (
            (:acceptance, nothing), (:proposal, nothing), (:region, nothing),
            (:parts, nothing),
            (:switches, 1),
            (:fused_lifecycle_max_sites, _FUSED_LIFECYCLE_MAX_SITES), (
                :fused_lifecycle_max_cells, _FUSED_LIFECYCLE_MAX_CELLS,
            ),
        )
        v = getfield(a, k)
        v == d || push!(kw, "$k = " * repr(v; context = io))
    end
    print(io, "CheckerboardCPM(", isempty(kw) ? "" : "; " * join(kw, ", "), ")")
    return nothing
end

# The boundary-site sweep (`SequentialCPM(; skip_interior = true)`), known from the type.
_skips_interior(::AbstractCPMAlgorithm) = false
_skips_interior(::SequentialCPM{A, R, S}) where {A, R, S} = S
