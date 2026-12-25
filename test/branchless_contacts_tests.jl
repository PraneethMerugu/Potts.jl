# The contact loop with `ifelse` (`_contact_pair`), with or without its `if ins`, and the
# medium reads without a branch on the cell id (`_slotval`, `_slotkind`): exact ΔH, the form
# each contact term gets, and no read outside a cell column.

@testsetup module BranchlessSetup
using PottsDynamics, Test
using PottsDynamics: CorePotts, Symbolics
using Random: Xoshiro

# An array whose reads are bounds-checked also under `@inbounds`: a read outside it throws
# whatever `--check-bounds` is
struct StrictArray{T, N} <: AbstractArray{T, N}
    a::Array{T, N}
end
Base.size(v::StrictArray) = size(v.a)
Base.IndexStyle(::Type{<:StrictArray}) = IndexLinear()
Base.getindex(v::StrictArray, i::Int) = (checkbounds(v.a, i); v.a[i])

# zero, registered: a term with it keeps the loop's branches (`_speculation_safe` accepts no
# registered function), and adding its exact +0.0 changes no sum (the other terms keep their
# canonical order), so its ΔH is the reference for the loop without branches, bit for bit
br_zero(v) = zero(v)
Symbolics.@register_symbolic br_zero(v)

# a pair term that is NaN (0 / 0) for the medium on both sides, a pair that never interacts
# and that the loop without branches evaluates and discards; `cue′` reads the target itself
# for a neighbor outside a closed face. `simple`: a kind table only, whose loop keeps its
# `if ins` (`_contact_pair`)
@potts_model BranchlessContacts begin
    @structural_parameters begin
        dims = (12, 12)
        geometry = CorePotts.Square()
        boundary = Closed()
        near = Moore(1)
        branches = false
        simple = false
    end
    @kinds medium A B
    @parameters begin
        J[kind, kind] = [0 10 12; 10 2 7; 12 7 3]
        T = 6.0
    end
    @variables begin
        x(cell) = 1.0
        cue(site) = 0.0
    end
    @lattice Lattice(dims; geometry, boundary, neighborhood = near)
    if simple && branches
        @energy begin
            cells(A, B) => (volume - 9)^2
            contacts => J[kind, neighbor_kind] + br_zero(cue)
        end
    elseif simple
        @energy begin
            cells(A, B) => (volume - 9)^2
            contacts => J[kind, neighbor_kind]
        end
    elseif branches
        @energy begin
            cells(A, B) => (volume - 9)^2 + 0.3 * (surface - 12)^2
            contacts => J[kind, neighbor_kind] +
                (x[owner] - x[neighbor_owner])^2 / (x[owner] + x[neighbor_owner]) +
                cue * cue′ + br_zero(cue)
        end
    else
        @energy begin
            cells(A, B) => (volume - 9)^2 + 0.3 * (surface - 12)^2
            contacts => J[kind, neighbor_kind] +
                (x[owner] - x[neighbor_owner])^2 / (x[owner] + x[neighbor_owner]) +
                cue * cue′
        end
    end
    @sweep Metropolis(; temperature = T)
end

function branchless_problem(dims; kw...)
    σ = zeros(Int32, dims...)
    n = 0
    for corner in Iterators.product((1:4:(d - 2) for d in dims)...)
        n += 1
        σ[(c:(c + 2) for c in corner)...] .= n
    end
    rng = Xoshiro(3)
    sys = BranchlessContacts(; name = :bc, dims, kw...)
    prob = PottsProblem(
        sys, [
            ownership => σ, kind => [isodd(c) ? :A : :B for c in 1:n],
            :x => 1.0 .+ rand(rng, n), :cue => rand(rng, dims...),
        ], (0, 6)
    )
    return prob, sys
end

# one contact term per `form`: those `_speculation_safe` accepts (a fold over cells is read
# from its snapshot in `st.model`; the clusters of a compartment model), and those that
# keep the contact loop's branches (a call that can throw, a registered function). Of the
# first, a term that branches or reads a cell column, or a fused surface change, drops the
# loop's `if ins`
@potts_model ContactForms begin
    @structural_parameters form = :kinds
    @kinds medium A B
    @parameters J[kind, kind] = [0 10 12; 10 2 7; 12 7 3]
    @variables x(cell) = 1.0
    @lattice Lattice((10, 10); boundary = Closed(), neighborhood = Moore(1))
    if form === :kinds
        @energy contacts => J[kind, neighbor_kind]
    elseif form === :weighted
        @energy contacts => 3.0 * weight * (kind != neighbor_kind)
    elseif form === :quotient
        @energy contacts => x[owner] / (x[owner] + x[neighbor_owner]) + abs(x[owner] - 1)^2
    elseif form === :sqrt
        @energy contacts => sqrt(x[owner] + x[neighbor_owner])
    elseif form === :log
        @energy contacts => log(x[owner] * x[neighbor_owner])
    elseif form === :power
        @energy contacts => (x[owner] + x[neighbor_owner])^1.5
    elseif form === :registered
        @energy contacts => J[kind, neighbor_kind] + br_zero(x[owner])
    elseif form === :fold
        @energy contacts => J[kind, neighbor_kind] + 0.1 * sum(x[c] for c in cells(A))
    elseif form === :cluster
        @energy contacts => ifelse(
            cluster[owner] == cluster[neighbor_owner], 1.0, J[kind, neighbor_kind]
        )
    elseif form === :surface
        # a kind table, with the surface change fused into the contact loop
        @energy begin
            cells(A, B) => 0.3 * (surface - 12)^2
            contacts => J[kind, neighbor_kind]
        end
    end
    @sweep Metropolis(; temperature = 5.0)
end

# whether the generated ΔH has a contact loop with the `if ins` branch
function branchy(ex)
    ex isa Expr || return false
    ex.head === :if && ex.args[1] === :ins && return true
    return any(branchy, ex.args)
end
# the form of the contact loop (`_contact_pair`): `:branches` (`&&` in `if ins`),
# `:keep_ins` (`ifelse` in `if ins`) or `:no_ins` (`ifelse`, no `if ins`)
function loop_form(sys)
    ex = PottsDynamics.generated_code(sys).delta_H
    occursin("ˍenew", string(ex)) || return :branches
    return branchy(ex) ? :keep_ins : :no_ins
end

function br_ctx(prob)
    return (; lattice = prob.lattice, contact = prob.contact, prob.relations...)
end

"""
Every copy of every site (corners and faces included) from each of its contact
neighbors, on states along a run: ΔH of `prob` and of `ref` (bitwise), and against
H(after) − H(before).
"""
function every_copy(prob, ref)
    sol = solve(prob, SequentialCPM(); saveat = [0, 3, 6])
    lat = prob.lattice
    R = prob.contact
    n = same = finite = 0
    worst = 0.0
    for u in sol.u, t in 1:length(u.ownership), k in 1:length(R)
        x = CorePotts.coordinates(lat, t)
        ins, y = CorePotts.shift(lat, x, R.offsets[k])
        ins || continue
        s = CorePotts.linear_index(lat, y)
        u.ownership[t] == u.ownership[s] && continue
        prop = CorePotts.Proposal(t, s, x, 1, u.ownership[t], u.ownership[s])
        d = energy_change(prob, u, prop)
        n += 1
        same += d === energy_change(ref, u, prop)
        finite += isfinite(d)
        a = deepcopy(u)
        a.ownership[t] = prop.new
        prob.f.commit!(a, prob.p, prop, br_ctx(prob))
        H = total_energy(prob, a) - total_energy(prob, u) +
            PottsDynamics._killing_credit(prob, u, prop, a)
        worst = max(worst, abs(d - H))
    end
    return (; n, same, finite, worst)
end
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "branch-free contact loop: exact ΔH on closed faces" setup = [
    BranchlessSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
    @testset "branch-free contact loop: exact ΔH on closed faces" begin
        @testset "$label" for (label, dims, kw) in (
                ("square, closed", (12, 12), (;)),
                (
                    "square, closed × periodic", (12, 12),
                    (; boundary = (Closed(), Periodic())),
                ),
                ("hexagonal, closed", (12, 12), (; geometry = Hexagonal(), near = Hex(1))),
                ("3D, closed", (7, 7, 7), (;)),
            )
            # every term (cell values, a site value pair) drops `if ins`; a kind table
            # alone keeps it
            @testset "$(simple ? "kind table" : "cell values")" for simple in (false, true)
                prob, sys = branchless_problem(dims; simple, kw...)
                ref, rsys = branchless_problem(dims; branches = true, simple, kw...)
                @test loop_form(sys) === (simple ? :keep_ins : :no_ins)
                @test loop_form(rsys) === :branches
                r = every_copy(prob, ref)
                # ΔH is the value of the loop with branches, bit for bit; finite although
                # the discarded medium-medium term is NaN; and equal to H(after) − H(before)
                @test r.n > 500 && r.same == r.n && r.finite == r.n
                @test r.worst < 1.0e-9
            end
        end
    end
end

@testitem "branch-free contact loop: the form of each contact term" setup = [
    BranchlessSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
    @testset "branch-free contact loop: the form of each contact term" begin
        @testset "$form" for (form, shape) in (
                :kinds => :keep_ins, :weighted => :keep_ins, :fold => :keep_ins,
                :quotient => :no_ins, :cluster => :no_ins, :surface => :no_ins,
                :sqrt => :branches, :log => :branches, :power => :branches,
                :registered => :branches,
            )
            @test loop_form(ContactForms(; name = :cf, form)) === shape
        end
        # the terms that drop the loop's `if ins`: a branch or a read of a cell column
        has = PottsDynamics._has_branch_or_cellread
        @test !has(:(@inbounds p.J[Int(k_new) + 1, Int(k_n) + 1])) && !has(:(w * 3.0))
        @test has(:(PottsDynamics._slotval(st.cell.x, n))) &&
            has(:(PottsDynamics._slotkind(st, r)))
        @test has(:(PottsDynamics._slotval(st.cell.cluster, n) == 1))
        @test has(Expr(:call, ifelse, :a, :b, :c)) && has(:(ifelse(a, b, c)))
        @test has(:(a && b)) && has(:(a || b)) && has(:(a ? b : c))
        safe = PottsDynamics._speculation_safe
        @test safe(:(@inbounds p.J[Int(k_new) + 1, Int(k_n) + 1]))
        x, c = :(PottsDynamics._cellval(st.cell.x, n)), :(CorePotts.cluster_of(st.cell, n))
        @test safe(Expr(:call, +, x, c))
        # the scalar type is a value in generated code
        @test safe(
            :(
                let ˍc = n
                    ˍc == 0 ? zero($Float32) : $Float32(ˍc)
                end
            )
        )
        # calls that can throw, writes, unknown functions, conversions that can throw
        @test !safe(Expr(:call, sqrt, :x)) && !safe(Expr(:call, log, :x))
        @test !safe(Expr(:call, PottsDynamics._intdiv, :a, :b)) &&
            !safe(Expr(:call, br_zero, :x))
        @test !safe(:(CorePotts.fold_failed!(st.model.status))) && !safe(:(f(x)))
        @test !safe(:(st.cell.x[n] = 1)) && !safe(:(a.b = 1))
        @test !safe(:(Int(x))) && !safe(Expr(:call, Int32, :x))
    end
end

@testitem "branch-free medium reads: no read outside a cell column" setup = [
    BranchlessSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    using PottsDynamics: CorePotts
    @testset "branch-free medium reads: no read outside a cell column" begin
        a = StrictArray([2.0, 3.0])
        @test PottsDynamics._cellval(a, 0) === 0.0 &&
            PottsDynamics._cellval(a, Int32(0)) === 0.0
        @test PottsDynamics._cellval(a, 2) === 3.0 &&
            PottsDynamics._cellval(a, Int32(1)) === 2.0
        @test_throws BoundsError PottsDynamics._cellval(a, 3)     # negative control
        st = (; cell = (; kind = StrictArray(Int32[2, 1])))
        @test PottsDynamics._cellkind(st, 0) === Int32(0)
        @test PottsDynamics._cellkind(st, Int32(1)) === Int32(2)
        # a state without cell slots: only the medium, and no read
        @test PottsDynamics._cellval(StrictArray(Float64[]), 0) === 0.0
        empty = (; cell = (; kind = StrictArray(Int32[])))
        @test PottsDynamics._cellkind(empty, Int32(0)) === Int32(0)
        none = Float32[]
        lag = PottsDynamics._CellLagView(none, Int32[], Int32[], none, 0)
        @test PottsDynamics._cellval(lag, 0) === 0.0f0

        # the reads of contact code: no emptiness test, for a state with a cell slot
        @test PottsDynamics._slotval(a, 0) === 0.0 &&
            PottsDynamics._slotval(a, Int32(0)) === 0.0
        @test PottsDynamics._slotval(a, Int32(2)) === 3.0
        @test PottsDynamics._slotkind(st, 0) === Int32(0)
        @test PottsDynamics._slotkind(st, Int32(1)) === Int32(2)
        @test_throws BoundsError PottsDynamics._slotval(a, 3)     # negative control
        # (they need the slot: a state without one has no copy, so no contact code runs)
        @test_throws BoundsError PottsDynamics._slotval(StrictArray(Float64[]), 0)
        env(mode) = PottsDynamics.LowerEnv(
            Float64, mode, Dict{Symbol, Any}(), Dict{Any, Symbol}()
        )
        @test PottsDynamics._cellread(env(:contact)) == :(PottsDynamics._slotval)
        @test PottsDynamics._kindread(env(:contact)) == :(PottsDynamics._slotkind)
        for mode in (:site, :cell, :proposal, :model)
            @test PottsDynamics._cellread(env(mode)) == :(PottsDynamics._cellval)
            @test PottsDynamics._kindread(env(mode)) == :(PottsDynamics._cellkind)
        end
        code = string(
            PottsDynamics.generated_code(BranchlessContacts(; name = :bc)).delta_H
        )
        @test occursin("PottsDynamics._slotkind(st, n)", code)
        @test occursin("PottsDynamics._slotval(st.cell.x, n)", code)
        @test !occursin("PottsDynamics._cellval(st.cell.x, n)", code)

        # an all-medium problem has cell columns of length 0. No copy changes an owner
        # there, so the sweeps never run ΔH, and `energy_change` returns 0 before its
        # contact reads. The columns are bounds-checked on every read here, whatever
        # `--check-bounds` is
        σ = zeros(Int32, 12, 12)
        sys = BranchlessContacts(; name = :bc)
        prob = PottsProblem(
            sys, [ownership => σ, kind => Symbol[], :cue => rand(12, 12)], (0, 2)
        )
        @test isempty(prob.u0.cell.kind) && isempty(prob.u0.cell.x)
        u0 = prob.u0
        strict = CorePotts.CPMState(
            u0.ownership, map(c -> c isa Array ? StrictArray(c) : c, u0.cell), u0.site,
            u0.model, u0.history
        )
        @test strict.cell.kind isa StrictArray && strict.cell.x isa StrictArray
        lat = prob.lattice
        for t in (1, 12, 13, 144)
            x = CorePotts.coordinates(lat, t)
            prop = CorePotts.Proposal(t, t, x, 1, Int32(0), Int32(0))
            @test energy_change(prob, u0, prop) === 0.0
            @test energy_change(prob, strict, prop) === 0.0
            @inferred energy_change(prob, strict, prop)
            # negative control: the sweep's ΔH has no such return (a sweep never calls it
            # here), and its contact reads leave the empty columns
            @test_throws BoundsError prob.f.delta_H(strict, prob.p, prop, br_ctx(prob))
        end
        for alg in (SequentialCPM(), CheckerboardCPM())
            @test solve(prob, alg).u[end].ownership == σ
        end
    end
end
