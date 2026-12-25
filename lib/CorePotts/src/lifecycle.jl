# Cell lifecycle: division, removal, kind transition, creation and id reuse
# (INTERNALS §1.7 as amended by D-089 and D-332).
#
# One pipeline (`lifecycle_pipeline.jl`) on every backend and for every algorithm: per
# checked MCS the allocation scan reads an event code per cell and gives the daughters the
# lowest free ids (deferral on exhausted capacity), then the site walk partitions sites by
# plane, removes cells, sets kinds, applies the daughter state rules and updates the
# trackers, with no host decision. A quiet MCS ends after the scan's probe; the statistics
# are folded into `integ.stats` at host read points (on the CPU at once, on event rounds).
#
# Cell ids are `1:capacity`; an id is free when its volume is zero. Reusing an id increments
# its generation, so cell-addressed randomness never replays.

"""
    EVENT_NONE

The lifecycle trigger code `Int32(0)`: no lifecycle event for the cell.

See also [`Lifecycle`](@ref).
"""
const EVENT_NONE = Int32(0)
"""
    EVENT_DIVIDE

The lifecycle trigger code `Int32(1)`: the cell divides alone along `Lifecycle.normal`.

See also [`Lifecycle`](@ref), [`transitioning`](@ref).
"""
const EVENT_DIVIDE = Int32(1)
"""
    EVENT_REMOVE

The lifecycle trigger code `Int32(2)`: the cell is removed and its sites become medium.

See also [`Lifecycle`](@ref).
"""
const EVENT_REMOVE = Int32(2)
"""
    EVENT_TRANSITION

The lifecycle trigger code `Int32(3)`: the cell changes to the kind that
`Lifecycle.kind` returns.

See also [`Lifecycle`](@ref), [`transitioning`](@ref).
"""
const EVENT_TRANSITION = Int32(3)
"""
    EVENT_DIVIDE_CLUSTER

The lifecycle trigger code `Int32(4)`: the cell's compartment cluster divides as a unit.
Only the root's event counts.

See also [`Lifecycle`](@ref).
"""
const EVENT_DIVIDE_CLUSTER = Int32(4)
# A division that also transitions the dividing cell (A-17): the transition bit on
# `EVENT_DIVIDE` or `EVENT_DIVIDE_CLUSTER` (`transitioning`). The transition is applied
# before the division: the `kind` hook reads the cell before it divides, the daughter state
# rules read the new kind, and both halves carry it (R8's priority "transition > divide").
const _TRANSITIONING = Int32(0x10)
# a cluster member that transitions and divides with its cluster in the same MCS
const _EVENT_DIVIDE_CLUSTER_TRANSITION = EVENT_DIVIDE_CLUSTER | _TRANSITIONING

"""
    transitioning(event) -> Int32

Return the trigger value for a cell that both transitions and has `event`.

`event` is [`EVENT_DIVIDE`](@ref) (the cell divides alone) or
[`EVENT_DIVIDE_CLUSTER`](@ref) (its cluster divides; the cell is the root). The cell
transitions to `kind(st, p, ctx, key, mcs, c)`, as for [`EVENT_TRANSITION`](@ref). The
transition is applied first: the `kind` hook sees the cell before the division, the
daughter state rules see the new kind, and both halves carry it. A division that is
deferred (no free slot) still transitions the cell. `stats.lifecycle.transitions` counts
the cell once.

It composes with [`ruled_event`](@ref): `ruled_event(transitioning(e), i)`. It runs
inside the trigger kernel, so it does not check `event`. The lifecycle flags any other event
and throws an `ArgumentError` at the MCS's read point.

# Arguments
- `event`: `EVENT_DIVIDE` or `EVENT_DIVIDE_CLUSTER`.

# Returns
- `Int32`: the event with its transition bit set.

# Examples
```jldoctest
julia> using CorePotts

julia> using CorePotts: EVENT_DIVIDE

julia> CorePotts.transitioning(EVENT_DIVIDE)
17
```
"""
@inline transitioning(event) = Int32(event) | _TRANSITIONING
public transitioning

# a trigger value whose transition bit is on an event other than a division
@inline function _bad_transition(e)
    return (e & _TRANSITIONING) != Int32(0) &&
        !(_base_event(e) == EVENT_DIVIDE || _base_event(e) == EVENT_DIVIDE_CLUSTER)
end
function _bad_transition_error(n)
    return ArgumentError(
        "lifecycle: $n trigger value(s) with `transitioning(event)` on an event " *
            "other than EVENT_DIVIDE or EVENT_DIVIDE_CLUSTER"
    )
end

# the event without its transition bit, and whether the cell transitions
@inline _base_event(e) = e & ~_TRANSITIONING
@inline _transitions(e) = e == EVENT_TRANSITION || (e & _TRANSITIONING) != Int32(0)
@inline _divides_with_cluster(e) = _base_event(e) == EVENT_DIVIDE_CLUSTER
# a planned cell whose division did not happen (deferred, or its cluster's): a transition
# stays
@inline _undivided(e) = (e & _TRANSITIONING) != Int32(0) ? EVENT_TRANSITION : EVENT_NONE

# Rule-carrying events (`Lifecycle(…; rules = true)`): the trigger returns
# `ruled_event(event, i)`, the event in the low byte and the index `i ≥ 1` of the rule that
# fired above it, so the daughter state rule of that rule alone runs.
const _RULE_SHIFT = 8
const _EVENT_MASK = Int32(0xff)
"""
    ruled_event(event, i) -> Int32

Return `event` as fired by rule `i`, for the trigger of a `Lifecycle(…; rules = true)`.

The event is in the low byte and the rule index `i ≥ 1` above it, so only that rule's
daughter state rule runs. When no rule fires, return [`EVENT_NONE`](@ref) itself, not
`ruled_event(EVENT_NONE, i)`: a nonzero value counts as an event.

# Arguments
- `event`: the trigger code.
- `i`: the rule index, `≥ 1`.

# Returns
- `Int32`.

# Examples
```jldoctest
julia> using CorePotts

julia> using CorePotts: EVENT_DIVIDE

julia> CorePotts.ruled_event(EVENT_DIVIDE, 2)
513
```

See also [`transitioning`](@ref), [`Lifecycle`](@ref).
"""
@inline ruled_event(event, i) = Int32(event) | (Int32(i) << _RULE_SHIFT)
public ruled_event
@inline _event(::Val{false}, raw) = raw
@inline _event(::Val{true}, raw) = raw & _EVENT_MASK
@inline _rule(raw) = raw >> _RULE_SHIFT
# the daughter state rule: with rule-carrying events it also gets the index of the rule
@inline function _divide_rule!(
        ::Val{false}, f::F, st, p, ctx, key, mcs, parent, daughter, raw
    ) where {F}
    return f(st, p, ctx, key, mcs, parent, daughter)
end
@inline function _divide_rule!(
        ::Val{true}, f::F, st, p, ctx, key, mcs, parent, daughter, raw
    ) where {F}
    return f(st, p, ctx, key, mcs, parent, daughter, _rule(raw))
end
# the kind and the state rule of a transition: with rule-carrying events they also get the
# index of the rule
@inline _kind_of(::Val{false}, f::F, st, p, ctx, key, mcs, c, raw) where {F} =
    f(st, p, ctx, key, mcs, c)
@inline _kind_of(::Val{true}, f::F, st, p, ctx, key, mcs, c, raw) where {F} =
    f(st, p, ctx, key, mcs, c, _rule(raw))
@inline _transition_rule!(::Val{false}, f::F, st, p, ctx, key, mcs, c, raw) where {F} =
    (f(st, p, ctx, key, mcs, c); nothing)
@inline _transition_rule!(::Val{true}, f::F, st, p, ctx, key, mcs, c, raw) where {F} =
    (f(st, p, ctx, key, mcs, c, _rule(raw)); nothing)

"""
    Lifecycle(trigger; normal = AlongMinorAxis(), kind, divide! = no_divide_rule,
              sums = (), mins = (), every = 1,
              cluster_normal = normal, cluster_divide! = divide!, rules = false,
              before = nothing, release = nothing, owner_changed = nothing,
              daughter_kind = parent_kind, remove = nothing, create = nothing)

Construct the lifecycle of a model: cell division, removal, kind transition and creation.
Every lifecycle function runs in a kernel on every backend, the CPU included, whatever the
algorithm: it takes plain data, constant globals, or `p`, and must not capture a host
object or change host state.

PottsDynamics generates one from `@divide` rules. Removal and kind transition need a
lifecycle written by hand. Division requires the moment trackers (`init_moments`) and a
`commit!` that keeps them current ([`commit_moments!`](@ref)). The lifecycle updates every
built-in tracker incrementally and does not recount it from `σ`. A hand-written model whose
`commit!` does not maintain a tracker that the state holds (the moments above all) uses
stale values for the whole run: its division planes pass through stale centroids.
PottsDynamics adds `commit_moments!` whenever it adds the moment columns. The moment
trackers stay exact only while every site of the cell lies within half a period of its
anchor on each periodic axis. A cell that spreads further (for example a fragmented cell)
corrupts its moments for the rest of the run, and its division planes are then wrong.

Both kinds of division can happen in one MCS:

- [`EVENT_DIVIDE_CLUSTER`](@ref) divides a compartment cluster (`st.cell.cluster`) as a
  unit. Only the root's event counts; members' `EVENT_DIVIDE_CLUSTER` events are ignored.
  `cluster_normal` is evaluated with the cluster's moments, and every live member splits
  along that plane through the cluster centroid; `cluster_divide!` runs for each member.
  `cluster_normal` gets the lifecycle's state with one change: `st.cell.volume`, `anchor`,
  `m1` and `m2` hold the cluster's volume and moments at every index, so read them only at
  the root's index. The other cell columns and the rest of the state (`st.model`,
  `st.site`, `st.ownership`, …) are the state's own, as `normal` sees them. The daughters
  form a new cluster. A dividing cluster takes precedence over its members' own
  `EVENT_DIVIDE`.
- [`EVENT_DIVIDE`](@ref) divides the cell alone along `normal`; `divide!` runs. A
  compartment's daughter (the parent shares its cluster with another live cell) stays in
  the parent's cluster; a lone cell's daughter is a lone cell.

Cell serials: when `st.cell` has a `birth` column (`Int64`, never copied to a daughter)
and `st.model` has the counter [`NEXT_BIRTH`](@ref), every daughter takes the next serial,
in increasing daughter-slot order (the allocation order), and the counter advances. A
serial is never reused, and a checkpoint keeps the counter. Such a state also keeps the
event log: every division writes the record `(mcs, parent serial, daughter serial)` on the
device, and the host reads it at its read points ([`division_log`](@ref)).

Cell ids are `1:capacity`; an id is free when its volume is zero. Reusing an id increments
its generation, so cell-addressed random draws never repeat.

The order of the hooks depends on the model. Most models use the split order: `release`
and the trigger per cell, then the split with its trackers, then `divide!`. Models with
a conversion pass use the copy order, in which `release` runs in the copy stage of an
event round and `divide!` runs before the trackers are set. Every model on Metal also uses
the copy order.

# Arguments
- `trigger`: `trigger(st, p, ctx, key, mcs, c) -> Int32`, the event for live cell `c`:
  `EVENT_NONE`, `EVENT_DIVIDE`, `EVENT_DIVIDE_CLUSTER`, `EVENT_REMOVE` or
  `EVENT_TRANSITION` (the trigger resolves priorities itself).

# Keywords
- `normal = AlongMinorAxis()`: `normal(st, p, ctx, key, mcs, c) -> NTuple{N}`, the normal
  of the division plane through the centroid: [`AlongMinorAxis()`](@ref AlongMinorAxis),
  [`AlongMajorAxis()`](@ref AlongMajorAxis), [`RandomPlane()`](@ref RandomPlane), or any
  function that returns a vector. The daughter takes the sites on the side that the
  normal points to, and the sites on the plane stay with the cell (see
  [`CanonicalSide`](@ref)). Wrap a normal in [`SidedPlane`](@ref) with
  [`RandomSide()`](@ref RandomSide) to give the daughter a random side, or pass a
  [`RuledPlane`](@ref) (with `rules = true`) to give each rule its own plane and side.
  The normal is evaluated before a slot is allocated (D-385). A zero normal skips the
  division: no slot, no state rule, no count in `divisions`; it is counted in
  `stats.lifecycle.zero_normal_skips` (the first skip of a run warns), and the cell may
  divide in a later MCS. A NaN or ±Inf component also skips it, and the run throws a
  [`DivisionNormalError`](@ref) at the next host read point. A transitioning cell whose
  division is skipped still transitions. A skipped cluster division (`cluster_normal`)
  is counted once, at the root, and still claims its members: none of them divides in
  that MCS (their own divisions are dropped, not counted; their transitions run).
- `kind`: `kind(st, p, ctx, key, mcs, c) -> Int32`, the destination kind of a transition.
  The default keeps the cell's kind. With `rules = true` it takes the rule index as a
  seventh argument.
- `transition! = no_transition_rule`: `transition!(st, p, ctx, key, mcs, c)`, the state
  rule of a transitioning cell `c`. It writes only cell `c`'s own columns (not the
  trackers) and runs before a division of the same cell copies them, so both halves carry
  its values. It must not read a column that the state rule of another cell writes. In
  the split order every rule runs in a launch of its own, after the new owners are
  written and before any cell column changes, so a rule reads another cell's kind,
  generation and `birth` as they were before the round; in the copy order, in the copy
  stage after `release`. [`no_transition_rule`](@ref) does
  nothing. With `rules = true` it takes the rule index as a seventh argument.
- `divide! = no_divide_rule`: `divide!(st, p, ctx, key, mcs, parent, daughter)`, the
  daughter state rule, run after the default copy of every non-tracker cell quantity (for
  example, to halve extensive quantities). [`no_divide_rule`](@ref) does nothing. It
  does not set the daughter's kind (`daughter_kind` does). In the split order it runs
  after the split's trackers are set, so it may read them.
- `daughter_kind = parent_kind`: `daughter_kind(st, p, ctx, key, mcs, c, k) -> Int32`,
  the kind of the daughter of dividing cell `c`, whose own kind is `k` (its new kind when
  it also transitions). It reads the parent's state before the division. The default,
  [`parent_kind`](@ref), returns `k`. With `rules = true` it takes the rule index as an
  eighth argument.
- `sums = ()`: the site sums that the model keeps with [`commit_site_sum!`](@ref), as a
  tuple of [`SiteSum`](@ref). The lifecycle updates them through its events, so after an
  event round every cell's sum equals [`recompute_site_sum`](@ref) of its sites. A site
  sum that is not declared goes stale at the first event that moves sites.
- `mins = ()`: the site minima that the model keeps with [`commit_site_min!`](@ref), as a
  tuple of [`SiteMin`](@ref). After an event round, the minimum of every cell that an
  event touched (its sites moved, or it received sites) is exact and not stale. The
  lifecycle leaves the other cells' values and stale flags as they are.
- `every::Integer = 1`: check the triggers every `every` MCS.
- `cluster_normal = normal`, `cluster_divide! = divide!`: `normal` and `divide!` for
  cluster divisions.
- `rules::Bool = false`: rule-carrying events. With `true`, the trigger returns
  [`ruled_event(event, i)`](@ref ruled_event), naming the rule `i ≥ 1` that fired, and
  `divide!` and `cluster_divide!` take that index as an eighth argument (a cluster member
  gets its root's), so only the firing rule's daughter state rule runs. It is needed only
  when two rules can fire for one cell. `kind` and `transition!` then also take the
  index (a cluster member's own: it transitions by its own rule while it divides by its
  root's).
- `before = nothing`: `before(st, p, ctx, key, mcs, c)`, a cell update run for every cell
  `c` in `1:ncells(st)` at the start of the lifecycle of every MCS (also the MCS that the
  lifecycle does not check), as a `CellPhase` that runs right before the lifecycle. It
  must write only cell `c`'s own columns. The trigger of cell `c` may read a column that
  `before` writes only at index `c`. The device lifecycle then runs `before` and the
  trigger of each cell in one work item; on an MCS that the lifecycle does not check,
  `before` runs as its own launch.
- `release = nothing`: `release(st, c)`, the reset of a model's cell references. It runs
  for every cell `c` of an event round in the copy stage: after the plan (ids, planes and
  normals) and before the daughter column copies, while every volume is still the
  pre-event one. It resets each reference of a live cell `c` whose referent is dead
  (volume 0) to 0, so no reference points at the cell that reuses the slot, and
  daughters copy the reset value. It writes only cell `c`'s own columns and reads
  `volume`. A `normal` or `cluster_normal` that reads cell references sees them before
  this reset. In the split order, `release` runs for every cell at every MCS the
  lifecycle checks, with or without events, in the same work item as the trigger and
  before it (after `before`): the trigger, the normals and the rules see the reset
  references. The cells run concurrently, so in that round a trigger or a normal may read
  only its own cell's references: another cell's may or may not be reset yet.
- `owner_changed = nothing`: `owner_changed(st, i)`, the ownership hook, run at every site
  `i` whose owner the lifecycle changes (a removed cell's sites, a daughter's sites), for
  example to reset site variables declared `clear_on_ownership_change`. It writes only
  site `i`'s own site values. Copy hooks (`@on_copy`) never run from the lifecycle.
- `remove = nothing`: a [`RemoveTo`](@ref), the destination of a removed cell's sites
  and the updates of that destination's columns. Without it, the sites of every removed
  cell go to the medium.
- `create = nothing`: a [`CreateCells`](@ref), the cells created at site sets in their own
  round of each checked MCS, after the removals, transitions and divisions.

# Examples
```julia
divide_big(st, p, ctx, key, mcs, c) =
    st.cell.volume[c] > 2 * p.target_volume ? EVENT_DIVIDE : EVENT_NONE
lc = Lifecycle(divide_big; normal = RandomPlane(), every = 10)
```

See also [`with_capacity`](@ref), [`rebuild_trackers!`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
struct Lifecycle{TR, NO, CN, KI, DV, CD, TK, RU <: Val, BE, RL, OC, DK, TX, RE, CR}
    trigger::TR
    normal::NO
    cluster_normal::CN
    kind::KI
    divide!::DV
    cluster_divide!::CD
    trackers::TK                # the declared trackers, `(; sums, mins)`
    every::Int
    rules::RU                   # Val(true): rule-carrying events
    before::BE                  # a cell update fused with the trigger, or `nothing`
    release::RL                 # the reference reset of an event round, or `nothing`
    # the site hook at every site whose owner changes, or `nothing`
    owner_changed::OC
    daughter_kind::DK           # the kind of a division's daughter
    transition!::TX             # the state rule of a transitioning cell
    remove::RE                  # the destination of a removed cell's sites, or `nothing`
    create::CR                  # the cells created at site sets, or `nothing`
end
function Lifecycle(
        trigger; normal = AlongMinorAxis(), kind = keep_kind, divide! = no_divide_rule,
        sums::Tuple = (), mins::Tuple = (), every::Integer = 1, cluster_normal = normal,
        cluster_divide! = divide!,
        rules::Bool = false, before = nothing, release = nothing, owner_changed = nothing,
        daughter_kind = parent_kind, transition! = no_transition_rule, remove = nothing,
        create = nothing
    )
    all(x -> x isa SiteSum, sums) ||
        throw(ArgumentError("`sums` must be a tuple of `SiteSum`"))
    all(x -> x isa SiteMin, mins) ||
        throw(ArgumentError("`mins` must be a tuple of `SiteMin`"))
    remove === nothing || remove isa RemoveTo ||
        throw(ArgumentError("`remove` must be a `RemoveTo` or `nothing`"))
    create === nothing || create isa CreateCells ||
        throw(ArgumentError("`create` must be a `CreateCells` or `nothing`"))
    rules || !(normal isa RuledPlane || cluster_normal isa RuledPlane) || throw(
        ArgumentError(
            "lifecycle: a `RuledPlane` normal reads the rule of an event, so it needs \
            `rules = true` (rule-carrying events)"
        )
    )
    create === nothing || (isempty(sums) && isempty(mins)) || throw(
        ArgumentError(
            "lifecycle: a `CreateCells` cannot keep declared `sums` or `mins`: its \
            `commit!` keeps the trackers"
        )
    )
    return Lifecycle(
        trigger, normal, cluster_normal, kind, divide!, cluster_divide!,
        (; sums, mins), Int(every), Val(rules), before,
        release, owner_changed, daughter_kind, transition!, remove, create
    )
end

"""
    CreateCells(trigger; kinds, skip_frozen = ntuple(_ -> true, length(kinds)),
        init! = no_create_init, set! = no_create_set, commit!)

The cells that a lifecycle creates at site sets, for `Lifecycle(…; create)` (`@create k
when = cond, at = Sphere(center, r), x => value`, D-345).

A `CreateCells` holds `n = length(kinds)` rules. In each checked MCS, `trigger` evaluates
every rule `j` on the state before the round (after `before`, as the triggers of the
cells), and gives whether it fires and its ball (center and radius). After the removals,
transitions and divisions of the MCS (D-332 P1), each rule that fires, in increasing `j`,
creates one cell of kind `kinds[j]` in the lowest free slot (volume 0) that no event of
the MCS used:

1. the slot takes the kind, the next generation and the cell defaults (`init!`), and
   loses its links;
2. every lattice site of the domain whose position lies in the ball moves to the new cell,
   one site at a time through `commit!`, so the trackers stay exact. A donor (a live cell,
   a collective or the medium) loses the site and keeps its other columns, its target
   volume too. The sites of a cell in an event of the MCS (a cell that transitions,
   divides or is removed, a daughter, or a cell created before) are skipped and counted
   (`stats.lifecycle.create_skipped`). With `skip_frozen[j]` (the default), so are the
   frozen sites of a [`MaskMobility`](@ref) (a static mask or frozen kinds): they keep
   their owner. Without it, rule `j` takes them too;
3. a cell that took no site is not born (D-066): its slot stays free, keeps its kind and
   generation, and `stats.lifecycle.create_empty` counts it. Else it takes the next cell
   serial (with `birth` columns), its rule values (`set!`) and counts in
   `stats.lifecycle.creations`.

A rule that finds no free slot creates nothing and counts in
`stats.lifecycle.create_deferred`. The ownership hook (`owner_changed`) and the frozen
mask (standard rule) follow every moved site. Copy hooks never run.

The ball is closed and uses the positions of the sites (`embed` of the lattice coordinates
times `ctx.spacing`, the coordinates of a center). It wraps through periodic edges and is
clipped at closed edges and at the domain. On a periodic axis that the ball spans more
than once, it covers one period around its center. A center or a radius that is not finite,
or a negative radius, gives no site.

A `CreateCells` cannot be used with compartment clusters, with the `pieces` trackers or
with declared `sums` and `mins` (an `ArgumentError`).

# Arguments
- `trigger`: `trigger(st, p, ctx, key, mcs, j) -> (fires, center, radius)`, rule `j`'s
  decision: `fires::Bool`, `center::NTuple{N}` and `radius`, in the float type of the
  backend.

# Keywords
- `kinds`: an `NTuple` of the kinds (`Int32`) of the rules' cells, one per rule.
- `skip_frozen = ntuple(_ -> true, length(kinds))`: an `NTuple` of `Bool`, one per rule:
  whether the rule skips the frozen sites (`true`) or takes them (`false`).
- `init! = no_create_init`: `init!(st, p, ctx, key, mcs, d, k)`, writes the defaults of
  the cell columns of new cell `d` of kind `k` (not the trackers), before its sites move.
- `set! = no_create_set`: `set!(st, p, ctx, key, mcs, d, j)`, the rule values of new cell
  `d`, after its sites moved (it may read its trackers).
- `commit!`: `commit!(st, p, prop, ctx)`, the tracker commit of one site's new owner: the
  model's commit without its copy hooks. The lifecycle writes `σ` before it.

# Returns
- A `CreateCells`.

See also [`Lifecycle`](@ref), [`RemoveTo`](@ref).
"""
struct CreateCells{K <: Tuple, F <: Tuple, TR, IN, SE, CO}
    kinds::K
    skip_frozen::F
    trigger::TR
    init!::IN
    set!::SE
    commit!::CO
end
function CreateCells(
        trigger; kinds::Tuple, skip_frozen::Tuple = ntuple(_ -> true, length(kinds)),
        init! = no_create_init, set! = no_create_set, commit!
    )
    isempty(kinds) && throw(ArgumentError("`kinds` must name at least one kind"))
    all(k -> k isa Integer && k > 0, kinds) ||
        throw(ArgumentError("`kinds` must be a tuple of cell kinds (integers ≥ 1)"))
    (length(skip_frozen) == length(kinds) && all(f -> f isa Bool, skip_frozen)) ||
        throw(ArgumentError("`skip_frozen` must be a tuple of `Bool`, one per kind"))
    return CreateCells(
        map(Int32, kinds), map(Bool, skip_frozen), trigger, init!, set!, commit!
    )
end

"""
    no_create_init(st, p, ctx, key, mcs, d, k)

The default `init!` of a [`CreateCells`](@ref): no cell default is written.
"""
@inline no_create_init(st, p, ctx, key, mcs, d, k) = nothing
"""
    no_create_set(st, p, ctx, key, mcs, d, j)

The default `set!` of a [`CreateCells`](@ref): no rule value.
"""
@inline no_create_set(st, p, ctx, key, mcs, d, j) = nothing

"""
    RemoveTo(to; value! = no_remove_value, add! = no_remove_add, columns = ())

The destination of the sites of a removed cell, for `Lifecycle(…; remove)`, and the
updates of that destination's columns (`@remove … sites => ref, x[ref] += value`).

In each checked MCS, `to` gives the destination `t` of every cell `c` whose event is
[`EVENT_REMOVE`](@ref), from the state before the round. The sites of `c` go to `t`,
which keeps its kind and adds them to its trackers. The medium (0), an id outside
`1:capacity`, `c` itself and a dead cell send the sites to the medium.

Chains resolve at once: when `t` is also removed in the round, the sites go on to `t`'s
destination. The lifecycle follows at most 16 links to the first cell that is not removed.
When the 16th link still ends at a removed cell (a cycle, or a longer chain), the sites go
to the medium, and `stats.lifecycle.remove_unresolved` counts the cell. The result does
not depend on cell numbers or on the schedule.

The updates are applied in cell order. `value!` stores the increments of `c` (from its
state before the round) by list position `k`. After the sites of every removed cell have
joined `t`, `add!` adds the increments of each such cell to `t`'s columns, one cell at a
time in increasing id order, so float and generic sums repeat. A destination that
divides or transitions in the same MCS does so after the sites have joined it and after
the updates (D-332 P1, D-344), in a second round of the same MCS: its division plane
uses the joined moments.

# Arguments
- `to`: `to(st, p, ctx, key, mcs, c, rule) -> Int32`, the destination of removed cell `c`.
  `rule` is the rule index of `c`'s event (0 without rule-carrying events).

# Keywords
- `value! = no_remove_value`: `value!(st, p, ctx, key, mcs, c, vals, k, rule)`, writes
  the increments of removed cell `c` at list position `k` into the buffers `vals` (a
  `NamedTuple` by column name, with the column's element type).
- `add! = no_remove_add`: `add!(st, p, ctx, key, mcs, t, vals, k, rule)`, adds the
  increments at list position `k` to destination `t`'s columns. It writes only cell `t`'s
  columns.
- `columns = ()`: the names of the cell columns that the updates write (one buffer each).

# Returns
- A `RemoveTo`.

A model with the `pieces` trackers cannot use a `RemoveTo`: the site walk labels only the
destinations that are themselves walked (an `ArgumentError` when the pipeline is built).

See also [`Lifecycle`](@ref), [`EVENT_REMOVE`](@ref).
"""
struct RemoveTo{TO, VA, AD, C <: Tuple}
    to::TO
    value!::VA
    add!::AD
    columns::C
end
function RemoveTo(to; value! = no_remove_value, add! = no_remove_add, columns::Tuple = ())
    all(x -> x isa Symbol, columns) ||
        throw(ArgumentError("`columns` must be a tuple of cell column names"))
    allunique(columns) || throw(ArgumentError("`columns` names a column twice"))
    return RemoveTo(to, value!, add!, columns)
end

"""
    no_remove_value(st, p, ctx, key, mcs, c, vals, k, rule)

The default `value!` of a [`RemoveTo`](@ref): no increments.
"""
@inline no_remove_value(st, p, ctx, key, mcs, c, vals, k, rule) = nothing
"""
    no_remove_add(st, p, ctx, key, mcs, t, vals, k, rule)

The default `add!` of a [`RemoveTo`](@ref): no update.
"""
@inline no_remove_add(st, p, ctx, key, mcs, t, vals, k, rule) = nothing

"""
    SiteSum(sum::Symbol, values::Symbol)

Declare a site sum to the [`Lifecycle`](@ref): the cell column `sum` holds, for every
cell, the sum of the site field `values` over its sites, kept by
[`commit_site_sum!`](@ref) in the model's `commit!`. The lifecycle then updates it
through its events.

# Arguments
- `sum::Symbol`: the name of the cell column (`st.cell`).
- `values::Symbol`: the name of the site field (`st.site`), shaped like the ownership.

# Examples
```julia
st = initial_state(σ, kinds; cell = (; vsum = recompute_site_sum(σ, v, n)), site = (; v))
lc = Lifecycle(trigger; sums = (SiteSum(:vsum, :v),))
```

See also [`SiteMin`](@ref), [`recompute_site_sum`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
struct SiteSum{S, V} end
SiteSum(sum::Symbol, values::Symbol) = SiteSum{sum, values}()

"""
    SiteMin(min::Symbol, stale::Symbol, values::Symbol)

Declare a site minimum to the [`Lifecycle`](@ref): the cell column `min` holds, for
every cell, the minimum of the site field `values` over its sites, and the `Bool` cell
column `stale` its stale flags, both kept by [`commit_site_min!`](@ref) in the model's
`commit!`. The lifecycle then makes the minimum of every cell that an event touches
exact.

# Arguments
- `min::Symbol`: the name of the cell column of the minima (`st.cell`).
- `stale::Symbol`: the name of the cell column of the stale flags.
- `values::Symbol`: the name of the site field (`st.site`), shaped like the ownership.

See also [`SiteSum`](@ref), [`recompute_site_min!`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
struct SiteMin{M, S, V} end
SiteMin(min::Symbol, stale::Symbol, values::Symbol) = SiteMin{min, stale, values}()

# the arrays of a declared tracker in state `st` (`SiteWalk`'s `sums` and `mins`)
_declared(::SiteSum{S, V}, st) where {S, V} =
    (; sum = _declared_column(st, S), values = _declared_site(st, V))
function _declared(::SiteMin{M, S, V}, st) where {M, S, V}
    return (;
        min = _declared_column(st, M), stale = _declared_column(st, S),
        values = _declared_site(st, V),
    )
end
function _declared_column(st, k::Symbol)
    haskey(st.cell, k) ||
        throw(ArgumentError("a declared tracker names the cell column `$k`, which the \
        state does not hold"))
    return getfield(st.cell, k)
end
function _declared_site(st, k::Symbol)
    haskey(st.site, k) ||
        throw(ArgumentError("a declared tracker names the site field `$k`, which the \
        state does not hold"))
    return getfield(st.site, k)
end
_declared_sums(lc::Lifecycle, st) = map(x -> _declared(x, st), lc.trackers.sums)
_declared_mins(lc::Lifecycle, st) = map(x -> _declared(x, st), lc.trackers.mins)

# the ownership hook at site `i` (`Lifecycle.owner_changed`)
@inline _owner_changed!(::Nothing, st, i) = nothing
@inline _owner_changed!(f::F, st, i) where {F} = (f(st, i); nothing)

"""
    NEXT_BIRTH

The `st.model` key of the cell-serial counter, a 1-element `Int64` array that holds the
serial the next daughter takes.

A model state that has it and a `birth` cell column gets serials at every division (see
[`Lifecycle`](@ref)).
"""
const NEXT_BIRTH = Symbol("#next_birth")

@inline _release!(::Nothing, st, c) = nothing
@inline _release!(f::F, st, c) where {F} = (f(st, c % Int32); nothing)

# `before` as its own launch (MCS the lifecycle does not check)
_run_before(::Nothing, st, p, ctx, key, mcs, backend) = 0
function _run_before(f::F, st, p, ctx, key, mcs, backend) where {F}
    return CellPhase(f)(st, p, ctx, key, mcs, backend)
end

# bounds: c is a live cell id ≤ capacity (the lifecycle calls it per cell)
@inline keep_kind(st, p, ctx, key, mcs, c) = @inbounds st.cell.kind[c]
# bounds: as above
@inline keep_kind(st, p, ctx, key, mcs, c, rule) = @inbounds st.cell.kind[c]
"""
    keep_kind(st, p, ctx, key, mcs, c) -> kind
    keep_kind(st, p, ctx, key, mcs, c, rule) -> kind

The default `kind` hook of a [`Lifecycle`](@ref): a transitioning cell `c` keeps its kind.

# Arguments
- `st`, `p`, `ctx`, `key`, `mcs`: the state, parameters, context, RNG key and MCS.
- `c`: the transitioning cell.
- `rule`: the index of the firing rule, with rule-carrying events.

# Returns
- The kind of `c` in `st`.
"""
keep_kind
"""
    parent_kind(st, p, ctx, key, mcs, c, k) -> Int32
    parent_kind(st, p, ctx, key, mcs, c, k, rule) -> Int32

The default daughter-kind rule of a [`Lifecycle`](@ref): the daughter of cell `c` takes
the parent's kind `k` (its new kind when the parent also transitions).

# Arguments
- `st`, `p`, `ctx`, `key`, `mcs`: the state, parameters, context, RNG key and MCS.
- `c`: the dividing cell.
- `k`: the parent's kind.
- `rule`: the index of the firing rule, with rule-carrying events.

# Returns
- `Int32`: `k`.
"""
@inline parent_kind(st, p, ctx, key, mcs, c, k) = k % Int32
@inline parent_kind(st, p, ctx, key, mcs, c, k, rule) = k % Int32
public parent_kind
"""
    no_divide_rule(st, p, ctx, key, mcs, parent, daughter) -> nothing
    no_divide_rule(st, p, ctx, key, mcs, parent, daughter, rule) -> nothing

The default daughter state rule of a [`Lifecycle`](@ref): it does nothing, so a daughter
keeps the default copy of its parent's values.

# Arguments
- `st`, `p`, `ctx`, `key`, `mcs`: the state, parameters, context, RNG key and MCS.
- `parent`, `daughter`: the cell numbers.
- `rule`: the index of the firing rule, with rule-carrying events.

# Returns
- `nothing`.
"""
@inline no_divide_rule(st, p, ctx, key, mcs, parent, daughter) = nothing
@inline no_divide_rule(st, p, ctx, key, mcs, parent, daughter, rule) = nothing

"""
    no_transition_rule(st, p, ctx, key, mcs, c) -> nothing
    no_transition_rule(st, p, ctx, key, mcs, c, rule) -> nothing

The default transition state rule of a [`Lifecycle`](@ref): it does nothing, so a
transitioning cell keeps every column value.

# Arguments
- `st`, `p`, `ctx`, `key`, `mcs`: the state, parameters, context, RNG key and MCS.
- `c`: the transitioning cell.
- `rule`: the index of the firing rule, with rule-carrying events.
"""
@inline no_transition_rule(st, p, ctx, key, mcs, c) = nothing
@inline no_transition_rule(st, p, ctx, key, mcs, c, rule) = nothing

const STREAM_DIVISION_PLANE = stream_id("CorePotts.division_plane")

"""
    AlongMinorAxis()
    AlongMinorAxis{T}()

A division plane functor that divides across the cell's long axis: the plane contains the
minor axis, so the normal is the major principal axis.

A [`Lifecycle`](@ref) evaluates it in the state's float type, whatever `T` it was given.

# Arguments
- `T`: the float type (`Float64` when not given).

See also [`AlongMajorAxis`](@ref), [`RandomPlane`](@ref), [`principal_axis`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
struct AlongMinorAxis{T} end
AlongMinorAxis() = AlongMinorAxis{Float64}()

"""
    AlongMajorAxis()
    AlongMajorAxis{T}()

A division plane functor that divides along the cell's long axis: the normal is the
minor principal axis.

A [`Lifecycle`](@ref) evaluates it in the state's float type, whatever `T` it was given.

# Arguments
- `T`: the float type (`Float64` when not given).

See also [`AlongMinorAxis`](@ref), [`RandomPlane`](@ref), [`principal_axis`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
struct AlongMajorAxis{T} end
AlongMajorAxis() = AlongMajorAxis{Float64}()

"""
    RandomPlane()
    RandomPlane{T}()

A division plane functor that draws a uniformly random unit normal, addressed by the cell
number and generation.

A [`Lifecycle`](@ref) evaluates it in the state's float type, whatever `T` it was given.

# Arguments
- `T`: the float type (`Float64` when not given).

See also [`AlongMinorAxis`](@ref), [`AlongMajorAxis`](@ref).
"""
struct RandomPlane{T} end
RandomPlane() = RandomPlane{Float64}()

@inline function (::AlongMinorAxis{T})(st, p, ctx, key, mcs, c) where {T}
    return principal_axis(T, st.cell, ctx.lattice, c, 1)
end
@inline function (::AlongMajorAxis{T})(st, p, ctx, key, mcs, c) where {T}
    return principal_axis(T, st.cell, ctx.lattice, c, ndims(ctx.lattice))
end
@inline function (::RandomPlane{T})(st, p, ctx, key, mcs, c) where {T}
    # bounds: c is a live cell id ≤ capacity (the lifecycle calls it per cell)
    r = draw(
        key, mcs, cell_entity(c, @inbounds st.cell.generation[c]),
        STREAM_DIVISION_PLANE
    )
    return _random_unit(T, r, Val(ndims(ctx.lattice)))
end
const STREAM_DIVISION_SIDE = stream_id("CorePotts.division_side")

"""
    CanonicalSide()

The division side that a plane's normal fixes: the daughter takes the sites on the side
that the normal points to. Sites on the plane stay with the dividing cell. A site is on
the plane when its offset from the centroid along the normal is within a few rounding
errors of zero, so the result does not depend on the rounding of the normal.

This is the side of a bare normal. `SidedPlane(normal, CanonicalSide())` is the same as
`normal`.

See also [`RandomSide`](@ref), [`SidedPlane`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
struct CanonicalSide end

"""
    RandomSide()

A division side drawn at random: a fair coin flips the plane's normal before the split, so
each half of the cell goes to the daughter with probability 1/2. Sites on the plane stay
with the dividing cell, as with [`CanonicalSide`](@ref). The coin is addressed by the
seed, the MCS and the cell number and generation, so it is the same on every backend.

See also [`SidedPlane`](@ref).

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
struct RandomSide end

"""
    SidedPlane(normal, side)

A division plane functor: the plane of `normal` (a functor such as
[`AlongMinorAxis()`](@ref AlongMinorAxis), or any function
`normal(st, p, ctx, key, mcs, c) -> NTuple{N}`) with the side rule `side`
([`RandomSide()`](@ref RandomSide) or [`CanonicalSide()`](@ref CanonicalSide)), for the
`normal` and `cluster_normal` of a [`Lifecycle`](@ref).

# Arguments
- `normal`: the plane normal.
- `side`: the side rule.

# Examples
```julia
lc = Lifecycle(divide_big; normal = SidedPlane(AlongMinorAxis(), RandomSide()))
```

!!! warning "Experimental"
    This name is experimental: it can change or be removed in any 0.x release, without
    deprecation. The Experimental API page of the PottsDynamics docs lists every
    experimental name.
"""
struct SidedPlane{NO, S}
    normal::NO
    side::S
    function SidedPlane(normal::NO, side::S) where {NO, S}
        side isa Union{RandomSide, CanonicalSide} ||
            throw(ArgumentError("SidedPlane: `side` is `RandomSide()` or \
                `CanonicalSide()`, got $(repr(side))"))
        # a `RuledPlane` takes the rule index, which `SidedPlane` does not pass on
        normal isa RuledPlane &&
            throw(ArgumentError("SidedPlane: the normal is a `RuledPlane`; give each \
                rule's side inside its function (`random_side`) instead"))
        return new{NO, S}(normal, side)
    end
end

@inline function (s::SidedPlane{NO, CanonicalSide})(st, p, ctx, key, mcs, c) where {NO}
    return s.normal(st, p, ctx, key, mcs, c)
end
@inline function (s::SidedPlane{NO, RandomSide})(st, p, ctx, key, mcs, c) where {NO}
    return random_side(s.normal(st, p, ctx, key, mcs, c), st, key, mcs, c)
end

"""
    random_side(n, st, key, mcs, c) -> NTuple{N}

The normal `n` of cell `c`'s division plane after the coin of [`RandomSide()`](@ref
RandomSide): `n` or `-n`, each with probability 1/2. The coin is the low bit of the first
word of the draw at the seed `key`, the MCS `mcs` and the cell number and generation of
`c` (stream `"CorePotts.division_side"`), so every rule that divides `c` in one MCS sees
the same coin, on every backend.

`SidedPlane(normal, RandomSide())` calls it. A [`RuledPlane`](@ref) calls it for the rules
whose side is random.

# Arguments
- `n`: the plane's normal, a tuple.
- `st`: the state (it reads `st.cell.generation[c]`).
- `key`, `mcs`: the seed's key and the MCS.
- `c`: the dividing cell (the cluster root, for a cluster division).
"""
@inline function random_side(n, st, key, mcs, c)
    r = draw(
        # bounds: c is a live cell id ≤ capacity (the lifecycle calls it per cell)
        key, mcs, cell_entity(c, @inbounds st.cell.generation[c]),
        STREAM_DIVISION_SIDE
    )
    return isodd(r[1]) ? map(-, n) : n
end
public random_side

"""
    RuledPlane(f)

A division plane that depends on the rule that fired: `f(st, p, ctx, key, mcs, c, rule)
-> NTuple{N, T}` gets the index `rule` of the event (see [`ruled_event`](@ref)), so the
rules of one [`Lifecycle`](@ref) can divide on different planes and sides. `T` is the
state's float type (`Float32` on a device without doubles). The normal need not be a unit
vector: only its direction counts. A zero normal skips the division, and a NaN or ±Inf
component fails the run (see the `normal` keyword of [`Lifecycle`](@ref)). `f` applies
the side itself (for example with [`random_side`](@ref)); [`SidedPlane`](@ref) refuses a
`RuledPlane`. A cluster division evaluates it at the root with the root's rule.

It needs rule-carrying events: a `Lifecycle` with a `RuledPlane` as `normal` or
`cluster_normal` needs `rules = true`.

# Arguments
- `f`: the plane of each rule.

# Examples
```julia
struct TwoPlanes{T} end
function (::TwoPlanes{T})(st, p, ctx, key, mcs, c, rule) where {T}
    return rule == 1 ? (one(T), zero(T)) : (zero(T), one(T))
end
lc = Lifecycle(trigger; normal = RuledPlane(TwoPlanes{Float32}()), rules = true)
```
"""
struct RuledPlane{F}
    f::F
end
public RuledPlane

# The normal of a division plane `n` at cell `c` of event code `raw`: a `RuledPlane` gets
# the event's rule, any other normal is called without it
@inline function _plane_of(n::F, st, p, ctx, key, mcs, c, raw) where {F}
    return n(st, p, ctx, key, mcs, c)
end
@inline function _plane_of(n::RuledPlane, st, p, ctx, key, mcs, c, raw)
    return n.f(st, p, ctx, key, mcs, c, _rule(raw))
end

@inline function _random_unit(::Type{T}, r, ::Val{2}) where {T}
    θ = 2T(π) * uniform(T, r[1])
    return (cos(θ), sin(θ))
end
@inline function _random_unit(::Type{T}, r, ::Val{3}) where {T}
    z = 2uniform(T, r[1]) - one(T)
    φ = 2T(π) * uniform(T, r[2])
    s = sqrt(max(one(T) - z^2, zero(T)))
    return (s * cos(φ), s * sin(φ), z)
end

"""
    principal_axis(T, cell, lattice, c, k) -> NTuple{N, T}

Return the unit eigenvector of cell `c`'s site-coordinate covariance for its `k`-th
largest eigenvalue, in float type `T`.

On a 1D lattice the result is the axis itself. On a 2D lattice the covariance is taken in
Cartesian (embedded) coordinates. If the eigenvector is not determined (an isotropic
cell), a coordinate axis is returned.

# Arguments
- `T::Type`: the float type of the result.
- `cell`: the cell state, with `volume` and the moment trackers.
- `lattice::Lattice`: the lattice.
- `c`: the cell number.
- `k`: `1` for the largest eigenvalue, up to `N` for the smallest.

# Returns
- `NTuple{N, T}`: the unit vector.

# Examples
A bar of three sites along axis 1:
```jldoctest
julia> using CorePotts

julia> using CorePotts: init_moments

julia> l = Lattice((5, 5)); σ = zeros(Int32, 5, 5); σ[2:4, 3] .= 1;

julia> cell = merge((; volume = Int32[3]), init_moments(σ, l, 1));

julia> CorePotts.principal_axis(Float64, cell, l, 1, 1)
(1.0, 0.0)
```
"""
function principal_axis end
# 1D: the axis itself (a division cuts the cell across its length, A-16)
@inline principal_axis(::Type{T}, cell, l::Lattice{1}, c, k) where {T} = (one(T),)
@inline function principal_axis(::Type{T}, cell, l::Lattice{2}, c, k) where {T}
    C = embed_covariance(l, covariance(T, cell, c, Val(2)))     # Cartesian axes
    λ = principal_moments(C)[k]
    a, b, d = C
    v = if abs(b) > eps(T) * (abs(a) + abs(d))
        (λ - d, b)
    elseif (a >= d) == (k == 1)
        (one(T), zero(T))
    else
        (zero(T), one(T))
    end
    n = sqrt(v[1]^2 + v[2]^2)
    return (v[1] / n, v[2] / n)
end
@inline function principal_axis(::Type{T}, cell, l::Lattice{3}, c, k) where {T}
    C = covariance(T, cell, c, Val(3))
    λ = principal_moments(C)[k]
    a, b, e, d, f, g = C[1], C[2], C[3], C[4], C[5], C[6]      # [a b e; b d f; e f g]
    r1 = (a - λ, b, e)
    r2 = (b, d - λ, f)
    r3 = (e, f, g - λ)
    function cross(u, v)
        return (
            u[2] * v[3] - u[3] * v[2], u[3] * v[1] - u[1] * v[3], u[1] * v[2] - u[2] * v[1],
        )
    end
    cands = (cross(r1, r2), cross(r1, r3), cross(r2, r3))
    best = cands[1]
    nb = sum(abs2, best)
    for v in cands
        n = sum(abs2, v)
        n > nb && (best = v; nb = n)
    end
    o, z = one(T), zero(T)
    if nb < eps(T)^2
        if k == 1
            return (o, z, z)
        elseif k == 2
            return (z, o, z)
        else
            return (z, z, o)
        end
    end
    s = sqrt(nb)
    return (best[1] / s, best[2] / s, best[3] / s)
end

# ---------------------------------------------------------------------------------------
# Kernels

# A transition is applied before the division of the same cell (A-17, R8's "transition >
# divide"): the `kind` hook reads the cell before the state rules run (its columns are the
# parent's, the daughter holds their copy), both halves take the new kind, and the daughter
# state rule reads it.
@inline function _cell_rule!(
        c, events, daughter, kindf, dkind, divide!, cluster_divide!, st, p, ctx, key, mcs,
        ruled
    )
    # bounds: launched over c ∈ 1:capacity; daughters are cell ids ≤ capacity
    raw = @inbounds events[c]
    e = _event(ruled, raw)
    b = _base_event(e)
    d = @inbounds daughter[c]
    divides = d > 0 && (b == EVENT_DIVIDE || b == EVENT_DIVIDE_CLUSTER)
    if _transitions(e)
        k = _kind_of(ruled, kindf, st, p, ctx, key, mcs, Int32(c), raw)
        @inbounds st.cell.kind[c] = k
    end
    # a cluster member divides by its root's rule (its own transition rule stays)
    rd = b == EVENT_DIVIDE_CLUSTER ? @inbounds(events[_root_of(st.cell, c)]) : raw
    if divides
        k = @inbounds st.cell.kind[c]
        @inbounds st.cell.kind[d] = _daughter_kind(
            ruled, dkind, st, p, ctx, key, mcs, Int32(c), k, rd
        )
    end
    return if divides
        if b == EVENT_DIVIDE
            _divide_rule!(ruled, divide!, st, p, ctx, key, mcs, Int32(c), d, raw)
        else
            _divide_rule!(ruled, cluster_divide!, st, p, ctx, key, mcs, Int32(c), d, rd)
        end
    end
end
# the root of cell `c`'s cluster (`c` without clusters); bounds: c ≤ capacity
@inline _root_of(cell, c) = haskey(cell, :cluster) ? @inbounds(cell.cluster[c]) : c

# ---------------------------------------------------------------------------------------
# Scratch

"""Lifecycle scratch: the pipeline (`LifecyclePipeline`), whose buffers are sized by the
capacity on the state's backend."""
struct LifecycleCache{DL}
    device::DL
end

# `q`: `(; lc, p, ctx, key, refresh)` of the model
function LifecycleCache(backend, st, q)
    D = LifecyclePipeline(backend, st, q.lc, q.p, q.ctx, q.key, q.refresh)
    return LifecycleCache(D)
end

"""
    LifecycleStats

The lifecycle counters of a run (`stats.lifecycle` of a solution or an integrator), summed
over its MCS.

- `divisions`: divisions with a daughter. `empty_daughters` counts those whose daughter
  got no site, for example a 1-site cell (known only after the split).
- `zero_normal_skips`: divisions skipped because the normal of their plane was the zero
  vector (D-385). A skipped division takes no slot, runs no state rule and is not in
  `divisions`; the cell may divide in a later MCS. The first skip of a run warns. A
  normal with a NaN or ±Inf component throws [`DivisionNormalError`](@ref) instead.
- `removals`, `transitions`: removed cells and kind transitions.
- `deferred`: events that waited for a later MCS (no free slot, or the round's site walk
  was full).
- The other fields count `@convert_sites` slot events, lost division records, removal chains
  that did not resolve, and `@create` outcomes (see the comments in the source).
"""
Base.@kwdef mutable struct LifecycleStats
    divisions::Int = 0
    removals::Int = 0
    transitions::Int = 0
    deferred::Int = 0
    empty_daughters::Int = 0
    # divisions skipped because their plane's normal was the zero vector (D-385)
    zero_normal_skips::Int = 0
    # `@convert_sites` (`ConvertPass`): the slot events deferred because no slot was free,
    # and the candidates that waited because the round's regions passed the site walk's
    # bound
    conversions_deferred::Int = 0
    conversions_waited::Int = 0
    # division records lost because the event log was full (an internal error;
    # `division_log` refuses an incomplete log)
    log_lost::Int = 0
    # removed cells whose destination chain (`RemoveTo`) did not end within 16 links (a
    # cycle or a longer chain): their sites went to the medium
    remove_unresolved::Int = 0
    # `CreateCells` (`@create`): the cells created; the sites a creation skipped because
    # their owner was in an event of the MCS; the creations that took no site (not born,
    # D-066); and the creations that found no free slot
    creations::Int = 0
    create_skipped::Int = 0
    create_empty::Int = 0
    create_deferred::Int = 0
end

# The counters with their names (#265 F7): on one line as the keyword constructor writes
# them, in the REPL one per line
function Base.show(io::IO, s::LifecycleStats)
    print(io, "LifecycleStats(")
    join(io, ("$f = $(getfield(s, f))" for f in fieldnames(LifecycleStats)), ", ")
    return print(io, ")")
end
function Base.show(io::IO, ::MIME"text/plain", s::LifecycleStats)
    print(io, "LifecycleStats:")
    w = maximum(f -> textwidth(string(f)), fieldnames(LifecycleStats))
    for f in fieldnames(LifecycleStats)
        print(io, "\n  ", rpad(string(f), w), "  ", getfield(s, f))
    end
    return nothing
end

"""
    DivisionNormalError(divisions, t)

The exception thrown at a host read point when the normal of a division plane had a NaN or
±Inf component (D-385). The kernels count such divisions instead of throwing; each was
skipped. A zero normal is not an error: the division is skipped and counted in
`stats.lifecycle.zero_normal_skips`.

# Fields
- `divisions::Int`: the divisions with a non-finite normal since the last read point.
- `t::Int`: the MCS of the read point (the divisions happened at or before it).

See also [`Lifecycle`](@ref).
"""
struct DivisionNormalError <: Exception
    divisions::Int
    t::Int
end
function Base.showerror(io::IO, e::DivisionNormalError)
    return print(
        io, "lifecycle: $(e.divisions) division(s) by MCS $(e.t) had a division-plane \
        normal with a NaN or ±Inf component; the run fails (a zero normal skips the \
        division instead)"
    )
end

"""
    rebuild_trackers!(st, ctx, backend) -> st

Recompute the built-in trackers in `st.cell` exactly from `σ`, on the host.

The trackers are `volume`, `surface` (over `ctx.surface`, if both exist), `euler` and
`euler_full`, the `pieces` columns, the moments (`anchor`, `m1`, `m2`), the cluster
trackers (`cluster_volume`, `cluster_surface`), the contact counts named in
`ctx.contact_counts` and the per-pair contact store of `ctx.contact_pairs` (its rows in
increasing partner number). Use it after host edits of `σ`.

# Arguments
- `st`: the state.
- `ctx`: the run context, with `lattice` and the relations.
- `backend`: the KernelAbstractions backend of `st`.

# Returns
- `st`, with the trackers updated in place.
"""
rebuild_trackers!(st, ctx, backend) = _rebuild_trackers!(nothing, st, ctx, backend)

# `stats`: the integrator's `PottsStats` counting the host transfers (D-085), or `nothing`
function _rebuild_trackers!(stats, st, ctx, backend)
    sync!(stats, backend)
    σ = to_host(stats, st.ownership)
    lat = host_lattice(stats, ctx.lattice)
    ctx = merge(ctx, (; lattice = lat))
    cap = length(st.cell.kind)
    volume = zeros(Int32, cap)
    for s in σ
        s > 0 && (volume[s] += Int32(1))
    end
    counted_copy!(stats, st.cell.volume, volume)
    if haskey(st.cell, :surface) && haskey(ctx, :surface)
        T = eltype(st.cell.surface)
        counted_copy!(
            stats, st.cell.surface, _recompute_surface(T, σ, lat, ctx.surface, cap)
        )
    end
    _rebuild_euler!(stats, st, σ, lat, cap)
    _rebuild_pieces!(stats, st, σ, lat, cap)
    if haskey(st.cell, :m1)
        m = init_moments(σ, lat, cap)
        counted_copy!(stats, st.cell.anchor, m.anchor)
        counted_copy!(stats, st.cell.m1, m.m1)
        counted_copy!(stats, st.cell.m2, m.m2)
    end
    _has_clusters(st) && _rebuild_cluster_trackers!(stats, st, σ, ctx)
    _rebuild_contact_counts!(stats, st, σ, lat, _contact_counts(ctx))
    # after the moments: the contact-point sums are about the anchors
    _rebuild_contact_pairs!(stats, st, σ, lat, _contact_pairs(ctx))
    return st
end

"""
    with_capacity(st, capacity) -> CPMState

Return a state like the host state `st` whose cell quantities have `capacity` slots.

Free slots have volume 0, kind 1 and generation 0, and with a `cluster` column each free
slot is its own cluster. The cell columns are new arrays; `ownership` and the site, model
and history parts are shared with `st`. History rings are not resized: build rings of
cell quantities after `with_capacity` (a `HistoryPush` with a mismatched ring is an
error). Lifecycle models preallocate capacity this way.

# Arguments
- `st::CPMState`: the state, on the host.
- `capacity::Integer`: the number of cell slots, at least the current number.

# Returns
- `CPMState`.

# Examples
```jldoctest
julia> using CorePotts

julia> using CorePotts: with_capacity

julia> st = with_capacity(initial_state(Int32[1 0; 2 2], [1, 2]), 4);

julia> st.cell.kind, st.cell.volume
(Int32[1, 2, 1, 1], Int32[1, 2, 0, 0])
```

See also [`Lifecycle`](@ref).
"""
function with_capacity(st::CPMState, capacity::Integer)
    n = length(st.cell.kind)
    capacity >= n || throw(
        ArgumentError(
            "capacity $capacity is less than the $n existing cells: pass a `capacity` of \
            at least $n"
        )
    )
    function grow(a::AbstractVector)
        b = similar(a, capacity)
        fill!(b, zero(eltype(a)))
        b[1:n] .= a
        return b
    end
    function grow(a::AbstractArray)
        b = similar(a, (size(a)[1:(end - 1)]..., capacity))
        fill!(b, zero(eltype(a)))
        b[ntuple(_ -> Colon(), ndims(a) - 1)..., 1:n] .= a
        return b
    end
    cell = map(grow, st.cell)
    cell.kind[(n + 1):end] .= Int32(1)
    haskey(cell, :cluster) && (cell.cluster[(n + 1):end] .= Int32.((n + 1):capacity))
    return CPMState(st.ownership, cell, st.site, st.model, st.history)
end

_is_link_data(name::Symbol) = _is_adjacency(name) || startswith(String(name), "link_")
