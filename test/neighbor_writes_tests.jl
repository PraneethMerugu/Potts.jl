# `@on_copy` neighbor writes (D-051 Q7, ROADMAP W3.2 G8): `(x[n] ~ … for n in R(target) if
# …)` writes a site variable at the target's neighbors. Checked per copy against a Julia
# oracle, over whole runs on `SequentialCPM` and `CheckerboardCPM` (the 08b nutrient
# shift conserves the total), with negative controls and the refusals. Eq 6 of 08b (the
# averaging operator, an `@after_mcs` site update) is checked against the operator as
# printed, on closed and periodic lattices, permeable and impermeable.

@testsetup module NeighborWritesSetup
using PottsDynamics, Test, StableRNGs
using PottsDynamics: CorePotts
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))

const NW_PERIODIC = :(Lattice((24, 24); boundary = Periodic(), neighborhood = Moore(1)))
const NW_CLOSED = :(Lattice((24, 24); boundary = Closed(), neighborhood = Moore(1)))

# The 08b shift (p.287): when a copy lands on a site, its nutrient goes in equal parts to
# the empty sites around it (none: it stays). `div` is the divisor's offset: 0 conserves,
# 1 (the negative control) loses a part. `R`: the relation of the empty sites.
function nw_shift(div = 0; R = :(Moore(1)))
    return quote
        (
            O2[n] += O2[target] / (max(count(owner[m] == 0 for m in $R(target)), 1) + $div)
                for n in $R(target) if owner[n] == 0
        )
        O2[target] ~ ifelse(count(owner[m] == 0 for m in $R(target)) > 0, 0.0, O2[target])
    end
end

"""A compiled model with the on-copy block `oncopy` (and `extra` sections)."""
function nw_system(
        oncopy; lattice = NW_PERIODIC, extra = :(),
        energy = :(cells(A) => 2.0 * (volume - 12)^2)
    )
    m = Module()
    Core.eval(m, :(using PottsDynamics))
    return mtkcompile(
        Core.eval(
            m, quote
                @potts_model NW begin
                    @kinds medium A
                    @variables begin
                        O2(site) = 0.0
                        cue(site) = 0.0
                        tag(cell) = 0.0
                    end
                    @lattice $lattice
                    @energy $energy
                    $extra
                    @on_copy $oncopy
                    @sweep Metropolis(; temperature = 4.0)
                end
                NW(; name = :p)
            end
        )
    )
end

function nw_state(rng; dims = (24, 24))
    σ = zeros(Int32, dims)
    σ[4:7, 4:7] .= 1
    σ[14:17, 5:8] .= 2
    σ[1:4, 15:18] .= 3                     # at the edge of a closed lattice
    return [ownership => σ, kind => [:A, :A, :A], :O2 => rand(rng, dims...)]
end

# 4 × 4 cells every 12 sites of an L × L lattice
function nw_tiled_state(rng, L)
    σ = zeros(Int32, L, L)
    for (i, c) in enumerate(CartesianIndices((4:12:(L - 4), 4:12:(L - 4))))
        σ[c[1]:(c[1] + 3), c[2]:(c[2] + 3)] .= i
    end
    return [ownership => σ, kind => fill(:A, maximum(σ)), :O2 => rand(rng, L, L)]
end

# The neighbors of site `t` inside the lattice, over the offsets of `rel`
function nw_neighbors(lat, rel, t)
    x = CorePotts.coordinates(lat, t)
    out = Int[]
    for o in rel.offsets
        ins, y = CorePotts.shift(lat, x, o)
        ins && push!(out, CorePotts.linear_index(lat, y))
    end
    return out
end

# The 08b shift by hand, on `O2` after the ownership write `σ`
function nw_oracle!(O2, σ, lat, rel, t)
    ns = nw_neighbors(lat, rel, t)
    free = filter(n -> σ[n] == 0, ns)
    for n in free
        O2[n] += O2[t] / max(length(free), 1)
    end
    isempty(free) || (O2[t] = 0.0)
    return O2
end

# copies of the states along a run: (state, proposal) with the ownership not yet written
function nw_proposals(prob; n = 300, rng = StableRNG(3))
    sol = solve(
        remake(prob; tspan = (0, 10)), SequentialCPM(; proposal = Moore(1));
        saveat = [0, 5, 10]
    )
    lat = prob.lattice
    moore = CorePotts.relation(Moore(1), lat)
    out = Tuple{Any, Any}[]
    for u in sol.u, _ in 1:n
        t = rand(rng, 1:length(u.ownership))
        x = CorePotts.coordinates(lat, t)
        d = rand(rng, 1:length(moore))
        ins, y = CorePotts.shift(lat, x, moore.offsets[d])
        ins || continue
        s = CorePotts.linear_index(lat, y)
        u.ownership[t] == u.ownership[s] && continue
        push!(out, (u, CorePotts.Proposal(t, s, x, d, u.ownership[t], u.ownership[s])))
    end
    return out
end

function nw_ctx(prob)
    return (;
        lattice = prob.lattice, contact = prob.contact, prob.relations...,
        (prob.spacing === nothing ? (;) : (; spacing = prob.spacing))...,
    )
end

"""The error `f()` throws, unwrapping `LoadError`s."""
function nw_error(f)
    try
        f()
    catch e
        while e isa LoadError
            e = e.error
        end
        return e
    end
    return nothing
end

# Eq 6 of 08b as printed: every site (permeable) or every empty site (impermeable) takes
# `D/|I|` times the sum over `I`, its in-lattice Moore neighbors and itself (impermeable:
# the empty ones), all from the values before the step
function nw_eq6(N, σ, lat, D, impermeable)
    rel = CorePotts.relation(Moore(1; include_self = true), lat)
    out = copy(N)
    for i in eachindex(N)
        impermeable && σ[i] != 0 && continue
        I = filter(j -> !impermeable || σ[j] == 0, nw_neighbors(lat, rel, i))
        out[i] = isempty(I) ? N[i] : D / length(I) * sum(N[j] for j in I)
    end
    return out
end
# the same in place (sites in order, each reading the values already written): the
# negative control of the synchronous read
function nw_eq6_inplace(N, σ, lat, D, impermeable)
    rel = CorePotts.relation(Moore(1; include_self = true), lat)
    out = copy(N)
    for i in eachindex(N)
        impermeable && σ[i] != 0 && continue
        I = filter(j -> !impermeable || σ[j] == 0, nw_neighbors(lat, rel, i))
        out[i] = isempty(I) ? out[i] : D / length(I) * sum(out[j] for j in I)
    end
    return out
end

function nw_eq6_system(; lattice, D, impermeable)
    m = Module()
    Core.eval(m, :(using PottsDynamics))
    rhs = if impermeable
        :(
            ifelse(
                owner == 0,
                $D * mean(Pre(N[j]) for j in Moore(1; include_self = true)(site) if owner[j] == 0),
                Pre(N)
            )
        )
    else
        :($D * mean(Pre(N[j]) for j in Moore(1; include_self = true)(site)))
    end
    return mtkcompile(
        Core.eval(
            m, quote
                @potts_model Eq6 begin
                    @kinds medium A
                    @variables begin
                        N(site) = 0.0
                    end
                    @lattice $lattice
                    @energy cells(A) => 2.0 * (volume - 12)^2
                    @after_mcs N ~ $rhs
                    @sweep Metropolis(; temperature = 4.0)
                end
                Eq6(; name = :p)
            end
        )
    )
end
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "neighbor writes: syntax, updates and footprint" setup = [NeighborWritesSetup] tags = [
    :potts, :neighbor_writes,
] begin
    @testset "neighbor writes: syntax, updates and footprint" begin
        sys = nw_system(nw_shift())
        us = PottsDynamics.updates(sys)
        @test length(us) == 2
        @test all(u -> u.phase === :on_copy && u.scope === :site, us)
        @test occursin("gather", string(us[1].eq.lhs))
        prob = PottsProblem(sys, nw_state(StableRNG(1)), (0, 1))
        # the relation's radius is the write distance; the shift reads at radius 1
        @test prob.f.footprint.write == 1 && prob.f.footprint.read == 1
        @test init(prob, CheckerboardCPM()).cache.reach == 2
        # a written-only VonNeumann(2) shell writes 2 away; a fold anchored at the written
        # site `n` reads 2 + 1 from the target
        far = nw_system(:((cue[n] ~ 1.0 for n in VonNeumann(2)(target))))
        farprob = PottsProblem(far, nw_state(StableRNG(1)), (0, 1))
        # the lhs `x[gather(n, target, …)]` is itself a read over `R`, so a PottsDynamics
        # footprint already has read ≥ write; `CorePotts.reach` (a written site counts as
        # read) is defense in depth here and the safeguard for a hand-written
        # `CorePotts.Footprint` (lib/CorePotts/test/neighbor_writes_tests.jl). A spacing of
        # 2 + 2 keeps two work items' write balls apart.
        @test farprob.f.footprint.write == 2 && farprob.f.footprint.read == 2
        @test init(farprob, CheckerboardCPM()).cache.reach == 4
        beyond = nw_system(
            :((cue[n] ~ count(owner[m] == 0 for m in Moore(1)(n)) for n in Moore(1)(target)))
        )
        fp = PottsProblem(beyond, nw_state(StableRNG(1)), (0, 1)).f.footprint
        @test fp.write == 1 && fp.read == 2
        # the shell and a named relation write too
        @test PottsProblem(
            nw_system(:((cue[n] ~ 1.0 for n in shell(target)))), nw_state(StableRNG(1)),
            (0, 1)
        ).f.footprint.write == 1
        named = nw_system(
            :((cue[n] ~ 1.0 for n in ring(target)));
            extra = :(@neighborhoods ring = VonNeumann(1))
        )
        @test PottsProblem(named, nw_state(StableRNG(1)), (0, 1)).f.footprint.write == 1
        # without a neighbor write nothing is written away from the target
        plain = nw_system(:(O2[target] ~ 0.0))
        @test PottsProblem(plain, nw_state(StableRNG(1)), (0, 1)).f.footprint.write == 0
    end
end

@testitem "neighbor writes: each copy matches a Julia oracle" setup = [NeighborWritesSetup] tags = [
    :potts, :neighbor_writes,
] begin
    @testset "neighbor writes per copy: $bname" for (bname, lattice) in (
            ("periodic", NW_PERIODIC), ("closed", NW_CLOSED),
        )
        sys = nw_system(nw_shift(); lattice)
        prob = PottsProblem(sys, nw_state(StableRNG(2)), (0, 10))
        ctx = nw_ctx(prob)
        lat = prob.lattice
        moore = CorePotts.relation(Moore(1), lat)
        worst, edges, shifted = 0.0, 0, 0
        for (u, prop) in nw_proposals(prob)
            a = deepcopy(u)
            a.ownership[prop.target] = prop.new
            want = nw_oracle!(copy(a.site.O2), a.ownership, lat, moore, prop.target)
            prob.f.commit!(a, prob.p, prop, ctx)
            worst = max(worst, maximum(abs, a.site.O2 .- want))
            shifted += a.site.O2[prop.target] == 0
            edges += length(nw_neighbors(lat, moore, prop.target)) < 8
        end
        @test worst < 1.0e-12
        @test shifted > 50
        lattice === NW_CLOSED && @test edges > 0          # copies at the edge were met
    end
end

@testitem "neighbor writes: whole runs conserve the shifted total" setup = [
    NeighborWritesSetup,
] tags = [:potts, :neighbor_writes] begin
    @testset "neighbor writes conserve the total: $name, $bname" for (name, T, alg, tol, R) in (
                ("sequential", Float64, SequentialCPM(), 1.0e-12, :(Moore(1))),
                ("checkerboard", Float64, CheckerboardCPM(), 1.0e-12, :(Moore(1))),
                (
                    "checkerboard parts = 2", Float64, CheckerboardCPM(; parts = 2),
                    1.0e-12, :(Moore(1)),
                ),
                ("checkerboard Float32", Float32, CheckerboardCPM(), 1.0e-5, :(Moore(1))),
                # a write past the energy's read (VonNeumann(2): 2 > 1); the lhs read over
                # `R` gives read = write = 2, so `CorePotts.reach` does not change this case
                (
                    "checkerboard VonNeumann(2)", Float64, CheckerboardCPM(), 1.0e-12,
                    :(VonNeumann(2)),
                ),
            ),
            (bname, lattice) in (("periodic", NW_PERIODIC), ("closed", NW_CLOSED))

        sys = nw_system(nw_shift(; R); lattice)
        prob = PottsProblem(sys, nw_state(StableRNG(3)), (0, 30); T)
        sol = solve(prob, alg)
        u0, u = sol.u[1], sol.u[end]
        @test sol.stats.accepted > 200
        @test sum(Float64, u.site.O2) ≈ sum(Float64, u0.site.O2) rtol = tol
        @test u.site.O2 != u0.site.O2
        # negative control: a divisor one too large loses mass
        badprob = PottsProblem(
            nw_system(nw_shift(1; R); lattice), nw_state(StableRNG(3)), (0, 30); T
        )
        bad = solve(badprob, alg)
        @test sum(Float64, bad.u[end].site.O2) < 0.999 * sum(Float64, u0.site.O2)
    end
end

# D-332 tier 2 on a minimal case: the shift moves O2 off the copied sites, and a drive
# toward higher O2 couples it back into the copies. The observable is the fraction of O2 on
# cell sites after 10 MCS; seeds are disjoint between arms.
@testitem "neighbor writes: checkerboard kinetics match sequential (tier 2)" setup = [
    NeighborWritesSetup,
] tags = [:potts, :neighbor_writes] begin
    using Statistics: mean
    lattice = :(Lattice((40, 40); boundary = Periodic(), neighborhood = Moore(1)))
    energy = :(
        begin
            cells(A) => 2.0 * (volume - 16)^2
            contacts => 4.0 * (owner != neighbor_owner)
        end
    )
    extra = :(@drive copy => -6.0 * (O2[target] - O2[source]))
    # negative control, a known bias: the target keeps half its O2 and the neighbors share
    # the other half
    R1 = :(Moore(1))
    half = quote
        (
            O2[n] += O2[target] / (2 * max(count(owner[m] == 0 for m in $R1(target)), 1))
                for n in $R1(target) if owner[n] == 0
        )
        O2[target] ~ ifelse(
            count(owner[m] == 0 for m in $R1(target)) > 0, O2[target] / 2, O2[target]
        )
    end
    function state(rng)
        σ = zeros(Int32, 40, 40)
        for (i, c) in enumerate(CartesianIndices((3:10:36, 3:10:36)))
            σ[c[1]:(c[1] + 3), c[2]:(c[2] + 3)] .= i
        end
        return [ownership => σ, kind => fill(:A, 16), :O2 => rand(rng, 40, 40)]
    end
    function arm(oncopy, alg, seeds)
        sys = nw_system(oncopy; lattice, energy, extra)
        return mean(seeds) do s
            prob = PottsProblem(sys, state(StableRNG(1000 + s)), (0, 10))
            u = solve(prob, alg; seed = s, save_everystep = false).u[end]
            sum(u.site.O2[u.ownership .> 0]) / sum(u.site.O2)
        end
    end
    @testset "tier 2: O2 on cell sites, CheckerboardCPM against SequentialCPM" begin
        seq = arm(nw_shift(), SequentialCPM(), 1:64)
        effect = arm(:(cue[target] ~ 0.0), SequentialCPM(), 65:128) - seq
        @test effect > 0.05                     # the shift's own effect (about 0.076)
        # positive control: SequentialCPM on other seeds
        @test abs(arm(nw_shift(), SequentialCPM(), 129:192) - seq) <= 0.2 * effect
        @test abs(arm(nw_shift(), CheckerboardCPM(), 193:256) - seq) <= 0.2 * effect
        @test abs(arm(nw_shift(), CheckerboardCPM(; parts = 2), 257:320) - seq) <=
            0.2 * effect
        # negative control: the half shift misses by about half the effect
        @test abs(arm(half, CheckerboardCPM(), 321:384) - seq) > 0.2 * effect
    end
end

@testitem "neighbor writes: refusals" setup = [NeighborWritesSetup] tags = [
    :potts, :neighbor_writes,
] begin
    @testset "neighbor writes: refusals" begin
        refused(ex; kw...) = nw_error(() -> nw_system(ex; kw...))
        # one identifying token per refusal (D-292)
        function says(e, word)
            return e isa Union{ArgumentError, PottsDynamics.PottsCompileError} &&
                occursin(word, sprint(showerror, e))
        end
        # a cell variable
        @test says(
            refused(:((tag[n] ~ 1.0 for n in Moore(1)(target)))), "is a cell variable"
        )
        # anchored at the source
        @test says(refused(:((cue[n] ~ 1.0 for n in Moore(1)(source)))), "R(target)")
        # the relation holds the target
        @test says(
            refused(:((cue[n] ~ 1.0 for n in Moore(1; include_self = true)(target)))),
            "include_self"
        )
        # two neighbor writes of one variable
        @test says(
            refused(
                quote
                    (cue[n] ~ 1.0 for n in Moore(1)(target))
                    (cue[n] ~ 2.0 for n in VonNeumann(2)(target))
                end
            ), "already has a neighbor write"
        )
        # the same relation twice: the one-writer rule
        @test says(
            refused(
                quote
                    (cue[n] ~ 1.0 for n in Moore(1)(target))
                    (cue[n] ~ 2.0 for n in Moore(1)(target) if owner[n] == 0)
                end
            ), "is already written @on_copy"
        )
        # a write at the source besides
        @test says(
            refused(
                quote
                    (cue[n] ~ 1.0 for n in Moore(1)(target))
                    cue[source] ~ 0.0
                end
            ), "at the target only"
        )
        # a read of a neighbor-written variable at another neighbor
        @test says(
            refused(:((O2[n] ~ sum(O2[m] for m in Moore(1)(target)) for n in Moore(1)(target)))),
            "which a neighbor write sets"
        )
        @test says(
            refused(
                quote
                    (O2[n] ~ cue[n] + 1 for n in Moore(1)(target))
                    (cue[n] ~ O2[n] for n in Moore(1)(target))
                end
            ), "which a neighbor write sets"
        )
        # in the filter too
        @test says(
            refused(
                :(
                    (
                        O2[n] ~ 1.0 for n in Moore(1)(target)
                            if any(O2[m] > 0 for m in Moore(1)(n))
                    )
                )
            ),
            "which a neighbor write sets"
        )
        # an energy that reads the variable
        @test says(
            refused(
                :((cue[n] ~ 1.0 for n in Moore(1)(target)));
                energy = :(sites => 0.1 * cue)
            ), "ΔH does not apply neighbor writes"
        )
        # a relation that aliases on a periodic axis shorter than 2w + 1 (here 4 < 5)
        thin = :(Lattice((4, 24); boundary = Periodic(), neighborhood = Moore(1)))
        @test says(refused(nw_shift(; R = :(VonNeumann(2))); lattice = thin), "alias")
        # other phases
        @test says(
            refused(
                :(O2[target] ~ 0.0);
                extra = :(@after_mcs (cue[n] ~ 1.0 for n in Moore(1)(site)))
            ), "use it in @on_copy"
        )
        # what is still fine: own reads at `n`, reads at the target, a target write
        sys = nw_system(
            quote
                (O2[n] += O2[target] / 8 + cue[n] for n in Moore(1)(target))
                O2[target] ~ 0.0
            end
        )
        @test sys isa PottsDynamics.CompiledPottsSystem
    end
end

@testitem "neighbor writes: warm steps allocate nothing" setup = [NeighborWritesSetup] tags = [
    :potts, :qa, :neighbor_writes,
] begin
    include(joinpath(@__DIR__, "shared", "call_allocs.jl"))
    using JET: @test_opt
    warm(integ) = (step!(integ); call_allocated(step!, integ))
    @testset "neighbor writes: warm steps allocate nothing ($alg, $T)" for alg in (
                SequentialCPM(), CheckerboardCPM(),
            ),
            T in (Float64, Float32)

        prob = PottsProblem(nw_system(nw_shift()), nw_state(StableRNG(4)), (0, 100); T)
        integ = init(prob, alg; save_start = false, save_end = false, save_everystep = false)
        @test minimum(warm(integ) for _ in 1:5) == 0
        @test_opt target_modules = (CorePotts, PottsDynamics) step!(integ)
    end
end

@testitem "neighbor writes on the device (Float32)" setup = [NeighborWritesSetup] tags = [
    :potts, :gpu, :device, :neighbor_writes,
] begin
    backend = PottsDevices.device_backend()
    # VonNeumann(2): a write past the energy's read, which the written sites widen
    @testset "neighbor writes on the device (Float32, $R)" for R in (
            :(Moore(1)), :(VonNeumann(2)),
        )
        lattice = :(Lattice((128, 128); boundary = Closed(), neighborhood = Moore(1)))
        sys = nw_system(nw_shift(; R); lattice)
        op = nw_tiled_state(StableRNG(5), 128)
        prob = PottsProblem(sys, op, (0, 10); T = Float32)
        sol = solve(prob, CheckerboardCPM(); backend)
        u0, u = sol.u[1], sol.u[end]
        O2 = Array(u.site.O2)
        @test eltype(O2) === Float32
        @test sol.stats.accepted > 1000
        @test sum(Float64, O2) ≈ sum(Float64, Array(u0.site.O2)) rtol = 1.0e-4
        @test O2 != Array(u0.site.O2)
        bad = solve(
            PottsProblem(nw_system(nw_shift(1; R); lattice), op, (0, 10); T = Float32),
            CheckerboardCPM(); backend
        ).u[end]
        @test sum(Float64, Array(bad.site.O2)) < 0.999 * sum(Float64, Array(u0.site.O2))
    end
end

@testitem "neighbor writes: the threaded checkerboard conserves the total" setup = [
    NeighborWritesSetup,
] tags = [:multithreaded] begin
    Threads.nthreads() >= 4 ||
        error("This testitem requires at least 4 Julia threads \
            (got $(Threads.nthreads())); run GROUP=Multithreaded with `julia -t 4`")
    @testset "neighbor writes: the threaded checkerboard conserves the total ($alg, $R)" for alg in (
                CheckerboardCPM(), CheckerboardCPM(; parts = 2),
            ),
            R in (:(Moore(1)), :(VonNeumann(2)))

        # many workgroups of blocks, so the threads run concurrently: a race between two
        # work items' `+=` would lose or double a part
        lattice = :(Lattice((256, 256); boundary = Periodic(), neighborhood = Moore(1)))
        op = nw_tiled_state(StableRNG(7), 256)
        sol = solve(PottsProblem(nw_system(nw_shift(; R); lattice), op, (0, 10)), alg)
        u0, u = sol.u[1], sol.u[end]
        @test sol.stats.accepted > 5000
        @test sum(u.site.O2) ≈ sum(u0.site.O2) rtol = 1.0e-12
        @test u.site.O2 != u0.site.O2
    end
end

@testitem "08b Eq 6: neighborhood averaging as printed" setup = [NeighborWritesSetup] tags = [
    :potts, :neighbor_writes,
] begin
    @testset "08b Eq 6: impermeable = $impermeable, $bname, D = $D" for impermeable in (
                false, true,
            ),
            (bname, lattice) in (("periodic", NW_PERIODIC), ("closed", NW_CLOSED)),
            D in (1.0, 0.9)

        sys = nw_eq6_system(; lattice, D, impermeable)
        op = nw_state(StableRNG(6))
        op = [op[1], op[2], :N => last(op[3])]
        prob = PottsProblem(sys, op, (0, 6))
        sol = solve(prob, SequentialCPM(); saveat = 1)
        lat = prob.lattice
        worst, inplace = 0.0, 0.0
        for k in 2:length(sol.u)
            N0, u = sol.u[k - 1].site.N, sol.u[k]
            want = nw_eq6(N0, u.ownership, lat, D, impermeable)
            worst = max(worst, maximum(abs, u.site.N .- want))
            inplace = max(
                inplace,
                maximum(abs, u.site.N .- nw_eq6_inplace(N0, u.ownership, lat, D, impermeable))
            )
        end
        @test worst < 1.0e-12
        # negative control: an in-place sweep is not the operator
        @test inplace > 1.0e-6
        # the total: kept only at D = 1 with a constant |I| (permeable, periodic); lost or
        # gained otherwise (08b V08b-5: Eq 6 is not conservative)
        t0, t = sum(sol.u[1].site.N), sum(sol.u[end].site.N)
        if D == 1 && !impermeable && lattice === NW_PERIODIC
            @test t ≈ t0 rtol = 1.0e-12
        else
            @test abs(t - t0) > 1.0e-6 * t0
        end
    end
end

# #197: the filter `if cond` of a neighbor write sits in its left side
# (`x[gather(n, target, n, cond)]`). A moment-descriptor or `displacement` read there, and
# nowhere else, gives the model its moment trackers (`m1`, `m2`), as the same read in the
# right side does.
@testitem "neighbor writes: moment and displacement reads in the filter (#197)" setup = [
    NeighborWritesSetup,
] tags = [:potts, :neighbor_writes] begin
    counted(cond) = :((cue[n] ~ cue[n] + 1.0 for n in Moore(1)(target) if $cond))
    # the reference: the filter as an `ifelse` in the right side
    counted_rhs(cond) = :(
        (cue[n] ~ ifelse($cond, cue[n] + 1.0, cue[n]) for n in Moore(1)(target))
    )
    run(oncopy, op, alg) = solve(
        PottsProblem(nw_system(oncopy), op, (0, 20)), alg; seed = 11,
        save_everystep = false
    ).u[end]
    # `wider`: a control filter that holds wherever the tested one can. A medium neighbor
    # fails the descriptor filters, so their control writes at every cell neighbor: a
    # descriptor read stuck at true would then match it
    @testset "the filter reads $name ($aname)" for (name, cond, wider) in (
                ("eccentricity", :(eccentricity[owner[n]] > 0.5), :(owner[n] != 0)),
                ("orientation", :(orientation[owner[n]] > 0.3), :(owner[n] != 0)),
                ("displacement", :(displacement(new, 1) > 0), nothing),
            ),
            (aname, alg) in (
                ("sequential", SequentialCPM()), ("checkerboard", CheckerboardCPM()),
            )

        op = nw_state(StableRNG(8))
        prob = PottsProblem(nw_system(counted(cond)), op, (0, 20))
        @test haskey(prob.u0.cell, :m1) && haskey(prob.u0.cell, :m2)
        u = run(counted(cond), op, alg)
        ref = run(counted_rhs(cond), op, alg)
        @test u.ownership == ref.ownership
        @test u.site.cue == ref.site.cue
        # the filter holds at some of the neighbors that the control admits and not at
        # others (the energy does not read `cue`, so the control run has the same copies)
        every = run(
            wider === nothing ? :((cue[n] ~ cue[n] + 1.0 for n in Moore(1)(target))) :
                counted(wider), op, alg
        )
        @test every.ownership == u.ownership
        @test 0 < sum(u.site.cue) < sum(every.site.cue)
    end
    # by hand, per copy: on-copy reads are evaluated before the trackers' commits
    # (`_commit_expr`), so the filter reads the descriptors before the copy; here from
    # moments recomputed from σ before the copy
    @testset "the filter reads eccentricity: each copy matches a Julia oracle" begin
        prob = PottsProblem(
            nw_system(counted(:(eccentricity[owner[n]] > 0.5))), nw_state(StableRNG(9)),
            (0, 10)
        )
        ctx, lat = nw_ctx(prob), prob.lattice
        moore = CorePotts.relation(Moore(1), lat)
        # `skipped`: cell neighbors the filter rejects; `medium`: medium neighbors, which
        # fail it at any descriptor value
        worst, written, skipped, medium = 0.0, 0, 0, 0
        for (u, prop) in nw_proposals(prob)
            a = deepcopy(u)
            a.ownership[prop.target] = prop.new
            ncell = length(u.cell.volume)
            volume = [count(==(c), u.ownership) for c in 1:ncell]
            shape = merge((; volume), CorePotts.init_moments(u.ownership, lat, ncell))
            want = copy(a.site.cue)
            for n in nw_neighbors(lat, moore, prop.target)
                c = a.ownership[n]
                if c == 0
                    medium += 1
                elseif CorePotts.eccentricity(Float64, shape, lat, c) > 0.5
                    want[n] += 1
                    written += 1
                else
                    skipped += 1
                end
            end
            prob.f.commit!(a, prob.p, prop, ctx)
            worst = max(worst, maximum(abs, a.site.cue .- want))
        end
        @test worst == 0
        @test written > 50 && skipped > 50 && medium > 0
    end
end

# #197: the on-copy refusals read the filter as they read the right side
@testitem "neighbor writes: the filter's refusals (#197)" setup = [
    NeighborWritesSetup,
] tags = [:potts, :neighbor_writes] begin
    refused(cond) = nw_error(
        () -> nw_system(:((cue[n] ~ 1.0 for n in Moore(1)(target) if $cond)))
    )
    says(e, word) = e isa PottsDynamics.PottsCompileError &&
        occursin(word, sprint(showerror, e))
    # `centroid(c, k)`: in copy scope only in drives (D-330)
    @test says(
        refused(:(centroid(owner[n], 1) > 4.0)),
        "`centroid(c, k)` is not available in an on-copy update"
    )
    # an axis the 2D lattice does not have
    @test says(refused(:(displacement(new, 3) > 0)), "is not an axis of the 2D")
    # control: a filter that reads a valid axis compiles
    valid = :((cue[n] ~ 1.0 for n in Moore(1)(target) if displacement(new, 2) > 0))
    @test nw_system(valid) isa PottsDynamics.CompiledPottsSystem
    # `connected(…; rule = Global())` searches the whole cell, and the commit may run in
    # parallel (checkerboard): refused when the model is built, in a filter as in a right
    # side
    @test says(refused(:(connected(old; rule = Global()))), "rule = Global()")
    @test says(
        nw_error(
            () -> nw_system(
                :(cue[target] ~ ifelse(connected(old; rule = Global()), 1.0, 0.0))
            )
        ),
        "rule = Global()"
    )
    # control: a local rule in the filter compiles and runs
    loc = nw_system(
        :((cue[n] ~ 1.0 for n in Moore(1)(target) if connected(old; rule = Local())))
    )
    @test loc isa PottsDynamics.CompiledPottsSystem
    sol = solve(PottsProblem(loc, nw_state(StableRNG(2)), (0, 2)), SequentialCPM())
    @test sum(sol.u[end].site.cue) > 0
end

# #197: the left side of a write at the copy's cells, not only a neighbor write's filter,
# is scanned for moment reads. A descriptor read in its index (D-129) gets the moment
# columns, and the write lands where the same test in two right sides puts it.
@testitem "neighbor writes: a moment read in an on-copy write's index (#197)" setup = [
    NeighborWritesSetup,
] tags = [:potts, :neighbor_writes] begin
    indexed = :(tag[ifelse(eccentricity[new] > 0.5, new, old)] ~ tag[new] + 1.0)
    ref = quote
        tag[new] ~ ifelse(eccentricity[new] > 0.5, tag[new] + 1.0, tag[new])
        tag[old] ~ ifelse(eccentricity[new] > 0.5, tag[old], tag[new] + 1.0)
    end
    op = nw_state(StableRNG(12))
    prob = PottsProblem(nw_system(indexed), op, (0, 20))
    @test haskey(prob.u0.cell, :m1) && haskey(prob.u0.cell, :m2)
    run(p) = solve(p, SequentialCPM(); seed = 13, save_everystep = false).u[end]
    u = run(prob)
    r = run(PottsProblem(nw_system(ref), op, (0, 20)))
    @test u.ownership == r.ownership
    @test u.cell.tag == r.cell.tag
    @test 0 < sum(u.cell.tag)
end

# #228: the index of a write at the copy's cells (D-129) is checked as its right side is,
# and the refusal names the index. Before the fix, each of these compiled; all but the last
# ran (the last failed untyped).
@testitem "neighbor writes: the refusals read an on-copy write's index (#228)" setup = [
    NeighborWritesSetup,
] tags = [:potts, :neighbor_writes] begin
    refused(i) = nw_error(() -> nw_system(:(tag[ifelse($i, new, old)] ~ tag[new] + 1.0)))
    says(e, word) = e isa PottsDynamics.PottsCompileError &&
        occursin(word, sprint(showerror, e))
    # a contact-table read: exact between sweeps only
    @test says(
        refused(:(count(true for c in neighbors(new)) > 0)),
        "`neighbors(…)` and `common_surface_area(a, b)` are not available in the index \
            of an on-copy write"
    )
    # `centroid(c, k)` and `separation`: in copy scope only in drives (D-330)
    @test says(
        refused(:(centroid(new, 1) > 3.0)),
        "`centroid(c, k)` is not available in the index of an on-copy write"
    )
    @test says(
        refused(:(separation(new, old)[1] > 3.0)),
        "`separation` is not available in the index of an on-copy write"
    )
    # `members(…)` reads every cell of a cluster, which a copy changes
    e = refused(:(count(true for m in members(cluster[new])) > 1))
    @test says(e, "`sibling(…)` and `members(…)`")
    @test says(e, "not in the index of an on-copy write")
    # the commit may run in parallel (checkerboard): no whole-cell search
    @test says(refused(:(connected(old; rule = Global()))), "rule = Global()")
    # control: a moment read in the index compiles (#197)
    valid = :(tag[ifelse(eccentricity[new] > 0.5, new, old)] ~ tag[new] + 1.0)
    @test nw_system(valid) isa PottsDynamics.CompiledPottsSystem
end
