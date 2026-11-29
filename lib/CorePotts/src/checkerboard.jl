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
# sites. The read distance includes the window of a windowed `Global` search, so a search
# sees no concurrent write inside its box.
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
# Lockless cells. Nothing is claimed: per-cell totals change by atomic adds. The context
# carries `lockless = true`, so the commit hooks that would otherwise overwrite a cell value
# use atomic deltas: moments accumulate atomically and re-center once per MCS
# (`recenter_kernel!`), pieces trackers add their changes, and an `@on_copy` write that
# reads its own cell value adds the difference. On a device the outcome depends on the
# timing of the work items (no determinism, user ruling 2026-11-04).
#
# Cells wider than the spacing. The spacing separates sites, not cells: two active sites of
# one phase lie in one cell when the cell is wider than (k - 1)·region + 1, and then one
# work item's commit changes a total another item's decision is reading, so the accepted ΔH
# stops summing to the trajectory's energy change. Every phase is therefore checked before
# it runs (`_phase_conflict!`): a phase whose items share a cell, or where one item reads a
# cell that another can change (the model's read sets, `CPMFunction.reads`), runs inline,
# one work item after another in block order, on the live state, which is exact; every
# other phase is a coloring and runs as one launch. Nothing is snapshotted: a coloring
# phase's items share no cell, read no cell another item can change and write only their
# own sites, so the live columns they read cannot be changed under them. A phase that runs
# on one task anyway (one workgroup, or one thread: `_one_task`) skips the check and runs
# inline, unless the model defers whole-cell searches to a serial pass: an inline phase
# decides those in place, so such a model always takes the check.
#
# The CPU. Every coloring phase is one KA launch, whatever its size, in workgroups of a
# fixed number of blocks (`BLOCK_GROUP`; KA's CPU backend spreads them over at most one task
# per thread). Its work items share no cell, so they reach the same decisions and leave the
# same state in any order, and a shared-cell phase runs inline. A copy step that reads a
# cluster total or adds non-integer values to one claims the cluster roots too
# (`Footprint(; cluster_roots)`, below), and a copy step that reads other cells' state
# (link partners, chain neighbors, referenced cells, a fold over the cells) checks its read
# sets, so every copy-time read is exact on the CPU. A CPU run is reproducible from its seed
# on the same machine and thread count (by design, not tested).
#
# Whole-cell searches. A copy whose decision needs the exact floods (cell-scope `pieces` off
# their fast path, a `Global` without window whose local test fails) is not decided in the
# phase: its work item lists it in its block's segment of the serial list, and one work
# item runs the list after the phase (`serial_kernel!`, on the CPU the host), block after
# block and each block's copies in draw order, against the state the phase left, with
# nothing in flight. Only a phase that runs inline (a shared-cell phase, or a phase on one
# task) decides such copies in place.

struct BlockLayout{N}
    k::Int                            # sub-regions per block along each axis
    nblocks::NTuple{N, Int}
    base::NTuple{N, Int}
    rem::NTuple{N, Int}               # sub-regions of side base + 1 on the axis
    box::NTuple{N, Int}
end

function BlockLayout(dims::NTuple{N, Int}, b::Int, k::Int = 2) where {N}
    nb = ntuple(d -> max(1, dims[d] ÷ (k * b)), N)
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

# block number `blk` (1-based, first axis fastest) and its coordinates `bc` (0-based)
@inline function block_index(l::BlockLayout{N}, bc::NTuple{N, Int}) where {N}
    return 1 +
        foldl((a, d) -> a * l.nblocks[d] + bc[d], ntuple(d -> N + 1 - d, Val(N)); init = 0)
end
block_coords(l::BlockLayout, blk::Int) = _coords(blk - 1, l.nblocks)
# one `divrem` per axis but the last
@inline _coords(r::Int, ::Tuple{Int}) = (r,)
@inline function _coords(r::Int, nb::Tuple{Int, Int, Vararg{Int}})
    q, c = divrem(r, first(nb))
    return (c, _coords(q, Base.tail(nb))...)
end

# the active sub-region of the block at `bc` in a phase with offset `off`: its start
# (0-based) and side per axis
@inline function block_region(
        l::BlockLayout{N}, bc::NTuple{N, Int}, off::NTuple{
            N, Int,
        }
    ) where {N}
    rs = ntuple(Val(N)) do d
        j = l.k * bc[d] + off[d]                         # sub-region, 0-based
        (j * l.base[d] + min(j, l.rem[d]), l.base[d] + (j < l.rem[d]))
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
    u = bounded(r, n)                                    # 0:n - 1
    return ntuple(Val(N)) do d
        s = prod(ntuple(e -> e < d ? side[e] : 1, Val(N)))
        lo[d] + rem(div(u, s), side[d]) + 1
    end
end

# attempts in one stay: n / s, the fractional part rounded up with probability rem(n, s) / s
@inline _stay_attempts(n, s, r::UInt32) = div(n, s) + (bounded(r, s) < rem(n, s))

# draw local index of attempt k (1:n; 0 draws the stay's length) in the MCS's phase number q
# (1:P): both < 2^16 (checked)
@inline _block_lid(q, k) = UInt32(q) << 16 | UInt32(k)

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
    Atomix.@atomic sl.count[1] += UInt32(1)              # count has one entry
    return nothing
end

# One attempt. `SERIAL = false` in a launched phase (copies that need the floods are
# listed); `true` in the serial pass and in a shared-cell phase, which runs inline (the
# floods run, a veto decides at once).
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
            code == GLOBAL_WINDOW && Atomix.@atomic sl.deferred[1] += UInt32(1)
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
        bc, st, f, p, ctx, law, key, mcs, layout,
        off, s, q, tk, cnt, status, sl, serial::Val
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
            _block_lid(q, k), tk, cnt, status, sl, serial
        )
    end
    return nothing
end

# The arguments of a work item's stay (`block_stay!` after the block coordinates) from the
# sweep's launch arguments `a` (a `_LaunchArgs`: the cache's run-constant `args` with the
# round's `p`, `mcs`, `off` and `q`). The copy functions see the number of completed MCS as
# `ctx.mcs` (`sweep_ctx`). The kernel unpacks them in its body and a shared-cell phase once
# per phase, so a work item's loop reads no field of `a`: a call per work item that unpacks
# them costs about 10% of a CPU sweep.
function _stay_args(a)
    return (
        a.st, a.f, a.p, sweep_ctx(a.ctx, a.mcs), a.law, a.key, a.mcs, a.layout, a.off, a.s,
        a.q, a.tk, a.cnt, a.status, a.sl,
    )
end

# one work item per block, the blocks in linear order (first axis fastest)
@kernel function block_kernel!(a)
    i = @index(Global, Linear)
    block_stay!(block_coords(a.layout, i), _stay_args(a)..., Val(false))
end

# the phase's listed copies, block after block in linear order and each block's in draw
# order, then the list is emptied (one work item, or the host); the walk stops after the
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

# moments re-center once per MCS (the commits only accumulate, `lockless`); c ≤ capacity
@kernel function recenter_kernel!(a)
    c = @index(Global, Linear)
    cell = a.st.cell
    # bounds: launched over 1:capacity, the length of the cell columns
    _recenter!(cell, a.ctx.lattice, c, @inbounds cell.volume[c])
end

# an empty launch with the sweep's plain arguments `a` (see `sync_launch!`)
@kernel function handoff_kernel!(a)
    _ = @index(Global, Linear)
end

mutable struct CheckerboardCache{N, B, TK, CN, SL, CK, K1, K2, K3, L, A}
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
    # `nothing`, or the per-cell claim stamps of `_phase_conflict!` (CPU)
    const claim::CK
    const kernel::K1
    const serial!::K2
    const recenter!::K3
    const host::Bool                  # the CPU backend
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
# integrator's) with the cache's own layout and arrays
function _sweep_launch(launch, layout, switches, tk, cnt, status, sl)
    return merge(launch, (; layout, s = switches, tk, cnt, status, sl))
end
function _sweep_launch(c::CheckerboardCache, launch)
    return _sweep_launch(launch, c.layout, c.switches, c.track, c.cnt, c.status, c.serial)
end

# The converted arguments follow the integrator, as a field phase's binding does
# (`FieldPhase`): before each MCS the host objects they were converted from, and the task
# that converted them, are compared by identity with the integrator's current ones and the
# current task, and a difference converts them again (cold, past an inference barrier).
# The objects have concrete types, so `===` compiles to one compare per leaf: a pointer
# compare per array or other mutable object, a value compare per bits field, with no
# `jl_egal` call and no allocation.
#
# The state's and the context's arrays are written in place (`set_state!`, `reinit!`,
# checkpoint restore, the frozen refresh), so a run in one task converts once. A
# `deepcopy` of an integrator makes them differ on a device: GPUArrays copies a device
# array at each reference (its `deepcopy_internal` ignores the `IdDict`), so the copy's
# stored arguments hold arrays other than its state's.
#
# A device queue is per task (AMDGPU), and a backend orders its queues through the launches
# that pass its arrays: a launch takes them over on its task's queue, after the queue that
# last wrote them (AMDGPU: `take_ownership!`). The converted arguments skip that, and so
# does their conversion. So a reconversion first launches an empty kernel with the plain
# arguments, which hands them over to the current task's queue.
sync_launch!(cache, launch) = nothing
function sync_launch!(c::CheckerboardCache, launch)
    c.task === current_task() && c.launch === _sweep_launch(c, launch) ||
        Base.invokelatest(_relaunch!, c, launch)
    return nothing
end
function _relaunch!(c::CheckerboardCache, launch)
    full = _sweep_launch(c, launch)
    handoff_kernel!(KernelAbstractions.get_backend(c.status))(
        full; ndrange = 1, workgroupsize = 1
    )
    c.args = _launch_args(c.kernel, full)
    c.launch = full
    c.task = current_task()
    return nothing
end

# Whether a phase is a proper coloring: whether two of its work items touch one cell. The
# block spacing keeps two active sites (k - 1)·region + 1 apart, which does not keep them
# out of one cell when the cell is wider than that, and a cell is not a lattice distance the
# spacing could cover. In such a phase one work item's decision can be invalidated by
# another's commit, so the sum of the accepted ΔH stops being the energy change of the
# trajectory (`stats.accepted_energy_change`); the phase runs inline instead, one work item
# after another in block order, which is exact and independent of any scheduling. Every
# other phase is a coloring: its items share no cell, read no cell another item can change
# and write only their own sites, so in any order and on any number of tasks they reach the
# same decisions.
#
# The scan claims, per work item, the cells it can write: the copy zone, the owners of the
# active sub-region's sites and of their proposal neighbors (the copy's `old` and `new`).
# A model whose copy step reads or writes other cells (`Footprint(; other_cells)`: the
# writes of contact-count and Euler trackers, links and relationships, and reads such as a
# drive's `volume[owner[n]]` of a column that copies change) claims every cell of the box
# of radius `need` around each target instead, the layout's own reach, which holds
# whatever a commit hook writes or a copy reads near the target. Without the flag the rest
# of the box needs no claim: a copy reads its sites only as site values (owners, kinds,
# site fields), which no other item writes in the phase (the spacing keeps every other
# target out of the box); it reads other cells' columns that no copy changes (kinds,
# clusters, cell variables that no `@on_copy` update writes), which change only between
# sweeps; and every other read of another cell's columns comes from a read set (the
# compiler refuses one without: `_check_read_sets`), or sets the flag
# (`_reads_other_cells`). One 8-byte stamp per cell holds the phase's token and the block
# that first claimed it, so a claim costs one read and one write, and the scan allocates
# nothing.
#
# Frozen sites. A copy needs a mobile target and a mobile source (`block_attempt!` returns
# before any read of a cell otherwise), so its two cells are owners of mobile sites: the
# copy zone counts only a mobile site of the sub-region and its mobile proposal neighbors,
# and the box of `other_cells` is taken around mobile targets only. A cell seen only at
# frozen sites, such as a frozen frame, is no item's claim. The box keeps frozen cells
# around a mobile target: a tracker writes cells next to the target whether frozen or not.
# The mask changes only between sweeps (`refresh_frozen!`, events), so the scan and the
# attempts read the same one.
#
# Null items. An item is null when every mobile site of its sub-region and every
# in-lattice mobile proposal neighbor of each site hold the site's owner. Then every
# attempt it makes is a null copy: `block_attempt!` returns at a frozen site or at
# `a == b`, before any constraint, ΔH, track, count, serial list or write. No other item
# writes a site the test reads (the spacing), so the test holds through the phase, and a
# null item claims nothing. The scan reads the copy zone first, testing nullness as it
# reads, so each zone site is read once.
#
# Cluster roots. A cluster's totals live at its root, which can lie anywhere. A copy
# changes only the totals of its own two cells' clusters. When the model's footprint sets
# `cluster_roots` (a copy-step function reads the totals, or the commit adds non-integer
# values to them), the scan also claims the root of every cell it claims (of the copy zone,
# or of the box with `other_cells`), in a second stamp array indexed by root, so two items
# that can change one cluster's totals, or one that reads the totals of a box cell's
# cluster that another can change, make the phase run inline. Integer adds alone commute
# and need no claim. Without the flag `root` is `nothing` and the scan compiles without the
# root claim.
#
# Read sets. Some copy-step functions read cells away from the copy: the link partners of
# an edge energy, the chain neighbors two links deep of an angle term, the referents of a
# cell reference (drives read referenced centroids), and every cell for a fold over the
# cells in a drive, constraint or `@on_copy` update. The model lists them in
# `CPMFunction.reads(st, p, c, ctx, visit, acc)` for each cell `c` that can be a copy's
# `old` or `new`: a cell of the copy zone. After the claim scan has stamped every cell an
# item can change, a second scan folds the read set of each copy-zone cell of each item
# that is not null (once per cell and block, `seen`), and a read cell held by another
# block, or a cell whose cluster root another block holds, makes the phase run inline.
# Without `other_cells` the read sets cover every read of a changing column at another
# cell: box cells outside them are read only as site values or through columns that no
# copy changes (above); with it the box claims cover the rest. The read sets stay valid
# through the phase: links change only between sweeps, a copy writes a reference only
# `old`, `new` or 0 (cells of its own box), and the copy zone's cells can only leave it.
# A fold over the cells reads every cell, so its phases run inline whenever two items
# touch a cell. Without read sets (`reads === nothing`, as in every gate model) the second
# scan compiles to `false`.
#
# The claim columns: per cell `stamp` (and `root`, by cluster root; `seen`, one read-set
# fold per cell and block), per block whether the item is not null (`live`), the block
# where the next scan starts (`first`). `offs` lists the box offsets with the copy zone
# first (the site, then its `np - 1` proposal offsets), `lin` the same as linear offsets
# for a site at least `need` from every edge.
function _claim_columns(
        ::KernelAbstractions.CPU, cell, lat::Lattice{N}, layout::BlockLayout{N},
        proposal, need::Int; roots::Bool, box::Bool, reads
    ) where {N}
    n = length(cell.volume)
    roots && !haskey(cell, :cluster) && throw(
        ArgumentError(
            "Footprint(; cluster_roots = true): the state has no `cluster` cell column"
        )
    )
    offs, np = _claim_offsets(proposal.offsets, need, Val(N))
    stride = ntuple(d -> prod(lat.dims[1:(d - 1)]; init = 1), Val(N))
    lin = [sum(ntuple(d -> Int(o[d]) * stride[d], Val(N))) for o in offs]
    return (;
        stamp = zeros(UInt64, n), root = roots ? zeros(UInt64, n) : nothing,
        seen = reads === nothing ? nothing : zeros(UInt64, n), reads,
        token = Ref(UInt32(0)), first = Ref(1), live = zeros(Bool, nblocks(layout)),
        offs, lin, np, need, box,
    )
end
_claim_columns(backend, cell, lat, layout, proposal, need; roots, box, reads) = nothing

# The box offsets of radius `need`, the copy zone first: the zero offset, the distinct
# nonzero proposal offsets (all within the box: `need` ≥ the proposal radius), then the
# rest of the box; and the copy zone's length
function _claim_offsets(poffs, need::Int, ::Val{N}) where {N}
    z = ntuple(_ -> Int32(0), Val(N))
    offs = [z]
    for o in poffs
        (o == z || o in offs) || push!(offs, o)
    end
    np = length(offs)
    for δ in CartesianIndices(ntuple(_ -> (-need):need, Val(N)))
        o = ntuple(d -> Int32(δ[d]), Val(N))
        o in offs || push!(offs, o)
    end
    return offs, np
end

# whether the box of radius `need` around x lies inside the lattice without wrapping
@inline function _interior(lat::Lattice{N}, x::NTuple{N, Int}, need::Int) where {N}
    return all(ntuple(d -> (x[d] > need) & (x[d] + need <= lat.dims[d]), Val(N)))
end

# the owner at box offset j of the site x (linear index t); `false` outside the lattice
@inline function _box_owner(σ, lat, x, t::Int, inner::Bool, offs, lin, j::Int)
    if inner
        # bounds: x is interior, so t + lin[j] is the site at offset offs[j], j ≤ length
        return true, @inbounds σ[t + lin[j]]
    end
    # bounds: j ≤ length(offs)
    inside, y = shift(lat, x, @inbounds offs[j])
    # bounds: linear_index of an inside site is ≤ nsites = length(σ)
    return inside, inside ? @inbounds(σ[linear_index(lat, y)]) : zero(eltype(σ))
end

# the owner at copy-zone offset j of the mobile site x, as `_box_owner`; `false` also at a
# frozen site (no copy's source)
@inline function _zone_owner(σ, mob, lat, x, t::Int, inner::Bool, offs, lin, j::Int)
    if inner
        # bounds: x is interior, so t + lin[j] is the site at offset offs[j], j ≤ length
        s = t + @inbounds(lin[j])
        return is_mobile(mob, s), @inbounds σ[s]
    end
    # bounds: j ≤ length(offs)
    inside, y = shift(lat, x, @inbounds offs[j])
    inside || return false, zero(eltype(σ))
    s = linear_index(lat, y)
    # bounds: linear_index of an inside site is ≤ nsites = length(σ)
    return is_mobile(mob, s), @inbounds σ[s]
end

function _phase_conflict!(st, cache::CheckerboardCache, lat, layout, off, p, ctx)
    return _phase_conflict!(st, cache.claim, lat, layout, off, p, ctx)
end
# a device: no coloring guarantee
_phase_conflict!(st, ::Nothing, lat, layout, off, p, ctx) = false
function _phase_conflict!(
        st, claim::NamedTuple, lat::Lattice{N}, layout::BlockLayout{N}, off, p, ctx
    ) where {N}
    tok = UInt64(claim.token[])
    # 4 billion phases: the stamps restart with the token
    if tok == UInt64(typemax(UInt32))
        fill!(claim.stamp, UInt64(0))
        claim.root === nothing || fill!(claim.root, UInt64(0))
        claim.seen === nothing || fill!(claim.seen, UInt64(0))
        tok = UInt64(0)
    end
    tok += 1
    claim.token[] = UInt32(tok)
    m = (;
        claim.stamp, claim.root, claim.first, claim.live, claim.offs, claim.lin, claim.np,
        claim.need, claim.box, σ = st.ownership, cell = st.cell, mob = ctx.mobility, lat,
        layout, off, tok,
    )
    # Whether two items share a cell does not depend on the order of the scan, so the scan
    # starts at the block that held the claim of the last shared cell found (`first`):
    # cells that span blocks stay put from phase to phase, and the scan meets the next
    # shared cell after a few items. A phase without a shared cell scans every item.
    nb = nblocks(layout)
    s = claim.first[]
    for i in 0:(nb - 1)
        _scan_item!(m, s + i > nb ? s + i - nb : s + i) && return true
    end
    return _read_conflict(claim.reads, st, p, ctx, claim, m)
end

# The claims of work item `blk` (block number); whether another block holds one of them.
# The copy zone is read first, site by site; until a site's zone shows a second owner,
# every site read so far held its own owner throughout, so a non-null item claims those
# owners (one read each) and goes on claiming as it reads.
function _scan_item!(m, blk::Int)
    lat, layout, σ = m.lat, m.layout, m.σ
    lo, side = block_region(layout, block_coords(layout, blk), m.off)
    b = UInt64(blk)
    live = false
    k = 0
    for idx in CartesianIndices(side)
        k += 1
        x = map((l, j) -> l + j, lo, Tuple(idx))         # `lo` is 0-based, `idx` 1-based
        t = linear_index(lat, x)
        is_mobile(m.mob, t) || continue                  # no copy's target
        inner = _interior(lat, x, m.need)
        a = @inbounds σ[t]                               # bounds: t is a site
        live && _claim_cell!(m, a, b) && return true
        for j in 2:(m.np)
            inside, c = _zone_owner(σ, m.mob, lat, x, t, inner, m.offs, m.lin, j)
            inside || continue
            if live
                _claim_cell!(m, c, b) && return true
            elseif c != a
                live = true
                _claim_null_sites!(m, lo, side, k - 1, b) && return true
                _claim_cell!(m, a, b) && return true
                _claim_cell!(m, c, b) && return true
            end
        end
    end
    @inbounds m.live[blk] = live                         # bounds: blk ≤ nblocks
    (live && m.box) || return false
    # the box around each mobile target: a model whose copy step reads or writes other cells
    for idx in CartesianIndices(side)
        x = map((l, j) -> l + j, lo, Tuple(idx))
        t = linear_index(lat, x)
        is_mobile(m.mob, t) || continue
        inner = _interior(lat, x, m.need)
        for j in 1:length(m.offs)
            inside, c = _box_owner(σ, lat, x, t, inner, m.offs, m.lin, j)
            inside && _claim_cell!(m, c, b) && return true
        end
    end
    return false
end

# the owners of the mobile sites among the first n sites of a sub-region, each of whose
# copy zones held one owner; whether another block holds one of them
function _claim_null_sites!(m, lo, side, n::Int, b::UInt64)
    k = 0
    for idx in CartesianIndices(side)
        k += 1
        k > n && return false
        x = map((l, j) -> l + j, lo, Tuple(idx))
        t = linear_index(m.lat, x)
        # bounds: linear_index of a sub-region site is ≤ nsites = length(σ)
        is_mobile(m.mob, t) && _claim_cell!(m, @inbounds(m.σ[t]), b) && return true
    end
    return false
end

# the claim of cell c of the copy zone or the box (not the medium, which holds no cell
# columns) and of its cluster root; whether another block holds either
@inline function _claim_cell!(m, c, b::UInt64)
    c == 0 && return false
    _claim_held!(m, m.stamp, c, b) && return true
    return _claim_root!(m, m.root, c, b)
end
_claim_root!(m, ::Nothing, c, b) = false
function _claim_root!(m, root::AbstractVector, c, b)
    return _claim_held!(m, root, cluster_of(m.cell, c), b)
end

# `_claim!` in the scan's phase; when another block holds `stamp[i]`, that block becomes
# the start of the next scan (`m.first`)
@inline function _claim_held!(m, stamp, i, b::UInt64)
    _claim!(stamp, i, m.tok, b) || return false
    # bounds: i ≤ length(stamp), as in `_claim!`; the holder is a block of this phase
    m.first[] = Int(@inbounds(stamp[i]) & 0xffffffff)
    return true
end

# Stamp `stamp[i]` for block `blk` in the phase with token `tok`; whether another block
# holds it already. i ≤ length(stamp): a cell id, or a cluster root (also a cell id).
@inline function _claim!(stamp, i, tok::UInt64, blk::UInt64)
    v = @inbounds stamp[i]                               # bounds: see above
    v >>> 32 == tok && return (v & 0xffffffff) != blk
    @inbounds stamp[i] = tok << 32 | blk                 # bounds: see above
    return false
end

# whether another block than `blk` holds `stamp[i]` in the phase with token `tok`;
# i ≤ length(stamp), a cell id or a cluster root
@inline function _held_elsewhere(stamp, i, tok::UInt64, blk::UInt64)
    v = @inbounds stamp[i]                               # bounds: see above
    return (v >>> 32 == tok) & ((v & 0xffffffff) != blk)
end

# The read sets after the claim scan, which has stamped every cell an item can change. A
# model without read sets (`reads === nothing`) compiles to `false`. Otherwise every cell of
# the copy zone of an item that is not null is visited once (`seen`), and its read set is
# folded with a check: a cell, or the cluster root of a cell, that another block holds
# makes the phase run inline.
_read_conflict(::Nothing, st, p, ctx, claim, m) = false
function _read_conflict(reads::F, st, p, ctx, claim, m) where {F}
    lat, layout, σ = m.lat, m.layout, m.σ
    for blk in 1:nblocks(layout)
        @inbounds(m.live[blk]) || continue               # bounds: blk ≤ nblocks
        b = UInt64(blk)
        lo, side = block_region(layout, block_coords(layout, blk), m.off)
        check = _ReadCheck(m.stamp, m.root, m.cell, m.tok, b)
        for idx in CartesianIndices(side)
            x = map((l, j) -> l + j, lo, Tuple(idx))
            t = linear_index(lat, x)
            is_mobile(m.mob, t) || continue              # no copy's target
            inner = _interior(lat, x, m.need)
            for j in 1:(m.np)
                inside, c = _zone_owner(σ, m.mob, lat, x, t, inner, m.offs, m.lin, j)
                (inside && c != 0) || continue
                # one fold per cell and block
                _first_visit!(claim.seen, c, m.tok, b) || continue
                reads(st, p, c, ctx, check, false) && return true
            end
        end
    end
    return false
end

# whether block `blk` visits cell `c` for the first time in the phase with token `tok`
# (and mark it); c ≤ length(seen), a cell id
@inline function _first_visit!(seen, c, tok::UInt64, blk::UInt64)
    mark = tok << 32 | blk
    @inbounds(seen[c]) == mark && return false           # bounds: see above
    @inbounds seen[c] = mark                             # bounds: see above
    return true
end

# The visitor of a read set (`CPMFunction.reads`): whether a visited cell `d`, or its
# cluster root when roots are claimed, is held by another block. An id outside
# 1:capacity (0, or a reference to no cell) names no cell and is skipped.
struct _ReadCheck{S, R, C}
    stamp::S
    root::R
    cell::C
    tok::UInt64
    blk::UInt64
end
@inline function (v::_ReadCheck)(acc::Bool, d)
    (0 < d) & (d <= length(v.stamp)) || return acc
    # bounds: 0 < d ≤ length(stamp), checked above
    return acc | _held_elsewhere(v.stamp, d, v.tok, v.blk) |
        _root_held(v.root, v.cell, d, v.tok, v.blk)
end
_root_held(::Nothing, cell, d, tok, blk) = false
# bounds: a cluster root is a cell id ≤ length(root)
_root_held(root, cell, d, tok, blk) = _held_elsewhere(root, cluster_of(cell, d), tok, blk)

# fewer work items per phase than this leave a GPU mostly idle (a warning, not a refusal)
const DEVICE_MIN_BLOCKS = 256
# The workgroup size of a phase launch, in blocks, the same on every backend. KA's CPU
# backend runs each workgroup whole on one task, with at most one task per thread, and a
# launch of one workgroup on the calling task. With 256, the small 2D lattices (60 to 150
# blocks per phase, about one attempt per block) run each phase on the calling task: tasks
# spawned for them cost more than they saved (measured with 64 and with one workgroup per
# thread). A large lattice still fills every thread, and 256 work items are a common GPU
# workgroup. Each phase ends at a barrier, so a thread per busy core stalls on any other
# process: leave the OS a spare CPU.
const BLOCK_GROUP = 256

"""
The default `parts` of a `d`-dimensional lattice: about 64 phases per MCS (8 in 2D, 4 in
3D), the density that matched `SequentialCPM` kinetics in 2D and 3D.
"""
default_parts(N::Int) = max(2, round(Int, 64^(1 / N)))

# `launch`: the sweep's run-constant kernel arguments `(; st, f, ctx, law, key)` (the
# integrator's state, device functions, context, law and key), converted once with the
# cache's own into `args`
function CheckerboardCache(
        backend, lat::Lattice{N}, f::CPMFunction, proposal; region = nothing,
        parts = nothing,
        switches = 1, min_read = 0, cell, launch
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
    z(T, n) = KernelAbstractions.zeros(backend, T, n)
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
    claims = _claim_columns(
        backend, cell, lat, layout, proposal, need;
        roots = f.footprint.cluster_roots, box = f.footprint.other_cells,
        reads = f.reads,
    )
    status = z(UInt32, 1)
    kernel = block_kernel!(backend)
    full = _sweep_launch(launch, layout, switches, tk, cnt, status, sl)
    c = CheckerboardCache(
        layout, switches, zeros(Int, P), status, tk,
        cnt, sl, need, claims, kernel,
        serial_kernel!(backend), recenter_kernel!(backend),
        backend isa KernelAbstractions.CPU, full, _launch_args(kernel, full), current_task()
    )
    # sixteen positional fields are easy to permute (two defects of that shape on this
    # branch): read back the ones a swap would corrupt, once per `init`
    @assert c.layout === layout && c.switches == switches && c.reach == need &&
        c.serial === sl && c.host == (backend isa KernelAbstractions.CPU)
    return c
end

# the window of the model's windowed `Global` searches (0: none)
_window(::Nothing) = 0
_window(h::ConnectivityHooks) = h.window

# Whether a CPU phase of `nb` blocks runs on one task: one workgroup (KA runs a launch of
# one workgroup on the calling task), or one thread. Such a phase of a model with no
# serial pass runs inline in block order with no scan. That is the order of a one-task
# launch, and a coloring phase gives the same decisions in any order, so the run is the one
# the scan would give. A model with a serial pass always takes the scan: an inline phase
# decides whole-cell searches in place, a launched one after the phase, so skipping the
# scan would make the decisions depend on the lattice size and the thread count. The
# condition is structural, not a tuned size.
_one_task(nb::Int) = Threads.nthreads() == 1 || nb <= BLOCK_GROUP

# whether the serial pass runs after each phase (a type-level choice: a model with copies to
# defer)
_serial_pass(::Nothing, f) = false
_serial_pass(sl, f) = has_defer(f) || (has_post(f) && sl.exact)

# The sweep of MCS `mcs + 1` with parameters `p`. `part = (j, n)`: pass `j` of `n` of a
# sub-MCS `Repeat`, the phases `(j-1)·P÷n+1 : j·P÷n` of the MCS's `P` (the whole MCS is
# `(1, 1)`); each pass ends with the moments re-centered. Every launch passes the cache's
# converted `args` with the round values `p`, `mcs`, `off` and `q`, and so does a
# shared-cell phase, which runs inline.
function checkerboard_mcs!(
        cache::CheckerboardCache{N}, p, mcs::Integer, part::NTuple{2, Int} = (1, 1)
    ) where {N}
    a0 = cache.args
    order = cache.order
    for q in eachindex(order)
        r, _, _, _ = draw(a0.key, mcs, q, STREAM_COLOR_ORDER, 2)
        order[q] = bounded(r, cache.layout.k^N) + 1
    end
    l = cache.layout
    serial = _serial_pass(cache.serial, a0.f)
    launches = 0
    j, np = part
    P = length(order)
    # on the CPU, a phase that runs on one task runs inline with no scan (`_one_task`),
    # unless whole-cell searches would move from the serial pass into the phase
    inline = cache.host && !serial && _one_task(nblocks(l))
    for q in ((j - 1) * P ÷ np + 1):(j * P ÷ np)
        ph = @inbounds order[q]                      # q ∈ 1:P (the range above)
        off = phase_offset(l, ph)
        a = _with_round(a0, (; p, mcs = Int(mcs), off, q))
        # an inline phase counts as one, like a one-workgroup launch
        launches += 1
        # the copy step's context, for the read sets
        ctx = sweep_ctx(a0.ctx, mcs)
        if inline || _phase_conflict!(a0.st, cache, ctx.lattice, l, off, p, ctx)
            # a shared-cell phase, or a phase on one task: one work item after another,
            # so each decision sees what the item before it left: exact (the ΔH sum
            # reconciles with the trajectory)
            sa = _stay_args(a)
            for I in CartesianIndices(l.nblocks)
                block_stay!(Tuple(I) .- 1, sa..., Val(true))
            end
            continue
        end
        cache.kernel(a; ndrange = prod(l.nblocks), workgroupsize = BLOCK_GROUP)
        serial || continue
        if cache.host
            _serial_pass!(a)
        else
            cache.serial!(a; ndrange = 1, workgroupsize = 1)
            launches += 1
        end
    end
    cell = a0.st.cell
    if hasproperty(cell, :anchor)                    # the moments re-center
        ncell = length(cell.volume)
        if cache.host
            for c in 1:ncell
                _recenter!(cell, a0.ctx.lattice, c, cell.volume[c])
            end
        else
            cache.recenter!(a0; ndrange = ncell)
            launches += 1
        end
    end
    return launches
end

_fold_track!(stats, cache::CheckerboardCache) = _fold_track!(stats, cache.track)
# Read point of the copy counts: the per-block counters are summed into `stats.accepted` and
# `committed` (equal: a lockless copy commits when it is accepted) and zeroed.
function _fold_counts!(stats, cache::CheckerboardCache)
    a = cache.cnt
    h = _ondevice(a) ? to_host(stats, a) : a
    n = sum(Int, h)
    fill!(a, Int32(0))
    stats.accepted = max(stats.accepted, 0) + n
    stats.committed = max(stats.committed, 0) + n
    return nothing
end

# Read point of the deferred-refusal counter: added into `stats.connectivity_deferred` and
# zeroed (one counted copy on a device).
_fold_deferred!(integ) = _fold_deferred!(_stats(integ), integ.cache)
_fold_deferred!(stats, cache) = nothing
_fold_deferred!(stats, cache::CheckerboardCache) = _fold_deferred!(stats, cache.serial)
_fold_deferred!(stats, ::Nothing) = nothing
function _fold_deferred!(stats, sl::NamedTuple)
    d = sl.deferred
    h = _ondevice(d) ? to_host(stats, d) : d
    stats.connectivity_deferred === nothing || (stats.connectivity_deferred += Int(h[1]))
    fill!(d, UInt32(0))
    return nothing
end
