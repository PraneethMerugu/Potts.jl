# Frames written to disk while a run continues (`FrameWritingCallback`), and a lazy reader
# of written frames (`PottsFrames`).
#
# At a frame, the callback copies the state (or the leaves of `save_idxs`) into one of two
# reused host buffers and hands the buffer to a writer task (`Threads.@spawn`), which
# appends it to the file and gives the buffer back. The buffers are pinned where the
# backend can (`KernelInterface.pagelock!`). The copy is `KernelInterface.copyto!`, which a
# backend may run asynchronously or not (AMDGPU 2.13 uses `hipMemcpyWithStream`, which
# blocks the host until the copy is done), followed by an event (`record_event`) that the
# writer task waits for (`wait_event`, then `synchronize`) before it writes. So the design
# moves the file write off the run's thread; whether the copy also overlaps the run is up
# to the backend. The run waits for a buffer only when both are still in use. A failure of
# the writer task is raised on the run's task at the next frame or at the end of the run
# (`FrameWriteError`); the writer task closes the writer whatever happens, and `solve!`
# stops the writer task when the run fails or is interrupted. Before the buffers are
# unpinned, the run's device queue is waited for, so that no copy is still writing into
# them. `FrameFile` writes segment files that it closes every `checkpoint` frames, so that
# a killed process keeps the frames of the closed segments (D-300).

"""
    AbstractFrameWriter

The supertype of the destinations that [`FrameWritingCallback`](@ref) writes frames to.

A writer implements:

- [`open_frames!(w, u)`](@ref open_frames!): start a new set of frames. `u` is a host
  state shaped like every frame; its values are not defined. It is called on the run's
  task when the run starts.
- [`write_frame!(w, t, u)`](@ref write_frame!): append the frame `u` (a host `CPMState`)
  saved at MCS `t`. `u` is a reused buffer, so copy what you keep before returning.
- `close(w)`: finish the frames. The default does nothing.

`write_frame!` and `close` run on the writer task, in order and never at the same time.
To be read back by [`PottsFrames`](@ref), a writer or a reader object implements
[`frame_times(source)`](@ref frame_times) and [`read_frame(source, i)`](@ref read_frame).
[`FrameFile`](@ref) is the built-in writer and reader.

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the Potts docs lists every experimental name.
"""
abstract type AbstractFrameWriter end

"""
    open_frames!(writer, u) -> nothing

Start a new set of frames in `writer`.

[`FrameWritingCallback`](@ref) calls it once per run, on the run's task. The generic
method throws an `ArgumentError` that names the missing method. For a
[`FrameFile`](@ref), the method comes from the JLD2 extension (`using JLD2`). It throws
an `ArgumentError` if the `FrameFile` already holds a run, if another `FrameFile` in this
process writes the same path, or if the path is a file. It replaces the segments of an
earlier run at the path.

# Arguments
- `writer`: an [`AbstractFrameWriter`](@ref).
- `u`: a host state shaped like every frame that follows; its values are not defined.

# Returns
- `nothing`.

See also [`write_frame!`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the Potts docs lists every experimental name.
"""
function open_frames!(w, u)
    return _no_frame_method(:open_frames!, w)
end

"""
    write_frame!(writer, t, u) -> nothing

Append the frame `u`, saved at MCS `t`, to `writer`.

[`FrameWritingCallback`](@ref) calls it on the writer task. `u` is a reused buffer: a
writer copies what it keeps. The generic method throws an `ArgumentError` that names the
missing method. For a [`FrameFile`](@ref), the method comes from the JLD2 extension
(`using JLD2`); it closes the open segment when the segment holds `checkpoint` frames.

# Arguments
- `writer`: an [`AbstractFrameWriter`](@ref).
- `t`: the MCS of the frame.
- `u`: the frame, a host `CPMState`.

# Returns
- `nothing`.

See also [`open_frames!`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the Potts docs lists every experimental name.
"""
function write_frame!(w, t, u)
    return _no_frame_method(:write_frame!, w)
end

"""
    frame_times(source) -> Vector{Int}

Return the MCS of the frames in `source`, in the order they were written.

This is part of the reader interface of [`PottsFrames`](@ref). The generic method throws
an `ArgumentError` that names the missing method. For a [`FrameFile`](@ref), the method
comes from the JLD2 extension (`using JLD2`).

# Arguments
- `source`: a [`FrameFile`](@ref) or another frame source.

# Returns
- `Vector{Int}`: the MCS of every frame.

See also [`read_frame`](@ref).
"""
function frame_times(source)
    return _no_frame_method(:frame_times, source)
end

"""
    read_frame(source, i) -> CPMState

Read the `i`-th frame of `source` as a host state.

This is part of the reader interface of [`PottsFrames`](@ref). The generic method throws
an `ArgumentError` that names the missing method. For a [`FrameFile`](@ref), the method
comes from the JLD2 extension (`using JLD2`).

# Arguments
- `source`: a [`FrameFile`](@ref) or another frame source.
- `i`: the frame number, in `1:length(frame_times(source))`.

# Returns
- `CPMState`: the frame.

See also [`frame_times`](@ref).
"""
function read_frame(source, i)
    return _no_frame_method(:read_frame, source)
end

Base.close(::AbstractFrameWriter) = nothing

"""
    FrameFile(path; checkpoint = 10)

Construct the built-in frame writer and reader: a directory at `path` of JLD2 files
(segments), each holding up to `checkpoint` frames as `CPMState`s with their MCS.

Load JLD2 (`using JLD2`) to write or read one. `PottsFrames(path)` reads the segments as
one run.

A segment is closed when it holds `checkpoint` frames, and a closed segment is not written
again. If the process is killed (a `SIGKILL`, an out-of-memory kill or a device reset), the
closed segments stay readable: the run loses at most `checkpoint` + 2 frames (the frames of
the segment that is open or closing, and the frames still in the host buffers). A crash of
the operating system can also lose data that it had not yet written to the disk. After a
normal finish, an error or an interrupt, every segment is closed.

A `FrameFile` holds one run. A second start (another `solve` with the same callback,
`reinit!`, another trajectory of an ensemble) is refused: give each run its own
`FrameFile`. In one Julia process, a second `FrameFile` at a path that another `FrameFile`
writes is also refused; give each trajectory its own path. A new `FrameFile` at the path of
an earlier, finished run replaces that run's segments.

# Arguments
- `path::AbstractString`: the directory of the segments.

# Keywords
- `checkpoint::Integer = 10`: the number of frames per segment, at least 1.

# Examples
```jldoctest
julia> using CorePotts

julia> FrameFile("run1"; checkpoint = 50)
FrameFile("run1"; checkpoint = 50)
```

See also [`FrameWritingCallback`](@ref), [`PottsFrames`](@ref).
"""
mutable struct FrameFile <: AbstractFrameWriter
    const path::String
    const checkpoint::Int
    @atomic state::Int      # 0 new, 1 writing, 2 written (set when the writing starts)
    io::Any                 # the segment open for writing, or nothing
    segment::Int            # the number of the last segment started
    count::Int              # frames in the open segment
    reader::Any             # the index and open segment of a reader (JLD2 extension)
end
function FrameFile(path::AbstractString; checkpoint::Integer = 10)
    checkpoint >= 1 || throw(
        ArgumentError("FrameFile: `checkpoint` = $checkpoint; give at least 1 frame")
    )
    return FrameFile(String(path), Int(checkpoint), 0, nothing, 0, 0, nothing)
end

function Base.show(io::IO, w::FrameFile)
    return print(io, "FrameFile(", repr(w.path), "; checkpoint = ", w.checkpoint, ")")
end

@noinline function _no_frame_method(name::Symbol, w)
    hint = if w isa FrameFile
        "FrameFile writes and reads JLD2 files: load JLD2 (`using JLD2`)"
    else
        "a frame writer implements `open_frames!`, `write_frame!` and `close`, and a frame \
            source `frame_times` and `read_frame`"
    end
    throw(ArgumentError("`$name` has no method for $(typeof(w)); $hint"))
end

"""
    FrameWriteError(error::CapturedException)

The exception raised on the run's task when writing frames failed on the writer task.

The frames written before the failure stay in the file, which is closed.

# Fields
- `error::CapturedException`: the writer's exception and its backtrace.

See also [`FrameWritingCallback`](@ref).
"""
struct FrameWriteError <: Exception
    error::CapturedException
end
function Base.showerror(io::IO, e::FrameWriteError)
    print(io, "FrameWriteError: writing frames failed on the writer task: ")
    return showerror(io, e.error)
end

# ---------------------------------------------------------------------------------------
# Device copies and their wait (KernelInterface, every backend)

# `dst` (a host buffer) gets the values of `src`: enqueued on this task's queue, finished
# once the token of `_frame_copied` is waited for (on the CPU, finished on return)
function _frame_copy_async!(backend, dst::Array, src::AbstractArray)
    KernelInterface.copyto!(backend, dst, src)
    return nothing
end
# a token for the work enqueued so far on this task's queue (`record_event`)
_frame_copied(backend) = KernelInterface.record_event(backend)
# wait (on the writer task) until the work of `token` is done: the writer's queue is
# ordered after it, then waited for
function _wait_frame_copied(backend, token)
    KernelInterface.wait_event(backend, token)
    KernelAbstractions.synchronize(backend)
    return nothing
end
# pin a host buffer for fast device copies (`pagelock!`: a no-op where it is not
# implemented), and release it. KernelInterface has no release, so the backends that pin
# release in their extension (AMDGPU)
_pin!(backend, a::Array) = (KernelInterface.pagelock!(backend, a); nothing)
_unpin!(backend, a::Array) = nothing

# ---------------------------------------------------------------------------------------
# Host buffers

"""Adaptor: each array leaf becomes an uninitialized host array of its shape, pinned for
`backend` (`_pin!`; a no-op on the CPU)."""
struct _PinnedBuffer{B}
    backend::B
end
function Adapt.adapt_storage(b::_PinnedBuffer, a::AbstractArray)
    h = Array{eltype(a)}(undef, size(a))
    # (pinning an empty array is not allowed on every backend; an empty copy needs none)
    isempty(h) || _pin!(b.backend, h)
    return h
end

# the array leaves of a state, in a fixed order (an unselected ownership is `nothing`)
function _frame_leaves(st::CPMState)
    return (
        st.ownership, values(st.cell)..., values(st.site)..., values(st.model)...,
        values(st.history)...,
    )
end

struct _LeafCopy{B, S}
    backend::B
    stats::S
end
(c::_LeafCopy)(::Nothing, ::Nothing) = nothing
function (c::_LeafCopy)(dst::Array, src::AbstractArray)
    if _ondevice(src)
        # No drain before the copy, unlike `to_host`: the library's kernels make no
        # hostcalls, and a drain would stop a truly async copy from overlapping the run
        _count_transfer!(c.stats, 0, 1, _nbytes(src))
        _frame_copy_async!(c.backend, dst, src)
    else
        copyto!(dst, src)
    end
    return nothing
end

struct _Unpin{B}
    backend::B
end
(u::_Unpin)(::Nothing) = nothing
(u::_Unpin)(a::Array) = (isempty(a) || _unpin!(u.backend, a); nothing)

# ---------------------------------------------------------------------------------------
# The callback

# One run's writing: the two buffers, the channels of free buffers and of frames to write,
# and the writer task. `failure` is set by the writer task before it closes the channels.
mutable struct _FrameSession{B, K}
    const buffers::Tuple{B, B}
    const backend::K
    const owner::UInt                   # objectid of the integrator
    const free::Channel{Int}
    const work::Channel{Tuple{Int, Int, Any}}
    task::Union{Nothing, Task}
    @atomic failure::Union{Nothing, CapturedException}
    last::Int                           # the MCS of the last frame sent
end

mutable struct _FrameWriting{W}
    const writer::W
    const saveat::Any
    const save_everystep::Bool
    const save_start::Bool
    const save_end::Bool
    const save_idxs::Any
    const lock::ReentrantLock           # makes the start of a run atomic
    times::Vector{Int}                  # the `saveat` MCS of the current run
    leaves::Any                         # the resolved `save_idxs` (or nothing)
    session::Any                        # a `_FrameSession` while a run writes, or nothing
    ended::Bool                         # a run's writing ended (no restart since)
    warned::Bool                        # the "no frames" warning of `_FrameDue` was given
end

struct _FrameDue{F}
    fw::F
end
function (d::_FrameDue)(u, t, integ)
    fw = d.fw
    if fw.session === nothing
        # a run restarted without `initialize` (`reinit!(…; reinit_callbacks = false)`)
        fw.ended && !fw.warned && _warn_no_frames(fw, t)
        return false
    end
    return fw.save_everystep || insorted(t, fw.times)
end

@noinline function _warn_no_frames(fw, t)
    fw.warned = true
    @warn "FrameWritingCallback: the run continues at MCS $t after its frames ended, and \
        writes no frames. Restart a run with `reinit!(integ)` (`reinit_callbacks = true`) \
        to write its frames"
    return nothing
end

(fw::_FrameWriting)(integ) = (_send_frame!(fw, integ); nothing)

"""
    FrameWritingCallback(writer; saveat = Int[], save_everystep = isempty(saveat),
        save_start = true, save_end = true, save_idxs = nothing)

Construct a `DiscreteCallback` that writes frames of a `PottsProblem` run to `writer`
while the run continues.

The callback saves nothing in the solution (`save_positions = (false, false)`): pass
`save_everystep = false` or `saveat` to `solve` so that the solution holds few states.

A frame is copied into one of two reused host buffers (pinned on ROCm, where the copy does
not wait for the device), and a writer task (`Threads.@spawn`) appends it to the file. The
run waits only when both buffers are still being written. Start Julia with 2 or more
threads (`julia -t 2`) to write while the run continues.

A frame is the state when the callback runs. Put this callback first in a `CallbackSet`:
then a callback that changes the state at the same MCS changes it after the frame, as it
does after the solution's save at that MCS.

A failure of the writer is raised as a [`FrameWriteError`](@ref) at the next frame or at
the end of the run. The writer is closed at the end of the run, after a writer failure and
when `solve` fails or is interrupted. A hand-driven integrator (`init` and `step!`) writes
until `solve!(integ)` ends the run; to stop early, call `terminate!(integ)` and then
`solve!(integ)`. One callback writes one run at a time; give each trajectory of an ensemble
its own callback and writer (build them in `prob_func`). Runs with derivative parts are
refused. A warning is given when `save_everystep` is on and the frames of a run are more
than 16 GiB in total. With `verbose` on, a warning is given for `saveat` times outside the
run.

# Arguments
- `writer`: a [`FrameFile`](@ref) or another [`AbstractFrameWriter`](@ref).

# Keywords
The saving keywords read as `solve`'s:
- `saveat = Int[]`: the MCS of the frames, or a positive number: a frame every that many
  MCS from `t0`.
- `save_everystep::Bool = isempty(saveat)`: write a frame at every MCS.
- `save_start::Bool = true`: write the frame at the start.
- `save_end::Bool = true`: write the frame at the end.
- `save_idxs = nothing`: the state leaves to write; `nothing` writes the whole state.

# Returns
- `DiscreteCallback`: pass it to `solve` or `init` with `callback`.

# Examples
```julia
using JLD2
cb = FrameWritingCallback(FrameFile("run1"); saveat = 0:100:10_000)
sol = solve(prob, alg; callback = cb, save_everystep = false)
frames = PottsFrames("run1"; prob)
```

See also [`PottsFrames`](@ref), [`FrameFile`](@ref).
"""
function FrameWritingCallback(
        writer; saveat = Int[], save_everystep::Bool = isempty(saveat),
        save_start::Bool = true, save_end::Bool = true, save_idxs = nothing
    )
    if saveat isa Number
        _mcs(saveat, "saveat") > 0 || throw(
            ArgumentError("`saveat`: a step of $saveat MCS; give a positive number of MCS")
        )
    else
        foreach(s -> _mcs(s, "saveat"), saveat)
    end
    fw = _FrameWriting(
        writer, saveat, save_everystep, save_start, save_end, save_idxs, ReentrantLock(),
        Int[], nothing, nothing, false, false
    )
    return DiscreteCallback(
        _FrameDue(fw), fw; initialize = _frames_initialize, finalize = _frames_finalize,
        save_positions = (false, false)
    )
end

function _frames_initialize(cb, u, t, integ)
    fw = cb.affect!
    integ isa PottsIntegrator ||
        throw(ArgumentError("FrameWritingCallback writes the frames of a PottsProblem run"))
    lock(fw.lock)
    try
        _start_frames!(fw, integ)
    finally
        unlock(fw.lock)
    end
    fw.save_start && _send_frame!(fw, integ)
    return nothing
end

# frames above this many bytes in a run with `save_everystep` get a warning
const LARGE_FRAMES_BYTES = 16 * 2^30

function _start_frames!(fw::_FrameWriting, integ)
    s = fw.session
    if s !== nothing
        s.owner == objectid(integ) || throw(
            ArgumentError(
                "this FrameWritingCallback is writing another run; give each run (each \
                    trajectory of an ensemble) its own callback and writer"
            )
        )
        # `reinit!` of the run that writes: its frames end here, the new run's start
        _finish_frames!(fw)
    end
    tangent_on(integ.ctx) isa Val{true} && throw(
        ArgumentError(
            "FrameWritingCallback: this run has derivative parts, which frames do not hold"
        )
    )
    fw.times = fw.save_everystep ? Int[] : _saveat_list(fw.saveat, integ.t, integ.tstop)
    fw.leaves = _saved_leaves(integ.prob, fw.save_idxs)
    src = _select(integ.state, fw.leaves)
    _warn_frames(fw, integ, src)
    b = _PinnedBuffer(integ.backend)
    buffers = (Adapt.adapt(b, src), Adapt.adapt(b, src))
    try
        open_frames!(fw.writer, buffers[1])
    catch err
        _unpin_buffers!(integ.backend, buffers)
        rethrow()
    end
    s = _FrameSession(
        buffers, integ.backend, objectid(integ), Channel{Int}(2),
        Channel{Tuple{Int, Int, Any}}(2), nothing, nothing, typemin(Int)
    )
    put!(s.free, 1)
    put!(s.free, 2)
    s.task = Threads.@spawn _frame_writer_loop($(fw.writer), $s)
    fw.session = s
    fw.ended = false
    fw.warned = false
    return nothing
end

# the warnings of `solve` on saves, for frames: `saveat` times outside the run, and a large
# total with `save_everystep`
function _warn_frames(fw::_FrameWriting, integ, src)
    t0, t1 = integ.t, integ.tstop
    outside = filter(t -> !(t0 <= t <= t1), fw.times)
    isempty(outside) || !integ.opts.verbose ||
        @warn "FrameWritingCallback: `saveat` times outside the run ($t0, $t1) are never \
            reached: $outside"
    fw.save_everystep || return nothing
    bytes = (t1 - t0 + 1) * Base.summarysize(src)
    bytes > LARGE_FRAMES_BYTES || return nothing
    @warn string(
        "FrameWritingCallback: this run writes ", t1 - t0 + 1, " frames, about ",
        round(bytes / 2^30; digits = 1), " GiB (every MCS: `save_everystep` is true when \
            `saveat` is empty, as in SciML). Give `saveat` or `save_idxs`"
    ) maxlog = 1
    return nothing
end

function _frames_finalize(cb, u, t, integ)
    fw = cb.affect!
    fw.session === nothing && return nothing
    fw.save_end && _send_frame!(fw, integ)
    _finish_frames!(fw)
    return nothing
end

# Copy the frame at `integ.t` into a free buffer and hand it to the writer task (once per
# MCS). Raises the writer's failure, if any.
function _send_frame!(fw::_FrameWriting, integ)
    s = fw.session::_FrameSession
    integ.t == s.last && return nothing
    (@atomic s.failure) === nothing || _finish_frames!(fw)
    if integ.t < s.last
        # a restart without `initialize`: the frames would go back in time
        _abort_frames!(fw)
        throw(
            ArgumentError(
                "FrameWritingCallback: the run went back from MCS $(s.last) to \
                    $(integ.t) without a new start of its frames; restart a run with \
                    `reinit!(integ)` (`reinit_callbacks = true`)"
            )
        )
    end
    i = try
        take!(s.free)
    catch e
        # the writer task failed and closed the channel
        e isa InvalidStateException || (_abort_frames!(fw); rethrow())
        _finish_frames!(fw)
        rethrow()
    end
    try
        map(
            _LeafCopy(integ.backend, _stats(integ)), _frame_leaves(s.buffers[i]),
            _frame_leaves(_select(integ.state, fw.leaves))
        )
        token = _frame_copied(integ.backend)
        s.last = integ.t
        put!(s.work, (i, integ.t, token))
    catch e
        e isa InvalidStateException || (_abort_frames!(fw); rethrow())
        _finish_frames!(fw)
        rethrow()
    end
    return nothing
end

# The writer task: write each frame once its copy is done, give its buffer back; close the
# writer at the end, after a failure too. Never throws: a failure is kept in the session.
function _frame_writer_loop(w::W, s::_FrameSession) where {W}
    try
        for (i, t, token) in s.work
            _wait_frame_copied(s.backend, token)
            write_frame!(w, t, s.buffers[i])
            put!(s.free, i)
        end
    catch e
        @atomic s.failure = CapturedException(e, catch_backtrace())
    finally
        try
            close(w)
        catch e
            (@atomic s.failure) === nothing &&
                (@atomic s.failure = CapturedException(e, catch_backtrace()))
        end
        close(s.free)
        close(s.work)
    end
    return nothing
end

function _unpin_buffers!(backend, buffers)
    for b in buffers
        foreach(_Unpin(backend), _frame_leaves(b))
    end
    return nothing
end

# The end of a run's writing: the writer task writes the frames sent so far and closes the
# writer; a failure of it is raised here. Does nothing when no run writes. Runs on the
# run's task: the device wait covers every copy that the run enqueued into the buffers,
# also those that the writer task never waited for (after its failure, or a copy whose
# frame was not handed over), before the buffers are unpinned and can be freed. The buffers
# are unpinned also when that wait fails.
function _finish_frames!(fw::_FrameWriting)
    s = fw.session
    s === nothing && return nothing
    fw.session = nothing
    fw.ended = true
    close(s.work)
    try
        s.task === nothing || wait(s.task)
    finally
        try
            _device_wait(s.backend)
        finally
            _unpin_buffers!(s.backend, s.buffers)
        end
    end
    f = @atomic s.failure
    f === nothing || throw(FrameWriteError(f))
    return nothing
end

# The run failed or was interrupted: the writing ends as `_finish_frames!`, and any error
# of it is logged, not raised (the run's own error is the one to see). Never throws.
function _abort_frames!(fw::_FrameWriting)
    try
        _finish_frames!(fw)
    catch e
        if e isa FrameWriteError
            @error "writing frames also failed" exception = e.error
        else
            @error "ending the frames of a failed run failed" exception = (
                e, catch_backtrace(),
            )
        end
    end
    return nothing
end

# `solve!` calls this for each callback when the run fails or is interrupted
_abort_callback!(cb) = (_abort_affect!(cb.affect!); nothing)
_abort_affect!(affect) = nothing
_abort_affect!(fw::_FrameWriting) = _abort_frames!(fw)

# ---------------------------------------------------------------------------------------
# The lazy reader

"""The frames of a source as a lazy vector: element `i` is read when it is indexed."""
struct LazyFrames{S} <: AbstractVector{Any}
    source::S
    n::Int
end
Base.size(v::LazyFrames) = (v.n,)
Base.IndexStyle(::Type{<:LazyFrames}) = IndexLinear()
function Base.getindex(v::LazyFrames, i::Int)
    @boundscheck checkbounds(v, i)
    return read_frame(v.source, i)
end

"""
    PottsFrames(path::AbstractString; prob = nothing)
    PottsFrames(source; prob = nothing)

Construct a reader of written frames that reads like a solution.

Each frame is read from disk only when it is indexed. `frames[i]` is the `i`-th frame,
`frames(t)` is the frame written at MCS `t`, `frames.t` holds the MCS of every frame and
`frames.u` holds the frames as a lazy vector. `close(frames)` closes the file. The
constructor throws an `ArgumentError` if the frames' MCS are not in order, and `frames(t)`
throws one if no frame was written at `t`.

# Arguments
- `path::AbstractString`: the directory of a [`FrameFile`](@ref). Reading it needs JLD2
  (`using JLD2`).
- `source`: any object with [`frame_times`](@ref) and [`read_frame`](@ref) methods.

# Keywords
- `prob = nothing`: the problem of the run. MakiePotts plots and videos read it to draw
  each frame's frozen sites and the lattice spacing, as for a solution.

# Fields
- `t::Vector{Int}`: the MCS of every frame.
- `u`: the frames, as a lazy vector.
- `source`: the frame source.
- `prob`: the problem given with `prob`.

# Examples
A source that is not a file only needs the reader interface:
```jldoctest
julia> using CorePotts

julia> struct TwoFrames end

julia> CorePotts.frame_times(::TwoFrames) = [0, 5];

julia> CorePotts.read_frame(::TwoFrames, i) = "frame \$i";

julia> f = PottsFrames(TwoFrames());

julia> f.t, f(5), length(f)
([0, 5], "frame 2", 2)
```

See also [`FrameWritingCallback`](@ref), [`FrameFile`](@ref).
"""
struct PottsFrames{S, P}
    source::S
    t::Vector{Int}
    u::LazyFrames{S}
    prob::P
end
function PottsFrames(path::AbstractString; prob = nothing)
    return PottsFrames(FrameFile(path); prob)
end
function PottsFrames(source; prob = nothing)
    t = Vector{Int}(frame_times(source))
    issorted(t) || throw(ArgumentError("the frames' MCS are not in order: $t"))
    return PottsFrames(source, t, LazyFrames(source, length(t)), prob)
end

Base.length(f::PottsFrames) = length(f.t)
Base.firstindex(f::PottsFrames) = 1
Base.lastindex(f::PottsFrames) = length(f.t)
Base.eachindex(f::PottsFrames) = eachindex(f.t)
Base.getindex(f::PottsFrames, i::Int) = f.u[i]
Base.getindex(f::PottsFrames, i::AbstractVector{<:Integer}) = [f.u[j] for j in i]
function Base.iterate(f::PottsFrames, i::Int = 1)
    return i > length(f) ? nothing : (f.u[i], i + 1)
end
Base.eltype(::Type{<:PottsFrames}) = Any
Base.close(f::PottsFrames) = close(f.source)

function (f::PottsFrames)(t::Real)
    r = isinteger(t) ? searchsorted(f.t, t) : 1:0
    isempty(r) && throw(
        ArgumentError(
            string(
                "frames(t): no frame was written at MCS t = ", t, "; frames at ",
                length(f.t) <= 12 ? f.t :
                    "[$(join(f.t[1:5], ", ")), …, $(join(f.t[(end - 4):end], ", "))]"
            )
        )
    )
    return f.u[first(r)]
end

function Base.show(io::IO, f::PottsFrames)
    return print(io, "PottsFrames(", length(f), " frames)")
end
function Base.show(io::IO, ::MIME"text/plain", f::PottsFrames)
    n = length(f)
    print(io, "PottsFrames: ", n, " frame", n == 1 ? "" : "s", " of ", f.source)
    n == 0 && return nothing
    return print(
        io, "\nt: ", n <= 12 ? f.t :
            "[$(join(f.t[1:5], ", ")), …, $(join(f.t[(end - 4):end], ", "))]"
    )
end
