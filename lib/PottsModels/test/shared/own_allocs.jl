# `own_allocated(f)`: the bytes our code allocates in a warm call of `f()`.
#
# The allocations it sees are those of `measured_allocs` (test/shared/call_allocs.jl): every
# allocation made by the measured call or by our code on any thread. It drops only the
# allocations with no PottsDynamics frame, which other tasks make while a KernelAbstractions
# 0.10 CPU launch waits (D-403).
#
# Of these, `scheduler_alloc` excuses the ones the KernelAbstractions CPU launch makes in
# its own frames, written for KernelAbstractions 0.9: the task scheduler of a threaded
# launch (stack through `__run` but not through `__thread_run`, the frame that ran the work
# items), an allocation whose innermost Julia frame is in KernelAbstractions' source (about
# 400 B per launch for a kernel whose type leaves the workgroup size open), and the heap
# `@localmem`/`@private` memory of `cpu__walk_boxes!` and `cpu__walk_fold!`.
# KernelAbstractions 0.10 has no `__run` or `__thread_run`: its CPU kernels run in PoCL,
# compiled from SPIR-V, with no Julia frames. Only the rule of the innermost
# KernelAbstractions frame can still apply. An allocation in our host code has its
# innermost frame elsewhere and counts.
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
