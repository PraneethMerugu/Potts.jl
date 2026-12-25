# Model-agnostic measurements of a state beside `total_energy` (D-139): the boundary length
# split by kind pair, and the annealed copy of a state (its copy dynamics at T = 0).

"""
    PottsDynamics.boundary_lengths(prob, u = prob.u0; neighborhood = nothing)

Return the boundary length of state `u`, split by kind pair.

A bond is an unordered pair of sites `{i, i + o}`, with `o` an offset of `neighborhood`.
The neighbor must lie inside the lattice and its domain: periodic axes wrap, closed axes
and the domain edge do not. A bond counts when its two owners differ. Each bond counts
once, with the neighborhood's weight (1 for an unweighted neighborhood, so the counts are
integers).

The bond is credited to the kinds of its two owners, and the medium has the model's first
kind. The keys are `(a, b)`, with kind `a` declared no later than `b` in `@kinds`. Every
pair is a key, zeros included, and `(medium, medium)` is always 0. Two cells of one kind
count under `(k, k)`. Kind classes are not keys.

For a model whose only energy is `contacts => J[kind, neighbor_kind]` (times `weight` for a
weighted neighborhood), `Σ J[a, b] · L[(a, b)] == total_energy(prob, u)`. Square,
hexagonal and 3D lattices are supported.

# Arguments
- `prob::PottsProblem`: a problem built from a compiled `@potts_model`. Throws an
  `ArgumentError` otherwise.
- `u = prob.u0`: a host state.

# Keywords
- `neighborhood = nothing`: a symmetric neighborhood spec such as `Moore(1)`, resolved on
  the problem's lattice. `nothing` is the problem's contact neighborhood. Throws an
  `ArgumentError` for a neighborhood that is not symmetric.

# Returns
- `Dict{Tuple{Symbol, Symbol}, <:Real}`: the boundary length per kind pair (`Int` values
  for an unweighted neighborhood, `Float64` for a weighted one).

# Examples
```julia
prob = PottsProblem(sys, op, (0, 100); seed = 1)
L = PottsDynamics.boundary_lengths(prob)
L[(:dark, :light)]
```

See also [`total_energy`](@ref), [`PottsDynamics.anneal`](@ref).
"""
function boundary_lengths(prob::CorePotts.PottsProblem, u = prob.u0; neighborhood = nothing)
    info = prob.f.sys
    info isa PottsModelInfo ||
        throw(ArgumentError("boundary_lengths: not a problem of a Potts model; construct \
            `prob` from a compiled `@potts_model` with `PottsProblem`"))
    names = _p(getfield(info.csys, :sys), :kinds)
    r = neighborhood === nothing ? prob.contact :
        CorePotts.relation(neighborhood, prob.lattice)
    CorePotts.is_symmetric(r) || throw(
        ArgumentError(
            "boundary_lengths: the neighborhood is not symmetric " *
                "(each offset needs its negation with the same weight), so its bonds are " *
                "not unordered pairs; pass a symmetric neighborhood such as \
                    `VonNeumann(1)` or `Moore(1)`"
        )
    )
    # each unordered pair once: the offsets whose first non-zero component is positive
    forward = [k for k in 1:length(r) if _is_forward(r.offsets[k])]
    acc = _bond_lengths(u.ownership, u.cell.kind, prob.lattice, r, forward, length(names))
    return Dict(
        (names[a], names[b]) => acc[a, b] for a in eachindex(names)
            for b in a:length(names)
    )
end

_is_forward(o) = (j = findfirst(!iszero, o); j !== nothing && o[j] > 0)

# the bond lengths by kind index (1 = medium), accumulated in the upper triangle
function _bond_lengths(σ, kinds, lat, r, forward, nkinds)
    W = r.weights === nothing ? Int : Float64
    acc = zeros(W, nkinds, nkinds)
    for i in eachindex(σ)
        a = σ[i]
        x = CorePotts.coordinates(lat, i)
        for k in forward
            inside, y = CorePotts.shift(lat, x, r.offsets[k])
            inside || continue
            b = σ[CorePotts.linear_index(lat, y)]
            a == b && continue
            ka, kb = _kind_slot(kinds, a), _kind_slot(kinds, b)
            ka > kb && ((ka, kb) = (kb, ka))
            acc[ka, kb] += W(CorePotts.weight(r, k))
        end
    end
    return acc
end
_kind_slot(kinds, c) = c == 0 ? 1 : Int(kinds[c]) + 1

# The copy temperature of `anneal`: 0 in the type of the model's own temperature.
struct _ZeroTemperature{F}
    temperature::F
end
@inline (z::_ZeroTemperature)(st, p, prop, ctx) = zero(z.temperature(st, p, prop, ctx))
# `anneal` keeps the generated copy-step reads (`copy_step_relations`, D-208)
_same_temperature(t::_ZeroTemperature, g) = t.temperature === g

"""
    PottsDynamics.anneal(prob, [u = prob.u0,] mcs; seed = 0, alg = SequentialCPM())

Return the annealed copy of state `u`: a new state, `u` after `mcs` MCS of `prob`'s copy
dynamics at copy temperature 0 for every proposal, whatever the model's temperature
expression.

Everything else is the run's own: the parameters `prob.p`, the lattice and neighborhoods,
the proposal, the acceptance law and the full ΔH, drives included. The built-in laws
(`Metropolis`, `Barker`) at T ≤ 0 accept ΔH below their offset, and accept ties
with probability ½. A custom law receives temperature 0 and follows its own `accept`. A
bias term vanishes at T = 0.

Only copy attempts run. Before each MCS, PottsDynamics runs the derived refreshes that the
energies read (the model's at-init phase: integrals and population-fold energy snapshots).
No other MCS phases, rules, updates, lifecycle events, ODE or field steps run, so every
other variable keeps its value in `u`. An energy that reads a cell variable maintained by an
update block sees it frozen at its value in `u`.

`u` and `prob` are not modified. The result is deterministic in
`(prob, u, mcs, seed, alg)`. `mcs = 0` returns an equal copy of `u`. A non-finite
ΔH stops the dynamics, as in a run, and throws a [`PottsSolveError`](@ref) here.

# Arguments
- `prob::PottsProblem`: the problem whose dynamics run.
- `u = prob.u0`: the start state.
- `mcs::Integer`: the number of MCS (non-negative; throws an `ArgumentError` otherwise).

# Keywords
- `seed::Integer = 0`: the seed of the run (non-negative; throws an `ArgumentError`
  otherwise).
- `alg = SequentialCPM()`: the CPM algorithm.

# Returns
- The state after `mcs` MCS at temperature 0.

# Examples
```julia
PottsDynamics.boundary_lengths(prob, PottsDynamics.anneal(prob, u, 32))
```

See also [`PottsDynamics.boundary_lengths`](@ref), [`total_energy`](@ref).
"""
function anneal(prob::CorePotts.PottsProblem, mcs::Integer; kwargs...)
    return anneal(prob, prob.u0, mcs; kwargs...)
end
function anneal(
        prob::CorePotts.PottsProblem, u, mcs::Integer;
        seed::Integer = 0, alg = CorePotts.SequentialCPM()
    )
    mcs >= 0 ||
        throw(ArgumentError("anneal: `mcs` must be non-negative, got $mcs; pass `mcs >= \
            0`"))
    seed >= 0 ||
        throw(ArgumentError("anneal: `seed` must be non-negative, got $seed; pass `seed \
            >= 0`"))
    f = prob.f
    # the at-init phases (derived refreshes) before every MCS; no other phase, no lifecycle,
    # no field clamp (masked conditions hold on a fresh initial state and in field steps)
    refresh = CorePotts.Phases(; before_mcs = CorePotts.derived(f.phases.at_init))
    # no track (D-140): the relaxation is a measurement, its accepted ΔH is not the run's
    cold = CorePotts.CPMFunction(
        f.delta_H; f.commit!, f.constraint,
        temperature = _ZeroTemperature(f.temperature), f.bias, phases = refresh,
        f.acceptance, f.attempts,
        f.footprint, f.fingerprint, f.sys, track = nothing, f.connectivity
    )
    q = SciMLBase.remake(prob; f = cold, u0 = u, tspan = (0, Int(mcs)), seed)
    sol = solve(q, alg; save_start = false)
    SciMLBase.successful_retcode(sol) || throw(
        PottsSolveError(
            "anneal: the T = 0 copy dynamics stopped with retcode " *
                "$(sol.retcode) after $(sol.stats.mcs) of $mcs MCS (a non-finite ΔH; the " *
                "run itself stops the same way); inspect the energy terms and initial \
                    volumes for singular values"
        )
    )
    return sol.u[end]
end
