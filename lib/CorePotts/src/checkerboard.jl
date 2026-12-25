# Checkerboard dynamics (KernelAbstractions; CPU or GPU): the lockless block scheme
# (after Sultan et al., arXiv 2312.09317).
#
# Layout. Each axis of length L is cut into nb = max(1, L ÷ kb) blocks of k sub-regions each
# (`parts`), the k·nb sub-regions of side `base` = L ÷ k·nb or base + 1 (the first L mod
# k·nb), so a block is about kb wide and its k^d sub-regions are about b wide (`region`). A
# phase activates the same sub-region (offset o ∈ {0, …, k - 1}^d) in every block, and one
# work item per block makes its attempts there one after another: a uniform site of the
# sub-region, a uniform direction, ΔH against the live state, the acceptance draw, and on
# acceptance the write and `f.commit!` at once. Active sub-regions of two blocks are at
# least (k - 1)·b + 1 apart (with two or more blocks on an axis, base ≥ b; across a periodic
# seam too), so with (k - 1)·b ≥ read + write no two work items read or write each other's
# sites (`reach` counts a written site as read, so read ≥ write and two write regions are
# apart too). The read distance includes the window of a windowed `Global` search, so a
# search sees no concurrent write inside its box.
#
# Per MCS: P = k^d · switches phases, each drawn uniformly from the k^d offsets (with
# replacement). In a phase a work item makes n / switches attempts (n the active
# sub-region's sites; a fractional part is rounded by a draw), each at a uniform site of the
# sub-region, so every site is attempted once per MCS on average. Attempts are never
# skipped: drawing over a common box and skipping sites past a smaller sub-region's end
# bunches attempts on one site (a one-site sub-region in a 2 × 2 box got Binomial(4, 1/4)
# attempts in a row), which slowed Akeeb invasion and the OpenVT chain relaxation
# (docs/design/research/checkerboard-kinetics.md).
#
# Lockless cells. Nothing is claimed or checked, on any backend. Per-cell totals change by
# atomic adds. The context carries `lockless = true`, so
# the commit hooks that would otherwise overwrite a cell value use atomic deltas: moments
# accumulate atomically and re-center once per MCS (`recenter_kernel!`), pieces trackers add
# their changes, and an `@on_copy` write that reads its own cell value adds the difference.
#
# Live reads. The spacing separates sites, not cells: two active sites of one phase lie in
# one cell when the cell is wider than (k - 1)·region + 1, and a copy step can read cells
# away from its own two (link partners, chain neighbors, referenced cells, folds over the
# cells). Such a read sees the live value while another work item can be committing a copy
# into that cell: the value before or after that copy, or, since a commit writes the
# columns one after another, a mix of the two. So a decision can rest on a total that
# another item is changing, and the accepted ΔH need not sum to the trajectory's energy
# change. The tier-2 kinetics checks against `SequentialCPM` found no measurable effect of
# this on the CPU (D-370).
#
# The CPU. A phase launches with its workgroup size left to KernelAbstractions (D-403),
# which keeps each workgroup under its host-kernel stack cap and splits a phase of more than
# a few dozen blocks into several workgroups. It runs each workgroup's items one after
# another on one task, and at one Julia thread every workgroup of a launch in order on the
# calling task, so a phase of one workgroup, or any phase on one Julia thread, runs in block
# order. With more than one task the outcome depends on their timing, as on a device (no
# determinism, user rulings 2026-11-04, 2026-11-30 and 2026-12-16).
#
# Whole-cell searches. A copy whose decision needs the exact floods (cell-scope `pieces` off
# their fast path, a `Global` without window whose local test fails) is not decided in the
# phase: its work item lists it in its block's segment of the serial list, and one work
# item runs the list after the phase (`serial_kernel!`), block after block and each block's
# copies in draw order, against the state the phase left, with nothing in flight.
#
# Launches. On the CPU every phase is one KA launch (and the serial pass and the
# re-centering one each). On a device a phase of few blocks is a launch of a few
# microseconds, and an MCS of a small lattice is a chain of 64 of them, bound by the launch
# latency and the gaps between kernels, not by their work (#268). There, when every block
# fits in one workgroup of the compiled kernel, the whole MCS is one launch of one
# workgroup (`fused_mcs_kernel!`): work item i runs block i's stay, the phases follow one
# another in a loop with a workgroup barrier after each, and the re-centering follows the
# last phase. The phase offsets are drawn in the kernel from the same stream as on the
# host, so the blocks make the same attempts in the same phases as the per-phase launches.
# One workgroup runs on one compute unit, so the fused MCS is capped at `FUSED_GROUP_MAX`
# work items: past it a kernel heavy in registers runs slower than the per-phase launches,
# which spread each phase over several compute units.
# A model whose copies go through the serial pass keeps one launch per phase: a second copy
# of the attempt, with the exact floods, in the same kernel exceeds the AMDGPU back-end's
# register scavenger (an LLVM error) and would add its registers to every work item. The
# CPU keeps one launch per phase too: it runs a workgroup's items one after another on one
# task, so one workgroup would run the whole sweep on one thread.

struct BlockLayout{N}
    k::Int                            # sub-regions per block along each axis
    nblocks::NTuple{N, Int}
    base::NTuple{N, Int}
    rem::NTuple{N, Int}               # sub-regions of side base + 1 on the axis
    box::NTuple{N, Int}
end

# The kernels compute block numbers, block coordinates and sub-region bounds in 32 bits and
# divide by block counts and sub-region sides without a zero check (`block_coords`,
# `block_region`, `block_site`): every axis is in 1:typemax(Int32), and so are the blocks.
function BlockLayout(dims::NTuple{N, Int}, b::Int, k::Int = 2) where {N}
    (b >= 1 && k >= 1 && all(n -> 1 <= n <= typemax(Int32), dims)) || throw(
        ArgumentError(
            "BlockLayout: region $b and parts $k must be at least 1 and every axis of \
                $dims in 1:$(typemax(Int32))"
        )
    )
    nb = ntuple(d -> max(1, dims[d] ÷ (k * b)), N)
    prod(big, nb) <= typemax(Int32) || throw(
        ArgumentError("BlockLayout: $(prod(big, nb)) blocks exceed $(typemax(Int32))")
    )
    base = ntuple(d -> dims[d] ÷ (k * nb[d]), N)
    r = ntuple(d -> dims[d] - k * nb[d] * base[d], N)
    return BlockLayout{N}(k, nb, base, r, ntuple(d -> base[d] + (r[d] > 0), N))
end
boxsize(l::BlockLayout) = prod(l.box)
nblocks(l::BlockLayout) = prod(l.nblocks)

# the offset of phase `ph` (1:k^N) per axis: the base-k digits of `ph - 1` (host)
function phase_offset(l::BlockLayout{N}, ph::Int) where {N}
    return ntuple(d -> rem(div(ph - 1, l.k^(d - 1)), l.k), Val(N))
end

# block number `blk` (1-based, first axis fastest) and its coordinates `bc` (0-based), in
# 32 bits: blk ≤ nblocks ≤ typemax(Int32) (`BlockLayout`)
@inline function block_index(l::BlockLayout{N}, bc::NTuple{N, Int}) where {N}
    i = foldl(ntuple(d -> N + 1 - d, Val(N)); init = Int32(0)) do a, d
        a * (l.nblocks[d] % Int32) + bc[d] % Int32
    end
    return Int(i) + 1
end
block_coords(l::BlockLayout, blk::Int) = _coords((blk - 1) % UInt32, l.nblocks)
# one division per axis but the last, unsigned: every axis has at least one block
@inline _coords(r::UInt32, ::Tuple{Int}) = (Int(r),)
@inline function _coords(r::UInt32, nb::Tuple{Int, Int, Vararg{Int}})
    b = first(nb) % UInt32
    q = _udiv(r, b)
    return (Int(r - q * b), _coords(q, Base.tail(nb))...)
end

# the active sub-region of the block at `bc` in a phase with offset `off`: its start
# (0-based) and side per axis
@inline function block_region(
        l::BlockLayout{N}, bc::NTuple{N, Int}, off::NTuple{
            N, Int,
        }
    ) where {N}
    rs = ntuple(Val(N)) do d
        # in 32 bits: the sub-region's start and side are at most the axis (`BlockLayout`)
        j = (l.k % Int32) * (bc[d] % Int32) + off[d] % Int32   # sub-region, 0-based
        b, r = l.base[d] % Int32, l.rem[d] % Int32
        (Int(j * b + min(j, r)), Int(b + (j < r)))
    end
    return map(first, rs), map(last, rs)
end
function block_region(l::BlockLayout, blk::Int, ph::Int)
    return block_region(l, block_coords(l, blk), phase_offset(l, ph))
end

# the site of draw `r`, uniform over the sub-region with start `lo` and side `side` (a
# one-site sub-region, region 1's usual case, needs no division)
@inline function block_site(lo::NTuple{N, Int}, side::NTuple{N, Int}, r::UInt32) where {N}
    n = prod(side)
    n == 1 && return map(a -> a + 1, lo)
    # 0:n - 1, n < 2^16 (`CheckerboardCache`); with n ≥ 2 every side is at least 1
    u = bounded(r, n) % UInt32
    return ntuple(Val(N)) do d
        s = prod(ntuple(e -> e < d ? side[e] : 1, Val(N))) % UInt32
        lo[d] + Int(_urem(_udiv(u, s), side[d] % UInt32)) + 1
    end
end

# attempts in one stay: n / s, the fractional part rounded up with probability rem(n, s) / s
# (n < 2^16 sites and s ≥ 1 switches, `CheckerboardCache`)
@inline function _stay_attempts(n, s, r::UInt32)
    a, b = n % UInt32, s % UInt32
    return Int(_udiv(a, b)) + (bounded(r, s) < Int(_urem(a, b)))
end

# draw local index of attempt k (1:n; 0 draws the stay's length) in the MCS's phase number q
# (1:P): both < 2^16 (checked)
@inline _block_lid(q, k) = (q % UInt32) << 16 | (k % UInt32)

# blk ≤ nblocks: one work item per block in a phase, and the serial pass runs alone
@inline _count!(cnt, blk) = (@inbounds cnt[blk] += Int32(1); nothing)

# The serial list (`nothing` without whole-cell connectivity): the deferred copies of a
# phase, each block's draw indices in its own segment of `lid` (`cap` slots, in draw order)
# with the block's count in `filled`, the phase's total in `count`, the refusals for want of
# window (read into `stats.connectivity_deferred`), and whether a veto without window
# defers its undecided copies (`exact`). A stay makes at most `cap` attempts and lists each
# copy at most once, so filled[blk] ≤ cap.
@inline function _push_serial!(sl, blk, lid)
    # bounds: blk ≤ nblocks = length(filled); one work item per block in a phase writes it
    i = @inbounds sl.filled[blk] += UInt32(1)
    # bounds: i ≤ cap, so (blk - 1) * cap + i ≤ nblocks * cap = length(lid)
    @inbounds sl.lid[(blk - 1) * sl.cap + i] = lid
    @inbounds Atomix.@atomic sl.count[1] += UInt32(1)    # count has one entry
    return nothing
end

# One attempt. `SERIAL = false` in a phase (copies that need the floods are listed); `true`
# in the serial pass (the floods run, a veto decides at once).
@inline function block_attempt!(
        blk, st, f, p, ctx, law, key, mcs, lo, side, lid, tk, cnt, status, sl,
        ::Val{SERIAL}
    ) where {SERIAL}
    lat = ctx.lattice
    rd, ra, rs, _ = draw(key, mcs, blk, STREAM_BLOCK, lid)
    x = block_site(lo, side, rs)
    t = linear_index(lat, x)
    dir = _source_dir(rd, st.ownership, ctx, t, x)
    dir == 0 && return nothing
    # bounds: dir ∈ 1:K, K = length(ctx.proposal)
    inside, y = shift(lat, x, @inbounds ctx.proposal.offsets[dir])
    (inside && is_mobile(ctx.mobility, t)) || return nothing
    s = linear_index(lat, y)
    is_mobile(ctx.mobility, s) || return nothing
    a = @inbounds st.ownership[t]
    b = @inbounds st.ownership[s]
    a == b && return nothing
    prop = Proposal(t, s, x, dir, a, b)
    if !SERIAL && has_defer(f) && _defer(f)(st, p, prop, ctx)
        _push_serial!(sl, blk, lid)
        return nothing
    end
    f.constraint(st, p, prop, ctx) || return nothing
    dH0 = f.delta_H(st, p, prop, ctx)
    temperature = f.temperature(st, p, prop, ctx)
    T = typeof(temperature)
    dH = _effective_dH(f, dH0, temperature, st, p, prop, ctx)
    if !isfinite(dH)
        @inbounds Atomix.@atomic status[1] |= STATUS_NONFINITE     # status has 1 entry
        return nothing
    end
    _accept(law, st.ownership, ctx, prop, T(dH), temperature, uniform(T, ra)) ||
        return nothing
    # the whole-cell veto after the draw, as `SequentialCPM`
    if has_post(f)
        code = _post(f)(st, p, prop, ctx, SERIAL ? GlobalSearch() : GlobalLocal())
        if !SERIAL && code == GLOBAL_WINDOW
            # a veto without window: the serial pass decides
            if sl.exact
                _push_serial!(sl, blk, lid)
                return nothing
            end
            code = _post(f)(st, p, prop, ctx, GlobalSearch())
        end
        if code != GLOBAL_PASS
            # bounds: deferred has one entry
            code == GLOBAL_WINDOW && @inbounds Atomix.@atomic sl.deferred[1] += UInt32(1)
            return nothing
        end
    end
    # t ≤ nsites: the track has one writer per site at a time
    tk === nothing || (@inbounds tk.acc[t] += tk.track(st, p, prop, ctx, dH0))
    @inbounds st.ownership[t] = b
    f.commit!(st, p, prop, ctx)
    _count!(cnt, blk)
    return nothing
end

# one work item's stay (the block at `bc`) in phase number q (offset `off`): its attempts
# one after another; with one switch a stay makes exactly n attempts (no draw)
@inline function block_stay!(
        bc, st, f, p, ctx, law, key, mcs, layout, off, s, q, tk, cnt, status, sl
    )
    blk = block_index(layout, bc)
    lo, side = block_region(layout, bc, off)
    n = prod(side)
    m = if s == 1
        n
    else
        _stay_attempts(n, s, first(draw(key, mcs, blk, STREAM_BLOCK, _block_lid(q, 0))))
    end
    for k in 1:m
        block_attempt!(
            blk, st, f, p, ctx, law, key, mcs, lo, side,
            _block_lid(q, k), tk, cnt, status, sl, Val(false)
        )
    end
    return nothing
end

# The arguments of a work item's stay (`block_stay!` after the block coordinates) from the
# sweep's launch arguments `a` (a `_LaunchArgs`: the cache's run-constant `args` with the
# round's `p`, `mcs`, `off` and `q`). The copy functions see the number of completed MCS as
# `ctx.mcs` (`sweep_ctx`). The kernel unpacks them in its body, so a work item's loop reads
# no field of `a`: a call per work item that unpacks them costs about 10% of a CPU sweep.
function _stay_args(a)
    return (
        a.st, a.f, a.p, sweep_ctx(a.ctx, a.mcs), a.law, a.key, a.mcs, a.layout, a.off, a.s,
        a.q, a.tk, a.cnt, a.status, a.sl,
    )
end

# one work item per block, the blocks in linear order (first axis fastest)
@kernel function block_kernel!(a)
    i = @index(Global, Linear)
    block_stay!(block_coords(a.layout, i), _stay_args(a)...)
end

# the phase's listed copies, block after block in linear order and each block's in draw
# order, then the list is emptied (one work item); the walk stops after the
# last listed copy, so a phase with none reads one word
function serial_pass!(st, f, p, ctx, law, key, mcs, layout, off, tk, cnt, status, sl)
    left = Int(@inbounds sl.count[1])                    # count has one entry
    for blk in 1:length(sl.filled)
        left <= 0 && break
        m = Int(@inbounds sl.filled[blk])                # bounds: blk ≤ length(filled)
        m == 0 && continue
        lo, side = block_region(layout, block_coords(layout, blk), off)
        for i in 1:m
            # bounds: i ≤ filled[blk] ≤ cap (see `_push_serial!`)
            lid = @inbounds sl.lid[(blk - 1) * sl.cap + i]
            block_attempt!(
                blk, st, f, p, ctx, law, key, mcs, lo, side, lid, tk, cnt, status, sl,
                Val(true)
            )
        end
        @inbounds sl.filled[blk] = UInt32(0)             # bounds: blk ≤ length(filled)
        left -= m
    end
    @inbounds sl.count[1] = UInt32(0)                    # count has one entry
    return nothing
end
# the serial pass with the sweep's launch arguments `a` (as `_stay_args`)
function _serial_pass!(a)
    return serial_pass!(
        a.st, a.f, a.p, sweep_ctx(a.ctx, a.mcs), a.law, a.key, a.mcs, a.layout, a.off,
        a.tk, a.cnt, a.status, a.sl
    )
end

@kernel function serial_kernel!(a)
    _ = @index(Global, Linear)
    _serial_pass!(a)
end

# Per cell, once per MCS, with no copy in flight: the moments re-center (the commits only
# accumulate, `lockless`), and the row of the per-pair contact store drops its slots of
# count 0 (`_compact_pairs!`); c ≤ capacity
@kernel function recenter_kernel!(a)
    c = @index(Global, Linear)
    _between_sweeps!(a.st.cell, a.ctx, c)
end
@inline function _between_sweeps!(cell, ctx, c)
    _contact_pairs(ctx) === nothing || _compact_pairs!(cell, c)
    # bounds: launched over 1:capacity, the length of the cell columns
    _has_anchor(cell) && _recenter!(cell, ctx.lattice, c, @inbounds cell.volume[c])
    return nothing
end
@inline _has_anchor(::NamedTuple{K}) where {K} = :anchor in K
# whether an MCS ends with the re-centering (a type-level choice): moments with anchors, or
# the per-pair contact store
_recenters(cell, ctx) = _has_anchor(cell) || _contact_pairs(ctx) !== nothing

# The offset of phase number q (1:P) of MCS `mcs + 1`, on any backend: the draw of
# `checkerboard_mcs!` (one of the k^N offsets, `kN`) as its base-k digits (`phase_offset`)
function _drawn_offset(l::BlockLayout{N}, key, mcs, q, kN) where {N}
    r, _, _, _ = draw(key, mcs, q, STREAM_COLOR_ORDER, 2)
    return _coords(bounded(r, kN) % UInt32, ntuple(_ -> l.k, Val(N)))
end

# The arguments of a work item's stay (as `_stay_args`) in phase number `q` with offset
# `off` of a fused MCS, for replica `r` with key `key`: the per-replica arrays through the
# slice `a.m` (`_rs`), the parameters through `_rp`. A solo MCS has `m = _NoSlice()`, so
# every argument is the one in the launch arguments (ensembles.jl).
function _fused_stay_args(a, q, off, r, key)
    m = a.m
    return (
        _rs(a.st, r, m), a.f, _rp(a.ps, a.p, r), sweep_ctx(_rs_ctx(a.ctx, r, m), a.mcs),
        a.law, key, a.mcs, a.layout, off, a.s, q, _rs(a.tk, r, m), _rs(a.cnt, r, m),
        _rs(a.status, r, m), _rs(a.sl, r, m),
    )
end

# The phases `q0:q1` of MCS `mcs + 1` in one launch of one workgroup per replica (see
# "Launches" in the file header), with the round values `p`, `mcs`, `q0`, `q1` and `kN` (the
# k^N phase offsets), for a model without the serial pass. Work item i ≤ nblocks runs block
# i's stay; the barrier after each phase makes its writes visible to the workgroup before
# the next phase reads them. The loop around the barrier is uniform (its bounds are round
# values), and the local index is read inside it, so no value lives across a barrier.
# After the last phase the work items re-center the cells, `c`, `c + G`, … (G the
# workgroup size).
#
# Replicas (`EnsembleBatched`, ensembles.jl): workgroup r runs replica r, with the round
# values `m` (the slice: `_NoSlice()` for one run, `_ArenaSlice` for a batch), `keys` (the
# replicas' keys, or `nothing`: `a.key`) and `ps` (their parameters, or `nothing`: `a.p`).
# The marker types choose the code at compile time: a solo run compiles to the kernel
# without them.
@kernel function fused_mcs_kernel!(a)
    for q in (a.q0):(a.q1)
        r = @index(Group, Linear)
        i = @index(Local, Linear)
        key = _rk(a.keys, a.key, r)
        off = _drawn_offset(a.layout, key, a.mcs, q, a.kN)
        if i <= nblocks(a.layout)
            block_stay!(block_coords(a.layout, i), _fused_stay_args(a, q, off, r, key)...)
        end
        @synchronize
    end
    if _recenters(a.st.cell, a.ctx)
        r = @index(Group, Linear)
        cell = _rs(a.st.cell, r, a.m)
        c = @index(Local, Linear)
        G = prod(@groupsize())
        # bounds: c ≤ length(volume), the capacity (see `_between_sweeps!`)
        while c <= length(cell.volume)
            _between_sweeps!(cell, a.ctx, c)
            c += G
        end
    end
end

mutable struct CheckerboardCache{N, B, TK, CN, SL, K1, K2, K3, K4, L, A}
    const layout::BlockLayout{N}
    const switches::Int               # a stay makes n / switches attempts (n sites)
    const order::Vector{Int}          # the MCS's phase offsets (1:k^N), P of them
    const status::B
    const track::TK                   # `nothing`, or `(; track, acc)` (acc per site)
    # committed copies per block (Int32), folded at the read points
    const cnt::CN
    const serial::SL                  # `nothing`, or the serial list (see `_push_serial!`)
    # the lattice distance a copy reads and writes around its target
    const reach::Int
    const kernel::K1
    const serial!::K2
    const recenter!::K3
    # the fused MCS (`fused_mcs_kernel!`) and its workgroup size: 0 runs the per-phase
    # launches (`_fused_group`, chosen once at construction)
    const fused::K4
    group::Int
    # The run-constant launch arguments: `launch`, the host objects (the state, the device
    # functions, the context, the law, the key, the layout and the arrays above), and
    # `args`, the same converted once (`_LaunchArgs`) in the task `task`. `p` is a round
    # value, converted per launch, since a parameter write replaces it. `sync_launch!`
    # converts them again when the integrator's objects are no longer the ones in `launch`,
    # or when another task steps the integrator.
    launch::L
    args::A
    task::Task
end

# the sweep's run-constant arguments: `launch` (`(; st, f, ctx, law, key)`, the
# integrator's) with the cache's own layout and arrays; the context without the
# lifecycle's rebuild list (`_sweep_strip`)
function _sweep_launch(launch, layout, switches, tk, cnt, status, sl)
    return merge(
        launch,
        (; ctx = _sweep_strip(launch.ctx), layout, s = switches, tk, cnt, status, sl),
    )
end
# The run context as the sweep reads it: `ctx` without `contact_counts`, the contact counts
# that the lifecycle recomputes (`_contact_counts`). A copy updates each count through its
# relation (`commit_contact_count!` with `ctx.<relation>`, generated), and nothing in a
# sweep, the moments' re-centering or the pair rows' compaction reads the list (the name
# is reserved), so the launch leaves it out: its relations' offsets are kernel arguments
# otherwise. `integ.ctx` keeps it for the lifecycle and the phases.
_sweep_strip(ctx) = ctx
_sweep_strip(ctx::NamedTuple) = Base.structdiff(ctx, NamedTuple{(:contact_counts,)})
function _sweep_launch(c::CheckerboardCache, launch)
    return _sweep_launch(launch, c.layout, c.switches, c.track, c.cnt, c.status, c.serial)
end

# The converted arguments follow the integrator, as a field phase's binding does
# (`FieldPhase`), by the identity check of `launch_args.jl`: before each MCS the host
# objects they were converted from, and the task that converted them, are compared with
# the integrator's current ones and the current task, and a difference converts them
# again (cold, past an inference barrier) after an empty launch with the plain arguments.
#
# The state's and the context's arrays are written in place (`set_state!`, `reinit!`,
# checkpoint restore, the frozen refresh), so a run in one task converts once.
sync_launch!(cache, launch) = nothing
function sync_launch!(c::CheckerboardCache, launch)
    _launch_holds(c.launch, c.task, _sweep_launch(c, launch)) ||
        Base.invokelatest(_relaunch!, c, launch)
    return nothing
end
# The fused workgroup size (`group`) stays valid: the converted arguments keep their types
# (the cache's parameter `A`) and `p` keeps the integrator's type, so the launch compiles
# the same fused kernel, with the same workgroup limit, as the one `_fused_group` queried.
function _relaunch!(c::CheckerboardCache, launch)
    full = _sweep_launch(c, launch)
    _handoff!(KernelAbstractions.get_backend(c.status), full)
    c.args = _launch_args(c.kernel, full)
    c.launch = full
    c.task = current_task()
    return nothing
end
# a deep copy converts again at its first sweep (see `_never_current`)
Base.deepcopy_internal(c::CheckerboardCache, d::IdDict) = _deepcopy_unconverted(c, d)

# fewer work items per phase than this leave a GPU mostly idle (a warning, not a refusal)
const DEVICE_MIN_BLOCKS = 256
# The largest workgroup of a fused MCS, in work items. One workgroup runs on one compute
# unit, while a phase launch spreads its workgroups of `BLOCK_GROUP` over several: past a
# few hundred blocks a kernel heavy in registers loses more there than it saves on the
# launches. Measured on gfx1151 (D-406), fused against per-phase latency: Zajac 1.03× at
# 625 blocks, 1.00× at 729, 0.90× at 1024; Graner–Glazier still 1.19× at 1024.
const FUSED_GROUP_MAX = 640
# The workgroup size of a phase launch on a device, in blocks: 256 work items are a common
# GPU workgroup. On the CPU, KernelAbstractions chooses it (`_phase_launch!`, D-403). Each
# phase ends at a barrier, so a thread per busy core stalls on any other process: leave the
# OS a spare CPU.
const BLOCK_GROUP = 256

# One phase's launch of `n` blocks. On the CPU KernelAbstractions 0.10 runs a launch on
# Julia's threads only while the kernel's estimated stack (PoCL's private memory per work
# item times the workgroup size) stays under 1 MiB, and otherwise on PoCL's own threads at
# several microseconds per launch. It applies that cap to the sizes it chooses, not to a
# given size, and a model's copy step can need over 4 KiB per item (256 items exceed the
# cap), so the CPU leaves the size to it. A device keeps `BLOCK_GROUP`.
function _phase_launch!(::KernelAbstractions.CPU, kernel::K, a::A, n::Int) where {K, A}
    kernel(a; ndrange = n)
    return nothing
end
function _phase_launch!(backend::B, kernel::K, a::A, n::Int) where {B, K, A}
    kernel(a; ndrange = n, workgroupsize = BLOCK_GROUP)
    return nothing
end

"""
The default `parts` of a `d`-dimensional lattice: about 64 phases per MCS (8 in 2D, 4 in
3D), the density that matched `SequentialCPM` kinetics in 2D and 3D.
"""
default_parts(N::Int) = max(2, round(Int, 64^(1 / N)))

# A model that keeps the per-pair contact store (an `interfaces` term) on a device at the
# default `region` (#242): copies on neighboring cells run at once and read each other's
# moments live, so the energy change of an accepted copy can be approximate. A notice at
# `init`, silent with `verbose = false`; `maxlog` keeps it to one for all the trajectories
# of an ensemble, and one per session. `b`, `k`: the side of a sub-region that the default
# chose and the parts. Returns whether the run is such a run.
function _live_pairs_notice(backend, region, ctx, b, k)
    (region === nothing && !Exec.ishost(backend) && _contact_pairs(ctx) !== nothing) ||
        return false
    Exec.VERBOSE[] && @warn string(
        "CheckerboardCPM on a device at the default `region`, with a per-pair contact \
            store (an `interfaces` term): copies on neighboring cells, ",
        (k - 1) * b, " sites apart or more, run at once and read each other's live \
            moments, so the ΔH of an accepted copy can be approximate. For an exact ΔH \
            (to rounding), pass a `region` with (parts - 1) × region at least about twice \
            the longest cell length: `CheckerboardCPM(; region = 3)` with the default \
            `parts` for 18-site cells in 2D, a slower run. To keep the default without \
            this warning, pass `region = ", b, "`. See the docs page Known issues and \
            https://github.com/PraneethMerugu/PottsDynamics.jl/issues/242. This warning \
            shows once"
    ) maxlog = 1
    return true
end

# `launch`: the sweep's run-constant kernel arguments `(; st, f, ctx, law, key)` (the
# integrator's state, device functions, context, law and key), converted once with the
# cache's own into `args`; `p`: the parameters, a round value (their type picks the fused
# kernel whose workgroup limit `_fused_group` reads)
function CheckerboardCache(
        backend, lat::Lattice{N}, f::CPMFunction, proposal; region = nothing,
        parts = nothing,
        switches = 1, min_read = 0, launch, p, arena = nothing
    ) where {N}
    r, w = reach(f.footprint, proposal)
    r = max(r, min_read, _window(f.connectivity))
    need = max(r + w, 1)
    k = parts === nothing ? default_parts(N) : parts
    k >= 2 || throw(ArgumentError("CheckerboardCPM(; parts = $k): use at least 2"))
    b = region === nothing ? cld(need, k - 1) : region
    b >= 1 && (k - 1) * b >= need || throw(
        ArgumentError(
            "CheckerboardCPM(; region = $b, parts = $k): the model's copy footprint needs \
                (parts - 1) × region ≥ $need"
        )
    )
    _live_pairs_notice(backend, region, launch.ctx, b, k)
    layout = BlockLayout(lat.dims, b, k)
    nbox = boxsize(layout)
    switches >= 1 ||
        throw(ArgumentError("CheckerboardCPM(; switches = $switches): use at least 1"))
    # `attempts = a` runs the phases of `a` MCS: each phase a fresh draw of its sub-region,
    # and its attempts draws of their own (the phase number q is in their address)
    P = k^N * switches * f.attempts
    (nbox < 2^16 && P < 2^16) || throw(
        ArgumentError(
            "CheckerboardCPM(; region = $b, parts = $k, switches = $switches) with \
                attempts = $(f.attempts): at most 2^16 - 1 sites per sub-region and \
                phases per MCS"
        )
    )
    # the per-run arrays: in the run's record of a batch's arena (ensembles.jl), or plain
    z(T, n) = _alloc_zeros(arena, backend, T, n)
    tk = if f.track === nothing
        nothing
    else
        (; f.track, acc = z(track_eltype(f.track), nsites(lat)))
    end
    cnt = z(Int32, nblocks(layout))
    sl = if f.connectivity === nothing
        nothing
    else
        (;
            lid = z(UInt32, nblocks(layout) * cld(nbox, switches)),
            filled = z(UInt32, nblocks(layout)), cap = cld(nbox, switches),
            count = z(UInt32, 1), deferred = z(UInt32, 1),
            exact = f.connectivity.exact_veto,
        )
    end
    n = nblocks(layout)
    backend isa KernelAbstractions.CPU || n >= DEVICE_MIN_BLOCKS ||
        @warn "CheckerboardCPM on a device: $n work items per phase \
            (blocks $(layout.nblocks)) leave the GPU mostly idle; a lattice this small \
                runs as fast or faster on the CPU" maxlog = 1
    status = z(UInt32, 1)
    kernel, serial = block_kernel!(backend), serial_kernel!(backend)
    recenter, fused = recenter_kernel!(backend), fused_mcs_kernel!(backend)
    full = _sweep_launch(launch, layout, switches, tk, cnt, status, sl)
    c = CheckerboardCache(
        layout, switches, zeros(Int, P), status, tk, cnt, sl, need, kernel, serial,
        recenter, fused, 0, full, _launch_args(kernel, full), current_task()
    )
    # sixteen positional fields are easy to permute (two defects of that shape once):
    # read back the ones a swap would corrupt, once per `init`
    @assert c.layout === layout && c.switches == switches && c.reach == need &&
        c.serial === sl && c.group == 0 && c.kernel === kernel && c.serial! === serial &&
        c.recenter! === recenter && c.fused === fused
    if !_serial_pass(sl, f)
        a = _with_round(c.args, _fused_round(c, p, 0, 1, P))
        c.group = _fused_group(backend, c.fused, n, a)
    end
    return c
end

"""
    _fused_group(backend, kernel, n, args) -> Int

The workgroup size of a fused MCS of `n` blocks (`fused_mcs_kernel!` as `kernel`, with the
launch arguments `args`), or 0 for one launch per phase, for a model without the serial
pass. The CPU always launches per phase (see "Launches" in the file header). A device
fuses when the `n` blocks fit in one workgroup of the compiled kernel
(`KernelInterface.max_work_group_size`, which a kernel's registers can hold below the
device's limit; `_max_group`) of at most `FUSED_GROUP_MAX` work items, with the size
rounded up to whole sub-groups (warps or wavefronts) within that limit. A larger lattice,
or a kernel whose limit is below `n`, launches per phase.
"""
_fused_group(::KernelAbstractions.CPU, kernel, n, args) = 0
function _fused_group(backend, kernel, n, args)
    lim = min(KernelInterface.max_work_group_size(backend), FUSED_GROUP_MAX)
    n <= lim || return 0                 # no compile for a lattice the device cannot fuse
    w = KernelInterface.supports_subgroups(backend) ?
        KernelInterface.sub_group_size(backend) : 1
    G = min(cld(n, w) * w, lim)
    G = min(G, _max_group(backend, kernel, G, args))
    return G >= n ? G : 0
end

"""
    _fuse_mcs!(cache::CheckerboardCache, group::Int)

Run the MCS of `cache` fused in one workgroup of `group` work items (at least the blocks,
at most the compiled kernel's limit), or per phase (`group = 0`), whatever `_fused_group`
chose: internal, for the tests that compare the two paths and compile both kernels. A
model with the serial pass has no fused MCS.
"""
function _fuse_mcs!(c::CheckerboardCache, group::Int)
    group == 0 || group >= nblocks(c.layout) || throw(
        ArgumentError("a fused MCS needs a workgroup of at least $(nblocks(c.layout))")
    )
    group == 0 || !_serial_pass(c.serial, c.args.f) ||
        throw(ArgumentError("a model with the serial pass has no fused MCS"))
    c.group = group
    return c
end

# the window of the model's windowed `Global` searches (0: none)
_window(::Nothing) = 0
_window(h::ConnectivityHooks) = h.window

# whether the serial pass runs after each phase (a type-level choice: a model with copies to
# defer)
_serial_pass(::Nothing, f) = false
_serial_pass(sl, f) = has_defer(f) || (has_post(f) && sl.exact)

# The sweep of MCS `mcs + 1` with parameters `p`. `part = (j, n)`: pass `j` of `n` of a
# sub-MCS `Repeat`, the phases `(j-1)·P÷n+1 : j·P÷n` of the MCS's `P` (the whole MCS is
# `(1, 1)`); each pass ends with the moments re-centered. With `cache.group > 0` the pass is
# one launch (`fused_mcs_kernel!`). Otherwise every phase is one launch, with the cache's
# converted `args` and the round values `p`, `mcs`, `off` and `q`, followed by the serial
# pass when the model defers copies to it. Returns the number of launches.
function checkerboard_mcs!(
        cache::CheckerboardCache{N}, p, mcs::Integer, part::NTuple{2, Int} = (1, 1)
    ) where {N}
    cache.group > 0 && return _fused_mcs!(cache, p, mcs, part)
    a0 = cache.args
    order = cache.order
    for q in eachindex(order)
        r, _, _, _ = draw(a0.key, mcs, q, STREAM_COLOR_ORDER, 2)
        order[q] = bounded(r, cache.layout.k^N) + 1
    end
    l = cache.layout
    serial = _serial_pass(cache.serial, a0.f)
    backend = KernelAbstractions.get_backend(cache.status)
    launches = 0
    j, np = part
    P = length(order)
    for q in ((j - 1) * P ÷ np + 1):(j * P ÷ np)
        ph = @inbounds order[q]                      # q ∈ 1:P (the range above)
        a = _with_round(a0, (; p, mcs = Int(mcs), off = phase_offset(l, ph), q))
        _phase_launch!(backend, cache.kernel, a, nblocks(l))
        launches += 1
        serial || continue
        cache.serial!(a; ndrange = 1, workgroupsize = 1)
        launches += 1
    end
    # the moments re-center, the contact pair rows compact
    if _recenters(a0.st.cell, a0.ctx)
        cache.recenter!(a0; ndrange = length(a0.st.cell.volume))
        launches += 1
    end
    return launches
end

# The round values of a fused pass over the phases `q0:q1` (see `fused_mcs_kernel!`): one
# run, so no slice and the launch's own key and parameters
function _fused_round(cache::CheckerboardCache{N}, p, mcs::Integer, q0, q1) where {N}
    return (;
        p, mcs = Int(mcs), q0, q1, kN = cache.layout.k^N, m = _NoSlice(), keys = nothing,
        ps = nothing,
    )
end
function _fused_mcs!(cache::CheckerboardCache, p, mcs::Integer, part::NTuple{2, Int})
    j, np = part
    P = length(cache.order)
    q0, q1 = (j - 1) * P ÷ np + 1, j * P ÷ np
    a = _with_round(cache.args, _fused_round(cache, p, mcs, q0, q1))
    G = cache.group
    cache.fused(a; ndrange = G, workgroupsize = G)
    return 1
end

_fold_track_cache!(stats, cache::CheckerboardCache, count_stats = stats) =
    _fold_track_cache!(stats, cache.track, count_stats)
# Read point of the copy counts: the per-block counters are summed into `stats.accepted` and
# `committed` (equal: a lockless copy commits when it is accepted) and zeroed.
function _fold_counts_cache!(stats, cache::CheckerboardCache, count_stats = stats)
    a = cache.cnt
    h = _ondevice(a) ? to_host(count_stats, a) : a
    n = sum(Int, h)
    fill!(a, Int32(0))
    stats.accepted = max(stats.accepted, 0) + n
    stats.committed = max(stats.committed, 0) + n
    return nothing
end

# Read point of the deferred-refusal counter: added into `stats.connectivity_deferred` and
# zeroed (one counted copy on a device).
_fold_deferred_cache!(stats, cache, count_stats = stats) = nothing
_fold_deferred_cache!(stats, cache::CheckerboardCache, count_stats = stats) =
    _fold_deferred_cache!(stats, cache.serial, count_stats)
_fold_deferred_cache!(stats, ::Nothing, count_stats = stats) = nothing
function _fold_deferred_cache!(stats, sl::NamedTuple, count_stats = stats)
    d = sl.deferred
    h = _ondevice(d) ? to_host(count_stats, d) : d
    stats.connectivity_deferred === nothing || (stats.connectivity_deferred += Int(h[1]))
    fill!(d, UInt32(0))
    return nothing
end
