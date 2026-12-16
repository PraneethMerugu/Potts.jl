# A short error for a kernel launch that fails to compile because model code breaks the
# plain-data rule (D-403): it reads a non-constant global, reads a constant that is not
# plain data, or a kernel argument holds a host object. The compiler's error (GPUCompiler's
# `InvalidIRError` or `KernelError`, on every backend: PoCL on the CPU, ROCm, CUDA, Metal)
# names the culprit deep in a long text. The public entries (`init`, `step!`, `solve!`)
# catch it, and `_kernel_data_error` gives a `_KernelDataError` whose first line names the
# global or the field and type, the user function with its file and line when the compiler
# gives them, and the fix. The original error and its backtrace are kept and printed below.
# Any other error is rethrown as it is. Host code only. The compiler's types are recognized
# by name, so CorePotts needs no GPUCompiler dependency; LatticeFields' field kernels do not
# use it.

# GPUCompiler's names, as of GPUCompiler 2.29.0 (src/validation.jl: `NONCONST_GLOBAL`,
# `UNSUPPORTED_CONSTANT`; src/validation.jl `check_invocation`: the `KernelError` message).
# A GPUCompiler that renames them makes the tests of "kernel data errors" fail.
const _GPUCOMPILER = :GPUCompiler
const _IR_ERROR = :InvalidIRError
const _KERNEL_ERROR = :KernelError
const _NONCONST_GLOBAL = "use of a non-constant global"
const _UNSUPPORTED_CONSTANT = "use of a constant that is not isbits, a Symbol or a type"
const _NON_BITSTYPE_ARGUMENT = "passing non-bitstype argument"

const _FIX_NONCONST = "If it holds a plain value (a number, or a tuple of numbers), \
    declare it `const`. Pass arrays through the parameters `p`."
const _FIX_CONSTANT = "Pass it through the parameters `p`."
const _FIX_CAPTURE = "Pass it through the parameters `p` instead of capturing it."
const _FIX_PARAMS = "The parameters `p` must be plain data or arrays of plain data."
const _FIX_DATA = "A kernel takes plain data or arrays of plain data."

struct _KernelDataError <: Exception
    msg::String
    original::Any
    backtrace::Any
end

function Base.showerror(io::IO, e::_KernelDataError)
    print(io, "KernelDataError: ", e.msg, "\n\nThe compiler's error:\n")
    showerror(io, e.original, e.backtrace)
    return nothing
end

# the `_KernelDataError` of `err` (thrown with backtrace `bt`), or `nothing`: rethrow `err`
@noinline function _kernel_data_error(@nospecialize(err), @nospecialize(bt))
    msg = try
        _kernel_data_message(err)
    catch
        nothing                       # an error of an unexpected shape: keep the original
    end
    return msg === nothing ? nothing : _KernelDataError(msg, err, bt)
end

function _from_gpucompiler(@nospecialize(err), name::Symbol)
    T = typeof(err)
    return nameof(T) === name && nameof(Base.moduleroot(parentmodule(T))) === _GPUCOMPILER
end

function _kernel_data_message(@nospecialize(err))
    if _from_gpucompiler(err, _IR_ERROR)
        for (kind, bt, meta) in getfield(err, :errors)
            if kind == _NONCONST_GLOBAL
                what = meta === nothing ? "a non-constant global" :
                    "the non-constant global `$(meta)`"
                loc = _kernel_where(bt)
                return "model code that runs in a kernel reads $what$loc. " * _FIX_NONCONST
            elseif kind == _UNSUPPORTED_CONSTANT
                return "model code that runs in a kernel reads a constant that holds \
                    a `$(_short_type(meta))`$(_kernel_where(bt)): a `const` global or a \
                    value built into the model, which a kernel cannot read. " *
                    _FIX_CONSTANT
            end
        end
    elseif _from_gpucompiler(err, _KERNEL_ERROR) &&
            getfield(err, :message) == _NON_BITSTYPE_ARGUMENT
        found = _host_field(getfield(getfield(err, :job), :source).specTypes)
        found === nothing &&
            return "a kernel argument holds a host object, which is not plain data. " *
            _FIX_DATA
        path, T, inner = found
        holds = inner === nothing ? "" :
            " whose field `$(first(inner))` is a `$(_short_type(last(inner)))`"
        what = _describe_type(T)
        return "a kernel argument is not plain data: `$path` is $what$holds, a host \
            object. " * _fix_for_path(path)
    end
    return nothing
end

# the fix by the root of the argument path: the model's functions (`f`, a capture), the
# parameters (`p`), or anything else (the state, the context)
function _fix_for_path(path::String)
    root = first(split(path, '.'))
    root == "f" && return _FIX_CAPTURE
    root == "p" && return _FIX_PARAMS
    return _FIX_DATA
end

# the innermost frame of the compiler's backtrace outside Julia's Base and standard
# libraries: the user code that reads the global (a constant array is read inside Base's
# `getindex`), or the innermost frame if every frame is Julia's
function _kernel_where(bt)
    isempty(bt) && return ""
    i = findfirst(fr -> !_julia_frame(fr), bt)
    fr = bt[something(i, firstindex(bt))]
    return " (in `$(fr.func)` at $(Base.contractuser(string(fr.file))):$(fr.line))"
end
# a frame of Core, Base or a standard library. GPUCompiler builds these frames from LLVM
# debug information (name, file, line; no method instance), so the file decides: Core's and
# Base's files print as `./name.jl`; Base's source lies under this Julia's
# `share/julia/base` (next to `Sys.STDLIB`); a standard library's lies under `Sys.STDLIB`,
# or, for one compiled into the system image, under the build machine's
# `share/julia/stdlib/vX.Y`. A package in a depot (`…/share/julia/packages/…` under XDG)
# matches none of these.
function _julia_frame(fr)
    f = string(fr.file)
    startswith(f, "./") && return true
    occursin(_stdlib_dir_mark(), f) && return true
    stdlib = joinpath(normpath(Sys.STDLIB), "")
    base = joinpath(dirname(dirname(normpath(Sys.STDLIB))), "base", "")
    return startswith(f, stdlib) || startswith(f, base)
end
_stdlib_dir_mark() =
    joinpath("share", "julia", "stdlib", "v$(VERSION.major).$(VERSION.minor)", "")

# The first field, depth first through tuples, named tuples and the launch types of
# CorePotts, LatticeFields and KernelAbstractions, that is not plain data:
# `(path, type, (field, type) of its first such field, or nothing)`, or `nothing`. The
# launch arguments' `once` and `round` (`_LaunchArgs`) are left out of the path.
const _KERNEL_OWN_MODULES = (:CorePotts, :LatticeFields, :KernelAbstractions)
function _kernel_walks_into(@nospecialize(T))
    T isa DataType || return false
    (T <: Tuple || T <: NamedTuple) && return true
    return nameof(Base.moduleroot(parentmodule(T))) in _KERNEL_OWN_MODULES
end
function _host_field(@nospecialize(sig))
    sig isa DataType || return nothing
    for T in sig.parameters[2:end]          # the kernel's arguments (after its function)
        r = _host_field(T, "")
        r === nothing || return r
    end
    return nothing
end
function _host_field(@nospecialize(T), path::String)
    T isa DataType || return nothing
    for (name, FT) in zip(fieldnames(T), fieldtypes(T))
        isbitstype(FT) && continue
        p = isempty(path) ? (name in (:once, :round) ? "" : string(name)) :
            string(path, ".", name)
        if _kernel_walks_into(FT)
            r = _host_field(FT, p)
            r === nothing || return r
        else
            return (isempty(p) ? string(name) : p, FT, _first_host_field(FT))
        end
    end
    return nothing
end
function _first_host_field(@nospecialize(T))
    T isa DataType || return nothing
    (T <: Array || T <: Memory || T <: AbstractString || T <: Symbol) && return nothing
    for (name, FT) in zip(fieldnames(T), fieldtypes(T))
        isbitstype(FT) || return (name, FT)
    end
    return nothing
end

function _describe_type(@nospecialize(T))
    T isa DataType && T <: Function && startswith(string(nameof(T)), "#") &&
        return "a closure (defined in `$(parentmodule(T))`)"
    return "a `$(_short_type(T))`"
end
function _short_type(@nospecialize(T))
    s = sprint(show, T)
    length(s) <= 60 && return s
    return T isa DataType ? string(nameof(T), "{…}") : first(s, 60) * "…"
end
