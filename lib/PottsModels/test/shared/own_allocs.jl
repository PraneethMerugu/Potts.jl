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
using Profile: Profile

function own_allocated(f::F) where {F}
    f()                                                      # compile, warm the caches
    Profile.Allocs.clear()
    Profile.Allocs.@profile sample_rate = 1 f()
    r = Profile.Allocs.fetch()
    Profile.Allocs.clear()
    return sum(a -> scheduler_alloc(a) ? 0 : a.size, r.allocs; init = 0)
end

function scheduler_alloc(a)
    launch = false
    for fr in a.stacktrace                                   # innermost frame first
        fr.from_c && continue
        name = string(fr.func)
        name == "__thread_run" && return false
        launch |= name == "__run" && occursin("KernelAbstractions", string(fr.file))
    end
    return launch
end
