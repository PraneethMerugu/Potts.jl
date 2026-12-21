# The per-pair contact store (research/parallel-mechanisms.md §5.9).
#
# Each cell c has a row of `degree` slots. Slot j holds a partner cell (`pair_cell[j, c]`,
# 0 for an empty slot), the number of links between c and the partner
# (`pair_count[j, c]`) and, optionally, the sum of the links' contact points
# (`pair_sum[(j - 1)·N + d, c]`). A link is an ordered pair of sites (s, s′) with σ(s) = c,
# s′ a neighbor of s over the store's relation inside the lattice, and σ(s′) the partner.
# The medium (owner 0) has no row and is no partner. The relation is symmetric, so the
# count of c's slot for n equals the count of n's slot for c.
#
# Contact points are in half sites relative to the row cell's moment anchor: a link adds
# δ(s) + δ(s′), with δ the minimum-image offset from the anchor (`min_image`), so a pair's
# mean contact point is anchor + Σ / 2·count. The sums are integers and exact. When the
# anchor moves (`_recenter!`), the row's sums shift with it. The sums need the moment
# trackers (`init_moments`), and they hold while every cell spans less than half of each
# periodic axis, as the moments do.
#
# Lockless writes. A commit changes only the links of its target site, and the
# checkerboard spacing keeps two concurrent targets out of each other's relation (the store
# is one of the copy step's relations). So no link is written by two work items at once,
# but a slot (a pair of cells) can be. A slot is found or inserted in a fixed probe order,
# slot 1 first: the writer scans for its partner's id, and at an empty slot it tries a
# compare-and-swap of the id. After a failed compare-and-swap it compares the winner's id
# with its own: if they are equal it uses that slot, else it probes on. Counts and sums
# change by atomic adds. Inserts take the first empty slot, and no slot empties during a
# sweep, so the filled slots of a row are always its first ones.
#
# A slot whose count reaches 0 keeps its id until the compaction after the sweep (on the
# checkerboard, in the per-cell kernel that re-centers the moments), so slot reuse never
# races with an insert. A row therefore holds every partner the cell touched in the MCS. A
# row with no free slot drops the link and records the cell in the status word
# `PAIR_STATUS`; the integrator fails the run at its next host read point.
#
# Lockless reads (D-406). The copy step reads the store while other work items of its phase
# commit to it. On the lockless checkerboard each of these reads is an `unordered` atomic
# load (`_store_load`); on `SequentialCPM` one copy runs at a time, and they are plain
# loads. An `unordered` load of an Int32 entry gives a value that a write stored there,
# never a torn word and never LLVM's `undef` (the result of a plain load that races a
# write), and LLVM does not split it or load it again. GPUCompiler turns `unordered` loads
# into plain loads for SPIR-V (KernelAbstractions' CPU backend, PoCL) and Metal, so there
# they are plain loads, as the copy step's tracker reads are everywhere (#200). No load of
# the copy step orders the loads of one entry: two loads of a slot in one copy step can see
# its writes out of order, and the compiler can reorder them. On ROCm the load can hit a
# line of the compute unit's L0 cache that was filled earlier in the phase (`global_load`
# without `glc`; a `monotonic` load bypasses the L0). So a read can miss a commit of the
# same phase, as a read of the live state may (D-370), and as the copy step's plain loads of
# the cell trackers (`volume`, the moments, `read_cell`, #200) can. Kernels launched in
# order on one stream see the writes of the earlier ones, so a read sees at least the store
# that the previous phase left. When side 2 of `interface_at` sees a partner that side 3's
# scan of the same row misses, both count the pair once, a race of the same window as the
# miss of both sides that `_row_partner` describes. The commit does not change: `monotonic`
# loads and the compare-and-swap in `_pair_slot!`, and atomic adds in `_slot_add!`. The
# store's exactness rests on those, not on these reads.
#
# Lifecycle events and conversion passes rewrite σ outside the copy commit, and neither
# rebuilds the store yet: a problem with both is refused (`_check_contact_pairs`).
# `init` also refuses a state whose store is not the store of its σ (`_check_pair_store`).

"""
    PAIR_STATUS

The `st.model` key of the status word of the per-pair contact store, a `UInt32[1]`, the
`Symbol` `Symbol("#pair_status")`.

It holds the largest number of a cell whose row of slots was full when a copy needed a new
partner (0: none). A nonzero word fails the run at the integrator's next host read point,
with `ReturnCode.Failure`.

See also [`contact_pair_state`](@ref), [`ContactPairs`](@ref).
"""
const PAIR_STATUS = Symbol("#pair_status")

"""
    ContactPairs(relation)

The per-pair contact store of a model, passed as the entry `contact_pairs` of a problem's
`relations`.

For each cell the store keeps its neighbor cells over `relation`, with the number of links
to each and, optionally, the sum of the links' contact points. The relation's weights are
ignored: each link counts once. Build the state's columns with
[`contact_pair_state`](@ref), and apply each accepted copy with
[`commit_contact_pairs!`](@ref) in the model's `commit!`. The model reads the store with
[`pair_slot`](@ref), [`pair_contacts`](@ref) and [`pair_point`](@ref).

A problem with a `Lifecycle` or a conversion pass and a store is refused: neither rebuilds
the store yet. `init` refuses a state whose store does not match its `σ`, for example
after a host edit of `σ`: call [`rebuild_trackers!`](@ref) on the state first.

The problem resolves the store against its lattice (`relation(store, lattice)`). The
resolved store is a `ContactPairs{R, C}`, with `C = true` for a lattice without a periodic
axis: its interface reads (`interfaces(k, k)`) then compute a partner's slot from the slot
of `old` or `new` instead of reading the partner's row. `ContactPairs(relation)` has
`C = false`, which is correct on every lattice. `init` refuses a store with `C = true` on
a lattice with a periodic axis.

# Arguments
- `relation`: a symmetric relation without the zero offset, for example `Moore(1)`.

# Examples
```julia
relations = (; contact_pairs = ContactPairs(Moore(1)))
prob = PottsProblem(f, st, lattice, (0, 100), p; relations)
```

See also [`contact_pair_state`](@ref), [`commit_contact_pairs!`](@ref).
"""
struct ContactPairs{R, C}
    relation::R
    # C: the lattice has no periodic axis (`_closed_pairs`); false unless resolved
    ContactPairs(relation::R) where {R} = new{R, false}(relation)
    function ContactPairs{R, C}(relation::R) where {R, C}
        C isa Bool || throw(
            ArgumentError(
                "`ContactPairs{R, C}`: `C` is whether the lattice has no periodic axis, \
                    a `Bool`, got $(repr(C)); build the store with \
                    `ContactPairs(relation)` and let the problem resolve it"
            )
        )
        return new{R, C}(relation)
    end
end
# Resolved without the weights (each link counts once), and typed by whether the lattice
# has a periodic axis: two types, closed or not. Lattice boundary metadata, as the
# relation's dimension and size are (D-046), not model content.
function relation(c::ContactPairs, l::Lattice)
    r = _pairs(relation(c.relation, l))
    return ContactPairs{typeof(r), !any(l.periodic)}(r)
end
# whether the store was resolved against a lattice without a periodic axis (type-level)
_closed_pairs(::ContactPairs{R, C}) where {R, C} = C
radius(c::ContactPairs) = radius(c.relation)
# the store of a context: a `ContactPairs` under the name `contact_pairs`, else `nothing`
_contact_pairs(ctx) = haskey(ctx, :contact_pairs) ? _as_pairs(ctx.contact_pairs) : nothing
_as_pairs(c::ContactPairs) = c
_as_pairs(c) = nothing
# `PottsProblem`: the relation name `contact_pairs` takes only a store
function _check_pairs_name(relations)
    haskey(relations, :contact_pairs) || return nothing
    relations[:contact_pairs] isa ContactPairs || throw(
        ArgumentError(
            "the relation name `contact_pairs` is reserved for the per-pair contact store: \
                pass `ContactPairs(relation)`, or give the relation another name"
        )
    )
    return nothing
end

# whether the cell columns hold a store, and the contact-point sums (type-level)
@inline _has_pairs(::NamedTuple{K}) where {K} = :pair_cell in K
@inline _has_pairs(cell) = false
@inline _has_pair_sums(::NamedTuple{K}) where {K} = :pair_sum in K
@inline _has_pair_sums(cell) = false

"""
    contact_pair_state(σ, lattice, relation, ncell; degree, anchor = nothing)
        -> (; cell, model)

Return the state parts of a per-pair contact store, computed from `σ`.

The `cell` part holds the columns, `degree` slots for each of `ncell` cells:

- `pair_cell[j, c]`: the partner of slot `j` of cell `c` (`0` for an empty slot). The
  filled slots come first, here in increasing partner number.
- `pair_count[j, c]`: the number of links `(s, s′)` with `σ(s) = c`, `s′` a neighbor of `s`
  over `relation` inside the lattice, and `σ(s′)` the partner.
- `pair_sum[(j - 1)·N + d, c]` (with `anchor` only): the sum over the same links of
  `δ_d(s) + δ_d(s′)`, with `δ` the minimum-image offset from cell `c`'s anchor. The mean
  contact point of the pair is `anchor + pair_sum / (2·pair_count)` in lattice coordinates.

The `model` part holds the status word [`PAIR_STATUS`](@ref). Merge both parts into the
state, and give the problem a [`ContactPairs`](@ref) over the same relation.

# Arguments
- `σ`: the `ownership` array, on the host.
- `lattice::Lattice{N}`: the lattice.
- `relation`: a symmetric relation without the zero offset (its weights are ignored).
- `ncell::Integer`: the number of cell slots.

# Keywords
- `degree::Integer`: the slots per cell. A row holds every partner the cell touched in one
  MCS, so allow a margin over the number of neighbors.
- `anchor = nothing`: the moment anchors (`init_moments(σ, lattice, ncell).anchor`); with
  them the store keeps the contact-point sums. The run must then keep the moment trackers.

# Returns
- `NamedTuple` `(; cell, model)`.

# Throws
- `ArgumentError`: when a cell has more than `degree` partners, when the relation includes
  the origin or is not symmetric, or when `degree < 1`.

# Examples
```jldoctest
julia> using CorePotts

julia> using CorePotts: contact_pair_state

julia> l = Lattice((4, 4); boundary = Closed());

julia> σ = Int32[1 1 2 2; 1 1 2 2; 0 0 3 3; 0 0 3 3];

julia> s = contact_pair_state(σ, l, VonNeumann(1), 3; degree = 2);

julia> s.cell.pair_cell[:, 2], s.cell.pair_count[:, 2]
(Int32[1, 3], Int32[2, 2])
```

See also [`ContactPairs`](@ref), [`commit_contact_pairs!`](@ref), [`pair_point`](@ref).
"""
function contact_pair_state(
        σ, lat::Lattice{N}, r, ncell::Integer; degree::Integer, anchor = nothing
    ) where {N}
    degree >= 1 ||
        throw(ArgumentError("contact_pair_state: `degree = $degree`; use at least 1"))
    rel = _pairs(relation(r, lat))
    _check_pair_relation(rel)
    cell = (;
        pair_cell = zeros(Int32, degree, ncell), pair_count = zeros(Int32, degree, ncell),
    )
    if anchor !== nothing
        cell = merge(cell, (; pair_sum = zeros(Int32, N * degree, ncell)))
    end
    _fill_pairs!(cell, σ, lat, rel, anchor, "contact_pair_state: pass a larger `degree`")
    return (; cell, model = NamedTuple{(PAIR_STATUS,)}((zeros(UInt32, 1),)))
end

function _check_pair_relation(rel)
    has_origin(rel) && throw(
        ArgumentError(
            "the relation of the contact pair store includes the origin: pass a \
                neighbor relation without offset zero (such as `Moore(1)`)"
        )
    )
    is_symmetric(rel) || throw(
        ArgumentError(
            "the relation of the contact pair store is not symmetric (each offset needs \
                its negation): both cells of a link must see it"
        )
    )
    return nothing
end

# The links of the host σ over `rel`, by ordered cell pair: `(c, q) => (count, sum)`, the
# sum of `δ(s) + δ(s′)` about c's row of `anchor` (a `N × ncell` matrix; `nothing`: about
# each site itself, so the sums are those of the offsets alone). The store of σ before it
# is laid out in rows; a host oracle (`total_energy`, tests) reads it too.
function _collect_pairs(σ, lat::Lattice{N}, rel, anchor) where {N}
    pairs = Dict{Tuple{Int32, Int32}, Tuple{Int32, NTuple{N, Int}}}()
    for i in 1:nsites(lat)
        c = Int32(σ[i])
        c == 0 && continue
        x = coordinates(lat, i)
        a = anchor === nothing ? x : ntuple(d -> Int(anchor[d, c]), Val(N))
        δx = min_image(lat, x, a)
        for k in 1:length(rel)
            inside, y = shift(lat, x, rel.offsets[k])
            inside || continue
            q = Int32(σ[linear_index(lat, y)])
            (q == 0 || q == c) && continue
            d = min_image(lat, y, x)
            n, s = get(pairs, (c, q), (Int32(0), ntuple(_ -> 0, Val(N))))
            pairs[(c, q)] = (n + Int32(1), ntuple(e -> s[e] + 2 * δx[e] + d[e], Val(N)))
        end
    end
    return pairs
end

# The links of σ into the zeroed host columns `cell`, each row in increasing partner
# number; the sums relative to `anchor` (a `N × ncell` matrix) when the columns have them.
# Throws when a row has fewer slots than partners, with the caller's `hint`.
function _fill_pairs!(cell, σ, lat::Lattice{N}, rel, anchor, hint::String) where {N}
    pairs = _collect_pairs(σ, lat, rel, anchor)
    D, ncell = size(cell.pair_cell)
    filled = zeros(Int, ncell)
    for ((c, q), (n, s)) in sort!(collect(pairs); by = first)
        j = filled[c] += 1
        j <= D || throw(
            ArgumentError(
                "cell $c touches $(count(k -> k[1] == c, keys(pairs))) cells, more than \
                    `degree = $D` slots of the contact pair store; $hint"
            )
        )
        cell.pair_cell[j, c] = q
        cell.pair_count[j, c] = n
        if _has_pair_sums(cell)
            for d in 1:N
                cell.pair_sum[(j - 1) * N + d, c] = Int32(s[d])
            end
        end
    end
    return cell
end

"""
    commit_contact_pairs!(st, ctx, prop) -> nothing

Apply an accepted copy to the per-pair contact store.

Each link of the target moves from its pair with the losing cell to its pair with the
gaining cell, in the rows of both cells of each pair. Call it after `σ` is written and
after [`commit_moments!`](@ref), because the contact-point sums are relative to the moment
anchors. On the lockless checkerboard (`ctx.lockless`) the writes are atomic, and a new
partner takes its slot by compare-and-swap, so concurrent copies may share a pair;
otherwise one copy commits at a time, and they are plain loads and stores. A full row
drops the link and records the cell in the status word [`PAIR_STATUS`](@ref).

# Arguments
- `st`: the state, with the columns and the status word of [`contact_pair_state`](@ref).
- `ctx::NamedTuple`: the copy-step context, with the [`ContactPairs`](@ref) as
  `ctx.contact_pairs`.
- `prop::Proposal`: the accepted copy.

# Returns
- `nothing`.

See also [`contact_pair_state`](@ref), [`ContactPairs`](@ref).
"""
@inline function commit_contact_pairs!(st, ctx, prop)
    # `lockless` is a type-level entry of the context: the branch compiles away
    return _commit_pairs!(
        st.cell, st.ownership, ctx.contact_pairs.relation, ctx.lattice, prop,
        getfield(st.model, PAIR_STATUS), Val(_lockless(ctx))
    )
end

# Each link (x, y) of the target x leaves the pair (old, σ(y)) and joins the pair
# (new, σ(y)). The links are grouped by partner: the links to one partner q change the
# slots of q once, at the first neighbor that q owns, by their number and the sum of their
# offsets. So each row finds its slot and adds once per distinct partner, not once per
# link. The sums are integers, so the result is the result of the adds link by link, and
# new partners take their slots in the order of their first neighbor, as link by link.
@inline function _commit_pairs!(
        cell, σ, rel::Relation{N, K}, lat, prop, status, lk::Val
    ) where {N, K}
    o, n = prop.old, prop.new
    x = prop.x
    # the owners of the target's neighbors (0 outside the lattice), read once
    nb = _store_neighbors(σ, lat, rel, x)
    for k in 1:K
        _commit_partner!(cell, status, rel, lat, nb, o, n, x, k, lk)
    end
    return nothing
end

# The links of the target x to the owner q of its k-th neighbor, all at once, when k is
# the first neighbor that q owns. The partner is read by a fold over the constant indices
# of `nb` (`_tuple_at`), not at the run-time index k. A function of k, not the loop body:
# the loop counter stays out of the folds' closures.
@inline function _commit_partner!(cell, status, rel, lat, nb, o, n, x, k, lk::Val)
    q = _tuple_at(nb, k)
    q == Int32(0) && return nothing               # the medium is no partner
    _owned_before(nb, q, k) && return nothing     # counted at q's first neighbor
    m, D = _links_to(nb, rel, lat, x, q)
    # the m links leave the pair (old, q) and join the pair (new, q)
    if q != o && o != 0
        _pair_add!(cell, status, lat, o, q, x, m, D, Int32(-1), lk)
        _pair_add!(cell, status, lat, q, o, x, m, D, Int32(-1), lk)
    end
    if q != n && n != 0
        _pair_add!(cell, status, lat, n, q, x, m, D, Int32(1), lk)
        _pair_add!(cell, status, lat, q, n, x, m, D, Int32(1), lk)
    end
    return nothing
end

# The links of the target x to partner q: their number m and the sum D of their offsets
# y - x (each by `min_image`, as a link's offset in the sums), as Int32. A fold over the
# constant indices 1:K; an owner outside the lattice is 0, which is never q. Unchecked:
# m ≤ K and |D| ≤ K × the relation's reach.
@inline function _links_to(
        nb::NTuple{K, Int32}, rel::Relation{N, K}, lat, x, q
    ) where {N, K}
    @inline function link(k)
        _, y = shift(lat, x, rel.offsets[k])
        d = min_image(lat, y, x)
        hit = nb[k] == q
        return (Int32(hit), ntuple(e -> ifelse(hit, d[e] % Int32, Int32(0)), Val(N)))
    end
    t = ntuple(link, Val(K))
    zero_links = (Int32(0), ntuple(_ -> Int32(0), Val(N)))
    return foldl((a, b) -> (a[1] + b[1], map(+, a[2], b[2])), t; init = zero_links)
end

# The m links of site x to partner q, with offset sum D, by s ∈ {-1, 1}, in row c's slot
# for q
@inline function _pair_add!(cell, status, lat, c, q, x, m, D, s::Int32, lk::Val)
    j = _pair_slot!(cell.pair_cell, status, c, q, lk)
    j == 0 && return nothing
    _slot_add!(cell.pair_count, j, c, s * m, lk)
    _pair_sum_add!(cell, lat, c, j, x, m, D, s, lk)
    return nothing
end

# Add v to entry (i, c) of a store column: atomic on the lockless checkerboard
# (`Val(true)`), else a load and a store (one copy commits at a time). i is a row of the
# column (a slot, or a slot's sum entry) and c a cell number ≤ capacity, its columns.
@inline function _slot_add!(a, i, c, v, ::Val{true})
    # bounds: i ≤ the rows of the column and c ≤ capacity, its columns (the callers')
    @inbounds Atomix.@atomic a[i, c] += v
    return nothing
end
@inline _slot_add!(a, i, c, v, ::Val{false}) = (@inbounds a[i, c] += v; nothing)

@inline function _pair_sum_add!(
        cell, lat::Lattice{N}, c, j, x, m, D, s::Int32, lk::Val
    ) where {N}
    _has_pair_sums(cell) || return nothing
    δ = min_image(lat, x, anchor(cell, c, Val(N)))
    for e in 1:N
        # The sum of the m links' values 2δ + d. Unchecked: |δ| ≤ the lattice side (the
        # minimum image) and m ≤ K, so |2mδ + D| ≤ K × (2 × the side + the relation
        # radius) fits Int32. The slot's sum adds one such value per link and stays within
        # count × (2 × the cell's extent about its anchor + the radius), which fits Int32
        # while that product is below 2^31 (for example 10^5 links of a cell 10^4 sites
        # across). The values wrap as the adds of each link would.
        v = (2 * Int(m) * δ[e] + Int(D[e])) % Int32
        # (j - 1)·N + e ≤ degree·N, the rows of pair_sum
        _slot_add!(cell.pair_sum, (j - 1) * N + e, c, s * v, lk)
    end
    return nothing
end

# The slot of partner q in row c, inserted at the first empty slot when it is new; 0 when
# the row is full (its cell recorded in `status`). `Val(true)`, the default: lockless, see
# the file header. `Val(false)`: one copy commits at a time, so plain loads and stores.
@inline function _pair_slot!(ids, status, c, q, ::Val{L} = Val(true)) where {L}
    q32 = q % Int32                              # a cell number fits Int32 (σ's type)
    for j in 1:size(ids, 1)
        if L
            # bounds: j over the rows of ids; c is a cell number ≤ capacity, its columns.
            # An atomic load: another work item may be inserting into this slot.
            cur = @inbounds Atomix.@atomic :monotonic ids[j, c]
            cur == q32 && return j
            if cur == Int32(0)
                # bounds: as above
                old, ok = @inbounds Atomix.@atomicreplace ids[j, c] Int32(0) => q32
                (ok || old == q32) && return j
            end
        else
            cur = @inbounds ids[j, c]            # bounds: as above
            cur == q32 && return j
            if cur == Int32(0)
                @inbounds ids[j, c] = q32
                return j
            end
        end
    end
    if L
        @inbounds Atomix.@atomic status[1] max (c % UInt32)     # status has one entry
    else
        status[1] = max(status[1], c % UInt32)
    end
    return 0
end

# Row c without its slots of count 0, the others moved up in order; the freed slots
# cleared. Between sweeps only: nothing may insert into the row meanwhile.
@inline function _compact_pairs!(cell, c)
    ids = cell.pair_cell
    cnt = cell.pair_count
    w = 0
    filled = 0
    for j in 1:size(ids, 1)
        # bounds: j over the rows of ids and cnt (same size); c ≤ capacity, their columns
        id = @inbounds ids[j, c]
        id == Int32(0) && break
        filled = j
        n = @inbounds cnt[j, c]                # bounds: cnt has the size of ids
        n == Int32(0) && continue
        w += 1
        if w != j
            @inbounds ids[w, c] = id           # bounds: w < j, a row of ids
            @inbounds cnt[w, c] = n            # bounds: w < j, a row of cnt
            _move_pair_sum!(cell, c, w, j)
        end
    end
    for j in (w + 1):filled
        # bounds: w < j ≤ filled ≤ the rows
        @inbounds ids[j, c] = Int32(0)
        @inbounds cnt[j, c] = Int32(0)         # bounds: cnt has the size of ids
        _move_pair_sum!(cell, c, j, 0)
    end
    return nothing
end

# slot j's sums into slot w of row c (j = 0: clear slot w)
@inline function _move_pair_sum!(cell, c, w, j)
    _has_pair_sums(cell) || return nothing
    S = cell.pair_sum
    N = size(S, 1) ÷ size(cell.pair_cell, 1)
    for e in 1:N
        # bounds: w, j ≤ the slots, so (w - 1)·N + e ≤ N × slots = the rows of S
        @inbounds S[(w - 1) * N + e, c] = j == 0 ? Int32(0) : S[(j - 1) * N + e, c]
    end
    return nothing
end

# Row c's sums after its anchor moved by `shift` sites (`_recenter!`): each link's contact
# point moves by -shift, twice in half sites
@inline function _shift_pair_sums!(cell, c, shift::NTuple{N, Int}) where {N}
    _has_pair_sums(cell) || return nothing
    for j in 1:size(cell.pair_cell, 1)
        # bounds: j over the slots; c ≤ capacity, the columns
        @inbounds(cell.pair_cell[j, c]) == Int32(0) && break
        n = Int(@inbounds cell.pair_count[j, c])   # bounds: pair_count is as pair_cell
        # e a constant (an unrolled `ntuple`), so `shift` stays off the stack
        ntuple(Val(N)) do e
            # bounds: e ≤ N and j ≤ degree, so (j - 1)·N + e ≤ N × degree, the rows of
            # pair_sum (preflight). Unchecked overflow: the shifted sum is again a sum of
            # in-range contact points
            @inbounds cell.pair_sum[(j - 1) * N + e, c] -= (2 * n * shift[e]) % Int32
            return nothing
        end
    end
    return nothing
end

# every row after a host sweep (`SequentialCPM`); no code without a store
_compact_pairs_host!(cell, ::Nothing) = nothing
_compact_pairs_host!(cell, ::ContactPairs) = _compact_rows!(cell)
function _compact_rows!(cell)
    for c in axes(cell.pair_cell, 2)
        _compact_pairs!(cell, c)
    end
    return nothing
end

"""
    pair_slot(cell, c, n) -> Int

Return the slot of cell `n` in cell `c`'s row of the per-pair contact store, or `0` if `n`
is not there or if `c` or `n` is the medium. The slot may hold a count of 0 until the
compaction after the sweep. It works on the device and on the host.

# Reads during a sweep
Read in the copy step (`delta_H`), the store holds the copies committed so far in the MCS.
A slot may hold a count of 0 until the compaction after the sweep. On `CheckerboardCPM`,
another work item may change a slot while it is read: each id, count and sum is read whole,
in one 32-bit load, but a count and its sums are not read together, and a read can miss a
commit of the same phase. The slot order follows the
order of the inserts, so it can differ between runs and backends; look partners up by
number, not by slot. Between sweeps the rows are compacted and exact.

# Arguments
- `cell`: the cell state, with the columns of [`contact_pair_state`](@ref).
- `c`, `n`: cell numbers.

# Returns
- `Int`: the slot, or `0`.

See also [`pair_contacts`](@ref), [`pair_point`](@ref).
"""
@inline pair_slot(cell, c, n) = _find_slot(cell, c, n, Val(true))

# `pair_slot` with the load of `_store_load`: `Val(true)` on the lockless checkerboard and
# from the public functions, which have no context; `Val(false)` when one copy runs at a
# time
@inline function _find_slot(cell, c, n, lk::Val)
    ((c == 0) | (n == 0)) && return 0              # the medium has no row and no slot
    ids = cell.pair_cell
    for j in 1:size(ids, 1)
        # j over the slots; c ≠ 0 is a cell id ≤ capacity, the columns. Another work item
        # may be inserting into this slot.
        id = _store_load(ids, j, c, lk)
        id == n && return j
        id == Int32(0) && return 0
    end
    return 0
end

# A copy-step load of entry (i, c) of a store column (the file header, "Lockless reads"):
# an `unordered` atomic load on the lockless checkerboard (`Val(true)`), else a plain
# load. i is a row of the column (a slot, or a slot's sum entry) and c a cell number ≤
# capacity, its columns.
@inline function _store_load(a, i, c, ::Val{true})
    return @inbounds Atomix.@atomic :unordered a[i, c]   # bounds: the callers' (i, c)
end
@inline _store_load(a, i, c, ::Val{false}) = @inbounds a[i, c]   # bounds: as above

"""
    pair_contacts(cell, c, n) -> Int32

Return the number of links between cells `c` and `n` in the per-pair contact store (0 if
they do not touch, or if `c` or `n` is the medium). It works on the device and on the host.

# Reads during a sweep
Read in the copy step (`delta_H`), the store holds the copies committed so far in the MCS.
A slot may hold a count of 0 until the compaction after the sweep. On `CheckerboardCPM`,
another work item may change a slot while it is read: each id, count and sum is read whole,
in one 32-bit load, but a count and its sums are not read together, and a read can miss a
commit of the same phase. The slot order follows the
order of the inserts, so it can differ between runs and backends; look partners up by
number, not by slot. Between sweeps the rows are compacted and exact.

# Arguments
- `cell`: the cell state, with the columns of [`contact_pair_state`](@ref).
- `c`, `n`: cell numbers.

# Returns
- `Int32`: the count.

See also [`pair_slot`](@ref), [`pair_point`](@ref).
"""
@inline function pair_contacts(cell, c, n)
    j = pair_slot(cell, c, n)
    j == 0 && return Int32(0)
    cnt = cell.pair_count
    # 0 < j ≤ the slots and c ≠ 0 (`pair_slot`); pair_count has the size of pair_cell
    # (preflight). Another work item may change the count.
    return _store_load(cnt, j, c, Val(true))
end

"""
    pair_point(T, cell, lattice, c, j) -> NTuple{N, T}

Return the mean contact point of slot `j` of cell `c` in the per-pair contact store,
relative to the centroid of `c`.

The point and the centroid are both formed from integer sums about `c`'s anchor, so the
difference is exact up to the one division in `T`. It works on the device and on the host.
The cell must keep the moment trackers and the contact-point sums.

The result is always finite. A slot with no contact point gives the zero offset (the
centroid itself): `c` or `j` below 1 (the medium, or a partner [`pair_slot`](@ref) did not
find), a count of 0 or less, or a cell with no sites. `pair_point` reads the count once,
itself: during a sweep on `CheckerboardCPM`, another work item can drop a count to 0
after the caller read it with [`pair_contacts`](@ref), and the zero offset is then the
result. Weight the point by the count when a term must vanish with the contact. The other
caveats of reads during a sweep are those of [`pair_contacts`](@ref). The offset is in the
lattice's index coordinates, as the moment trackers; on a hexagonal lattice these are not
Cartesian (compare [`embed`](@ref)).

# Arguments
- `T`: the float type of the result.
- `cell`: the cell state, with `volume`, the moments and the columns of
  [`contact_pair_state`](@ref) with `anchor`.
- `lattice::Lattice{N}`: the lattice.
- `c`: the cell number.
- `j`: the slot, from [`pair_slot`](@ref) or a scan of the row (`0`: no slot).

# Returns
- `NTuple{N, T}`: the offset of the mean contact point from the centroid, in lattice
  coordinates; the zero offset for a slot with no contact point.

See also [`pair_slot`](@ref), [`centroid`](@ref).
"""
@inline function pair_point(::Type{T}, cell, ::Lattice{N}, c, j) where {T, N}
    none = ntuple(_ -> zero(T), Val(N))
    ((c < 1) | (j < 1)) && return none
    cnt = cell.pair_count
    S = cell.pair_sum
    # 1 ≤ c ≤ capacity, a cell id, and 1 ≤ j ≤ degree, a slot (`pair_slot`). One load of
    # the count: another work item may change it (it is checked here). On SPIR-V and
    # Metal it is a plain load, and "one load" holds as it does for V below (D-406).
    n = Int64(_store_load(cnt, j, c, Val(true)))
    # `volume` and `m1` are plain loads, as every copy-step read of the cell trackers is
    # (`centroid`, `centroid_shift`, `read_cell`, a ΔH's volume term), although commits add
    # to them atomically (#200). An atomic load here alone would not make the copy step
    # race-free: the ΔH that calls `pair_point` reads the same columns plainly. A change
    # belongs to all tracker reads (parallel-mechanisms §5.8). The result stays finite: V
    # is loaded once and checked before it divides, and m1 enters only the numerator. For
    # c = `old` or `new`, V ≥ 1 during the copy, since nothing else writes the target or
    # its source. "Loaded once" holds in practice, not under LLVM's formal memory model
    # (a racing plain load may be repeated); `_centroid` makes the same assumption.
    V = Int64(@inbounds cell.volume[c])        # bounds: 1 ≤ c ≤ capacity, the cells
    ((n <= 0) | (V <= 0)) && return none
    return ntuple(Val(N)) do e
        # e ≤ N, so (j - 1)·N + e ≤ N × degree, the rows of pair_sum (preflight)
        s = Int64(_store_load(S, (j - 1) * N + e, c, Val(true)))
        m = Int64(@inbounds cell.m1[e, c])     # bounds: e ≤ N, the rows of m1
        # Σ/(2n) − m1/V over one denominator, in integers; n, V > 0
        T(V * s - 2 * n * m) / T(2 * n * V)
    end
end

# ---------------------------------------------------------------------------------------
# The geometry of each touching cell pair before and after a copy (`interfaces(k, k)`,
# W5.3d, D-386): the link count of the pair, the distance of the pair's mean contact point
# from each cell's long axis, and each cell's eccentricity. 2D only (a long axis needs
# `orientation`, D-381).
#
# A copy x: o → w changes the pairs of o and of w. For a store neighbor y = x + d with
# q = σ(y) ≠ 0, the link (x, y) leaves the pair (o, q) when q ≠ o and joins the pair
# (w, q) when q ≠ w, as `_commit_pairs!` applies it. In the row of a cell f of the pair
# the sum changes by ±(2δ_f(x) + d), with δ_f(x) the minimum-image offset of x from f's
# anchor. The moments of o and w change as in `_moments_after`; a third cell keeps its
# moments. So the after-values are the store's values once the copy commits, and the
# pairs of other cells do not change.

"""
    interface_frame(T, st, ctx, prop) -> NamedTuple

Return the per-copy values that [`interface_at`](@ref) reads.

Together with [`interface_slots`](@ref) and [`interface_at`](@ref) it computes the change
of an energy summed over the touching cell pairs (`interfaces(k, k)`, D-386), so that
generated code can evaluate the pair energy inline. The frame holds the copy's cells
`old` and `new`, the owners of the target's neighbors over the store's relation, and
the moments, the long axis and the eccentricity of `old` and `new` before and after the
copy. 2D lattices only.

The state must keep the moment trackers and a per-pair contact store with contact-point
sums ([`contact_pair_state`](@ref) with `anchor`), and `ctx.contact_pairs` must be its
resolved [`ContactPairs`](@ref).

# Arguments
- `T::Type`: the float type of the values.
- `st`: the state, with `ownership` and the cell columns.
- `ctx`: the kernel context; the function reads `ctx.lattice` and `ctx.contact_pairs`.
- `prop::Proposal{2}`: the copy attempt.

# Returns
- `(; o, w, x, nb, og, wg, slots)`.

# Examples
The loop of a ΔH (two loops: a `break` in `for side in 1:4, k in …` would end both):
```julia
fr = interface_frame(T, st, ctx, prop)
for side in 1:4
    for k in 1:interface_slots(fr, side)
        a, b, mode, g0, g1 = interface_at(T, fr, st.cell, ctx, side, k)
        mode < 0 && break                      # the end of the row
        mode & 2 == 0 || (dH += E(a, b, g1))   # the pair after the copy
        mode & 1 == 0 || (dH -= E(a, b, g0))   # the pair before it
    end
end
```
"""
@inline function interface_frame(::Type{T}, st, ctx, prop::Proposal{2}) where {T}
    lat = ctx.lattice
    cell = st.cell
    x = prop.x
    nb = _store_neighbors(st.ownership, lat, ctx.contact_pairs.relation, x)
    og = _copy_cell(T, cell, lat, prop.old, x, -1)
    wg = _copy_cell(T, cell, lat, prop.new, x, 1)
    return (; o = prop.old, w = prop.new, x, nb, og, wg, slots = size(cell.pair_cell, 1))
end

"""
    interface_slots(fr, side) -> Int

Return the number of indices `k` of one side of the frame `fr` from
[`interface_frame`](@ref): the row length for sides 1 and 2, the number of the relation's
offsets for side 3, and 1 for side 4. On sides 1 and 2, [`interface_at`](@ref) can end the
side before this bound (`mode == -1`).
"""
@inline function interface_slots(fr, side::Int)
    return side <= 2 ? fr.slots : side == 3 ? length(fr.nb) : 1
end

"""
    interface_at(T, fr, cell, ctx, side, k) -> (a, b, mode, g0, g1)

Read one cell pair of the frame `fr` from [`interface_frame`](@ref), before and after the
copy.

The pairs whose geometry a copy x: `old` → `new` can change are visited once each:
- side 1: slot `k` of the row of `old`, without `new`;
- side 2: slot `k` of the row of `new`, without `old`;
- side 3: the owner of the `k`-th neighbor of x, when it is a new partner of `new` (not
  in its row, and first among the neighbors);
- side 4 (`k = 1`): the pair (`old`, `new`).

Each geometry `g` is `(n, ℓa, ℓb, εa, εb)`:
- `n::Int32`, the number of links of the pair (the DSL's `common_surface_area`);
- `ℓa`, `ℓb`, the distances of the pair's mean contact point from the long axes of `a`
  and `b`, each measured from that cell's centroid (Cartesian on a hexagonal lattice);
- `εa`, `εb`, the eccentricities of `a` and `b`, equal to `CorePotts.eccentricity`.

A pair counts only with a count above 0 and two cells with sites: `mode` has bit 1 when
the pair counts before the copy and bit 2 when it counts after it (0: nothing to count).
A geometry that does not count is all zeros. A slot of count 0 that the compaction has not
removed yet does not count; on a copy that kills `old`, every pair of `old` counts
before and not after.

On sides 1 and 2, `mode == -1` marks the end of the row: slot `k` is empty, or the cell
is the medium (no row). The filled slots of a row come first and no slot empties during a
sweep, so the later slots of the side are empty too: stop the side's loop there, before
the bits are read (`mode < 0 && break`; -1 has both bits). A slot of count 0 is not empty
and does not end the row. Sides 3 and 4 never return -1.

Each point is taken about its own cell's anchor. With the store resolved against a lattice
without a periodic axis (as a problem resolves it, see [`ContactPairs`](@ref)), a
partner's count and sums follow from the slot in the row of `old` or `new` and the two
anchors; otherwise they come from a scan of the partner's row.

On `CheckerboardCPM` the store is read with `unordered` atomic loads, as
[`pair_point`](@ref) reads it, and on `SequentialCPM` with plain loads; the moments are
read with plain loads. The caveats for reads during a sweep on `CheckerboardCPM` are
those of [`pair_point`](@ref). The function does not allocate and does not throw.

# Arguments
- `T::Type`: the float type of the distances.
- `fr`: the frame.
- `cell`: the cell state, `st.cell`.
- `ctx`: the kernel context; the function reads `ctx.lattice`. The partner's volume is
  read through [`read_cell`](@ref).
- `side::Int`: 1 to 4, as above.
- `k::Int`: the index, `1:interface_slots(fr, side)`.

# Returns
- `(a, b, mode, g0, g1)`: the pair's cells (`a` is `old` or `new`; both 0 when there is
  nothing to count), the mode (-1 to 3; -1: the end of the row), and the geometry before
  and after the copy.

See also [`interface_frame`](@ref), [`pair_point`](@ref).
"""
@inline function interface_at(::Type{T}, fr, cell, ctx, side::Int, k::Int) where {T}
    o, w, x, lat = fr.o, fr.w, fr.x, ctx.lattice
    # Each side passes the frames of its two cells, not a select between the frames of
    # `old` and `new`: on ROCm that select kept a third frame live and the sweep spilled
    # registers (PR 2 of the kernel shrink). A partner q on sides 1 to 3 is neither `old`
    # nor `new`: a row does not hold its own cell, and `other` and side 3's tests exclude
    # the other one.
    lk = Val(_lockless(ctx))               # the store's loads (`_store_load`)
    if side == 1
        q, ended = _row_partner(cell, o, w, k, lk)
        ended && return _end_of_row(T)
        q == Int32(0) && return _no_interface(T)
        qg = _third_cell(T, cell, ctx, lat, q, x)
        return _interface_pair(T, fr, cell, ctx, o, q, k, fr.og, qg)
    elseif side == 2
        q, ended = _row_partner(cell, w, o, k, lk)
        ended && return _end_of_row(T)
        q == Int32(0) && return _no_interface(T)
        qg = _third_cell(T, cell, ctx, lat, q, x)
        return _interface_pair(T, fr, cell, ctx, w, q, k, fr.wg, qg)
    elseif side == 3
        q = _tuple_at(fr.nb, k)
        ((w == 0) | (q == Int32(0)) | (q == w) | (q == o)) && return _no_interface(T)
        _owned_before(fr.nb, q, k) && return _no_interface(T)
        _find_slot(cell, w, q, lk) == 0 || return _no_interface(T)   # side 2 visits it
        qg = _third_cell(T, cell, ctx, lat, q, x)
        return _interface_pair(T, fr, cell, ctx, w, q, 0, fr.wg, qg)
    else
        ((o == 0) | (w == 0)) && return _no_interface(T)
        jw = _find_slot(cell, o, w, lk)
        return _interface_pair(T, fr, cell, ctx, o, w, jw, fr.og, fr.wg)
    end
end

# The partner in slot k of the row of c, a cell of the copy, or 0 (none, or `other`), and
# whether the row ends at slot k: an empty slot, or c the medium (no row). The filled
# slots of a row are its first ones and no slot empties during a sweep (the file header),
# so the slots after an empty one are empty too. On the lockless checkerboard an insert
# can fill slot k after this load, and the side ends without the new partner. Each side
# reads its rows separately, so this is not one snapshot of the copy: side 3 reads the
# row of `new` again (`_find_slot`), and a partner inserted into it after side 2 ended can
# be skipped by both sides. A full scan of the row had the same race (D-370): a load of a
# slot before the insert missed the partner too. lk: the load of `_store_load`.
@inline function _row_partner(cell, c, other, k, lk::Val)
    c == 0 && return Int32(0), true
    # k ≤ size(cell.pair_cell, 1), the caller's `interface_slots`; c ≠ 0 is a cell of the
    # copy ≤ capacity. Another work item may be inserting into this slot.
    q = _store_load(cell.pair_cell, k, c, lk)
    return ifelse(q == other, Int32(0), q), q == Int32(0)
end

@inline function _no_interface(::Type{T}) where {T}
    g = _no_geometry(T)
    return (Int32(0), Int32(0), 0, g, g)
end
# the end of a row (sides 1 and 2): mode -1, nothing to count
@inline function _end_of_row(::Type{T}) where {T}
    g = _no_geometry(T)
    return (Int32(0), Int32(0), -1, g, g)
end
@inline _no_geometry(::Type{T}) where {T} = (Int32(0), zero(T), zero(T), zero(T), zero(T))

# Entry k of the neighbor owners `nb`, and whether an entry before it is q: each a fold
# over the constant indices 1:K, not a read at the run-time index k. A tuple read at a
# run-time index is a bounds check (a throw exit) and a private copy of the tuple (192 B
# of scratch per work item in the Zajac sweep on ROCm). An index outside 1:K reads 0.
@inline function _tuple_at(nb::NTuple{K, Int32}, k::Int) where {K}
    return foldl(|, ntuple(j -> ifelse(j == k, nb[j], Int32(0)), Val(K)); init = Int32(0))
end
@inline function _owned_before(nb::NTuple{K, Int32}, q, k::Int) where {K}
    return foldl(|, ntuple(j -> (j < k) & (nb[j] == q), Val(K)); init = false)
end

# The owners of the target's neighbors over the store's relation (0 outside the lattice),
# as `_commit_pairs!` reads them. The link offsets are not kept: `_copy_links` computes
# them again, so the frame holds K words and not 5K. An inlined closure, as in
# `covariance`: on the host Julia did not inline the do-block form (a call per neighbor).
@inline function _store_neighbors(σ, lat, rel::Relation{N, K}, x) where {N, K}
    @inline function owner(k)
        inside, y = shift(lat, x, rel.offsets[k])
        # bounds: y is inside the lattice, so its linear index ≤ nsites = length(σ)
        return inside ? (@inbounds σ[linear_index(lat, y)]) % Int32 : Int32(0)
    end
    return ntuple(owner, Val(K))
end

# A cell of the copy (s = -1: old, s = +1: new) before and after it: volume, first moments,
# (axis, eccentricity), and the target's offset in the frame of the cell's sums. The
# medium (c = 0) has none. The volumes and the offset are kept as Int32, as the pair
# values of `_slot_load` are: the frames stay live through the ΔH's loop over the pairs,
# and on ROCm 64-bit values there spilled registers. Both fit: V ≤ 2³¹ - 1, as a 2D cell
# leaves the range of the moment descriptors at about 4·10⁶ sites (`_scaled_covariance`),
# and |δx| ≤ n/2 on an axis of n < 2³² sites. `_interface_pair` computes in Int.
@inline function _copy_cell(::Type{T}, cell, lat::Lattice{2}, c, x, s::Int) where {T}
    if c == 0
        z = (Int32(0), Int32(0))
        ax = ((one(T), zero(T)), zero(T))
        m = (0, 0)
        return (; V0 = Int32(0), m0 = m, ax0 = ax, V1 = Int32(0), m1 = m, ax1 = ax, δx = z)
    end
    V0, a1, a2 = _moments(cell, c, Val(2))
    V1, b1, b2 = _moments_after(cell, lat, c, x, s)
    # a cell that gains its first site is anchored there (`_moments_after`)
    δx = (s > 0) & (V0 == 0) ? (0, 0) : min_image(lat, x, anchor(cell, c, Val(2)))
    return (;
        V0 = V0 % Int32, m0 = a1, ax0 = _cell_axis(T, lat, V0, a1, a2),
        V1 = V1 % Int32, m1 = b1, ax1 = _cell_axis(T, lat, V1, b1, b2),
        δx = map(v -> v % Int32, δx),
    )
end

# A third cell q, unchanged by the copy, in the form of `_copy_cell`
@inline function _third_cell(::Type{T}, cell, ctx, lat::Lattice{2}, q, x) where {T}
    V = Int(read_cell(ctx, cell.volume, q))
    # bounds: q ≠ 0 is a partner in the store, a cell ≤ capacity; d ≤ 2 and p ≤ 3, the
    # rows of m1 and m2
    m1 = ntuple(d -> Int(@inbounds cell.m1[d, q]), Val(2))
    m2 = ntuple(p -> Int(@inbounds cell.m2[p, q]), Val(3))
    ax = _cell_axis(T, lat, V, m1, m2)
    δx = map(v -> v % Int32, min_image(lat, x, anchor(cell, q, Val(2))))
    return (; V0 = V % Int32, m0 = m1, ax0 = ax, V1 = V % Int32, m1, ax1 = ax, δx)
end

# The pair (c, q), c ∈ {old, new}, with jc the slot of q in c's row (0: none), and the
# frames cg of c and qg of q (`_copy_cell`, `_third_cell`)
@inline function _interface_pair(::Type{T}, fr, cell, ctx, c, q, jc, cg, qg) where {T}
    lat = ctx.lattice
    lk = Val(_lockless(ctx))
    nc, Sc = _slot_load(cell, c, jc, lk)
    # one assignment: a variable that the closures below capture and that two branches
    # assign would be boxed
    nq, Sq = _partner_slot(ctx.contact_pairs, cell, c, q, nc, Sc, cg, qg, lk)
    dn, D = _copy_links(fr, ctx.contact_pairs.relation, lat, c, q)
    live0 = (nc > 0) & (cg.V0 > 0) & (qg.V0 > 0)
    g0 = if live0
        sc = (Int(nc), map(Int, Sc), Int(cg.V0), cg.m0, cg.ax0)
        sq = (Int(nq), map(Int, Sq), Int(qg.V0), qg.m0, qg.ax0)
        _pair_geometry(T, lat, sc, sq)
    else
        _no_geometry(T)
    end
    # after the copy: each row's sums move by 2·dn·δ_f(x) + D in its own frame
    nc1 = Int(nc) + Int(dn)
    nq1 = Int(nq) + Int(dn)
    Sc1 = ntuple(e -> Int(Sc[e]) + 2 * Int(dn) * Int(cg.δx[e]) + Int(D[e]), Val(2))
    Sq1 = ntuple(e -> Int(Sq[e]) + 2 * Int(dn) * Int(qg.δx[e]) + Int(D[e]), Val(2))
    live1 = (nc1 > 0) & (cg.V1 > 0) & (qg.V1 > 0)
    g1 = if live1
        sc1 = (nc1, Sc1, Int(cg.V1), cg.m1, cg.ax1)
        sq1 = (nq1, Sq1, Int(qg.V1), qg.m1, qg.ax1)
        _pair_geometry(T, lat, sc1, sq1)
    else
        _no_geometry(T)
    end
    return (c, q, Int(live0) + 2 * Int(live1), g0, g1)
end

# The count and the sums of c's slot in the row of q, for the pair (c, q) whose slot in
# c's row holds (nc, Sc), with cg and qg the frames of c and q.
#
# A store resolved against a lattice without a periodic axis (`ContactPairs{R, true}`)
# computes them from (nc, Sc), without a scan of q's row: both slots hold the same links,
# and a link (s, s′) adds 2(s - a_c) + (s′ - s) to c's sum and 2(s′ - a_q) + (s - s′) to
# q's, with a_c and a_q the anchors (`min_image` is the plain difference). So Sq = Sc +
# 2·nc·(a_c - a_q), and a_c - a_q = δx_q - δx_c, the frames' offsets of the target x. This
# holds whenever the sums are those of the slots' links about the current anchors (a
# re-centering shifts them, `_shift_pair_sums!`, and a slot of count 0 sums to 0), so a
# slot of count 0 that the compaction has not removed gives (0, 0), as its load would. The
# frame offset of a cell that gains its first site is not its anchor (`_copy_cell`), but
# such a cell has no links: nc = 0. On the lockless checkerboard the anchors of cells with
# sites stay fixed during a sweep (`ContactPairs` refuses a lifecycle; `recenter_kernel!`
# runs between sweeps), and c's count and sums are read once, so q's values are those of
# the same read.
#
# Any other store scans q's row and loads the slot. On a periodic axis the minimum images
# do not add up as above: x can lie more than half the axis from a_q (a partner of old or
# new need not touch x), where δx_q wraps and a link's terms do not. The choice is by
# type, so each kernel holds one of the two paths.
@inline function _partner_slot(
        ::ContactPairs{R, true}, cell, c, q, nc, Sc, cg, qg, lk::Val
    ) where {R}
    Sq = ntuple(Val(2)) do e
        # unchecked: the result is the stored sum of q's slot, an Int32
        (Int(Sc[e]) + 2 * Int(nc) * (Int(qg.δx[e]) - Int(cg.δx[e]))) % Int32
    end
    return nc, Sq
end
@inline function _partner_slot(
        ::ContactPairs{R, false}, cell, c, q, nc, Sc, cg, qg, lk::Val
    ) where {R}
    return _slot_load(cell, q, _find_slot(cell, q, c, lk), lk)
end

# The count and the sums of slot j of row c (j = 0: none), by the loads of `_store_load`
# (lk), as Int32: the store's columns are Int32 (`contact_pair_state`)
@inline function _slot_load(cell, c, j, lk::Val)
    j == 0 && return Int32(0), (Int32(0), Int32(0))
    # 1 ≤ j ≤ the slots (`_find_slot` or a row scan) and c ≠ 0 a cell ≤ capacity;
    # pair_count is as pair_cell, and pair_sum has 2 × the slots rows (preflight)
    n = _store_load(cell.pair_count, j, c, lk) % Int32
    S = ntuple(e -> _store_load(cell.pair_sum, (j - 1) * 2 + e, c, lk) % Int32, Val(2))
    return n, S
end

# The copy's change of the count of the pair {c, q} and of the sum of its link offsets d,
# as Int32 (at most K links of offsets within the relation's reach). Each offset d is
# computed as `_commit_pairs!` computes it, from the relation; `inside` is not read (an
# owner outside is 0, which counts for no pair), so the mask is not loaded. An inlined
# closure over the values it reads, not the frame: on the host Julia did not inline the
# do-block form, and each of its calls (K per pair) passed the whole frame by pointer
# (`zajac_150.sequential` +32%, PR #321's CPU A/B).
@inline function _copy_links(fr, rel::Relation{N, K}, lat, c, q) where {N, K}
    o, w, x, nb = fr.o, fr.w, fr.x, fr.nb
    @inline function link(k)
        u = nb[k]
        _, y = shift(lat, x, rel.offsets[k])
        d = min_image(lat, y, x)
        leaves = (u != Int32(0)) & (u != o) & _same_pair(o, u, c, q)  # leaves (o, u)
        joins = (u != Int32(0)) & (u != w) & _same_pair(w, u, c, q)   # joins (w, u)
        s = Int32(joins) - Int32(leaves)
        return (s, s * (d[1] % Int32), s * (d[2] % Int32))
    end
    t = ntuple(link, Val(K))
    dn, D1, D2 = foldl((a, b) -> map(+, a, b), t; init = (Int32(0), Int32(0), Int32(0)))
    return dn, (D1, D2)
end
@inline _same_pair(a, b, c, q) = ((a == c) & (b == q)) | ((a == q) & (b == c))

# (n, ℓc, ℓq, εc, εq) of a pair that counts, from each side's (count, sums, volume, first
# moments, (axis, ε)); each point from its own row
@inline function _pair_geometry(::Type{T}, lat, sc, sq) where {T}
    ℓc = _axis_distance(lat, _point_offset(T, sc[1], sc[2], sc[3], sc[4]), first(sc[5]))
    ℓq = _axis_distance(lat, _point_offset(T, sq[1], sq[2], sq[3], sq[4]), first(sq[5]))
    return (sc[1] % Int32, ℓc, ℓq, last(sc[5]), last(sq[5]))
end

# The mean contact point minus the centroid, in lattice coordinates, from a row's count n
# and sums S and its cell's volume V and first moments m1 (as `pair_point`): one integer
# numerator over one denominator. The zero offset when n or V is not positive.
@inline function _point_offset(::Type{T}, n, S, V, m1) where {T}
    ((n <= 0) | (V <= 0)) && return (zero(T), zero(T))
    return ntuple(e -> T(V * S[e] - 2 * n * m1[e]) / T(2 * n * V), Val(2))
end

# A reference ΔH of `Σ_pairs E(a, b, g)` over the frame, with the energy as a closure:
# tests and documentation (generated code inlines the energy instead)
function _interface_delta(::Type{T}, st, ctx, prop::Proposal, E::F) where {T, F}
    fr = interface_frame(T, st, ctx, prop)
    dH = zero(T)
    # two loops: the `break` at the end of a row ends only the side's loop
    for side in 1:4
        for k in 1:interface_slots(fr, side)
            a, b, mode, g0, g1 = interface_at(T, fr, st.cell, ctx, side, k)
            mode < 0 && break
            mode & 2 == 0 || (dH += E(a, b, g1))
            mode & 1 == 0 || (dH -= E(a, b, g0))
        end
    end
    return dH
end

"""
    interface_pairs(T, st, ctx) -> Vector

Return every touching cell pair of the host state `st` once, with its geometry, for the
total energy of `interfaces(k, k)` terms (D-386).

The pairs are recomputed from `st.ownership` over the relation of `ctx.contact_pairs`, not
read from the store, so a check of the store's energy changes against this total is
independent of the store. Each entry is `(a, b, g)` with `a < b` and `g = (n, ℓa, ℓb, εa,
εb)` as in [`interface_at`](@ref), in increasing order of `(a, b)`. A pair whose cells have
no sites does not occur. 2D lattices only; the state must keep the moment trackers.

# Arguments
- `T::Type`: the float type of the distances.
- `st`: the state, on the host.
- `ctx`: the run context, with `ctx.lattice` and `ctx.contact_pairs`.

# Returns
- `Vector{Tuple{Int32, Int32, Tuple{Int32, T, T, T, T}}}`.

See also [`interface_at`](@ref), [`contact_pair_state`](@ref).
"""
function interface_pairs(::Type{T}, st, ctx) where {T}
    lat = ctx.lattice
    lat isa Lattice{2} ||
        throw(ArgumentError("interface_pairs: 2D lattices only (D-381 `orientation`)"))
    cell = st.cell
    rel = _pairs(relation(ctx.contact_pairs.relation, lat))
    links = _collect_pairs(st.ownership, lat, rel, cell.anchor)
    out = Tuple{Int32, Int32, Tuple{Int32, T, T, T, T}}[]
    for ((a, b), (n, Sa)) in sort!(collect(links); by = first)
        a < b || continue
        nb, Sb = links[(b, a)]
        sa, sb = _host_side(T, cell, lat, a, n, Sa), _host_side(T, cell, lat, b, nb, Sb)
        (sa[3] > 0 && sb[3] > 0) || continue
        push!(out, (a, b, _pair_geometry(T, lat, sa, sb)))
    end
    return out
end
# one cell of a pair, as `_pair_geometry` reads it: (count, sums, volume, m1, (axis, ε))
function _host_side(::Type{T}, cell, lat, c, n, S) where {T}
    V, m1, m2 = _moments(cell, c, Val(2))
    return (n, S, V, m1, _cell_axis(T, lat, V, m1, m2))
end

# The store of the host σ in new host columns of the sizes of `cell`'s; the sums about the
# host anchors `anchor` (`nothing`: no sums). Throws as `_fill_pairs!`, with `hint`.
function _pairs_from_σ(cell, σ, lat, cp::ContactPairs, anchor, hint::String)
    D, ncell = size(cell.pair_cell)
    h = (; pair_cell = zeros(Int32, D, ncell), pair_count = zeros(Int32, D, ncell))
    anchor === nothing || (h = merge(h, (; pair_sum = zeros(Int32, size(cell.pair_sum)))))
    # resolved as in `contact_pair_state`: a hand-built context may hold an unresolved
    # `ContactPairs(Moore(1))`
    rel = _pairs(relation(cp.relation, lat))
    return _fill_pairs!(h, σ, lat, rel, anchor, hint)
end

# Host rebuild of the store from σ (`_rebuild_trackers!`), after the moments
_rebuild_contact_pairs!(stats, st, σ, lat, ::Nothing) = nothing
function _rebuild_contact_pairs!(stats, st, σ, lat, cp::ContactPairs)
    cell = st.cell
    anchor = _has_pair_sums(cell) ? to_host(stats, cell.anchor) : nothing
    h = _pairs_from_σ(
        cell, σ, lat, cp, anchor,
        "rebuild_trackers!: build the state with a larger `degree` (`contact_pair_state`)"
    )
    counted_copy!(stats, cell.pair_cell, h.pair_cell)
    counted_copy!(stats, cell.pair_count, h.pair_count)
    _has_pair_sums(cell) && counted_copy!(stats, cell.pair_sum, h.pair_sum)
    # the store is exact again: a full row recorded before the rebuild no longer applies
    m = st.model
    m isa NamedTuple && haskey(m, PAIR_STATUS) && fill!(getfield(m, PAIR_STATUS), 0x00)
    return nothing
end

# `init`'s checks of a problem with a store (`_preflight`)
function _check_contact_pairs(prob, ::Nothing)
    cell = prob.u0.cell
    (_has_pairs(cell) || _has_pair_sums(cell)) && throw(
        ArgumentError(
            "the state has the columns of a per-pair contact store (`pair_cell`, \
                `pair_sum`) and the problem has no store: pass \
                `relations = (; contact_pairs = ContactPairs(relation))`, or rename the \
                columns"
        )
    )
    return nothing
end
function _check_contact_pairs(prob, cp::ContactPairs)
    cell = prob.u0.cell
    model = prob.u0.model
    (
        _has_pairs(cell) && haskey(cell, :pair_count) && model isa NamedTuple &&
            haskey(model, PAIR_STATUS)
    ) || throw(
        ArgumentError(
            "the contact pair store (`relations.contact_pairs`) needs the columns and the \
                status word of `contact_pair_state`: merge its `cell` and `model` parts \
                into the state"
        )
    )
    D, ncell = size(cell.pair_cell)
    size(cell.pair_count) == (D, ncell) || throw(
        ArgumentError(
            "the contact pair store: `pair_cell` and `pair_count` differ in size; build \
                both with `contact_pair_state`"
        )
    )
    # the slots are found by an Int32 compare-and-swap; the sums are indexed per slot
    N = ndims(prob.lattice)
    (
        eltype(cell.pair_cell) == Int32 && eltype(cell.pair_count) == Int32 &&
            (!_has_pair_sums(cell) || eltype(cell.pair_sum) == Int32)
    ) || throw(
        ArgumentError(
            "the contact pair store needs `Int32` columns; build them with \
                `contact_pair_state`"
        )
    )
    _has_pair_sums(cell) && size(cell.pair_sum) != (N * D, ncell) && throw(
        ArgumentError(
            "the contact pair store: `pair_sum` has size $(size(cell.pair_sum)), not \
                $((N * D, ncell)) (N × degree rows, one column per cell); build it with \
                `contact_pair_state`"
        )
    )
    _has_pair_sums(cell) && !haskey(cell, :anchor) && throw(
        ArgumentError(
            "the contact pair store keeps contact-point sums about the moment anchors, \
                and the state has no moment trackers: merge `init_moments` into the state, \
                or build the store without `anchor`"
        )
    )
    _check_pair_relation(cp.relation)
    # a store resolved for a lattice without a periodic axis derives the partner's sums
    # from the anchors (`_partner_slot`), which a periodic axis breaks
    _closed_pairs(cp) && any(prob.lattice.periodic) && throw(
        ArgumentError(
            "the contact pair store was resolved for a lattice without a periodic axis \
                (`ContactPairs{R, true}`) and the problem's lattice has one: pass \
                `ContactPairs(relation)` and let the problem resolve it against its \
                lattice"
        )
    )
    prob.f.lifecycle === nothing || throw(
        ArgumentError(
            "the contact pair store is not rebuilt by the lifecycle yet: a model with a \
                `Lifecycle` cannot keep a store (`relations.contact_pairs`); drop one of \
                the two"
        )
    )
    _has_convert(prob.f.phases) && throw(
        ArgumentError(
            "the contact pair store is not rebuilt by a conversion pass (`ConvertPass`) \
                yet: a model with one cannot keep a store (`relations.contact_pairs`); \
                drop one of the two"
        )
    )
    _check_pair_store(prob.u0, prob.lattice, cp)
    return nothing
end

# `init` and `reinit!` with a new state: the store of `u0` must be the store of its σ, as
# a copy step keeps it. A `remake` with an edited σ and the old columns would run with a
# wrong store. Once per call, on the host (a device state is copied): the store is rebuilt
# from σ and compared row by row. A row's filled slots are compared as a set, since a run
# keeps them in insert order.
_check_pair_store(u0, lat, ::Nothing) = nothing
function _check_pair_store(u0, lat, cp::ContactPairs)
    cell = u0.cell
    word = _readback(nothing, getfield(u0.model, PAIR_STATUS))
    sums = _has_pair_sums(cell)
    h = _pairs_from_σ(
        cell, _host_array(u0.ownership), host_lattice(nothing, lat), cp,
        sums ? _host_array(cell.anchor) : nothing,
        "init: the state's σ needs a larger `degree`; build the store with \
            `contact_pair_state`"
    )
    S = sums ? _host_array(cell.pair_sum) : nothing
    c = _stale_pair_row(_host_array(cell.pair_cell), _host_array(cell.pair_count), S, h)
    (c == 0 && word == 0) && return nothing
    what = if c == 0
        "its status word records a full row (cell $(Int(word)))"
    elseif sums
        "the row of cell $c differs from the store of σ (σ was edited after the store \
            was built, or a cell reached half the length of a periodic axis, where the \
            contact-point sums no longer hold)"
    else
        "the row of cell $c differs from the store of σ (σ was edited after the store \
            was built)"
    end
    throw(
        ArgumentError(
            "the per-pair contact store of the initial state is stale: $what. Rebuild \
                it from σ with `rebuild_trackers!(u0, ctx, backend)` (`ctx` with the \
                lattice and the relations), or build it again with `contact_pair_state`"
        )
    )
end
_host_array(a) = _ondevice(a) ? to_host(nothing, a) : a

# The first cell whose row differs from the rebuilt store `h` (0: none). A row matches when
# its filled slots come first, hold the rebuilt (partner, count, sums) in any order, and
# its free slots hold zeros.
function _stale_pair_row(ids, cnt, S, h)
    D, ncell = size(ids)
    hS = S === nothing ? nothing : h.pair_sum
    N = S === nothing ? 0 : size(S, 1) ÷ D
    for c in 1:ncell
        k = _filled_slots(ids, c)
        kh = _filled_slots(h.pair_cell, c)
        mine = _pair_row(ids, cnt, S, N, c, 1:k)
        want = _pair_row(h.pair_cell, h.pair_count, hS, N, c, 1:kh)
        mine == want || return c
        free = (k + 1):D
        (all(iszero, view(ids, free, c)) && all(iszero, view(cnt, free, c))) || return c
        S === nothing || all(iszero, view(S, (k * N + 1):(D * N), c)) || return c
    end
    return 0
end
# the slots before the first empty one in row c
_filled_slots(ids, c) = something(findfirst(iszero, view(ids, :, c)), size(ids, 1) + 1) - 1
# the slots `js` of row c as sorted (partner, count, sums) entries
function _pair_row(ids, cnt, S, N, c, js)
    return sort!([(ids[j, c], cnt[j, c], _slot_sums(S, N, j, c)) for j in js])
end
_slot_sums(::Nothing, N, j, c) = Int32[]
_slot_sums(S, N, j, c) = S[((j - 1) * N + 1):(j * N), c]

# whether the MCS order has a conversion pass
function _has_convert(phases::Phases)
    for e in phases.mcs, t in (e isa Repeat ? e.entries : (e,))
        t isa Tuple && any(ph -> ph isa ConvertPass, t) && return true
    end
    return false
end

# The status word at a host read point (`_check_status!`): a full row fails the run
_check_pair_status!(integ) = _check_pair_status!(integ, integ.state.model)
_check_pair_status!(integ, model) = nothing
function _check_pair_status!(integ, model::NamedTuple)
    haskey(model, PAIR_STATUS) || return nothing
    s = _readback(_stats(integ), getfield(model, PAIR_STATUS))
    s == 0 && return nothing
    # an earlier failure (for example `Unstable`) keeps its code
    integ.retcode == SciMLBase.ReturnCode.Default || return nothing
    D = size(integ.state.cell.pair_cell, 1)
    @warn "the run failed: the contact pair row of cell $(Int(s)) had no free slot of its \
        $D (a cell touched more cells in one MCS), detected at MCS $(integ.t); build the \
        state with a larger `degree` (`contact_pair_state`), or, for a model with an \
        `interfaces(…)` term, pass a larger `max_neighbors` to `interfaces`"
    integ.retcode = SciMLBase.ReturnCode.Failure
    return nothing
end
