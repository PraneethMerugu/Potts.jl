# Internals design — Potts monorepo rewrite

Companion to `MONOREPO_MIGRATION_PLAN.md`. This is the concrete design an implementer
follows. Versions: Julia ≥ 1.12, SciMLBase 3, ModelingToolkitBase 1, Symbolics 7,
KernelAbstractions 0.10, RuntimeGeneratedFunctions 0.5.

```
PottsDynamics (symbolic)  lib/CorePotts (numerical)
PottsSystem ──mtkcompile──▶ CompiledPottsSystem ──codegen──▶ CPMFunction ──▶ PottsProblem
                                                                  │
                                            init ──▶ PottsIntegrator ──▶ step!/solve!
                                                                  │
                                       fused MC kernels   +   generated KA phase kernels
                                       (propose/commit)       and host phases (D-033; fields,
                                                              updates, lifecycle, links)
```

(D-033/D-040: LocalMath is not used; the rest of this document's references to LocalMath
stages describe the original plan.)

## 1. lib/CorePotts — numerical layer

Depends on KernelAbstractions, Atomix, SciMLBase, SymbolicIndexingInterface,
RuntimeGeneratedFunctions (only to call generated functions), StaticArrays. **No
Symbolics.** Everything here takes plain Julia functions, exactly as `ODEProblem(f, …)`.

### 1.1 State layout (`CPMState`)

Structure-of-arrays, one struct, kernels receive it whole. Field *names* are structural
(they come from the model), but the types are flat: `NamedTuple` of device arrays.

```julia
struct CPMState{N, S, C, M, F, H, R}
    σ::AbstractArray{Int32, N}          # site → cell id, 0 = medium
    site::S      # NamedTuple{names}(Array{T,N}...)      per-site user state
    cell::C      # NamedTuple(kind::Vector{Int8}, generation::Vector{Int32},
                 #            volume::Vector{Int32}, surface, moments…, user cell state)
    model::M     # NamedTuple of 1-element device arrays (model-level scalars)
    fields::F    # NamedTuple of Array{T,N} (continuous fields)
    history::H   # NamedTuple of ring buffers (depth structural)
    rel::R       # CSR cell–cell relationship store (row_ptr, col, edge state)
end
```

- Cell ids are `1:capacity`, reused lowest-first from the MCS after retirement.
  `generation[c]` disambiguates reused ids. Capacity is preallocated (`max_cells`,
  default 2 × initial + 64). Exhaustion defers that MCS's creations (the cell stays
  eligible), counts them in `stats`, and the host grows capacity at the next sync point
  (types unchanged, so no recompilation).
- Generated code accesses state by name: `st.cell.volume[c]`, `st.site.activity[i]`.
  `getproperty` on a `NamedTuple` is resolved at compile time, so this is flat.

### 1.2 `CPMFunction` — the generated interface

```julia
struct CPMFunction{DH, CM, CN, PH, LC, OB, SYS}
    delta_H::DH        # (st, p, prop) -> T            energy + drives of one copy
    commit!::CM        # (st, p, prop) -> Nothing      accepted-copy affects + trackers
    constraint::CN     # (st, p, prop) -> Bool         hard constraints (connectivity…)
    phases::PH         # NamedTuple of LocalMath laws per phase (fields, sync updates)
    lifecycle::LC      # (trigger, plan, apply) generated functions, or nothing
    observed::OB       # SII observed function generator
    footprint::Footprint   # max read radius per domain → checkerboard stride
    trackers::NTuple{K, Symbol}   # which built-in cell trackers are maintained
    fingerprint::UInt64           # hash of generated code + structural params
    sys::SYS                      # symbolic system or nothing
end
```

- `prop` is an isbits `Proposal`: target index, source index, old cell, new cell, kinds,
  and the RNG counter base for this attempt.
- Built-in trackers (volume, surface, moments, site sums, site minima) are `@inline`
  primitives in CorePotts. **Codegen calls them from `commit!`**; CorePotts does not
  iterate a tuple of tracker objects.
- Every host function that only passes a generated function through is written
  `f::F ... where {F}` (Julia does not specialize otherwise, see FusedCPM).
- Generated functions are `RuntimeGeneratedFunction`s after `drop_expr`, so they are
  `isbits` and GPU-safe.

### 1.3 Parameters (`PottsParameters`)

Mirrors `MTKParameters`:

```julia
struct PottsParameters{T, NT, D, C}
    tunable::NTuple{NT, T}   # numeric, remake-able without recompilation
    discrete::D              # integers/bools that may change per run
    constant::C              # structural constants baked as literals (kept for SII)
end
```

`NT` is structural (fixed by the model). `remake(prob; p = …)` with the same model
produces the same type: zero compilation.

### 1.4 RNG — address-keyed Philox4x32-10

```
key     = philox_hash(tag, seed::UInt64, replica::UInt32, repeat::UInt32)   # 2×UInt32
counter = (mcs::UInt32,
           entity % UInt32,         # low word of the 64-bit entity: site index, or (cell id << 8 | generation & 0xff)
           stream::UInt32,          # 32-bit hash of a namespaced operation key
           local::UInt32)           # round(8) | substep(8) | draw(8) | retry(8)
key.k0 ⊻= (entity >> 32) * W1       # high word of the entity; 0 below 2³², so the key is unchanged there
```

- The entity is 64-bit. Its high word is folded into the key, so site indices at or
  above 2³² and cell ids at or above 2²⁴ never wrap onto smaller entities, and every
  entity below 2³² draws exactly as a 32-bit entity did.

- `stream` hashes a stable namespaced operation key, so editing one term never
  renumbers another. Collisions are rejected at compile time. Built-in streams
  (direction, acceptance, priority, color order, initialization) are reserved.
- Cell-addressed draws include the generation, so a reused id never replays a dead
  cell's randomness. This holds for generated cell-scope `rand()` too: its entity is
  `cell_entity(c, generation[c])`, and a daughter's rule draws use her incremented generation.
- Nothing depends on thread order or launch order. The same seed reproduces a run on
  a given backend; this is free, and not a published guarantee (D-029).
- Bounded integer draws use Lemire multiply-shift. Uniforms are grid midpoints in (0,1).
  Site picks over more than 2²⁴ sites (the sequential and boundary-site targets) multiply
  two words (`bounded64`, bias ≤ n/2⁶⁴). Below that, one word keeps every existing draw (D-247).
- The requested `tspan` must fit the 32-bit MCS field (checked at `init`).
- 4x32 rather than the old 4x64: 32-bit multiplies are native on every GPU.

### 1.5 Algorithms

**`SequentialCPM()`** — host loop; one MCS = N attempts with replacement over mutable
sites; random source direction from the proposal relation (out-of-domain directions
are counted null attempts); the fidelity reference.

**`CheckerboardCPM()`**: lockless block dynamics in KernelAbstractions kernels, on the CPU
and a device, in one form (D-271, D-370). The user docstring is in
`lib/CorePotts/src/algorithms.jl`; the code is `lib/CorePotts/src/checkerboard.jl`.

- **Phases.** The lattice is cut into blocks, and each block into `parts` sub-regions per
  axis, each `region` sites wide. A phase activates the same sub-region in every block; one
  work item per block makes its attempts there one after another, each against the
  current state, and commits an accepted copy at once. Each MCS draws
  `parts^d · switches · attempts` phases, and every phase is one launch on every backend.
  On the CPU a phase runs in workgroups of 256 blocks (`BLOCK_GROUP`); the items of one
  workgroup run in order on one task.
- **Spacing.** `region` is the smallest with `(parts - 1) · region` at least the
  distance that a copy reads and writes around its target (`reach(footprint, proposal)`,
  the window of a windowed `Global` search included). So two work items never write the
  same site, and no item writes a site that another item's copy reads.
- **Live reads.** Nothing locks a cell. Cell totals (volume, surface, moments, pieces,
  and the `@on_copy` cell columns that hold a sum of the written cell, whose self-reading
  writes all add, D-391) change through atomic adds and are read as they are. Other
  `@on_copy` cell writes, every `CellRef` write included, are plain stores: the last
  writer's value stays (#208, #236). A copy step that
  reads cells away from its own two (link partners, chain neighbors of an angle term,
  referenced cells, cluster totals, a fold over the cells) reads them live, while another
  item may be changing them, and so does a copy of a cell wider than the spacing. There
  is no read set, conflict scan or priority round (D-370; RL1 and RL2 retired by D-389).
- **Exactness and repeatability.** A phase of at most 256 blocks (one workgroup), and any
  run on one Julia thread, runs in block order on one task: its copies see each other, ΔH
  and `stats.accepted_energy_change` are exact, and the run repeats from its seed on the
  same machine (D-359). With more threads, as on a device, neither holds. The tier-2
  kinetics checks against `SequentialCPM` pass on the CPU and ROCm (D-370), and a lag
  that a stale read would cause fails them.

**Whole-cell connectivity under `CheckerboardCPM` (`GlobalBoard`).** The checkerboard
puts `global_mode = GlobalBoard()` in the run context; the host algorithms put
`GlobalExact()` (`lib/CorePotts/src/problem.jl`, `connectivity_ctx`). The `Global` veto
runs after the acceptance draw, as on `SequentialCPM`: the local shell test first, then,
only if it fails, a search (`global_keeps`, `lib/CorePotts/src/pieces.jl`).

- **With a window `W`: decided in the phase.** The search floods the losing cell inside
  the box `|Δ| ≤ W` around the target, with a fixed stack, on any backend. It has three
  outcomes. The touches meet inside the box: pass. A touching piece stays inside the box
  without meeting the others: refused, a true split. Every touching piece leaves the box:
  refused for want of window, counted in `stats.connectivity_deferred`. The spacing
  covers `W`, so no other copy writes inside the box during the search.
- **Convergence in `W`.** A pass or a true-split refusal is the exact rule's decision, so
  the windowed rule never accepts a split. Only want-of-window refusals differ from the
  exact rule, and they err toward refusal. Each decided outcome stays the same in a larger
  box, so the undecided set shrinks as `W` grows. It is empty once the box holds the
  losing cell's whole extent around the target; the rule then decides as `GlobalExact`.
  `stats.connectivity_deferred` measures the distance from the exact rule; the unit
  fixture is "Global: the window's three outcomes" (`lib/CorePotts/test/pieces_tests.jl`).
  A larger `W` also widens the spacing, so fewer copies run at once.
- **Without a window: the decision is deferred to the end of the phase.** A copy whose
  local test fails (or a cell-scope `pieces` read off its fast path) is not decided in the
  phase. Its work item lists the attempt in its block's segment of the serial list, and
  after the phase one work item replays the list (`serial_kernel!`), block after block and
  each block's attempts in draw order, with nothing else in flight. The replay draws the
  same numbers, so the target and the direction are the same. The owners, constraint, ΔH,
  acceptance and the exact flood are evaluated against the state the phase left, not the
  state when the attempt was drawn. This decision window, the rest of the phase, is the
  one deviation from in-phase order; the decision itself is exact. It costs one extra
  launch per phase, which runs only when the model has such copies.
- **Inline `connected(c; rule = Global(…))`** in a drive or constraint follows the same
  rule: in a window, a copy it cannot decide reads `false`; without a window it is exact.

### 1.6 The MCS schedule

```
for each MCS:
  phases.before_mcs          (LocalMath stages)
  sweep                      (SequentialCPM: N attempts; CheckerboardCPM: its drawn
                              phases, each one launch followed by the serial pass when
                              the model defers copies to it, §1.5)
  phases.after_mcs           (in this order, below)
  lifecycle (device-gated)   (see 1.7; relationships rebuild only if they exist and something changed)
  phases.end_mcs             (the MCS boundary: integrals refreshed, then history rings push)
  save hook                  (only if this MCS is in saveat)
```

- **After-MCS order (D-130; `_phases_parts` in src/codegen.jl).** `phases.after_mcs` runs:
  1. the after-MCS updates (`@after_mcs`), stage by stage, each followed by the refresh of
     any integral it dirtied that a later stage reads;
  2. the field steps (`FieldStep`, one per field PDE);
  3. the cell ODEs (after the population folds their rates read), one phase per solver
     group, then the scratch publish when the scope uses scratch slots;
  4. the model ODEs (they see the cells' new values), likewise;
  5. the discrete ticks (`@components` discrete systems);
  6. the link rules (`@link`/`@unlink`, host phases).

  Then the lifecycle (with a fused last cell update as `Lifecycle.before`, D-101) and the
  boundary (`end_mcs`).

- **No host synchronization inside the loop.** Everything is enqueued; the integrator
  synchronizes only at save points, on a host read (`current_state(integrator)`), at the
  end, or when a callback needs host state. `integrator.u` is the live state (on a device,
  its device arrays) and does not synchronize.
- A device `status` word (UInt32 bitflags) records non-finite ΔH, invariant
  violations and deferred creations. It is read at every synchronization; a nonzero status ends the solve with
  `ReturnCode.Failure` and the MCS index. Phases validate before they write, so a
  failing MCS leaves the previous boundary state intact.

### 1.7 Lifecycle (division, removal, retirement, creation, transition)

Event-driven and validate-then-commit:

1. `lifecycle.trigger(st, p, c)` (generated) marks candidate cells. One pipeline
   (`lifecycle_pipeline.jl`) runs on every backend and algorithm, with no host decision
   (D-089, D-332): the allocation scan (`allocation_scan.jl`) counts the events per slot,
   and its spine is the round's probe. The host waits for the probe and reads the 4-byte
   event count (D-365); a round without events ends there.
2. Allocate: compaction lists the events in slot order and gives daughter `k` the `k`-th
   free slot (deterministic, lowest-first); the longest prefix of the divisions that fits
   proceeds and the rest wait. A dividing cluster takes consecutive free slots, root
   first. Cluster planes come from the members' exact moments.
3. Apply (the site walk, `site_walk.jl`): the exact boxes of the listed cells, the event
   records and regions, then two passes over the regions (the tracker deltas of the new
   owners, then the new owners and the frozen mask), the transition rules, the pieces
   labeling, and the fold (column copies, `generation += 1`, serials, links, the
   trackers) and the cells launch (kinds, `divide!`, statistics). Cluster re-rooting
   runs after the cells when a root died. Statistics stay on the device until a host read
   point (the CPU folds them after every event round). Every tracker, the pieces
   columns and the declared site sums and minima (`Lifecycle(; sums, mins)`) included,
   is updated on the device and never recounted from σ on the host, so division needs
   the moment trackers and a `commit!` that keeps them (`commit_moments!`; PottsDynamics adds it
   with the moment columns). A hand-written model whose `commit!` does not maintain a
   tracker it holds divides through stale values. `Lifecycle.release` runs in the count,
   before compaction gives the slots, so a `normal` that reads cell references sees them
   after the reset.

All lifecycle vocabulary from the survival matrix maps onto (trigger, plan, apply) plus
a small set of CorePotts primitives (partition by plane, place at stencil, retire id).

### 1.8 Relationships

Cell–cell edges live in a CSR store rebuilt at MCS boundaries when edges change.
Relationship-domain energies iterate `row_ptr[c]:row_ptr[c+1]` inside generated
`delta_H`. Create/remove/retune requests are collected with LocalMath `Collect` and
applied at the boundary.

### 1.9 Integrator, solution, checkpoint

- `PottsIntegrator <: SciMLBase.DEIntegrator`, modeled on JumpProcesses' `SSAIntegrator`:
  `init`, `step!`, `solve!`, `reinit!`, `terminate!`, `check_error`, `u`/`t`/`p`,
  `DiscreteCallback` support, `stats` (attempts, accepted, launches), `retcode`.
- `PottsSolution <: AbstractTimeseriesSolution`; `sol[x]`, `sol(t)`, SII through
  `f.sys`.
- **Mobility (frozen sites, D-081).** `ctx.mobility` is `AllMobile()` (no mask) or
  `MaskMobility(frozen, sites)`: the Bool mask (Checkerboard reads `is_mobile`) and, on
  the host only, the mobile sites as `Int32` (Sequential draws targets from them; on a
  device `sites === nothing`). The integrator keeps the mobile count on the host
  (`integ.nmobile`, the attempts of an MCS, read before the sweep).
  - One hook on `f.sys`: `frozen_kinds(sys)` (a tuple of `Int32` kinds: the standard rule;
    default `nothing`). The mask has two forms (D-360): static (none, the domain, a user
    `frozen`; never recomputed) when `frozen_kinds` is `nothing`, else it follows the
    standard rule. `PottsProblem`, `remake` and checkpoint resume build the mask from the
    rule when kinds are named, and `PottsProblem` rejects a different `frozen` (a user
    mask cannot be combined with frozen kinds). PottsDynamics defines `frozen_kinds` (`nothing`
    without `[frozen]`).
  - The standard-rule refresh runs in the lifecycle's site walk (D-089,
    `lifecycle_pipeline.jl`, pass 2 at every visited site), only on event rounds; the CPU
    folds its counts
    (mobile count, attempts, the `SequentialCPM` mobile-site list) after each event round.
    `reinit!`, `set_state!` on `kind` and `derivative_discontinuity!(integ, true)` refresh too
    (immediately, reading the counts).
  - Standard rule: one `_frozen_body!` launch over the sites (frozen when outside the
    domain or the owner's kind is listed) rewrites `frozen` in place and counts, with
    atomics, the change of the mobile count and the number of changed sites (entries 2
    and 3 of a 3-entry counter). A direct refresh reads the counts at once (on the CPU the
    site list is rebuilt in place when a site changed). In the lifecycle, one lane of
    the cells launch folds each round's change `d` and its changed sites `n` into
    `mask = [Σ d, Σ d·mcs, refreshes, Σ n]` (Int64). The host reads it at its read points
    (`_fold_lifecycle!`: `current_state`, so saves, `integ.u` and `checkpoint`; the end of
    `solve!`; a direct refresh; `reinit!`), and on the CPU also after every event round
    (`now = t + 1`, so the attempts correction is zero). It corrects `nmobile` and
    `stats.attempts` exactly (the MCS `m + 1 … t − 1` after a refresh at MCS `m` ran with
    the old count) and rebuilds the `SequentialCPM` site list when `Σ n` changed.
    Nothing on the device needs the count (CheckerboardCPM reads only the mask).
  - Custom rule: a host copy of the state (`snapshot` off the CPU), `frozen_sites`, copy
    of the mask to the device.
  - `frozen_sites(prob, u)` is the same rule on a host state, with the domain complement;
    MakiePotts uses it per saved frame.
- `checkpoint(integ)` = host copy of `CPMState` + `mcs` + RNG key + `fingerprint` + `p`.
  `init(prob, alg; checkpoint = ck)` continues the run (statistically correct; D-029).
  Fingerprint mismatch is an error.

### 1.10 Backends

`backend = CPU()` / `MetalBackend()` / `CUDABackend()` passed directly. `init` adapts
arrays with `Adapt`. Sequential requires `CPU()`. The scalar type defaults to `Float32`
on every backend; a model or solve may declare `Float64`, and a backend that cannot
provide it errors rather than narrowing (F9).

## 2. PottsDynamics — symbolic layer

Depends on ModelingToolkitBase, Symbolics, SymbolicIndexingInterface, DynamicQuantities,
CorePotts. Full ModelingToolkit (AGPL) is not a dependency or an extension (D-256).

### 2.1 `PottsSystem <: ModelingToolkitBase.AbstractSystem`

(P6.0o, D-137; W-lite LA, v3 §7.1, C4.) Four fields: `name`, `inner` (a complete, flattened
ModelingToolkitBase `System`: the declared parameters and variables, the `@equations`,
`@initialization_equations`, `@observed` and `@components`; its parent is the unflattened
hierarchy), `fields` (the field `PDESystem`, or `nothing` until the field compiler fills it)
and `part::PottsPart`: `kinds`, `frozen_kinds`, `kind_classes`, `lattice`, `parameters` (MTK
`@parameters`; kind tables are array parameters), `variables` (scope in their `potts_entity`
metadata, `PottsDynamics.Entity`; built-ins are MTK inputs `volume(t)` with the entity
`Builtin(:volume)`), `relations`, `energies`, `drives`, `constraints`, `updates`, `equations`,
`initialization_eqs`, `divisions`, `converts`, `relationships`, `link_rules`,
`observed::Vector{Equation}`, `components`, `discrete`, `sweep`, `bcs` (the conditions of
the coupled PDESystems, stored and printed), `schedule`, `structural`, `sources`, `metadata` (PottsDynamics' build
record, not MTK metadata) and `bindings` (`FieldBinding`s, `(path, name)`).

`PottsDynamics.wrap(name, sys, fields, part)` builds one: it completes an uncompleted `sys`, refuses
a complete system that still has subsystems and a name mismatch, and stores the
`PottsSweepSpec` as the inner System's metadata. The keyword constructor builds the inner
System from the part (`complete(…; allow_parameter_eqs = true)`: a component parameter bound
in `@equations` is an equation with no unknowns). The compile pipeline's rewrites
(`_replace`) change the part and keep the authored inner System. `extend` merges two
parts and rebuilds; `compose` composes the inner Systems through `get_parent`. `PottsDynamics.component(name, sys, model)` wraps `sys` with a part that holds only the
model's kinds, lattice and sweep (what a composed component may carry).

Owned methods (listed by `test/wlite_tests.jl`): `getproperty`, `propertynames` and `show`
(text/plain); MTK's accessors `equations`, `unknowns`, `parameters`, `observed`,
`initial_conditions`, `bindings`, `guesses`, `inputs`, `outputs`, `independent_variable`,
`get_systems`, `full_equations` and the metadata functions, all of the inner System;
`iscomplete` (true) and `complete` (the model itself); MTK's operations `compose`, `extend`
and `rename`; SII `symbolic_container`, `all_symbols`, `parameter_index` (2), `is_parameter`
(`ParameterIndex`), `observed`, `parameter_observed`, and `getsym`/`getp`/`setsym`/`setp`,
whose accessors look the symbol up in the problem they are applied to. Besides them:
`mtkcompile` (the CPM compile entry) and the 48 generated problem-constructor refusals.
`CompiledPottsSystem` is an MTK `AbstractSystem` too, with the same accessors (of the authored
model) and refusals; `csys.x` is the model's quantity `x`, and PottsDynamics reads the compiled payload with `getfield`.
`sys.x` is MTK's `getproperty` on the inner System. Internal code reads payload fields with
`_p(sys, :f)` and the container with `getfield`; `test/wlite.jl` scans `src/` for property reads.

Composition: `extend` (and `@extend`) between Potts models and `@components` for MTK
systems. `complete`, `extend` and `show` are PottsDynamics'; `compose`, `ODEProblem`/`JumpProblem`
and `extend` with an MTK `System` are `ArgumentError`s that name the PottsDynamics route.

### 2.2 Statements expand into primitive terms

A statement is a value with `expand(stmt, ctx) -> (energies, updates, …)`; registering a
new statement means defining `expand` for a new type. Library statements:

| Statement | Expands to |
|---|---|
| `Volume(kind; target, strength)` | `EnergyTerm(CellDomain, ifelse(cell_kind == k, strength*(cell_volume - target)^2, 0))` |
| `Surface(kind; …)` | cell-domain term in `cell_surface` (adds the surface tracker) |
| `ContactEnergy(pairs)` | `EnergyTerm(ContactDomain, J[kind_a, kind_b])` |
| `Chemotaxis(field; μ)` | `Drive(μ * (field_value(target) - field_value(source)))` |
| `ActEnergy(...)` | `Drive` over `gather(site_value(act), Moore, source/target)` with geometric-mean fold |
| `Synchronous(name, x ~ f(Pre(x)); phase)` | `PhaseUpdate` |
| `AcceptedCopy(name, x ~ …; when)` | accepted-copy affect |
| `LifecycleProcess(Divide(...); trigger, when)` | `LifecycleRule` |
| `LocalConnectivity(kind)` | `Constraint` |
| `Observation(name, expr)` | `observed` equation |

`SourceLocation` is attached as symbolic metadata and surfaces in every diagnostic.

### 2.3 Symbolic primitives and their lowering

Registered with `@register_symbolic`; each has a codegen rule:

| Primitive | Lowers to |
|---|---|
| `cell_volume(c)`, `cell_surface(c)`, `cell_center(c)`, `cell_elongation(c)` | tracker reads; in ΔH, the *after* value is tracker + generated delta |
| `site_value(x, s)`, `cell_value(x, c)`, `model_value(x)`, `field_value(f, s)` | array reads |
| `history_value(x, lag)` | ring-buffer read |
| `gather(expr; over = relation, at = anchor, where = pred)` + `fold(...)` | an unrolled loop over the relation's literal offsets with the fold's accumulator |
| `field_gradient`, `laplacian` | literal stencils |
| `draw(dist)` | Philox call with a codegen-assigned stream |
| `linked(a, b)`, `edges(c)`, `edge_payload` | CSR reads |
| `kind_matches`, `site_owner`, `source_*`/`target_*` | `prop` fields |

### 2.4 `mtkcompile(sys)`

Symbolic in, symbolic out (`CompiledPottsSystem`, `iscomplete = true`):

1. flatten + namespace
2. expand statements
3. unit validation (DynamicQuantities), domain validation
4. **footprint analysis**: for each generated function, the max read radius from the
   target → `Footprint`; and the set of trackers referenced → `trackers`
5. ΔH derivation per domain (see 2.5), symbolic summation of all terms per domain
6. CSE (`Symbolics.cse`)
7. phase scheduling of updates; lifecycle rule ordering
8. structural parameters resolved to literals

### 2.5 ΔH derivation

For a proposal copying `new` into target site `t` (old owner `old`):

- **Cell domain** `E_cell(c)`: `ΔH = Σ_{c ∈ {old,new}} E(c | q + δq) − E(c | q)`, where `δq`
  are the tracker deltas of the copy (`δvolume = ∓1`, `δsurface` from the neighbor
  count, `δmoments` from the site coordinates). Substitution is symbolic; the result is
  straight-line code.
- **Site domain** `E_site(s)`: summed over the sites whose value changes: `t` itself and,
  for expressions that read neighbors, the neighborhood of `t`.
- **Contact domain** `J(a, b)`: loop over the literal offsets of the contact relation,
  `Σ_n [J(new, σ_n)·(σ_n≠new) − J(old, σ_n)·(σ_n≠old)]`.
- **Relationship domain**: loop over incident edges of `old` and `new`.
- **Drives** are added with their declared scale; **constraints** become `constraint`.

### 2.6 Code generation and the problem

```julia
PottsProblem(sys, op, tspan; seed, replica, repeat, eval_expression = false,
             eval_module = @__MODULE__, cse = true)
```

- `op` is one map: initial ownership (`LabelledCells`, placements), initial state
  values, parameter values — like MTK's operating point.
- Generation: `generate_delta_H`, `generate_commit`, `generate_constraint`,
  `generate_phase_laws` (LocalMath laws with RGF evaluators), `generate_lifecycle`,
  `generate_observed`. Each goes through `build_function(...; expression = Val(false),
  cse)` conventions and `drop_expr`. `expression = Val(true)` returns the code.
- Returns `CorePotts.PottsProblem` with `f.sys = sys`. SII: `symbolic_container(prob) =
  f.sys`; `getu`, `setp`, `observed`, `remake` work as in MTK.
- `EnsembleProblem(prob; prob_func)` changes only `seed`/`replica`, reusing `f`.
- **Solvers (D-075, P6.0c).** `field_solver`, `ode_solver` and `solvers` are construction
  keywords resolved in PottsDynamics (`src/solvers.jl`: `_resolve_solvers` → `SolverSpec`, one
  solver per integrated variable by name) and compiled at the one codegen point
  (`_problem_function` → `_phases`): each field's `FieldStep` takes its `ExplicitEuler`;
  the cell and model ODEs are grouped by solver (`_ode_groups`, by the canonical string of the resolved
  objects), one phase per group (a fixed-step `CellPhase`/`ModelPhase`, or a host
  `_AdaptiveODE`). A model whose ODEs share one solver generates exactly the code it did
  before. Nothing reaches CorePotts algorithm types (D-046). The fingerprint seed adds the
  spec's canonical string (types printed fully qualified, primitives and ranges by `repr`,
  closures by their captures, dictionaries and keyword bundles sorted) when the model
  integrates anything.
- **Jacobi scratch.** A scope (cell, model) with several solver groups, or a cell scope
  whose rates read another cell's ODE unknowns (`_ode_reads_other_cells`: an `at`/`at2`
  whose indexed variable is a cell-ODE unknown, `x[id]` excepted, or an unhoisted
  `population` reading one; a gather counts through the `at`s in its body; P6.0n), gets state slots `x__ode` for its ODE unknowns (`_ode_layout`, applied at
  construction, `remake_state` and the solver remake). Each group's phase reads the
  variables and writes the scratch (an empty cell slot copies its value through; the
  adaptive phase writes its host scratch and copies that to the device), then one
  `CopyPhase` per unknown publishes after the scope's last group. Cell groups publish
  before the model groups run (D-077 N3).
  One group without cross-cell reads: no scratch, direct writes, unchanged code. The ODE
  locals are substituted outside folds and outside the variable of indexed reads
  (`_substitute_locals` skips `population` and `at` nodes, after `_index_reads!`
  has substituted the indices, so `y[j]` reads the stored state while `w[f(y)]` indexes
  with the stepped local). Only a bare `x` and a literal `x[id]` outside folds are the
  local; any other read that lands on the cell itself (`y[owner[n]]` in a gather,
  `y[max(id, 1)]`, the own term of a fold) sees the start-of-step value.
- **Rebuild hook.** CorePotts `remake` passes keywords beyond its fixed ones to
  `remake_function(f.sys, prob; kwargs...)` (default: an `ArgumentError`). PottsDynamics'
  method on `PottsModelInfo` (which keeps the compiled system, `T`, the host context and
  the `SolverSpec`) merges the named solver keywords into the stored ones, re-resolves and
  returns `(f, u0)`: `_problem_function`'s new `f` and `prob.u0` re-laid out for its
  scratch. CorePotts keeps `p`, `seed`/`replica`/`repeat` and the frozen mask. A `u0`
  given in the same call, or to `remake`/`reinit!` alone, goes through `remake_state`
  for the (new) `f`: a symbolic map builds a fresh state, a `CPMState` is re-laid out
  for the scratch (`_ode_layout`, which touches only the `x__ode` slots of the ODE
  unknowns; declared names may not end in `__ode`, `__tick` or `__next`).
  `remake(prob; p | u0 | seed)` never calls it.
- **Fingerprint and paths.** `_code_hash` strips every line number, including the
  `LineNumberNode`s macro calls carry (`@inbounds` records the generating file), so the
  fingerprint depends neither on the checkout path nor on line moves (D-016). The
  structural seed is a canonical string (`_fingerprint_seed`: lattice, spacing,
  neighbourhood, `T` by content), not a hash of package structs, which falls back to
  `objectid` and so to the build. Symbolics orders the terms of sums and products by
  hashes involving function identities, so the operand order of generated `+`/`*` calls
  can differ between builds of one source; `_code_hash` reads those operands in printed
  order (`_commutative_order!`). The same source at another path or build fingerprints
  alike (checked against a `git archive` copy, P6.0c review 2); the code itself may differ
  in operand order, i.e. in rounding only.

### 2.7 Hybrid coupling (extensions)

- `ODEComponent(sys; inputs, outputs, cadence)`: at `PottsProblem` construction the
  component's system is `mtkcompile`d once and its `ODEProblem` built once. At `init`
  one ODE integrator is created. Each coupling point: `setp` inputs, `step!` to the
  target time, `getu` outputs into CPM state.
- Per-cell ODEs: one batched system over the cell dimension (`u[c, :]`); on GPU
  via `EnsembleGPUKernel`.
- `MethodOfLinesComponent`: `symbolic_discretize` once, then the same integrator path.
- Native lifecycle phases (`BeforeLifecycle`, …) are schedule slots in §1.6.

## 3. lib/LocalMath — what changes (historical: D-040 removed LocalMath from the monorepo)

Kept: `Space`, `Field`, relation algebra, all publication laws, `@localmath`,
`@prepare`, bind → plan → prepare → execute!, launch fusion.

Slimmed:

- no plan-time `code_typed` admission (moved to test-time JET)
- no receipts, leases, poisoning; errors and the device status word instead
- `_WorkspaceLeafSlot{Name}` / `_PreparedFieldSlot{I}` become value fields
- `PreparedPlan` is concrete and typed on the stage schema only

~~Used by CorePotts for: field stages, synchronous updates, history push, …~~ Superseded
by D-033: CorePotts phases are plain generated KA kernels. LocalMath is an optional
stage-program runtime, wrapped as a phase `(st, p, ctx, key, mcs, backend)` when a model
needs its ordered folds, collections or keyed reductions.

## 4. Testing and verification

| Layer | Oracle |
|---|---|
| `delta_H` | brute-force total Hamiltonian difference on random flips, every model; a killing copy adds the dead cell's cell (and emptied cluster's) terms at the empty state, never its edges (D-083, `PottsDynamics._killing_credit`) |
| trackers | full recomputation after N steps equals the maintained value |
| checkerboard | sequential statistics (heterotypic fraction, cell counts, volume histograms) over ≥ 12 seeds |
| determinism | same seed + backend → same run (debug aid); CPU vs GPU agree statistically |
| checkpoint | state round-trips exactly; continuation is statistically correct |
| lifecycle | invariants: dense ids, volumes sum to occupied sites, no orphan sites; scientific tests ported from CorePotts |
| reference parity | each published model vs the frozen `reference/` environment, KS test on saved observables over 16 seeds |
| quality | Aqua, ExplicitImports, JET `@test_opt` on `init`/`step!`, AllocCheck on the warm step, Downgrade CI |
| performance | AirspeedVelocity: fresh-process load, build, first MCS, remake, warm step (CPU + Metal) |

## 5. Code style rules (enforced by review)

- No `@generated`, no recursion over heterogeneous tuples in package code; the model
  varies through generated functions only.
- No type parameters that encode model content (names, counts, expressions). Structural
  parameters are literals in generated code.
- `@inline` only on leaf primitives; no `@inbounds` without an adjacent bounds
  argument.
- No `throw` inside kernels; set the status word.
- Every pass-through of a function argument is `::F where {F}`.
- Every generated function is `drop_expr`'d.
- SciML formatter style; ExplicitImports clean.

## 6. Amendments from the legacy-spec adjudication

`research/legacy-spec-adjudication.md` is authoritative where it is more specific than
this document. §1 of that file (F1–F13) is already applied above; §2 semantics and §3
features are scheduled in ROADMAP.md.
