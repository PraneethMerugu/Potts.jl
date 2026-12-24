# Errors and messages a new modeler meets (#265 part A: the first fresh-modeler
# walkthrough's F6, F20, F23 and F25, the `@divide` empty plane, the `Frame` hint and the
# role words of messages)

@testsetup module DevexSetup
using PottsDynamics
export DxTwo, dx_problem, dx_error, dx_build_error

@potts_model DxTwo begin
    @kinds medium dark light
    @parameters begin
        T = 10.0
        λ = 1.0
    end
    @variables age(cell) = 0.0
    @observed big ~ volume > 20
    @lattice Lattice((16, 16))
    @energy cells(dark, light) => λ * (volume - 25.0)^2
    @after_mcs age ~ Pre(age) + 1
    @sweep Metropolis(; temperature = T)
end

function dx_problem(; capacity = nothing)
    σ = zeros(Int32, 16, 16)
    σ[3:7, 3:7] .= 1
    σ[10:14, 10:14] .= 2
    op = [ownership => σ, kind => [:dark, :light]]
    return PottsProblem(DxTwo(; name = :two), op, (0, 2); seed = 1, capacity)
end

# the message of the error `f()` throws (`nothing` when it throws none)
function dx_error(f)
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

# the error of evaluating `ex` (a model definition, a build) in a scratch module
function dx_build_error(ex)
    mod = Module(:DevexScratch)
    Core.eval(mod, :(using PottsDynamics))
    return dx_error(() -> Core.eval(mod, ex))
end
end

@testitem "remake(prob; capacity) says that capacity is set when the problem is built \
    (#265 F6)" setup = [DevexSetup] tags = [:potts, :symbolic] begin
    using PottsDynamics
    prob = dx_problem(; capacity = 4)
    e = dx_error(() -> remake(prob; capacity = 8))
    @test e isa ArgumentError
    msg = sprint(showerror, e)
    @test occursin("`capacity`", msg) && occursin("when the problem is built", msg) &&
        occursin("PottsProblem(", msg) && occursin("capacity = 8", msg) &&
        occursin("no recompilation", msg) || (println(msg); false)
    # another unknown keyword keeps the list of supported keywords
    msg = sprint(showerror, dx_error(() -> remake(prob; capacty = 8)))
    @test occursin("unknown keyword `capacty`", msg) && occursin("`tspan`", msg)
end

@testitem "?PottsProblem shows the model-level method first (#265 F20)" tags = [
    :potts, :symbolic,
] begin
    using PottsDynamics, REPL
    md = string(Base.Docs.doc(Base.Docs.Binding(PottsDynamics, :PottsProblem)))
    i = findfirst("PottsProblem(sys, op, tspan", md)
    j = findfirst("PottsProblem(f::CPMFunction, u0::CPMState", md)
    @test i !== nothing && j !== nothing && first(i) < first(j)
    # a lookup by signature still finds its own docstring only
    md = string(
        Base.Docs.doc(
            Base.Docs.Binding(PottsDynamics, :PottsProblem),
            Tuple{PottsDynamics.PottsSystem, Any, Any}
        )
    )
    @test occursin("PottsProblem(sys, op, tspan", md) &&
        !occursin("PottsProblem(f::CPMFunction", md)
end

@testitem "a misspelled name lists the model's names (#265 F23)" setup = [
    DevexSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    prob = dx_problem()
    sol = solve(prob, SequentialCPM(); save_everystep = false)
    integ = init(prob, SequentialCPM())
    # a quantity read by name: `sol[:volum]`, `observe(sol, :volum)`, `integ[:volum]`
    for f in (
            () -> sol[:volum], () -> observe(sol, :volum), () -> prob[:volum],
            () -> integ[:volum],
        )
        e = dx_error(f)
        @test e isa ArgumentError
        msg = sprint(showerror, e)
        @test occursin("`volum`", msg) && occursin("`volume`", msg) &&
            occursin("`age`", msg) && occursin("`big`", msg) && occursin("`T`", msg) ||
            (println(msg); false)
    end
    # a parameter by name: `remake(prob; p)`, `setp`
    for f in (
            () -> remake(prob; p = [:Tmp => 5.0]),
            () -> PottsDynamics.SymbolicIndexingInterface.setp(prob, :Tmp)(prob, 5.0),
        )
        msg = sprint(showerror, dx_error(f))
        @test occursin("`Tmp`", msg) && occursin("`T`", msg) && occursin("`λ`", msg) ||
            (println(msg); false)
    end
    # a kind name in the model body: refused when the model is built, naming the kinds
    e = dx_build_error(
        quote
            @potts_model DxBad begin
                @kinds medium dark light
                @lattice Lattice((16, 16))
                @energy cells(drak) => (volume - 25.0)^2
                @sweep Metropolis(; temperature = 10.0)
            end
            DxBad(; name = :bad)
        end
    )
    @test e isa ArgumentError
    msg = sprint(showerror, e)
    @test occursin("`drak`", msg) && occursin("DxBad", msg) && occursin("kinds", msg) &&
        occursin("`medium`, `dark`, `light`", msg) && occursin("`dark`?", msg) ||
        (println(msg); false)
    # an undefined name that the model body does not write is not translated
    e = dx_build_error(
        quote
            dx_helper() = undefined_in_helper + 1
            @potts_model DxHelper begin
                @kinds medium A
                @lattice Lattice((16, 16))
                @energy cells => (volume - dx_helper())^2
                @sweep Metropolis(; temperature = 10.0)
            end
            DxHelper(; name = :h)
        end
    )
    @test e isa UndefVarError && e.var === :undefined_in_helper
    # nor is the undefined name of a function in another module, when the body writes the
    # same name (here the keyword `temperature`): the `UndefVarError` passes unchanged
    # (`:toplevel`, as a `module` is not allowed inside a block)
    ex = quote
        module DxHelpers
        dx_temperature() = temperature + 1.0
        end
        @potts_model DxOther begin
            @kinds medium A
            @lattice Lattice((16, 16))
            @energy cells => (volume - DxHelpers.dx_temperature())^2
            @sweep Metropolis(; temperature = 10.0)
        end
        DxOther(; name = :o)
    end
    e = dx_build_error(Expr(:toplevel, ex.args...))
    @test e isa UndefVarError && e.var === :temperature &&
        e.scope isa Module && nameof(e.scope) === :DxHelpers
end

@testitem "a variable named `a` gives the reason for its name only (#265 F25)" setup = [
    DevexSetup,
] tags = [:potts, :symbolic] begin
    using PottsDynamics
    model(decl) = quote
        @potts_model DxA begin
            @kinds medium A
            @variables $decl = 0.0
            @lattice Lattice((16, 16))
            @energy cells => (volume - 9.0)^2
            @sweep Metropolis(; temperature = 1.0)
        end
    end
    msg = sprint(showerror, dx_build_error(model(:(a(model)))))
    @test occursin("`a` is reserved", msg) && occursin("link", msg) &&
        occursin("`a₀`", msg) && !occursin("pivot", msg) || (println(msg); false)
    # `pivot` is also a built-in, refused as one in `@potts_model`; a model built without
    # the macro meets this message
    msg = PottsDynamics._endpoint_message("variable", :pivot)
    @test occursin("`pivot` is reserved", msg) && occursin("angle", msg) &&
        !occursin("`a` and `b`", msg) || (println(msg); false)
end

@testitem "@divide: an empty plane, `normal = ()` or `along = ()`, is an error at \
    expansion (#265)" setup = [DevexSetup] tags = [:potts, :symbolic] begin
    using PottsDynamics
    for opt in (:(normal = ()), :(along = ()))
        for ex in (
                # the last option, and an option before a rule
                :(@divide cells(A) when = volume > 50, $opt),
                :(@divide cells(A) when = volume > 50, $opt, age => 0.0),
            )
            e = dx_build_error(
                quote
                    @potts_model DxDiv begin
                        @kinds medium A
                        @variables age(cell) = 0.0
                        @lattice Lattice((16, 16))
                        @energy cells => (volume - 9.0)^2
                        $ex
                        @sweep Metropolis(; temperature = 1.0)
                    end
                end
            )
            @test e isa ArgumentError
            msg = sprint(showerror, e)
            @test occursin("@divide", msg) && occursin("`$opt`", msg) &&
                occursin("normal = (1.0, 0.0)", msg) && occursin("minor_axis()", msg) ||
                (println(msg); false)
        end
    end
end

@testitem "a leftover `Frame` names `Border` (#265)" tags = [:potts] begin
    using PottsDynamics
    msg = sprint(showerror, UndefVarError(:Frame, Main))
    @test occursin("`Border`", msg) && occursin("PottsDynamics.Layouts", msg)
    # the error a script meets
    e = try
        Core.eval(Module(:DevexFrame), :(Frame(2; width = 1)))
    catch err
        err
    end
    @test e isa UndefVarError && occursin("`Border`", sprint(showerror, e))
    # other undefined names get no hint
    @test !occursin("Border", sprint(showerror, UndefVarError(:Frames, Main)))
end

@testitem "the role of a link variable is `:link` (#265)" setup = [DevexSetup] tags = [
    :potts, :symbolic,
] begin
    using PottsDynamics
    @potts_model DxLink begin
        @kinds medium A
        @variables rest(link) = 12.0
        @relationship bond(cell, cell) capacity = 2
        @lattice Lattice((16, 16))
        @energy cells => (volume - 9.0)^2
        @after_mcs rest ~ Pre(rest) + 1
        @sweep Metropolis(; temperature = 1.0)
    end
    sys = DxLink(; name = :m)
    @test only(PottsDynamics.updates(sys)).scope === :link
    @test PottsDynamics.get_potts_entity(sys.rest).role === :link
    x = only(PottsDynamics.Symbolics.@variables x(PottsDynamics.t))
    @test PottsDynamics.info(PottsDynamics.variable(x, :link)).role === :link
    @test :link in PottsDynamics.SCOPES && !(:edge in PottsDynamics.SCOPES)
end

@testitem "messages name a quantity's role with a noun: `x` is a link variable, a field \
    (#265)" setup = [DevexSetup] tags = [:potts, :symbolic] begin
    using PottsDynamics
    @test PottsDynamics._role_noun(:link) == "a link variable"
    @test PottsDynamics._role_noun(:field) == "a field"
    @test PottsDynamics._role_noun(:cell) == "a cell variable"
    e = dx_build_error(
        quote
            @potts_model DxRole begin
                @kinds medium A B
                @variables rest(link) = 12.0
                @relationship bond(cell, cell) capacity = 2
                @lattice Lattice((16, 16))
                @energy cells => (volume - 9.0)^2
                @transition cells(A) => B when = mcs == 2, rest => 1.0
                @sweep Metropolis(; temperature = 1.0)
            end
            mtkcompile(DxRole(; name = :m))
        end
    )
    msg = sprint(showerror, e)
    @test occursin("`rest` is a link variable", msg) || (println(msg); false)
end
