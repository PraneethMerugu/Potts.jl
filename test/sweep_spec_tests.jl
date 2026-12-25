# `hamiltonian`, `drives` and the `PottsSweepSpec` payload of a compiled model with
# `@components` (D-160): the compiled system reports the energy as written,
# not the lowered one (coupled parameters substituted, observed quantities expanded).

@testsetup module SweepSpecSetup
using PottsDynamics, Test
using PottsDynamics: CorePotts
isdefined(@__MODULE__, :PottsDevices) || include(joinpath(@__DIR__, "shared", "devices.jl"))
using Test, PottsDynamics

using PottsDynamics.ModelingToolkitBase: System, getmetadata, hasmetadata, setmetadata

const _sst = PottsDynamics.t

PottsDynamics.ModelingToolkitBase.@variables ss_m(_sst) = 0.0 ss_y(_sst)

PottsDynamics.ModelingToolkitBase.@parameters ss_τ = 20.0 ss_r = 1.0

@named ss_clock = System([PottsDynamics.D(ss_m) ~ ss_r / ss_τ, ss_y ~ 3ss_m], _sst)

struct SsOtherKey end

@potts_model SsCoupled begin
    @kinds medium A
    @parameters begin
        T = 1.0
        μ = 0.5
    end
    @components cells(A) clock = ss_clock
    @equations clock.ss_r ~ volume / 25
    @lattice Lattice((12, 12))
    @energy begin
        cells(A) => 0.5 * clock.ss_r + clock.ss_m + clock.ss_τ + clock.ss_y
        contacts => 1.0
    end
    @drive copy => ifelse(new != 0, μ, 0.0)
    @sweep Metropolis(; temperature = T)
end

# `updates` (D-164): a contact fold prints as the fold it stands for,
# `count_contacts(contact_partner, pred, relation)`, never as its tracker's internal name
# (`contacts_<relation>_<hash>`), on the plain and the compiled form alike.
using PottsModels: OpenVTReferenceMonolayer

function ss_names(e)
    SU = PottsDynamics.SymbolicUtils
    out = Set{Symbol}()
    function walk(y)
        y = PottsDynamics.Symbolics.unwrap(y)
        y isa SU.BasicSymbolic || return
        return if SU.issym(y)
            push!(out, PottsDynamics.SymbolicIndexingInterface.getname(y))
        elseif SU.iscall(y)
            op = SU.operation(y)
            if op isa SU.BasicSymbolic && SU.issym(op)
                push!(out, PottsDynamics.SymbolicIndexingInterface.getname(op))
            else
                foreach(walk, SU.arguments(y))
            end
        end
    end
    walk(e)
    return out
end

ss_eq_names(eq) = union(ss_names(eq.lhs), ss_names(eq.rhs))
include(joinpath(@__DIR__, "shared", "export_visible.jl"))
end

@testitem "PottsSweepSpec: a compiled model with components reports the energy as \
    written" setup = [SweepSpecSetup] tags = [
    :potts, :sweep_spec,
] begin
    @testset "PottsSweepSpec: a compiled model with components reports the energy as \
        written" begin
        sys = SsCoupled(; name = :ss)
        cs = mtkcompile(sys)
        H, Hc = PottsDynamics.hamiltonian(sys), PottsDynamics.hamiltonian(cs)
        @test isequal(H, Hc)
        # negative control: `.sys` is the lowered model
        @test !isequal(PottsDynamics.hamiltonian(getfield(cs, :sys)), H)
        @test map(typeof ∘ last, H) == map(typeof ∘ last, Hc)
        @test isequal(PottsDynamics.drives(sys), PottsDynamics.drives(cs))
        # the payload of the compiled system is the authored one's
        spec, specc = getmetadata(
                PottsDynamics.inner(sys), PottsDynamics.PottsSweepSpec, nothing
            ),
            getmetadata(cs, PottsDynamics.PottsSweepSpec, nothing)
        @test isequal(spec.hamiltonian, specc.hamiltonian) && isequal(specc.hamiltonian, H)
        @test isequal(spec.drives, specc.drives) &&
            isequal(spec.temperature, specc.temperature)
        @test spec.proposal == specc.proposal
        # the term reads the component's coupled parameter and observed quantity as written
        names = Set(
            Symbol(v)
                for v in PottsDynamics.Symbolics.get_variables(
                    PottsDynamics.Symbolics.unwrap(last(H[1]))
                )
        )
        @test any(n -> occursin("ss_r", string(n)), names) &&
            any(n -> occursin("ss_y", string(n)), names)
        # a compiled system is read-only; it answers the authored inner System's keys
        @test_throws ArgumentError setmetadata(cs, SsOtherKey, 1)
        @test_throws ArgumentError setmetadata(cs, PottsDynamics.PottsSweepSpec, spec)
        @test !hasmetadata(cs, SsOtherKey) && hasmetadata(cs, PottsDynamics.PottsSweepSpec)
        @test getmetadata(cs, SsOtherKey, :none) === :none
        # the payload is the inner System's metadata, never PottsDynamics' own build record
        @test hasmetadata(PottsDynamics.inner(sys), PottsDynamics.PottsSweepSpec)
        @test !any(
            kv -> kv[1] === PottsDynamics.PottsSweepSpec, PottsDynamics._p(sys, :metadata)
        )
    end
end

@testitem "updates: contact folds print as count_contacts, not as tracker names" setup = [
    SweepSpecSetup,
] tags = [
    :potts, :sweep_spec,
] begin
    @testset "updates: contact folds print as count_contacts, not as tracker names" begin
        M = PottsDynamics.ModelingToolkitBase
        sys = OpenVTReferenceMonolayer(; name = :ref, lattice = (24, 24))
        U = PottsDynamics.updates(sys)
        declared = Set{Symbol}(
            PottsDynamics.SymbolicIndexingInterface.getname(x)
                for x in [M.parameters(sys); M.unknowns(sys)]
        )
        allowed = union(
            declared, Set(PottsDynamics.BUILTIN_NAMES), Set(
                [
                    :neighbor_kind, :contact_partner,
                ]
            )
        )
        for u in U
            @test isempty(setdiff(ss_eq_names(u.eq), allowed))
            @test !any(n -> startswith(string(n), "contacts_"), ss_eq_names(u.eq))
        end
        # the fold update reads `count_contacts` (the cell's contacts, all and with the
        # medium)
        f = only(filter(u -> :f in ss_names(u.eq.lhs), U))
        @test occursin("count_contacts(contact_partner, true, contact)", string(f.eq.rhs))
        @test occursin(
            "count_contacts(contact_partner, neighbor_kind(t) == 0, contact)",
            string(f.eq.rhs)
        )
        # isequal-stable across the plain and compiled forms
        for V in (PottsDynamics.updates(mtkcompile(sys)), PottsDynamics.updates(sys))
            @test length(V) == length(U) &&
                all(i -> isequal(V[i].eq, U[i].eq), eachindex(U, V))
        end
        # negative control: the stored statements still name the trackers, which this check
        # catches
        raw = [u.eq for u in PottsDynamics._p(sys, :updates)]
        @test any(eq -> any(n -> startswith(string(n), "contacts_"), ss_eq_names(eq)), raw)
        @test any(eq -> !isempty(setdiff(ss_eq_names(eq), allowed)), raw)
    end
end
