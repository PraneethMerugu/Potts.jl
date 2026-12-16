# `own_allocated(f)`: the bytes our code allocates in a warm call of `f()`.
#
# The zero-allocation rule covers our code. The task scheduler of a threaded
# KernelAbstractions CPU launch (its tasks, closures, channels and locks) is allowed to
# allocate. Under `julia -t 1` a launch spawns nothing, so there the result is all the
# bytes `@allocated` sees.
#
# Every allocation is recorded (`sample_rate = 1`). One is the scheduler's when its stack
# passes through KernelAbstractions' `__run` but not through `__thread_run`, the frame
# that runs the work items. An allocation in a kernel body is under `__thread_run`, so it
# counts. If KernelAbstractions renames these functions, no allocation is excused, and a
# threaded run fails instead of hiding ours.
#
# KernelAbstractions' CPU launch path itself allocates for a kernel whose type leaves the
# workgroup size open, as the kernels of the lifecycle and `@convert_sites` pipelines do
# (about 400 B per launch, at any thread count). Such an allocation is made in
# KernelAbstractions' own frames, before `__run`: its innermost Julia frame is in
# KernelAbstractions' source. It is the launch's, not ours. An allocation in a kernel body
# or in our host code has its innermost frame elsewhere, so it still counts.
#
# The site walk's box pass (`_walk_boxes!`) and fold (`_walk_fold!`) also keep `@localmem`
# and `@private` memory across their barriers; with an open workgroup size,
# KernelAbstractions' CPU backend takes that memory from the heap inside `cpu__walk_boxes!`
# and `cpu__walk_fold!`, which is likewise excused.
#
# Only the allocations made under the measured call count (`measured_allocs`, the shared
# frame filter of test/shared/call_allocs.jl). On KernelAbstractions 0.10 a CPU launch
# longer than about 50 µs yields to other tasks while it waits, and their allocations are
# not ours (D-403; AUTONOMY §7.3: these checks keep their meaning, our code allocates
# nothing, and lose only other tasks' bytes).
using Profile: Profile
include(joinpath(@__DIR__, "..", "..", "..", "..", "test", "shared", "call_allocs.jl"))

function own_allocated(f::F) where {F}
    f()                                                      # compile, warm the caches
    return sum(a -> scheduler_alloc(a) ? 0 : a.size, measured_allocs(f); init = 0)
end

function scheduler_alloc(a)
    launch = false
    innermost = true
    for fr in a.stacktrace                                   # innermost frame first
        fr.from_c && continue
        name = string(fr.func)
        (name == "cpu__walk_boxes!" || name == "cpu__walk_fold!") && return true
        name == "__thread_run" && return false
        ka = occursin("KernelAbstractions", string(fr.file))
        launch |= ka && (innermost || name == "__run")
        innermost = false
    end
    return launch
end
