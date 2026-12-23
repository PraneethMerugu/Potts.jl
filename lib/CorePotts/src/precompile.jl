# The precompile workload: a hand-written two-cell model (contact energy from a kind table,
# a quadratic volume energy, a constant temperature) on a 12×12 lattice, built into a
# `PottsProblem` in Float64 and in Float32 and solved for 2 MCS with `SequentialCPM` and
# with `CheckerboardCPM`, then remade (parameters, state, seed) and solved as a two-run
# `EnsembleThreads()` ensemble. A user's first hand-written `CPMFunction`, first
# checkerboard run, first `remake` and first ensemble then do not compile the problem
# setup, the state, the checkerboard host setup and the solution in the session. `remake`
# is compiled once for every problem type (`_remake`). (A user turns the workload off with
# PrecompileTools' preference `precompile_workload = false`.) The tests call it too.

_workload_kind(st, c) = c == 0 ? 1 : Int(st.cell.kind[c]) + 1
function _workload_delta_H(st, p, prop, ctx)
    J(a, b) = p.J[_workload_kind(st, a), _workload_kind(st, b)]
    E(v, c) = p.λ * (v - p.V0)^2
    return contact_delta(st.ownership, ctx, prop, J) + volume_delta(st.cell.volume, prop, E)
end
_workload_temperature(st, p, prop, ctx) = p.T

function _workload_parameters(::Type{S}) where {S}
    J = SMatrix{3, 3, S}(0, 16, 16, 16, 2, 11, 16, 11, 14)
    return (; J, λ = S(1), V0 = S(16), T = S(10))
end

function _precompile_workload()
    f = CPMFunction(_workload_delta_H; temperature = _workload_temperature)
    σ = zeros(Int32, 12, 12)
    σ[2:5, 2:5] .= 1
    σ[6:9, 2:5] .= 2
    lattice = Lattice((12, 12))
    for S in (Float64, Float32)
        prob = PottsProblem(
            f, initial_state(σ, Int32[1, 2]), lattice, (0, 2), _workload_parameters(S);
            seed = 1
        )
        solve(prob, SequentialCPM())
        solve(prob, CheckerboardCPM())
    end
    p = _workload_parameters(Float64)
    prob = PottsProblem(f, initial_state(σ, Int32[1, 2]), lattice, (0, 2), p; seed = 1)
    solve(remake(prob; p = (; p..., T = 5.0)), SequentialCPM())
    remake(prob; u0 = initial_state(σ, Int32[2, 1]))
    remake(prob; seed = 2)
    solve(EnsembleProblem(prob), SequentialCPM(), EnsembleThreads(); trajectories = 2)
    return nothing
end

@setup_workload begin
    @compile_workload begin
        _precompile_workload()
    end
end
