# The mistakes a new modeler makes first (#124, P6.E7): each one throws a typed error, or
# gives a warning, that names the offending item. Every item has a control: the corrected
# model builds or runs. The tests check the exception type and one token (D-292). The other
# messages of this kind are in devex_messages_tests.jl (a misspelled kind in the model body,
# `sol[:volum]`) and kind_tables_tests.jl (entries of a kind table).

@testsetup module BeginnerSetup
using PottsDynamics
export bm_parts, bm_build, bm_problem, bm_error, bm_says, BM_OP

const BM_J = :([0 16 16; 16 2 11; 16 11 14])

# the sections of a correct two-kind model; a test replaces or adds one (`nothing`: none)
function bm_parts(;
        kinds = :(@kinds medium dark light),
        parameters = :(
            @parameters begin
                λ = 1.0
                T = 10.0
                J[kind, kind] = $BM_J
            end
        ),
        lattice = :(@lattice Lattice((16, 16); neighborhood = Moore(1))),
        energy = :(
            @energy begin
                cells(dark, light) => λ * (volume - 25.0)^2
                contacts => J[kind, neighbor_kind]
            end
        ),
        sweep = :(@sweep Metropolis(; temperature = T)), extra = nothing
    )
    parts = Any[kinds, parameters, lattice, energy, extra, sweep]
    return Expr(:block, filter(!isnothing, parts)...)
end

# two 5 × 5 cells
function bm_labels(dims = (16, 16))
    σ = zeros(Int32, dims)
    σ[2:6, 2:6] .= 1
    σ[7:11, 2:6] .= 2
    return σ
end
const BM_OP = [ownership => bm_labels(), kind => [:dark, :light]]

# define the model of `body` in a scratch module, as a script does, and build it with `call`
function bm_build(body; call = :(BeginnerModel(; name = :beginner)))
    mod = Module(:BeginnerScratch)
    Core.eval(mod, :(using PottsDynamics))
    Core.eval(mod, :(@potts_model BeginnerModel $body))
    return Core.eval(mod, call)
end
# the problem of the model of `body` at the operating point `op`
function bm_problem(body = bm_parts(); op = BM_OP, tspan = (0, 2), kwargs...)
    return PottsProblem(bm_build(body), op, tspan; seed = 1, kwargs...)
end

# the error `f()` throws (a macro expansion's `LoadError` unwrapped), or `nothing`
function bm_error(f)
    return try
        f()
        nothing
    catch err
        while err isa LoadError
            err = err.error
        end
        err
    end
end
# whether `f()` throws a `T` whose message has `token`
function bm_says(T, token, f)
    e = bm_error(f)
    e isa T && occursin(token, sprint(showerror, e)) && return true
    @info "bm_says: expected a $T with `$token`" e
    return false
end
end

@testitem "beginner mistakes: the model without a mistake builds and runs" setup = [
    BeginnerSetup,
] tags = [:potts, :core] begin
    using PottsDynamics
    prob = bm_problem()
    sol = solve(prob, SequentialCPM(); save_everystep = false)
    @test sol.t[end] == 2 && kind_names(prob) == [:medium, :dark, :light]
end

@testitem "beginner mistakes: kinds and the contact table" setup = [BeginnerSetup] tags = [
    :potts, :core,
] begin
    using PottsDynamics
    using PottsDynamics: PottsCompileError
    σ = last(BM_OP[1])
    # a misspelled kind in the operating point
    @test bm_says(
        ArgumentError, "`drak`",
        () -> bm_problem(; op = [ownership => σ, kind => [:drak, :light]])
    )
    # a contact table without the row and the column of the medium
    small = bm_parts(;
        parameters = :(
            @parameters begin
                λ = 1.0
                T = 10.0
                J[kind, kind] = [2 11; 11 14]
            end
        )
    )
    @test bm_says(ArgumentError, "3×3", () -> bm_problem(small))
    # a forgotten medium: the first kind, `dark`, is then the medium
    no_medium = bm_parts(;
        kinds = :(@kinds dark light),
        parameters = :(
            @parameters begin
                λ = 1.0
                T = 10.0
                J[kind, kind] = [2 11; 11 14]
            end
        )
    )
    @test bm_says(PottsCompileError, "medium", () -> mtkcompile(bm_build(no_medium)))
    # control: the same calls without the mistake
    @test bm_problem() isa PottsProblem
    @test mtkcompile(bm_build(bm_parts())) isa CompiledPottsSystem
end

@testitem "beginner mistakes: sections and names of the model body" setup = [
    BeginnerSetup,
] tags = [:potts, :core] begin
    using PottsDynamics
    using PottsDynamics: PottsCompileError
    # a misspelled section: Julia names the macro that it does not find
    typo = bm_parts(; extra = :(@energie cells(dark) => volume))
    @test bm_says(UndefVarError, "@energie", () -> bm_build(typo))
    # a missing section
    @test bm_says(ArgumentError, "@lattice", () -> bm_build(bm_parts(; lattice = nothing)))
    @test bm_says(ArgumentError, "@sweep", () -> bm_build(bm_parts(; sweep = nothing)))
    # a parameter that `@parameters` does not declare
    undeclared = bm_parts(; energy = :(@energy cells(dark) => λ₂ * (volume - 25.0)^2))
    @test bm_says(ArgumentError, "`λ₂`", () -> bm_build(undeclared))
    declared = bm_parts(; energy = :(@energy cells(dark) => λ * (volume - 25.0)^2))
    @test bm_build(declared) isa PottsSystem
    # a cell quantity in a drive needs a cell: `volume[new]`, not `volume`
    drive(ex) = bm_parts(; extra = :(@drive copy => 0.1 * $ex))
    @test bm_says(
        PottsCompileError, "`volume` is not available in a drive",
        () -> mtkcompile(bm_build(drive(:volume)))
    )
    @test mtkcompile(bm_build(drive(:(volume[new])))) isa CompiledPottsSystem
end

@testitem "beginner mistakes: a model without a name" setup = [BeginnerSetup] tags = [
    :potts, :core,
] begin
    using PottsDynamics
    # as in ModelingToolkit, `@named` or `name = …` is required
    @test bm_says(
        UndefKeywordError, "name",
        () -> bm_build(bm_parts(); call = :(BeginnerModel()))
    )
    named = bm_build(
        bm_parts(); call = :(
            begin
                @named beginner = BeginnerModel()
                beginner
            end
        )
    )
    @test nameof(named) === :beginner
end

@testitem "beginner mistakes: the operating point" setup = [BeginnerSetup] tags = [
    :potts, :core,
] begin
    using PottsDynamics
    σ = last(BM_OP[1])
    body = bm_parts()
    refused(token, op) = bm_says(ArgumentError, token, () -> bm_problem(body; op))
    @test refused("ownership", [kind => [:dark, :light]])
    # an array of another size than the lattice
    @test refused("(16, 16)", [ownership => σ[1:12, 1:12], kind => [:dark, :light]])
    # one kind for two cells, and a kind number that the model does not have
    @test refused("1 kinds for 2", [ownership => σ, kind => [:dark]])
    @test refused("kind number 3", [ownership => σ, kind => [1, 3]])
    # a key that names nothing in the model
    @test refused("`Temp`", [BM_OP; :Temp => 5.0])
    # control: a parameter of the model
    @test bm_problem(body; op = [BM_OP; :T => 5.0]).ps[:T] == 5.0
end

@testitem "beginner mistakes: remake with a wrong name" setup = [BeginnerSetup] tags = [
    :potts, :core,
] begin
    using PottsDynamics
    prob = bm_problem()
    @test bm_says(ArgumentError, "`Jdl`", () -> remake(prob; p = [:Jdl => 3]))
    J = [0 16 16; 16 2 3; 16 3 14]
    @test remake(prob; p = [:J => J]).ps[:J] == J
end

@testitem "beginner mistakes: too few cell slots" setup = [BeginnerSetup] tags = [
    :potts, :core,
] begin
    using PottsDynamics
    # both cells divide at the end of the first MCS
    dividing = bm_parts(; extra = :(@divide cells when = volume > 15))
    full = bm_problem(dividing; capacity = 2)
    finish(prob) = solve(prob, SequentialCPM(); save_everystep = false)
    sol = @test_logs (:warn, r"`capacity`") match_mode = :any finish(full)
    @test sol.stats.lifecycle.divisions == 0
    # control: with room for the daughters the cells divide without a warning
    sol = @test_logs min_level = Base.CoreLogging.Warn finish(
        bm_problem(dividing; capacity = 64)
    )
    @test sol.stats.lifecycle.divisions >= 2
end
