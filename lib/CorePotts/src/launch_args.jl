# Kernel arguments converted once. KernelAbstractions converts every argument at every
# launch (on ROCm, `rocconvert`: a walk over every field, with one entry per device array in
# the launch's list of buffers), even when the argument is already in device form. A large
# `NamedTuple` of run-constant arguments then costs host time on every launch, about 2.3 µs
# per state array on ROCm. The run-constant part is converted once at setup; a launch
# converts only its few round values.

"""
Kernel arguments that a launch converts in part: `once`, converted once (`argconvert`),
and `round`, a few values converted at every launch. A kernel reads the fields of both
as those of `merge(once, round)`. KernelAbstractions converts every argument at every
launch, a walk over all of its fields; a large `NamedTuple` of arguments costs host time
per launch even when it is already in device form, and this type's conversion skips it.

The converted arrays are not kept alive by the result: the owner of the original arguments
keeps them while the result is used.
"""
struct _LaunchArgs{X, R <: NamedTuple}
    once::X
    round::R
end

"""`args` converted once for the kernel `k`'s backend, with no round values."""
_launch_args(k, args) = _LaunchArgs(_argconvert(k, args), (;))

# KernelAbstractions' argument conversion of `args` for `k`. A `NamedTuple` is converted
# field by field through dynamic dispatch. The result is that of `argconvert(k, args)`,
# which maps the conversion over the fields too, but the compiler infers one conversion
# per field type, shared by every `NamedTuple` with a field of that type, and not one
# large conversion per `NamedTuple` type (about 0.4 s each for a pipeline's arguments on
# ROCm). The dispatch costs host time once per conversion, at setup, not per launch.
_argconvert(k, args) = KernelAbstractions.argconvert(k, args)
function _argconvert(k, @nospecialize(args::NamedTuple))
    vals = Any[_argconvert_field(k, getfield(args, i)) for i in 1:nfields(args)]
    return NamedTuple{keys(args)}(Tuple(vals))
end
_argconvert_field(k, @nospecialize(x)) = KernelAbstractions.argconvert(k, x)

"""
    _launch_context(kernel, L)

The context argument that KernelAbstractions passes to `kernel.f` in a launch over `L` work
items in workgroups of `L`: its type holds the launch mode (the index type, a linear or an
N-d grid) and the sub-groups, as in the launch itself. The device extensions compile
`kernel.f(ctx, args...)` with it for their occupancy queries (`_concurrent_groups`), so
the kernel they query is the one the launches run.
"""
function _launch_context(k, L)
    KA = KernelAbstractions
    nd, groupsize, iterspace, _ = KA.launch_config(k, L, L)
    launch = KA.select_launch(k, groupsize, iterspace)
    return KA.mkcontext(k, nd, iterspace, launch; subgroups = KA.kernel_subgroups(k))
end

"""
    _max_group(backend, kernel, L, args) -> Int

The largest workgroup of the compiled `kernel` with the argument `args` on `backend`
(`KernelInterface.max_work_group_size` of the kernel that a launch over `L` work items in
workgroups of `L` runs; on every backend, and below the device's limit when the kernel's
registers or memory hold it there, as on Metal). Compiles that kernel through
KernelAbstractions' own path, so its launches find it compiled.
"""
function _max_group(backend, k, L, args)
    KA = KernelAbstractions
    _, tt = KA.prepare_arguments(backend, k.f, _launch_context(k, L), (args,))
    kf = KernelInterface.kernel_function(backend, k.f, tt; KA.compiler_options(k)...)
    return KernelInterface.max_work_group_size(kf)
end

"""The converted arguments `a` with the round values `round` (a `NamedTuple`)."""
_with_round(a::_LaunchArgs, round::NamedTuple) = _LaunchArgs(getfield(a, :once), round)

function Adapt.adapt_structure(to, a::_LaunchArgs)
    return _LaunchArgs(getfield(a, :once), Adapt.adapt(to, getfield(a, :round)))
end

@inline function Base.getproperty(a::_LaunchArgs, k::Symbol)
    r = getfield(a, :round)
    return isdefined(r, k) ? getfield(r, k) : getproperty(getfield(a, :once), k)
end
Base.propertynames(a::_LaunchArgs) =
    (propertynames(getfield(a, :once))..., propertynames(getfield(a, :round))...)

# Arguments converted once follow their owner's host objects: before each round the objects
# they were converted from, and the task that converted them, are compared by identity
# with the current ones (`_launch_holds`), and a difference converts them again, past an
# inference barrier. The objects have concrete types, so `===` compiles to one compare per
# leaf: a pointer compare per array or other mutable object, a value compare per bits
# field, with no `jl_egal` call and no allocation.
#
# A `deepcopy` copies the converted arguments as they are: pointers to the original's
# arrays, on the CPU too (KernelAbstractions 0.10 converts an `Array` to a device pointer).
# On a device the identity check then fails, because GPUArrays copies a device array at
# each reference (its `deepcopy_internal` ignores the `IdDict`). On the CPU the copy's
# objects are consistent among themselves, so the check alone would pass and the copy
# would write into the original's arrays: every owner of converted arguments gives its
# copy a task that never runs (`_never_current`, in its `deepcopy_internal`), so the copy's
# first launch converts again from its own objects.
#
# A device queue is per task (AMDGPU), and a backend orders its queues through the launches
# that pass its arrays: a launch takes them over on its task's queue, after the queue that
# last wrote them (AMDGPU: `take_ownership!`). Arguments converted once skip that, and so
# does their conversion. So a reconversion first hands the arrays over (`_handoff!`).

"""Whether arguments converted from the host objects `launch` in the task `task` still
hold for the current objects `now` in the current task."""
@inline _launch_holds(launch, task::Task, now) = task === current_task() && launch === now

"""A task that never runs, so never the current one: the task of a deep copy's converted
arguments, which `_launch_holds` then rejects."""
_never_current() = Task(Returns(nothing))

"""The generic `deepcopy` of `x` (a mutable owner of converted arguments with a field
`task`), whose task is `_never_current()`: its first launch converts again."""
function _deepcopy_unconverted(x, d::IdDict)
    haskey(d, x) && return d[x]
    y = invoke(Base.deepcopy_internal, Tuple{Any, IdDict}, x, d)
    y.task = _never_current()
    return y
end

# an empty launch with plain arguments `a` (see `_handoff!`)
@kernel function handoff_kernel!(a)
    _ = @index(Global, Linear)
end

"""Hand the arrays of the host objects `a` over to the current task's queue on `backend`:
an empty launch with `a` as plain arguments, through the backend's own launch path."""
function _handoff!(backend, a)
    handoff_kernel!(backend)(a; ndrange = 1, workgroupsize = 1)
    return nothing
end
