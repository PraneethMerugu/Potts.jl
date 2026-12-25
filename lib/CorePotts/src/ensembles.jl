# Batched device ensembles (D-408): R trajectories of a fused `CheckerboardCPM` MCS in one
# launch of R workgroups, and their site, cell, model, copy and history phases in one
# launch each.
#
# The kernel is the solo kernel. `fused_mcs_kernel!` reads a slice marker `m`, a key source
# `keys` and a parameter source `ps` from its round values (checkerboard.jl). A solo run
# passes `_NoSlice()`, `nothing` and `nothing`, so every argument is the one in its launch
# arguments and the kernel compiles to the code it had without them. A batch passes
# `_ArenaSlice(S)`, the replicas' keys and, when their parameters differ, their converted
# parameters. Workgroup r then runs replica r: each per-replica device array is replica 1's
# array moved by (r - 1)·S bytes (`_rs`), rebuilt as a device array of the same type, so
# the generated copy functions and the atomics see the solo types; everything else (the
# context, the layout, the device functions, the law) is read in place from the one launch
# argument, as in a solo run.
#
# The arena. The per-replica arrays of the R trajectories live in one device buffer of
# R records of S bytes: replica r's record at (r - 1)·S, each array at the same offset in
# every record. `init` builds each trajectory's state, frozen mask and sweep arrays
# directly in its record (`_ArenaAlloc`), so the phases that do not batch, the lifecycle,
# the count folds, the saves and the end of the run read and write each trajectory's own
# arrays as in a solo run. A first `init` of trajectory 1 with plain arrays measures S.
#
# What a batch needs, checked on the host before the first MCS (`_batch_build`): a device
# backend with an arena (`_arena_supported`), a fused MCS (no serial pass, the blocks in
# one workgroup of at most `FUSED_GROUP_MAX`), no host callbacks and no phase that runs on
# the host (`_batch_phase_kind`), and replicas of one type, one time span and one record.
# The last check is generic: the converted launch arguments of replica r must equal those
# of replica 1 moved by `_rs`, bit for bit (apart from the key). A per-replica array that
# is not in the arena (a field runtime, a flood scratch, a lattice mask) fails it, and the
# ensemble runs with `EnsembleThreads()` instead, or is refused.

# ---------------------------------------------------------------------------------------
# The replica slice

"""The slice of a solo run: every argument is its own (`_rs(x, r, _NoSlice()) === x`)."""
struct _NoSlice end

"""The slice of a batch: replica r's per-replica arrays at (r - 1)·S bytes past replica
1's, S the arena's record size."""
struct _ArenaSlice
    S::Int
end

# the byte offset of replica r's record
@inline _roff(r, m::_ArenaSlice) = (r - 1) * m.S

# `x` of replica r: device arrays moved to replica r's record, through `NamedTuple`s,
# tuples and the state; every other value unchanged (Base `map`, no tuple recursion here)
@inline _rs(x, r, ::_NoSlice) = x
@inline _rs(x, r, m::_ArenaSlice) = _slice_device_array(x, _roff(r, m))
@inline _rs(x::NamedTuple, r, m::_ArenaSlice) = map(y -> _rs(y, r, m), x)
@inline _rs(x::Tuple, r, m::_ArenaSlice) = map(y -> _rs(y, r, m), x)
@inline function _rs(x::CPMState, r, m::_ArenaSlice)
    return CPMState(
        _rs(x.ownership, r, m), _rs(x.cell, r, m), _rs(x.site, r, m), _rs(x.model, r, m),
        _rs(x.history, r, m)
    )
end
@inline _rs(x::MaskMobility, r, m::_ArenaSlice) = MaskMobility(_rs(x.frozen, r, m), x.sites)

"""
    _slice_device_array(a, off) -> typeof(a)

The device array `a` moved by `off` bytes, of the type of `a`: the backend extensions add
a method for their device arrays (ROCm, Metal). Any other value is returned unchanged.
"""
_slice_device_array(x, off) = x

# The context of replica r: only the frozen mask is per replica. The context is not
# rebuilt otherwise: it holds tuples that a work item indexes at run time (the proposal
# offsets), read in place from the launch argument.
@inline _rs_ctx(ctx, r, ::_NoSlice) = ctx
@inline function _rs_ctx(ctx::NamedTuple, r, m::_ArenaSlice)
    return haskey(ctx, :mobility) ? _rs_mobility(ctx, ctx.mobility, r, m) : ctx
end
@inline _rs_mobility(ctx, mob, r, m) = ctx
@inline function _rs_mobility(ctx, mob::MaskMobility, r, m)
    return merge(ctx, (; mobility = _rs(mob, r, m)))
end

# The key and the parameters of replica r: the launch's own (`nothing`), or entry r of the
# replicas' vector. bounds: r ≤ R = length(keys) = length(ps), a batch launches R
# workgroups (and R columns of a batched phase).
@inline _rk(::Nothing, key, r) = key
@inline _rk(keys, key, r) = @inbounds keys[r]
@inline _rp(::Nothing, p, r) = p
@inline _rp(ps, p, r) = @inbounds ps[r]

# ---------------------------------------------------------------------------------------
# The arena

"""A run that a batch cannot hold; `EnsembleBatched` names the reason."""
struct _BatchIneligible <: Exception
    msg::String
end
Base.showerror(io::IO, e::_BatchIneligible) = print(io, "EnsembleBatched: ", e.msg)

"""
    _arena_supported(backend) -> Bool

Whether `backend` can hold a batch's arena and slice its device arrays: the device
extensions (ROCm, Metal) say so. The CPU does not batch: `SequentialCPM` under
`EnsembleThreads()` is the faster CPU ensemble.
"""
_arena_supported(backend) = false

"""
    _auto_batched_supported(backend) -> Bool

Whether `solve(ens, CheckerboardCPM(); backend)` without an ensemble algorithm may batch on
`backend`: the device extensions whose batches are tested say so (ROCm). A backend with an
arena but no tested batch (Metal) batches only with an explicit `EnsembleBatched()`.
"""
_auto_batched_supported(backend) = false

"""
    _device_free_memory(backend) -> Union{Int, Nothing}

The free device memory of `backend` in bytes, or `nothing` without a query (the device
extensions add one: ROCm).
"""
_device_free_memory(backend) = nothing

"""The most replicas in one batch: past it, more replicas do not fill the device more."""
const BATCH_REPLICA_MAX = 512

"""
    _batch_replica_max(free, S, cap) -> Int

The most replicas of `S` bytes each in one batch: `cap` when it is positive, else
`BATCH_REPLICA_MAX`; and at most half of the `free` device memory (when it is known) in
the arena. At least one.
"""
function _batch_replica_max(free, S::Integer, cap::Integer)
    n = cap > 0 ? Int(cap) : BATCH_REPLICA_MAX
    free === nothing || (n = min(n, fld(Int(free) ÷ 2, max(Int(S), 1))))
    return max(n, 1)
end

# The size of an element of `T` in an array (its stride)
_esize(::Type{T}) where {T} = Base.aligned_sizeof(T)

# The alignment of an array of `T` in the arena: 256 bytes, and a whole number of elements
# from the arena's start, so the array is the arena's memory at an element offset
_arena_align(::Type{T}) where {T} = lcm(256, max(_esize(T), 1))

"""
    _ArenaAlloc(arena, base, record)

The allocations of one trajectory's `init` in a batch's arena: its record starts at byte
`base` of `arena`, and holds at most `record` bytes. With `arena = nothing` (a sizing run)
the arrays are plain ones, and `used` and `align` measure the record (`_arena_record`).
"""
mutable struct _ArenaAlloc{A}
    const arena::A
    const base::Int
    const record::Int
    used::Int
    align::Int
end
function _ArenaAlloc(arena, base::Integer, record::Integer)
    return _ArenaAlloc(arena, Int(base), Int(record), 0, 256)
end

# the record's next array of `T` and size `dims`: its offset in the record
function _arena_take!(a::_ArenaAlloc, ::Type{T}, dims::Dims) where {T}
    isbitstype(T) || throw(
        _BatchIneligible("a state array of element type $T is not plain data")
    )
    al = _arena_align(T)
    off = cld(a.used, al) * al
    nb = prod(dims; init = 1) * _esize(T)
    a.record > 0 && off + nb > a.record && throw(
        _BatchIneligible(
            "a trajectory needs more device memory than the first ($(off + nb) bytes \
                against $(a.record)): their capacities or sizes differ"
        )
    )
    a.used = off + nb
    a.align = lcm(a.align, al)
    return off
end

"""The record size of a sizing run: its bytes, rounded up to every array's alignment."""
_arena_record(a::_ArenaAlloc) = max(cld(a.used, a.align), 1) * a.align

"""A zeroed array of `T` and size `dims` in the record (a plain one in a sizing run)."""
function _arena_zeros!(a::_ArenaAlloc, backend, ::Type{T}, dims::Dims) where {T}
    off = _arena_take!(a, T, dims)
    a.arena === nothing && return KernelAbstractions.zeros(backend, T, dims)
    # the arena is zeroed when it is made, and each byte is in one array only
    return _arena_slice_array(a.arena, T, dims, a.base + off)
end

"""A copy of the host array `x` in the record (on the backend, in a sizing run)."""
function _arena_copy!(a::_ArenaAlloc, backend, x::AbstractArray{T}) where {T}
    if a.arena === nothing
        _arena_take!(a, T, size(x))
        return _to_backend(backend, x)
    end
    y = _arena_zeros!(a, backend, T, size(x))
    copyto!(y, x)
    return y
end

"""
    _arena_slice_array(arena, T, dims, off)

The arena's memory from byte `off` as an array of `T` and size `dims`: the device
extensions derive an array of the backend's own type (`GPUArrays.derive`, `off` a
multiple of `T`'s element size, `_esize`). On the host, a reinterpreted view (for tests
of the layout).
"""
function _arena_slice_array(arena::Array{UInt8}, ::Type{T}, dims::Dims, off::Int) where {T}
    v = view(arena, (off + 1):(off + prod(dims; init = 1) * _esize(T)))
    return reshape(reinterpret(T, v), dims)
end

# The state in the record: each host array of the initial state copied into the arena
struct _ArenaAdaptor{A, B}
    alloc::A
    backend::B
end
Adapt.adapt_storage(to::_ArenaAdaptor, x::Array) = _arena_copy!(to.alloc, to.backend, x)
function Adapt.adapt_storage(::_ArenaAdaptor, x::AbstractArray)
    isbits(x) && return x
    throw(_BatchIneligible("a state array of type $(typeof(x)) cannot go in the arena"))
end

# `init`'s allocations (`_init`, `CheckerboardCache`): the plain ones without an arena
_alloc_state(::Nothing, backend, u0) = _to_backend(backend, deepcopy(u0))
function _alloc_state(a::_ArenaAlloc, backend, u0)
    return Adapt.adapt(_ArenaAdaptor(a, backend), deepcopy(u0))
end
_alloc_mobility(::Nothing, backend, m) = _backend_mobility(backend, m)
_alloc_mobility(a::_ArenaAlloc, backend, m::AllMobile) = m
function _alloc_mobility(a::_ArenaAlloc, backend, m::MaskMobility)
    return MaskMobility(_arena_copy!(a, backend, m.frozen), nothing)
end
function _alloc_zeros(::Nothing, backend, ::Type{T}, n) where {T}
    return KernelAbstractions.zeros(backend, T, n)
end
function _alloc_zeros(a::_ArenaAlloc, backend, ::Type{T}, n) where {T}
    return _arena_zeros!(a, backend, T, (Int(n),))
end

# ---------------------------------------------------------------------------------------
# The ensemble algorithm and its refusals

"""
    EnsembleBatched(; fallback = false)

A SciML ensemble algorithm that runs the trajectories of a `CheckerboardCPM` ensemble on a
device as one batch: each MCS of all of them is one kernel launch, with one workgroup per
trajectory, and each of their site, cell, model, copy and history phases is one launch.
Their states live in one device buffer.

A batch needs:
- a device backend with batch support (ROCm; Metal untested);
- a lattice whose blocks fit in one workgroup (at most `FUSED_GROUP_MAX` blocks, so one
  launch per MCS) and a model without the serial pass;
- no `callback` and no phase that runs on the host (`HostPhase`, an adaptive ODE);
- trajectories of one type, time span and size: a `prob_func` may change the seed and the
  parameter values, not the capacity or the parameter types.

Each trajectory is the run that `EnsembleThreads()` makes, with its own random stream. A
model whose copies read cells that other work items write is not repeatable on a device
(D-370), so such a trajectory can differ from a solo run of it in individual copies.

A phase without a batched form (a field phase, a lifecycle, a conversion, a cell
reduction) runs once per trajectory, one after another. Such a model can run slower in a
batch than with `EnsembleThreads()`.

`solve(ens, CheckerboardCPM(); backend)` without an ensemble algorithm batches only when
the whole MCS order batches: on ROCm (Metal is untested and needs an explicit
`EnsembleBatched()`), with at least two trajectories, no callback, and only sweeps and
site, cell, model, copy and history phases that batch (no active lifecycle). Every other
ensemble runs with `EnsembleThreads()`.

A batch holds at most `$(BATCH_REPLICA_MAX)` trajectories, and at most as many as half of
the free device memory holds (ROCm). A larger set of trajectories (SciMLBase's
`batch_size`) runs as consecutive batches, in order; `output_func`, `reduction` and
`batch_size` see the trajectories as without the split.

When a trajectory ends early (a failed status, `maxiters`), the batch stops, and the
other trajectories finish their runs concurrently, one task each, as with
`EnsembleThreads()`.

# Keywords
- `fallback = false`: with `true`, an ensemble that cannot batch runs with
  `EnsembleThreads()`; with `false` it throws an `ArgumentError` that names the reason.
  The check builds the trajectories first, so a fallback calls `prob_func` and `rng_func`
  again for the trajectories that it had already built.

# Examples
```julia
ens = EnsembleProblem(prob)
sol = solve(ens, CheckerboardCPM(), EnsembleBatched(); backend, trajectories = 64,
            saveat = 100)
```

See also [`CheckerboardCPM`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
struct EnsembleBatched <: SciMLBase.BasicEnsembleAlgorithm
    fallback::Bool
    # private: the default's choice (a batch only when the whole MCS order batches), and
    # the most replicas in one batch (0: `BATCH_REPLICA_MAX` and the device memory)
    auto::Bool
    cap::Int
end
EnsembleBatched(; fallback::Bool = false) = EnsembleBatched(fallback, false, 0)

"""How a phase runs in a batch: `:batched` (one launch for every replica), `:replica` (once
per replica, on its own arrays) or `:refuse` (no batch: the phase runs on the host). A
package adds methods for its own phase types."""
_batch_phase_kind(ph) = :replica
_batch_phase_kind(::HostPhase) = :refuse
const _BatchedPhase = Union{SitePhase, CellPhase, ModelPhase, CopyPhase, HistoryPush}
_batch_phase_kind(::_BatchedPhase) = :batched

# the reason a backend cannot batch, or `nothing`
function _batch_backend_refusal(backend)
    Exec.ishost(backend) && return "the $(Exec.backend_name(backend)) backend runs \
        trajectories with `EnsembleThreads()` (a batch is for a device)"
    _arena_supported(backend) && return nothing
    return "the $(Exec.backend_name(backend)) backend has no batch support"
end

# the reason the solve keywords `kw` (a NamedTuple) prevent a batch, or `nothing`
function _batch_kwargs_refusal(kw::NamedTuple)
    get(kw, :checkpoint, nothing) === nothing ||
        return "a run from a `checkpoint` does not batch"
    cb = get(kw, :callback, nothing)
    (cb === nothing || isempty(_callbacks(cb))) && return nothing
    return "a `callback` runs on the host after every MCS of each trajectory"
end

# the reason the MCS order of `phases` prevents a batch, or `nothing`
function _batch_phase_refusal(phases::Phases)
    for e in phases.mcs
        r = _entry_refusal(e)
        r === nothing || return r
    end
    return nothing
end
_entry_refusal(e) = nothing
function _entry_refusal(e::Repeat)
    for x in e.entries
        r = _entry_refusal(x)
        r === nothing || return r
    end
    return nothing
end
function _entry_refusal(e::Tuple)
    for ph in e
        _batch_phase_kind(ph) === :refuse && return "the phase \
            $(nameof(typeof(ph))) runs on the host"
    end
    return nothing
end

# The reason the default does not batch the MCS order of `f` (its phases, its lifecycle),
# or `nothing`: every entry must batch (a sweep, a phase of `:batched` kind, a `Repeat` of
# them, a lifecycle entry only without a lifecycle)
function _auto_order_refusal(f)
    for e in f.phases.mcs
        r = _auto_entry_refusal(e, f.lifecycle)
        r === nothing || return r
    end
    return nothing
end
_auto_entry_refusal(e, lifecycle) = "the MCS entry $(nameof(typeof(e))) does not batch"
_auto_entry_refusal(::SweepPhase, lifecycle) = nothing
_auto_entry_refusal(::LifecyclePhase, ::Nothing) = nothing
function _auto_entry_refusal(::LifecyclePhase, lifecycle)
    return "the lifecycle runs once per trajectory"
end
function _auto_entry_refusal(e::Repeat, lifecycle)
    for x in e.entries
        r = _auto_entry_refusal(x, lifecycle)
        r === nothing || return r
    end
    return nothing
end
function _auto_entry_refusal(e::Tuple, lifecycle)
    for ph in e
        _batch_phase_kind(ph) === :batched ||
            return "the phase $(nameof(typeof(ph))) runs once per trajectory"
    end
    return nothing
end

# the reason an integrator (the sizing run's) prevents a batch, or `nothing`
function _batch_integ_refusal(ig::PottsIntegrator)
    isempty(ig.callbacks) ||
        return "a `callback` runs on the host after every MCS of each trajectory"
    c = ig.cache
    c isa CheckerboardCache || return "only `CheckerboardCPM` batches"
    _serial_pass(c.serial, c.args.f) &&
        return "the model's copies go through the serial pass (whole-cell connectivity)"
    c.group > 0 || return "the lattice's $(nblocks(c.layout)) blocks do not fit in one \
        workgroup (at most $FUSED_GROUP_MAX, and the compiled kernel's limit)"
    return nothing
end

"""
The ensemble that `solve(ens, alg; backend)` runs without an ensemble algorithm: a
batch (`EnsembleBatched` with `fallback` and `auto`) for a `CheckerboardCPM` ensemble of
at least two trajectories on a device whose batches are tested
(`_auto_batched_supported`), without callbacks, and whose whole MCS order batches
(`_auto_order_refusal`); `EnsembleThreads()` otherwise. In a batch, `auto` also needs the
phases to run as batched launches (`_EnsembleBatch.phases`), else it falls back.
"""
function _default_ensemble(prob, alg, backend, kw::NamedTuple)
    alg isa CheckerboardCPM || return EnsembleThreads()
    get(kw, :trajectories, 1) >= 2 || return EnsembleThreads()
    _batch_backend_refusal(backend) === nothing || return EnsembleThreads()
    _auto_batched_supported(backend) || return EnsembleThreads()
    _batch_kwargs_refusal(kw) === nothing || return EnsembleThreads()
    p = prob.prob
    p isa PottsProblem || return EnsembleThreads()
    _batch_kwargs_refusal(p.kwargs) === nothing || return EnsembleThreads()
    _auto_order_refusal(p.f) === nothing || return EnsembleThreads()
    return EnsembleBatched(true, true, 0)
end

# ---------------------------------------------------------------------------------------
# The batch

"""
    _EnsembleBatch

R trajectories stepped together: their integrators (`integs`, built in `arena`), the
slice `m`, their keys and (when they differ) converted parameters as device vectors in
kernel form (`keys`, `ps`; converted once, as the sweep's run-constant arguments, and
kept alive by `hold`), the fused workgroup `G`, whether their phases batch (`phases`),
and each trajectory's attempts of the current MCS.
"""
mutable struct _EnsembleBatch{I, A, K, PS}
    const integs::Vector{I}
    const arena::A
    const m::_ArenaSlice
    const keys::K
    const ps::PS
    const hold::Any
    const G::Int
    const phases::Bool
    const attempts::Vector{Int}
end

"""
    _batch_build(probs, alg; backend, whole = false, cap = 0, kwargs...) -> _EnsembleBatch
    _batch_build(next, R, alg; backend, whole = false, cap = 0, kwargs...) -> _EnsembleBatch

The batch of the problems `probs` (or of the first of the `R` problems `next(k)` returns,
with its extra `init` keywords: `next(k) = (prob_k, kw_k)`, called once for each `k` in
order), each initialized with `init(prob, alg; backend, kwargs...)`. The batch holds the
first `_batch_replica_max(free, S, cap)` of them (S the record size, `free` the free
device memory), all `R` when they fit. Throws a `_BatchIneligible` that names the reason
when they cannot batch; with `whole`, also when a phase of the MCS order would run once
per trajectory (`_auto_order_refusal`, `_EnsembleBatch.phases`).
"""
function _batch_build(probs::AbstractVector, alg; backend = CPU(), kwargs...)
    return _batch_build(k -> (probs[k], (;)), length(probs), alg; backend, kwargs...)
end
function _batch_build(
        next::F, R::Int, alg; backend = CPU(), whole::Bool = false, cap::Int = 0,
        kwargs...
    ) where {F}
    R >= 1 || throw(ArgumentError("a batch needs at least one trajectory"))
    (r = _batch_backend_refusal(backend)) === nothing || throw(_BatchIneligible(r))
    alg isa CheckerboardCPM || throw(_BatchIneligible("only `CheckerboardCPM` batches"))
    kw = NamedTuple(kwargs)
    (r = _batch_kwargs_refusal(kw)) === nothing || throw(_BatchIneligible(r))
    prob1, kw1 = next(1)
    (r = _batch_phase_refusal(prob1.f.phases)) === nothing || throw(_BatchIneligible(r))
    whole && (r = _auto_order_refusal(prob1.f)) !== nothing && throw(_BatchIneligible(r))
    # trajectory 1 with plain arrays measures the record (no random draw, no save)
    plan = _ArenaAlloc(nothing, 0, 0)
    sizing = init(
        prob1, alg; kw..., backend, save_start = false, verbose = false,
        _rng_seeds = false, _arena = plan
    )
    (r = _batch_integ_refusal(sizing)) === nothing || throw(_BatchIneligible(r))
    S = _arena_record(plan)
    R = min(R, _batch_replica_max(_device_free_memory(backend), S, cap))
    arena = KernelAbstractions.zeros(backend, UInt8, R * S)
    rec(k) = _ArenaAlloc(arena, (k - 1) * S, S)
    ig1 = init(prob1, alg; kw..., kw1..., backend, _arena = rec(1))
    integs = [ig1]
    for k in 2:R
        q, kwk = next(k)
        ig = init(q, alg; kw..., kwk..., backend, _arena = rec(k))
        ig isa typeof(ig1) || throw(
            _BatchIneligible("trajectory $k's run has other types than the first's")
        )
        push!(integs, ig)
    end
    B = _batch_check(integs, arena, S, backend)
    whole && !B.phases && throw(
        _BatchIneligible("the phases run once per trajectory (their context holds arrays \
            outside the arena)")
    )
    return B
end

function _batch_check(integs::Vector{I}, arena, S, backend) where {I}
    R = length(integs)
    ig1 = first(integs)
    c1 = ig1.cache
    m = _ArenaSlice(S)
    for (k, ig) in enumerate(integs)
        (
            ig.t == ig1.t && ig.tstop == ig1.tstop && ig.opts.tstops == ig1.opts.tstops &&
                ig.opts.maxiters == ig1.opts.maxiters
        ) || throw(_BatchIneligible("trajectory $k has another time span or stops"))
        ig.retcode == SciMLBase.ReturnCode.Default ||
            throw(_BatchIneligible("trajectory $k ended at its start ($(ig.retcode))"))
        sync_launch!(ig.cache, _sweep_objects(ig))
    end
    once1 = getfield(c1.args, :once)
    isbitstype(typeof(once1)) ||
        throw(_BatchIneligible("the sweep's launch arguments are not plain data"))
    for k in 2:R
        once = getfield(integs[k].cache.args, :once)
        once === _batch_once(once1, k, m, once.key) || throw(
            _BatchIneligible(
                "trajectory $k's sweep reads device arrays outside the batch's arena \
                    (a field runtime, a flood scratch or a lattice mask), or its model \
                    differs from the first's"
            )
        )
    end
    hkeys = _to_backend(backend, [ig.key for ig in integs])
    hps = _batch_parameters(integs, c1.fused, backend)
    keys = _argconvert(c1.fused, hkeys)
    ps = hps === nothing ? nothing : _argconvert(c1.fused, hps)
    G = c1.group
    a = _batch_args(c1, ig1.p, ig1.t, (1, 1), m, keys, ps)
    _max_group(backend, c1.fused, G, a) >= G || throw(
        _BatchIneligible("the batched kernel holds fewer than a workgroup's $G work items")
    )
    phases = _batch_phases_ok(integs, m, c1.fused)
    hold = (hkeys, hps)
    return _EnsembleBatch(integs, arena, m, keys, ps, hold, G, phases, zeros(Int, R))
end

# replica k's converted sweep arguments as the batched kernel reads them
function _batch_once(once, k, m, key)
    return merge(
        once, (;
            st = _rs(once.st, k, m), ctx = _rs_ctx(once.ctx, k, m), key,
            tk = _rs(once.tk, k, m), cnt = _rs(once.cnt, k, m),
            status = _rs(once.status, k, m), sl = _rs(once.sl, k, m),
        )
    )
end

# The replicas' parameters: `nothing` when every converted value is replica 1's (the
# kernel reads them from its launch argument), else a device vector of them
function _batch_parameters(integs, kernel, backend)
    cps = map(ig -> _argconvert(kernel, ig.p), integs)
    c1 = first(cps)
    all(c -> c === c1, cps) && return nothing
    (isconcretetype(eltype(cps)) && isbitstype(eltype(cps))) || throw(
        _BatchIneligible("the trajectories' parameters differ in type or are not bits")
    )
    return _to_backend(backend, cps)
end

# Whether the phases batch: the state and the context of replica k, converted, are
# replica 1's moved by `_rs`. Otherwise (the context holds per-replica arrays outside the
# arena) each phase runs once per replica.
function _batch_phases_ok(integs, m, kernel)
    conv(ig) = _argconvert(kernel, (; st = ig.state, ctx = ig.ctx))
    # a context that does not convert to device form (a host array) does not batch
    a1 = try
        conv(first(integs))
    catch err
        err isa Union{MethodError, ArgumentError} || rethrow()
        return false
    end
    isbits(a1) || return false
    for k in 2:length(integs)
        a = conv(integs[k])
        (a.st === _rs(a1.st, k, m) && a.ctx === _rs_ctx(a1.ctx, k, m)) || return false
    end
    return true
end

# The batched kernel's launch arguments for pass `part` of the MCS after `t`
function _batch_args(c::CheckerboardCache, p, t, part, m, keys, ps)
    j, np = part
    P = length(c.order)
    round = _fused_round(c, p, t, (j - 1) * P ÷ np + 1, j * P ÷ np)
    return _with_round(c.args, merge(round, (; m, keys, ps)))
end

# ---------------------------------------------------------------------------------------
# One batched MCS

"""
    _bstep!(B::_EnsembleBatch)

One MCS of every trajectory of the batch, in the model's MCS order, then each
trajectory's bookkeeping as its own `step!` does (`_after_mcs!`: the MCS count, the stops,
the saves). Enqueues without synchronizing, as `step!`.
"""
function _bstep!(B::_EnsembleBatch)
    integs = B.integs
    for k in eachindex(integs)
        ig = integs[k]
        @inbounds B.attempts[k] = ig.nmobile * ig.f.attempts    # length(attempts) = R
    end
    _brun_mcs!(B, first(integs).f.phases.mcs)
    for k in eachindex(integs)
        _after_mcs!(integs[k], @inbounds B.attempts[k])
    end
    return nothing
end

function _brun_mcs!(B::_EnsembleBatch, t::Tuple)
    (Base.afoldl((_, e) -> (_brun_entry!(B, e, (1, 1)); nothing), nothing, t...); nothing)
end

function _brun_entry!(B::_EnsembleBatch, ::SweepPhase, part::NTuple{2, Int})
    ig = first(B.integs)
    c = ig.cache
    sync_launch!(c, _sweep_objects(ig))
    a = _batch_args(c, ig.p, ig.t, part, B.m, B.keys, B.ps)
    c.fused(a; ndrange = B.G * length(B.integs), workgroupsize = B.G)
    foreach(x -> (_stats(x).launches += 1; nothing), B.integs)
    return nothing
end
function _brun_entry!(B::_EnsembleBatch, e::LifecyclePhase, part::NTuple{2, Int})
    foreach(ig -> _run_entry!(ig, e), B.integs)
    return nothing
end
function _brun_entry!(B::_EnsembleBatch, r::Repeat, part::NTuple{2, Int})
    n = r.n
    for j in 1:n
        Base.afoldl(
            (_, e) -> (_brun_entry!(B, e, (j, n)); nothing), nothing, r.entries...
        )
    end
    return nothing
end
function _brun_entry!(B::_EnsembleBatch, phases::Tuple, part::NTuple{2, Int})
    _each(ph -> _brun_phase!(B, ph, part), phases)
    return nothing
end

# A phase of every replica: once per replica, on its own arrays
function _brun_phase!(B::_EnsembleBatch, ph::P, part) where {P}
    for ig in B.integs
        _stats(ig).launches += run_phase(
            ph, ig.state, ig.p, ig.ctx, ig.key, ig.t, ig.backend, _stats(ig), part
        )
    end
    return nothing
end
# one launch for every replica: the phase's body on replica r's slice, key and parameters
function _brun_batched!(B::_EnsembleBatch, body::BD, f!::F, n::Int) where {BD, F}
    ig = first(B.integs)
    n > 0 && Exec.launch_batched!(
        ig.backend, _replica_body!, n,
        (body, f!, ig.state, ig.p, B.ps, ig.ctx, ig.key, B.keys, ig.t, B.m),
        length(B.integs)
    )
    foreach(x -> (_stats(x).launches += n > 0; nothing), B.integs)
    return nothing
end
function _brun_phase!(B::_EnsembleBatch, ph::SitePhase{F}, part) where {F}
    B.phases || return invoke(_brun_phase!, Tuple{_EnsembleBatch, Any, Any}, B, ph, part)
    return _brun_batched!(B, _site_phase_body!, ph.f!, nsites(first(B.integs).ctx.lattice))
end
function _brun_phase!(B::_EnsembleBatch, ph::CellPhase{F}, part) where {F}
    B.phases || return invoke(_brun_phase!, Tuple{_EnsembleBatch, Any, Any}, B, ph, part)
    return _brun_batched!(B, _cell_phase_body!, ph.f!, ncells(first(B.integs).state))
end
function _brun_phase!(B::_EnsembleBatch, ph::ModelPhase{F}, part) where {F}
    B.phases || return invoke(_brun_phase!, Tuple{_EnsembleBatch, Any, Any}, B, ph, part)
    return _brun_batched!(B, _model_phase_body!, ph.f!, 1)
end

# array-only bodies (copies, history pushes) on replica r's slice of every array argument
function _brun_arrays!(B::_EnsembleBatch, body::BD, n::Int, args::A) where {BD, A}
    ig = first(B.integs)
    n > 0 && Exec.launch_batched!(
        ig.backend, _replica_arrays_body!, n, (body, B.m, args...), length(B.integs)
    )
    return nothing
end
function _brun_phase!(B::_EnsembleBatch, ph::CopyPhase, part)
    B.phases || return invoke(_brun_phase!, Tuple{_EnsembleBatch, Any, Any}, B, ph, part)
    st = first(B.integs).state
    dst, src = ph.dst(st), ph.src(st)
    length(dst) >= length(src) || throw(
        DimensionMismatch("destination has $(length(dst)) elements, the source \
            $(length(src))")
    )
    _brun_arrays!(B, _copy_body!, length(src), (dst, src))
    foreach(x -> (_stats(x).launches += 1; nothing), B.integs)
    return nothing
end
function _brun_phase!(B::_EnsembleBatch, ph::HistoryPush, part)
    B.phases || return invoke(_brun_phase!, Tuple{_EnsembleBatch, Any, Any}, B, ph, part)
    ig = first(B.integs)
    st = ig.state
    ring, s = ph.ring(st), ph.src(st)
    size(ring)[1:(end - 1)] == size(s) || throw(
        DimensionMismatch(
            "history ring $(size(ring)) does not match its source $(size(s)) plus a \
                    depth axis"
        )
    )
    depth = size(ring, ndims(ring))
    n = length(s)
    slot = mod1(ig.t + 1, depth)
    if ph.births === nothing
        _brun_arrays!(B, _history_body!, n, (ring, s, slot, n))
    else
        stamp, gen = ph.births(st), st.cell.generation
        (size(s, ndims(s)) == length(gen) == length(stamp)) || throw(
            DimensionMismatch(
                "the birth stamp ($(length(stamp))) and the cell quantity's last axis \
                    ($(size(s, ndims(s)))) need one entry per cell slot ($(length(gen)))"
            )
        )
        if n > 0
            m = n ÷ length(gen)
            _brun_arrays!(
                B, _history_births_body!, n, (ring, s, stamp, gen, slot, depth, n, m)
            )
            _brun_arrays!(B, _copy_body!, length(gen), (stamp, gen))
        end
    end
    foreach(x -> (_stats(x).launches += 1; nothing), B.integs)
    return nothing
end

# The batched phase bodies: work item `(i, r)` runs the solo body of item `i` on replica
# r's state slice, context, parameters and key (`_rs`, `_rs_ctx`, `_rp`, `_rk`)
@inline function _replica_body!(
        i, r, body::BD, f!::F, st, p, ps, ctx, key, keys, mcs, m
    ) where {BD, F}
    body(i, f!, _rs(st, r, m), _rp(ps, p, r), _rs_ctx(ctx, r, m), _rk(keys, key, r), mcs)
    return nothing
end
@inline function _replica_arrays_body!(
        i, r, body::BD, m, args::Vararg{Any, N}
    ) where {BD, N}
    body(i, map(x -> _rs(x, r, m), args)...)
    return nothing
end

# ---------------------------------------------------------------------------------------
# A batch's run

"""
    _batch_solve!(B::_EnsembleBatch) -> Vector{PottsSolution}

Run the batch to its end: batched MCS while every trajectory runs on, then each one to
its own end as `solve!` does, with the end of the run of each. When a trajectory's run
ends early (a failed status, `maxiters`), the batch stops: after a device wait, the
trajectories finish concurrently, one task each, as with `EnsembleThreads()` (each
writes only its own record of the arena).
"""
function _batch_solve!(B::_EnsembleBatch)
    integs = B.integs
    ig1 = first(integs)
    kerr = nothing
    try
        while ig1.t < _final_stop(ig1) && _batch_running(integs)
            _bstep!(B)
        end
    catch err
        # past an inference barrier, as `_solve!`
        kerr = Base.invokelatest(_kernel_data_error, err, catch_backtrace())
        kerr === nothing && rethrow()
    end
    kerr === nothing || throw(kerr)
    # every trajectory at its final stop: only the end of each run is left
    _batch_running(integs) && return map(solve!, integs)
    # the batch's launches are on this task's queue; the tasks wait on their own
    _device_wait(ig1.backend)
    tasks = map(ig -> Threads.@spawn(solve!(ig)), integs)
    return map(_fetch_unwrapped, tasks)
end
function _fetch_unwrapped(t::Task)
    try
        return fetch(t)
    catch err
        err isa TaskFailedException && throw(err.task.exception)
        rethrow()
    end
end
function _batch_running(integs)
    for ig in integs
        ig.retcode == SciMLBase.ReturnCode.Default || return false
    end
    return true
end

# ---------------------------------------------------------------------------------------
# SciML

# The `solve` keywords of trajectory `ctx.sim_id` as SciMLBase passes them (its RNG mode:
# `rng` for a `PottsProblem`), and its progress name
function _trajectory_kwargs(mode, rng, seed, ctx, kw)
    r = if mode === Val(:rng)
        (; rng)
    elseif mode === Val(:seed) && seed !== nothing
        (; seed)
    else
        (;)
    end
    get(kw, :progress, false) || return r
    name = get(kw, :progress_name, "Ensemble")
    i = ctx.sim_id
    return merge(r, (; progress_name = "$name #$i", progress_id = Symbol("SciMLBase_$i")))
end

_rng_snapshot(rng) = applicable(copy, rng) ? copy(rng) : rng

function _output(prob, sol, ctx)
    x = prob.output_func(sol, ctx)
    x isa Tuple && return x
    @warn "output_func should return (out,rerun). See docs for updated details"
    return (x, false)
end

# The trajectories `II` as consecutive batches of at most `_batch_replica_max` replicas, in
# order (or, past a refusal, as `EnsembleThreads()` with `fallback = true`); the outputs
# of `output_func`, a requested rerun as a solo run.
function SciMLBase.solve_batch(
        prob::SciMLBase.AbstractEnsembleProblem, alg::AbstractCPMAlgorithm,
        ens::EnsembleBatched, II, pmap_batch_size, ensemble_rng_state;
        worker_id = 0, kwargs...
    )
    kw = NamedTuple(kwargs)
    sim_seeds, mode = ensemble_rng_state.sim_seeds, ensemble_rng_state._solve_rng_mode
    rng_func, master = ensemble_rng_state.rng_func, ensemble_rng_state.master_rng
    R = length(II)
    ctxs = Vector{Any}(undef, R)
    # each trajectory's random stream after its `init` drew its seed, for a rerun: the
    # default `rng_func` hands every trajectory the one task-local RNG, which the next
    # trajectory reseeds before a rerun runs
    snaps = Vector{Any}(undef, R)
    function next(k)
        if k > 1 && !isassigned(snaps, k - 1)
            snaps[k - 1] = _rng_snapshot(ctxs[k - 1].rng)
        end
        i = II[k]
        seed = sim_seeds === nothing ? nothing : sim_seeds[i]
        rng = rng_func(EnsembleContext(i, 1, worker_id, seed, nothing, master))
        ctx = EnsembleContext(i, 1, worker_id, seed, rng, master)
        ctxs[k] = ctx
        base = prob.safetycopy ? deepcopy(prob.prob) : prob.prob
        return prob.prob_func(base, ctx), _trajectory_kwargs(mode, rng, seed, ctx, kw)
    end
    outs = Vector{Any}(undef, R)
    lo = 1
    while lo <= R
        B = try
            _batch_build(
                k -> next(lo + k - 1), R - lo + 1, alg; kw..., whole = ens.auto,
                cap = ens.cap
            )
        catch err
            err isa _BatchIneligible || rethrow()
            ens.fallback || throw(
                ArgumentError(
                    "EnsembleBatched: $(err.msg); run this ensemble with \
                        `EnsembleThreads()` (or `EnsembleBatched(; fallback = true)`)"
                )
            )
            # the trajectories from `lo` on (a refusal comes at the first batch, before
            # any trajectory ran, unless a later one differs from the first)
            rest = SciMLBase.solve_batch(
                prob, alg, EnsembleThreads(), II[lo:R], pmap_batch_size,
                ensemble_rng_state; worker_id, kwargs...
            )
            outs[lo:R] .= rest
            break
        end
        n = length(B.integs)
        hi = lo + n - 1
        snaps[hi] = _rng_snapshot(ctxs[hi].rng)
        @debug "EnsembleBatched: $n replicas of $(B.G) work items in one launch per MCS"
        sols = _batch_solve!(B)
        for k in lo:hi
            sol = sols[k - lo + 1]
            outs[k] = _batch_output(prob, alg, sol, ctxs[k], snaps[k], mode, kw)
        end
        lo = hi + 1
    end
    return [x for x in outs]    # the outputs' own element type, as a `map` gives
end

# trajectory `ctx.sim_id`'s output, a requested rerun as a solo run from its random
# stream after its `init` (`snap`)
function _batch_output(prob, alg, sol, ctx, snap, mode, kw)
    out, rerun = _output(prob, sol, ctx)
    while rerun
        ctx = EnsembleContext(
            ctx.sim_id, ctx.repeat + 1, ctx.worker_id, ctx.sim_seed, snap, ctx.master_rng
        )
        base = prob.safetycopy ? deepcopy(prob.prob) : prob.prob
        q = prob.prob_func(base, ctx)
        tk = _trajectory_kwargs(mode, ctx.rng, ctx.sim_seed, ctx, kw)
        out, rerun = _output(prob, solve(q, alg; kw..., tk...), ctx)
    end
    return out
end
