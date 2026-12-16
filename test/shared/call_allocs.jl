# `call_allocated(f, args...)`: the bytes a warm call of `f(args...)` allocates on its own
# stack.
#
# On KernelAbstractions 0.10 a CPU launch longer than about 50 µs yields to other tasks
# while it waits (PoCL's cooperative wait), so a raw `@allocated f()` also counts the bytes
# that other tasks allocate meanwhile (one `sleep` is 112 B). `call_allocated` records every
# allocation (`Profile.Allocs`, `sample_rate = 1`) and keeps those whose stack passes
# through `_measured_call`, the `@noinline` frame that calls `f`. An allocation of `f`
# itself, at any depth, has that frame on its stack, so it counts; another task's has not
# (D-403). Used where the measured call launches a CPU kernel; a host-only call keeps
# `@allocated`.
#
# Pass the function and its arguments (`call_allocated(step!, integ)`), not a closure
# defined at the call: a closure defined at top level is a new method, and the first
# KernelAbstractions 0.10 launch after any new method re-checks its kernel cache, which
# allocates about 1 KB inside the measured call.
#
# Its self-test ("call_allocated counts what @allocated counts") checks that, with no other
# task running, both give the same bytes for a call that allocates.
using Profile: Profile

@noinline function _measured_call(f::F, args::Vararg{Any, N}) where {F, N}
    f(args...)
    return nothing
end

# whether allocation `a` was made under `_measured_call`
in_measured_call(a) = any(fr -> !fr.from_c && fr.func === :_measured_call, a.stacktrace)

# the allocations of one call of `f(args...)` under `_measured_call`. Like `@allocated`, it
# measures that one call: warm `f` first.
function measured_allocs(f::F, args::Vararg{Any, N}) where {F, N}
    Profile.Allocs.clear()
    Profile.Allocs.@profile sample_rate = 1 _measured_call(f, args...)
    r = Profile.Allocs.fetch()
    Profile.Allocs.clear()
    return filter(in_measured_call, r.allocs)
end

function call_allocated(f::F, args::Vararg{Any, N}) where {F, N}
    return sum(a -> a.size, measured_allocs(f, args...); init = 0)
end
