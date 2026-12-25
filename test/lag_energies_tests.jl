# `lag(x, k)` and `window_mean(x, n)` in energies (D-399). Inside one MCS every ring an
# energy reads is constant, so ΔH stays the exact difference of H: random copies on states
# after several MCS boundaries and divisions, against the generated total energy after the
# copy minus before, for each term kind, in Float64 and Float32. Lags of the built-ins
# (`volume`, `surface`, the moment descriptors) have their own rings. The state carries the
# MCS clock the energies read, so the host oracle reads the same slots as the run. A cell
# made during an MCS reads its value at birth until its first boundary.

@testsetup module LagEnergySetup
using PottsDynamics, Test
using PottsDynamics: CorePotts, PottsCompileError
using Random: Xoshiro
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))

const NMODEL = Ref(0)
# Dividing cells of kind A on a 32 × 32 lattice. `u` (cell) and `s` (site) are fresh
# draws each MCS, so every lag is a different value; the cells divide every fourth MCS,
# so their volume, surface and shape change through the run. `body`: energy terms (a
# `quote` of `domain => energy` lines) added to a volume term and adhesion; `extra`: more
# statements; `order`: an `@schedule` order (a tuple of phase names) or `nothing`;
# `lattice` and `target` (the cells' volume target): for other lattices
const LATTICE = :(Lattice((32, 32); boundary = Closed(), neighborhood = Moore(1)))
function lag_model(
        body; extra = (), order = nothing,
        divide = :((mcs % 4 == 2) && (rand() < 0.5)), lattice = LATTICE, target = 25
    )
    m = Module()
    Core.eval(m, :(using PottsDynamics))
    name = Symbol(:LagEnergy, NMODEL[] += 1)
    sched = if order === nothing
        ()
    else
        (Expr(:macrocall, Symbol("@schedule"), nothing, Expr(:tuple, order...)),)
    end
    return Core.eval(
        m, quote
            @potts_model $name begin
                @kinds medium A
                @parameters λ = 0.5
                @variables begin
                    u(cell) = 0.5
                    s(site) = 0.5
                end
                @lattice $lattice
                $(sched...)
                @before_mcs u ~ rand()
                @before_mcs s ~ rand()
                $(extra...)
                @energy begin
                    cells(A) => (volume - $target)^2
                    contacts => 4.0 * (kind != neighbor_kind)
                    $(body.args...)
                end
                @divide cells(A) when = $divide, along = RandomPlane()
                @sweep Metropolis(; temperature = 6.0)
            end
            $name(; name = :x)
        end
    )
end
function blocks32()
    σ = zeros(Int32, 32, 32)
    σ[4:8, 4:8] .= 1
    σ[14:18, 20:24] .= 2
    σ[22:26, 6:10] .= 3
    σ[12:16, 8:12] .= 4
    return σ
end
function lag_problem(
        sys; T = Float64, tspan = (0, 12), seed = 3, capacity = 64, σ = blocks32()
    )
    return PottsProblem(
        sys, [ownership => σ, kind => fill(:A, maximum(σ))], tspan; T, capacity, seed
    )
end
# The model's compile error, unwrapped, or `nothing`
function lag_refusal(body; kw...)
    try
        mtkcompile(lag_model(body; kw...))
    catch e
        while e isa LoadError
            e = e.error
        end
        return e
    end
    return nothing
end
says(e, words...) = e isa PottsCompileError &&
    all(w -> occursin(w, sprint(showerror, e)), words)

host(a) = Array(a)
function ctx_of(prob)
    return (;
        lattice = prob.lattice, contact = prob.contact, prob.relations...,
        (prob.spacing === nothing ? (;) : (; spacing = prob.spacing))...,
    )
end
function after(prob, u, prop)
    a = deepcopy(u)
    a.ownership[prop.target] = prop.new
    prob.f.commit!(a, prob.p, prop, ctx_of(prob))
    return a
end
# `n` random copies between different owners on each state of `us`
function copies(prob, us; n = 300, rng = Xoshiro(5))
    lat = prob.lattice
    R = CorePotts.relation(prob.contact, lat)
    out = Tuple{Any, Any}[]
    for u in us, _ in 1:n
        t = rand(rng, 1:length(u.ownership))
        x = CorePotts.coordinates(lat, t)
        ins, y = CorePotts.shift(lat, x, R.offsets[rand(rng, 1:length(R))])
        ins || continue
        s = CorePotts.linear_index(lat, y)
        u.ownership[t] == u.ownership[s] && continue
        push!(out, (u, CorePotts.Proposal(t, s, x, 1, u.ownership[t], u.ownership[s])))
    end
    return out
end
# The largest |ΔH − (H(after) − H(before) + killing credit)| over `pairs`, scaled by
# `scale(Hu, Ha)` (1 by default), and whether every ΔH is finite
function selfcheck(prob, pairs; scale = (Hu, Ha) -> 1.0)
    worst, finite = 0.0, true
    for (u, prop) in pairs
        a = after(prob, u, prop)
        dH = energy_change(prob, u, prop)
        finite &= isfinite(dH)
        Hu, Ha = total_energy(prob, u), total_energy(prob, a)
        dtot = Ha - Hu + PottsDynamics._killing_credit(prob, u, prop, a)
        worst = max(worst, abs(dH - dtot) / scale(Hu, Ha))
    end
    return (; worst, finite)
end
# A host copy of state `u` (a device state's arrays copied), and the same with its
# floating-point arrays in `T`: a Float32 state as the Float64 problem reads it
function hoststate(u, T = nothing)
    a(x) = x isa AbstractArray ? (
            T !== nothing && eltype(x) <: AbstractFloat ? Array{T}(x) : Array(x)
        ) : x
    return CorePotts.CPMState(
        a(u.ownership), map(a, u.cell), map(a, u.site), map(a, u.model), map(a, u.history)
    )
end

# The saved states of a run from MCS `from` on: after several boundaries and at least
# `divisions` divisions
function late_states(prob; from = 5, alg = SequentialCPM(), divisions = 2)
    sol = solve(prob, alg; saveat = 1)
    @test Symbol(sol.retcode) === :Success
    @test sol.stats.lifecycle.divisions >= divisions
    return sol, sol.u[(from + 1):end]
end

# The ring of built-in cell column `n` (`#n`), its birth stamp and its fill stamp
ring(u, n) = getfield(u.history, Symbol("#", n))
born_stamp(u, n) = getfield(u.history, Symbol("#born_#", n))
fill_stamp(u, n) = getfield(u.history, Symbol("#filled_#", n))

# The state with every ring holding its source's current value (every lag reads `x`)
function flat(u)
    v = deepcopy(u)
    for n in keys(v.history)
        str = string(n)
        any(p -> startswith(str, p), ("#born_", "#filled_", "#clock")) && continue
        r = getfield(v.history, n)
        src = if startswith(str, "#")
            getfield(v.cell, Symbol(str[2:end]))
        elseif hasproperty(v.cell, n)
            getfield(v.cell, n)
        elseif hasproperty(v.site, n)
            getfield(v.site, n)
        else
            getfield(v.model, n)
        end
        for k in axes(r, ndims(r))
            selectdim(r, ndims(r), k) .= src
        end
    end
    return v
end

# The saved index (0 = the initial state) of the first boundary of the cell in slot `c` at
# saved index `m`: the earliest index from which the slot holds the same generation, alive
function birth_index(us, c, m)
    g = host(us[m + 1].cell.generation)[c]
    b = m
    while b > 0 && host(us[b].cell.generation)[c] == g && host(us[b].cell.volume)[c] > 0
        b -= 1
    end
    return b
end
# `lag(x, k)` of cell `c` in the MCS after saved index `m` (a cell made before `m`)
function oracle_lag(us, x, c, m, k)
    return host(getfield(us[max(m + 1 - k, birth_index(us, c, m)) + 1].cell, x))[c]
end

# The integrator `integ` run on a copy up to the sweep of its next MCS (the entries of the
# MCS order before the sweep: the lifecycle first under `@schedule lifecycle, sweep`)
function before_sweep(integ)
    w = deepcopy(integ)
    order = w.f.phases.mcs
    k = findfirst(e -> e isa CorePotts.SweepPhase, order)
    foreach(e -> CorePotts._run_entry!(w, e), order[1:(k - 1)])
    return w
end
clock(u) = host(getfield(u.history, Symbol("#clock")))[1]

include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "lags in energies: exact ΔH for each term kind (D-399)" setup = [
    LagEnergySetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
    for (what, body) in (
            "cells: volume, surface, a descriptor, a cell variable" => quote
                cells(A) => λ * (volume - lag(volume, 1))^2 +
                    (surface - window_mean(surface, 3))^2 / 4 +
                    2.0 * lag(eccentricity, 2) * volume +
                    lag(major_length, 1) * surface / 10 +
                    lag(u, 1) * volume + window_mean(u, 3) * surface / 10
            end,
            "cells: a lag in a fold over cells" => quote
                cells(A) => 0.01 * volume * sum(lag(u, 1) for c in cells)
            end,
            # lags of 2 or more: at a saved boundary a lag of 1 equals the current value.
            # `s` with its lags: the pair values hoisted out of the contact loop keep the
            # lag whole
            "contacts: cell and site lags" => quote
                contacts => 0.5 * (lag(u[owner], 2) + lag(u[neighbor_owner], 2)) +
                    0.2 * (lag(s, 2) + s + lag(neighbor(s), 2)) +
                    0.01 * (lag(volume[owner], 2) + lag(volume[neighbor_owner], 2)) +
                    0.05 * lag(eccentricity[owner], 2) +
                    0.05 * lag(eccentricity[neighbor_owner], 2)
            end,
            "sites" => quote
                sites => 0.3 * lag(s, 2) * (kind == A) +
                    0.1 * window_mean(s, 3) * (owner > 0)
            end,
        )
        @testset "$what" begin
            prob = lag_problem(lag_model(body))
            sol, us = late_states(prob)
            if occursin("fold", what)
                # the fold is a snapshot (D-041), taken at the start of each MCS: it reads
                # the ring (`u` at the boundary before), not the `u` drawn in that MCS
                live(v) = sum(v.cell.u[v.cell.volume .> 0])
                @test all(
                    m -> only(sol.u[m + 1].model.__snap1) ≈ live(sol.u[m]),
                    1:(length(sol.u) - 1)
                )
                @test any(
                    m -> only(sol.u[m].model.__snap1) != live(sol.u[m]), 2:length(sol.u)
                )
            else
                # the energy reads rings that differ from the current values
                @test any(u -> total_energy(prob, u) != total_energy(prob, flat(u)), us)
            end
            r = selfcheck(prob, copies(prob, us))
            @test r.finite && r.worst < 1.0e-8
            # the same with CheckerboardCPM's states
            _, us = late_states(prob; alg = CheckerboardCPM())
            r = selfcheck(prob, copies(prob, us; n = 100))
            @test r.finite && r.worst < 1.0e-8
        end
    end
    @testset "contacts: a site variable written on copy" begin
        # the after-copy pairs read the written `s` at the target; its lags read the ring
        body = quote
            contacts => 0.2 * (lag(s, 2) + s) + 0.1 * lag(neighbor(s), 2)
        end
        sys = lag_model(body; extra = (:(@on_copy s[target] ~ s[target] + 1.0),))
        prob = lag_problem(sys)
        sol, us = late_states(prob)
        @test any(u -> total_energy(prob, u) != total_energy(prob, flat(u)), us)
        r = selfcheck(prob, copies(prob, us))
        @test r.finite && r.worst < 1.0e-8
    end
    @testset "sites: a site variable cleared or written on copy" begin
        # the after side reads the value the copy leaves at the target (the reset of a
        # cleared variable, or the on-copy write); a lag reads the ring, which the copy does
        # not change
        for extra in (
                (
                    :(@variables q(site) = 0.5, [clear_on_ownership_change = true]),
                    :(@before_mcs q ~ rand()),
                ),
                (
                    :(@variables q(site) = 0.5), :(@before_mcs q ~ rand()),
                    :(@on_copy q[target] ~ q[target] + 1.0),
                ),
            )
            body = quote
                sites => 0.3 * lag(q, 2) + 0.1 * q * (owner > 0)
            end
            prob = lag_problem(lag_model(body; extra))
            sol, us = late_states(prob)
            @test any(u -> total_energy(prob, u) != total_energy(prob, flat(u)), us)
            r = selfcheck(prob, copies(prob, us))
            @test r.finite && r.worst < 1.0e-8
        end
    end
    @testset "a lag of a copy-written site variable at a given site" begin
        # a copy writes `q` at its target, so a term may not read `q[232]` (D-209); its lag
        # reads the ring, which no copy changes, so `lag(q[232], 2)` builds and is exact.
        # Site 232 is a corner of cell 1, where copies write; site 40 is in the medium
        extra = (
            :(@variables q(site) = 0.5), :(@before_mcs q ~ rand()),
            :(@on_copy q[target] ~ q[target] + 1.0),
        )
        body = quote
            cells(A) => 0.1 * (lag(q[40], 2) + lag(q[232], 2)) * volume
            contacts => 0.05 * lag(q[232], 2)
        end
        prob = lag_problem(lag_model(body; extra))
        sol, us = late_states(prob)
        @test any(u -> total_energy(prob, u) != total_energy(prob, flat(u)), us)
        r = selfcheck(prob, copies(prob, us))
        @test r.finite && r.worst < 1.0e-8
        # the copies into site 232 itself, which write `q[232]`: from each neighbor of
        # another owner, on every saved state
        lat = prob.lattice
        R = CorePotts.relation(prob.contact, lat)
        x = CorePotts.coordinates(lat, 232)
        at232 = Tuple{Any, Any}[]
        for u in sol.u, k in 1:length(R)
            ins, y = CorePotts.shift(lat, x, R.offsets[k])
            ins || continue
            s = CorePotts.linear_index(lat, y)
            u.ownership[s] == u.ownership[232] && continue
            prop = CorePotts.Proposal(232, s, x, 1, u.ownership[232], u.ownership[s])
            push!(at232, (u, prop))
        end
        @test length(at232) >= 3
        @test all(((u, p),) -> after(prob, u, p).site.q[232] != u.site.q[232], at232)
        r = selfcheck(prob, at232)
        @test r.finite && r.worst < 1.0e-8
        # the bare read stays refused
        bare = quote
            cells(A) => 0.1 * q[232] * volume
        end
        @test says(lag_refusal(bare; extra), "`q[232]`", "which a copy changes")
    end
    @testset "contacts and sites: a lag of a cell variable written on copy" begin
        # a copy writes `y` of the cell that gains the target; ΔH applies that write only
        # in cell terms (D-045), so a contact or site term may not read the bare `y`. A
        # lag reads the ring, which the write does not change: it builds and is exact.
        # Lags of 2: at a saved boundary a lag of 1 equals the current value
        extra = (
            :(@variables y(cell) = 0.5), :(@before_mcs y ~ rand()),
            :(@on_copy y[new] ~ y[old] + 1.0),
        )
        body = quote
            contacts => 0.1 * lag(y[owner], 2)
            sites => lag(y[owner], 2) * (owner > 0)
        end
        prob = lag_problem(lag_model(body; extra))
        sol, us = late_states(prob)
        @test any(u -> total_energy(prob, u) != total_energy(prob, flat(u)), us)
        pairs = copies(prob, us)
        # the copies write `y`, so the after states differ from the before states in `y`
        @test any(((u, p),) -> after(prob, u, p).cell.y != u.cell.y, pairs)
        r = selfcheck(prob, pairs)
        @test r.finite && r.worst < 1.0e-8
        # the current `y`, bare or in the window's current term, stays refused (D-045)
        for refused in (
                quote
                    contacts => y[owner] + lag(y[owner], 2)
                end,
                quote
                    contacts => window_mean(y[owner], 2)
                end,
            )
            e = lag_refusal(refused; extra)
            @test says(e, "`y`", "which this on-copy update writes")
        end
    end
    @testset "Float32" begin
        body = quote
            cells(A) => λ * (volume - lag(volume, 2))^2 +
                2.0 * lag(eccentricity, 2) * volume +
                lag(u, 2) * volume
            contacts => 0.5 * (lag(u[owner], 2) + lag(u[neighbor_owner], 2)) +
                0.2 * (lag(s, 2) + s + lag(neighbor(s), 2))
            sites => 0.3 * lag(s, 2) * (owner > 0)
        end
        sys = lag_model(body)
        prob = lag_problem(sys; T = Float32)
        p64 = lag_problem(sys)
        sol, us = late_states(prob)
        @test eltype(ring(us[end], :volume)) == eltype(us[end].cell.volume)
        @test eltype(us[end].history.u) == Float32
        # the Float64 ΔH of these states is exact, and each Float32 ΔH agrees with it: a ΔH
        # sums a few dozen terms of at most about 10³ (the volume term), each rounded to a
        # few eps (measured 2026-12-15: at most 4.1e-6). A Float32-only fault of the size of
        # the hoist bug, O(0.1–1), shows (the total energy's own Float32 rounding, about 1
        # for |H| ≈ 3000, would hide it)
        pairs = copies(prob, us)
        @test length(pairs) >= 50
        r = selfcheck(p64, [(hoststate(u, Float64), prop) for (u, prop) in pairs])
        @test r.finite && r.worst < 1.0e-8
        worst = maximum(pairs) do (u, prop)
            dH = energy_change(prob, u, prop)
            isfinite(dH) || return Inf
            abs(dH - energy_change(p64, hoststate(u, Float64), prop))
        end
        @test worst < 1.0e-3
    end
end

@testitem "lags in energies: link, angle and interfaces terms (D-399)" setup = [
    LagEnergySetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    # a chain of six cells in a zigzag (`order`: the chain's links; `ordered`: a chain or a
    # plain relationship); the third cell divides at MCS 2 (its daughter has no links);
    # `extra`: more statements
    function chain(body; ordered = true, divide = true, extra = ())
        m = Module()
        Core.eval(m, :(using PottsDynamics))
        name = Symbol(:LagChain, LagEnergySetup.NMODEL[] += 1)
        dv = divide ? (:(@divide cells(seg) when = (mcs == 2) && (id == 3)),) : ()
        return Core.eval(
            m, quote
                @potts_model $name begin
                    @kinds medium seg
                    @parameters k = 1.0
                    @variables y(cell) = 0.0
                    @relationship chain(cell, cell) ordered = $ordered
                    @lattice Lattice((40, 24); boundary = Closed(), neighborhood = Moore(1))
                    @before_mcs y ~ rand()
                    $(extra...)
                    $(dv...)
                    @energy begin
                        cells => (volume - 25)^2
                        contacts => 4.0
                        $(body.args...)
                    end
                    @sweep Metropolis(; temperature = 8.0)
                end
                $name(; name = :x)
            end
        )
    end
    function zigzag()
        σ = zeros(Int32, 40, 24)
        for c in 1:6
            x0, y0 = 2 + 5(c - 1), 6 + (iseven(c) ? 2 : 0)
            σ[x0:(x0 + 4), y0:(y0 + 4)] .= c
        end
        return σ
    end
    # the predecessor has the higher id on every link
    links = [(2, 1), (3, 2), (4, 3), (5, 4), (6, 5)]
    problem(sys; T = Float64) = PottsProblem(
        sys, [ownership => zigzag(), :chain => links], (0, 8); T, capacity = 12, seed = 2
    )
    link_body = quote
        links(chain) => k * (
            distance - 0.1 * lag(volume[a], 2) -
                0.1 * window_mean(volume[b], 3)
        )^2 / 10 +
            k * lag(y[a], 2) * lag(eccentricity[b], 2) * distance
    end
    angle_body = quote
        angles(chain) => k * (
            lag(eccentricity[pivot], 2) + window_mean(polar_moment[a], 3) / 100
        ) * curvature^2
    end
    # angle terms need a chain (`ordered = true`)
    for (what, body, ordered) in (
            ("links and angles", Expr(:block, link_body.args..., angle_body.args...), true),
            ("links", link_body, false),
        )
        @testset "$what, ordered = $ordered" begin
            prob = problem(chain(body; ordered))
            sol, us = late_states(prob; from = 3, divisions = 1)
            @test any(u -> total_energy(prob, u) != total_energy(prob, flat(u)), us)
            r = selfcheck(prob, copies(prob, us))
            @test r.finite && r.worst < 1.0e-8
        end
    end
    # `lag(y[a], 2)`: the mean of both orders on a plain relationship, `a` the predecessor
    # on a chain, as `y[a]` (D-398): with every ring at its current value, the lag model's
    # energy is the energy of the model that reads `y[a]`
    @testset "a lag in an uneven link term: the order of a and b" begin
        for ordered in (true, false)
            lagged = problem(
                chain(
                    quote
                        links(chain) => k * lag(y[a], 2) * distance
                    end; ordered, divide = false
                )
            )
            plain = problem(
                chain(
                    quote
                        links(chain) => k * y[a] * distance
                    end; ordered, divide = false
                )
            )
            swapped = problem(
                chain(
                    quote
                        links(chain) => k * lag(y[b], 2) * distance
                    end; ordered, divide = false
                )
            )
            _, us = late_states(lagged; from = 3, divisions = 0)
            for u in us
                @test total_energy(lagged, flat(u)) ≈ total_energy(plain, flat(u)) rtol =
                    1.0e-12
                # averaged: a and b read the same on a plain relationship, not on a chain
                same = isapprox(
                    total_energy(lagged, u), total_energy(swapped, u); rtol = 1.0e-12
                )
                @test same == !ordered
            end
        end
    end
    @testset "interfaces" begin
        prob = problem(
            chain(
                quote
                    interfaces(seg, seg) => -0.5 * common_surface_area *
                        lag(eccentricity[a], 2) * lag(eccentricity[b], 2) +
                        0.1 * common_surface_area * (lag(y[a], 2) + lag(y[b], 2))
                end; divide = false
            )
        )
        sol, us = late_states(prob; from = 3, divisions = 0)
        @test any(u -> total_energy(prob, u) != total_energy(prob, flat(u)), us)
        r = selfcheck(prob, copies(prob, us))
        @test r.finite && r.worst < 1.0e-8
    end
    @testset "links: a lag of a cell variable written on copy" begin
        # a link term may not read the bare `y`, which the copy writes (D-045); its lag
        # reads the ring, which the write does not change
        prob = problem(
            chain(
                quote
                    links(chain) => k * lag(y[a], 2) * distance
                end; extra = (:(@on_copy y[new] ~ y[old] + 1.0),)
            )
        )
        sol, us = late_states(prob; from = 3, divisions = 1)
        @test any(u -> total_energy(prob, u) != total_energy(prob, flat(u)), us)
        r = selfcheck(prob, copies(prob, us))
        @test r.finite && r.worst < 1.0e-8
    end
end

@testitem "lags in energies: the rings and the clock (D-399)" setup = [
    LagEnergySetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    body = quote
        cells(A) => λ * (volume - lag(volume, 2))^2
    end
    prob = lag_problem(lag_model(body))
    # a ring for each lagged quantity, at capacity, as deep as its largest lag; one clock
    @test size(ring(prob.u0, :volume)) == (64, 2)
    # before the run, a lag is the initial value
    @test all(k -> ring(prob.u0, :volume)[:, k] == prob.u0.cell.volume, 1:2)
    @test total_energy(prob) == total_energy(prob, flat(prob.u0))
    @test !hasproperty(prob.u0.history, Symbol("#surface"))
    @test !hasproperty(prob.u0.history, Symbol("#m1"))
    @test clock(prob.u0) == 0
    # the term from the saved states alone: H − H(every lag at its current value) is
    # Σ λ (V − V two boundaries back) over the live cells, a daughter's from its birth on
    # (at a saved boundary a lag of 1 is the value just pushed, the current one)
    sol, us = late_states(prob)
    m0 = 5
    for (j, u) in enumerate(us)
        m = m0 + j - 1
        vol = host(u.cell.volume)
        want = sum(
            0.5 * (vol[c] - oracle_lag(sol.u, :volume, c, m, 2))^2
                for c in findall(>(0), vol); init = 0.0
        )
        @test total_energy(prob, u) - total_energy(prob, flat(u)) ≈ want rtol = 1.0e-12
        @test want > 0 || j == 1
    end
    # (a) the clock is the phases' `mcs` at every MCS, also from `tspan[1] = 7`
    for tspan in ((0, 6), (7, 13))
        integ = init(remake(prob; tspan), SequentialCPM())
        @test clock(integ.state) == tspan[1]
        for _ in 1:6
            step!(integ)
            @test clock(integ.state) == integ.t
        end
    end
    # (b) a copy of the integrator carries the clock; `reinit!` restarts it; a saved state
    # carries it into `remake` and into the host's total energy
    integ = init(prob, SequentialCPM())
    foreach(_ -> step!(integ), 1:5)
    w = deepcopy(integ)
    @test clock(w.state) == clock(integ.state) == 5
    step!(w)
    @test clock(w.state) == 6 && clock(integ.state) == 5
    reinit!(integ)
    @test clock(integ.state) == integ.t == 0
    u = sol.u[8]
    @test clock(u) == sol.t[8]
    p2 = remake(prob; u0 = u)
    @test clock(p2.u0) == clock(u) && total_energy(p2) == total_energy(prob, u)
    # a lag only in updates: no clock, as before
    upd = lag_problem(
        lag_model(
            quote end; extra = (
                :(@variables lv(cell) = 0.0), :(@after_mcs lv ~ lag(volume, 1)),
            )
        )
    )
    @test !hasproperty(upd.u0.history, Symbol("#clock"))
    @test hasproperty(upd.u0.history, Symbol("#volume"))
end

@testitem "lags in energies: the rings of surface and the descriptors (D-399)" setup = [
    LagEnergySetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
    # H − H(every lag at its current value) from the saved states alone, as for `volume`
    # above: Σ a (x − x two boundaries back)² over the live cells, a daughter's from its
    # birth on. `eccentricity` reads the rings of `volume`, `m1` and `m2` (a moment column
    # has a row per moment), so a wrong row, a transposed index or a wrong ring source
    # shows here; `surface` has its own ring
    surf(u, lat, c) = Float64(host(u.cell.surface)[c])
    ecc(u, lat, c) = CorePotts.eccentricity(Float64, hoststate(u).cell, lat, c)
    σ3 = zeros(Int32, 16, 16, 16)
    σ3[3:6, 3:6, 3:6] .= 1
    σ3[10:13, 3:6, 3:6] .= 2
    σ3[3:6, 10:13, 10:13] .= 3
    σ3[10:13, 10:13, 3:6] .= 4
    hex = (; lattice = :(Lattice((32, 32); geometry = Hexagonal(), boundary = Closed())))
    cube = (;
        lattice = :(Lattice((16, 16, 16); boundary = Closed(), neighborhood = Moore(1))),
        target = 64,
    )
    for (what, a, x, f, kw, σ) in (
            ("surface", 0.5, :surface, surf, (;), blocks32()),
            ("eccentricity", 100.0, :eccentricity, ecc, (;), blocks32()),
            ("eccentricity, 3D", 100.0, :eccentricity, ecc, cube, σ3),
            ("eccentricity, hexagonal", 100.0, :eccentricity, ecc, hex, blocks32()),
        )
        @testset "$what" begin
            body = quote
                cells(A) => $a * ($x - lag($x, 2))^2
            end
            prob = lag_problem(lag_model(body; kw...); σ)
            lat = prob.lattice
            sol, us = late_states(prob)
            m0, daughters = 5, 0
            for (j, u) in enumerate(us)
                m = m0 + j - 1
                vol = host(u.cell.volume)
                live = findall(>(0), vol)
                daughters += count(c -> birth_index(sol.u, c, m) > 0, live)
                want = sum(
                    a * (
                        f(u, lat, c) - f(
                            sol.u[max(m - 1, birth_index(sol.u, c, m)) + 1], lat, c
                        )
                    )^2 for c in live; init = 0.0
                )
                @test isapprox(
                    total_energy(prob, u) - total_energy(prob, flat(u)), want;
                    rtol = 1.0e-9, atol = 1.0e-8
                )
                @test want > 0 || j == 1
            end
            @test daughters > 0
            r = selfcheck(prob, copies(prob, us; n = 100))
            @test r.finite && r.worst < 1.0e-8
        end
    end
end

@testitem "lags in energies: a cell made during the MCS (D-399)" setup = [
    LagEnergySetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    # the lifecycle before the sweep: every A cell divides at MCS 4, and the daughters'
    # volumes change in the sweep that follows, in the same MCS
    extra = (
        :(@variables lv(cell) = -1.0), :(@variables lv2(cell) = -1.0),
        :(@after_mcs lv ~ lag(volume, 1)), :(@after_mcs lv2 ~ lag(volume, 2)),
    )
    body = quote
        cells(A) => λ * (volume - lag(volume, 1))^2 + lag(u, 1) * volume
    end
    sys = lag_model(body; extra, order = (:lifecycle, :sweep), divide = :(mcs == 4))
    prob = lag_problem(sys; tspan = (0, 8))
    integ = init(prob, SequentialCPM())
    foreach(_ -> step!(integ), 1:4)
    gen0 = copy(integ.state.cell.generation)
    w = before_sweep(integ)
    st = w.state
    born = findall(c -> st.cell.generation[c] != gen0[c] && st.cell.volume[c] > 0, 1:64)
    @test length(born) >= 3
    # history contents: the fill wrote each newborn's value at birth into every slot and
    # marked it; the push has not run, so the birth stamp still differs
    filled, stamp = fill_stamp(st, :volume), born_stamp(st, :volume)
    for c in born
        @test all(==(st.cell.volume[c]), ring(st, :volume)[c, :])
        @test all(==(st.cell.u[c]), st.history.u[c, :])
        @test filled[c] == st.cell.generation[c] != stamp[c]
    end
    # the copies of the sweep after the birth that touch a newborn: exact
    us = [st]
    pairs = filter(((_, p),) -> p.old in born || p.new in born, copies(prob, us; n = 3000))
    @test length(pairs) >= 50
    r = selfcheck(prob, pairs)
    @test r.finite && r.worst < 1.0e-8
    # control: a newborn that reads its current value (the rule before D-399) is not exact
    bad = deepcopy(st)
    foreach(c -> fill_stamp(bad, :volume)[c] -= 1, born)
    @test selfcheck(prob, [(bad, p) for (_, p) in pairs]).worst > 0.1
    # the rest of the MCS: the updates after the sweep read the value at birth; at the
    # boundary the push writes the boundary value into every slot
    step!(integ)
    s1 = integ.state
    @test s1.cell.generation[born] == st.cell.generation[born]
    @test s1.cell.lv[born] == st.cell.volume[born]
    @test s1.cell.lv2[born] == st.cell.volume[born]
    @test any(c -> s1.cell.volume[c] != st.cell.volume[c], born)
    for c in born
        @test all(==(s1.cell.volume[c]), ring(s1, :volume)[c, :])
        @test born_stamp(s1, :volume)[c] == s1.cell.generation[c]
    end
    # one MCS later: lags 1 and 2 both read the first boundary, as before D-399
    v4 = s1.cell.volume[born]
    step!(integ)
    @test integ.state.cell.lv[born] == v4 && integ.state.cell.lv2[born] == v4
end

@testitem "lags of a new cell inside `divide!` and `@create` (D-399)" setup = [
    LagEnergySetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    # Inside `divide!` and an `@create` `init!`, a new cell's lags read its current value
    # (its free slot's ring holds zeros); its birth value is fixed when the phase that made
    # it ends. A change to this window shows here.
    sys = let m = Module()
        Core.eval(m, :(using PottsDynamics))
        Core.eval(
            m, quote
                @potts_model LagNewInPhase begin
                    @kinds medium A B
                    @variables wv(cell) = -1.0
                    @lattice Lattice((32, 32); boundary = Closed(), neighborhood = Moore(1))
                    @energy begin
                        cells(A, B) => (volume - 25)^2
                        contacts => 4.0 * (kind != neighbor_kind)
                    end
                    @divide cells(A) when = mcs == 3, along = RandomPlane(),
                        wv => ifelse(daughter == 2, lag(volume, 1), -1.0)
                    @create B when = mcs == 3, at = Sphere((28.0, 4.0), 2.5),
                        wv => lag(volume, 1)
                    @sweep Metropolis(; temperature = 6.0)
                end
                LagNewInPhase(; name = :x)
            end
        )
    end
    σ = zeros(Int32, 32, 32)
    σ[4:8, 4:8] .= 1
    σ[14:18, 20:24] .= 2
    prob = PottsProblem(
        sys, [ownership => σ, kind => [:A, :A]], (0, 4); capacity = 16, seed = 1
    )
    sol = solve(prob, SequentialCPM(); saveat = 1)
    @test sol.stats.lifecycle.divisions == 2 && sol.stats.lifecycle.creations == 1
    u3, u4 = sol.u[4], sol.u[5]
    new = findall(c -> u4.cell.volume[c] > 0 && u3.cell.volume[c] == 0, 1:16)
    @test length(new) == 3
    # the default order: nothing moves after the lifecycle, so the value at the boundary is
    # the value the rule read (the slot's ring held 0)
    for c in new
        @test u4.cell.wv[c] == u4.cell.volume[c] > 0
        @test ring(u3, :volume)[c, 1] == 0
    end
end

@testitem "lags in energies: what stays refused (D-399)" setup = [
    LagEnergySetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    # quantities without a history
    for (body, token) in (
            (
                quote
                    cells(A) => lag(kind, 1) * volume
                end, "`kind` has none",
            ),
            (
                quote
                    cells(A) => lag(euler, 1) * volume
                end, "`euler` has none",
            ),
            (
                quote
                    cells(A) => lag(integral(1.0), 1) * volume
                end, "integral",
            ),
        )
        @test says(lag_refusal(body), token)
    end
    # `window_mean(x, n)` includes the current `x`, which a contact term cannot read when a
    # copy changes it
    @test says(
        lag_refusal(
            quote
                contacts => 0.01 * window_mean(volume[owner], 2)
            end
        ), "`volume` changes with the copy", "contact term"
    )
    # a reference
    e = lag_refusal(
        quote end; extra = (
            :(@variables r(cell)::CellRef), :(@variables q(cell) = 0.0),
            :(@after_mcs q ~ lag(volume[r], 2)),
        )
    )
    @test says(e, "reference")
    # a read at a cell that a value names, not one of the term's cells: no ring addresses it
    for body in (
            quote
                cells(A) => lag(volume[3], 1) * volume
            end,
            quote
                cells(A) => lag(u[3], 2) * volume
            end,
        )
        @test says(lag_refusal(body), "[3]`, read at a cell that a value names")
    end
    e = lag_refusal(
        quote end; extra = (
            :(@variables q(cell) = 0.0), :(@after_mcs q ~ lag(volume[2], 1)),
        )
    )
    @test says(e, "`volume[2]`, read at a cell that a value names")
    # also through `Pre` (`Pre(u[3])` is `value_at(Pre(u), 3)`)
    e = lag_refusal(
        quote end; extra = (
            :(@variables q(cell) = 0.0), :(@after_mcs q ~ lag(Pre(u[3]), 1)),
        )
    )
    @test says(e, "`u[3]`, read at a cell that a value names")
    # also a discrete component's Bool node (`grn.gA[3]` is `value_at(_nonzero(gA), 3)`)
    kd = PottsDynamics.ModelingToolkitBase.ShiftIndex(PottsDynamics.t, 0)
    PottsDynamics.ModelingToolkitBase.@variables gA(PottsDynamics.t)::Bool = false
    grn = PottsDynamics.ModelingToolkitBase.System(
        [gA(kd) ~ !gA(kd - 1)], PottsDynamics.t; name = :grn
    )
    e = lag_refusal(
        quote
            cells(A) => lag(grn.gA[3], 2) * volume
        end; extra = (:(@components cells(A) grn = $grn),)
    )
    @test says(e, "[3]`, read at a cell that a value names")
    # copy-scope expressions: no lag, with the reason
    e = lag_refusal(
        quote end; extra = (
            :(@variables n(model) = 0.0), :(@drive copy => lag(n, 1)),
        )
    )
    @test says(e, "`lag(x, k)`", "copy")
end

@testitem "`Pre(u[e])` at a cell that a value names: the guarded slot read" setup = [
    LagEnergySetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    # `Pre(u[e])` arrives as `value_at(Pre(u), e)`. With `e` a value, not a cell of the
    # term, it reads the stored slot that `e` names (`_slot_read`), as `u[e]` does: 0 for a
    # value that names no cell (no whole number, or past the capacity), never `u[e]` read
    # unguarded
    code(rhs) = string(
        PottsDynamics.generated_code(
            mtkcompile(
                lag_model(
                    quote end; extra = (
                        :(@variables v(cell) = -1.0), :(@after_mcs v ~ $rhs),
                    )
                )
            ); T = Float64
        )
    )
    slots(rhs) = count("_slot_read", code(rhs))
    @test slots(:(Pre(u[max(id - 1, 1)]))) == slots(:(u[max(id - 1, 1)])) > 0
    # `id / 2` names a slot for an even id and no cell for an odd one (0)
    extra = (
        :(@variables v(cell) = -1.0), :(@variables w(cell) = -1.0),
        :(@after_mcs v ~ Pre(u[id / 2])), :(@after_mcs w ~ u[id / 2]),
    )
    prob = lag_problem(lag_model(quote end; extra); tspan = (0, 3))
    sol = solve(prob, SequentialCPM(); saveat = 1)
    @test Symbol(sol.retcode) === :Success
    st = sol.u[end]
    live = findall(>(0), st.cell.volume)
    @test st.cell.v[live] == st.cell.w[live]
    @test all(c -> isodd(c) == (st.cell.w[c] == 0), live)
end

@testitem "lags in energies: zero allocations in a warm step (D-399)" setup = [
    LagEnergySetup,
] tags = [:potts, :symbolic] begin
    include(joinpath(@__DIR__, "shared", "call_allocs.jl"))
    using PottsDynamics
    body = quote
        cells(A) => λ * (volume - lag(volume, 1))^2 +
            2.0 * lag(eccentricity, 2) * volume +
            lag(u, 1) * volume
        contacts => 0.2 * (lag(s, 1) + lag(neighbor(s), 2))
    end
    # no division happens, but the model can divide, so it has the fill phases. Capacity 8:
    # the lifecycle's own launches over many slots allocate on several threads (as in the
    # division tests, which use a capacity of 2n)
    prob = lag_problem(lag_model(body; divide = :(mcs < 0)); tspan = (0, 40), capacity = 8)
    @test occursin("HistoryFill", string(typeof(prob.f.phases)))
    kw = (; save_start = false, save_end = false, save_everystep = false)
    for alg in (SequentialCPM(), CheckerboardCPM())
        # a first integrator compiles every path
        w = init(prob, alg; kw...)
        foreach(_ -> step!(w), 1:4)
        integ = init(prob, alg; kw...)
        bytes = [call_allocated(step!, integ) for _ in 1:4]
        Base.JLOptions().check_bounds == 1 || @test bytes == zeros(Int, 4)
    end
end

@testitem "lags in energies on the device: exact ΔH bookkeeping (D-399)" setup = [
    LagEnergySetup,
] tags = [:potts, :gpu, :device] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
    backend = PottsDevices.device_backend()
    # no division: between two boundaries the energy changes by the sweep's copies and by
    # the push. The state at boundary m with the rings (and clock) of boundary m − 1 is the
    # state right before the push, so the sweep's change is H(that) − H(boundary m − 1):
    # the energy reads no current `u` or `s`, which the updates before the sweep draw
    body = quote
        cells(A) => λ * (volume - lag(volume, 1))^2 +
            2.0 * lag(eccentricity, 2) * volume +
            lag(u, 1) * volume
        contacts => 0.5 * (lag(u[owner], 1) + lag(u[neighbor_owner], 1)) +
            0.2 * (lag(s, 1) + lag(neighbor(s), 2))
    end
    sys = lag_model(body; divide = :(mcs < 0))
    hostp = lag_problem(sys; tspan = (0, 12))
    dev = lag_problem(sys; T = Float32, tspan = (0, 12))
    dev = remake(dev; track = (:energy_change,))
    prepush(now, prev) = CorePotts.CPMState(
        now.ownership, now.cell, now.site, now.model, prev.history
    )
    ens = solve(
        EnsembleProblem(dev; prob_func = (q, ctx) -> remake(q; seed = ctx.sim_id)),
        CheckerboardCPM(; region = 3); backend, trajectories = 3, saveat = 1
    )
    for (seed, sol) in enumerate(ens.u)
        @test Symbol(sol.retcode) === :Success
        us = sol.u
        dH = sum(
            total_energy(hostp, prepush(us[m + 1], us[m])) - total_energy(hostp, us[m])
                for m in 1:(length(us) - 1)
        )
        rel = (sol.stats.accepted_energy_change - dH) / abs(dH)
        @info "lags in energies on the device: the energy bookkeeping" seed dH rel
        # measured on ROCm (2026-12-15): rel 5.6e-7 and 5.5e-8, |dH| 40.6 (seed 1); the
        # Float32 sum of the accepted changes over 12 MCS (`track`) sets the tolerance
        @test abs(dH) > 10
        @test abs(rel) <= 1.0e-5
    end
end

@testitem "lags in energies on the device: a cell made during the MCS (D-399)" setup = [
    LagEnergySetup,
] tags = [:potts, :gpu, :device] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
    backend = PottsDevices.device_backend()
    # every A cell divides at MCS 4, before the sweep (`@schedule lifecycle, sweep`): the
    # fill writes each daughter's value at birth into every slot of its rings on the
    # device, and the sweep's copies around the daughters read it. The energy reads no
    # current `u` or `s` (the updates before the lifecycle draw them)
    body = quote
        cells(A) => λ * (volume - lag(volume, 1))^2 +
            2.0 * lag(eccentricity, 2) * volume +
            lag(u, 1) * volume
        contacts => 0.5 * (lag(u[owner], 1) + lag(u[neighbor_owner], 1))
    end
    sys = lag_model(body; order = (:lifecycle, :sweep), divide = :(mcs == 4))
    hostp = lag_problem(sys; tspan = (0, 8))
    dev = remake(lag_problem(sys; T = Float32, tspan = (0, 8)); track = (:energy_change,))
    prepush(now, prev) = CorePotts.CPMState(
        now.ownership, now.cell, now.site, now.model, prev.history
    )
    for seed in 1:2
        integ = init(remake(dev; seed), CheckerboardCPM(; region = 3); backend)
        foreach(_ -> step!(integ), 1:4)
        gen0 = host(integ.state.cell.generation)
        # the state after the lifecycle and its fill, before the sweep
        w = hoststate(before_sweep(integ).state)
        born = findall(c -> w.cell.generation[c] != gen0[c] && w.cell.volume[c] > 0, 1:64)
        @test length(born) >= 3
        for c in born
            @test all(==(w.cell.volume[c]), ring(w, :volume)[c, :])
            for n in (:m1, :m2)
                r = ring(w, n)
                @test all(k -> r[:, c, k] == getfield(w.cell, n)[:, c], axes(r, 3))
            end
            @test all(==(w.cell.u[c]), w.history.u[c, :])
            g = w.cell.generation[c]
            @test fill_stamp(w, :volume)[c] == g != born_stamp(w, :volume)[c]
        end
        # the sweep's energy change: the state after it with the rings before the push,
        # less the state before it, against the accepted copies' sum
        before = integ.stats.accepted_energy_change
        step!(integ)
        after_sweep = prepush(hoststate(integ.state), w)
        dH = total_energy(hostp, after_sweep) - total_energy(hostp, w)
        acc = integ.stats.accepted_energy_change - before
        rel = (acc - dH) / abs(dH)
        @info "lags in energies on the device: the MCS of the divisions" seed dH acc rel
        # measured on ROCm (2026-12-15): rel 2.1e-8 (|dH| 610.1, seed 1) and 4.8e-10
        # (|dH| 325.8, seed 2), the Float32 sum of the accepted changes in one MCS. 1e-5
        # is about 500 times the worst of the two seeds: room for another device's
        # order of summation
        @test abs(dH) > 1
        @test abs(rel) <= 1.0e-5
    end
end
