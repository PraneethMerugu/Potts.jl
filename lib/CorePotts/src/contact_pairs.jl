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

# Arguments
- `relation`: a symmetric relation without the zero offset, for example `Moore(1)`.

# Examples
```julia
relations = (; contact_pairs = ContactPairs(Moore(1)))
prob = PottsProblem(f, st, lattice, (0, 100), p; relations)
```

See also [`contact_pair_state`](@ref), [`commit_contact_pairs!`](@ref).
"""
struct ContactPairs{R}
    relation::R
end
# resolved without the weights: each link counts once
relation(c::ContactPairs, l::Lattice) = ContactPairs(_pairs(relation(c.relation, l)))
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

# The links of σ into the zeroed host columns `cell`, each row in increasing partner
# number; the sums relative to `anchor` (a `N × ncell` matrix) when the columns have them.
# Throws when a row has fewer slots than partners, with the caller's `hint`.
function _fill_pairs!(cell, σ, lat::Lattice{N}, rel, anchor, hint::String) where {N}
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
anchors. The writes are atomic, and a new partner takes its slot by compare-and-swap, so
concurrent checkerboard copies may share a pair. A full row drops the link and records the
cell in the status word [`PAIR_STATUS`](@ref).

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
    return _commit_pairs!(
        st.cell, st.ownership, ctx.contact_pairs.relation, ctx.lattice, prop,
        getfield(st.model, PAIR_STATUS)
    )
end

@inline function _commit_pairs!(cell, σ, rel, lat, prop, status)
    o, n = prop.old, prop.new
    x = prop.x
    for k in 1:length(rel)
        # bounds: k ≤ length(rel), the number of offsets
        inside, y = shift(lat, x, @inbounds rel.offsets[k])
        inside || continue
        # bounds: y is inside the lattice, so its linear index ≤ nsites = length(σ)
        q = @inbounds σ[linear_index(lat, y)]
        q == 0 && continue                       # the medium is no partner
        d = min_image(lat, y, x)
        # the link (t, s′) leaves the pair (old, q) and joins the pair (new, q)
        if q != o && o != 0
            _pair_add!(cell, status, lat, o, q, x, d, Int32(-1))
            _pair_add!(cell, status, lat, q, o, x, d, Int32(-1))
        end
        if q != n && n != 0
            _pair_add!(cell, status, lat, n, q, x, d, Int32(1))
            _pair_add!(cell, status, lat, q, n, x, d, Int32(1))
        end
    end
    return nothing
end

# the link of site x and its neighbor x + d, by s ∈ {-1, 1}, in row c's slot for partner q
@inline function _pair_add!(cell, status, lat, c, q, x, d, s::Int32)
    j = _pair_slot!(cell.pair_cell, status, c, q)
    j == 0 && return nothing
    Atomix.@atomic cell.pair_count[j, c] += s
    _pair_sum_add!(cell, lat, c, j, x, d, s)
    return nothing
end

@inline function _pair_sum_add!(cell, lat::Lattice{N}, c, j, x, d, s::Int32) where {N}
    _has_pair_sums(cell) || return nothing
    δ = min_image(lat, x, anchor(cell, c, Val(N)))
    for e in 1:N
        # unchecked: |δ| ≤ the lattice side (the minimum image), so |2δ + d| ≤ 2 × the side
        # + the relation radius fits Int32. The slot's sum adds one such value per link and
        # stays within count × (2 × the cell's extent about its anchor + the radius), which
        # fits Int32 while that product is below 2^31 (for example 10^5 links of a cell
        # 10^4 sites across).
        v = (2 * δ[e] + d[e]) % Int32
        Atomix.@atomic cell.pair_sum[(j - 1) * N + e, c] += s * v
    end
    return nothing
end

# The slot of partner q in row c, inserted at the first empty slot when it is new; 0 when
# the row is full (its cell recorded in `status`). Lockless: see the file header.
@inline function _pair_slot!(ids, status, c, q)
    q32 = q % Int32                              # a cell number fits Int32 (σ's type)
    for j in 1:size(ids, 1)
        # bounds: j over the rows of ids; c is a cell number ≤ capacity, its columns. An
        # atomic load: another work item may be inserting into this slot.
        cur = @inbounds Atomix.@atomic :monotonic ids[j, c]
        cur == q32 && return j
        if cur == Int32(0)
            old, ok = Atomix.@atomicreplace ids[j, c] Int32(0) => q32
            (ok || old == q32) && return j
        end
    end
    Atomix.@atomic status[1] max (c % UInt32)     # status has one entry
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
        for e in 1:N
            # bounds: e ≤ N and j ≤ degree, so (j - 1)·N + e ≤ N × degree, the rows of
            # pair_sum (preflight). Unchecked overflow: the shifted sum is again a sum of
            # in-range contact points
            @inbounds cell.pair_sum[(j - 1) * N + e, c] -= (2 * n * shift[e]) % Int32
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
another work item may change a slot while it is read: each count and each sum is read
atomically, but a count and its sums are not read together. The slot order follows the
order of the inserts, so it can differ between runs and backends; look partners up by
number, not by slot. Between sweeps the rows are compacted and exact.

# Arguments
- `cell`: the cell state, with the columns of [`contact_pair_state`](@ref).
- `c`, `n`: cell numbers.

# Returns
- `Int`: the slot, or `0`.

See also [`pair_contacts`](@ref), [`pair_point`](@ref).
"""
@inline function pair_slot(cell, c, n)
    ((c == 0) | (n == 0)) && return 0              # the medium has no row and no slot
    ids = cell.pair_cell
    for j in 1:size(ids, 1)
        # bounds: j over the slots; c ≠ 0 is a cell id ≤ capacity, the columns. An atomic
        # load: another work item may be inserting into this slot.
        id = @inbounds Atomix.@atomic :monotonic ids[j, c]
        id == n && return j
        id == Int32(0) && return 0
    end
    return 0
end

"""
    pair_contacts(cell, c, n) -> Int32

Return the number of links between cells `c` and `n` in the per-pair contact store (0 if
they do not touch, or if `c` or `n` is the medium). It works on the device and on the host.

# Reads during a sweep
Read in the copy step (`delta_H`), the store holds the copies committed so far in the MCS.
A slot may hold a count of 0 until the compaction after the sweep. On `CheckerboardCPM`,
another work item may change a slot while it is read: each count and each sum is read
atomically, but a count and its sums are not read together. The slot order follows the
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
    # bounds: 0 < j ≤ the slots and c ≠ 0 (`pair_slot`); pair_count has the size of
    # pair_cell (preflight). An atomic load: another work item may change the count.
    return @inbounds Atomix.@atomic :monotonic cnt[j, c]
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
    # bounds: 1 ≤ c ≤ capacity, a cell id, and 1 ≤ j ≤ degree, a slot (`pair_slot`). One
    # atomic load of the count: another work item may change it (it is checked here).
    n = Int64(@inbounds Atomix.@atomic :monotonic cnt[j, c])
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
        # bounds: e ≤ N, so (j - 1)·N + e ≤ N × degree, the rows of pair_sum (preflight)
        s = Int64(@inbounds Atomix.@atomic :monotonic S[(j - 1) * N + e, c])
        m = Int64(@inbounds cell.m1[e, c])     # bounds: e ≤ N, the rows of m1
        # Σ/(2n) − m1/V over one denominator, in integers; n, V > 0
        T(V * s - 2 * n * m) / T(2 * n * V)
    end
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
        state with a larger `degree` (`contact_pair_state`)"
    integ.retcode = SciMLBase.ReturnCode.Failure
    return nothing
end
