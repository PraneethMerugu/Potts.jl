# `call_allocated(f, args...)`: the bytes a warm call of `f(args...)` allocates, by its own
# code or by our code on any thread.
#
# On KernelAbstractions 0.10 a CPU launch longer than about 50 µs yields to other tasks
# while it waits (PoCL's cooperative wait), so a raw `@allocated f()` also counts the bytes
# that other tasks allocate meanwhile (one `sleep` is 112 B). `call_allocated` records every
# allocation (`Profile.Allocs`, `sample_rate = 1`) and keeps those whose stack has a frame
# of the call or of our packages: `_measured_call`, the `@noinline` frame that calls `f`, or
# a method of CorePotts, LatticeFields, LatticePDE, PottsDynamics or PottsModels (an inlined
# frame carries no method: then a file under one of their `src` directories). The second
# rule keeps the call's own work on other threads, which `_measured_call` is not on: the
# chunks of a threaded host loop (LatticeFields' `_host_threaded!`, thread-team workers) and
# the tasks our code spawns. An allocation of another task (Revise, Kaimon, a `sleep`
# timer) has none of these frames and is dropped (D-403). Used where the measured call
# launches a CPU kernel; a host-only call keeps `@allocated`.
#
# Pass the function and its arguments (`call_allocated(step!, integ)`), not a closure
# defined at the call: a closure defined at top level is a new method, and the first
# KernelAbstractions 0.10 launch after any new method re-checks its kernel cache, which
# allocates about 1 KB inside the measured call.
#
# Its self-tests (test/call_allocs_tests.jl) check that, with no other task running, it
# counts what `@allocated` counts: for an allocation in the call, in the chunks of a
# threaded host loop, and in a task the call spawns. `Profile.Allocs` reports an object's
# own size and `@allocated` its size in the GC, which rounds some objects up (a spawn's
# `Task`: 304 against 320 B), so a check of zero bytes is exact but a nonzero count can
# be a few bytes under `@allocated`.
using Profile: Profile

@noinline function _measured_call(f::F, args::Vararg{Any, N}) where {F, N}
    f(args...)
    return nothing
end

# our packages: an allocation with a frame of one of their methods is the measured call's
const POTTS_PACKAGES = (
    :CorePotts, :LatticeFields, :LatticePDE, :PottsDynamics, :PottsModels,
)

# the module of the method that frame `fr` runs, or `nothing` (a C frame, top-level code).
# An inlined frame may carry its `Method` rather than a method instance.
function frame_module(fr)
    li = fr.linfo
    li isa Core.CodeInstance && (li = li.def)
    li isa Core.MethodInstance && (li = li.def)
    return li isa Method ? li.module : nothing
end
# the `src` directories of our loaded packages
function potts_src_dirs()
    dirs = String[]
    for m in values(Base.loaded_modules)
        nameof(m) in POTTS_PACKAGES || continue
        d = pkgdir(m)
        d === nothing || push!(dirs, joinpath(d, "src", ""))
    end
    return dirs
end
# a frame of our code: by the module of its method, or, for an inlined frame (which carries
# no method in `Profile.Allocs` stacks), by its file under one of our packages' `src`
function potts_frame(fr, dirs)
    m = frame_module(fr)
    m === nothing || return nameof(Base.moduleroot(m)) in POTTS_PACKAGES
    f = string(fr.file)
    return any(d -> startswith(f, d), dirs)
end

# whether allocation `a` was made by the measured call: under `_measured_call`, or in our
# packages' code on any thread
function in_measured_call(a, dirs = potts_src_dirs())
    return any(a.stacktrace) do fr
        !fr.from_c && (fr.func === :_measured_call || potts_frame(fr, dirs))
    end
end

# KernelAbstractions 0.10 runs a CPU launch on the calling thread or on a thread team
# (ThreadTeams), chosen per launch from its timings (`host_schedule`). The first team launch
# in a world builds ThreadTeams' job closure for host launches (128 B); the first in the
# process also creates its slots and compiles the closure's body (about 94 KB). When that
# first team launch falls in the measured call (a lifecycle walk that a warm-up ran
# serially but the measured step ran on the team), the call counts KernelAbstractions'
# one-time bytes.
# One empty CorePotts launch of more work groups than KernelAbstractions ever runs serially
# (8192) takes the team, in the measured call's world, before the measurement. At one thread
# there is no team.
function warm_host_team()
    Threads.nthreads() > 1 || return nothing
    cp = only(m for m in values(Base.loaded_modules) if nameof(m) === :CorePotts)
    cp.handoff_kernel!(cp.KernelAbstractions.CPU())(
        Int32(0); ndrange = 2 * 8192 + 1, workgroupsize = 1
    )
    return nothing
end

# the allocations of one call of `f(args...)` that `in_measured_call` keeps. Like
# `@allocated`, it measures that one call: warm `f` first, with a plain call. A cold call
# compiles under the profiler, and `sample_rate = 1` records every allocation of the
# compiler: a CPU kernel's first launch then takes minutes.
function measured_allocs(f::F, args::Vararg{Any, N}) where {F, N}
    warm_host_team()
    Profile.Allocs.clear()
    Profile.Allocs.@profile sample_rate = 1 _measured_call(f, args...)
    r = Profile.Allocs.fetch()
    Profile.Allocs.clear()
    dirs = potts_src_dirs()
    return filter(a -> in_measured_call(a, dirs), r.allocs)
end

function call_allocated(f::F, args::Vararg{Any, N}) where {F, N}
    return sum(a -> a.size, measured_allocs(f, args...); init = 0)
end
